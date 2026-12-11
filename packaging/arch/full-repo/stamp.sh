#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck source-path=SCRIPTDIR
#
# Writes one full-profile set into a recipe for the full repository's build
# (archledger/plasma-fusion-full-arch; docs/parts/system.md): its pins, its pkgrel and its source,
# with xdata naming them in the built package's .PKGINFO. Reading the pins needs python3.
#
#   stamp.sh pkgver-of-tag TAG    the pkgver of the fork's tag vX.Y.Z[.W]-pfN: X.Y.Z[.W].pfN
#   stamp.sh bounds VERSION       "MIN MAX", the Plasma series of a set built against VERSION
#   stamp.sh kwin-fusion --pins FILE --tag TAG --commit SHA --from tag|commit --recipes SHA
#                        --pkgrel R IN OUT
#
# kwin-fusion writes IN, stamped, to OUT: _upstream and _pfnum from TAG, pkgrel R, and
# xdata=("source=archledger/kwin@SHA" "recipes=SHA" "set=R"). The source is the fork at SHA
# (--from commit, a candidate) or at TAG with makepkg's check of its signature by the release key
# (--from tag, a build that goes straight to live). In depends, every qt6-* is pinned to the pins'
# qt ('qt6-base=6.12.1': any Arch pkgrel matches), every plasma_deps name is held in the series
# ('libplasma>=6.8.0' 'libplasma<6.8.80', with the name's epoch) and the sonames of
# so[kwin-fusion] are added; values are written literally. It then reads the result's .SRCINFO
# back. Whatever it cannot do exactly exits 2 and writes nothing.
#
# How a recipe is edited:
# - One-line top-level variables (_upstream, _pfnum, pkgrel, source, validpgpkeys, xdata) are found
#   at ^NAME= and must be there exactly once; xdata is added after pkgrel= when absent, and
#   --from commit deletes validpgpkeys=.
# - Arrays (depends, conflicts) are rewritten as whole blocks: from the line whose first word starts
#   NAME=( to the ) outside quotes, across lines, at the top level or inside one package_<name>().
#   A block may hold only the forms the recipes use: a plain name, a name in single or double
#   quotes, NAME OP VERSION in single quotes (OP one of = >= <= > <; unquoted for = alone), and
#   exactly "NAME=$pkgver" or "NAME=${pkgver}". Anything else (another $, a backquote, a comment,
#   a backslash, a second block of the array in one scope) exits 2 naming the line.
# - The block is written back whole in its order: a replaced word in its place, added words at the
#   end, sorted; every word with an operator single-quoted, the $pkgver form as written; wrapped at
#   100 columns with continuation lines aligned after the (.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=rules.sh
. "$HERE/rules.sh"
# shellcheck source=run-makepkg.sh
. "$HERE/run-makepkg.sh"

die() { echo "stamp.sh: $*" >&2; exit 2; }
WORK='' # the recipe being stamped, copied to OUT only once it passed every check
trap '[ -z "$WORK" ] || rm -f -- "$WORK" "$WORK.new"' EXIT
USAGE='usage: stamp.sh pkgver-of-tag TAG | bounds VERSION | kwin-fusion --pins FILE --tag TAG
  --commit SHA --from tag|commit --recipes SHA --pkgrel R IN OUT'
RELEASE_KEY=F35053398E3C80FE20891B82C10B8492BD7F30C6 # the owner's release key (docs/RELEASING.md)
KWIN_GIT=https://github.com/archledger/kwin.git
N='[A-Za-z0-9@_+][A-Za-z0-9@._+-]*' V='[A-Za-z0-9._+:~-]+'
RE_NAME="^$N\$" RE_VERSION="^$V\$" RE_SHA='^[0-9a-f]{40}$'
# The word forms of a block, each capturing the name.
RE_PLAIN="^($N)\$" RE_SQ="^'($N)'\$" RE_DQ="^\"($N)\"\$"
RE_OP="^'($N)(>=|<=|=|>|<)($V)'\$" RE_EQ="^($N)=($V)\$"
RE_PKGVER="^\"($N)=\\\$(pkgver|\\{pkgver\\})\"\$"
FORMS="(stamp.sh's header lists the forms a block may hold)"

