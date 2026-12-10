# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
must be reported, no other line. In Python a backslash escapes inside both kinds of quotes, a #
outside quotes starts a comment wherever it stands, also right after code, and a triple-quoted
string may span lines: its text is code, a # after its closing quotes a comment. Not a program to
run."""
import subprocess

subprocess.run(["printf", "%s", 'it\'s # x', "kwriteconfig6", "--notify"], check=False)  # expect: notify-writer
subprocess.run(["printf", "%s", "a\\"], check=False)  # kwriteconfig6 --notify in a comment
subprocess.run(["printf", "%s", 'a\\'], check=False)  # kwriteconfig6 --notify in a comment
x = 1# kwriteconfig6 --notify in a comment that follows code without a blank
print(x)# kwriteconfig6 --notify in a comment right after a call
ARGS = [["a"],# kwriteconfig6 --notify in a comment inside a list
        ["b"]]
subprocess.run(["printf", "a#b", "kwriteconfig6", "--notify"], check=False)# expect: notify-writer
SCRIPT = """
v=${1#x}; kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
"""  # kwriteconfig6 --notify in a comment after the closing triple quote
