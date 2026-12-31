#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# End-to-end tests for Stage 2 Task 4:
#   - LookAndFeel dark & light defaults specify [kdeglobals][KDE] widgetStyle=PlasmaFusion
#   - plasma-fusion-gate.sh handles missing plasmafusionstyle.so, built-against/style ABI mismatch,
#     deploy restore, and independent decoration vs style recovery
#   - greeter-apply.sh (--greeter plasmalogin --output) probes plasmafusionstyle.so + built-against
#     before applying PlasmaFusion, falling back cleanly to Breeze when absent or stale
#   - fusion-config.sh widgetStyle probe/snapshot + fusion-restore.sh original widgetStyle restore
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
if [ -n "${1:-}" ]; then
  BASE=$(realpath -m -- "$1")
  rm -rf "${BASE:?}"
  mkdir -p "$BASE"
else
  BASE=$(mktemp -d "${TMPDIR:-/tmp}/pf-gate-style-test.XXXXXX")
  trap 'rm -rf -- "$BASE"' EXIT
fi

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
check() {
  local d=$1
  shift
  if "$@"; then ok "$d"; else bad "$d"; fi
}

# 1. LookAndFeel defaults in Dark and Light packages
for variant in dark light; do
  def=$REPO/packages/look-and-feel/org.plasmafusion.$variant.desktop/contents/defaults
  got=$(awk '/^\[kdeglobals\]\[KDE\]$/{s=1; next} /^\[/{s=0} s && /^widgetStyle=/{print substr($0,13); exit}' "$def")
  check "defaults ($variant): widgetStyle=PlasmaFusion" [ "$got" = PlasmaFusion ]
done

# 2. greeter-apply.sh plasmalogin --output probes plasmafusionstyle.so and built-against/style
GDATA=$BASE/greeter-data
mkdir -p "$GDATA/plasma/look-and-feel" "$GDATA/plasma-fusion/built-against" "$GDATA/plasma-fusion/backgrounds" \
  "$GDATA/icons/PlasmaFusion-Dark" "$GDATA/icons/PlasmaFusion-cursors" "$GDATA/fonts/plasma-fusion" \
  "$GDATA/plasma/desktoptheme/plasma-fusion-dark" "$GDATA/color-schemes"
cp -a "$REPO/packages/look-and-feel/org.plasmafusion.dark.desktop" "$GDATA/plasma/look-and-feel/"
cp -a "$REPO/packages/look-and-feel/org.plasmafusion.light.desktop" "$GDATA/plasma/look-and-feel/"
: >"$GDATA/icons/PlasmaFusion-Dark/index.theme"
: >"$GDATA/icons/PlasmaFusion-cursors/index.theme"
: >"$GDATA/plasma-fusion/backgrounds/dusk-ridge-dark-login.png"
: >"$GDATA/fonts/plasma-fusion/Manrope-Regular.ttf"
printf '{"KPlugin":{"Id":"plasma-fusion-dark"}}\n' >"$GDATA/plasma/desktoptheme/plasma-fusion-dark/metadata.json"
printf '[General]\nColorScheme=PlasmaFusionDark\n\n[Colors:Window]\nBackgroundNormal=26,28,34\n' >"$GDATA/color-schemes/PlasmaFusionDark.colors"

GBIN=$BASE/greeter-bin
mkdir -p "$GBIN"
cat >"$GBIN/plasma-apply-colorscheme" <<'EOF'
#!/bin/bash
kwriteconfig6 --file kdeglobals --group Colors:Window --key BackgroundNormal 26,28,34
EOF
chmod +x "$GBIN/plasma-apply-colorscheme"

GPLUGINS=$BASE/greeter-plugins
mkdir -p "$GPLUGINS/styles"

SYSBIN=$BASE/sysbin
mkdir -p "$SYSBIN"
[ /bin -ef /usr/bin ] || find /bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -s -t "$SYSBIN" {} +
find /usr/bin -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -exec ln -sf -t "$SYSBIN" {} +
rm -f "$SYSBIN/rpm" "$SYSBIN/pacman" "$SYSBIN/dpkg-query" "$SYSBIN/nix-store"

NIXBIN=$BASE/nix-bin
mkdir -p "$NIXBIN"
cat >"$NIXBIN/nix-store" <<'EOF'
#!/bin/bash
printf '%s\n' \
  /nix/store/00000000000000000000000000000000-qtbase-5.15.19 \
  /nix/store/11111111111111111111111111111111-qtbase-6.12.1 \
  /nix/store/22222222222222222222222222222222-kconfig-5.116.0 \
  /nix/store/33333333333333333333333333333333-kconfig-6.32.0
EOF
chmod +x "$NIXBIN/nix-store"

# 2a. Missing plugin -> Breeze fallback (never writes non-existent PlasmaFusion)
OUT_MISS=$BASE/greeter-out-miss
rc_miss=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_MISS" --data-dir "$GDATA" \
  >"$BASE/greeter-miss.log" 2>&1 || rc_miss=$?
