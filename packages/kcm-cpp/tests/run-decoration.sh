#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ctest driver (tests/CMakeLists.txt, test kcmctl-decoration): verifies that selecting
# LeftCircles in the settings module syncs kwinrc [org.kde.kdecoration2] ButtonsOnLeft=XIA
# and ButtonsOnRight=_ even when org.plasmafusion.decoration is installed (so kde-gtk-config
# keeps Chrome, Electron, Firefox, and GTK 3/4 CSD titlebuttons aligned), saves any custom
# non-default button order, and restores it cleanly when switching away from LeftCircles.
#
#   run-decoration.sh KCMCTL PLUGIN_DIR FAKE_DECO_DIR WORKDIR
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kcmctl=$1 plugins=$2 fakedeco=$3 work=$4
for t in kreadconfig6 kwriteconfig6 dbus-run-session; do
  command -v "$t" >/dev/null || { echo "FAIL: run-decoration.sh needs $t"; exit 1; }
done

rm -rf "$work"
mkdir -p "$work/home" "$work/data" "$work/cache" "$work/state" "$work/runtime" "$work/bin"
chmod 700 "$work/runtime"
work=$(cd "$work" && pwd)
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS
export HOME=$work/home XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
export XDG_STATE_HOME=$work/state XDG_RUNTIME_DIR=$work/runtime XDG_DATA_DIRS=$work/nodata
export QT_PLUGIN_PATH=$plugins:$fakedeco QT_QPA_PLATFORM=offscreen
for tool in plasma-apply-colorscheme gsettings; do
  printf '#!/bin/sh\necho "%s $*" >>"%s/programs.log"\n' "$tool" "$work" >"$work/bin/$tool"
  chmod +x "$work/bin/$tool"
done
cat >"$work/bin/plasma-apply-lookandfeel" <<EOF_LNF
#!/bin/sh
echo "plasma-apply-lookandfeel \$*" >>"$work/programs.log"
pkg=""
while [ \$# -gt 0 ]; do
  case \$1 in
    --apply|-a) shift; pkg=\${1:-} ;;
  esac
  shift || break
done
if [ -n "\$pkg" ] && [ -n "\${XDG_CONFIG_HOME:-}" ]; then
  kwriteconfig6 --file "\$XDG_CONFIG_HOME/kdeglobals" --group KDE --key LookAndFeelPackage "\$pkg"
  kwriteconfig6 --file "\$XDG_CONFIG_HOME/kwinrc" --group org.kde.kdecoration2 --key ButtonsOnLeft M
  kwriteconfig6 --file "\$XDG_CONFIG_HOME/kwinrc" --group org.kde.kdecoration2 --key ButtonsOnRight IAX
fi
EOF_LNF
chmod +x "$work/bin/plasma-apply-lookandfeel"
export PATH=$work/bin:$PATH

cat >"$work/inner.sh" <<'EOF2'
set -u
work=$1 kcmctl=$2
N=0 FAIL=0
check() { local d=$1; shift; N=$((N + 1)); if "$@"; then echo "ok $N $d"; else FAIL=$((FAIL + 1)); echo "not ok $N $d"; fi; }
run_kcm() {
  local name=$1; shift
  printf '%s\n' waitshell "$@" "wait 200" | timeout 60 "$kcmctl" >"$work/$name.log" 2>&1
}
kget() { kreadconfig6 --file "$1" --group "$2" --key "$3"; }

# ---- 1. Default order -> LeftCircles -> RightGlyphs with compiled decoration installed.
export XDG_CONFIG_HOME=$work/cfg-default
mkdir -p "$XDG_CONFIG_HOME"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=M\nButtonsOnRight=IAX\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"

run_kcm left-from-default "get decorationInstalled" "set buttonStyle 1" save
check "compiled decoration is detected as installed" grep -q '^kcmctl: decorationInstalled=true$' "$work/left-from-default.log"
check "LeftCircles writes ButtonsOnLeft=XIA even with compiled decoration installed" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "XIA"
check "LeftCircles writes ButtonsOnRight=_ even with compiled decoration installed" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "_"
check "LeftCircles writes ButtonStyle=LeftCircles" \
  test "$(kget plasmafusionrc Decoration ButtonStyle)" = "LeftCircles"
check "standard M/IAX order is not saved as PreviousButtonsOnLeft" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)"

run_kcm right-from-left "set buttonStyle 0" save
check "switching back to RightGlyphs restores ButtonsOnLeft=M" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "M"
check "switching back to RightGlyphs restores ButtonsOnRight=IAX" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "IAX"

# ---- 2. Custom user order -> LeftCircles saves it -> ShowOnHover restores it.
export XDG_CONFIG_HOME=$work/cfg-custom
mkdir -p "$XDG_CONFIG_HOME"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"

run_kcm custom-to-left "set buttonStyle 1" save
check "custom -> LeftCircles writes ButtonsOnLeft=XIA" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "XIA"
check "custom -> LeftCircles writes ButtonsOnRight=_" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "_"
check "custom -> LeftCircles saves PreviousButtonsOnLeft=MS" \
  test "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)" = "MS"
