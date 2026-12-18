#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# scripts/install.sh --full-restore and full-Arch uninstall with real libalpm (arch-full-restore.c),
# pacman, pacman-key, vercmp, gpg, makepkg, and sudo inside docker.io/library/archlinux:base.
# Covers all 19 qualification scenarios under both dash and sh (bash, Arch's /bin/sh), plus the C
# unit test suite (arch-full-restore-unit.c) under ASan/UBSan and real Step 1 chroot makepkg +
# --sysroot=/host host-ABI compilation.
#
#   podman run --rm --cap-add=SYS_ADMIN --security-opt apparmor=unconfined \
#     -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
#     bash /src/tools/tests/packages/arch-full-restore.sh
#
# shellcheck source-path=SCRIPTDIR
set -euo pipefail
TOP=$(cd "$(dirname "$0")/../../.." && pwd)
# shellcheck source=arch-full-lib.sh
. "$TOP/tools/tests/packages/arch-full-lib.sh"
INSTALLER=$TOP/scripts/install.sh
RESTORE_C_SRC=$TOP/tools/system/arch-full-restore.c
RESTORE_UNIT_SRC=$TOP/tools/system/tests/arch-full-restore-unit.c
[ "$(id -u)" = 0 ] ||
  { echo "arch-full-restore: run as root in an archlinux container" >&2; exit 1; }

W=/srv/pf-restore   # fixtures, repositories, and compiled helpers (0755 so alpm/tester can read)
ROOT=''             # publish drops the system's own /var/lib/pacman/sync/<db>.db copy
SECTION=plasma-fusion-full
SERVER=file://$W/repo/$SECTION
SEVEN="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
SPY=$W/pacman-key.log
GPGDIR=/etc/pacman.d/gnupg
RECORD=/var/lib/plasma-fusion/full-restore.txt

rm -rf -- "$W" && mkdir -p "$W" && chmod 755 "$W"
# tester runs copies inside $W so the host source checkout does not need world-read permissions.
cp -- "$INSTALLER" "$W/install.sh" && chmod 644 "$W/install.sh"
cp -- "$RESTORE_C_SRC" "$W/arch-full-restore.c" && chmod 644 "$W/arch-full-restore.c"
INSTALLER=$W/install.sh
RESTORE_C=$W/arch-full-restore.c

