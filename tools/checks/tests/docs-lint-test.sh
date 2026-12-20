#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Self-tests for tools/checks/docs-lint.py against isolated temporary repository trees: verifies
# passing fixtures, every failure rule (private-leak, board-missing, broken-link,
# unlabelled-package, code-width, qml-exec-count), --check-readme-width, and CLI usage errors.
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
<picture>
  <source srcset="previews/Main.webp 1x, https://example.invalid/Main.webp 2x">
  <img src="previews/Main.webp" alt="Main">
</picture>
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

printf 'img\n' >"$minimal/Main.webp"
printf '<picture><source srcset="Main.webp 1x, Gone.webp 2x"><img src="Main.webp"></picture>\n' >"$minimal/README.md"
expect_fail "missing second picture source fails" 1 '^README\.md:1: broken-link .*Gone\.webp' --root "$minimal"

printf '[![badge](Main.webp)](MISSING)\n' >"$minimal/README.md"
expect_fail "missing link around a badge fails" 1 '^README\.md:1: broken-link .*MISSING' --root "$minimal"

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

# 9. Installed offline handbook links (packaging/install-tree.sh)
REPO_ROOT=$(cd "$HERE/../../.." && pwd)
inst_tmp=$(mktemp -d)
scratch+=("$inst_tmp")
stub_stage="$inst_tmp/stage"
stub_ply="$inst_tmp/plymouth"
stub_sddm="$inst_tmp/sddm"
stub_dest="$inst_tmp/destdir"
mkdir -p \
  "$stub_stage/.local/share/color-schemes" \
  "$stub_stage/.local/share/plasma/look-and-feel" \
  "$stub_stage/.local/share/plasma/desktoptheme" \
  "$stub_stage/.local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui/services" \
  "$stub_stage/.local/share/plasma/shells" \
  "$stub_stage/.local/share/plasma/layout-templates" \
  "$stub_stage/.local/share/plasma/wallpapers" \
  "$stub_stage/.local/share/icons" \
  "$stub_stage/.local/share/aurorae/themes" \
  "$stub_stage/.local/share/wallpapers" \
  "$stub_stage/.local/share/kwin/tabbox" \
  "$stub_stage/.local/share/kwin/scripts" \
  "$stub_stage/.local/share/konsole" \
  "$stub_stage/.local/share/org.kde.syntax-highlighting/themes" \
  "$stub_stage/.local/share/fonts/plasma-fusion" \
  "$stub_stage/.local/share/plasma-fusion/backgrounds" \
  "$stub_stage/.local/share/plasma-fusion/pen" \
  "$stub_stage/.local/share/plasma-fusion/powerfx" \
  "$stub_stage/.local/share/plasma-fusion/appicons" \
  "$stub_stage/.local/share/plasma-fusion/compat" \
  "$stub_stage/.local/share/polkit-1/actions" \
  "$stub_stage/.local/libexec/plasma-fusion" \
  "$stub_stage/.config" \
  "$stub_ply" "$stub_sddm" "$stub_dest"
printf 'stub\n' >"$stub_ply/plasma-fusion.plymouth"
printf 'stub\n' >"$stub_sddm/metadata.desktop"
printf '/usr/libexec/plasma-fusion/plasma-fusion-charge-limit\n' \
  >"$stub_stage/.local/share/polkit-1/actions/org.plasmafusion.charge-limit.policy"
printf '/usr/libexec/plasma-fusion/ /usr/share/polkit-1/actions/\n' \
  >"$stub_stage/.local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui/services/ChargeLimit.qml"
printf '"/usr/share/applications/org.kde.plasma.keyboard.desktop"\n' \
  >"$stub_stage/.local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui/services/TabletPolicy.qml"

if (cd "$REPO_ROOT" && bash packaging/install-tree.sh \
    --stage "$stub_stage" --plymouth "$stub_ply" --sddm "$stub_sddm" \
    --destdir "$stub_dest" --prefix /usr >/dev/null); then
  inst_docs="$stub_dest/usr/share/plasma-fusion/docs"
  expect_pass "all installed handbook links resolve" --root "$inst_docs" --check-readme-width
  # A live URL also passes the link check, but must not replace a bundled guide or picture.
  if python3 -B - "$REPO_ROOT" "$inst_docs" <<'PY'
from pathlib import Path
import re
import sys

source, installed = map(Path, sys.argv[1:])
tag = "v" + (source / "VERSION").read_text().strip()
repo = "https://github.com/archledger/plasma-fusion"
readme = (installed / "README.md").read_text(encoding="utf-8")
for link in ("](INDEX.md)", "](user/SETUP.md)", "](user/TROUBLESHOOTING.md#login-safe-mode)",
             "](security/release-signing-key.asc)",
             'srcset="assets/', 'src="assets/screenshots/', 'href="assets/screenshots/',
             f"{repo}/tree/{tag}/packaging", f"{repo}/blob/{tag}/COPYING"):
    if link not in readme:
        sys.exit(f"installed README.md missing {link}")
if "](README.md)" not in (installed / "INDEX.md").read_text(encoding="utf-8"):
    sys.exit("installed INDEX.md missing link back to README.md")
previews = f'https://raw.githubusercontent.com/archledger/plasma-fusion/{tag}/design/previews/'
if f'src="{previews}' not in (installed / "design/README.md").read_text(encoding="utf-8"):
    sys.exit("installed design previews need raw images from the release tag")