ws_miss=$(kreadconfig6 --file "$OUT_MISS/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: missing plasmafusionstyle.so falls back to Breeze" test "$rc_miss" = 0 -a "$ws_miss" = Breeze

# 2b. Plugin present + mismatched built-against/style -> Breeze fallback
: >"$GPLUGINS/styles/plasmafusionstyle.so"
printf 'kf=6.30.0\nqt=6.11.0\n' >"$GDATA/plasma-fusion/built-against/style"
OUT_STALE=$BASE/greeter-out-stale
rc_stale=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_STALE" --data-dir "$GDATA" \
  >"$BASE/greeter-stale.log" 2>&1 || rc_stale=$?
ws_stale=$(kreadconfig6 --file "$OUT_STALE/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: stale built-against/style falls back to Breeze" test "$rc_stale" = 0 -a "$ws_stale" = Breeze

# 2c. Plugin present + matching built-against/style -> PlasmaFusion
printf 'kf=6.32.0\nqt=6.12.1\n' >"$GDATA/plasma-fusion/built-against/style"
OUT_OK=$BASE/greeter-out-ok
rc_ok=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_OK" --data-dir "$GDATA" \
  >"$BASE/greeter-ok.log" 2>&1 || rc_ok=$?
ws_ok=$(kreadconfig6 --file "$OUT_OK/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: verified plasmafusionstyle.so writes PlasmaFusion" test "$rc_ok" = 0 -a "$ws_ok" = PlasmaFusion

# 2c2. KDE Frameworks as a minimum (#300): a later release of the style's major version keeps it,
# an older one or another major version falls back to Breeze; a list (two installed versions)
# counts only when every version would. Qt stays exact.
# The greeter's style record for these cases, written by each, whatever earlier cases left there.
greeter_record() {
  mkdir -p "$GDATA/plasma-fusion/built-against"
  printf 'kf=6.32.0\nqt=6.12.1\n' >"$GDATA/plasma-fusion/built-against/style"
}
greeter_kf() { # NAME INSTALLED-KF: the widget style written, for the record kf=6.32.0 qt=6.12.1
  local out=$BASE/greeter-out-kf-$1 rc=0
  greeter_record
  env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen \
    XDG_DATA_DIRS="$GDATA" QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
    PF_GREETER_KF_VERSION="$2" PF_GREETER_QT_VERSION=6.12.1 \
    bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$out" \
    --data-dir "$GDATA" >"$BASE/greeter-kf-$1.log" 2>&1 || rc=$?
  [ "$rc" = 0 ] || { echo "exit $rc"; return 0; }
  kreadconfig6 --file "$out/config/kdeglobals" --group KDE --key widgetStyle --default unset
}
check "greeter-apply: a newer KDE Frameworks (6.33.0) keeps PlasmaFusion" \
  [ "$(greeter_kf newer 6.33.0)" = PlasmaFusion ]
check "greeter-apply: an older KDE Frameworks (6.31.0) falls back to Breeze" \
  [ "$(greeter_kf older 6.31.0)" = Breeze ]
check "greeter-apply: older KDE Frameworks: the note says what the style needs" \
  grep -qF 'needs KF 6.32.0 or a later 6.x, installed KF is 6.31.0' "$BASE/greeter-kf-older.log"
check "greeter-apply: KDE Frameworks 7 falls back to Breeze" \
  [ "$(greeter_kf major 7.0.0)" = Breeze ]
check "greeter-apply: two newer KDE Frameworks versions keep PlasmaFusion" \
  [ "$(greeter_kf list-newer 6.32.0,6.33.0)" = PlasmaFusion ]
check "greeter-apply: two KDE Frameworks versions, one older, fall back to Breeze" \
  [ "$(greeter_kf list-older 6.31.0,6.33.0)" = Breeze ]
check "greeter-apply: an oversized KF component after a newer minor keeps Breeze" \
  [ "$(greeter_kf range 6.33.9223372036854775808)" = Breeze ]

# 2c3. The same through the package probes (no PF_GREETER_*_VERSION): every KConfig version the
# database reports counts. Fake rpm and nix-store tools; SYSBIN has none of the real ones.
KF_RPM1=$BASE/kf-rpm-one KF_RPM2=$BASE/kf-rpm-two KF_NIX2=$BASE/kf-nix-two
mkdir -p "$KF_RPM1" "$KF_RPM2" "$KF_NIX2"
kf_fake_rpm() { # DIR KCONFIG-VERSION...: rpm -q --qf '%{VERSION}\n' PKG, one line per instance
  printf '%s\n' "${@:2}" >"$1/kconfig-versions"
  cat >"$1/rpm" <<'EOF'
#!/bin/bash
case ${*: -1} in
  kf6-kconfig) cat "$(dirname "$0")/kconfig-versions" ;;
  qt6-qtbase) echo 6.12.1 ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$1/rpm"
}
kf_fake_rpm "$KF_RPM1" 6.33.0
kf_fake_rpm "$KF_RPM2" 6.33.0 6.31.0
cat >"$KF_NIX2/nix-store" <<'EOF'
#!/bin/bash
printf '%s\n' /nix/store/11111111111111111111111111111111-qtbase-6.12.1 \
  /nix/store/33333333333333333333333333333333-kconfig-6.33.0 \
  /nix/store/44444444444444444444444444444444-kconfig-6.31.0
EOF
chmod +x "$KF_NIX2/nix-store"
greeter_probe() { # NAME BIN: the widget style written, versions from the package tools in BIN
  local out=$BASE/greeter-out-probe-$1 rc=0
  greeter_record
  env -i PATH="$2:$GBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen \
    XDG_DATA_DIRS="$GDATA" QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
    bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$out" \
    --data-dir "$GDATA" >"$BASE/greeter-probe-$1.log" 2>&1 || rc=$?
  [ "$rc" = 0 ] || { echo "exit $rc"; return 0; }
  kreadconfig6 --file "$out/config/kdeglobals" --group KDE --key widgetStyle --default unset
}
check "greeter-apply: rpm reports KConfig 6.33.0 only: PlasmaFusion" \
  [ "$(greeter_probe rpm-one "$KF_RPM1")" = PlasmaFusion ]
check "greeter-apply: rpm reports KConfig 6.33.0 and 6.31.0: Breeze" \
  [ "$(greeter_probe rpm-two "$KF_RPM2")" = Breeze ]
check "greeter-apply: a Nix closure with KConfig 6.33.0 and 6.31.0: Breeze" \
  [ "$(greeter_probe nix-two "$KF_NIX2")" = Breeze ]

# 2d. Even with defaults declaring PlasmaFusion, missing/stale plugin forces Breeze
OUT_PROBE=$BASE/greeter-out-probe
rc_probe=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$BASE/empty-plugins" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_PROBE" --data-dir "$GDATA" \
  >"$BASE/greeter-probe.log" 2>&1 || rc_probe=$?
ws_probe=$(kreadconfig6 --file "$OUT_PROBE/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: defaults=PlasmaFusion with missing plugin falls back to Breeze" test "$rc_probe" = 0 -a "$ws_probe" = Breeze

# 2e. NixOS closure with kconfig-5.116.0 before kconfig-6.32.0 selects KF6 6.32.0
OUT_NIX=$BASE/greeter-out-nix
rc_gnix=0
env -i PATH="$NIXBIN:$GBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_NIX" --data-dir "$GDATA" \
  >"$BASE/greeter-nix.log" 2>&1 || rc_gnix=$?
ws_gnix=$(kreadconfig6 --file "$OUT_NIX/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: Nix closure ignores kconfig-5.116.0 and selects 6.32.0" test "$rc_gnix" = 0 -a "$ws_gnix" = PlasmaFusion

# 2f. Partial malformed and truncated built-against/style records are rejected
printf 'kf=6.32.0\nqt=bad-ver\n' >"$GDATA/plasma-fusion/built-against/style"
OUT_BAD=$BASE/greeter-out-bad
rc_gbad=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_BAD" --data-dir "$GDATA" \
  >"$BASE/greeter-bad.log" 2>&1 || rc_gbad=$?
ws_gbad=$(kreadconfig6 --file "$OUT_BAD/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: partial malformed built-against/style falls back as unreadable" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "unreadable" "$3"' _ "$rc_gbad" "$ws_gbad" "$BASE/greeter-bad.log"

printf 'kf=6.32.0\n' >"$GDATA/plasma-fusion/built-against/style"
OUT_TRUNC=$BASE/greeter-out-trunc
rc_gtrunc=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_TRUNC" --data-dir "$GDATA" \
  >"$BASE/greeter-trunc.log" 2>&1 || rc_gtrunc=$?
ws_gtrunc=$(kreadconfig6 --file "$OUT_TRUNC/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: single-field truncated built-against/style falls back as unreadable" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "unreadable" "$3"' _ "$rc_gtrunc" "$ws_gtrunc" "$BASE/greeter-trunc.log"

rm -f "$GDATA/plasma-fusion/built-against/style"
OUT_MISS=$BASE/greeter-out-miss
rc_gmiss=0
env -i PATH="$GBIN:$PATH" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  PF_GREETER_KF_VERSION=6.32.0 PF_GREETER_QT_VERSION=6.12.1 \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_MISS" --data-dir "$GDATA" \
  >"$BASE/greeter-miss.log" 2>&1 || rc_gmiss=$?
ws_gmiss=$(kreadconfig6 --file "$OUT_MISS/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: missing built-against/style falls back to Breeze" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "missing" "$3"' _ "$rc_gmiss" "$ws_gmiss" "$BASE/greeter-miss.log"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$GDATA/plasma-fusion/built-against/style"

# 2h. Debian (dpkg): Qt 6.11.2+dfsg-8 is upstream Qt 6.11.2 in a repacked tarball, the Qt the
# style was built against.
DPKGBIN=$BASE/dpkg-bin
mkdir -p "$DPKGBIN"
cat >"$DPKGBIN/dpkg-query" <<'EOF'
#!/bin/bash
printf '%s\n' 'installed qt6-base=6.11.2+dfsg-8' 'installed kf6-kconfig=6.32.0-1'
EOF
chmod +x "$DPKGBIN/dpkg-query"
printf 'kf=6.32.0\nqt=6.11.2\n' >"$GDATA/plasma-fusion/built-against/style"
OUT_DPKG=$BASE/greeter-out-dpkg
rc_gdpkg=0
env -i PATH="$DPKGBIN:$GBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_DPKG" --data-dir "$GDATA" \
  >"$BASE/greeter-dpkg.log" 2>&1 || rc_gdpkg=$?
ws_gdpkg=$(kreadconfig6 --file "$OUT_DPKG/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: Debian's Qt 6.11.2+dfsg matches a style built against Qt 6.11.2" test "$rc_gdpkg" = 0 -a "$ws_gdpkg" = PlasmaFusion
# Mid-upgrade: Qt's binaries at 6.11.2+dfsg and 6.11.3+dfsg are not the one Qt the style needs.
cat >"$DPKGBIN/dpkg-query" <<'EOF'
#!/bin/bash
printf '%s\n' 'installed qt6-base=6.11.2+dfsg-8' 'installed kf6-kconfig=6.32.0-1' 'installed qt6-base=6.11.3+dfsg-1'
EOF
OUT_DPKG2=$BASE/greeter-out-dpkg-mixed
rc_gdpkg2=0
env -i PATH="$DPKGBIN:$GBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_DPKG2" --data-dir "$GDATA" \
  >"$BASE/greeter-dpkg-mixed.log" 2>&1 || rc_gdpkg2=$?
ws_gdpkg2=$(kreadconfig6 --file "$OUT_DPKG2/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: Qt 6.11.2+dfsg and 6.11.3+dfsg at once fall back to Breeze" test "$rc_gdpkg2" = 0 -a "$ws_gdpkg2" = Breeze
printf 'kf=6.32.0\nqt=6.12.1\n' >"$GDATA/plasma-fusion/built-against/style"

# 2g. Unavailable package-manager probe with valid built-against/style fails closed to Breeze
OUT_NOPROBE=$BASE/greeter-out-noprobe
rc_gnoprobe=0
env -i PATH="$GBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$BASE" QT_QPA_PLATFORM=offscreen XDG_DATA_DIRS="$GDATA" \
  QT_PLUGIN_PATH="$GPLUGINS" PF_GREETER_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/system/greeter-apply.sh" --greeter plasmalogin --output "$OUT_NOPROBE" --data-dir "$GDATA" \
  >"$BASE/greeter-noprobe.log" 2>&1 || rc_gnoprobe=$?
ws_gnoprobe=$(kreadconfig6 --file "$OUT_NOPROBE/config/kdeglobals" --group KDE --key widgetStyle --default unset)
check "greeter-apply: unavailable Qt/KF probe fails closed to Breeze" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "could not be determined" "$3"' _ "$rc_gnoprobe" "$ws_gnoprobe" "$BASE/greeter-noprobe.log"

# 3. fusion-config.sh snapshot/apply helper + real fusion-restore.sh end-to-end
RBIN=$BASE/restore-bin
mkdir -p "$RBIN"
TRUE_BIN=$(type -P true)
for t in kquitapp6 setsid sleep fc-cache dbus-send; do
  ln -sf "$TRUE_BIN" "$RBIN/$t"
done
cat >"$RBIN/busctl" <<'EOF'
#!/bin/bash
case "$*" in
  *'NameHasOwner s org.kde.plasmashell') echo 'b false' ;;
  *'NameHasOwner s org.kde.KWin') echo 'b false' ;;
  *shortcutNames) echo 'as 0' ;;
esac
EOF
cat >"$RBIN/systemctl" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$RBIN/busctl" "$RBIN/systemctl"

FC_LIB=$BASE/fc-lib.sh
{
  grep -m1 '^UNSET=' "$REPO/tools/device/fusion-config.sh"
  # set_key writes through config_write (#293), which finds the settings writer with helper_path
  # in HELPER_DIRS, else the source tree's copy next to the script (HERE).
  awk '/^HELPER_DIRS=\(/ { on = 1 } on { print } on && /\)$/ { exit }' \
    "$REPO/tools/device/fusion-config.sh"
  printf 'HERE=%q\n' "$REPO/tools/device"
  for fn in note read_key show helper_path config_write set_key make_backup cpp_style_installed \
    style_record style_pkg_version kf_at_least style_abi_ok apply_widget_style; do
    awk -v n="$fn" '
      $0 ~ "^" n "\\(\\) \\{" { on = 1; print; if ($0 ~ /\}[[:space:]]*$/) exit; next }
      on { print } on && /^}/ { exit }' "$REPO/tools/device/fusion-config.sh"
  done
} >"$FC_LIB"

# 3a. Prior user widgetStyle=Fusion -> backup -> PlasmaFusion -> fusion-restore.sh restores Fusion
H_CUST=$BASE/home-custom
mkdir -p "$H_CUST/.config/kdedefaults" "$H_CUST/.local/state/plasma-fusion" "$BASE/fc-plug/styles" "$BASE/fc-data/plasma-fusion/built-against"
: >"$BASE/fc-plug/styles/plasmafusionstyle.so"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$BASE/fc-data/plasma-fusion/built-against/style"
kwriteconfig6 --file "$H_CUST/.config/kdeglobals" --group KDE --key widgetStyle Fusion
fc_apply_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_CUST" XDG_CONFIG_HOME="$H_CUST/.config" XDG_STATE_HOME="$H_CUST/.local/state" \
  XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME STATE=$XDG_STATE_HOME/plasma-fusion VARIANT=Dark PREV_VERSION=0.6.0 DRY=0 CHANGES=0
  BACKUP_FILES=(kdeglobals kwinrc) BACKUP_DIRS=(kdedefaults) BACKUP_HOME=()
  say() { printf "%s\n" "$*"; }
  bus_json() { printf "{\"data\":[]}\n"; }
  bus() { printf "u 1\n"; }
  make_backup
  kwriteconfig6 --file "$CONFIG/kdeglobals" --group KDE --key widgetStyle --delete
  kwriteconfig6 --file "$CONFIG/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-custom.log" 2>&1 || fc_apply_rc=$?
after_apply=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_CUST/.config" XDG_CONFIG_DIRS="$H_CUST/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: applies PlasmaFusion when verified" test "$fc_apply_rc" = 0 -a "$after_apply" = PlasmaFusion

backup_dir=$(find "$H_CUST/.local/state/plasma-fusion" -maxdepth 1 -type d -name 'backup-*' | head -n 1 || true)
restore_rc=1
if [ -n "$backup_dir" ]; then
  restore_rc=0
  env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_CUST" XDG_CONFIG_HOME="$H_CUST/.config" XDG_STATE_HOME="$H_CUST/.local/state" \
    bash "$REPO/tools/device/fusion-restore.sh" "$backup_dir" >"$BASE/restore-custom.log" 2>&1 || restore_rc=$?
fi
after_restore=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_CUST/.config" XDG_CONFIG_DIRS="$H_CUST/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-restore: restores original user widgetStyle=Fusion" test "$restore_rc" = 0 -a "$after_restore" = Fusion

# 3b. Partial/missing kdeglobals prior snapshot (widgetstyle unset -> kdedefaults leftover PlasmaFusion)
# ensures fusion-restore.sh never leaves PlasmaFusion active (falls back to Breeze or unset).
H_UNSET=$BASE/home-unset
mkdir -p "$H_UNSET/.config/kdedefaults" "$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/config"
kwriteconfig6 --file "$H_UNSET/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
kwriteconfig6 --file "$H_UNSET/.config/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
printf 'created=20261206T000000Z\nlookandfeel=\nautomatic=\nwidgetstyle=\nvariant=Dark\nconfig-version=0.6.0\n' \
  >"$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/info"
printf '{"data":[]}\n' >"$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/desktops.json"
printf 'absent kdeglobals\n' >"$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/manifest"
# Versioned setup backups include these records even when no shortcuts or services changed.
touch "$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/"{shortcuts,created-desktops,services}
printf '1\n' >"$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z/rows"
restore_unset_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_UNSET" XDG_CONFIG_HOME="$H_UNSET/.config" XDG_STATE_HOME="$H_UNSET/.local/state" \
  bash "$REPO/tools/device/fusion-restore.sh" "$H_UNSET/.local/state/plasma-fusion/backup-20261206T000000Z" >"$BASE/restore-unset.log" 2>&1 || restore_unset_rc=$?
after_unset=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_UNSET/.config" XDG_CONFIG_DIRS="$H_UNSET/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-restore: clears leftover PlasmaFusion back to Breeze when unset before" test "$restore_unset_rc" = 0 -a "$after_unset" = Breeze

# 3c. fusion-config apply_widget_style falls back cleanly to Breeze with warning when plugin absent
H_FALL=$BASE/home-fallback
mkdir -p "$H_FALL/.config/kdedefaults"
kwriteconfig6 --file "$H_FALL/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_fall_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_FALL" XDG_CONFIG_HOME="$H_FALL/.config" XDG_STATE_HOME="$H_FALL/.local/state" \
  XDG_CONFIG_DIRS="$H_FALL/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/empty-plugins" PF_STYLE_SYSTEM_PLUGINS="" \
  PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-fall.log" 2>&1 || fc_fall_rc=$?
after_fall=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FALL/.config" XDG_CONFIG_DIRS="$H_FALL/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: missing plugin writes Breeze fallback with warning" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "warning:" "$3"' _ "$fc_fall_rc" "$after_fall" "$BASE/fc-fall.log"

# 3d. fusion-config NixOS closure with kconfig-5.116.0 before kconfig-6.32.0 selects 6.32.0
H_FC_NIX=$BASE/home-fc-nix
mkdir -p "$H_FC_NIX/.config/kdedefaults"
kwriteconfig6 --file "$H_FC_NIX/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_nix_rc=0
env -i PATH="$NIXBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$H_FC_NIX" XDG_CONFIG_HOME="$H_FC_NIX/.config" XDG_STATE_HOME="$H_FC_NIX/.local/state" \
  XDG_CONFIG_DIRS="$H_FC_NIX/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-nix.log" 2>&1 || fc_nix_rc=$?
after_fc_nix=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FC_NIX/.config" XDG_CONFIG_DIRS="$H_FC_NIX/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: Nix closure ignores kconfig-5.116.0 and selects 6.32.0" test "$fc_nix_rc" = 0 -a "$after_fc_nix" = PlasmaFusion

# 3e. fusion-config rejects partial malformed, truncated, and missing built-against/style records
printf 'kf=bad-ver\nqt=6.12.1\n' >"$BASE/fc-data/plasma-fusion/built-against/style"
H_FC_BAD=$BASE/home-fc-bad
mkdir -p "$H_FC_BAD/.config/kdedefaults"
kwriteconfig6 --file "$H_FC_BAD/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_bad_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_FC_BAD" XDG_CONFIG_HOME="$H_FC_BAD/.config" XDG_STATE_HOME="$H_FC_BAD/.local/state" \
  XDG_CONFIG_DIRS="$H_FC_BAD/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-bad.log" 2>&1 || fc_bad_rc=$?
after_fc_bad=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FC_BAD/.config" XDG_CONFIG_DIRS="$H_FC_BAD/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: partial malformed built-against/style falls back as unreadable" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "unreadable" "$3"' _ "$fc_bad_rc" "$after_fc_bad" "$BASE/fc-bad.log"

printf 'qt=6.12.1\n' >"$BASE/fc-data/plasma-fusion/built-against/style"
H_FC_TRUNC=$BASE/home-fc-trunc
mkdir -p "$H_FC_TRUNC/.config/kdedefaults"
kwriteconfig6 --file "$H_FC_TRUNC/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_trunc_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_FC_TRUNC" XDG_CONFIG_HOME="$H_FC_TRUNC/.config" XDG_STATE_HOME="$H_FC_TRUNC/.local/state" \
  XDG_CONFIG_DIRS="$H_FC_TRUNC/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-trunc.log" 2>&1 || fc_trunc_rc=$?
after_fc_trunc=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FC_TRUNC/.config" XDG_CONFIG_DIRS="$H_FC_TRUNC/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: single-field truncated built-against/style falls back as unreadable" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "unreadable" "$3"' _ "$fc_trunc_rc" "$after_fc_trunc" "$BASE/fc-trunc.log"

rm -f "$BASE/fc-data/plasma-fusion/built-against/style"
H_FC_MISS=$BASE/home-fc-miss
mkdir -p "$H_FC_MISS/.config/kdedefaults"
kwriteconfig6 --file "$H_FC_MISS/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_miss_rc=0
env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$H_FC_MISS" XDG_CONFIG_HOME="$H_FC_MISS/.config" XDG_STATE_HOME="$H_FC_MISS/.local/state" \
  XDG_CONFIG_DIRS="$H_FC_MISS/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  PF_STYLE_KF_VERSION=6.32.0 PF_STYLE_QT_VERSION=6.12.1 bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-miss.log" 2>&1 || fc_miss_rc=$?
after_fc_miss=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FC_MISS/.config" XDG_CONFIG_DIRS="$H_FC_MISS/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: missing built-against/style falls back to Breeze" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "missing" "$3"' _ "$fc_miss_rc" "$after_fc_miss" "$BASE/fc-miss.log"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$BASE/fc-data/plasma-fusion/built-against/style"

# 3f. fusion-config with valid built-against/style but unavailable package probe fails closed to Breeze
H_FC_NOPROBE=$BASE/home-fc-noprobe
mkdir -p "$H_FC_NOPROBE/.config/kdedefaults"
kwriteconfig6 --file "$H_FC_NOPROBE/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
fc_noprobe_rc=0
env -i PATH="$RBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$H_FC_NOPROBE" XDG_CONFIG_HOME="$H_FC_NOPROBE/.config" XDG_STATE_HOME="$H_FC_NOPROBE/.local/state" \
  XDG_CONFIG_DIRS="$H_FC_NOPROBE/.config/kdedefaults" XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
  bash -c '
  set -euo pipefail
  . "$1"
  CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
  apply_widget_style
  ' _ "$FC_LIB" >"$BASE/fc-noprobe.log" 2>&1 || fc_noprobe_rc=$?
after_fc_noprobe=$(LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$H_FC_NOPROBE/.config" XDG_CONFIG_DIRS="$H_FC_NOPROBE/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset)
check "fusion-config: unavailable Qt/KF probe fails closed to Breeze with warning" \
  bash -c '[ "$1" = 0 ] && [ "$2" = Breeze ] && grep -q "warning:" "$3" && grep -q "could not be determined" "$3"' \
  _ "$fc_noprobe_rc" "$after_fc_noprobe" "$BASE/fc-noprobe.log"

# 3g. KDE Frameworks as a minimum (#300), as for the greeter (2c2).
# fusion-config.sh's style record for these cases, written by each, as greeter_record.
fc_record() {
  mkdir -p "$BASE/fc-data/plasma-fusion/built-against"
  printf 'kf=6.32.0\nqt=6.12.1\n' >"$BASE/fc-data/plasma-fusion/built-against/style"
}
fc_kf() { # NAME INSTALLED-KF: widgetStyle after apply_widget_style, record kf=6.32.0 qt=6.12.1
  local h=$BASE/home-fc-kf-$1 rc=0
  fc_record
  mkdir -p "$h/.config/kdedefaults"
  kwriteconfig6 --file "$h/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle \
    PlasmaFusion
  env -i PATH="$RBIN:$PATH" LC_ALL=C.UTF-8 HOME="$h" XDG_CONFIG_HOME="$h/.config" \
    XDG_STATE_HOME="$h/.local/state" XDG_CONFIG_DIRS="$h/.config/kdedefaults" \
    XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
    PF_STYLE_KF_VERSION="$2" PF_STYLE_QT_VERSION=6.12.1 bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
    apply_widget_style
    ' _ "$FC_LIB" >"$BASE/fc-kf-$1.log" 2>&1 || rc=$?
  [ "$rc" = 0 ] || { echo "exit $rc"; return 0; }
  LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$h/.config" XDG_CONFIG_DIRS="$h/.config/kdedefaults" \
    kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset
}
check "fusion-config: a newer KDE Frameworks (6.33.0) keeps PlasmaFusion" \
  [ "$(fc_kf newer 6.33.0)" = PlasmaFusion ]
check "fusion-config: an older KDE Frameworks (6.31.0) falls back to Breeze" \
  [ "$(fc_kf older 6.31.0)" = Breeze ]
check "fusion-config: older KDE Frameworks: the warning says what the style needs" \
  grep -qF '(needs KF 6.32.0 or a later 6.x, installed KF is 6.31.0); falling back to Breeze' \
  "$BASE/fc-kf-older.log"
check "fusion-config: KDE Frameworks 7 falls back to Breeze" [ "$(fc_kf major 7.0.0)" = Breeze ]
check "fusion-config: two newer KDE Frameworks versions keep PlasmaFusion" \
  [ "$(fc_kf list-newer 6.32.0,6.33.0)" = PlasmaFusion ]
check "fusion-config: two KDE Frameworks versions, one older, fall back to Breeze" \
  [ "$(fc_kf list-older 6.31.0,6.33.0)" = Breeze ]
check "fusion-config: an oversized KF major cannot wrap to 6" \
  [ "$(fc_kf range 18446744073709551622.32)" = Breeze ]
fc_probe() { # NAME BIN: widgetStyle after apply_widget_style, versions from the tools in BIN
  local h=$BASE/home-fc-probe-$1 rc=0
  fc_record
  mkdir -p "$h/.config/kdedefaults"
  kwriteconfig6 --file "$h/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle \
    PlasmaFusion
  env -i PATH="$2:$RBIN:$SYSBIN" LC_ALL=C.UTF-8 HOME="$h" XDG_CONFIG_HOME="$h/.config" \
    XDG_STATE_HOME="$h/.local/state" XDG_CONFIG_DIRS="$h/.config/kdedefaults" \
    XDG_DATA_DIRS="$BASE/fc-data" QT_PLUGIN_PATH="$BASE/fc-plug" PF_STYLE_SYSTEM_PLUGINS="" \
    bash -c '
    set -euo pipefail
    . "$1"
    CONFIG=$XDG_CONFIG_HOME DRY=0 CHANGES=0
    apply_widget_style
    ' _ "$FC_LIB" >"$BASE/fc-probe-$1.log" 2>&1 || rc=$?
  [ "$rc" = 0 ] || { echo "exit $rc"; return 0; }
  LC_ALL=C.UTF-8 XDG_CONFIG_HOME="$h/.config" XDG_CONFIG_DIRS="$h/.config/kdedefaults" \
    kreadconfig6 --file kdeglobals --group KDE --key widgetStyle --default unset
}
check "fusion-config: rpm reports KConfig 6.33.0 only: PlasmaFusion" \
  [ "$(fc_probe rpm-one "$KF_RPM1")" = PlasmaFusion ]
check "fusion-config: rpm reports KConfig 6.33.0 and 6.31.0: Breeze" \
  [ "$(fc_probe rpm-two "$KF_RPM2")" = Breeze ]
check "fusion-config: a Nix closure with KConfig 6.33.0 and 6.31.0: Breeze" \
  [ "$(fc_probe nix-two "$KF_NIX2")" = Breeze ]

# The package probes must pass both versions to kf_at_least, even when the major is padded
# or too large to compare. Unrelated releases before KF6 do not count.
kf_pair() { # FIRST SECOND EXPECTED-STYLE
  local bin=$BASE/kf-pair-$2 db
  mkdir -p "$bin/dpkg" "$bin/nix"
  cat >"$bin/dpkg/dpkg-query" <<EOF
#!/bin/bash
printf '%s\n' 'installed qt6-base=6.12.1+dfsg-1' 'installed kconfig=05.116.0-1' \
  'installed kconfig=4.14.0-1' 'installed kf6-kconfig=1:$1-1' 'installed kf6-kconfig=1:$2-2'
EOF
  cat >"$bin/nix/nix-store" <<EOF
#!/bin/bash
printf '%s\n' /nix/store/11111111111111111111111111111111-qtbase-6.12.1 \
  /nix/store/22222222222222222222222222222222-kconfig-05.116.0 \
  /nix/store/33333333333333333333333333333333-kconfig-4.14.0 \
  /nix/store/44444444444444444444444444444444-kconfig-$1 \
  /nix/store/55555555555555555555555555555555-kconfig-$2-dev
EOF
  chmod +x "$bin/dpkg/dpkg-query" "$bin/nix/nix-store"
  for db in dpkg nix; do
    check "greeter-apply: $db: $1 and $2 alongside KF4 and KF5: $3" \
      [ "$(greeter_probe "$db-$2" "$bin/$db")" = "$3" ]
    check "fusion-config: $db: $1 and $2 alongside KF4 and KF5: $3" \
      [ "$(fc_probe "$db-$2" "$bin/$db")" = "$3" ]
  done
}
kf_pair 06.32.0 006.33.0 PlasmaFusion
kf_pair 6.33.0 06.31.0 Breeze
kf_pair 6.33.0 18446744073709551622.32 Breeze

# 3h. kf_at_least itself: numeric, same major version, every listed version, plain numbers only;
# and the same function in the login check, fusion-config.sh and greeter-apply.sh.
kf_cases() { # BUILT INSTALLED yes|no ...
  bash -c '. "$1"; shift
    while [ $# -ge 3 ]; do
      if kf_at_least "$1" "$2"; then r=yes; else r=no; fi
      [ "$r" = "$3" ] || { echo "kf_at_least $1 $2: $r, expected $3"; exit 1; }
      shift 3
    done' _ "$FC_LIB" "$@"
}
check "kf_at_least: later releases of the same major version, compared as numbers" kf_cases \
  6.32.0 6.32.0 yes 6.32.0 6.33.0 yes 6.32.0 6.100.0 yes 6.32.0 6.4.0 no 6.32.0 6.31.9 no \
  6.32.0 6.32 yes 6.32 6.32.1 yes 6.08.0 6.8.0 yes
check "kf_at_least: another major version, a version that is not a plain one, none" kf_cases \
  6.32.0 7.0.0 no 6.32.0 5.116.0 no 6.32.0 6.32.0+ds no 6.32.0 "" no x 6.32.0 no
check "kf_at_least: every installed version of a list" kf_cases \
  6.32.0 6.32.0,6.33.0 yes 6.32.0 6.33.0,6.31.0 no
check "kf_at_least: leading zeros are decimal, including at the signed limit" kf_cases \
  6.32.0 000000000000000000000006.032 yes 6.08 06.09,6.8.0 yes \
  6.9223372036854775806 6.09223372036854775807 yes 6.9223372036854775807 6.9223372036854775806 no
check "kf_at_least: empty list entries are not releases" kf_cases \
  6.32 6.33, no 6.32 6.33,,6.34 no

# The login notice distinguishes a range error from an ordinary mismatch. Neither the login
# check nor the independent setup and greeter callers should get shell diagnostics.
kf_range() { # BUILT INSTALLED
  local out rc=0
  out=$(bash -c '. "$1"; kf_at_least "$2" "$3"' _ "$FC_LIB" "$1" "$2" 2>&1) || rc=$?
  [ "$rc" = 2 ] && [ -z "$out" ]
}
check "kf_at_least: oversized major" kf_range 6.32 18446744073709551622.32
check "kf_at_least: oversized build component" kf_range 6.9223372036854775808 6.32
check "kf_at_least: oversized component after a decisive difference" \
  kf_range 6.32 6.33.9223372036854775808
check "kf_at_least: oversized component in a later list entry" \
  kf_range 6.32 6.33,6.18446744073709551648
for f in tools/device/fusion-config.sh tools/system/greeter-apply.sh; do
  check "kf_at_least: the same function in the login check and $f" bash -c '
    diff <(sed -n "/^kf_at_least() {/,/^}/p" "$1") <(sed -n "/^kf_at_least() {/,/^}/p" "$2") &&
      [ -n "$(sed -n "/^kf_at_least() {/,/^}/p" "$2")" ]' \
    _ "$REPO/tools/device/gate/plasma-fusion-gate.sh" "$REPO/$f"
done

# 4. plasma-fusion-gate.sh style ABI mismatch, missing plugin, and deploy restore
G_HOME=$BASE/gate-home
G_ROOT=$BASE/gate-root
G_PLUG=$BASE/gate-plugins
G_DATA=$BASE/gate-data
G_BIN=$BASE/gate-bin
mkdir -p "$G_HOME/.config/kdedefaults" "$G_HOME/.local/state/plasma-fusion" \
  "$G_ROOT/usr/lib/sysimage/rpm" "$G_PLUG/styles" "$G_PLUG/org.kde.kdecoration3" \
  "$G_DATA/plasma-fusion/built-against" "$G_BIN"
: >"$G_ROOT/usr/lib/sysimage/rpm/rpmdb.sqlite"
: >"$G_PLUG/styles/plasmafusionstyle.so"
: >"$G_PLUG/org.kde.kdecoration3/org.plasmafusion.decoration.so"
printf 'kf=6.32.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
printf 'kdecoration=6.7.5\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/decoration"
kwriteconfig6 --file "$G_HOME/.config/kdeglobals" --group KDE --key LookAndFeelPackage org.plasmafusion.dark.desktop
kwriteconfig6 --file "$G_HOME/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle PlasmaFusion
kwriteconfig6 --file "$G_HOME/.config/kdedefaults/kwinrc" --group org.kde.kdecoration2 --key library org.plasmafusion.decoration

cat >"$G_BIN/rpm" <<'EOF'
#!/bin/bash
[ -z "${PF_GATE_ROOT:-}" ] || echo "$*" >>"$PF_GATE_ROOT/rpm-calls"
qf=$3
shift 3
for p in "$@"; do
  ver=
  case $p in
    qt6-qtbase|qt6-qtdeclarative) ver=6.12.1 ;;
    kf6-kconfig) ver=6.32.0 ;;
    plasma-workspace|plasma-desktop|kwin|kscreenlocker|libplasma|kdecoration) ver=6.7.5 ;;
  esac
  [ -n "$ver" ] || continue
  case $qf in
    *'%{NAME}='*) echo "$p=$ver" ;;
    *) echo "$ver" ;;
  esac
