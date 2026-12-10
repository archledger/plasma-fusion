#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Self-test of the lints in tools/checks/: each fixture marks the lines a lint must report with
# "expect: RULE"; the lint must report exactly those (file, line, rule) and nothing else.
#   tools/checks/tests/run.sh
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CHECKS=$(cd "$HERE/.." && pwd)
fail=0
compare() {  # NAME DIR COMMAND...
  local name=$1 dir=$2; shift 2
  local want got
  # Fixtures are QML; config-notify's are shell, Python and JavaScript too, and an allowlist (.txt).
  want=$(grep -rnoE --include='*.qml' --include='*.sh' --include='*.py' --include='*.js' --include='*.txt' \
    'expect: [a-z-]+' "$dir" |
    sed -E 's#^.*/([^/]+):([0-9]+):expect: #\1:\2 #' | sort)
  got=$("$@" "$dir" 2>/dev/null | sed -E 's#^.*/([^/]+):([0-9]+): ([a-z-]+) .*#\1:\2 \3#' | sort || true)
  if [ "$want" = "$got" ]; then
    echo "ok   $name ($(printf '%s\n' "$want" | grep -c .) findings as expected)"
  else
    echo "FAIL $name"; diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/     /' || true
    fail=1
  fi
}
compare motion-lint "$HERE/motion" bash "$CHECKS/motion-lint.sh" --warn
compare a11y-lint "$HERE/a11y" python3 "$CHECKS/a11y-lint.py" --warn
compare id-scope-lint "$HERE/idscope" python3 "$CHECKS/id-scope-lint.py" --warn
compare config-notify-lint "$HERE/config-notify" python3 "$CHECKS/config-notify-lint.py" --warn
# --tests: a use of the old writer is reported unless the allowlist names its file and line; an
# entry that matches nothing, or has no reason, is reported in the allowlist.
compare config-notify-lint-tests "$HERE/config-notify-tests" python3 "$CHECKS/config-notify-lint.py" --warn --tests \
  --allow "$HERE/config-notify-tests/allow.txt"
# config-notify-lint --tests without a path reads the test folders of a tree (named tests, test or
# vsession below packages/, generators/, tools/ and design/) and nothing else: not what the
# packages install, not the lints' fixtures (the folders in tools/checks/tests; a script beside
# them, such as this one, is read). A copy of the lint in a scratch tree, one writer per file; the
# tree's physical path, as the lint reports paths below its own (a TMPDIR may be a symlink).
scope=$(cd "$(mktemp -d)" && pwd -P)
mkdir -p "$scope/tools/checks"
cp "$CHECKS/config-notify-lint.py" "$CHECKS/qmlscan.py" "$scope/tools/checks/"
for f in packages/a/tests/t.sh packages/b/tests/vsession/s.sh generators/c/vsession/v.sh design/d/tests/r.py \
  tools/tests/lib/l.sh tools/vsession/x.sh tools/container/test/c.sh tools/checks/tests/driver.sh \
  packages/a/main.sh tools/device/setup.sh tools/checks/tests/fixture/f.sh scripts/tests/s.sh; do
  mkdir -p "$(dirname "$scope/$f")"
  printf 'kwriteconfig6 --notify --file kwinrc --key K v\n' >"$scope/$f"
done
want="design/d/tests/r.py generators/c/vsession/v.sh packages/a/tests/t.sh packages/b/tests/vsession/s.sh tools/checks/tests/driver.sh tools/container/test/c.sh tools/tests/lib/l.sh tools/vsession/x.sh "
got=$(python3 "$scope/tools/checks/config-notify-lint.py" --warn --tests 2>/dev/null | cut -d: -f1 | sort | tr '\n' ' ')
rm -rf "$scope"
if [ "$got" = "$want" ]; then
  echo "ok   config-notify-lint --tests reads the test folders and nothing else"
else
  echo "FAIL config-notify-lint --tests read: $got"
  echo "     expected: $want"
  fail=1
