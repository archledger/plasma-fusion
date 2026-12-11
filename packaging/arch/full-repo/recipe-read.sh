# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck shell=bash
#
# How pins.sh and stamp.sh read the login check's package list and a recipe's .SRCINFO, in one
# place, so the pins and the stamped metapackage cannot read them differently. Sourcing it only
# defines the three functions below: it prints nothing, runs nothing and sets no variable or shell
# option. On an error a function says what is wrong on stderr, after the calling script's name as
# run-makepkg.sh does, and returns 2. docs/parts/system.md.

# gate_names FILE: the packages the login check watches, one per line. FILE is the login check
# (tools/device/gate/plasma-fusion-gate.sh), read as text and never sourced or run: it must have
# exactly one DB_PACKAGES[pacman]="…" line, of package names only.
gate_names() {
  local re='^[[:space:]]*(DB_PACKAGES)?\[pacman\]="([^"]*)"[[:space:]]*$'
  local name='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$' n
  local -a lines names
  mapfile -t lines < <(grep -E '^[[:space:]]*(DB_PACKAGES)?\[pacman\]=' "$1" || true)
  if [ "${#lines[@]}" != 1 ] || ! [[ ${lines[0]} =~ $re ]]; then
    echo "${0##*/}: $1: expected one DB_PACKAGES[pacman]=\"…\" line of package names" >&2
    return 2
  fi
  read -ra names <<<"${BASH_REMATCH[2]}"
  if [ "${#names[@]}" = 0 ]; then
    echo "${0##*/}: $1: the DB_PACKAGES[pacman] line names nothing" >&2
    return 2
  fi
  for n in "${names[@]}"; do
    if ! [[ $n =~ $name ]]; then
      echo "${0##*/}: $1: '$n' in DB_PACKAGES[pacman] is not a package name" >&2
      return 2
    fi
  done
  printf '%s\n' "${names[@]}"
}

# srcinfo_packages [--versions]: "PACKAGE ARCH" and "PACKAGE ARCH DEPEND" lines from the .SRCINFO
# on stdin, each package with its own arch and depends, or else pkgbase's, as makepkg builds a
# split package. A depend is its name alone (libplasma for libplasma>=6.8.0), or as written with
# --versions.
srcinfo_packages() {
  local keep=0
  case ${1-} in
    '') ;;
    --versions) keep=1 ;;
    *) echo "${0##*/}: srcinfo_packages: unknown option '$1'" >&2; return 2 ;;
  esac
  awk -F ' = ' -v keep="$keep" '
    /^pkgbase = / { sec = ""; next }
    /^pkgname = / { sec = $2; order[++n] = sec; next }
    /^\tarch = / { if (sec == "") base_arch = $2; else own_arch[sec] = $2; next }
    /^\tdepends = / {
      d = $2; if (!keep) sub(/[<>=].*/, "", d)
      if (sec == "") base[++nb] = d; else { own[sec] = 1; dep[sec, ++nd[sec]] = d }
    }
    END {
      for (i = 1; i <= n; i++) {
        p = order[i]; a = (p in own_arch) ? own_arch[p] : base_arch
        print p, a
        if (p in own) for (j = 1; j <= nd[p]; j++) print p, a, dep[p, j]
        else for (j = 1; j <= nb; j++) print p, a, base[j]
      }
    }'
}

# read_packages LIST ARCH DEPENDS: one recipe's packages from srcinfo_packages on stdin. Each
# package's name is appended to the array LIST, its arch goes into the associative array ARCH, and
# its depends, each followed by a space, into the associative array DEPENDS. Every package must be
# a package name and every depend one too, with a version constraint when read with --versions.
read_packages() {
  local -n rp_list=$1 rp_arch=$2 rp_deps=$3
  local name='[A-Za-z0-9@_+][A-Za-z0-9@._+-]*' p a d
  local pkg_re="^$name\$" dep_re="^$name((<=|>=|=|<|>)[A-Za-z0-9._+:~-]+)?\$"
  while read -r p a d; do
    if ! [[ $p =~ $pkg_re && ${d:-x} =~ $dep_re ]]; then
      echo "${0##*/}: unexpected .SRCINFO entry: $p $a $d" >&2
      return 2
    fi
    if [ -z "$d" ]; then
      rp_list+=("$p")
      # shellcheck disable=SC2034 # a nameref: the caller's ARCH array, which the caller reads
      rp_arch[$p]=$a
    else
      rp_deps[$p]+="$d "
    fi
  done
}