done
EOF
chmod +x "$G_BIN/rpm"

run_gate() {
  env -i HOME="$G_HOME" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
    XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
    QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
    bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" "$@" </dev/null
}

run_gate deploy >"$BASE/gate-deploy1.log" 2>&1
ws_g1=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: verified deploy activates PlasmaFusion widgetStyle" [ "$ws_g1" = PlasmaFusion ]
check "gate: deploy populates style-kf-cache without PF_GATE_KF_VERSION" [ -f "$G_HOME/.local/state/plasma-fusion/gate/style-kf-cache" ]

rpm_before=$(wc -l <"$G_ROOT/rpm-calls")
run_gate login >"$BASE/gate-login-cached.log" 2>&1
rpm_after=$(wc -l <"$G_ROOT/rpm-calls")
ws_cached=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: cached login reuses style-kf-cache without spawning rpm" test "$rpm_after" = "$rpm_before" -a "$ws_cached" = PlasmaFusion

# KDE Frameworks as a minimum (#300): built against 6.30.0, with 6.32.0 installed, the style stays.
printf 'kf=6.30.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
run_gate login >"$BASE/gate-login-kf-newer.log" 2>&1
ws_kf_newer=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" \
  kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: a newer KDE Frameworks keeps PlasmaFusion" [ "$ws_kf_newer" = PlasmaFusion ]

