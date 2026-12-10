#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
# must be reported, no other line. Shell quoting: a backslash escapes the next character outside
# quotes and inside double quotes, never inside single quotes. A # is a comment for the lint only
# where bash certainly reads one: at the line's start or after a blank or an unquoted ; & < >, not
# inside ${...}. Where it may be code the line is scanned: after ( ) | a comment is reported by
# design (marked "by design"), and @(a)#b, a case pattern's ")#", ${x// #/} and [[ =~ a|#b ]] keep
# the writer after them reported. Not a script to run.
set -euo pipefail
shopt -s extglob
printf '%s\n' "a\" # b"; kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode on # expect: notify-writer
printf '%s\n' "a\\" # kwriteconfig6 --notify in a comment after an escaped backslash
printf '%s\n' 'a\' # kwriteconfig6 --notify in a comment: a backslash in single quotes is literal
echo \# kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo finished # kwriteconfig6 --notify in a trailing comment
v=${HOME#/}; [ $# -ge 0 ] && echo "$v" a#b && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
true;# kwriteconfig6 --notify in a comment: a # after an unquoted ; starts a word
w=$(# kwriteconfig6 --notify in a comment bash reads, reported by design after ( # expect: notify-writer
  echo x)
(true)# kwriteconfig6 --notify in a comment bash reads, reported by design after ) # expect: notify-writer
echo "$w" |# kwriteconfig6 --notify in a comment bash reads, reported by design after | # expect: notify-writer
  cat
n=${#w} s=$(echo a)#b m=$((n + 1))#b; echo "$n$s$m" \;#c && x=#y && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
echo "$x" # x is "#y": ShellCheck 0.12 reads x=#y as x= and a comment, bash does not
printf '%s\n' @(a)#b; kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
v=$(case $x in a) echo x;; esac)#b; echo "$v" && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
y=${HOME// #/}; echo "$y" && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
[[ $x =~ a|#b ]] && kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference begin (counts only with --tests: what the packages install has none)
kwriteconfig6 --notify --file kwinrc --key K v # expect: notify-writer
# config-notify-lint: reference end
