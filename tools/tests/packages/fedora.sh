#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# In a fedora container, as root: build all the RPMs of this tree (packaging/build-rpm.sh
# --compiled: %check, rpmlint), install them and check the installed files.
#
#   tools/tests/packages/fedora.sh TOPDIR | --spec-only
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
spec=$ROOT/packaging/fedora/plasma-fusion.spec
if [[ ${1:-} == --spec-only ]]; then
  # The notification applet copy needs the build floors of the Plasma source it was taken from,
  # Qt 6.11 and Plasma 6.8 (packages/notifications-cpp/CMakeLists.txt). Fedora 44 and later meet
  # them; Fedora 43, on Qt 6.10 and Plasma 6.7, must still build every other part.
  for release in 44 45; do
    names=$(rpmspec --define "fedora $release" -q --rpms --qf '%{NAME}\n' "$spec")
    if [[ $(grep -Fxc plasma-fusion-notifications <<<"$names") != 1 ]]; then
      echo "FAIL: expected one optional plasma-fusion-notifications RPM on Fedora $release" >&2
      exit 1
    fi
  done
  names=$(rpmspec --define 'fedora 43' -q --rpms --qf '%{NAME}\n' "$spec")
  for part in decoration settings style navigation quicklook copytext launcherentry; do
    if ! grep -Fxq "plasma-fusion-$part" <<<"$names"; then
      echo "FAIL: the Fedora 43 build lost plasma-fusion-$part" >&2
      exit 1
    fi
  done
  # The parsed spec without comments: a step left behind would configure the copy and fail.
  steps=$(rpmspec --define 'fedora 43' -P "$spec" | grep -v '^[[:space:]]*#')
  copy='notifications-cpp|_build/notifications|built-against/notifications'
  copy+='|plasma-fusion-notifications|org\.kde\.plasma\.notifications'
  copy+='|^for part in .*[[:space:]]notifications([;[:space:]]|$)'
  if grep -Fxq plasma-fusion-notifications <<<"$names" || grep -Eq "$copy" <<<"$steps"; then
    echo 'FAIL: the Fedora 43 build declares, builds or checks the notification applet copy' >&2
    exit 1
  fi
  # The ambient wallpaper's video and its fit command (docs/parts/foundation.md): their weak
  # dependencies, so a default install can play and fit a video.
  recommends=$(rpmspec --define 'fedora 44' -q --qf '[%{=NAME} %{RECOMMENDNAME}\n]' "$spec" 2>/dev/null)
  for dep in qt6-qtmultimedia /usr/bin/ffmpeg /usr/bin/ffprobe; do
    if ! grep -Fxq "plasma-fusion $dep" <<<"$recommends"; then
      echo "FAIL: plasma-fusion does not recommend $dep (the ambient wallpaper's video)" >&2
      exit 1
    fi
  done
  shared_names=$(rpmspec --without compiled -q --rpms --qf '%{NAME}\n' "$spec")
  if grep -Fxq plasma-fusion-notifications <<<"$shared_names"; then
    echo 'FAIL: the shared-only build gained a compiled notification package' >&2
    exit 1
  fi
  # The snapshot's changelog entry that packaging/build-rpm.sh adds (its rewrite, taken from the
  # script as check-full-profile.sh takes it). rpm wants the %changelog newest first, and rpmlint
  # fails an entry dated after the build (changelog-time-in-future); a release pull request dates
  # its entry on the planned release day, after its commits (0.9.1's on 2026-12-11, committed on
  # 2026-12-10). A snapshot's spec has its own entry on top, on the commit's day, and no entry dated
  # after that day; a release build's spec keeps its changelog.
  rewrite=$(sed -n "/<<'PY'\$/,/^PY\$/p" "$ROOT/packaging/build-rpm.sh" | sed '1d;$d')
  if [[ -z $rewrite ]]; then
    echo 'FAIL: packaging/build-rpm.sh: its rewrite of the spec was not found' >&2
    exit 1
  fi
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  python3 -I - "$spec" "$tmp/release.spec" <<'EOF'
import sys
t = open(sys.argv[1]).read()
entry = '* Tue Jan  2 2035 Test <test@example.org> - 9.9.9-1\n- A release entry after the commit\n\n'
assert t.count('\n%changelog\n') == 1
open(sys.argv[2], 'w').write(t.replace('\n%changelog\n', '\n%changelog\n' + entry))
EOF
  # version and release | the commit's day | the newest entry's day
  for case in '9.9.9~3.gitabc1234 1|Mon Jan 01 2035|Mon Jan 01 2035' \
    '9.9.9~3.gitabc1234 1|Wed Jan 03 2035|Wed Jan 03 2035' \
    '9.9.9 1.dirty203501010000|Mon Jan 01 2035|Mon Jan 01 2035' \
    '9.9.9 1|Mon Jan 01 2035|Tue Jan  2 2035'; do
    IFS='|' read -r vr day want <<<"$case"
    read -r version release <<<"$vr"
    python3 -I - "$tmp/release.spec" "$tmp/out.spec" "$version" "$release" "$day" abc1234 <<<"$rewrite"
    first=$(sed -n '/^%changelog$/{n;p;q}' "$tmp/out.spec")
    if [[ $first != "* $want "* ]]; then
      echo "FAIL: $version-$release on $day: the newest changelog entry is '$first', expected $want" >&2
      exit 1
    fi
    if [[ $version == 9.9.9 && $release == 1 ]]; then
      if ! cmp -s <(sed -n '/^%changelog$/,$p' "$tmp/release.spec") <(sed -n '/^%changelog$/,$p' "$tmp/out.spec"); then
        echo 'FAIL: a release build changed the changelog' >&2
        exit 1
      fi
      continue
    fi
    # The snapshot keeps every other entry as it was, except that one dated after the commit (the
    # release entry, Jan 2) takes the commit's day.
    expected=$(sed -n '/^%changelog$/,$p' "$tmp/release.spec")
    if (($(date -u -d "$day" +%s) < $(date -u -d 2035-01-02 +%s))); then
      expected=${expected/'* Tue Jan  2 2035 '/"* $day "}
    fi
    if [[ $(sed -n '/^%changelog$/,$p' "$tmp/out.spec" | sed '2,4d') != "$expected" ]]; then
      echo "FAIL: $version-$release on $day: the snapshot changed entries it should keep" >&2
      exit 1
    fi
    if ! err=$(rpmspec -P "$tmp/out.spec" 2>&1 >/dev/null); then
      echo "FAIL: $version-$release on $day: rpmspec -P: $err" >&2
      exit 1
    fi
    if grep -q 'changelog not in descending' <<<"$err"; then
      echo "FAIL: $version-$release on $day: rpm finds the %changelog out of order" >&2
      exit 1
    fi
    # rpm keeps a date-only entry at 12:00 UTC of its day.
    newest=$(rpmspec -q --srpm --qf '[%{CHANGELOGTIME}\n]' "$tmp/out.spec" 2>/dev/null | sort -n | tail -1)
    if [[ -z $newest || $newest -ge $(($(date -u -d "$day" +%s) + 86400)) ]]; then
      echo "FAIL: $version-$release on $day: an entry is dated after the commit's day ($newest)" >&2
      exit 1
    fi
  done
  # An entry the rewrite cannot date stops a snapshot's build: one without a date, and one with
  # rpm's longer form, whose time would sort it above the snapshot's date-only entry.
  for bad in '* Undated entry - 9.9.9-1' '* Tue Jan 02 2035 18:00:00 UTC Test <test@example.org> - 9.9.9-1'; do
    sed "0,/^\* Tue Jan  2 2035 .*/s//$bad/" "$tmp/release.spec" >"$tmp/bad.spec"
    if ! grep -Fxq -- "$bad" "$tmp/bad.spec"; then
      echo "FAIL: the test could not write '$bad'" >&2
      exit 1
    fi
    if python3 -I - "$tmp/bad.spec" "$tmp/out.spec" 9.9.9~3.gitabc1234 1 'Mon Jan 01 2035' abc1234 \
      <<<"$rewrite" 2>/dev/null; then
      echo "FAIL: a snapshot's rewrite accepted the entry '$bad'" >&2
      exit 1
    fi
  done
  exit 0
