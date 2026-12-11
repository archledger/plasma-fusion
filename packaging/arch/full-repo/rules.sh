# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# The version rules of the full profile's Arch repository, in one place. stamp.sh sources this
# file, and archledger/plasma-fusion-full-arch's publish gate (check-set.sh) is to source a
# byte-identical copy, so the recipes and the gate cannot disagree on a version or a bound.
# Sourcing it only defines the pf_* functions below: it prints nothing, runs nothing, reads no file
# and sets no variable or shell option (the scripts that source it set their own). Each function
# prints its answer on stdout, or says what is wrong on stderr and returns 2. docs/parts/system.md
# has the rules.

# pf_pkgver_of_tag TAG: the pkgver of the fork's release tag vX.Y.Z[.W]-pfN (the tag form of
# archledger/kwin's build-fork-rpm.sh), X.Y.Z[.W].pfN. The pf sequence is part of the version, so a
# new tag of the same upstream version compares newer (vercmp 6.8.4.pf2 6.8.4.pf1 is 1).
pf_pkgver_of_tag() {
  local re='^v([0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?)-pf([1-9][0-9]*)$'
  if ! [[ ${1-} =~ $re ]]; then
    echo "'${1-}' is not a fork release tag (vX.Y.Z[.W]-pfN)" >&2
    return 2
  fi
  echo "${BASH_REMATCH[1]}.pf${BASH_REMATCH[3]}"
}

# pf_bounds VERSION: "MIN MAX", the Plasma series a set built against VERSION is held in. KDE
# numbers the next series' pre-releases from X.Y.80 (the soft freeze, then the betas X.Y.90 and
# X.Y.91), so MAX is always a series' own X.Y.80, never X.(Y+1): vercmp 6.8.90 6.9 is -1, and
# "< 6.9" would let 6.9's betas in. A release a.b.c (c < 80, series a.b) gives a.b.0 a.b.80; a
# pre-release (c >= 80, series a.(b+1)) gives a.b.80 a.(b+1).80. Without three numeric parts, or
# with b >= 80 (a major pre-release), there are no bounds: those are set by hand.
pf_bounds() {
  local re='^([0-9]+)\.([0-9]+)\.([0-9]+)(\.[0-9]+)*$' a b
  if ! [[ ${1-} =~ $re ]] || ((10#${BASH_REMATCH[2]} >= 80)); then
    echo "'${1-}' has no series bounds (a.b.c with b < 80; a major pre-release is set by hand)" >&2
    return 2
  fi
  a=$((10#${BASH_REMATCH[1]})) b=$((10#${BASH_REMATCH[2]}))
  if ((10#${BASH_REMATCH[3]} < 80)); then
    echo "$a.$b.0 $a.$b.80"
  else
    echo "$a.$b.80 $a.$((b + 1)).80"
  fi
}

# pf_bound_words NAME EPOCH MIN MAX: the two dependencies that hold NAME in a series,
# "NAME>=E:MIN NAME<E:MAX". They carry the member's own epoch, written only when it is not empty or
# 0: vercmp 1:6.8.4 6.8.80 is 1, so without it an epoch-1 member would be outside every series.
pf_bound_words() {
  local e
  e=$(pf_epoch_prefix "${2-}") || return 2
  echo "$1>=$e$3 $1<$e$4"
}

# pf_conflict_word NAME EPOCH MAX: the conflict that keeps NAME at the series, "NAME>=E:MAX".
pf_conflict_word() {
  local e
  e=$(pf_epoch_prefix "${2-}") || return 2
  echo "$1>=$e$3"
}

# pf_epoch_prefix EPOCH: "EPOCH:", or nothing for an empty or 0 epoch.
pf_epoch_prefix() {
  if ! [[ $1 =~ ^[0-9]*$ ]]; then
    echo "'$1' is not an epoch" >&2
    return 2
  fi
  if [ -n "$1" ] && ((10#$1 != 0)); then echo "$1:"; fi
}
