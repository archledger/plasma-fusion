#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" STAGE="$tmp/stage" PF_LINTS=off
mkdir -p "$tmp/tools/build.d" "$tmp/tools/checks"
cp "$(dirname "$0")/../build.sh" "$tmp/tools/"
cd "$tmp"

# Like dragshelf, one name selects both a helper and a widget.
for script in 10-pair 20-other 30-pair 40-last-part; do
  printf 'echo %s >> %q\n' "$script" "$tmp/ran" > "tools/build.d/$script.sh"
done
printf 'touch %q\n' "$tmp/checked" > tools/checks/motion-lint.sh

reject() {
  if bash tools/build.sh "$@" 2>error; then
    echo "Accepted invalid selection: $*" >&2
    exit 1
  fi
  grep -Fq -- "unknown part '${!#}'" error
  [[ ! -e stage && ! -e checked && ! -e ran ]]
}
reject pair missing
reject 'last-*'
reject ''
PF_LINTS=fail reject missing

bash tools/build.sh last-part pair pair
diff -u <(printf '%s\n' 10-pair 30-pair 40-last-part) ran
: > ran
bash tools/build.sh
diff -u <(printf '%s\n' 10-pair 20-other 30-pair 40-last-part) ran
