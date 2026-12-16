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
# The scratch trees of the checks below go however this script ends, a crashing lint included.
scratch=()
trap 'rm -rf "${scratch[@]}"' EXIT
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
# vsession below packages/, generators/, tools/, design/, scripts/ and packaging/) and nothing
# else: not what the packages install, not the lints' fixtures (the folders in tools/checks/tests; a
# script beside them, such as this one, is read). A copy of the lint in a scratch tree, one writer
# per file; the tree's physical path, as the lint reports paths below its own (a TMPDIR may be a
# symlink). A lint that fails gives "(the lint failed)" and so a FAIL line.
scope=$(cd "$(mktemp -d)" && pwd -P)
scratch+=("$scope")
mkdir -p "$scope/tools/checks"
cp "$CHECKS/config-notify-lint.py" "$CHECKS/qmlscan.py" "$scope/tools/checks/"
for f in packages/a/tests/t.sh packages/b/tests/vsession/s.sh generators/c/vsession/v.sh design/d/tests/r.py \
  tools/tests/lib/l.sh tools/vsession/x.sh tools/container/test/c.sh tools/checks/tests/driver.sh \
  scripts/tests/s.sh packaging/p/tests/p.sh \
  packages/a/main.sh tools/device/setup.sh tools/checks/tests/fixture/f.sh scripts/install.sh; do
  mkdir -p "$(dirname "$scope/$f")"
  printf 'kwriteconfig6 --notify --file kwinrc --key K v\n' >"$scope/$f"
done
want="design/d/tests/r.py generators/c/vsession/v.sh packages/a/tests/t.sh packages/b/tests/vsession/s.sh packaging/p/tests/p.sh scripts/tests/s.sh tools/checks/tests/driver.sh tools/container/test/c.sh tools/tests/lib/l.sh tools/vsession/x.sh "
got=$(python3 "$scope/tools/checks/config-notify-lint.py" --warn --tests 2>/dev/null | cut -d: -f1 | LC_ALL=C sort |
  tr '\n' ' ') || got="(the lint failed)"
if [ "$got" = "$want" ]; then
  echo "ok   config-notify-lint --tests reads the test folders and nothing else"
else
  echo "FAIL config-notify-lint --tests read: $got"
  echo "     expected: $want"
  fail=1
fi
# The allowlist's rules, in a scratch tree with its default allowlist
# (tools/checks/config-notify-allow.txt) and the lint's copy outside tools/, so that a run on tools/
# reads the test files alone. An entry holds for one line of its file: a copy of the line is
# reported (a.sh:2), and so is a second entry for a line that occurs once (line 13). Stale entries
# are reported (lines 3, 9: a file that does not exist), with a PATH only those below it. An entry
# without a reason (line 5, and line 15, the file's last, with no newline after it), a reason
# without an entry (7) and a line that is no entry (8) are reported however the lint is run, and the
# lines they name stay reported.
allow=$(cd "$(mktemp -d)" && pwd -P)
scratch+=("$allow")
mkdir -p "$allow/lib/checks" "$allow/tools/checks" "$allow/tools/tests"
cp "$CHECKS/config-notify-lint.py" "$CHECKS/qmlscan.py" "$allow/lib/checks/"
line='kwriteconfig6 --notify --file kwinrc --key K v'
for f in a b c d f g; do printf '%s\n' "$line" >"$allow/tools/tests/$f.sh"; done
printf '%s\n' "$line" >>"$allow/tools/tests/a.sh"
printf '%s\n' "tools/tests/a.sh: $line" "    listed once; a.sh has it twice" \
  "tools/tests/a.sh: kwriteconfig6 --notify --file kwinrc --key Old v" "    stale: a.sh has no such line" \
  "tools/tests/c.sh: $line" "" "    a reason without an entry" "tools/tests/d.sh $line" \
  "tools/tests/e.sh: $line" "    stale: e.sh does not exist" \
  "tools/tests/g.sh: $line" "    g.sh has the line once: this entry covers it" \
  "tools/tests/g.sh: $line" "    and this one is reported" >"$allow/tools/checks/config-notify-allow.txt"