examples = re.compile(r"^```.*?^```", re.MULTILINE | re.DOTALL)
if examples.findall(readme) != examples.findall((source / "README.md").read_text(encoding="utf-8")):
    sys.exit("packaging changed a README.md code example")
PY
  then
    echo "ok   docs-lint: installed README keeps local content, pinned sources and code examples"
  else
    echo "FAIL docs-lint: installed README targets or code examples"
    fail=1
  fi
else
  echo "FAIL docs-lint: install-tree.sh failed on stub stage"
  fail=1
fi

# 10. QML plasma5support executable caller count drift guard
make_qml_exec_tree() {
  local dir
  dir=$(make_clean_tree)
  mkdir -p "$dir/docs/security" "$dir/packages/alpha/contents/ui" "$dir/packages/beta/contents/ui" \
    "$dir/packages/alpha/tests"
  cat >"$dir/packages/alpha/contents/ui/A.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource { engine: "executable" }
EOF
  cat >"$dir/packages/beta/contents/ui/B.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource { engine: 'executable' }
EOF
  # Non-executable plasma5support engine and tests/ QML fixtures must not be counted.
  cat >"$dir/packages/alpha/contents/ui/Weather.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource { engine: "weather" }
EOF
  cat >"$dir/packages/alpha/tests/Fixture.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource { engine: "executable" }
EOF
  cat >"$dir/docs/security/AUDIT-GUIDE.md" <<'EOF'
### Tier 3 (100 lines + 2 QML files)

| `plasma5support` `executable` callers | 2 QML files (`alpha`, `beta`) | — | Shell |

For each of the 2 files, verify quoting.
EOF
  cat >"$dir/docs/SECURITY-ASSURANCE.md" <<'EOF'
| **Tier 3** | `plasma5support` `executable` callers (2 QML files) | User | Guard |

- Two QML files pass commands through Plasma's `plasma5support` `executable` data engine.
EOF
  printf '%s\n' "$dir"
}

t=$(make_qml_exec_tree)
expect_pass "matching QML plasma5support executable caller count passes" --root "$t"

t=$(make_qml_exec_tree)
sed -i 's/2 QML files/1 QML files/' "$t/docs/security/AUDIT-GUIDE.md"
expect_fail "stale numeric QML caller count in AUDIT-GUIDE.md fails" 1 \
  '^docs/security/AUDIT-GUIDE\.md:[0-9]+: qml-exec-count ' --root "$t"

t=$(make_qml_exec_tree)
sed -i 's/For each of the 2 files/For each of the 1 files/' "$t/docs/security/AUDIT-GUIDE.md"
expect_fail "stale checklist QML caller count in AUDIT-GUIDE.md fails" 1 \
  '^docs/security/AUDIT-GUIDE\.md:[0-9]+: qml-exec-count ' --root "$t"

t=$(make_qml_exec_tree)
sed -i 's/Two QML files/Eleven QML files/' "$t/docs/SECURITY-ASSURANCE.md"
expect_fail "stale word-form QML caller count in SECURITY-ASSURANCE.md fails" 1 \
  '^docs/SECURITY-ASSURANCE\.md:[0-9]+: qml-exec-count ' --root "$t"

t=$(make_qml_exec_tree)
printf '# Security assurance case\n\nNo count mentioned here.\n' >"$t/docs/SECURITY-ASSURANCE.md"
expect_fail "missing QML caller count in SECURITY-ASSURANCE.md fails" 1 \
  '^docs/SECURITY-ASSURANCE\.md:1: qml-exec-count ' --root "$t"

# Comment-aware QML caller detection: commented-out executable bindings must be ignored,
# while bindings separated by inline comments must still be detected (tested separately so
# a false positive and false negative can never cancel each other out).
t=$(make_qml_exec_tree)
cat >"$t/packages/alpha/contents/ui/Weather.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource {
    // engine: "executable"
    /* engine: 'executable' */
    engine: "weather"
}
EOF
expect_pass "commented-out executable binding is ignored" --root "$t"

t=$(make_qml_exec_tree)
cat >"$t/packages/beta/contents/ui/B.qml" <<'EOF'
import org.kde.plasma.plasma5support as P5Support
P5Support.DataSource { engine /* inline comment */ : "executable" }
EOF
expect_pass "comment-separated executable binding is detected" --root "$t"

# Singular one-caller boundary: "1 QML file", "One QML file", and "For each of the 1 file".
t=$(make_qml_exec_tree)
rm -f "$t/packages/beta/contents/ui/B.qml"
cat >"$t/docs/security/AUDIT-GUIDE.md" <<'EOF'
### Tier 3 (100 lines + 1 QML file)

| `plasma5support` `executable` callers | 1 QML file (`alpha`) | — | Shell |

For each of the 1 file, verify quoting.
EOF
cat >"$t/docs/SECURITY-ASSURANCE.md" <<'EOF'
| **Tier 3** | `plasma5support` `executable` callers (1 QML file) | User | Guard |

- One QML file passes commands through Plasma's `plasma5support` `executable` data engine.
EOF
expect_pass "singular QML caller count (1 QML file / One QML file) passes" --root "$t"

exit "$fail"
