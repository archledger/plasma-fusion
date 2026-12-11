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
#   stamp.sh plasma-fusion --pins FILE --commit SHA --from tag|commit --recipes SHA --pkgrel R
#                          IN OUT
#   stamp.sh full --pins FILE --pf-pkgbuild FILE --gate FILE --kwin VERSION-REL --kwin-tag TAG
#                 --recipes SHA --pkgrel R IN OUT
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
# plasma-fusion does the same to Plasma Fusion's own PKGBUILD: pkgrel R, xdata naming
# archledger/plasma-fusion@SHA, and the source at SHA or at the PKGBUILD's own tag v${pkgver},
# signed by the release key. In each package_NAME() that does not set arch=(any) (the compiled
# parts), every qt6-* in depends is pinned to qt, 'qt6-base=QT' is added when absent and the
# sonames of so[NAME] are added. From package_plasma-fusion() it deletes the AUR's pacman hook: the
# two lines installing packaging/arch/plasma-fusion-rebuild.hook and its script, and the comment
# just above them. On a full machine the repository rebuilds the parts, and the hook's advice, a
# rebuild from the AUR, is refused by the metapackage's exact pins. Read back, each compiled
# package must have qt6-base=QT and no unpinned qt6-*, and each arch=(any) one no pinned qt6-*.
#
# full writes the plasma-fusion-full metapackage IN, stamped, to OUT, for one set. Its pkgver and
# _pf_packages are those of Plasma Fusion's recipe (--pf-pkgbuild), its pkgrel R. depends holds:
# each of those packages at exactly pkgver-R, which no AUR build has (the AUR's pkgrel stays at or
# below 99); kwin-fusion at exactly VERSION-REL; and both bounds of each plasma_held_depends name.
# conflicts holds 'NAME>=MAX' for each plasma_held_conflicts name: pacman then keeps an installed
# one in the series and never installs an absent one. Bounds carry the member's own epoch. _kwin
# and _kwin_tag are the record package() installs (kwin=VERSION-REL, tag=TAG), and xdata names the
# recipes commit. Before writing anything it checks the coverage, else exits 2: every plasma group
# member but kwin is in exactly one of the two lists, and every package the login check (--gate,
# read as pins.sh reads it) watches is held by a dependency (kwin by kwin-fusion's, a Qt module by
# the Qt pins, any other name by its bounds).
#
# How a recipe is edited:
# - One-line top-level variables (_upstream, _pfnum, pkgver, pkgrel, _kwin, _kwin_tag, source,
#   validpgpkeys, xdata) are found at ^NAME= and must be there exactly once; xdata is added after
#   pkgrel= when absent, and --from commit deletes validpgpkeys=.
# - Arrays (depends, conflicts, _pf_packages) are rewritten as whole blocks: from the line whose
#   first word starts NAME=( to the ) outside quotes, across lines, at the top level or inside one
#   package_<name>(). A block may hold only the forms the recipes use: a plain name, a name in
#   single or double quotes, NAME OP VERSION in single quotes (OP one of = >= <= > <; unquoted for
#   = alone), and exactly "NAME=$pkgver" or "NAME=${pkgver}". Anything else (another $, a
#   backquote, a comment, a backslash, a second block of the array in one scope) exits 2 naming
#   the line.
# - The block is written back whole in its order: a replaced word in its place, added words at the
#   end, sorted; every word with an operator single-quoted, the $pkgver form as written; wrapped at
#   100 columns with continuation lines aligned after the (. full writes its blocks from the set.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=rules.sh
. "$HERE/rules.sh"
# shellcheck source=run-makepkg.sh
. "$HERE/run-makepkg.sh"

die() { echo "stamp.sh: $*" >&2; exit 2; }
WORK='' # the recipe being stamped, copied to OUT only once it passed every check
trap '[ -z "$WORK" ] || rm -f -- "$WORK" "$WORK.new"' EXIT
USAGE='usage: stamp.sh pkgver-of-tag TAG | bounds VERSION
  | kwin-fusion --pins FILE --tag TAG --commit SHA --from tag|commit --recipes SHA --pkgrel R
    IN OUT
  | plasma-fusion --pins FILE --commit SHA --from tag|commit --recipes SHA --pkgrel R IN OUT
  | full --pins FILE --pf-pkgbuild FILE --gate FILE --kwin VERSION-REL --kwin-tag TAG
    --recipes SHA --pkgrel R IN OUT'