# The last entry without a reason or a newline after it: only the check after the list's end sees it.
printf '%s' "tools/tests/f.sh: $line" >>"$allow/tools/checks/config-notify-allow.txt"
allow_run() {  # PATH...: the findings as "FILE:LINE RULE", sorted
  python3 "$allow/lib/checks/config-notify-lint.py" --warn --tests "$@" 2>/dev/null |
    sed -E 's#^.*/([^/]+):([0-9]+): ([a-z-]+) .*#\1:\2 \3#' | LC_ALL=C sort | tr '\n' ' '
}
errors="config-notify-allow.txt:5 notify-allow config-notify-allow.txt:7 notify-allow config-notify-allow.txt:8 notify-allow config-notify-allow.txt:15 notify-allow"
everything="a.sh:2 notify-writer b.sh:1 notify-writer c.sh:1 notify-writer config-notify-allow.txt:13 notify-allow config-notify-allow.txt:15 notify-allow config-notify-allow.txt:3 notify-allow config-notify-allow.txt:5 notify-allow config-notify-allow.txt:7 notify-allow config-notify-allow.txt:8 notify-allow config-notify-allow.txt:9 notify-allow d.sh:1 notify-writer f.sh:1 notify-writer "
allow_check() {  # WHAT WANT PATH...
  local what=$1 want=$2 got
  shift 2
  got=$(allow_run "$@") || got="(the lint failed)"
  if [ "$got" = "$want" ]; then
    echo "ok   config-notify-lint --tests, allowlist: $what"
  else
    echo "FAIL config-notify-lint --tests, allowlist: $what: $got"
    echo "     expected: $want"
    fail=1
  fi
}
allow_check "no PATH, as tools/build.sh runs it" "$everything"
allow_check "the PATH tools/, its tests/ folder read" "$everything" "$allow/tools"
allow_check "a PATH that leaves the stale entries out" \
  "b.sh:1 notify-writer $(printf '%s\n' $errors | paste -d' ' - - | LC_ALL=C sort | tr '\n' ' ')" "$allow/tools/tests/b.sh"
allow_check "the PATH of a listed file, with a stale entry for it" \
  "a.sh:2 notify-writer $(printf '%s\n' config-notify-allow.txt:3 notify-allow $errors | paste -d' ' - - | LC_ALL=C sort | tr '\n' ' ')" \
  "$allow/tools/tests/a.sh"
# The command line: --allow without --tests, a PATH that does not exist, an option after a PATH and
# an unknown option are usage errors (exit 2); a file that is not UTF-8 is a finding.
cli=$(cd "$(mktemp -d)" && pwd -P)
scratch+=("$cli")
printf '#!/bin/bash\ntrue\n' >"$cli/ok.sh"
printf '#!/bin/bash\n\377\376 kwriteconfig6\n' >"$cli/latin.sh"
lint_status() { local s=0; python3 "$CHECKS/config-notify-lint.py" "$@" >/dev/null 2>&1 || s=$?; printf '%s ' "$s"; }
got="$(lint_status --allow "$cli/ok.sh" "$cli/ok.sh")$(lint_status --tests "$cli/missing")$(lint_status "$cli/missing")"
got+="$(lint_status --tests "$cli/ok.sh" --warn)$(lint_status --tests --bogus "$cli/ok.sh")"
got+="$(lint_status --tests "$cli/ok.sh")$(lint_status --tests "$cli/latin.sh")$(lint_status "$cli/latin.sh")"
enc=$(python3 "$CHECKS/config-notify-lint.py" --warn --tests "$cli/latin.sh" 2>/dev/null |
  sed -E 's#^.*/([^/]+):([0-9]+): ([a-z-]+) .*#\1:\2 \3#') || enc="(the lint failed)"
# An unknown option is named as one, not taken for a PATH that does not exist.
enc+=$(python3 "$CHECKS/config-notify-lint.py" --tests --bogus "$cli/ok.sh" 2>&1 >/dev/null | grep -o ' no such option') || true
if [ "$got" = "2 2 2 2 2 0 1 1 " ] && [ "$enc" = "latin.sh:1 notify-encoding no such option" ]; then
  echo "ok   config-notify-lint: usage errors exit 2, a file that is not UTF-8 is a finding"
else
  echo "FAIL config-notify-lint command line: exit statuses $got(expected 2 2 2 2 2 0 1 1), $enc"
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
# The alarm for the Arch repository's watch (plasma-watch.yml's arch-repo job), with a fake gh.
bash "$HERE/arch-repo-alive-test.sh" || fail=1
# Documentation drift, link, packaging-label, code-width, and private-leak guard.
bash "$HERE/docs-lint-test.sh" || fail=1
exit "$fail"