# block_read FILE SHOWN ARRAY SCOPE: ARRAY's block in SCOPE ("-" for the top level, else a
# function's name) as "start N", "open TEXT" (its first line up to the "("), "word N RAW" per word
# (N its line) and "end N"; nothing when the scope has none. A form the header does not allow
# exits 2, naming the line of SHOWN, the file's name in messages.
block_read() {
  awk -v file="$2" -v arr="$3" -v want="$4" -v sq="'" -v forms="$FORMS" '
    function fail(n, why) {
      if (why ~ /^cannot read/) why = why " " forms
      printf "stamp.sh: %s:%d: %s: %s\n", file, n, arr, why > "/dev/stderr"
      failed = 1
      exit 2
    }
    function flush() { if (w != "") print "word", wl, w; w = "" }
    function scan(s, n,    i, c) {
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q != "") {
          if (c == q) q = ""
          else if (q == "\"" && (c == "`" || c == "\\")) fail(n, "cannot read " c " in a word")
          w = w c
          continue
        }
        if (c == " " || c == "\t") { flush(); continue }
        if (c == ")") {
          flush()
          inblock = 0
          if (substr(s, i + 1) !~ /^[ \t]*$/) fail(n, "text after the closing )")
          print "end", n
          return
        }
        if (c == "#" && w == "") fail(n, "a comment")
        if (index("$`\\(;&|<>", c)) fail(n, "cannot read " c)
        if (c == sq || c == "\"") q = c
        if (w == "") wl = n
        w = w c
      }
      if (q != "") fail(n, "a quoted word across lines")
      flush()
    }
    inblock { scan($0, NR); next }
    /^[A-Za-z_][A-Za-z0-9_-]*[ \t]*\(\)/ { scope = $0; sub(/[ \t]*\(\).*/, "", scope) }
    /^\}/ { scope = "" }
    (scope == "" ? "-" : scope) == want && $0 ~ "^[ \t]*" arr "\\+?=" {
      if (found) fail(NR, "a second " arr " block in one scope")
      found = 1
      if ($0 !~ "^[ \t]*" arr "=\\(") fail(NR, "not a single " arr "=( block")
      i = index($0, "(")
      print "start", NR
      print "open", substr($0, 1, i)
      inblock = 1
      scan(substr($0, i + 1), NR)
    }
    END { if (inblock && !failed) fail(NR, "no closing )") }' "$1"
}