# Built against 6.33.0, with 6.32.0 installed: an older KDE Frameworks.
printf 'kf=6.33.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
run_gate login >"$BASE/gate-login-abi.log" 2>&1
ws_g2=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
deco_g2=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key library)
check "gate: KF ABI mismatch falls back widgetStyle to Breeze independently of decoration" \
  test "$ws_g2" = Breeze -a "$deco_g2" = org.plasmafusion.decoration

printf 'kf=6.32.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
printf 'kdecoration=6.7.5\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/decoration"
run_gate deploy >"$BASE/gate-deploy2.log" 2>&1
ws_g3=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: deploy once KF ABI matches restores PlasmaFusion widgetStyle" [ "$ws_g3" = PlasmaFusion ]

# 4b. Inactive & un-held style with mismatched built-against/style must NOT invoke rpm or set versions=changed
G_HOME_OFF=$BASE/gate-home-inactive
mkdir -p "$G_HOME_OFF/.config/kdedefaults" "$G_HOME_OFF/.local/state/plasma-fusion"
kwriteconfig6 --file "$G_HOME_OFF/.config/kdeglobals" --group KDE --key LookAndFeelPackage org.plasmafusion.dark.desktop
kwriteconfig6 --file "$G_HOME_OFF/.config/kdeglobals" --group KDE --key widgetStyle Fusion
kwriteconfig6 --file "$G_HOME_OFF/.config/kdedefaults/kwinrc" --group org.kde.kdecoration2 --key library org.plasmafusion.decoration
env -i HOME="$G_HOME_OFF" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME_OFF/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" deploy </dev/null >"$BASE/gate-inactive-deploy.log" 2>&1
rm -f "$G_HOME_OFF/.local/state/plasma-fusion/gate/style-kf-cache"
printf 'kf=6.33.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
rpm_off_before=$(wc -l <"$G_ROOT/rpm-calls")
env -i HOME="$G_HOME_OFF" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME_OFF/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" check </dev/null >"$BASE/gate-inactive-check.log" 2>&1
env -i HOME="$G_HOME_OFF" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME_OFF/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" login </dev/null >"$BASE/gate-inactive-login.log" 2>&1
rpm_off_after=$(wc -l <"$G_ROOT/rpm-calls")
ws_off=$(XDG_CONFIG_HOME="$G_HOME_OFF/.config" XDG_CONFIG_DIRS="$G_HOME_OFF/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: inactive un-held style with mismatched record skips rpm and avoids versions=changed" \
  bash -c '[ "$1" = "$2" ] && [ "$3" = Fusion ] && ! grep -q "versions=changed" "$4" && { [ ! -e "$5" ] || ! grep -q "^versions=changed" "$5"; }' \
  _ "$rpm_off_before" "$rpm_off_after" "$ws_off" "$BASE/gate-inactive-check.log" "$G_HOME_OFF/.local/state/plasma-fusion/gate/status"

# 4c. Partial malformed, truncated, and missing built-against/style records rejected by gate
printf 'kf=6.32.0\nqt=bad-ver\n' >"$G_DATA/plasma-fusion/built-against/style"
run_gate login >"$BASE/gate-login-bad.log" 2>&1
ws_g4=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: partial malformed built-against/style falls back to Breeze as unreadable" \
  bash -c '[ "$1" = Breeze ] && grep -q "unreadable" "$2"' _ "$ws_g4" "$G_HOME/.local/state/plasma-fusion/gate.log"

printf 'kf=6.32.0\n' >"$G_DATA/plasma-fusion/built-against/style"
run_gate deploy >"$BASE/gate-deploy-trunc.log" 2>&1
ws_g4_trunc=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: single-field truncated built-against/style stays held on Breeze as unreadable" \
  bash -c '[ "$1" = Breeze ] && grep -q "unreadable" "$2"' _ "$ws_g4_trunc" "$G_HOME/.local/state/plasma-fusion/gate.log"

rm -f "$G_DATA/plasma-fusion/built-against/style"
run_gate login >"$BASE/gate-login-miss.log" 2>&1
ws_g4_miss=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: missing built-against/style falls back to Breeze as missing" \
  bash -c '[ "$1" = Breeze ] && grep -q "missing" "$2"' _ "$ws_g4_miss" "$G_HOME/.local/state/plasma-fusion/gate.log"

printf 'kf=6.32.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
printf 'kdecoration=6.7.5\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/decoration"
run_gate deploy >"$BASE/gate-deploy-restore.log" 2>&1
ws_g4_ok=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: restoring complete built-against/style restores PlasmaFusion" [ "$ws_g4_ok" = PlasmaFusion ]

# 4e. Unavailable Qt/KF package probes fail closed on login and deploy
mkdir -p "$BASE/gate-bin-nokf" "$BASE/empty-root"
cat >"$BASE/gate-bin-nokf/rpm" <<'EOF'
#!/bin/bash
[ -z "${PF_GATE_ROOT:-}" ] || echo "$*" >>"$PF_GATE_ROOT/rpm-calls"
qf=$3
shift 3
for p in "$@"; do
  [ "$p" != kf6-kconfig ] || continue
  ver=
  case $p in
    qt6-qtbase|qt6-qtdeclarative) ver=6.12.1 ;;
    plasma-workspace|plasma-desktop|kwin|kscreenlocker|libplasma|kdecoration) ver=6.7.5 ;;
  esac
  [ -n "$ver" ] || continue
  case $qf in
    *'%{NAME}='*) echo "$p=$ver" ;;
    *) echo "$ver" ;;
  esac