fi
TOP=$(mkdir -p "$1" && realpath "$1")
dnf install -y -q git rpm-build rpmlint dnf-plugins-core >/dev/null
git config --global --add safe.directory '*'
dnf builddep -y -q "$ROOT/packaging/fedora/plasma-fusion.spec" >/dev/null
"$ROOT/packaging/build-rpm.sh" --topdir "$TOP" --compiled
echo "== install"
rpms=()
notifications=()
for f in "$TOP"/RPMS/*/plasma-fusion*.rpm; do
  [[ $f != *-debug* ]] || continue
  if [[ $(rpm -qp --qf '%{NAME}' "$f") == plasma-fusion-notifications ]]; then
    notifications+=("$f")
  else
    rpms+=("$f")
  fi
done
test "${#notifications[@]}" = 1
dnf install -y -q "${rpms[@]}" >/dev/null
rpm -q plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook \
  plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry
test "$(plasma-fusion version)" = "$(tr -d '[:space:]' <"$ROOT/VERSION")"
# The programs the main package's scripts run are requirements: kreadconfig6, kwriteconfig6,
# busctl, and gdbus (the power tiers' event stream, the dock's tent posture, the login check's
# notification; #294).
requires=$(rpm -q --requires plasma-fusion)
for dep in /usr/bin/kreadconfig6 /usr/bin/kwriteconfig6 /usr/bin/busctl /usr/bin/gdbus; do
  grep -Fxq "$dep" <<<"$requires" ||
    { echo "FAIL: plasma-fusion does not require $dep" >&2; exit 1; }
done
bash "$ROOT/tools/tests/packages/parts.sh"
bash "$ROOT/tools/tests/packages/qml-imports.sh"
bash "$ROOT/tools/tests/packages/qml-parse.sh"
if rpm -q plasma-fusion-notifications >/dev/null; then
  echo 'FAIL: the optional notifications package was pulled in by default' >&2
  exit 1
fi

libdir=$(rpm --eval '%{_libdir}')
libexec=$(rpm --eval '%{_libexecdir}')/plasma-fusion
stock=$libdir/qt6/plugins/plasma/applets/org.kde.plasma.notifications.so
copy=$libdir/libexec/plasma-fusion/qt6/plugins/plasma/applets/org.kde.plasma.notifications.so
record=/usr/share/plasma-fusion/built-against/notifications
test "$(rpm -qf --qf '%{NAME}' "$stock")" = plasma-workspace-libs
before=$(sha256sum "$stock")
payload=$(rpm -qpl "${notifications[0]}")
for path in "$copy" "$record" "$libexec/plasma-fusion-notifications-common.sh"; do
  grep -Fxq "$path" <<<"$payload"
done
for helper in check select notify watch; do
  grep -Fxq "$libexec/plasma-fusion-notifications-$helper" <<<"$payload"
done
if grep -Fxq "$stock" <<<"$payload"; then echo 'FAIL: notification RPM owns the stock path' >&2; exit 1; fi
license_files=$(rpm -qp --licensefiles "${notifications[0]}")
grep -Eq '/GPL-3\.0-only\.txt$' <<<"$license_files"
grep -Eq '/LGPL-2\.1-or-later\.txt$' <<<"$license_files"
deps=$(rpm -qpR "${notifications[0]}")
base_evr=$(rpm -q --qf '%{VERSION}-%{RELEASE}' plasma-fusion)
grep -Eq "^plasma-fusion(\([^)]*\))? = " <<<"$deps"
grep -Fq " = $base_evr" <<<"$(grep -E '^plasma-fusion(\([^)]*\))? = ' <<<"$deps")"
if grep -Eq '^plasma-workspace(\([^)]*\))? = ' <<<"$deps"; then
  echo 'FAIL: notification RPM pins Plasma Workspace' >&2
  exit 1
fi
dnf install -y -q "${notifications[0]}" >/dev/null
test "$(sha256sum "$stock")" = "$before"
test "$(rpm -qf --qf '%{NAME}' "$copy")" = plasma-fusion-notifications
test "$(rpm -qf --qf '%{NAME}' "$stock")" = plasma-workspace-libs
"$libexec/plasma-fusion-notifications-check" "$copy"
status=$(plasma-fusion status)
grep -Fxq "  notifications: installed, built against $(paste -sd ' ' "$record")" <<<"$status"
printf 'notifications RPM: %s\n' "$(rpm -q plasma-fusion-notifications)"
printf '%s\n' "$payload"
echo "fedora: ok"
