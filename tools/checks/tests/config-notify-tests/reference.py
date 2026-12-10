# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# config-notify-lint: reference begin (the writer the helper is compared with)
"""Fixture of config-notify-lint.py --tests (tools/checks/tests/run.sh): the lines with an expect
comment must be reported, no other line. This docstring names `kwriteconfig6 --notify` inside a
reference region; the marker in the last docstring below is text, not a marker. Not a program to
run."""
# config-notify-lint: reference end
import subprocess

# config-notify-lint: reference begin (the writer the helper is compared with)
REFERENCE = ["kwriteconfig6", "--notify"]
# config-notify-lint: reference end
subprocess.run(["plasma-fusion-config-write", "--file", "kwinrc", "--key", "K", "v"], check=False)
subprocess.run(["kwriteconfig6", "--notify", "--file", "kwinrc", "--key", "K", "v"], check=False)  # expect: notify-writer


def lost():
    """config-notify-lint: reference begin"""
    return subprocess.run(["kwriteconfig6", "--notify", "--key", "K", "v"], check=False)  # expect: notify-writer
# A line continued inside a string is the string's: a marker there is text, so the writer after it
# stays reported and the end has no begin.
DESCRIPTION = "text \
# config-notify-lint: reference begin\
"
subprocess.run(["kwriteconfig6", "--notify", "--file", "kwinrc", "--key", "K", "v"], check=False)  # expect: notify-writer
# config-notify-lint: reference end  # expect: notify-marker