done
EOF
chmod +x "$BASE/gate-bin-nokf/rpm"
rm -f "$G_HOME/.local/state/plasma-fusion/gate/style-kf-cache"
env -i HOME="$G_HOME" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" PF_GATE_RPM="$BASE/gate-bin-nokf/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" login </dev/null >"$BASE/gate-login-nokf.log" 2>&1
ws_g5_nokf=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: login with missing KF probe falls back to Breeze" \
  bash -c '[ "$1" = Breeze ] && grep -q "installed KF version could not be determined" "$2"' \
  _ "$ws_g5_nokf" "$G_HOME/.local/state/plasma-fusion/gate.log"

env -i HOME="$G_HOME" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" PF_GATE_RPM="$BASE/gate-bin-nokf/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" deploy </dev/null >"$BASE/gate-deploy-nokf.log" 2>&1
ws_g5_dnokf=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: deploy with missing KF probe keeps Breeze" [ "$ws_g5_dnokf" = Breeze ]

rm -f "$G_HOME/.local/state/plasma-fusion/gate/style-kf-cache" "$G_HOME/.local/state/plasma-fusion/gate/cache"
env -i HOME="$G_HOME" PATH="$SYSBIN" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" PF_GATE_RPM=/nonexistent PF_GATE_ROOT="$BASE/empty-root" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" deploy </dev/null >"$BASE/gate-deploy-noqt.log" 2>&1 || true
ws_g5_noqt=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: deploy with unavailable Qt/KF database keeps Breeze" \
  bash -c '[ "$1" = Breeze ] && grep -q "installed Qt version could not be determined" "$2"' \
  _ "$ws_g5_noqt" "$G_HOME/.local/state/plasma-fusion/gate.log"

