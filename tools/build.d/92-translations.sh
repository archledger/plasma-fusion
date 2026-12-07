#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Verify translatable string extraction and compile any shipped po/<lang>/<domain>.po catalogs into
# $STAGE/.local/share/locale/<lang>/LC_MESSAGES/<domain>.mo (packaging/install-tree.sh installs them
# into /usr/share/locale). Also runs the offline i18n unit & round-trip suite.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
STAGE=${STAGE:-"$ROOT/stage/home"}

python3 "$ROOT/tools/i18n/extract.py" --check

rm -rf "${STAGE:?}/.local/share/locale"
catalogs=0
langs=()
if [ -d "$ROOT/po" ]; then
  while IFS= read -r -d '' po; do
    lang=$(basename "$(dirname "$po")")
    domain=$(basename "$po" .po)
    out_dir="$STAGE/.local/share/locale/$lang/LC_MESSAGES"
    mkdir -p "$out_dir"
    msgfmt --check --strict -o "$out_dir/$domain.mo" "$po"
    catalogs=$((catalogs + 1))
    case " ${langs[*]} " in
      *" $lang "*) ;;
      *) langs+=("$lang") ;;
    esac
  done < <(find "$ROOT/po" -mindepth 2 -maxdepth 2 -type f -name '*.po' -print0 | LC_ALL=C sort -z)
fi

python3 "$ROOT/tools/i18n/tests/i18n_test.py"
echo "  translations -> $catalogs catalog(s) across ${#langs[@]} language(s)"