check "custom -> LeftCircles saves PreviousButtonsOnRight=HIAX" \
  test "$(kget plasmafusionrc Decoration PreviousButtonsOnRight)" = "HIAX"

run_kcm left-to-hover "set buttonStyle 2" save
check "LeftCircles -> ShowOnHover restores custom ButtonsOnLeft=MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
check "LeftCircles -> ShowOnHover restores custom ButtonsOnRight=HIAX" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "HIAX"
check "LeftCircles -> ShowOnHover clears PreviousButtonsOnLeft" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)"
check "LeftCircles -> ShowOnHover clears PreviousButtonsOnRight" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnRight)"

# ---- 3. Switching between non-LeftCircles styles preserves custom button order.
run_kcm hover-to-right "set buttonStyle 0" save
check "ShowOnHover -> RightGlyphs preserves custom ButtonsOnLeft=MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
check "ShowOnHover -> RightGlyphs preserves custom ButtonsOnRight=HIAX" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "HIAX"

# ---- 3b. Partial user override (ButtonsOnLeft=MS, ButtonsOnRight absent/inherited) restores
#          inheritance cleanly without writing an explicit empty ButtonsOnRight= or [$d].
export XDG_CONFIG_HOME=$work/cfg-partial
mkdir -p "$XDG_CONFIG_HOME"
printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$XDG_CONFIG_HOME/kdeglobals"
printf '[General]\nColorScheme=PlasmaFusionDark\n' >>"$XDG_CONFIG_HOME/kdeglobals"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=MS\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"

run_kcm partial-to-left "set buttonStyle 1" save
check "partial -> LeftCircles writes ButtonsOnLeft=XIA" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "XIA"
check "partial -> LeftCircles writes ButtonsOnRight=_" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "_"
check "partial -> LeftCircles saves PreviousButtonsOnLeft=MS" \
  test "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)" = "MS"
check "partial -> LeftCircles omits PreviousButtonsOnRight for absent key" \
  bash -c '! grep -q "^PreviousButtonsOnRight=" "$1"' _ "$XDG_CONFIG_HOME/plasmafusionrc"

run_kcm partial-to-right "set buttonStyle 0" save
check "partial -> RightGlyphs restores ButtonsOnLeft=MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
check "partial -> RightGlyphs removes ButtonsOnRight override without writing empty or [\$d]" \
  bash -c '! grep -q "^ButtonsOnRight" "$1"' _ "$XDG_CONFIG_HOME/kwinrc"

# ---- 3c. Inherited kdedefaults ButtonsOnRight=HIAX with user ButtonsOnLeft=MS restores inheritance.
mkdir -p "$XDG_CONFIG_HOME/kdedefaults"
printf '[org.kde.kdecoration2]\nButtonsOnLeft=M\nButtonsOnRight=HIAX\n' >"$XDG_CONFIG_HOME/kdedefaults/kwinrc"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=MS\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"
export XDG_CONFIG_DIRS="$XDG_CONFIG_HOME/kdedefaults"
run_kcm inherited-to-left "set buttonStyle 1" save
run_kcm inherited-to-right "set buttonStyle 0" save
check "inherited kdedefaults -> RightGlyphs restores ButtonsOnLeft=MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
check "inherited kdedefaults -> RightGlyphs leaves ButtonsOnRight absent in user kwinrc" \
  bash -c '! grep -q "^ButtonsOnRight" "$1"' _ "$XDG_CONFIG_HOME/kwinrc"
check "inherited kdedefaults -> effective ButtonsOnRight inherits HIAX" \
  test "$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key ButtonsOnRight)" = "HIAX"
unset XDG_CONFIG_DIRS

# ---- 4. Switching style to Light, Dark, or Follow sunset clears stale portal high-contrast.
export XDG_CONFIG_HOME=$work/cfg-portal
mkdir -p "$XDG_CONFIG_HOME"
printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$XDG_CONFIG_HOME/kdeglobals"
printf '[General]\nColorScheme=PlasmaFusionDark\n' >>"$XDG_CONFIG_HOME/kdeglobals"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=M\nButtonsOnRight=IAX\n' >"$XDG_CONFIG_HOME/kwinrc"
: >"$work/programs.log"

run_kcm style-light "set style 0" save
check "switching to Light style clears stale portal high-contrast" \
  grep -qxF "gsettings set org.gnome.desktop.a11y.interface high-contrast false" "$work/programs.log"

: >"$work/programs.log"
run_kcm style-sunset "set style 2" save
check "switching to Follow sunset clears stale portal high-contrast" \
  grep -qxF "gsettings set org.gnome.desktop.a11y.interface high-contrast false" "$work/programs.log"

