#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Self-tests for tools/checks/docs-lint.py against isolated temporary repository trees: verifies
# passing fixtures, every failure rule (private-leak, board-missing, broken-link,
# unlabelled-package, code-width), --check-readme-width, and CLI usage errors.
#   bash tools/checks/tests/docs-lint-test.sh
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LINT=$(cd "$HERE/.." && pwd)/docs-lint.py

scratch=()
trap 'rm -rf "${scratch[@]}"' EXIT

make_clean_tree() {
  local dir
  dir=$(cd "$(mktemp -d)" && pwd -P)
  scratch+=("$dir")
  mkdir -p "$dir/docs/user" "$dir/docs/adr" "$dir/design/boards" "$dir/design/previews" \
    "$dir/packages/alpha" "$dir/packages/beta" "$dir/.github" "$dir/scripts"
  cat >"$dir/README.md" <<'EOF'
# Project

See [docs](docs/README.md) and [site](https://example.invalid/page).

```sh
echo "this line in README.md is intentionally longer than eighty characters to test default behavior"
```
EOF
  cat >"$dir/docs/README.md" <<'EOF'
# Documentation

- [Setup](user/SETUP.md#install)
- [ADRs](adr/)
- [Contact](mailto:test@example.invalid)

Inline code `[ignored](does-not-exist.md)` is skipped.
<!-- HTML comment [also-ignored](missing-in-comment.md) is skipped. -->

```markdown
[fenced-link](missing-in-fence.md)
```
EOF
  cat >"$dir/docs/adr/README.md" <<'EOF'
# ADRs
EOF
  cat >"$dir/docs/user/SETUP.md" <<'EOF'
# Setup

This prose paragraph line is deliberately longer than eighty characters because width only checks fenced code blocks.

```sh
12345678901234567890123456789012345678901234567890123456789012345678901234567890
```
EOF
  printf '<!-- board -->\n' >"$dir/design/boards/Main.dc.html"
  printf 'img\n' >"$dir/design/previews/Main.webp"
  cat >"$dir/design/README.md" <<'EOF'
# Design boards

<a href="previews/Main.webp"><img src="previews/Main.webp" alt="Main"></a>
<a href="boards/Main.dc.html">source</a>
EOF
  cat >"$dir/.github/labeler.yml" <<'EOF'
core:
  - changed-files:
      - any-glob-to-any-file: ["packages/alpha/**", "packages/beta/**"]
EOF
  cat >"$dir/scripts/helper" <<'EOF'
#!/bin/sh
echo "clean helper script"
EOF
  chmod 0755 "$dir/scripts/helper"
  printf '%s\n' "$dir"
}

fail=0

expect_pass() {
  local name=$1; shift
  local out status=0
  out=$(python3 "$LINT" "$@" 2>&1) || status=$?
  if [ "$status" = 0 ] && [ -z "$out" ]; then
    echo "ok   docs-lint: $name"
  else
    echo "FAIL docs-lint: $name (exit $status)"
    [ -z "$out" ] || sed 's/^/     /' <<<"$out"
    fail=1
  fi
}

expect_fail() {
  local name=$1 want_status=$2 want_pattern=$3; shift 3
  local out status=0
  out=$(python3 "$LINT" "$@" 2>&1) || status=$?
  if [ "$status" = "$want_status" ] && grep -qE -- "$want_pattern" <<<"$out"; then
    echo "ok   docs-lint: $name"
  else
    echo "FAIL docs-lint: $name (got exit $status, expected $want_status matching /$want_pattern/)"
    sed 's/^/     /' <<<"$out"
    fail=1
  fi
}

# 1. Passing clean fixture tree
clean=$(make_clean_tree)
expect_pass "clean fixture tree passes" --root "$clean" --check
expect_pass "clean fixture tree passes without explicit --check" --root "$clean"

# 2. Minimal fixture tree (no design/boards, no packages, no labeler) passes
minimal=$(cd "$(mktemp -d)" && pwd -P)
scratch+=("$minimal")
printf '# Minimal\n\nSee [self](README.md).\n' >"$minimal/README.md"
expect_pass "minimal fixture tree without optional directories passes" --root "$minimal"

# 3. Private host & agent scaffolding leak guard (all required patterns + word boundary + shebang script)
leak_cases=(
  "archledger-mount|/mnt/archledger-gp/index.md"
  "home-path|/home/wisbfime/work"
  "archhost-word|copied from archhost yesterday"
  "minihost-word|running on minihost now"
  "ssh-thinkpad|run ssh thinkpad-fedora to test"
  "agentic-workers|For agentic workers: do step 1"
  "required-subskill|REQUIRED SUB-SKILL: use X"
  "other-agents-sessions|check other agents' sessions before editing"
  "reviewer-ro1dc|reviewed by reviewer ro1dc"
)
for entry in "${leak_cases[@]}"; do
  label=${entry%%|*}
  payload=${entry#*|}
  t=$(make_clean_tree)
  printf '\n%s\n' "$payload" >>"$t/docs/README.md"
  expect_fail "leak guard catches $label in markdown" 1 '^docs/README\.md:[0-9]+: private-leak ' --root "$t"
done

# Leak inside an extensionless script with shebang
t=$(make_clean_tree)
printf 'echo /mnt/archledger-gp\n' >>"$t/scripts/helper"
expect_fail "leak guard catches leak in extensionless shebang script" 1 '^scripts/helper:3: private-leak ' --root "$t"

# Word-boundary check: substring containing archhost/minihost without boundary must not false-positive
t=$(make_clean_tree)
printf '\nThe monarchhostile and dominihosting strings are unrelated words.\n' >>"$t/docs/README.md"
expect_pass "word boundary avoids false positives on archhost/minihost substrings" --root "$t"

# 4. Design-board sync check
t=$(make_clean_tree)
printf '<!-- board -->\n' >"$t/design/boards/TabletSnap.dc.html"
expect_fail "design-board sync flags unreferenced board" 1 '^design/README\.md:1: board-missing .*TabletSnap\.dc\.html' --root "$t"

# 5. Relative Markdown & HTML link checker
t=$(make_clean_tree)
printf '\nBroken [guide](user/MISSING.md#sec).\n' >>"$t/docs/README.md"
expect_fail "broken relative markdown link fails" 1 '^docs/README\.md:[0-9]+: broken-link .*user/MISSING\.md' --root "$t"

t=$(make_clean_tree)
printf '\n[ref]: user/GONE.md\n' >>"$t/docs/README.md"
expect_fail "broken reference-style markdown link fails" 1 '^docs/README\.md:[0-9]+: broken-link .*user/GONE\.md' --root "$t"

t=$(make_clean_tree)
printf '\n<a href="previews/Nope.webp">missing</a>\n' >>"$t/design/README.md"
expect_fail "broken relative HTML href in markdown fails" 1 '^design/README\.md:[0-9]+: broken-link .*previews/Nope\.webp' --root "$t"

t=$(make_clean_tree)
printf '\n[escape](../../../../../etc/hosts)\n' >>"$t/docs/README.md"
expect_fail "relative link escaping repository root fails" 1 '^docs/README\.md:[0-9]+: broken-link ' --root "$t"

# 6. .github/labeler.yml top-level packages/* coverage check
t=$(make_clean_tree)
mkdir -p "$t/packages/unlabelled-pkg"
expect_fail "unlabelled top-level package fails" 1 '^\.github/labeler\.yml:1: unlabelled-package .*packages/unlabelled-pkg' --root "$t"

# 7. Code-block width check (> 80 chars in docs/user/*.md, and README.md with --check-readme-width)
t=$(make_clean_tree)
cat >"$t/docs/user/WIDE.md" <<'EOF'
# Wide

```sh
123456789012345678901234567890123456789012345678901234567890123456789012345678901
```
EOF
expect_fail "code-width flags 81-char code line in docs/user/" 1 '^docs/user/WIDE\.md:4: code-width ' --root "$t"

expect_fail "--check-readme-width flags >80-char code line in README.md" 1 '^README\.md:6: code-width ' \
  --root "$clean" --check-readme-width

# 8. CLI help and usage errors
help_out=$(python3 "$LINT" --help 2>&1) || fail=1
if grep -q -- '--root' <<<"$help_out"; then
  echo "ok   docs-lint: --help prints usage and exits 0"
else
  echo "FAIL docs-lint: --help output missing --root"
  fail=1
fi
expect_fail "unknown option exits 2" 2 'unknown option|unrecognized' --bogus
expect_fail "missing --root value exits 2" 2 'needs|expected|argument' --root
expect_fail "nonexistent --root exits 2" 2 'not a directory|does not exist' --root "$clean/no-such-dir"
expect_fail "unexpected positional argument exits 2" 2 'unexpected|unrecognized' "$clean"

exit "$fail"
