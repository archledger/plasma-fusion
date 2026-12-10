# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
must be reported, no other line. In Python a backslash escapes inside both kinds of quotes. Not a
program to run."""
import subprocess

subprocess.run(["printf", "%s", 'it\'s # x', "kwriteconfig6", "--notify"], check=False)  # expect: notify-writer
subprocess.run(["printf", "%s", "a\\"], check=False)  # kwriteconfig6 --notify in a comment
subprocess.run(["printf", "%s", 'a\\'], check=False)  # kwriteconfig6 --notify in a comment
