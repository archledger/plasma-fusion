#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Stamp scripts/install.sh for a release (docs/RELEASING.md): the version, the tested Plasma series
# (packaging/tested-plasma.txt), the Fedora releases Copr builds, the Ubuntu series the PPA builds
# and the .deb targets the release carries. An unstamped installer refuses to run. --full-fedora,
# optional, selects the Full Fedora releases (ADR 0001). The default empty list refuses --full
# on Fedora. Stamp one KWin EVR per target from the spec, or none for an unpinned spec.
# --full-pin overrides the EVR for a single target. The plan compares it with stock KWin (#198).
# --full-repo, optional, stamps the full profile's Copr project (OWNER/NAME, default
# archledger/plasma-fusion-full); the release tests name a candidate's own project, so the live one
# never carries a candidate. --full-arch, optional, offers --full on Arch; without it the installer
# refuses --full there. --full-arch-repo, optional, stamps the Arch repository as SECTION=URL, the
# pacman.conf section and Server line --full adds (default: the live plasma-fusion-full section);
# the release tests name their candidates section and server.
#
#   packaging/stamp-installer.sh --copr "44 45" --ppa "stonking" --deb "neon testing" [--full-fedora "44"]
#     [--full-pin 6.8.2-3.fc44.pf5] [--full-repo OWNER/NAME]
#     [--full-arch] [--full-arch-repo SECTION=URL] OUTPUT
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPR='' PPA='' DEB='' FULLF='' FULLREPO=archledger/plasma-fusion-full OUT=''
FULLARCH='' FULLARCHREPO=plasma-fusion-full=https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download
# An explicit --full-pin overrides the spec for a single-release trial.
unset FULLPIN
while [ $# -gt 0 ]; do
  case $1 in
    --copr) COPR=$2; shift ;;
    --ppa) PPA=$2; shift ;;
    --deb) DEB=$2; shift ;;
    --full-fedora) FULLF=$2; shift ;;
    --full-pin) FULLPIN=$2; shift ;;
    --full-repo) FULLREPO=$2; shift ;;
    --full-arch) FULLARCH=1 ;;
    --full-arch-repo) FULLARCHREPO=$2; shift ;;
    -h|--help) sed -n '5,/^[^#]/{ /^#/p; }' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) OUT=$1 ;;
  esac
  shift
done
[ -n "$OUT" ] || { echo "no output file" >&2; exit 2; }
version=$("$ROOT/packaging/version.sh" --plain)
series=$(grep -v '^[[:space:]]*#' "$ROOT/packaging/tested-plasma.txt" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')
for v in "$COPR" "$PPA" "$DEB" "$series"; do
  [[ $v =~ ^[a-z0-9.\ ]+$ ]] || { echo "invalid list: '$v'" >&2; exit 2; }
done
[[ $FULLF =~ ^(44|45|44\ 45|45\ 44)$ || -z $FULLF ]] || { echo "invalid Full Fedora list: '$FULLF'" >&2; exit 2; }
# Stamp only the requested targets. A single-release trial still has one exact EVR,
# which the update lane compares with the installed record.
if [[ -v FULLPIN ]]; then
  [[ -z $FULLPIN || ( $FULLPIN =~ ^[0-9][0-9A-Za-z.+~_]*-[0-9A-Za-z.+~_]+\.fc([0-9]+)\.pf[0-9]+$ &&
    ${BASH_REMATCH[1]} == "$FULLF" ) ]] || { echo "invalid pin: '$FULLPIN'" >&2; exit 2; }
elif ! grep -q '^%global kwin_full_pin ' "$ROOT/packaging/fedora/plasma-fusion.spec"; then
  FULLPIN=
else
  FULLPIN=
  for release in $FULLF; do
    pin=$(sed -nE "s/^%global kwin_full_pin +([0-9.]+-[0-9A-Za-z.]+\\.fc$release\\.pf[0-9]+)$/\\1/p" \
      "$ROOT/packaging/fedora/plasma-fusion.spec")
    [[ -n $pin && $pin != *$'\n'* ]] || { echo "expected one pin for Fedora $release" >&2; exit 2; }
    FULLPIN="${FULLPIN:+$FULLPIN }$pin"
  done
fi
[[ $FULLREPO =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ ]] || { echo "invalid Copr project (OWNER/NAME): '$FULLREPO'" >&2; exit 2; }
# The same shape the installer checks: it goes into pacman.conf, and here into sed's replacement
# (no '|', '&' or '\'), so a section name and an https:// or file:// URL of plain characters only.
arch_repo='^[a-z0-9][a-z0-9-]*=(https|file)://[A-Za-z0-9._~:/%+-]+$'
[[ $FULLARCHREPO =~ $arch_repo ]] || { echo "invalid Arch repository (SECTION=URL): '$FULLARCHREPO'" >&2; exit 2; }
sed -e "s|^PF_VERSION='@PF_VERSION@'\$|PF_VERSION='$version'|" \
    -e "s|^PF_PLASMA_SERIES='@PF_PLASMA_SERIES@'\$|PF_PLASMA_SERIES='$series'|" \
    -e "s|^PF_COPR_FEDORA='@PF_COPR_FEDORA@'\$|PF_COPR_FEDORA='$COPR'|" \
    -e "s|^PF_PPA_SERIES='@PF_PPA_SERIES@'\$|PF_PPA_SERIES='$PPA'|" \
    -e "s|^PF_DEB_TARGETS='@PF_DEB_TARGETS@'\$|PF_DEB_TARGETS='$DEB'|" \
    -e "s|^PF_FULL_FEDORA='@PF_FULL_FEDORA@'\$|PF_FULL_FEDORA='$FULLF'|" \
    -e "s|^PF_FULL_REPO='@PF_FULL_REPO@'\$|PF_FULL_REPO='$FULLREPO'|" \
    -e "s|^PF_FULL_PIN='@PF_FULL_PIN@'\$|PF_FULL_PIN='$FULLPIN'|" \
    -e "s|^PF_FULL_ARCH='@PF_FULL_ARCH@'\$|PF_FULL_ARCH='$FULLARCH'|" \
    -e "s|^PF_FULL_ARCH_REPO='@PF_FULL_ARCH_REPO@'\$|PF_FULL_ARCH_REPO='$FULLARCHREPO'|" \
    "$ROOT/scripts/install.sh" >"$OUT"
if grep -q "^PF_[A-Z_]*='@" "$OUT"; then echo "not every value was stamped" >&2; exit 1; fi
chmod 0755 "$OUT"
echo "$OUT: Plasma Fusion $version, Plasma $series, Copr: $COPR, PPA: $PPA, .deb: $DEB${FULLF:+, full profile: Fedora $FULLF ($FULLREPO${FULLPIN:+, pin $FULLPIN})}${FULLARCH:+, full profile on Arch ($FULLARCHREPO)}"
