#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The own test of reduce-motion-sessions.sh, without a session: its --runner is a stand-in that
# leaves what a session would in PFV_BASE/pfv-NAME/out.
#   1. three sessions: the first dies and leaves no checks.txt, the second passes, the third has a
#      failed check. All three are reported ("(no checks.txt)" for the first, the third's FAIL
#      line), the tally says 1 of 3, the exit status is 1, and the session directory is gone;
#   2. a session directory of that name which the driver did not make stays as it was (exit 2).
# The package is the source one with the shared Motion.qml copied in, as the build does.
#
#   reduce-motion-sessions-test.sh [--work DIR]   (default <repo>/build/tests/ambient-rm-test)
# Exit status: 0 all checks passed, 1 a check failed.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../../.." && pwd)
WORK=$ROOT/build/tests/ambient-rm-test
[ "${1:-}" != --work ] || WORK=${2:?}
if [ -e "$WORK" ] && [ ! -e "$WORK/.ambient-rm-test" ]; then
  echo "$WORK exists and is not this test's work directory" >&2
  exit 1
fi
rm -rf "$WORK"
mkdir -p "$WORK/base"
touch "$WORK/.ambient-rm-test"
failed=0
check() {
  local what=$1
  shift
  if "$@"; then echo "PASS $what"; else echo "FAIL $what"; failed=$((failed + 1)); fi
}

PKG=$WORK/pkg
mkdir -p "$PKG"
cp -a "$ROOT/packages/wallpapers/org.plasmafusion.ambient/contents" \
  "$ROOT/packages/wallpapers/org.plasmafusion.ambient/metadata.json" "$PKG/"
cp "$ROOT/packages/common/Motion.qml" "$PKG/contents/ui/"

# The stand-in session: the Nth call leaves the Nth outcome (none, pass, fail).
cat >"$WORK/runner.sh" <<'EOF'
#!/bin/bash
set -eu
out=$PFV_BASE/pfv-$1/out
n=$(( $(cat "$PFV_BASE/calls" 2>/dev/null || echo 0) + 1 ))
echo "$n" >"$PFV_BASE/calls"
mkdir -p "$out"
case $n in
  1) echo "session rc=139" >"$out/scenario.log" ;;
  2) printf 'PASS one\nPASS two\n' >"$out/checks.txt"
     printf 'scenario rc=0\nsession rc=0\n' >"$out/scenario.log" ;;
  *) printf 'PASS one\nFAIL its change notification is on the bus (0)\n' >"$out/checks.txt"
     printf 'scenario rc=0\nsession rc=0\n' >"$out/scenario.log" ;;
esac
EOF
chmod +x "$WORK/runner.sh"
driver() {
  env PFV_BASE="$WORK/base" PFV_VSLOT=none bash "$HERE/reduce-motion-sessions.sh" \
    --package "$PKG" --load host --name ambient-rm-unit --runner "$WORK/runner.sh" "$@"
}

# 1.
set +e
driver --sessions 3 --work "$WORK/run1" >"$WORK/run1.out" 2>&1
rc=$?
set -e
sed 's/^/    /' "$WORK/run1.out"
check "the driver exits 1 when a session did not pass (exit $rc)" [ "$rc" = 1 ]
check "  it ran all three sessions ($(cat "$WORK/base/calls"))" [ "$(cat "$WORK/base/calls")" = 3 ]
check "  the first is reported as not run to the end" \
  grep -q '^session 1: did not run to the end' "$WORK/run1.out"
check "  without its checks" grep -qx '    (no checks.txt)' "$WORK/run1.out"
check "  the second passed" grep -qx 'session 2: passed' "$WORK/run1.out"
check "  the third failed, with its failed check" \
  grep -qx '    FAIL its change notification is on the bus (0)' "$WORK/run1.out"
check "  the tally is made" grep -qx '1 of 3 sessions passed' "$WORK/run1/summary.txt"
check "  and the session directory is gone" [ ! -e "$WORK/base/pfv-ambient-rm-unit" ]

# 2.
mkdir -p "$WORK/base/pfv-ambient-rm-unit/home"
echo keep >"$WORK/base/pfv-ambient-rm-unit/home/file"
set +e
driver --sessions 1 --work "$WORK/run2" >"$WORK/run2.out" 2>&1
rc=$?
set -e
check "a session directory the driver did not make is refused (exit $rc)" [ "$rc" = 2 ]
check "  and left as it was" grep -qx keep "$WORK/base/pfv-ambient-rm-unit/home/file"

# A run in progress holds its locks: a second run with the same work directory or session name is
# refused before it deletes anything (the lock is held here, as the first run would hold it).
mkdir -p "$WORK/run3"
touch "$WORK/run3/.ambient-reduce-motion" "$WORK/run3/result"
exec 7>"$WORK/run3.lock"
flock 7
set +e
driver --sessions 1 --work "$WORK/run3" --name ambient-rm-unit3 >"$WORK/run3.out" 2>&1
rc=$?
set -e
exec 7>&-
check "a second run on a work directory in use is refused (exit $rc)" \
  grep -q 'another run uses' "$WORK/run3.out"
check "  and the first run's results are left" [ -e "$WORK/run3/result" ]
exec 7>"$WORK/base/pfv-ambient-rm-unit4.lock"
flock 7
set +e
driver --sessions 1 --work "$WORK/run4" --name ambient-rm-unit4 >"$WORK/run4.out" 2>&1
rc=$?
set -e
exec 7>&-
check "a second run with a session name in use is refused (exit $rc)" \
  grep -q 'another run uses' "$WORK/run4.out"
mkdir -p "$WORK/run5"
touch "$WORK/run5/.ambient-reduce-motion" "$WORK/run5/result"
exec 7>"$WORK/run5.lock"
flock 7
set +e
driver --sessions 1 --work "$WORK/run5//" --name ambient-rm-unit5 >"$WORK/run5.out" 2>&1
rc=$?
set -e
exec 7>&-
check "a work directory given with trailing slashes takes the same lock (exit $rc)" \
  grep -q 'another run uses' "$WORK/run5.out"
check "  and the first run's results are left" [ -e "$WORK/run5/result" ]

if [ "$failed" -gt 0 ]; then
  echo "reduce-motion-sessions-test: $failed check(s) failed (work files in $WORK)"
  exit 1
fi
rm -rf "$WORK"
echo "reduce-motion-sessions-test: all checks passed"