# ---- 5. Manual default reset while in LeftCircles invalidates stale backup, while a Global Theme
#         reset of an unchanged LeftCircles layout retains the original backup.
export XDG_CONFIG_HOME=$work/cfg-manual
mkdir -p "$XDG_CONFIG_HOME"
printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$XDG_CONFIG_HOME/kdeglobals"
printf '[General]\nColorScheme=PlasmaFusionDark\n' >>"$XDG_CONFIG_HOME/kdeglobals"
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n' >"$XDG_CONFIG_HOME/kwinrc"
printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"

run_kcm manual-to-left "set buttonStyle 1" save
check "manual-reset setup saves PreviousButtonsOnLeft=MS" \
  test "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)" = "MS"

# Global Theme switch while XIA/_ is intact must preserve the MS/HIAX backup.
run_kcm theme-keep-backup "set style 0" save
check "Global Theme switch retains PreviousButtonsOnLeft=MS" \
  test "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)" = "MS"
check "Global Theme switch retains ButtonsOnLeft=XIA" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "XIA"

# Switching Light/Dark AND leaving LeftCircles in the same Apply must restore MS/HIAX even though
# plasma-apply-lookandfeel reset kwinrc to M/IAX before applyDecoration() ran.
run_kcm theme-and-leave-left "set style 1" "set buttonStyle 0" save
check "simultaneous theme switch + leaving LeftCircles restores ButtonsOnLeft=MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
check "simultaneous theme switch + leaving LeftCircles restores ButtonsOnRight=HIAX" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "HIAX"
check "simultaneous theme switch + leaving LeftCircles clears PreviousButtonsOnLeft" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)"
# Re-enter LeftCircles from MS/HIAX to set up the manual M/IAX reset check below.
run_kcm theme-reenter-left "set buttonStyle 1" save
run_kcm theme-to-light-for-manual "set style 0" save

# User manually resets kwinrc to M/IAX while ButtonStyle is still LeftCircles, then switches style:
# reapplying LeftCircles must invalidate the obsolete MS/HIAX backup so switching away keeps M/IAX.
printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=M\nButtonsOnRight=IAX\n' >"$XDG_CONFIG_HOME/kwinrc"
run_kcm manual-reapply-left "set style 1" save
check "manual M/IAX reset invalidates obsolete PreviousButtonsOnLeft" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)"
check "manual M/IAX reset invalidates obsolete PreviousButtonsOnRight" \
  test -z "$(kget plasmafusionrc Decoration PreviousButtonsOnRight)"
run_kcm manual-leave-left "set buttonStyle 0" save
check "leaving LeftCircles after manual M/IAX reset restores M, not stale MS" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "M"
check "leaving LeftCircles after manual M/IAX reset restores IAX, not stale HIAX" \
  test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "IAX"

# ---- 7. Backup durability when plasmafusionrc or kwinrc is unwritable (non-root only).
if [ "$(id -u)" -ne 0 ]; then
  export XDG_CONFIG_HOME=$work/cfg-ro
  mkdir -p "$XDG_CONFIG_HOME"
  printf '[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n' >"$XDG_CONFIG_HOME/kwinrc"
  printf '[Decoration]\nButtonStyle=RightGlyphs\n' >"$XDG_CONFIG_HOME/plasmafusionrc"
  chmod 400 "$XDG_CONFIG_HOME/plasmafusionrc"
  run_kcm ro-backup-fail "set buttonStyle 1" save
  chmod 600 "$XDG_CONFIG_HOME/plasmafusionrc"
  check "unwritable plasmafusionrc leaves custom ButtonsOnLeft=MS intact" \
    test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnLeft)" = "MS"
  check "unwritable plasmafusionrc leaves custom ButtonsOnRight=HIAX intact" \
    test "$(kget kwinrc org.kde.kdecoration2 ButtonsOnRight)" = "HIAX"

  run_kcm ro-enter-left "set buttonStyle 1" save
  chmod 400 "$XDG_CONFIG_HOME/kwinrc"
  run_kcm ro-restore-fail "set buttonStyle 0" save
  chmod 600 "$XDG_CONFIG_HOME/kwinrc"
  check "unwritable kwinrc on exit retains PreviousButtonsOnLeft=MS" \
    test "$(kget plasmafusionrc Decoration PreviousButtonsOnLeft)" = "MS"
  check "unwritable kwinrc on exit retains PreviousButtonsOnRight=HIAX" \
    test "$(kget plasmafusionrc Decoration PreviousButtonsOnRight)" = "HIAX"
  check "unwritable kwinrc on exit keeps ButtonStyle=LeftCircles" \
    test "$(kget plasmafusionrc Decoration ButtonStyle)" = "LeftCircles"
fi

echo "$((N - FAIL)) of $N passed"
[ "$FAIL" = 0 ]
EOF2

status=0
dbus-run-session --config-file="$here/session-bus.conf" -- bash "$work/inner.sh" "$work" "$kcmctl" || status=$?
if [ "$status" != 0 ]; then
  for f in "$work"/*.log; do echo "--- $f"; cat "$f"; done
  echo "FAIL: kcmctl-decoration"
  exit 1
fi
echo "PASS: kcmctl-decoration"