fi
# The allowlist's own rules, in a scratch tree with the lint's copy and its default allowlist
# (tools/checks/config-notify-allow.txt): an entry holds for its file only; an entry without a
# reason, a reason without an entry and a line that is no entry are reported, and the lines such
# entries name stay reported.
allow=$(cd "$(mktemp -d)" && pwd -P)
mkdir -p "$allow/tools/checks" "$allow/tools/tests"
cp "$CHECKS/config-notify-lint.py" "$CHECKS/qmlscan.py" "$allow/tools/checks/"
line='kwriteconfig6 --notify --file kwinrc --key K v'
for f in a b c d; do printf '%s\n' "$line" >"$allow/tools/tests/$f.sh"; done
printf '%s\n' "tools/tests/a.sh: $line" "    listed with a reason" "tools/tests/c.sh: $line" "" \
  "    a reason without an entry" "tools/tests/d.sh $line" >"$allow/tools/checks/config-notify-allow.txt"
want="b.sh:1 notify-writer c.sh:1 notify-writer config-notify-allow.txt:3 notify-allow config-notify-allow.txt:5 notify-allow config-notify-allow.txt:6 notify-allow d.sh:1 notify-writer "
got=$(python3 "$allow/tools/checks/config-notify-lint.py" --warn --tests 2>/dev/null |
  sed -E 's#^.*/([^/]+):([0-9]+): ([a-z-]+) .*#\1:\2 \3#' | LC_ALL=C sort | tr '\n' ' ')
# A PATH given: the entries of other files are not stale (a.sh's), the list's own errors still count.
want1="b.sh:1 notify-writer config-notify-allow.txt:3 notify-allow config-notify-allow.txt:5 notify-allow config-notify-allow.txt:6 notify-allow "
got1=$(python3 "$allow/tools/checks/config-notify-lint.py" --warn --tests "$allow/tools/tests/b.sh" 2>/dev/null |
  sed -E 's#^.*/([^/]+):([0-9]+): ([a-z-]+) .*#\1:\2 \3#' | LC_ALL=C sort | tr '\n' ' ')
rm -rf "$allow"
if [ "$got" = "$want" ] && [ "$got1" = "$want1" ]; then
  echo "ok   config-notify-lint --tests: the allowlist's entries hold for their file, its errors are reported"
else
  echo "FAIL config-notify-lint --tests with an allowlist: $got | with a PATH: $got1"
  echo "     expected: $want | with a PATH: $want1"
  fail=1
fi
# Qt's QML compiler decides qml-compile. Without one (exit 3) the check is skipped, unless
# PF_QML_COMPILE=require (CI's newest-Qt job); the fixture Qt 6.12 rejects needs Qt 6.12 or later.
compiler=$(bash "$CHECKS/qml-compile.sh" --compiler 2>/dev/null) && found=0 || found=$?
case $found in
  0)
    compare qml-compile "$HERE/qmlcompile" bash "$CHECKS/qml-compile.sh" --warn
    version=${compiler##* }
    if [ "$(printf '%s\n' 6.12 "$version" | sort -V | head -n 1)" = 6.12 ]; then
      compare qml-compile-qt612 "$HERE/qmlcompile-qt612" bash "$CHECKS/qml-compile.sh" --warn
    else
      echo "skip qml-compile-qt612 (Qt's QML compiler $version is older than 6.12)"
    fi
    ;;
  3)
    if [ "${PF_QML_COMPILE:-}" = require ]; then
      echo "FAIL qml-compile (no Qt QML compiler, and PF_QML_COMPILE=require)"
      fail=1
    else
      echo "skip qml-compile (no Qt QML compiler: qmlcachegen)"
    fi
    ;;
  *)
    echo "FAIL qml-compile (qml-compile.sh --compiler exited $found)"
    fail=1
    ;;
esac
# Wrong input fails loudly, with or without a compiler: a path that does not exist is an error, and
# an override that is not a compiler counts as no compiler (exit 3), not a silent abort.
status=0
bash "$CHECKS/qml-compile.sh" "$HERE/qmlcompile/missing" >/dev/null 2>&1 || status=$?
if [ "$status" = 2 ]; then
  echo "ok   qml-compile rejects a missing path"
else
  echo "FAIL qml-compile on a missing path exited $status, not 2"
  fail=1
fi
status=0
PF_QMLCACHEGEN=/nonexistent/qmlcachegen bash "$CHECKS/qml-compile.sh" --compiler >/dev/null 2>&1 ||
  status=$?
if [ "$status" = 3 ]; then
  echo "ok   qml-compile treats an unusable PF_QMLCACHEGEN as no compiler"
else
  echo "FAIL qml-compile with an unusable PF_QMLCACHEGEN exited $status, not 3"
  fail=1
fi
exit "$fail"
