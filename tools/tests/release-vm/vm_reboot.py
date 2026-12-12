# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Wait out shutdown blockers, then reboot and verify the next boot ID for the SDDM lane.

The splash lane calls checked_ssh after connecting to QMP. It starts capturing at RESET,
well before the next boot ID is available over ssh.
"""

import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import time
import uuid


def run(command, timeout, *, capture=False):
    # vm.sh starts ssh as a child. A timeout must also stop ssh, which holds the log pipe open.
    with subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if capture else None,
                          text=True, start_new_session=True) as process:
        try:
            output, _ = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            raise
        return process.returncode, output


def request_reboot(command):
    """Keep both output streams in the lane log. A disconnect still needs proof of a new boot."""
    try:
        status, _ = run(command, 120)
    except (subprocess.TimeoutExpired, OSError) as error:
        print(f"reboot failed: {error}")
        return False
    print(f"reboot rc={status}")
    if status == 255:
        print("ssh disconnected; checking for a new boot")
    return status in (0, 255)


def polls(seconds):
    end = time.monotonic() + seconds
    while (left := end - time.monotonic()) > 0:
        yield min(left, 15)
        time.sleep(max(0, min(2, end - time.monotonic())))


def shutdown_blockers(output):
    # The same call as systemd-inhibit --list, without truncated or translated table columns.
    reply = json.loads(output)
    if reply["type"] != "a(ssssuu)":
        raise ValueError("unexpected signature")
    rows, = reply["data"]
    if not isinstance(rows, list):
        raise ValueError("expected a list")
    blockers = []
    for row in rows:
        if not isinstance(row, list) or not all(isinstance(value, str) for value in row[:4]):
            raise ValueError("invalid inhibitor")
        what, who, why, mode, uid, pid = row
        if mode not in ("block", "block-weak", "delay") or not what:
            raise ValueError("unknown inhibitor mode or operation")
        # A weak lock need not prevent root's plain reboot request. Let logind decide.
        if mode == "block" and "shutdown" in what.split(":"):
            blockers.append(f"{who!r} (uid={uid}, pid={pid}, {what}, {mode}): {why!r}")
    return blockers


def wait_for_inhibitors(ssh, seconds):
    command = ("busctl --json=short call org.freedesktop.login1 /org/freedesktop/login1 "
               "org.freedesktop.login1.Manager ListInhibitors")
    previous = []
    for timeout in polls(seconds):
        status, output = run([*ssh, command], timeout, capture=True)
        if status:
            raise RuntimeError(f"ListInhibitors failed: rc={status}: {output}")
        try:
            blockers = shutdown_blockers(output)
        except (ValueError, KeyError, TypeError) as error:
            raise ValueError(f"invalid ListInhibitors reply: {error}: {output}") from error
        if not blockers:
            print("no strong shutdown blockers")
            return
        if blockers != previous:
            for holder in blockers:
                print(f"waiting for shutdown inhibitor: {holder}")
            previous = blockers
    raise RuntimeError(f"shutdown inhibitor timeout after {seconds} s: {'; '.join(previous)}")


def boot_id(ssh, timeout):
    status, output = run([*ssh, "cat /proc/sys/kernel/random/boot_id"], timeout, capture=True)
    if status:
        return None
    try:
        return uuid.UUID(output.strip())
    except ValueError as error:
        raise SystemExit(f"invalid boot ID: {output!r}") from error


def reboot(ssh, seconds):
    before = boot_id(ssh, 15)
    if before is None:
        raise SystemExit("could not read the boot ID before reboot")
    print(f"boot ID before reboot: {before}")
    if not request_reboot([*ssh, "sudo systemctl reboot"]):
        raise SystemExit(1)
    after = None
    for timeout in polls(seconds):
        try:
            after = boot_id(ssh, timeout)
        except subprocess.TimeoutExpired:
            after = None
        if after is not None and after != before:
            print(f"boot ID after reboot: {after}")
            return
    raise SystemExit(f"no new boot ID within {seconds} s (before: {before}, last: {after or 'unavailable'})")


def timeout_seconds(name, default):
    value = os.environ.get(name, str(default))
    if not value.isdecimal() or int(value) == 0:
        raise ValueError(f"{name} must be a positive number of seconds")
    return int(value)


def checked_ssh(name):
    """Return the ssh command for this VM only after its shutdown blockers have cleared."""
    ssh = ["bash", str(Path(__file__).with_name("vm.sh")), "ssh", name]
    try:
        wait_for_inhibitors(ssh, timeout_seconds("PF_VM_INHIBITOR_TIMEOUT", 300))
    except (subprocess.TimeoutExpired, OSError, ValueError, RuntimeError) as error:
        print(f"reboot check failed: {error}")
        return None
    return ssh


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "reboot"))
    parser.add_argument("name")
    args = parser.parse_args()
    ssh = checked_ssh(args.name)
    if ssh is None:
        raise SystemExit(1)
    try:
        if args.action == "reboot":
            reboot(ssh, timeout_seconds("PF_VM_BOOT_TIMEOUT", 600))
    except (subprocess.TimeoutExpired, OSError, ValueError) as error:
        raise SystemExit(f"reboot check failed: {error}") from error
