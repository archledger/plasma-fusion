#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# QML compile check: every QML and JavaScript file Plasma Fusion ships compiles with the Qt on
# this machine.
#
#   tools/checks/qml-compile.sh [--warn] [PATH...]      default PATH: packages/
#   tools/checks/qml-compile.sh --compiler              print "PATH VERSION"; exit 3 without one
#
# A newer Qt can reject code an older one accepted, and the engine then refuses the whole file.
# Qt 6.12.0's compiler stops on a typed function parameter it initializes as a binding ("Type
# annotations on default parameters are not supported."), which Qt 6.11 ignored; KWin then could
# not load the navigation effect on Arch and KDE neon (#285). Qt's own compiler decides here, in
# the bytecode-only mode the engine's compilation matches (no imports or types are resolved), so
# the check reports exactly what this Qt rejects and nothing else. It reads .qml, .js and .mjs
# files, upstream-derived ones too; *.test.js files are Node tests, which QML never loads.
#
# The compiler: PF_QMLCACHEGEN, else qmlcachegen in Qt's QT_HOST_LIBEXECS (qtpaths6, qmake6),
# else the distributions' usual places. Without one the check is skipped with a note on stderr,
# or fails with PF_QML_COMPILE=require (CI's newest-Qt job). The Fedora jobs build with Qt 6.11,
# which accepts what 6.12 rejects: the newest Qt is the one that guards.
#
# Findings, one per line as FILE:LINE: RULE message | source:
#   qml-compile   a file this Qt's QML compiler rejects, with the compiler's message
#
# Exit status: 1 when anything is found, 0 otherwise; with --warn always 0 (tools/build.sh).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)

find_compiler() {
  if [ -n "${PF_QMLCACHEGEN:-}" ]; then
    [ -x "$PF_QMLCACHEGEN" ] && printf '%s\n' "$PF_QMLCACHEGEN"
    return
  fi
  local tool dir candidate
  for tool in qtpaths6 qtpaths-qt6 /usr/lib/qt6/bin/qtpaths /usr/lib64/qt6/bin/qtpaths qmake6; do
    command -v "$tool" >/dev/null 2>&1 || continue
    case $tool in
      qmake6) dir=$("$tool" -query QT_HOST_LIBEXECS 2>/dev/null) || continue ;;
      *) dir=$("$tool" --query QT_HOST_LIBEXECS 2>/dev/null) || continue ;;
    esac
    if [ -n "$dir" ] && [ -x "$dir/qmlcachegen" ]; then
      printf '%s\n' "$dir/qmlcachegen"
      return
    fi
  done
  for candidate in /usr/lib/qt6/qmlcachegen /usr/lib/qt6/libexec/qmlcachegen \
      /usr/lib64/qt6/libexec/qmlcachegen /usr/lib/x86_64-linux-gnu/qt6/libexec/qmlcachegen; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
}

compiler=$(find_compiler)
version=""
[ -z "$compiler" ] || version=$("$compiler" --version 2>/dev/null | awk '{print $NF; exit}')

if [ "${1:-}" = --compiler ]; then
  [ -n "$compiler" ] || exit 3
  printf '%s %s\n' "$compiler" "$version"
  exit 0
fi
warn=0
if [ "${1:-}" = --warn ]; then
  warn=1
  shift
fi
[ "$#" -gt 0 ] || set -- "$ROOT/packages"

if [ -z "$compiler" ]; then
  if [ "${PF_QML_COMPILE:-}" = require ]; then
    echo "qml-compile: no Qt QML compiler (qmlcachegen) found, and PF_QML_COMPILE=require" >&2
    exit 1
  fi
  echo "qml-compile: no Qt QML compiler (qmlcachegen) found; skipped" >&2
  exit 0
fi

files=()
for path in "$@"; do
  if [ -f "$path" ]; then
    files+=("$path")
  else
    while IFS= read -r -d '' f; do
      files+=("$f")
    done < <(find "$path" -type f \( -name '*.qml' -o -name '*.js' -o -name '*.mjs' \) \
               ! -name '*.test.js' -print0 | sort -z)
  fi
done

PF_QML_COMPILE_WORK=$(mktemp -d)
export PF_QML_COMPILE_WORK
trap 'rm -rf "$PF_QML_COMPILE_WORK"' EXIT
# One compiler run per file, in parallel. A file it rejects leaves the compiler's message in
# N.log and its own name in N.failed; the resource path only has to carry the file's suffix.
n=0
for f in "${files[@]}"; do
  printf '%s\0%s\0' "$n" "$f"
  n=$((n + 1))
done | xargs -0 -r -n 2 -P "$(nproc 2>/dev/null || echo 2)" bash -c '
  compiler=$0 id=$1 file=$2 work=$PF_QML_COMPILE_WORK
  if ! "$compiler" --only-bytecode --resource-path "/pf/$id/${file##*/}" -o "$work/$id.cpp" \
      "$file" >"$work/$id.log" 2>&1; then
    printf "%s" "$file" >"$work/$id.failed"
  fi
  rm -f "$work/$id.cpp"' "$compiler"

report() {  # MARKER: the findings of one rejected file
  local file log rel errors error line message source
  file=$(cat "$1")
  log=${1%.failed}.log
  rel=$file
  case $file in "$ROOT"/*) rel=${file#"$ROOT"/} ;; esac
  # The compiler prints FILE:LINE:COLUMN: error: MESSAGE for each error it finds.
  errors=$(grep -o -E ':[0-9]+:[0-9]+: error: .*' "$log" || true)
  [ -n "$errors" ] || errors=":1:1: error: $(tr '\n' ' ' <"$log" | cut -c1-300)"
  while IFS= read -r error; do
    line=$(printf '%s' "$error" | cut -d: -f2)
    message=${error#*: error: }
    source=$(sed -n "${line}p" "$file" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
    printf '%s:%s: qml-compile %s | %s\n' "$rel" "$line" "$message" "$source"
  done <<<"$errors"
}

rejected=0
while IFS= read -r -d '' marker; do
  report "$marker"
  rejected=$((rejected + 1))
done < <(find "$PF_QML_COMPILE_WORK" -name '*.failed' -print0 | sort -z) >"$PF_QML_COMPILE_WORK/findings"
sort -t: -k1,1 -k2,2n "$PF_QML_COMPILE_WORK/findings"
echo "qml-compile: ${#files[@]} file(s) compiled with qmlcachegen $version, $rejected rejected" >&2
[ "$warn" = 1 ] && exit 0
[ "$rejected" = 0 ]