# What block_rewrite does to a word, by its name: REPLACE[NAME] holds the words replacing it;
# otherwise a qt6-* word becomes 'NAME=QT_PIN' when QT_PIN is set. APPEND names the words added at
# the end, mapped the same way, unless the block has them. Every REPLACE name must be in the block.
declare -A REPLACE=()
QT_PIN=
APPEND=()
mapped() { # NAME TEXT: the words for NAME, whose word reads TEXT
  if [ -n "${REPLACE[$1]+x}" ]; then
    echo "${REPLACE[$1]}"
  elif [ -n "$QT_PIN" ] && [[ $1 == qt6-* ]]; then
    echo "'$1=$QT_PIN'"
  else
    echo "$2"
  fi
}
# block_format OPEN WORD...: the block, wrapped at 100 columns, continuation lines aligned after (.
block_format() {
  local line=$1 pad w first=1
  shift
  printf -v pad '%*s' "${#line}" ''
  for w in "$@"; do
    if ((first)); then
      line+=$w first=0
    elif ((${#line} + 1 + ${#w} + 1 > 100)); then
      printf '%s\n' "$line"
      line=$pad$w
    else
      line+=" $w"
    fi
  done
  printf '%s)\n' "$line"
}
# block_rewrite FILE SHOWN ARRAY SCOPE: ARRAY's block in SCOPE of FILE, rewritten in place by
# REPLACE, QT_PIN and APPEND. SHOWN names the file in messages, its line numbers FILE's.
block_rewrite() {
  local file=$1 shown=$2 arr=$3 scope=$4 read_out line kind rest n raw start='' end='' open=''
  local -a words=() ws=()
  local -A has=()
  read_out=$(block_read "$file" "$shown" "$arr" "$scope") || exit 2
  while IFS= read -r line; do
    kind=${line%% *} rest=${line#* }
    case $kind in
      start) start=$rest ;;
      end) end=$rest ;;
      open) open=$rest ;;
      word)
        n=${rest%% *} raw=${rest#* }
        if [[ $raw =~ $RE_PLAIN || $raw =~ $RE_SQ || $raw =~ $RE_DQ ]]; then
          has[${BASH_REMATCH[1]}]=1
          read -ra ws <<<"$(mapped "${BASH_REMATCH[1]}" "${BASH_REMATCH[1]}")"
        elif [[ $raw =~ $RE_OP ]]; then
          has[${BASH_REMATCH[1]}]=1
          read -ra ws <<<"$(mapped "${BASH_REMATCH[1]}" "$raw")"
        elif [[ $raw =~ $RE_EQ ]]; then
          has[${BASH_REMATCH[1]}]=1
          read -ra ws <<<"$(mapped "${BASH_REMATCH[1]}" "'$raw'")"
        elif [[ $raw =~ $RE_PKGVER ]]; then
          has[${BASH_REMATCH[1]}]=1 ws=("$raw")
        else
          die "$shown:$n: $arr: cannot read $raw $FORMS"
        fi
        words+=("${ws[@]}")
        ;;
    esac
  done <<<"$read_out"
  [ -n "$start" ] || die "$shown: no $arr=( block"
  for n in "${!REPLACE[@]}"; do
    [ -n "${has[$n]-}" ] || die "$shown: $arr has no $n, which the pins hold"
  done
  if [ "${#APPEND[@]}" -gt 0 ]; then
    while read -r n; do
      if [ -z "${has[$n]-}" ]; then read -ra ws <<<"$(mapped "$n" "$n")" && words+=("${ws[@]}"); fi
    done < <(printf '%s\n' "${APPEND[@]}" | LC_ALL=C sort -u)
  fi
  {
    head -n "$((start - 1))" "$file"
    block_format "$open" "${words[@]}"
    tail -n "+$((end + 1))" "$file"
  } >"$file.new"
  mv -- "$file.new" "$file"
}

# One-line top-level variables: FILE NAME [LINE]; SHOWN names the input in messages.
var_count() { grep -c "^$2=" "$1" || true; }
var_once() { [ "$(var_count "$1" "$2")" = 1 ] || die "$SHOWN: expected one $2= line"; }
var_set() {
  var_once "$1" "$2"
  L=$3 awk -v k="$2=" 'index($0, k) == 1 { print ENVIRON["L"]; next } { print }' "$1" >"$1.new"
  mv -- "$1.new" "$1"
}
var_delete() {
  var_once "$1" "$2"
  awk -v k="$2=" 'index($0, k) != 1' "$1" >"$1.new"
  mv -- "$1.new" "$1"
}
var_after() { # FILE NAME LINE: LINE after the one NAME= line
  var_once "$1" "$2"
  L=$3 awk -v k="$2=" '{ print } index($0, k) == 1 { print ENVIRON["L"] }' "$1" >"$1.new"
  mv -- "$1.new" "$1"
}

# pins_get FILE KEY...: one line per key path (dotted, a trailing ? for an optional one, which
# reads as empty when absent): a string as itself, a list as its items, an object as KEY=VALUE
# words. Every value must be a single word of names and versions; otherwise, or for a missing key,
# it exits 2.
pins_get() {
  python3 -I - "$@" <<'EOF'
import json
import re
import sys

path, keys = sys.argv[1], sys.argv[2:]


def fail(why):
    print(f"stamp.sh: {path}: {why}", file=sys.stderr)
    sys.exit(2)


def word(x, key):
    if not isinstance(x, str) or not re.fullmatch(r"[A-Za-z0-9@._+:~-]+", x):
        fail(f"{key} holds {x!r}, not a name or a version")
    return x


try:
    with open(path) as f:
        data = json.load(f)
except (OSError, ValueError) as e:
    fail(f"cannot read the pins: {e}")
for key in keys:
    optional = key.endswith("?")
    v = data
    for part in key.rstrip("?").split("."):
        if not isinstance(v, dict) or part not in v:
            if optional:
                v = []
                break
            fail(f"the pins have no {key}")
        v = v[part]
    if isinstance(v, dict):
        print(" ".join(f"{word(k, key)}={word(x, key)}" for k, x in v.items()))
    elif isinstance(v, list):
        print(" ".join(word(x, key) for x in v))
    else:
        print(word(v, key))
EOF
}

stamp_kwin_fusion() {
  local -A o=()
  local k
  while [ $# -gt 2 ]; do
    case $1 in
      --pins | --tag | --commit | --from | --recipes | --pkgrel) o[$1]=$2 ;;
      *) die "kwin-fusion: unknown option '$1'" ;;
    esac
    shift 2
  done
  [ $# = 2 ] || die "$USAGE"
  for k in --pins --tag --commit --from --recipes --pkgrel; do
    [ -n "${o[$k]-}" ] || die "kwin-fusion: $k is missing"
  done
  local in=$1 out=$2 tag=${o[--tag]} commit=${o[--commit]} recipes=${o[--recipes]}
  local rel=${o[--pkgrel]} pkgver upstream pfnum srcinfo min max n w
  local -a v ws
  pkgver=$(pf_pkgver_of_tag "$tag") || exit 2
  [[ $commit =~ $RE_SHA ]] || die "kwin-fusion: --commit '$commit' is not a full commit id"
  [[ $recipes =~ $RE_SHA ]] || die "kwin-fusion: --recipes '$recipes' is not a full commit id"
  [[ $rel =~ ^[1-9][0-9]*$ ]] || die "kwin-fusion: --pkgrel '$rel' is not a whole number above 0"
  case ${o[--from]} in tag | commit) ;; *) die "kwin-fusion: --from is tag or commit" ;; esac
  [ -r "$in" ] || die "kwin-fusion: no recipe $in"
  upstream=${tag#v} upstream=${upstream%-pf*} pfnum=${tag##*-pf}
  SHOWN=$in

  local values qt bounds plasma_deps epochs sonames
  values=$(pins_get "${o[--pins]}" pins.qt pins.bounds pins.plasma_deps pins.epoch \
    pins.so.kwin-fusion?)
  mapfile -t v <<<"$values"
  qt=${v[0]-}
  read -ra bounds <<<"${v[1]-}"
  read -ra plasma_deps <<<"${v[2]-}"
  read -ra epochs <<<"${v[3]-}"
  read -ra sonames <<<"${v[4]-}"
  [[ $qt =~ $RE_VERSION ]] || die "${o[--pins]}: pins.qt '$qt' is not a version"
  [ "${#bounds[@]}" = 2 ] || die "${o[--pins]}: pins.bounds is not [MIN, MAX]"
  min=${bounds[0]} max=${bounds[1]}
  local -A epoch=()
  for w in "${epochs[@]}"; do epoch[${w%%=*}]=${w#*=}; done
  for n in "${plasma_deps[@]}" "${sonames[@]}"; do
    [[ $n =~ $RE_NAME ]] || die "${o[--pins]}: '$n' is not a package name"
  done

  WORK=$(mktemp)
  cp -- "$in" "$WORK"
  # The block first, while its line numbers are still those of IN.
  REPLACE=() QT_PIN=$qt APPEND=("${sonames[@]}")
  for n in "${plasma_deps[@]}"; do
    read -ra ws <<<"$(pf_bound_words "$n" "${epoch[$n]-}" "$min" "$max")" || exit 2
    REPLACE[$n]="'${ws[0]}' '${ws[1]}'"
  done
  block_rewrite "$WORK" "$in" depends -
  var_set "$WORK" _upstream "_upstream=$upstream"
  var_set "$WORK" _pfnum "_pfnum=$pfnum"
  var_set "$WORK" pkgrel "pkgrel=$rel"
  w="xdata=(\"source=archledger/kwin@$commit\" \"recipes=$recipes\" \"set=$rel\")"
  case $(var_count "$WORK" xdata) in
    0) var_after "$WORK" pkgrel "$w" ;;
    *) var_set "$WORK" xdata "$w" ;;
  esac
  if [ "${o[--from]}" = commit ]; then
    var_set "$WORK" source "source=(\"kwin-fusion::git+$KWIN_GIT#commit=$commit\")"
    var_delete "$WORK" validpgpkeys
  else
    var_set "$WORK" source "source=(\"kwin-fusion::git+$KWIN_GIT#tag=$tag?signed\")"
    var_once "$WORK" validpgpkeys
    w=$(grep '^validpgpkeys=' "$WORK")
    var_set "$WORK" validpgpkeys "validpgpkeys=('$RELEASE_KEY')${w#validpgpkeys=(*)}"
  fi

  # Read the result back as makepkg does: a layout this script does not foresee fails here.
  srcinfo=$(run_makepkg "$WORK" --printsrcinfo)
  expect() { grep -qxF -- $'\t'"$1" <<<"$srcinfo" || die "$in: stamped, .SRCINFO lacks '$1'"; }
  expect "pkgver = $pkgver"
  expect "pkgrel = $rel"
  for n in "${plasma_deps[@]}"; do
    read -ra ws <<<"$(pf_bound_words "$n" "${epoch[$n]-}" "$min" "$max")"
    expect "depends = ${ws[0]}"
    expect "depends = ${ws[1]}"
  done
  for n in "${sonames[@]}"; do expect "depends = $n"; done
  while read -r w; do
    [ "$w" = "${w%%[<>=]*}=$qt" ] || die "$in: stamped, $w is not pinned to Qt $qt"
  done < <(sed -n 's/^\tdepends = \(qt6-.*\)/\1/p' <<<"$srcinfo")
  if [ "${o[--from]}" = commit ]; then
    expect "source = kwin-fusion::git+$KWIN_GIT#commit=$commit"
    ! grep -q $'^\tvalidpgpkeys' <<<"$srcinfo" || die "$in: stamped, validpgpkeys is still there"
  else
    expect "source = kwin-fusion::git+$KWIN_GIT#tag=$tag?signed"
    expect "validpgpkeys = $RELEASE_KEY"
  fi
  cp -- "$WORK" "$out"
}

case ${1-} in
  pkgver-of-tag) [ $# = 2 ] || die "$USAGE"; pf_pkgver_of_tag "$2" || exit 2 ;;
  bounds) [ $# = 2 ] || die "$USAGE"; pf_bounds "$2" || exit 2 ;;
  kwin-fusion) shift; stamp_kwin_fusion "$@" ;;
  *) die "unknown command '${1-}'" ;;
esac