# Clean up wrappers and fake metadata packages if arch-full-install.sh ran earlier in the container.
rm -f /usr/local/bin/pacman /usr/local/bin/pacman-key
stale_fakes=()
for desc in /var/lib/pacman/local/*/desc; do
  [ -f "$desc" ] || continue
  if grep -qx 'arch-full-install\.sh' "$desc"; then
    stale_fakes+=("$(awk '/^%NAME%$/ { getline; print; exit }' "$desc")")
  fi
done
if [ "${#stale_fakes[@]}" -gt 0 ]; then
  /usr/bin/pacman -Rdd --noconfirm "${stale_fakes[@]}" >/dev/null
fi
rm -rf -- /var/lib/plasma-fusion /usr/share/plasma-fusion /var/lib/pacman/sync/* \
  /var/lib/pacman/db.lck

awk '/^[[:space:]]*\[/ && $0 !~ /^\[options\]/ { exit } { print }' /etc/pacman.conf >"$W/options"
if grep -q 'file:///srv/pf-' /etc/pacman.conf || ! grep -q '^\[core\]' /etc/pacman.conf; then
  {
    cat "$W/options"
    printf '\n[core]\nInclude = /etc/pacman.d/mirrorlist\n\n'
    printf '[extra]\nInclude = /etc/pacman.d/mirrorlist\n'
  } >/etc/pacman.conf
fi

pacman -Syu --noconfirm --needed sudo dash diffutils gcc >/dev/null
# Pre-download real base, base-devel, and git packages once for Scenario 19's real pacman -r +
# makepkg + --sysroot chroot check.
mkdir -p "$W/chroot-pkgs" "$W/empty-db"
pacman -Syw --noconfirm --cachedir "$W/chroot-pkgs" --dbpath "$W/empty-db" \
  base base-devel git >/dev/null
rm -rf -- "$W/empty-db"

grep -q '^sec' < <(gpg --homedir "$GPGDIR" --batch --list-secret-keys --with-colons 2>/dev/null) ||
  /usr/bin/pacman-key --init >/dev/null 2>&1
id -u tester >/dev/null 2>&1 || useradd -m tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
chmod 440 /etc/sudoers.d/tester

# Compile production helper and test-hooked (-DPF_TEST_HOOKS) helper once.
HELPER=$W/pf-arch-restore
HELPER_HOOKS=$W/pf-arch-restore-hooks
gcc -std=c11 -O2 -Wall -Wextra -Werror "$RESTORE_C" -lalpm -o "$HELPER"
gcc -std=c11 -O2 -Wall -Wextra -Werror -DPF_TEST_HOOKS "$RESTORE_C" -lalpm -o "$HELPER_HOOKS"
chmod 755 "$HELPER" "$HELPER_HOOKS"

# Disposable signing key for the fixture full repository.
export GNUPGHOME=$W/gnupg
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-gen-key 'Full repo test <full@example.invalid>' ed25519 sign \
  never 2>/dev/null
FP=$(gpg --list-keys --with-colons full@example.invalid | awk -F: '/^fpr/ { print $10; exit }')
gpg --armor --export "$FP" >"$W/key.asc"
chmod 644 "$W/key.asc"

# Fake session tools + cmp guard (mirrors arch-full-install.sh).
# $W/run is 0777 so unprivileged tester hooks (build-hook, stop-hook, fake plasma-fusion) can write
# flags and logs there while $W itself stays 0755 root-owned.
mkdir -p "$W/bin" "$W/run"
chmod 777 "$W/run"
printf '%s\n' '#!/bin/sh' 'echo "cmp: not installed" >&2' 'exit 127' >"$W/bin/cmp"
printf '%s\n' '#!/bin/sh' 'echo "s \"KWin version: 6.8.4\nQt Version: 6.12.1\""' >"$W/bin/busctl"
# shellcheck disable=SC2016 # the fake's own expansions
printf '%s\n' '#!/bin/sh' "printf '%s\n' \"plasma-fusion \$*\" >>$W/run/fake.log" \
  '[ "$1" = version ] && echo 0.9.1' 'exit 0' >"$W/bin/plasma-fusion"
chmod 755 "$W/bin/cmp" "$W/bin/busctl" "$W/bin/plasma-fusion"

# pacman-key wrapper allows Scenario 16 to simulate an interrupted --delete failure.
# shellcheck disable=SC2016 # the wrapper's own expansions
printf '%s\n' '#!/bin/sh' "printf '%s\n' \"\$*\" >>$SPY" \
  "[ -e $W/fail-delete ] && case \" \$* \" in *' --delete '*) exit 1 ;; esac" \
  'exec /usr/bin/pacman-key "$@"' >/usr/local/bin/pacman-key
chmod 755 /usr/local/bin/pacman-key

# Test-mode Plasma running check and stop hook (exercising pre-stop vs between-step races).
cat >"$W/plasma-check.sh" <<EOF
#!/bin/sh
[ -e "$W/run/plasma-running" ]
EOF
cat >"$W/stop-hook.sh" <<EOF
#!/bin/sh
set -eu
printf 'stop-hook\n' >>"$W/run/fake.log"
rm -f "$W/run/plasma-running"
if [ -r "$W/stop-action" ]; then
  sudo bash -eu "$W/stop-action"
fi
exit 0
EOF
chmod 755 "$W/plasma-check.sh" "$W/stop-hook.sh"

# Test-mode Step 1 build hook for Scenarios 1-17: reads real sync DBs from chroot-pacman.conf,
# writes build-manifest.tsv (TAB-separated), and builds real .pkg.tar.zst archives for the 7
# stock packages including usr/share/plasma-fusion/built-against/navigation.
cat >"$W/build-hook.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
conf='' stage='' manifest='' aur_src=''
while [ $# -gt 0 ]; do
  case $1 in
    --conf) conf=$2; shift ;;
    --stage) stage=$2; shift ;;
    --manifest) manifest=$2; shift ;;
    --aur-src) aur_src=$2; shift ;;
  esac
  shift
done
if [ -n "${PF_TEST_HOOK_FAIL:-}" ]; then
  echo "simulated Step 1 build failure" >&2
  exit 1
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/db" "$stage"
chmod 755 "$work" "$work/db"
pm_sudo=''
[ "$(id -u)" = 0 ] || pm_sudo=sudo
LC_ALL=C $pm_sudo pacman --config "$conf" --dbpath "$work/db" -Sy >/dev/null
[ -z "$pm_sudo" ] || $pm_sudo chown -R "$(id -u):$(id -g)" "$work/db"
repos=$(pacman-conf --config "$conf" --repo-list)
: >"$manifest"
kwin_repo='' kwin_ver=''
while IFS= read -r r; do
  [ -n "$r" ] || continue
  sha=$(sha256sum "$work/db/sync/$r.db" | awk '{print $1}')
  printf 'repo\t%s\t%s\n' "$r" "$sha" >>"$manifest"
  if [ -z "$kwin_repo" ]; then
    si=$(LC_ALL=C pacman --config "$conf" --dbpath "$work/db" -Si "$r/kwin" 2>/dev/null || true)
    if [ -n "$si" ]; then
      v=$(printf '%s\n' "$si" | awk '/^Version[[:space:]]*:/ { print $3; exit }')
      if [ -n "$v" ]; then
        kwin_repo=$r
        kwin_ver=$v
      fi
    fi
  fi
done <<<"$repos"
[ -n "$kwin_repo" ] && [ -n "$kwin_ver" ] || { echo "hook: no kwin in sync repos" >&2; exit 1; }
printf 'kwin_repo\t%s\n' "$kwin_repo" >>"$manifest"
printf 'kwin_ver\t%s\n' "$kwin_ver" >>"$manifest"
if [ "${PF_TEST_OMIT_DEPS:-0}" != 1 ]; then
  printf 'dep\t%s\tkwin\t%s\n' "$kwin_repo" "$kwin_ver" >>"$manifest"
  for dname in ${PF_TEST_EXTRA_DEPS:-}; do
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      dsi=$(LC_ALL=C pacman --config "$conf" --dbpath "$work/db" -Si "$r/$dname" 2>/dev/null || true)
      if [ -n "$dsi" ]; then
        dv=$(printf '%s\n' "$dsi" | awk '/^Version[[:space:]]*:/ { print $3; exit }')
        if [ -n "$dv" ]; then
          printf 'dep\t%s\t%s\t%s\n' "$r" "$dname" "$dv" >>"$manifest"
          break
        fi
      fi
    done <<<"$repos"
  done
fi

up=${kwin_ver#*:}
up=${up%%-*}
pkgver=${PF_TEST_BUILD_PKGVER:-0.9.1-1}
nav_kwin=${PF_TEST_NAV_KWIN:-$up}
seven="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation
  plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
for p in $seven; do
  rm -rf "$work/p" && mkdir -p "$work/p"
  printf 'pkgname = %s\npkgbase = plasma-fusion\npkgver = %s\narch = any\nsize = 0\n' \
    "$p" "$pkgver" >"$work/p/.PKGINFO"
  if [ "$p" = plasma-fusion ]; then
    for pd in ${PF_TEST_PKG_DEPS:-}; do
      printf 'depend = %s\n' "$pd" >>"$work/p/.PKGINFO"
    done
  fi
  pkg_file=$stage/$p-$pkgver-any.pkg.tar.zst
  if [ "$p" = plasma-fusion-navigation ]; then
    mkdir -p "$work/p/usr/share/plasma-fusion/built-against"
    printf 'kwin=%s\n' "$nav_kwin" >"$work/p/usr/share/plasma-fusion/built-against/navigation"
    bsdtar --zstd -cf "$pkg_file" -C "$work/p" .PKGINFO usr
  else
    bsdtar --zstd -cf "$pkg_file" -C "$work/p" .PKGINFO
  fi
  printf 'pkg\t%s\t%s\t%s\n' "$p" "$pkgver" "$pkg_file" >>"$manifest"
done
cp -- "$manifest" "${manifest%/*}/last-manifest.tsv" 2>/dev/null || true
if [ -n "${PF_TEST_SAVE_MANIFEST-}" ]; then
  cp -- "$manifest" "$PF_TEST_SAVE_MANIFEST"
fi
EOF
chmod 755 "$W/build-hook.sh"

# Minimal 7-split fixture PKGBUILD for Scenario 19 (real pacman -r + chroot makepkg).
mkdir -p "$W/fixture-aur"
cat >"$W/fixture-aur/PKGBUILD" <<'EOF'
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
pkgbase=plasma-fusion
pkgname=(plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation
         plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry)
pkgver=0.9.1
pkgrel=1
pkgdesc="Fixture Plasma Fusion stock build"
arch=(any)
license=('GPL-2.0-or-later')
makedepends=(kwin plasma-workspace)
options=(!debug)

package_plasma-fusion() {
  depends=(kwin plasma-workspace)
  install -d "$pkgdir/usr/share/plasma-fusion"
}
package_plasma-fusion-decoration() { :; }
package_plasma-fusion-settings() { :; }
package_plasma-fusion-navigation() {
  local kv
  kv=$(LC_ALL=C pacman -Q kwin | awk '{print $2}' | sed 's/^[0-9]*://; s/-[^-]*$//')
  install -d "$pkgdir/usr/share/plasma-fusion/built-against"
  printf 'kwin=%s\n' "$kv" >"$pkgdir/usr/share/plasma-fusion/built-against/navigation"
}
package_plasma-fusion-quicklook() { :; }
package_plasma-fusion-copytext() { :; }
package_plasma-fusion-style() { :; }
package_plasma-fusion-launcherentry() { :; }
EOF
chmod 755 "$W/fixture-aur"
chmod 644 "$W/fixture-aur/PKGBUILD"

# Package and repo helpers.
POOL=$W/pool
mkdir -p "$POOL" "$W/set" "$W/tree/usr/share/plasma-fusion" "$W/repo"
pkg() { # NAME VERSION [ARCH] [LINE...]: cached clean package path, or explicit arch/extra lines
  local name=$1 ver=$2 arch=${3:-any}
  local f=$POOL/$name-$ver-$arch.pkg.tar.zst
  if [ $# -le 3 ]; then
    [ -e "$f" ] || mkpkg "$POOL" "$name" "$ver" "$arch" || return 1
    echo "$f"
    return 0
  fi
  shift 3
  local d
  d=$(mktemp -d -p "$W/pool")
  chmod 755 "$d"
  mkpkg "$d" "$name" "$ver" "$arch" "$@" || return 1
  chmod 644 "$d/$name-$ver-$arch.pkg.tar.zst"
  echo "$d/$name-$ver-$arch.pkg.tar.zst"
}
offer() { # REPO SPEC...: SPEC is NAME=VERSION or NAME=VERSION@ARCH
  local r=$1 s nv name ver arch
  local -a files=()
  shift
  for s in "$@"; do
    nv=${s%@*}
    arch=any
    [ "$nv" = "$s" ] || arch=${s##*@}
    name=${nv%%=*}
    ver=${nv#*=}
    files+=("$(pkg "$name" "$ver" "$arch")") || return 1
  done
  publish "$r" "${files[@]}"
}
EXTRA69=(kwin=6.9.0-1@x86_64 plasma-workspace=6.9.0-1 plasma-desktop=6.9.0-1
  bluedevil=1:6.9.0-1 plasma-nm=6.9.0-1 plasma-pa=6.9.0-1)
offer_extra69() {
  local s o
  local -a words=()
  for s in "${EXTRA69[@]}"; do
    for o in "$@"; do [ "${o%%=*}" != "${s%%=*}" ] || continue 2; done
    words+=("$s")
  done
  offer extra "${words[@]}" "$@"
}
repo() { printf '[%s]\nSigLevel = Never\nServer = file://%s/repo/%s\n\n' "$1" "$W" "$1"; }
full_section() {
  printf '# [%s] comment above section to preserve\n[%s]\nServer = %s\n\n' \
    "$SECTION" "$SECTION" "$SERVER"
}
write_conf() { # [EXTRA_OPTIONS] REPOS...
  local extra_opts=$1 r
  shift
  {
    cat "$W/options"
    printf '# [%s] comment in options to preserve\n' "$SECTION"
    [ -z "$extra_opts" ] || printf '%s\n' "$extra_opts"
    printf '\n'
    full_section
    for r in "$@"; do
      if [ "$r" = multilib ]; then
        printf '[multilib]\n# user added later\nSigLevel = Never\n'
        printf 'Server = file://%s/repo/multilib\n\n' "$W"
      else
        repo "$r"
      fi
    done
  } >/etc/pacman.conf
}

# Build full set 157 with xdata = set=157 and full-profile record, and install the baseline 6.8
# full system once so snap-full can be restored cleanly before every check.
mkpkg "$W/set" kwin-fusion 6.8.4.pf1-157 x86_64 \
  "provides = kwin=6.8.4" "conflict = kwin" "replaces = kwin" "xdata = set=157"
for n in $SEVEN; do
  mkpkg "$W/set" "$n" 0.9.1-157 any "xdata = set=157"
done
printf '%s\n' kwin=6.8.4.pf1-157 tag=v6.8.4-pf1 >"$W/tree/usr/share/plasma-fusion/full-profile"
deps=("depend = kwin-fusion=6.8.4.pf1-157")
for n in $SEVEN; do deps+=("depend = $n=0.9.1-157"); done
for n in plasma-desktop plasma-workspace; do deps+=("depend = $n>=6.8.0" "depend = $n<6.8.80"); done
MKPKG_TREE=$W/tree mkpkg "$W/set" plasma-fusion-full 0.9.1-157 any "${deps[@]}" \
  "conflict = bluedevil>=1:6.8.80" "conflict = plasma-nm>=6.8.80" "conflict = plasma-pa>=6.8.80" \
  "xdata = set=157"
for f in "$W/set"/*.pkg.tar.zst; do gpg --batch --detach-sign -u "$FP" "$f"; done
SET_FILES=("$W/set"/*)

write_conf '' core extra multilib
offer core
offer_extra69 unrelated-app=2.0-1
offer multilib
publish "$SECTION" "${SET_FILES[@]}"
/usr/bin/pacman-key --add "$W/key.asc" >/dev/null 2>&1
/usr/bin/pacman-key --lsign-key "$FP" >/dev/null 2>&1

base_full=(
  "$W/set/kwin-fusion-6.8.4.pf1-157-x86_64.pkg.tar.zst"
  "$W/set/plasma-fusion-full-0.9.1-157-any.pkg.tar.zst"
)
for n in $SEVEN; do
  base_full+=("$W/set/$n-0.9.1-157-any.pkg.tar.zst")
done
for s in plasma-workspace=6.8.4-1 plasma-desktop=6.8.4-1 bluedevil=1:6.8.4-1 \
  plasma-nm=6.8.4-1 unrelated-app=1.0-1; do
  base_full+=("$(pkg "${s%%=*}" "${s#*=}" any)")
done
/usr/bin/pacman -U --noconfirm "${base_full[@]}" >/dev/null

mkdir -p /var/lib/plasma-fusion
{
  cat "$W/options"
  printf '\n'
  repo core
  repo extra
  printf '[multilib]\n# user added later\nSigLevel = Never\nServer = file://%s/repo/multilib\n\n' \
    "$W"
} >/var/lib/plasma-fusion/pacman.conf.bak
cat >"$RECORD" <<EOF
# Plasma Fusion full profile on Arch: the system before install.sh --full (complete=1: it installed)
system=arch
kwin=6.8.4-1
key=added
section=added
section_name=$SECTION
key_fp=$FP
pacman_conf_backup=/var/lib/plasma-fusion/pacman.conf.bak
complete=1
EOF

mkdir -p "$W/snap-full"
cp -a /etc/pacman.conf "$W/snap-full/pacman.conf"
cp -a "$GPGDIR" "$W/snap-full/gnupg"
cp -a /var/lib/pacman/local "$W/snap-full/local"
cp -a /var/lib/plasma-fusion "$W/snap-full/plasma-fusion"
cp -a /usr/share/plasma-fusion "$W/snap-full/usr-share-pf"

reset_full() {
  gpgconf --homedir "$GPGDIR" --kill all >/dev/null 2>&1 || true
  rm -rf -- "$GPGDIR" /var/lib/pacman/local /var/lib/plasma-fusion /var/cache/pacman/pkg/* \
    /var/lib/pacman/sync/* /var/lib/pacman/db.lck /usr/share/plasma-fusion \
    /var/tmp/pf-arch-chroot.* \
    "$W/fail-delete" "$W/run/plasma-running" "$W/stop-action"
  cp -a "$W/snap-full/gnupg" "$GPGDIR"
  cp -a "$W/snap-full/local" /var/lib/pacman/local
  cp -a "$W/snap-full/pacman.conf" /etc/pacman.conf
  cp -a "$W/snap-full/plasma-fusion" /var/lib/plasma-fusion
  cp -a "$W/snap-full/usr-share-pf" /usr/share/plasma-fusion
  chmod 755 /var/lib/plasma-fusion
  chmod 644 "$RECORD"
  : >/var/log/pacman.log
  : >"$SPY" && : >"$W/run/fake.log" && chmod 666 "$SPY" "$W/run/fake.log"
  offer core && offer_extra69 unrelated-app=2.0-1 && offer multilib &&
    publish "$SECTION" "${SET_FILES[@]}"
}

# Build PATH without cc/gcc for Scenario 19(b)'s real --sysroot=/host check.
NOGCC_BIN=$W/nogcc-bin
mkdir -p "$NOGCC_BIN"
for b in /usr/bin/*; do
  bn=${b##*/}
  case $bn in cc | gcc) continue ;; esac
  ln -sfn "$b" "$NOGCC_BIN/$bn"
