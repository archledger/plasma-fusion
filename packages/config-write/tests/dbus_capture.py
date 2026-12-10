# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""A private session bus and a recorder of its signals, for the config-write tests.

PrivateBus starts a dbus-daemon of its own (never the user's bus) on a socket in a scratch
directory. Monitor records the signals it matches with dbus-monitor --pcap; Monitor.between()
returns them as Signal tuples: object path, interface, member, signature and the body's bytes,
read from the message itself (the D-Bus wire format), so two signals compare byte for byte.

Marks (signals of this module's own interface, sent with busctl) divide the capture. A mark that
mark() returned has been recorded, so whatever is sent after that call is recorded after it: a
begin mark is a sound boundary. An end mark is not: dbus-daemon gives no order between
connections, so a writer's signal sent just before a mark can be recorded after it. A check that
expects signals therefore waits for them (wait_for()); a check that expects none can only settle
(settle()), which narrows that window and does not close it.
"""

import collections
import os
import signal
import struct
import subprocess
import time

Signal = collections.namedtuple("Signal", "path interface member signature body")

MARK_PATH = "/org/plasmafusion/ConfigWriteTest"
MARK_IFACE = "org.plasmafusion.ConfigWriteTest"


class PrivateBus:
    def __init__(self, directory):
        self.socket = os.path.join(directory, "bus")
        self.address = "unix:path=" + self.socket
        self.proc = subprocess.Popen(
            ["dbus-daemon", "--session", "--nofork", "--nopidfile", "--address=" + self.address],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            if os.path.exists(self.socket):
                return
            time.sleep(0.05)
        self.close()
        raise RuntimeError("dbus-daemon did not start")

    def close(self):
        if self.proc.poll() is None:
            self.proc.terminate()
            self.proc.wait(timeout=5)


def _align(pos, n):
    return (pos + n - 1) // n * n


def parse_message(buf):
    """(message type, Signal) of one D-Bus message."""
    endian = "<" if buf[0:1] == b"l" else ">"
    body_len, _serial, fields_len = struct.unpack(endian + "III", buf[4:16])
    pos, end = 16, 16 + fields_len
    fields = {}
    while pos < end:
        pos = _align(pos, 8)
        code, slen = buf[pos], buf[pos + 1]
        sig = buf[pos + 2:pos + 2 + slen].decode()
        pos += 3 + slen
        if sig in ("s", "o"):
            pos = _align(pos, 4)
            (n,) = struct.unpack(endian + "I", buf[pos:pos + 4])
            fields[code] = buf[pos + 4:pos + 4 + n].decode("utf-8", "replace")
            pos += 5 + n
        elif sig == "g":
            n = buf[pos]
            fields[code] = buf[pos + 1:pos + 1 + n].decode()
            pos += 2 + n
        elif sig == "u":
            pos = _align(pos, 4) + 4
        else:
            raise ValueError("unexpected header field type " + sig)
    start = _align(end, 8)
    return buf[1], Signal(fields.get(1), fields.get(2), fields.get(3), fields.get(8, ""),
                          bytes(buf[start:start + body_len]))


def decode_saay(body):
    """{group: [key, ...]} of a little-endian a{saay} body, for messages."""
    out, pos = {}, 0
    (alen,) = struct.unpack("<I", body[0:4])
    pos = _align(4, 8)
    end = pos + alen
    while pos < end:
        pos = _align(pos, 8)
        (n,) = struct.unpack("<I", body[pos:pos + 4])
        group = body[pos + 4:pos + 4 + n].decode("utf-8", "replace")
        pos = _align(pos + 5 + n, 4)
        (klen,) = struct.unpack("<I", body[pos:pos + 4])
        pos += 4
        kend, keys = pos + klen, []
        while pos < kend:
            pos = _align(pos, 4)
            (bl,) = struct.unpack("<I", body[pos:pos + 4])
            keys.append(body[pos + 4:pos + 4 + bl].decode("utf-8", "replace"))
            pos += 4 + bl
        out[group] = keys
    return out


class Monitor:
    """dbus-monitor --pcap on BUS for the kconfig notifications and this test's own marks."""

    def __init__(self, bus, path, env):
        self.bus, self.path, self.env = bus, path, env
        self.out = open(path, "wb")
        self.proc = subprocess.Popen(
            ["dbus-monitor", "--address", bus.address, "--pcap",
             "type='signal',interface='org.kde.kconfig.notify'",
             "type='signal',interface='%s'" % MARK_IFACE],
            stdout=self.out, stderr=subprocess.DEVNULL, env=env)
        self.marks = 0
        self._wait_ready(timeout=10)

    def _send(self, text):
        """Send a numbered mark; returns (number, text as recorded)."""
        self.marks += 1
        text = "%d %s" % (self.marks, text)
        subprocess.run(["busctl", "--user", "emit", "--", MARK_PATH, MARK_IFACE, "Mark", "s", text],
                       env=self.env, check=True)
        return self.marks, text

    def _recorded(self, text, timeout):
        deadline = time.monotonic() + timeout
        while True:
            if any(m == text for m, _ in self.records()):
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.02)

    def _wait_ready(self, timeout):
        """dbus-monitor subscribes some time after it starts; a mark sent before that is never
        recorded. Send "ready" marks until one is, within TIMEOUT seconds."""
        deadline = time.monotonic() + timeout
        while True:
            _, text = self._send("ready")
            if self._recorded(text, min(0.5, max(0.0, deadline - time.monotonic()))):
                return
            if time.monotonic() >= deadline:
                raise RuntimeError("dbus-monitor recorded no mark within %d s" % timeout)

    def mark(self, text, timeout=5.0):
        """Send a mark and wait until the monitor has recorded it; returns its number. Whatever is
        sent after this returns is recorded after the mark (see the module's comment)."""
        number, text = self._send(text)
        if not self._recorded(text, timeout):
            raise RuntimeError("the monitor did not record the mark " + repr(text))
        return number

    def wait_for(self, first, count, timeout, path=None):
        """Wait until COUNT kconfig signals (on PATH, if given) are recorded after the mark FIRST;
        True when they are, False at TIMEOUT seconds."""
        deadline = time.monotonic() + timeout
        while True:
            if len([s for s in self.between(first) if path is None or s.path == path]) >= count:
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.02)

    def settle(self, seconds=0.2):
        """The end of a window after a writer that has exited; returns a mark's number for
        between(). The writer flushed its signal before it exited, before the marks' connections
        existed, so dbus-daemon dispatches it first in practice, but nothing orders two
        connections: a mark, SECONDS more, and a second mark, which is the end. A signal held
        longer than that would still be missed, so a window that must hold nothing is checked
        only as far as that goes."""
        self.mark("settle")
        time.sleep(seconds)
        return self.mark("end")

    def records(self):
        """[(mark text or None, Signal)] in the order the bus delivered them."""
        data = open(self.path, "rb").read()
        if len(data) < 24:
            return []
        endian = "<" if data[:4] in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1") else ">"
        out, pos = [], 24
        while pos + 16 <= len(data):
            (incl,) = struct.unpack(endian + "I", data[pos + 8:pos + 12])
            pos += 16
            if pos + incl > len(data):
                break
            mtype, sig = parse_message(data[pos:pos + incl])
            pos += incl
            if mtype != 4:
                continue
            if sig.interface == MARK_IFACE:
                (n,) = struct.unpack("<I", sig.body[:4])
                out.append((sig.body[4:4 + n].decode(), sig))
            elif sig.interface == "org.kde.kconfig.notify":
                out.append((None, sig))
        return out

    def between(self, first, last=None):
        """The kconfig signals between the marks numbered FIRST and LAST (without LAST: all after
        FIRST so far; dbus-monitor writes each message as it comes)."""
        inside, out = False, []
        for text, sig in self.records():
            if text is not None:
                number = int(text.split(" ", 1)[0])
                if number == first:
                    inside = True
                elif number == last:
                    break
            elif inside:
                out.append(sig)
        return out

    def close(self):
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGINT)
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        self.out.close()