RELEASE_KEY=F35053398E3C80FE20891B82C10B8492BD7F30C6 # the owner's release key (docs/RELEASING.md)
KWIN_GIT=https://github.com/archledger/kwin.git
PF_GIT=https://github.com/archledger/plasma-fusion.git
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
  block_write "$file" "$start" "$end" "$open" "${words[@]}"
}
# block_set FILE SHOWN ARRAY SCOPE WORD...: ARRAY's block in SCOPE of FILE, replaced by WORD...
# (written as given, in that order). The block must be there, in a form block_read can read.
block_set() {
  local file=$1 shown=$2 arr=$3 scope=$4 read_out line start='' end='' open=''
  shift 4
  read_out=$(block_read "$file" "$shown" "$arr" "$scope") || exit 2
  while IFS= read -r line; do
    case ${line%% *} in
      start) start=${line#* } ;;
      end) end=${line#* } ;;
      open) open=${line#* } ;;
    esac
  done <<<"$read_out"
  [ -n "$start" ] || die "$shown: no $arr=( block"
  block_write "$file" "$start" "$end" "$open" "$@"
}
# block_write FILE START END OPEN WORD...: lines START to END of FILE become the block, formatted.
block_write() {
  local file=$1 start=$2 end=$3 open=$4
  shift 4
  {
    head -n "$((start - 1))" "$file"
    block_format "$open" "$@"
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
set_xdata() { # FILE LINE: LINE is the xdata= line, after pkgrel= when the recipe has none
  case $(var_count "$1" xdata) in
    0) var_after "$1" pkgrel "$2" ;;
    *) var_set "$1" xdata "$2" ;;
  esac
}
set_release_key() { # FILE: validpgpkeys= names the release key alone, the line's comment kept
  local w
  var_once "$1" validpgpkeys
  w=$(grep '^validpgpkeys=' "$1")
  var_set "$1" validpgpkeys "validpgpkeys=('$RELEASE_KEY')${w#validpgpkeys=(*)}"
}
# expect LINE: the caller's srcinfo (a stamped recipe's .SRCINFO) has the field LINE; else exit 2,
# naming the caller's in.
expect() { grep -qxF -- $'\t'"$1" <<<"$srcinfo" || die "$in: stamped, .SRCINFO lacks '$1'"; }

# pins_get FILE KEY...: one line per dotted key path: a string as itself, a list as its items, an
# object as KEY=VALUE words. Every value must be a single word of names and versions; otherwise,
# or for a missing key, it exits 2.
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
    v = data
    for part in key.split("."):
        if not isinstance(v, dict) or part not in v:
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

