# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Fixture of config-notify-lint.py --tests with allow.txt (tools/checks/tests/run.sh): the lines
with an expect comment must be reported, no other line. Not a program to run."""
import subprocess

REFERENCE = ["kwriteconfig6", "--notify"]
subprocess.run(REFERENCE + ["--key", "K", "v"], check=False)
subprocess.run(["kwriteconfig6", "--notify", "--key", "K", "v"], check=False)  # expect: notify-writer