run_gate deploy >"$BASE/gate-deploy-restore2.log" 2>&1
ws_g5_ok=$(XDG_CONFIG_HOME="$G_HOME/.config" XDG_CONFIG_DIRS="$G_HOME/.config/kdedefaults" kreadconfig6 --file kdeglobals --group KDE --key widgetStyle)
check "gate: restoring working Qt/KF probe restores PlasmaFusion" [ "$ws_g5_ok" = PlasmaFusion ]

# 4d. Breeze Global Theme with no Fusion parts held + mismatched built-against/style avoids versions=changed and rpm
G_HOME_BRZ=$BASE/gate-home-breeze
mkdir -p "$G_HOME_BRZ/.config/kdedefaults" "$G_HOME_BRZ/.local/state/plasma-fusion"
kwriteconfig6 --file "$G_HOME_BRZ/.config/kdeglobals" --group KDE --key LookAndFeelPackage org.kde.breeze.desktop
kwriteconfig6 --file "$G_HOME_BRZ/.config/kdedefaults/kdeglobals" --group KDE --key widgetStyle Breeze
printf 'kf=6.33.0\nqt=6.12.1\n' >"$G_DATA/plasma-fusion/built-against/style"
rpm_brz_before=$(wc -l <"$G_ROOT/rpm-calls")
env -i HOME="$G_HOME_BRZ" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME_BRZ/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" check </dev/null >"$BASE/gate-breeze-check.log" 2>&1
env -i HOME="$G_HOME_BRZ" PATH="$G_BIN:$PATH" XDG_RUNTIME_DIR="$BASE" XDG_DATA_DIRS="$G_DATA" \
  XDG_CONFIG_DIRS="$G_HOME_BRZ/.config/kdedefaults" PF_GATE_RPM="$G_BIN/rpm" PF_GATE_ROOT="$G_ROOT" \
  QT_PLUGIN_PATH="$G_PLUG" PF_GATE_SYSTEM_PLUGINS="" \
  bash "$REPO/tools/device/gate/plasma-fusion-gate.sh" login </dev/null >"$BASE/gate-breeze-login.log" 2>&1
rpm_brz_after=$(wc -l <"$G_ROOT/rpm-calls")
check "gate: Breeze Global Theme with mismatched style record skips rpm and avoids versions=changed" \
  bash -c '[ "$1" = "$2" ] && grep -q "versions=not-needed" "$3" && [ ! -e "$4" ]' \
  _ "$rpm_brz_before" "$rpm_brz_after" "$BASE/gate-breeze-check.log" "$G_HOME_BRZ/.local/state/plasma-fusion/gate/status"

echo "gate_style_test: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