# options NAME OPTION... -- ARG...: the subcommand NAME's options, each required and given with a
# value, into the caller's o; its two arguments, IN and OUT, into the caller's in and out.
options() {
  local cmd=$1 k
  local -a known=()
  shift
  while [ "$1" != -- ]; do known+=("$1"); shift; done
  shift
  while [ $# -gt 2 ]; do
    [[ " ${known[*]} " == *" $1 "* ]] || die "$cmd: unknown option '$1'"
    o[$1]=$2
    shift 2
  done
  [ $# = 2 ] || die "$USAGE"
  for k in "${known[@]}"; do [ -n "${o[$k]-}" ] || die "$cmd: $k is missing"; done
  in=$1 out=$2
}

stamp_kwin_fusion() {
  local -A o=()
  local in out
  options kwin-fusion --pins --tag --commit --from --recipes --pkgrel -- "$@"
  local tag=${o[--tag]} commit=${o[--commit]} recipes=${o[--recipes]}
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
  # pins.sh writes so[kwin-fusion] always: without it the package would lose its soname depends.
  values=$(pins_get "${o[--pins]}" pins.qt pins.bounds pins.plasma_deps pins.epoch \
    pins.so.kwin-fusion)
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
  set_xdata "$WORK" "xdata=(\"source=archledger/kwin@$commit\" \"recipes=$recipes\" \"set=$rel\")"
  if [ "${o[--from]}" = commit ]; then
    var_set "$WORK" source "source=(\"kwin-fusion::git+$KWIN_GIT#commit=$commit\")"
    var_delete "$WORK" validpgpkeys
  else
    var_set "$WORK" source "source=(\"kwin-fusion::git+$KWIN_GIT#tag=$tag?signed\")"
    set_release_key "$WORK"
  fi

  # Read the result back as makepkg does: a layout this script does not foresee fails here.
  srcinfo=$(run_makepkg "$WORK" --printsrcinfo)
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

# srcinfo_packages: "PACKAGE ARCH" and "PACKAGE ARCH DEPEND" lines from the .SRCINFO on stdin, a
# package's own arch and depends replacing pkgbase's, as makepkg builds a split package.
srcinfo_packages() {
  awk -F ' = ' '
    /^pkgbase = / { sec = ""; next }
    /^pkgname = / { sec = $2; order[++n] = sec; next }
    /^\tarch = / { if (sec == "") base_arch = $2; else own_arch[sec] = $2; next }
    /^\tdepends = / {
      if (sec == "") base[++nb] = $2; else { own[sec] = 1; dep[sec, ++nd[sec]] = $2 }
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

# compiled_functions FILE: the NAME of each package_NAME() in FILE whose body does not set
# arch=(any), the last first: a block rewritten from the bottom up leaves the lines above it, and
# so the line numbers block_read names, as they are in IN.
compiled_functions() {
  awk '
    /^package_[A-Za-z0-9@._+-]+[ \t]*\(\)/ {
      cur = $0; sub(/^package_/, "", cur); sub(/[ \t]*\(\).*/, "", cur); fn[++n] = cur; next
    }
    /^\}/ { cur = ""; next }
    cur != "" && /^[ \t]*arch=\(any\)[ \t]*$/ { any[cur] = 1 }
    END { for (i = n; i >= 1; i--) if (!(fn[i] in any)) print fn[i] }' "$1"
}

# drop_hook FILE: deletes the AUR's pacman hook from package_plasma-fusion(): the line installing
# packaging/arch/plasma-fusion-rebuild.hook, the line beside it installing its script
# packaging/arch/plasma-fusion-rebuild, and the comment just above the two. Each must name its
# file on exactly one line of FILE: any other layout exits 2 rather than leave the hook in.
drop_hook() {
  local lines c h s
  lines=$(awk -v file="$SHOWN" '
    function fail(why) {
      printf "stamp.sh: %s: the AUR pacman hook: %s\n", file, why > "/dev/stderr"
      exit 2
    }
    /^[A-Za-z_][A-Za-z0-9_-]*[ \t]*\(\)/ { scope = $0; sub(/[ \t]*\(\).*/, "", scope) }
    /^\}/ { scope = "" }
    { text[NR] = $0; in_fn[NR] = (scope == "package_plasma-fusion") }
    /packaging\/arch\/plasma-fusion-rebuild\.hook([^A-Za-z0-9._-]|$)/ { hook[++nh] = NR }
    /packaging\/arch\/plasma-fusion-rebuild([^A-Za-z0-9._-]|$)/ { script[++ns] = NR }
    END {
      if (nh != 1 || ns != 1)
        fail("expected one line each naming packaging/arch/plasma-fusion-rebuild.hook and " \
          "packaging/arch/plasma-fusion-rebuild, found " (nh + 0) " and " (ns + 0))
      h = hook[1]; s = script[1]; c = (h < s ? h : s) - 1
      if (h - s != 1 && s - h != 1 || !in_fn[h] || !in_fn[s] ||
          text[h] !~ /^[ \t]*install[ \t]/ || text[s] !~ /^[ \t]*install[ \t]/)
        fail("not two adjacent install lines in package_plasma-fusion()")
      if (c < 1 || !in_fn[c] || text[c] !~ /^[ \t]*#/) fail("no comment line just above them")
      print c, h, s
    }' "$1") || exit 2
  read -r c h s <<<"$lines"
  awk -v c="$c" -v h="$h" -v s="$s" 'NR != c && NR != h && NR != s' "$1" >"$1.new"
  mv -- "$1.new" "$1"
}

stamp_plasma_fusion() {
  local -A o=() so=()
  local in out
  options plasma-fusion --pins --commit --from --recipes --pkgrel -- "$@"
  local pins=${o[--pins]} commit=${o[--commit]} recipes=${o[--recipes]} rel=${o[--pkgrel]}
  local values qt srcinfo pkgver i n p a d
  local -a compiled v sonames ds
  [[ $commit =~ $RE_SHA ]] || die "plasma-fusion: --commit '$commit' is not a full commit id"
  [[ $recipes =~ $RE_SHA ]] || die "plasma-fusion: --recipes '$recipes' is not a full commit id"
  [[ $rel =~ ^[1-9][0-9]*$ ]] ||
    die "plasma-fusion: --pkgrel '$rel' is not a whole number above 0"
  case ${o[--from]} in tag | commit) ;; *) die "plasma-fusion: --from is tag or commit" ;; esac
  [ -r "$in" ] || die "plasma-fusion: no recipe $in"
  SHOWN=$in

  mapfile -t compiled < <(compiled_functions "$in")
  [ "${#compiled[@]}" -gt 0 ] || die "$in: no package_NAME() without arch=(any)"
  # pins.sh writes so[NAME] for every compiled package: without it a package would lose its
  # soname depends.
  values=$(pins_get "$pins" pins.qt "${compiled[@]/#/pins.so.}")
  mapfile -t v <<<"$values"
  qt=${v[0]-}
  [[ $qt =~ $RE_VERSION ]] || die "$pins: pins.qt '$qt' is not a version"
  for i in "${!compiled[@]}"; do
    so[${compiled[i]}]=${v[i + 1]-}
    read -ra sonames <<<"${so[${compiled[i]}]}"
    for n in "${sonames[@]}"; do
      [[ $n =~ $RE_NAME ]] || die "$pins: '$n' is not a package name"
    done
  done

  WORK=$(mktemp)
  cp -- "$in" "$WORK"
  for p in "${compiled[@]}"; do
    read -ra sonames <<<"${so[$p]}"
    REPLACE=() QT_PIN=$qt APPEND=(qt6-base "${sonames[@]}")
    block_rewrite "$WORK" "$in" depends "package_$p"
  done
  drop_hook "$WORK"
  var_set "$WORK" pkgrel "pkgrel=$rel"
  set_xdata "$WORK" \
    "xdata=(\"source=archledger/plasma-fusion@$commit\" \"recipes=$recipes\" \"set=$rel\")"
  if [ "${o[--from]}" = commit ]; then
    var_set "$WORK" source "source=(\"plasma-fusion::git+$PF_GIT#commit=$commit\")"
    var_delete "$WORK" validpgpkeys
  else
    # shellcheck disable=SC2016 # the recipe's own ${pkgver}, as the stock PKGBUILD writes it
    var_set "$WORK" source "source=(\"plasma-fusion::git+$PF_GIT#tag=v\${pkgver}?signed\")"
    set_release_key "$WORK"
  fi

  # Read the result back as makepkg does: a layout this script does not foresee fails here.
  srcinfo=$(run_makepkg "$WORK" --printsrcinfo) || die "$in: stamped, makepkg cannot read it"
  pkgver=$(sed -n 's/^\tpkgver = //p' <<<"$srcinfo")
  expect "pkgrel = $rel"
  if [ "${o[--from]}" = commit ]; then
    expect "source = plasma-fusion::git+$PF_GIT#commit=$commit"
    ! grep -q $'^\tvalidpgpkeys' <<<"$srcinfo" || die "$in: stamped, validpgpkeys is still there"
  else
    expect "source = plasma-fusion::git+$PF_GIT#tag=v$pkgver?signed"
    expect "validpgpkeys = $RELEASE_KEY"
  fi
  local -A arch_of=() depends_of=()
  local -a pkgs=()
  while read -r p a d; do
    if [ -z "$d" ]; then pkgs+=("$p") arch_of[$p]=$a; else depends_of[$p]+="$d "; fi
  done < <(srcinfo_packages <<<"$srcinfo")
  for p in "${pkgs[@]}"; do
    read -ra ds <<<"${depends_of[$p]-}"
    if [ "${arch_of[$p]}" = any ]; then
      for d in "${ds[@]}"; do
        [[ $d != qt6-* || $d != *[\<\>=]* ]] || die "$in: stamped, $p (any) depends on $d"
      done
      continue
    fi
    [[ " ${depends_of[$p]-} " == *" qt6-base=$qt "* ]] ||
      die "$in: stamped, $p lacks qt6-base=$qt"
    for d in "${ds[@]}"; do
      [[ $d != qt6-* || $d == "${d%%[<>=]*}=$qt" ]] ||
        die "$in: stamped, $p's $d is not pinned to Qt $qt"
    done
    read -ra sonames <<<"${so[$p]-}"
    for n in "${sonames[@]}"; do
      [[ " ${depends_of[$p]-} " == *" $n "* ]] || die "$in: stamped, $p lacks $n"
    done
  done
  ! grep -q 'plasma-fusion-rebuild' "$WORK" || die "$in: stamped, a line still names the AUR hook"
  cp -- "$WORK" "$out"
}

# gate_names FILE: the packages the login check watches, one per line, read as pins.sh reads them:
# its one DB_PACKAGES[pacman]="…" line of package names, as text, never sourced or run.
gate_names() {
  local re='^[[:space:]]*(DB_PACKAGES)?\[pacman\]="([^"]*)"[[:space:]]*$' n
  local -a lines names
  mapfile -t lines < <(grep -E '^[[:space:]]*(DB_PACKAGES)?\[pacman\]=' "$1" || true)
  [ "${#lines[@]}" = 1 ] && [[ ${lines[0]} =~ $re ]] ||
    die "$1: expected one DB_PACKAGES[pacman]=\"…\" line of package names"
  read -ra names <<<"${BASH_REMATCH[2]}"
  [ "${#names[@]}" -gt 0 ] || die "$1: the DB_PACKAGES[pacman] line names nothing"
  for n in "${names[@]}"; do
    [[ $n =~ $RE_NAME ]] || die "$1: '$n' in DB_PACKAGES[pacman] is not a package name"
  done
  printf '%s\n' "${names[@]}"
}

stamp_full() {
  local -A o=() epoch=() member=() held=() depended=() is_qt=()
  local in out
  options full --pins --pf-pkgbuild --gate --kwin --kwin-tag --recipes --pkgrel -- "$@"
  local pins=${o[--pins]} pf=${o[--pf-pkgbuild]} gate=${o[--gate]} kwin=${o[--kwin]}
  local tag=${o[--kwin-tag]} recipes=${o[--recipes]} rel=${o[--pkgrel]}
  local kver pkgver values srcinfo min max n w b
  local -a pf_pkgs watched v bounds group held_depends held_conflicts epochs qt_modules ws
  local -a deps=() conflicts=() quoted=()
  kver=$(pf_pkgver_of_tag "$tag") || exit 2
  [[ $kwin =~ ^([A-Za-z0-9._+~]+)-[1-9][0-9]*(\.[1-9][0-9]*)?$ ]] ||
    die "full: --kwin '$kwin' is not kwin-fusion's VERSION-PKGREL"
  [ "${BASH_REMATCH[1]}" = "$kver" ] || die "full: --kwin $kwin is not the version of $tag, $kver"
  [[ $recipes =~ $RE_SHA ]] || die "full: --recipes '$recipes' is not a full commit id"
  [[ $rel =~ ^[1-9][0-9]*$ ]] || die "full: --pkgrel '$rel' is not a whole number above 0"
  for n in "$in" "$pf" "$gate"; do [ -r "$n" ] || die "full: no file $n"; done
  SHOWN=$in

  # Plasma Fusion's version and packages, as makepkg reads its recipe.
  srcinfo=$(run_makepkg "$pf" --printsrcinfo) || die "$pf: makepkg cannot read it"
  pkgver=$(sed -n 's/^\tpkgver = //p' <<<"$srcinfo")
  mapfile -t pf_pkgs < <(sed -n 's/^pkgname = //p' <<<"$srcinfo")
  [[ $pkgver =~ ^[A-Za-z0-9._+~]+$ ]] || die "$pf: pkgver '$pkgver' is not a version"
  ! grep -q $'^\tepoch = ' <<<"$srcinfo" || die "$pf: an epoch, which pkgver-R would leave out"
  [ "${#pf_pkgs[@]}" -gt 0 ] || die "$pf: no packages"
  for n in "${pf_pkgs[@]}"; do [[ $n =~ $RE_NAME ]] || die "$pf: '$n' is not a package name"; done
  w=$(gate_names "$gate") || exit 2
  mapfile -t watched <<<"$w"

  values=$(pins_get "$pins" pins.bounds pins.plasma_group pins.plasma_held_depends \
    pins.plasma_held_conflicts pins.epoch pins.qt_modules)
  mapfile -t v <<<"$values"
  read -ra bounds <<<"${v[0]-}"
  read -ra group <<<"${v[1]-}"
  read -ra held_depends <<<"${v[2]-}"
  read -ra held_conflicts <<<"${v[3]-}"
  read -ra epochs <<<"${v[4]-}"
  read -ra qt_modules <<<"${v[5]-}"
  [ "${#bounds[@]}" = 2 ] || die "$pins: pins.bounds is not [MIN, MAX]"
  min=${bounds[0]} max=${bounds[1]}
  for w in "${epochs[@]}"; do epoch[${w%%=*}]=${w#*=}; done
  for w in "${group[@]}"; do member[${w%%=*}]=1; done
  for n in "${!member[@]}" "${held_depends[@]}" "${held_conflicts[@]}" "${qt_modules[@]}"; do
    [[ $n =~ $RE_NAME ]] || die "$pins: '$n' is not a package name"
  done

  # Coverage: the two lists hold every plasma group member but kwin (kwin-fusion's) exactly once,
  # and a dependency holds every package the login check watches.
  for n in "${held_depends[@]}" "${held_conflicts[@]}"; do
    if [ -z "${member[$n]-}" ] || [ "$n" = kwin ]; then
      die "$pins: $n is held, but is not a plasma group member other than kwin"
    fi
    held[$n]=$((${held[$n]-0} + 1))
  done
  for w in "${group[@]}"; do
    n=${w%%=*}
    if [ "$n" != kwin ] && [ "${held[$n]-0}" != 1 ]; then
      die "$pins: $n is in ${held[$n]-0} of plasma_held_depends and plasma_held_conflicts, not 1"
    fi
  done
  for n in "${held_depends[@]}"; do depended[$n]=1; done
  for n in "${qt_modules[@]}"; do is_qt[$n]=1; done
  for n in "${watched[@]}"; do
    if [ "$n" != kwin ] && [ -z "${depended[$n]-}" ] && [ -z "${is_qt[$n]-}" ]; then
      die "$gate: the login check watches $n, which no dependency of the metapackage holds" \
        "(pins made with another login check?)"
    fi
  done

  for n in "${pf_pkgs[@]}"; do deps+=("$n=$pkgver-$rel"); done
  deps+=("kwin-fusion=$kwin")
  for n in "${held_depends[@]}"; do
    b=$(pf_bound_words "$n" "${epoch[$n]-}" "$min" "$max") || exit 2
    read -ra ws <<<"$b"
    deps+=("${ws[@]}")
  done
  for n in "${held_conflicts[@]}"; do
    b=$(pf_conflict_word "$n" "${epoch[$n]-}" "$max") || exit 2
    conflicts+=("$b")
  done

  WORK=$(mktemp)
  cp -- "$in" "$WORK"
  # The blocks from the bottom of the recipe up, so each is read while its lines are still IN's.
  quoted=()
  for w in "${conflicts[@]}"; do quoted+=("'$w'"); done
  block_set "$WORK" "$in" conflicts - "${quoted[@]}"
  quoted=()
  for w in "${deps[@]}"; do quoted+=("'$w'"); done
  block_set "$WORK" "$in" depends - "${quoted[@]}"
  block_set "$WORK" "$in" _pf_packages - "${pf_pkgs[@]}"
  var_set "$WORK" pkgver "pkgver=$pkgver"
  var_set "$WORK" pkgrel "pkgrel=$rel"
  var_set "$WORK" _kwin "_kwin=$kwin"
  var_set "$WORK" _kwin_tag "_kwin_tag=$tag"
  set_xdata "$WORK" \
    "xdata=(\"source=archledger/plasma-fusion@$recipes\" \"recipes=$recipes\" \"set=$rel\")"

  # Read the result back as makepkg does.
  srcinfo=$(run_makepkg "$WORK" --printsrcinfo) || die "$in: stamped, makepkg cannot read it"
  expect "pkgver = $pkgver"
  expect "pkgrel = $rel"
  expect "arch = any"
  ! grep -q $'^\tinstall = ' <<<"$srcinfo" || die "$in: stamped, it has an install scriptlet"
  [ "$(sed -n 's/^\tdepends = //p' <<<"$srcinfo" | LC_ALL=C sort)" = \
    "$(printf '%s\n' "${deps[@]}" | LC_ALL=C sort)" ] || die "$in: stamped, depends differ"
  [ "$(sed -n 's/^\tconflicts = //p' <<<"$srcinfo" | LC_ALL=C sort)" = \
    "$(printf '%s\n' "${conflicts[@]}" | LC_ALL=C sort)" ] || die "$in: stamped, conflicts differ"
  cp -- "$WORK" "$out"
}

case ${1-} in
  pkgver-of-tag) [ $# = 2 ] || die "$USAGE"; pf_pkgver_of_tag "$2" || exit 2 ;;
  bounds) [ $# = 2 ] || die "$USAGE"; pf_bounds "$2" || exit 2 ;;
  kwin-fusion) shift; stamp_kwin_fusion "$@" ;;
  plasma-fusion) shift; stamp_plasma_fusion "$@" ;;
  full) shift; stamp_full "$@" ;;
  *) die "unknown command '${1-}'" ;;
esac
