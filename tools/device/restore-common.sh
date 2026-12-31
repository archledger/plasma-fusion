#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Shared by the two restore commands. Package wrappers may exec a different script.
set -euo pipefail

lock_restore() {
  mkdir -p -- "$1"
  exec 9>>"$1/setup-restore.lock"
  flock -xn 9 || { echo "Cannot lock $1/setup-restore.lock; retry after setup or restore." >&2; exit 1; }
}

shell_env=()
start_shell() {
  if [ -n "$SHELL_UNIT" ]; then
    systemctl --user start "$SHELL_UNIT"
  elif [ ${#shell_env[@]} -gt 0 ]; then
    env -i "${shell_env[@]}" setsid -f plasmashell 9>&- >/dev/null 2>&1
  else
    setsid -f plasmashell 9>&- >/dev/null 2>&1
  fi
}

restore_path() {
  case /$1/ in
    *//*|*/./*|*/../*) echo "Invalid restore path: $1" >&2; exit 1 ;;
  esac
}

require_source() {
  [[ -L $1 || ( -r $1 && ( -f $1 || -d $1 ) ) ]] ||
    { echo "Missing or unreadable backup entry: $1" >&2; exit 1; }
}

# Stage beside the destination so the final rename stays on one filesystem. Non-empty
# directories need a separate rename; keep the original if rolling it back also fails.
restore_copy() (
  local src=$1 dst=$2 publish=${3:-run} parent stage rc
  if [[ $DRY == 1 || $DRY == --dry-run ]]; then
    "$publish" cp -a "$src" "$dst"
    return
  fi
  parent=$(dirname -- "$dst") || exit
  mkdir -p -- "$parent" || exit
  stage=$(mktemp -d "$parent/.fusion-restore.XXXXXXXX") || exit
  trap 'if [[ ! -e $stage/old && ! -L $stage/old ]]; then rm -rf -- "$stage"; fi' EXIT
  cp -a -- "$src" "$stage/new" || exit
  if [[ $publish != run ]]; then
    "$publish" mv -T -- "$stage/new" "$dst"
    return
  fi
  if [[ -d $dst && ! -L $dst || -d $stage/new && ! -L $stage/new ]]; then
    if [[ -e $dst || -L $dst ]]; then
      mv -T -- "$dst" "$stage/old" || exit
      mv -T -- "$stage/new" "$dst" || {
        rc=$?
        mv -T -- "$stage/old" "$dst" || echo "Original retained at $stage/old" >&2
        exit "$rc"
      }
      rm -rf -- "$stage/old"
      return
    fi
  fi
  mv -T -- "$stage/new" "$dst"
)