done
chmod 755 "$NOGCC_BIN"

# inst OUT ARGS...: run install.sh as tester from a TTY/SSH session (no graphical DISPLAY).
# Override USE_BUILD_HOOK / USE_HELPER / USE_RESTORE_SRC / USE_AUR_SRC / EXTRA_ENV as needed.
inst() {
  local out=$1
  shift
  local -a env_args=(
    HOME=/home/tester
    PATH="${INST_PATH:-$W/bin:/usr/local/bin:/usr/bin}"
    TERM=xterm
    PLASMA_FUSION_DEV=1
    PLASMA_FUSION_DEV_VERSION=0.9.1
    PLASMA_FUSION_DEV_SERIES=6.8
    PLASMA_FUSION_DEV_FULL_ARCH=1
    "PLASMA_FUSION_DEV_FULL_ARCH_REPO=$SECTION=$SERVER"
    "PLASMA_FUSION_DEV_ARCH_KEY=$W/key.asc"
    "PLASMA_FUSION_DEV_ARCH_KEY_FP=$FP"
    "PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$W/plasma-check.sh"
    "PLASMA_FUSION_DEV_ARCH_STOP_HOOK=$W/stop-hook.sh"
  )
  if [ "${USE_BUILD_HOOK-1}" = 1 ]; then
    env_args+=("PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$W/build-hook.sh")
  fi
  if [ "${USE_HELPER-1}" = 1 ]; then
    env_args+=("PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=${HELPER_BIN:-$HELPER}")
  fi
  if [ -n "${USE_RESTORE_SRC-}" ]; then
    env_args+=("PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$USE_RESTORE_SRC")
  fi
  if [ -n "${USE_AUR_SRC-}" ]; then
    env_args+=("PLASMA_FUSION_DEV_AUR_SRC=$USE_AUR_SRC")
  fi
  if [ -n "${PF_TEST_BUILD_PKGVER-}" ]; then
    env_args+=("PF_TEST_BUILD_PKGVER=$PF_TEST_BUILD_PKGVER")
  fi
  if [ -n "${PF_TEST_NAV_KWIN-}" ]; then
    env_args+=("PF_TEST_NAV_KWIN=$PF_TEST_NAV_KWIN")
  fi
  if [ -n "${PF_TEST_HOOK_FAIL-}" ]; then
    env_args+=("PF_TEST_HOOK_FAIL=$PF_TEST_HOOK_FAIL")
  fi
  if [ -n "${PF_TEST_COMMIT_FAULT-}" ]; then
    env_args+=("PF_TEST_COMMIT_FAULT=$PF_TEST_COMMIT_FAULT")
  fi
  if [ -n "${PF_TEST_SAVE_MANIFEST-}" ]; then
    env_args+=("PF_TEST_SAVE_MANIFEST=$PF_TEST_SAVE_MANIFEST")
  fi
  if [ -n "${PF_TEST_EXTRA_DEPS-}" ]; then
    env_args+=("PF_TEST_EXTRA_DEPS=$PF_TEST_EXTRA_DEPS")
  fi
  if [ -n "${PF_TEST_PKG_DEPS-}" ]; then
    env_args+=("PF_TEST_PKG_DEPS=$PF_TEST_PKG_DEPS")
  fi
  if [ -n "${PF_TEST_OMIT_DEPS-}" ]; then
    env_args+=("PF_TEST_OMIT_DEPS=$PF_TEST_OMIT_DEPS")
  fi
  RC=0
  runuser -u tester -- env -i "${env_args[@]}" "$SH" "$INSTALLER" "$@" >"$out" 2>&1 </dev/null ||
    RC=$?
}
rc() {
  [ "$RC" = "$1" ] && return 0
  fail "install.sh exited $RC, not $1"
  tail -n 30 "$2" | sed 's/^/    | /' >&2
  return 1
}
said() {
  local o=$1 t
  shift
  for t in "$@"; do grep -qF -- "$t" "$o" || fail "the output lacks: $t"; done
}
state() {
  {
    echo "## pacman.conf"
    sha256sum /etc/pacman.conf
    echo "## keyring"
    (cd "$GPGDIR" && find . -type f ! -name 'S.*' ! -name random_seed ! -name '.#*' \
      -exec sha256sum {} + | LC_ALL=C sort -k 2)
    echo "## local database"
    find /var/lib/pacman/local -printf '%P %s %T@\n' | LC_ALL=C sort
    echo "## sync"
    ls -A /var/lib/pacman/sync
    echo "## pacman.log"
    cat /var/log/pacman.log
    echo "## /var/lib/plasma-fusion"
    ls -A /var/lib/plasma-fusion 2>/dev/null || true
    echo "## full-profile"
    test -e /usr/share/plasma-fusion/full-profile && echo present || echo absent
  } >"$1"
}
unchanged() {
  state "$W/state.now"
  diff -u "$1" "$W/state.now" >&2 || fail "the system changed"
}
packages() { pacman -Q; find /var/lib/pacman/local -printf '%P %s %T@\n' | LC_ALL=C sort; }
key_present() {
  gpg --homedir "$GPGDIR" --no-permission-warning --batch --list-keys "$FP" >/dev/null 2>&1 ||
    fail "the key $FP is missing from pacman's keyring"
}
key_absent() {
  if gpg --homedir "$GPGDIR" --no-permission-warning --batch --list-keys "$FP" >/dev/null 2>&1; then
    fail "the key $FP is still in pacman's keyring"
  fi
}
assert_stock_restored() { # KWIN_VER STOCK_VER
  local kv=$1 sv=$2 n
  local up=${kv#*:}
  up=${up%%-*}
  [ "$(pacman -Qq kwin 2>/dev/null || true)" = kwin ] ||
    fail "pacman -Qq kwin: $(pacman -Qq kwin 2>&1)"
  [ "$(pacman -Q kwin 2>/dev/null || true)" = "kwin $kv" ] ||
    fail "pacman -Q kwin: $(pacman -Q kwin 2>&1)"
  for bad in kwin-fusion plasma-fusion-full; do
    if pacman -Q "$bad" >/dev/null 2>&1; then fail "$bad is still installed"; fi
  done
  [ ! -e /usr/share/plasma-fusion/full-profile ] || fail "full-profile marker still present"
  for n in $SEVEN; do
    [ "$(pacman -Q "$n" 2>/dev/null || true)" = "$n $sv" ] ||
      fail "pacman -Q $n: $(pacman -Q "$n" 2>&1)"
    if grep -q '^set=' "/var/lib/pacman/local/$n-$sv/desc" 2>/dev/null; then
      fail "$n-$sv still carries xdata set="
    fi
  done
  [ -r /usr/share/plasma-fusion/built-against/navigation ] ||
    { fail "missing built-against/navigation"; return 1; }
  has /usr/share/plasma-fusion/built-against/navigation "kwin=$up"
}
assert_cleaned_up() {
  ! grep -q "^\[$SECTION\]" /etc/pacman.conf || fail "[$SECTION] still present in /etc/pacman.conf"
  key_absent
  [ ! -e "$RECORD" ] || fail "full-restore.txt still exists"
  [ ! -e /var/lib/plasma-fusion/pacman.conf.bak ] || fail "pacman.conf backup still exists"
}
assert_recovery_intact() {
  grep -q "^\[$SECTION\]" /etc/pacman.conf || fail "[$SECTION] was removed on failure"
  key_present
  [ -s "$RECORD" ] || fail "full-restore.txt was removed on failure"
}
assert_single_tx() {
  local s c
  s=$(grep -c 'transaction started' /var/log/pacman.log || true)
  c=$(grep -c 'transaction completed' /var/log/pacman.log || true)
  [ "$s" = 1 ] && [ "$c" = 1 ] ||
    fail "expected 1 transaction in pacman.log, found started=$s completed=$c"
}
# Run build-hook.sh against a non-full chroot config for direct-helper checks.
build_hook_manifest() { # PREFIX REPO...
  local tag=$1 r
  shift
  mkdir -p "$W/$tag-dir" && chmod 700 "$W/$tag-dir"
  {
    cat "$W/options"
    for r in "$@"; do repo "$r"; done
  } >"$W/$tag-chroot.conf"
  "$W/build-hook.sh" --conf "$W/$tag-chroot.conf" --stage "$W/$tag-dir" \
    --manifest "$W/$tag-manifest.tsv" --aur-src "$W/fixture-aur"
}

# 1. [extra] one series ahead (6.8 full -> 6.9 stock): single prepare & commit, stock kwin,
#    7 stock 0.9.1-1 without xdata set=, absent plasma-pa stays absent, unrelated-app upgraded,
#    comments & [multilib] preserved, ordered cleanup.
check_series_ahead_extra_restore() {
  reset_full || return 1
  : >"$W/run/plasma-running"
  inst "$W/o1" --full-restore --yes
  rc 0 "$W/o1" || return 1
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  has "$W/run/fake.log" "stop-hook"
  for hp in "plasma-workspace 6.9.0-1" "plasma-desktop 6.9.0-1" "bluedevil 1:6.9.0-1" \
    "plasma-nm 6.9.0-1" "unrelated-app 2.0-1"; do
    local p=${hp% *}
    [ "$(pacman -Q "$p" 2>/dev/null || true)" = "$hp" ] ||
      fail "pacman -Q $p: $(pacman -Q "$p" 2>&1)"
  done
  if pacman -Q plasma-pa >/dev/null 2>&1; then fail "absent plasma-pa was pulled in"; fi
  has /etc/pacman.conf "# [$SECTION] comment in options to preserve" \
    "# [$SECTION] comment above section to preserve" "[multilib]" "# user added later"
  assert_cleaned_up
  said "$W/o1" "plasma-fusion update"
}

# 2. [extra-testing] ahead of [extra]: kwin + plasma-workspace from [extra-testing], bluedevil only
#    in [extra], navigation built against [extra-testing]'s kwin.
check_testing_priority_restore() {
  reset_full || return 1
  write_conf '' core extra-testing extra
  offer extra-testing kwin=6.9.1-1@x86_64 plasma-workspace=6.9.1-1
  offer_extra69
  inst "$W/o2" --full-restore --yes
  rc 0 "$W/o2" || return 1
  assert_single_tx
  assert_stock_restored 6.9.1-1 0.9.1-1
  [ "$(pacman -Q plasma-workspace 2>/dev/null || true)" = "plasma-workspace 6.9.1-1" ] ||
    fail "plasma-workspace did not come from [extra-testing]: $(pacman -Q plasma-workspace 2>&1)"
  [ "$(pacman -Q bluedevil 2>/dev/null || true)" = "bluedevil 1:6.9.0-1" ] ||
    fail "bluedevil did not come from [extra]: $(pacman -Q bluedevil 2>&1)"
  assert_cleaned_up
}

# 3. [kde-unstable] ahead of [extra-testing] and [extra]: kwin + plasma-workspace from
#    [kde-unstable], bluedevil from [extra].
check_beta_priority_restore() {
  reset_full || return 1
  write_conf '' core kde-unstable extra-testing extra
  offer kde-unstable kwin=6.9.90-1@x86_64 plasma-workspace=6.9.90-1
  offer extra-testing kwin=6.9.1-1@x86_64 plasma-workspace=6.9.1-1
  offer_extra69
  inst "$W/o3" --full-restore --yes
  rc 0 "$W/o3" || return 1
  assert_single_tx
  assert_stock_restored 6.9.90-1 0.9.1-1
  [ "$(pacman -Q plasma-workspace 2>/dev/null || true)" = "plasma-workspace 6.9.90-1" ] ||
    fail "plasma-workspace did not come from [kde-unstable]: $(pacman -Q plasma-workspace 2>&1)"
  [ "$(pacman -Q bluedevil 2>/dev/null || true)" = "bluedevil 1:6.9.0-1" ] ||
    fail "bluedevil did not come from [extra]: $(pacman -Q bluedevil 2>&1)"
  assert_cleaned_up
}

# 4. [kde-unstable] and [extra-testing] enabled without kwin: build and swap take [extra]'s kwin.
check_fallback_to_extra_kwin() {
  reset_full || return 1
  write_conf '' core kde-unstable extra-testing extra
  offer kde-unstable kde-meta-unrelated=1.0-1
  offer extra-testing
  offer_extra69
  rm -f "$W/run/s4-manifest.tsv"
  PF_TEST_SAVE_MANIFEST=$W/run/s4-manifest.tsv inst "$W/o4" --full-restore --yes
  rc 0 "$W/o4" || return 1
  has "$W/run/s4-manifest.tsv" "$(printf 'kwin_repo\textra')" "$(printf 'kwin_ver\t6.9.0-1')"
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  assert_cleaned_up
}

# 5. Stock 0.9.0-1 vs installed 0.9.1-157 refused with exit 3 BEFORE Plasma stop, BEFORE host DB
#    refresh, and with host + record completely unchanged.
check_older_pkgver_refused_before_stop() {
  reset_full || return 1
  : >"$W/run/plasma-running"
  state "$W/s5"
  PF_TEST_BUILD_PKGVER=0.9.0-1 inst "$W/o5" --full-restore --yes
  rc 3 "$W/o5" || return 1
  said "$W/o5" "installed 0.9.1-157" "AUR built 0.9.0-1" "Retry install.sh --full-restore" \
    "Nothing was changed."
  lacks "$W/run/fake.log" '^stop-hook$'
  unchanged "$W/s5"
}

# 6. Advance installed plasma-fusion pkgver to 0.9.2-158 between Step 1 and Step 2 -> exit 3
#    under lock before prepare, zero package changes, recovery data intact.
check_version_drift_under_lock_refused() {
  local drift_pkg
  reset_full || return 1
  drift_pkg=$(pkg plasma-fusion 0.9.2-158 any "xdata = set=158")
  : >"$W/run/plasma-running"
  printf '/usr/bin/pacman -Udd --noconfirm "%s" >/dev/null\n' "$drift_pkg" >"$W/stop-action"
  # Capture the manifest from a standalone hook run (non-full repos) for direct helper exit 3.
  build_hook_manifest s6 core extra multilib
  inst "$W/o6" --full-restore --yes
  rc 3 "$W/o6" || return 1
  said "$W/o6" "no packages were changed"
  [ "$(pacman -Q plasma-fusion 2>/dev/null || true)" = "plasma-fusion 0.9.2-158" ] ||
    fail "plasma-fusion changed after lock refusal: $(pacman -Q plasma-fusion 2>&1)"
  [ "$(pacman -Qq kwin 2>/dev/null || true)" = kwin-fusion ] ||
    fail "kwin-fusion was removed on lock refusal: $(pacman -Qq kwin 2>&1)"
  pacman -Q plasma-fusion-full >/dev/null 2>&1 || fail "plasma-fusion-full was removed"
  assert_recovery_intact
  packages >"$W/p6" 2>/dev/null
  local hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s6-manifest.tsv" >"$W/o6h" 2>"$W/o6h.err" || hrc=$?
  [ "$hrc" = 3 ] || fail "direct helper exited $hrc, not 3: $(cat "$W/o6h.err")"
  said "$W/o6h.err" "refused under lock: plasma-fusion would downgrade pkgver"
  packages | diff -u "$W/p6" - >&2 || fail "direct helper mutated packages on exit 3"
}

# 7. From original 0.9.1-157, succeed cleanly with matching 0.9.1-1 and newer 0.9.2-1.
check_matching_and_newer_stock_retries() {
  local sv
  for sv in 0.9.1-1 0.9.2-1; do
    reset_full || return 1
    PF_TEST_BUILD_PKGVER=$sv inst "$W/o7-$sv" --full-restore --yes
    rc 0 "$W/o7-$sv" || return 1
    assert_single_tx
    assert_stock_restored 6.9.0-1 "$sv"
    assert_cleaned_up
  done
}

# 8. Failing build hook stops before Plasma stop / transaction; host completely unchanged.
check_build_failure_leaves_host_unchanged() {
  reset_full || return 1
  : >"$W/run/plasma-running"
  state "$W/s8"
  PF_TEST_HOOK_FAIL=1 inst "$W/o8" --full-restore --yes
  rc 1 "$W/o8" || return 1
  said "$W/o8" "stock build hook failed"
  lacks "$W/run/fake.log" '^stop-hook$'
  unchanged "$W/s8"
}

# 9. Swap [extra-testing] and [extra] order in /etc/pacman.conf keeping identical .db digests ->
#    direct helper exit 4, install.sh exit 3, zero package changes.
check_reordered_repos_same_digests() {
  reset_full || return 1
  write_conf '' core extra-testing extra
  offer extra-testing kwin=6.9.1-1@x86_64 plasma-workspace=6.9.1-1
  offer_extra69
  : >"$W/run/plasma-running"
  cat >"$W/stop-action" <<EOF
{
  cat "$W/options"
  printf '\n'
  cat <<'EOC'
# [plasma-fusion-full] comment above section to preserve
[plasma-fusion-full]
Server = $SERVER

[core]
SigLevel = Never
Server = file://$W/repo/core

[extra]
SigLevel = Never
Server = file://$W/repo/extra

[extra-testing]
SigLevel = Never
Server = file://$W/repo/extra-testing

EOC
} >/etc/pacman.conf
EOF
  packages >"$W/p9"
  inst "$W/o9" --full-restore --yes
  rc 3 "$W/o9" || return 1
  said "$W/o9" "repository snapshots or repository order changed" "no packages were changed"
  packages | diff -u "$W/p9" - >&2 || fail "packages changed on repo reorder"
  assert_recovery_intact

  # Direct helper check with manifest built in [extra-testing, extra] order vs reordered conf.
  write_conf '' core extra-testing extra
  build_hook_manifest s9 core extra-testing extra
  write_conf '' core extra extra-testing
  local hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s9-manifest.tsv" >"$W/o9h" 2>"$W/o9h.err" || hrc=$?
  [ "$hrc" = 4 ] || fail "direct helper exited $hrc, not 4: $(cat "$W/o9h.err")"
  said "$W/o9h.err" "repository order mismatch"
  packages | diff -u "$W/p9" - >&2 || fail "direct helper mutated packages on exit 4"
}

# 10. ABI-scoped snapshot drift between Step 1 and Step 2:
#     (a) Unrelated [extra] package bump (unrelated-app 2.0-1 -> 2.1-1) with complete dep closure ->
#         proceeds cleanly (exit 0) in one transaction and upgrades unrelated-app.
#     (b) Build-dependency version bump (plasma-workspace 6.9.0-1 -> 6.9.0-2, kwin unchanged) ->
#         direct helper exit 4, install.sh exit 3, zero package changes.
#     (c) Incomplete dep closure (plasma-fusion declares depend = plasma-workspace, manifest omits
#         dep plasma-workspace) on rotated [extra] -> direct helper exit 4, zero package changes.
#     (d) Strict manifest without any dep entries on rotated [extra] -> direct helper exit 4,
#         zero package changes (fail-closed).
check_snapshot_drift() {
  # (a) Unrelated [extra] rotation with kwin and plasma-workspace unchanged succeeds.
  reset_full || return 1
  : >/var/log/pacman.log
  : >"$W/run/plasma-running"
  cat >"$W/stop-action" <<EOF
rm -rf "$W/repo/extra" && mkdir -p "$W/repo/extra"
for f in \
  "$POOL/kwin-6.9.0-1-x86_64.pkg.tar.zst" \
  "$POOL/plasma-workspace-6.9.0-1-any.pkg.tar.zst" \
  "$POOL/plasma-desktop-6.9.0-1-any.pkg.tar.zst" \
  "$POOL/bluedevil-1:6.9.0-1-any.pkg.tar.zst" \
  "$POOL/plasma-nm-6.9.0-1-any.pkg.tar.zst" \
  "$(pkg unrelated-app 2.1-1 any)"; do
  ln -s -- "\$f" "$W/repo/extra/"
done
repo-add -q "$W/repo/extra/extra.db.tar.gz" "$W/repo/extra"/*.pkg.tar.zst
rm -f /var/lib/pacman/sync/extra.db
EOF
  PF_TEST_EXTRA_DEPS="plasma-workspace" PF_TEST_PKG_DEPS="kwin plasma-workspace" \
    inst "$W/o10a" --full-restore --yes
  rc 0 "$W/o10a" || return 1
  said "$W/o10a" "sync database rotated during build"
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  [ "$(pacman -Q unrelated-app 2>/dev/null || true)" = "unrelated-app 2.1-1" ] ||
    fail "unrelated-app was not upgraded after benign [extra] rotation: $(pacman -Q unrelated-app 2>&1)"
  assert_cleaned_up

  # (b) Build dependency (plasma-workspace) drifts while kwin stays 6.9.0-1 -> exit 3 (helper exit 4).
  reset_full || return 1
  : >"$W/run/plasma-running"
  cat >"$W/stop-action" <<EOF
rm -rf "$W/repo/extra" && mkdir -p "$W/repo/extra"
for f in \
  "$POOL/kwin-6.9.0-1-x86_64.pkg.tar.zst" \
  "$(pkg plasma-workspace 6.9.0-2 any)" \
  "$POOL/plasma-desktop-6.9.0-1-any.pkg.tar.zst" \
  "$POOL/bluedevil-1:6.9.0-1-any.pkg.tar.zst" \
  "$POOL/plasma-nm-6.9.0-1-any.pkg.tar.zst" \
  "$POOL/unrelated-app-2.0-1-any.pkg.tar.zst"; do
  ln -s -- "\$f" "$W/repo/extra/"
done
repo-add -q "$W/repo/extra/extra.db.tar.gz" "$W/repo/extra"/*.pkg.tar.zst
rm -f /var/lib/pacman/sync/extra.db
EOF
  packages >"$W/p10"
  PF_TEST_EXTRA_DEPS="plasma-workspace" PF_TEST_PKG_DEPS="kwin plasma-workspace" \
    inst "$W/o10b" --full-restore --yes
  rc 3 "$W/o10b" || return 1
  said "$W/o10b" "snapshot drift in build dependency 'plasma-workspace'" \
    "repository snapshots or repository order changed" "no packages were changed"
  packages | diff -u "$W/p10" - >&2 || fail "packages changed on build-dependency drift"
  assert_recovery_intact

  # Direct helper exit 4 on build-dependency drift.
  offer_extra69 unrelated-app=2.0-1
  PF_TEST_EXTRA_DEPS="plasma-workspace" PF_TEST_PKG_DEPS="kwin plasma-workspace" \
    build_hook_manifest s10b core extra multilib
  offer extra kwin=6.9.0-1@x86_64 plasma-workspace=6.9.0-2 plasma-desktop=6.9.0-1 \
    bluedevil=1:6.9.0-1 plasma-nm=6.9.0-1 unrelated-app=2.0-1
  local hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s10b-manifest.tsv" >"$W/o10bh" 2>"$W/o10bh.err" || hrc=$?
  [ "$hrc" = 4 ] || fail "direct helper on dep drift exited $hrc, not 4: $(cat "$W/o10bh.err")"
  said "$W/o10bh.err" "snapshot drift in build dependency 'plasma-workspace'"
  packages | diff -u "$W/p10" - >&2 || fail "direct helper mutated packages on dep drift"

  # (c) Incomplete dep closure (plasma-workspace declared in .PKGINFO but omitted from manifest) -> exit 4.
  offer_extra69 unrelated-app=2.0-1
  PF_TEST_EXTRA_DEPS="" PF_TEST_PKG_DEPS="kwin plasma-workspace" \
    build_hook_manifest s10c core extra multilib
  offer_extra69 unrelated-app=2.2-1
  hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s10c-manifest.tsv" >"$W/o10ch" 2>"$W/o10ch.err" || hrc=$?
  [ "$hrc" = 4 ] || fail "direct helper on incomplete dep manifest exited $hrc, not 4: $(cat "$W/o10ch.err")"
  said "$W/o10ch.err" "not covered by build manifest dep snapshot"
  packages | diff -u "$W/p10" - >&2 || fail "direct helper mutated packages on incomplete dep manifest"

  # (d) Legacy manifest with zero dep entries fails closed with exit 4 on any .db rotation.
  offer_extra69 unrelated-app=2.0-1
  PF_TEST_OMIT_DEPS=1 PF_TEST_EXTRA_DEPS="" PF_TEST_PKG_DEPS="" \
    build_hook_manifest s10d core extra multilib
  offer_extra69 unrelated-app=2.3-1
  hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s10d-manifest.tsv" >"$W/o10dh" 2>"$W/o10dh.err" || hrc=$?
  [ "$hrc" = 4 ] || fail "direct helper on zero-dep manifest exited $hrc, not 4: $(cat "$W/o10dh.err")"
  said "$W/o10dh.err" "snapshot drift in [extra]"
  packages | diff -u "$W/p10" - >&2 || fail "direct helper mutated packages on zero-dep manifest drift"
}

# 11. Remove installed held bluedevil from sync repos -> exit 1 before prepare, nothing changed.
check_missing_held_target() {
  reset_full || return 1
  offer extra kwin=6.9.0-1@x86_64 plasma-workspace=6.9.0-1 plasma-desktop=6.9.0-1 \
    plasma-nm=6.9.0-1
  packages >"$W/p11"
  inst "$W/o11" --full-restore --yes
  rc 1 "$W/o11" || return 1
  said "$W/o11" "missing sync target for installed held package 'bluedevil'"
  packages | diff -u "$W/p11" - >&2 || fail "packages changed on missing held target"
  assert_recovery_intact
}

# 12. Conflicting package causes alpm_trans_prepare to fail -> exit 1, zero package changes,
#     recovery data intact.
check_prepare_conflict() {
  local bad_addon
  reset_full || return 1
  /usr/bin/pacman -U --noconfirm "$(pkg kwin-addon 1.0-1 any)" >/dev/null
  bad_addon=$(pkg kwin-addon 1.1-1 any "conflict = kwin")
  publish extra "$(pkg kwin 6.9.0-1 x86_64)" "$(pkg plasma-workspace 6.9.0-1 any)" \
    "$(pkg plasma-desktop 6.9.0-1 any)" "$(pkg bluedevil 1:6.9.0-1 any)" \
    "$(pkg plasma-nm 6.9.0-1 any)" "$bad_addon"
  packages >"$W/p12"
  inst "$W/o12" --full-restore --yes
  rc 1 "$W/o12" || return 1
  said "$W/o12" "transaction preparation failed" "conflicting packages"
  packages | diff -u "$W/p12" - >&2 || fail "packages changed on prepare conflict"
  assert_recovery_intact
}

# 13. Prepare verification guards: (a) IgnorePkg = bluedevil exit 3 before prepare; (b) live
#     held downgrade & unexpected replacement prompt rejected before commit; (c) C unit suite
#     under ASan/UBSan.
check_prepare_verification_guards() {
  # (a) IgnorePkg = bluedevil refuses exit 3 before prepare.
  reset_full || return 1
  write_conf 'IgnorePkg = bluedevil' core extra multilib
  packages >"$W/p13a"
  inst "$W/o13a" --full-restore --yes
  rc 3 "$W/o13a" || return 1
  said "$W/o13a" "blocked by IgnorePkg" "no packages were changed"
  packages | diff -u "$W/p13a" - >&2 || fail "packages changed under IgnorePkg"
  assert_recovery_intact

  # (b1) Held member downgrade in sync DB rejected before prepare.
  reset_full || return 1
  offer_extra69 bluedevil=1:6.8.3-1
  packages >"$W/p13b1"
  inst "$W/o13b1" --full-restore --yes
  rc 1 "$W/o13b1" || return 1
  said "$W/o13b1" "refused held downgrade for 'bluedevil'"
  packages | diff -u "$W/p13b1" - >&2 || fail "packages changed on held downgrade"
  assert_recovery_intact

  # (b2) Unexpected ALPM_QUESTION_REPLACE_PKG via replaces rejected before commit.
  reset_full || return 1
  local rep_pkg
  rep_pkg=$(pkg unrelated-replacement 2.0-1 any "replaces = unrelated-app")
  publish extra "$(pkg kwin 6.9.0-1 x86_64)" "$(pkg plasma-workspace 6.9.0-1 any)" \
    "$(pkg plasma-desktop 6.9.0-1 any)" "$(pkg bluedevil 1:6.9.0-1 any)" \
    "$(pkg plasma-nm 6.9.0-1 any)" "$rep_pkg"
  packages >"$W/p13b2"
  inst "$W/o13b2" --full-restore --yes
  rc 1 "$W/o13b2" || return 1
  said "$W/o13b2" "unexpected replacement prompt"
  packages | diff -u "$W/p13b2" - >&2 || fail "packages changed on unexpected replacement"
  assert_recovery_intact

  # (b3) Installed stock kwin newer than sync kwin refuses exit 3 without package changes.
  reset_full || return 1
  /usr/bin/pacman -Rdd --noconfirm kwin-fusion >/dev/null
  /usr/bin/pacman -Udd --noconfirm "$(pkg kwin 6.9.1-1 x86_64)" >/dev/null
  packages >"$W/p13b3"
  local hrc_b3=0
  "$HELPER" --mode uninstall --config /etc/pacman.conf --exclude-repo "$SECTION" \
    >"$W/o13b3" 2>"$W/o13b3.err" || hrc_b3=$?
  [ "$hrc_b3" = 3 ] || fail "direct helper local kwin downgrade exited $hrc_b3, not 3: $(cat "$W/o13b3.err")"
  said "$W/o13b3.err" "unexpected downgrade of 'kwin'"
  packages | diff -u "$W/p13b3" - >&2 || fail "packages changed on local kwin downgrade refusal"

  # (c) Run C unit harness under ASan/UBSan (only once across shells unless not built yet).
  local unit_bin=$W/pf-arch-restore-unit
  if [ ! -x "$unit_bin" ]; then
    if ! gcc -std=c11 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined \
      "$RESTORE_UNIT_SRC" -lalpm -o "$unit_bin" 2>"$W/unit-build.err"; then
      fail "ASan/UBSan unit build failed: $(cat "$W/unit-build.err")"
      return 1
    fi
    chmod 755 "$unit_bin"
  fi
  "$unit_bin" >"$W/unit.out" 2>"$W/unit.err" ||
    { fail "arch-full-restore-unit failed: $(cat "$W/unit.err")"; return 1; }
  has "$W/unit.out" "arch-full-restore-unit: ok (8 suites)"
}

# 14. Commit faults via test-only -DPF_TEST_HOOKS binary: (a) fail_after_remove after kwin-fusion
#     removal -> broken missing-kwin state keeps recovery data and subsequent --full-restore under
#     0700 /var/lib/plasma-fusion exits 1 (not 0 "nothing to do"); (b) drop_done_event -> ret == 0
#     without ALPM_EVENT_TRANSACTION_DONE exits 1 and keeps recovery data intact.
check_commit_failure_after_removal_and_missing_done() {
  # Wrap HELPER_HOOKS with explicit fault env because sudo resets unpreserved env vars.
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=fail_after_remove "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-fail-after-remove"
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=drop_done_event "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-drop-done"
  chmod 755 "$W/helper-fail-after-remove" "$W/helper-drop-done"

  # (a) Commit failure after kwin-fusion removal.
  reset_full || return 1
  HELPER_BIN=$W/helper-fail-after-remove inst "$W/o14a" --full-restore --yes
  rc 1 "$W/o14a" || return 1
  said "$W/o14a" "Actual local package database state:" "  kwin " "(absent)" \
    "  kwin-fusion " "Do NOT start Plasma" \
    "Neither plasma-fusion-full nor kwin-fusion remains and stock kwin is absent." \
    "sudo pacman -Syu kwin" "install.sh --full-restore"
  assert_recovery_intact
  if pacman -Qq kwin >/dev/null 2>&1; then fail "expected missing kwin after fail_after_remove"; fi

  # Broken missing-kwin retry under 0700 /var/lib/plasma-fusion must exit 1, never 0.
  chmod 700 /var/lib/plasma-fusion
  inst "$W/o14a-retry" --full-restore --yes
  rc 1 "$W/o14a-retry" || return 1
  said "$W/o14a-retry" "NOT in a clean stock state" "Do NOT start Plasma"
  lacks "$W/o14a-retry" "nothing to do"
  chmod 755 /var/lib/plasma-fusion
  assert_recovery_intact

  # Broken missing-kwin state with plasma-fusion still installed must also route uninstall (readable
  # and 0700) into recovery exit 1 without deleting plasma-fusion via stock pacman -Rns.
  local tx_14a
  tx_14a=$(grep -c 'transaction started' /var/log/pacman.log || true)
  inst "$W/o14a-uninstall-readable" uninstall --package-only --yes
  rc 1 "$W/o14a-uninstall-readable" || return 1
  said "$W/o14a-uninstall-readable" "NOT in a clean stock state" "Do NOT start Plasma" \
    "install.sh uninstall --package-only"
  lacks "$W/o14a-uninstall-readable" "nothing to do"
  pacman -Q plasma-fusion >/dev/null 2>&1 ||
    fail "uninstall on missing-kwin state deleted plasma-fusion via stock pacman -Rns"
  assert_recovery_intact

  chmod 700 /var/lib/plasma-fusion
  inst "$W/o14a-uninstall-hidden" uninstall --package-only --yes
  chmod 755 /var/lib/plasma-fusion
  rc 1 "$W/o14a-uninstall-hidden" || return 1
  said "$W/o14a-uninstall-hidden" "NOT in a clean stock state" "Do NOT start Plasma" \
    "install.sh uninstall --package-only"
  lacks "$W/o14a-uninstall-hidden" "nothing to do"
  pacman -Q plasma-fusion >/dev/null 2>&1 ||
    fail "0700 uninstall on missing-kwin state deleted plasma-fusion via stock pacman -Rns"
  assert_recovery_intact
  [ "$(grep -c 'transaction started' /var/log/pacman.log || true)" = "$tx_14a" ] ||
    fail "uninstall retry after o14a started an unexpected pacman transaction"

  # (b) Commit returns 0 without ALPM_EVENT_TRANSACTION_DONE.
  reset_full || return 1
  HELPER_BIN=$W/helper-drop-done inst "$W/o14b" --full-restore --yes
  rc 1 "$W/o14b" || return 1
  said "$W/o14b" "ALPM_EVENT_TRANSACTION_DONE" "Do NOT start Plasma"
  assert_recovery_intact

  # (c) Signal caught during STATE_PREPARED (integrity check and fileconflicts check) aborts
  #     before any package is modified, keeping kwin-fusion and plasma-fusion-full installed.
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=signal_before_tx "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-signal-before-tx"
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=signal_before_tx_fileconflicts "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-signal-before-tx-fc"
  chmod 755 "$W/helper-signal-before-tx" "$W/helper-signal-before-tx-fc"
  for tag_helper in "s14c:$W/helper-signal-before-tx" "s14d:$W/helper-signal-before-tx-fc"; do
    local tag=${tag_helper%%:*} hbin=${tag_helper#*:}
    reset_full || return 1
    packages >"$W/p-$tag"
    HELPER_BIN=$hbin inst "$W/o-$tag" --full-restore --yes
    rc 1 "$W/o-$tag" || return 1
    said "$W/o-$tag" "interrupted by signal" "Do NOT start Plasma"
    packages | diff -u "$W/p-$tag" - >&2 || fail "$tag modified packages on pre-tx signal"
    pacman -Q kwin-fusion >/dev/null 2>&1 || fail "$tag removed kwin-fusion"
    pacman -Q plasma-fusion-full >/dev/null 2>&1 || fail "$tag removed plasma-fusion-full"
    assert_recovery_intact
  done
}

# 15. Failed Step 5 post-commit check keeps section, key, and full-restore.txt intact (both via
#     NoExtract missing navigation record through install.sh and direct helper mismatch).
check_failed_post_check_keeps_recovery_data() {
  # (a) NoExtract drops built-against/navigation during transaction -> Step 5 fails exit 1.
  reset_full || return 1
  write_conf 'NoExtract = usr/share/plasma-fusion/built-against/navigation' core extra multilib
  inst "$W/o15a" --full-restore --yes
  rc 1 "$W/o15a" || return 1
  said "$W/o15a" "post-check failed" "missing built-against record"
  assert_recovery_intact

  # (b) Direct helper post-check on mismatched kwin=6.8.4 inside built-against/navigation.
  reset_full || return 1
  PF_TEST_NAV_KWIN=6.8.4 build_hook_manifest s15 core extra multilib
  local hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s15-manifest.tsv" >"$W/o15b" 2>"$W/o15b.err" || hrc=$?
  [ "$hrc" = 1 ] || fail "direct helper exited $hrc, not 1: $(cat "$W/o15b.err")"
  said "$W/o15b.err" "post-check failed" "has kwin=6.8.4, expected kwin=6.9.0"
  assert_recovery_intact
}

# 16. Failing pacman-key --delete keeps full-restore.txt and names remaining key step; retry
#     under 0700 /var/lib/plasma-fusion rechecks stock state, deletes key, removes record last.
check_interrupted_cleanup_and_retry() {
  reset_full || return 1
  : >"$W/fail-delete"
  inst "$W/o16a" --full-restore --yes
  rm -f "$W/fail-delete"
  rc 1 "$W/o16a" || return 1
  said "$W/o16a" "remove key $FP"
  ! grep -q "^\[$SECTION\]" /etc/pacman.conf || fail "section was not removed before key step"
  key_present
  [ -s "$RECORD" ] || fail "full-restore.txt was deleted despite failed key cleanup"

  chmod 700 /var/lib/plasma-fusion
  : >"$SPY"
  inst "$W/o16-dry" --full-restore --dry-run
  rc 0 "$W/o16-dry" || return 1
  said "$W/o16-dry" "root-only"
  [ ! -s "$SPY" ] || fail "--dry-run invoked pacman-key"

  # Hidden 0700 pending --full-restore record must refuse stock uninstall exit 3 without removing
  # the seven restored stock packages or deleting full-restore.txt.
  inst "$W/o16-uninstall-hidden" uninstall --package-only --yes
  rc 3 "$W/o16-uninstall-hidden" || return 1
  said "$W/o16-uninstall-hidden" "install.sh --full-restore"
  assert_stock_restored 6.9.0-1 0.9.1-1
  key_present
  chmod 755 /var/lib/plasma-fusion
  [ -s "$RECORD" ] || fail "hidden pending uninstall deleted full-restore.txt"
  chmod 700 /var/lib/plasma-fusion

  inst "$W/o16b" --full-restore --yes
  chmod 755 /var/lib/plasma-fusion
  rc 0 "$W/o16b" || return 1
  said "$W/o16b" "Pending Arch full-profile cleanup finished"
  assert_stock_restored 6.9.0-1 0.9.1-1
  assert_cleaned_up
}

# 17. Pre-existing section=present and key=present keep config section and keyring key untouched
#     while deleting full-restore.txt.
check_preexisting_section_and_key_preserved() {
  reset_full || return 1
  cat >"$RECORD" <<EOF
# Plasma Fusion full profile on Arch
system=arch
kwin=6.8.4-1
key=present
section=present
section_name=$SECTION
key_fp=$FP
pacman_conf_backup=
complete=1
EOF
  inst "$W/o17" --full-restore --yes
  rc 0 "$W/o17" || return 1
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  grep -q "^\[$SECTION\]" /etc/pacman.conf || fail "pre-existing [$SECTION] was removed"
  key_present
  [ ! -e "$RECORD" ] || fail "full-restore.txt was not removed"
}

# 18. Full Arch uninstall --package-only --yes removes plasma-fusion-full, kwin-fusion, all 7
#     packages + plasma-fusion-debug, installs stock kwin + held upgrades + sysupgrade in one
#     transaction, and cleans up section, key, and full-restore.txt.
check_full_arch_uninstall_single_transaction() {
  reset_full || return 1
  /usr/bin/pacman -U --noconfirm "$(pkg plasma-fusion-debug 0.9.1-157 any "xdata = set=157")" \
    >/dev/null
  : >/var/log/pacman.log
  : >"$W/run/plasma-running"
  inst "$W/o18" uninstall --package-only --yes
  rc 0 "$W/o18" || return 1
  assert_single_tx
  has "$W/run/fake.log" "stop-hook"
  lacks "$W/run/fake.log" '^plasma-fusion restore$'
  [ "$(pacman -Qq kwin 2>/dev/null || true)" = kwin ] ||
    fail "pacman -Qq kwin: $(pacman -Qq kwin 2>&1)"
  [ "$(pacman -Q kwin 2>/dev/null || true)" = "kwin 6.9.0-1" ] ||
    fail "pacman -Q kwin: $(pacman -Q kwin 2>&1)"
  for gone in kwin-fusion plasma-fusion-full $SEVEN plasma-fusion-debug; do
    if pacman -Q "$gone" >/dev/null 2>&1; then fail "$gone was not removed by uninstall"; fi
  done
  [ ! -e /usr/share/plasma-fusion/full-profile ] || fail "full-profile marker still present"
  for hp in "plasma-workspace 6.9.0-1" "bluedevil 1:6.9.0-1" "unrelated-app 2.0-1"; do
    [ "$(pacman -Q "${hp% *}" 2>/dev/null || true)" = "$hp" ] ||
      fail "pacman -Q ${hp% *}: $(pacman -Q "${hp% *}" 2>&1)"
  done
  if pacman -Q plasma-pa >/dev/null 2>&1; then fail "absent plasma-pa was pulled in"; fi
  assert_cleaned_up

  # Interrupted uninstall via -DPF_TEST_HOOKS (fail_after_remove) + retry under readable and 0700
  # /var/lib/plasma-fusion: must exit 1 (NOT 0), never delete plasma-fusion via stock pacman -Rns,
  # and keep recovery state intact.
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=fail_after_remove "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-fail-after-remove"
  chmod 755 "$W/helper-fail-after-remove"
  reset_full || return 1
  : >/var/log/pacman.log
  HELPER_BIN=$W/helper-fail-after-remove inst "$W/o18b" uninstall --package-only --yes
  rc 1 "$W/o18b" || return 1
  said "$W/o18b" "Actual local package database state:" "  kwin " "(absent)" \
    "Neither plasma-fusion-full nor kwin-fusion remains and stock kwin is absent." \
    "sudo pacman -Syu kwin" "install.sh uninstall --package-only"
  assert_recovery_intact
  if pacman -Qq kwin >/dev/null 2>&1; then fail "expected missing kwin after uninstall fail_after_remove"; fi

  local tx_before
  tx_before=$(grep -c 'transaction started' /var/log/pacman.log || true)
  [ "$tx_before" = 1 ] || fail "expected 1 started transaction in pacman.log, got $tx_before"

  inst "$W/o18b-retry-readable" uninstall --package-only --yes
  rc 1 "$W/o18b-retry-readable" || return 1
  said "$W/o18b-retry-readable" "NOT in a clean stock state" "Do NOT start Plasma" \
    "install.sh uninstall --package-only"
  lacks "$W/o18b-retry-readable" "nothing to do"
  assert_recovery_intact

  chmod 700 /var/lib/plasma-fusion
  inst "$W/o18b-retry-hidden" uninstall --package-only --yes
  chmod 755 /var/lib/plasma-fusion
  rc 1 "$W/o18b-retry-hidden" || return 1
  said "$W/o18b-retry-hidden" "NOT in a clean stock state" "Do NOT start Plasma" \
    "install.sh uninstall --package-only"
  lacks "$W/o18b-retry-hidden" "nothing to do"
  assert_recovery_intact
  local tx_after
  tx_after=$(grep -c 'transaction started' /var/log/pacman.log || true)
  [ "$tx_after" = "$tx_before" ] ||
    fail "retry uninstall ran unexpected pacman transaction ($tx_before -> $tx_after)"

  # (c) Commit returns 0 without ALPM_EVENT_TRANSACTION_DONE on uninstall -> exits 1 and keeps
  #     recovery state intact.
  printf '#!/bin/sh\nexec env PF_TEST_COMMIT_FAULT=drop_done_event "%s" "$@"\n' \
    "$HELPER_HOOKS" >"$W/helper-drop-done"
  chmod 755 "$W/helper-drop-done"
  reset_full || return 1
  HELPER_BIN=$W/helper-drop-done inst "$W/o18c" uninstall --package-only --yes
  rc 1 "$W/o18c" || return 1
  said "$W/o18c" "ALPM_EVENT_TRANSACTION_DONE" "Do NOT start Plasma"
  assert_recovery_intact
}

# 19. Real Step 1 (pacman -r + chroot makepkg of minimal 7-split fixture PKGBUILD against file://
#     Arch repos without DEV_ARCH_BUILD_HOOK), real --sysroot=/host host-ABI compile check, and
#     XferCommand exit-3 refusal.
check_real_chroot_makepkg_sysroot_and_xfercommand() {
  # (c) XferCommand = /bin/true refused with exit 3 and nothing changed.
  reset_full || return 1
  build_hook_manifest s19c core extra multilib
  write_conf 'XferCommand = /bin/true' core extra multilib
  state "$W/s19c"
  local hrc=0
  "$HELPER" --mode restore --config /etc/pacman.conf --exclude-repo "$SECTION" \
    --manifest "$W/s19c-manifest.tsv" >"$W/o19c-h" 2>"$W/o19c-h.err" || hrc=$?
  [ "$hrc" = 3 ] || fail "direct helper with XferCommand exited $hrc, not 3"
  said "$W/o19c-h.err" "XferCommand"
  inst "$W/o19c" --full-restore --yes
  rc 3 "$W/o19c" || return 1
  said "$W/o19c" "XferCommand" "Nothing was changed."
  unchanged "$W/s19c"

  # Build the real file:// [extra] repository once containing base, base-devel, git + stock 6.9.0.
  local real_extra=$W/repo/extra-real
  if [ ! -f "$real_extra/extra.db.tar.gz" ]; then
    mkdir -p "$real_extra" && chmod 755 "$real_extra"
    local f
    for f in "$W"/chroot-pkgs/*.pkg.tar.zst; do
      ln -s "$f" "$real_extra/${f##*/}"
    done
    local -a stock_extra=(
      "$(pkg kwin 6.9.0-1 x86_64)"
      "$(pkg plasma-workspace 6.9.0-1 any)"
      "$(pkg plasma-desktop 6.9.0-1 any)"
      "$(pkg bluedevil 1:6.9.0-1 any)"
      "$(pkg plasma-nm 6.9.0-1 any)"
      "$(pkg plasma-pa 6.9.0-1 any)"
      "$(pkg unrelated-app 2.0-1 any)"
    )
    for f in "${stock_extra[@]}"; do
      ln -s "$f" "$real_extra/${f##*/}"
    done
    repo-add -q "$real_extra/extra.db.tar.gz" "$real_extra"/*.pkg.tar.zst >/dev/null
  fi
  publish_real_extra() {
    rm -rf -- "$W/repo/extra"
    cp -a "$real_extra" "$W/repo/extra"
    rm -f -- /var/lib/pacman/sync/extra.db
  }

  # (a) Real Step 1 (pacman -r + chroot makepkg) with host gcc and no DEV_ARCH_BUILD_HOOK.
  reset_full || return 1
  publish_real_extra
  USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC=$RESTORE_C USE_AUR_SRC=$W/fixture-aur \
    inst "$W/o19a" --full-restore --yes
  rc 0 "$W/o19a" || return 1
  said "$W/o19a" "Step 1: bootstrapping clean chroot"
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  assert_cleaned_up
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(a)"
  fi

  # (b) Real --sysroot=/host host-ABI compile check with cc/gcc absent from tester's PATH and
  #     arch-full-restore.c read from the installed system tree (/usr/share/plasma-fusion/...).
  reset_full || return 1
  publish_real_extra
  mkdir -p /usr/share/plasma-fusion/tools/system
  cp -- "$RESTORE_C" /usr/share/plasma-fusion/tools/system/arch-full-restore.c
  chmod 644 /usr/share/plasma-fusion/tools/system/arch-full-restore.c
  INST_PATH="$W/bin:$NOGCC_BIN" USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC='' \
    USE_AUR_SRC=$W/fixture-aur inst "$W/o19b" --full-restore --yes
  rc 0 "$W/o19b" || return 1
  said "$W/o19b" "Step 1: bootstrapping clean chroot"
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  assert_cleaned_up
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(b)"
  fi

  # (d) Real --sysroot=/host minimal compiler chroot (base gcc binutils, CHROOT unset) on
  #     uninstall --package-only --yes with cc/gcc absent from tester's PATH.
  reset_full || return 1
  publish_real_extra
  mkdir -p /usr/share/plasma-fusion/tools/system
  cp -- "$RESTORE_C" /usr/share/plasma-fusion/tools/system/arch-full-restore.c
  chmod 644 /usr/share/plasma-fusion/tools/system/arch-full-restore.c
  INST_PATH="$W/bin:$NOGCC_BIN" USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC='' \
    inst "$W/o19d" uninstall --package-only --yes
  rc 0 "$W/o19d" || return 1
  assert_single_tx
  [ "$(pacman -Qq kwin 2>/dev/null || true)" = kwin ] ||
    fail "pacman -Qq kwin after 19(d) uninstall: $(pacman -Qq kwin 2>&1)"
  [ "$(pacman -Q kwin 2>/dev/null || true)" = "kwin 6.9.0-1" ] ||
    fail "pacman -Q kwin after 19(d) uninstall: $(pacman -Q kwin 2>&1)"
  for gone in kwin-fusion plasma-fusion-full $SEVEN plasma-fusion-debug; do
    if pacman -Q "$gone" >/dev/null 2>&1; then fail "$gone was not removed by 19(d) uninstall"; fi
  done
  assert_cleaned_up
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(d)"
  fi

  # (e) Real Step 1 + libalpm swap skip earlier repo with Usage = Sync Search and pick [extra] (Usage = All).
  reset_full || return 1
  publish_real_extra
  offer search-only kwin=6.9.99-1@x86_64
  {
    cat "$W/options"
    printf '\n'
    full_section
    repo core
    printf '[search-only]\nSigLevel = Never\nUsage = Sync Search\nServer = file://%s/repo/search-only\n\n' "$W"
    printf '[extra]\nSigLevel = Never\nUsage = All\nServer = file://%s/repo/extra\n\n' "$W"
    repo multilib
  } >/etc/pacman.conf
  USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC=$RESTORE_C USE_AUR_SRC=$W/fixture-aur \
    inst "$W/o19e" --full-restore --yes
  rc 0 "$W/o19e" || return 1
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  assert_cleaned_up
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(e)"
  fi

  # (f) Real Step 1 (arch_record_chroot_deps) tolerates an unrelated [extra] package rotation
  #     between chroot build and transaction lock (reproducing Arch mirror pushes mid-build).
  reset_full || return 1
  publish_real_extra
  : >/var/log/pacman.log
  : >"$W/run/plasma-running"
  cat >"$W/stop-action" <<EOF
ln -sf "$(pkg unrelated-app 2.4-1 any)" "$W/repo/extra/unrelated-app-2.4-1-any.pkg.tar.zst"
rm -f "$W/repo/extra/unrelated-app-2.0-1-any.pkg.tar.zst"
repo-add -q "$W/repo/extra/extra.db.tar.gz" "$W/repo/extra/unrelated-app-2.4-1-any.pkg.tar.zst"
rm -f /var/lib/pacman/sync/extra.db
EOF
  USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC=$RESTORE_C USE_AUR_SRC=$W/fixture-aur \
    inst "$W/o19f" --full-restore --yes
  rc 0 "$W/o19f" || return 1
  said "$W/o19f" "sync database rotated during build"
  assert_single_tx
  assert_stock_restored 6.9.0-1 0.9.1-1
  [ "$(pacman -Q unrelated-app 2>/dev/null || true)" = "unrelated-app 2.4-1" ] ||
    fail "unrelated-app was not upgraded in 19(f): $(pacman -Q unrelated-app 2>&1)"
  assert_cleaned_up
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(f)"
  fi

  # (g) Real Step 1 (arch_record_chroot_deps) refuses exit 3 when a real build dependency
  #     (plasma-workspace) bumps in [extra] between chroot build and transaction lock.
  reset_full || return 1
  publish_real_extra
  : >"$W/run/plasma-running"
  cat >"$W/stop-action" <<EOF
ln -sf "$(pkg plasma-workspace 6.9.0-2 any)" "$W/repo/extra/plasma-workspace-6.9.0-2-any.pkg.tar.zst"
rm -f "$W/repo/extra/plasma-workspace-6.9.0-1-any.pkg.tar.zst"
repo-add -q "$W/repo/extra/extra.db.tar.gz" "$W/repo/extra/plasma-workspace-6.9.0-2-any.pkg.tar.zst"
rm -f /var/lib/pacman/sync/extra.db
EOF
  packages >"$W/p19g"
  USE_BUILD_HOOK=0 USE_HELPER=0 USE_RESTORE_SRC=$RESTORE_C USE_AUR_SRC=$W/fixture-aur \
    inst "$W/o19g" --full-restore --yes
  rc 3 "$W/o19g" || return 1
  said "$W/o19g" "snapshot drift in build dependency 'plasma-workspace'" "no packages were changed"
  packages | diff -u "$W/p19g" - >&2 || fail "packages changed on 19(g) real chroot dep drift"
  assert_recovery_intact
  if compgen -G '/var/tmp/pf-arch-chroot.*' >/dev/null; then
    fail "leftover clean chroot directory in /var/tmp after 19(g)"
  fi
}

CHECKS=(
  check_series_ahead_extra_restore
  check_testing_priority_restore
  check_beta_priority_restore
  check_fallback_to_extra_kwin
  check_older_pkgver_refused_before_stop
  check_version_drift_under_lock_refused
  check_matching_and_newer_stock_retries
  check_build_failure_leaves_host_unchanged
  check_reordered_repos_same_digests
  check_snapshot_drift
  check_missing_held_target
  check_prepare_conflict
  check_prepare_verification_guards
  check_commit_failure_after_removal_and_missing_done
  check_failed_post_check_keeps_recovery_data
  check_interrupted_cleanup_and_retry
  check_preexisting_section_and_key_preserved
  check_full_arch_uninstall_single_transaction
  check_real_chroot_makepkg_sysroot_and_xfercommand
)

for SH in dash sh; do
  for c in "${CHECKS[@]}"; do
    BAD=0
    "$c" || BAD=1
    if [ "$BAD" = 0 ]; then
      echo "PASS $c ($SH)"
    else
      FAILED+=("$c ($SH)")
      echo "FAIL $c ($SH)"
    fi
  done
done
if [ "${#FAILED[@]}" != 0 ]; then
  echo "arch-full-restore: ${#FAILED[@]} failed: ${FAILED[*]}" >&2
  exit 1
fi
echo "arch-full-restore: ok (${#CHECKS[@]} checks under dash and sh)"
