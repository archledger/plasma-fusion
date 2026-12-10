#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
# must be reported, no other line. Shell quoting: a backslash escapes the next character outside
# quotes and inside double quotes, never inside single quotes. A # starts a comment only at the
# start of a word: after a blank, an unquoted ; & | < > or (, or a ) that closes a subshell; in $#,
# ${#v}, ${x#pat}, a#b, x=#y, \;# and after $(...) or $((...)) it is code. Not a script to run.
set -euo pipefail
printf '%s\n' "a\" # b"; kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode on # expect: notify-writer
printf '%s\n' "a\\" # kwriteconfig6 --notify in a comment after an escaped backslash
printf '%s\n' 'a\' # kwriteconfig6 --notify in a comment: a backslash in single quotes is literal
echo \# kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo finished # kwriteconfig6 --notify in a trailing comment
v=${HOME#/}; [ $# -ge 0 ] && echo "$v" a#b && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
true;# kwriteconfig6 --notify in a comment: a # after an unquoted ; starts a word
w=$(# kwriteconfig6 --notify in a comment: a # after ( starts a word
  echo x)
(true)# kwriteconfig6 --notify in a comment: a ) that closes a subshell ends the word
echo "$w" |# kwriteconfig6 --notify in a comment after a pipe
  cat
n=${#w} s=$(echo a)#b m=$((n + 1))#b; echo "$n$s$m" \;#c && x=#y && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo "$x" # x is "#y": ShellCheck 0.12 reads x=#y as x= and a comment, bash does not
