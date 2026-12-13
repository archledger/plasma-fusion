#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# arch-repo-key.sh
# Check the Arch repository public key against docs/RELEASING.md and print its fingerprint.

# The trial uses the same private directory for the checked bytes and the verification keyring.
arch_repo_key() (
  set -euo pipefail
  export LC_ALL=C GNUPGHOME="$1"
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
  doc=$root/docs/RELEASING.md
  key=$root/.github/arch-repo-signing-key.asc
  release=$root/.github/release-signing-key.asc
  error() { echo "arch-repo-key: $*" >&2; exit 1; }
  for file in "$doc" "$key" "$release"; do
    [[ -f $file && ! -L $file ]] || error "expected a regular file: $file"
  done

  line=$(grep -E '^[[:space:]]*Arch repository key:' "$doc") || error "missing repository key pin"
  pattern='^Arch repository key: `([A-F0-9]{40})`$'
  [[ $line =~ $pattern ]] || error "expected one full repository key fingerprint in $doc"
  pin=${BASH_REMATCH[1]}

  gpg=(gpg --no-options --batch --quiet --no-autostart)
  primary() {
    "${gpg[@]}" --show-keys --with-colons "$1" | awk -F: '
      $1 == "sec" || $1 == "ssb" { exit 1 }
      $1 == "pub" { count++; primary = 1 }
      $1 == "sub" { primary = 0 }
      $1 == "fpr" && primary { print $10; primary = 0 }
      END { if (count != 1) exit 1 }
    '
  }
  cp "$key" "$1/key"
  actual=$(primary "$1/key") || error "expected one public key in $key"
  [[ $actual == "$pin" ]] || error "repository key does not match $doc"
  other=$(primary "$release") || error "cannot read the release key"
  [[ -n $other && $other != "$pin" ]] || error "repository and release keys must differ"

  # A key listing can skip trailing material. Require exactly the generator's public export.
  "${gpg[@]}" --import "$1/key" || error "cannot import the repository key"
  "${gpg[@]}" --armor --export "$pin" | cmp -s - "$1/key" ||
    error "expected only the armored public key"
  echo "$pin"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  if [[ ${1-} == --help ]]; then sed -n '5,6s/^# //p' "$0"; exit 0; fi
  if (( $# )); then echo 'usage: arch-repo-key.sh' >&2; exit 2; fi
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  arch_repo_key "$tmp"
fi
