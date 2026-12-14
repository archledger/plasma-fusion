#!/bin/sh
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Plasma Fusion installer: detects the system, installs the Plasma Fusion packages through its
# channel and runs the per-user setup in your Plasma session (docs/parts/installer.md).
#
#   curl -fsSL https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh | sh
#   ... | sh -s -- update | uninstall | status
#   ... | sh -s -- --dry-run          check everything, print the plan, change nothing
#   ... | sh -s -- --full             Fedora: the full profile - the seven packages with the pinned
#                                    KWin fork from its own Copr repository (ADR 0001); without
#                                    it, a fresh install there asks which profile (Enter: stock).
#                                    Arch, where a release offers it: the same from its signed
#                                    pacman repository, in one pacman -Syu
#   ... | sh -s -- --full-restore     back to stock KWin; the seven packages stay (they run on stock)
#
# Channels:
#   Fedora                  the signed Copr repository archledger/plasma-fusion (dnf)
#   Fedora Atomic           prints the rpm-ostree steps
#   Arch and derivatives    the AUR (yay or paru; otherwise prints the makepkg steps)
#   Ubuntu / Kubuntu        the signed PPA ppa:archledger/plasma-fusion, for the series it builds
#   KDE neon, Debian        the release's .deb packages built for that system, checked against the
#   testing/unstable        signed SHA256SUMS; other Debian-family systems with Plasma 6.7 or later
#                           get the shared part only (the compiled parts need a matching build)
#   NixOS                   prints the flake or module lines; never edits /etc/nixos
#
# Options: --yes (no question; needed without a terminal), --dry-run, --package-only (packages only,
# no setup step: SSH, or for other users), --light, --dark, --auto, --keep-layout, --keep-shortcuts
# (passed to plasma-fusion setup), --insecure-no-sig (release files: HTTPS and SHA256 only), --full
# (Fedora, and Arch where offered: the full profile, the KWin fork's own repository),
# --full-restore (back to stock KWin; the seven packages stay). Exit codes: 0 done or nothing to
# do, 1 error, 2 usage, 3 refused (nothing changed), 4 declined.
#
# Integrity: dnf and apt check the Copr and PPA signatures; the AUR package builds the signed git tag;
# release files are checked against SHA256SUMS, whose signature must verify against the pinned key
# below (a missing signature stops the installer). Safety: it runs as your user and asks for sudo
# for the package step only; it checks everything before it asks (Arch's --full checks its
# repository with sudo once you agree, before it changes anything); it never downgrades the seven
# packages (the full profile does replace Fedora's KWin with the pinned fork build, a downgrade
# while Fedora's is newer, and its plan says so); it installs neither Plasma nor a login screen or
# boot splash; the whole script is one function, so a truncated download does nothing. Read it first:
#   curl -fsSLO https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh

# Stamped by the release (packaging/stamp-installer.sh); an unstamped copy runs only for tests.
PF_VERSION='@PF_VERSION@'
PF_PLASMA_SERIES='@PF_PLASMA_SERIES@'
PF_COPR_FEDORA='@PF_COPR_FEDORA@'
PF_PPA_SERIES='@PF_PPA_SERIES@'
PF_DEB_TARGETS='@PF_DEB_TARGETS@'
# The Fedora releases the full profile builds (empty: this release has none yet; ADR 0001).
PF_FULL_FEDORA='@PF_FULL_FEDORA@'
# The full profile's Copr project (OWNER/NAME): the live one in a release; the release tests stamp
# a candidate's own project, so the live one never carries a candidate (issue #178).
PF_FULL_REPO='@PF_FULL_REPO@'
# The full profile's pinned KWin (the spec's %global kwin_full_pin, 6.8.2-3.fc44.pf5): --full's
# plan names it against the stock KWin where the two upstream versions differ (a downgrade
# included, #198). Empty when this release names no pin: the plan then says nothing of versions.
PF_FULL_PIN='@PF_FULL_PIN@'
# The full profile on Arch: 1 where this release offers --full there; empty, and --full refuses.
PF_FULL_ARCH='@PF_FULL_ARCH@'
# Its repository, SECTION=URL: the pacman.conf section and Server line --full adds. A release
# stamps the live [plasma-fusion-full]; the release tests stamp their candidates section.
PF_FULL_ARCH_REPO='@PF_FULL_ARCH_REPO@'

REPO=archledger/plasma-fusion
PKGS="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation"
PKGS="$PKGS plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style"
# The KWin set the fork replaces (the full profile's metapackage requires and the lock pins).
FULL_KWIN_PKGS="kwin kwin-common kwin-libs"
# The release signing key (it also signs the git tags), pinned: the release's SHA256SUMS must carry
# its signature. Imported into a temporary keyring only; your own keyring is never touched.
KEY_FP=F35053398E3C80FE20891B82C10B8492BD7F30C6
KEY_ASC='-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEakb95BYJKwYBBAHaRw8BAQdAdjfw/0t9/UGFY1GvBHAyZAhz7IHF03DhtA2S
UYW/UbO0JGFyY2hsZWRnZXIgPGFyY2hsZWRnZXIyMzZAZ21haWwuY29tPoiZBBMW
CgBBFiEE81BTOY48gP4giRuCwQuEkr1/MMYFAmpG/eQCGwMFCQPCZwAFCwkIBwIC
IgIGFQoJCAsCBBYCAwECHgcCF4AACgkQwQuEkr1/MMbFLwD/dg3YhbBk4SFKVTeh
OVaN4hHNC2WQGSEIxmgWcw+bvokBAKprgT0zy7fyVzO3Za4V8BGaSWypCWCLA4Uv
PLCYfTcC
=PsGk
-----END PGP PUBLIC KEY BLOCK-----'
# The full profile's Arch repository has its own signing key, pinned (docs/RELEASING.md), for
# pacman's keyring. tools/tests/packages/arch-repo-key.sh keeps this copy identical to
# .github/arch-repo-signing-key.asc.
ARCH_KEY_FP=1F324F69214A9DCCCDD8B33857056F29967C6E0E
ARCH_KEY_ASC='-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEax3toxYJKwYBBAHaRw8BAQdANzt9vtyA+TIJ6OlGS3fs31WxgzDKT8zMPLzV
vTUvoIy0K1BsYXNtYSBGdXNpb24gZnVsbCBwcm9maWxlLCBBcmNoIHJlcG9zaXRv
cnmIkAQTFgoAOBYhBB8yT2khSp3MzdizOFcFbymWfG4OBQJrHe2jAhsDBQsJCAcC
BhUKCQgLAgQWAgMBAh4BAheAAAoJEFcFbymWfG4O1RwA/06N875BOUBg63E9/AEc
YykzK0/Fvb8X+gQSL+w/E+LdAP9T6rBcJLeAENFzWHHkasqSq833TrKT1vXIQOj3
3I2kCQ==
=YYvO
-----END PGP PUBLIC KEY BLOCK-----'

say() { printf '[plasma-fusion] %s\n' "$*" >&2; }
warn() { printf '[plasma-fusion] warning: %s\n' "$*" >&2; }
die() { printf '[plasma-fusion] %s\n' "$*" >&2; exit 1; }
refuse() { printf '[plasma-fusion] %s\n' "$*" >&2; say "Nothing was changed."; exit 3; }
has() { command -v "$1" >/dev/null 2>&1; }
# apt-get gives up at once while another package manager holds dpkg's lock (unattended-upgrades,
# whose daily run catches up at a random time in the first hour after a boot; Discover), where apt
# itself waits (DPkg::Lock::Timeout: without end on a terminal, else 120 s). The package steps wait
# up to 10 minutes, and apt says what for. (Given after the packages.)
APT_LOCK=DPkg::Lock::Timeout=600
# apt-get update does not wait for the package lists' lock (DPkg::Lock::Timeout covers dpkg's
# only), which another update holds for a while (apt's daily one, Discover's): three tries.
apt_update() {
  for try in 1 2 3; do
    $SUDO apt-get update && return 0
    [ "$try" = 3 ] || { say "apt-get update failed; trying again in 15 s (another update may hold apt's lists)."; sleep 15; }
  done
  return 1
}

# ver_ge A B: version A >= B (dotted numbers).
ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; }
# The Plasma series of a version: 6.7.5 is 6.7; a beta (6.7.80, 6.7.90) belongs to 6.8.
series_of() {
  printf '%s\n' "$1" | awk -F. '{ m = $2; if ($3 + 0 >= 80) m++; print $1 "." m }'
}
in_list() { # WORD LIST
  case " $2 " in *" $1 "*) return 0 ;; esac
  return 1
}

# Upstream version of an installed package (no epoch, no release), empty when not installed.
pkg_version() {
  case $LANE in
    copr | atomic) rpm -q --qf '%{VERSION}\n' "$1" 2>/dev/null | grep -E '^[0-9]' | head -n 1 ;;
    aur) pacman -Q "$1" 2>/dev/null | awk '{print $2}' | sed 's/^[0-9]*://; s/-[^-]*$//' ;;
    ppa | deb)
      dpkg-query -W -f '${db:Status-Status} ${Version}\n' "$1" 2>/dev/null | awk '$1 == "installed" {print $2}' |
        sed 's/^[0-9]*://; s/-[^-]*$//' | grep -oE '^[0-9][0-9.]*' | sed 's/\.$//' ;;
    nix)
      ns=$(command -v nix-store || echo /run/current-system/sw/bin/nix-store)
      "$ns" --query --requisites /run/current-system/sw 2>/dev/null |
        sed -n "s|^/nix/store/[a-z0-9]*-$1-\([0-9][0-9.]*\)\$|\1|p" | head -n 1 ;;
  esac
}
# Full installed version of a Plasma Fusion package (for the no-downgrade check), empty if none.
pf_installed() {
  case $LANE in
    copr | atomic) rpm -q --qf '%{VERSION}-%{RELEASE}\n' "$1" 2>/dev/null | grep -E '^[0-9]' | head -n 1 ;;
    aur) pacman -Q "$1" 2>/dev/null | awk '{print $2}' ;;
    ppa | deb) dpkg-query -W -f '${db:Status-Status} ${Version}\n' "$1" 2>/dev/null | awk '$1 == "installed" {print $2}' ;;
    *) : ;;
  esac
}

# ---------- the full profile (ADR 0001) ----------

# The installed epoch-version-release of a package (the copr lane; empty when not installed).
pkg_evr() { rpm -q --qf '%{EVR}\n' "$1" 2>/dev/null | grep -E '^[0-9]' | head -n 1; }
# The upstream version of an EVR (6.8.2-3.fc44.pf5 is 6.8.2): what the login check compares, so a
# profile switch that changes it has the new set recorded (#198).
upstream_of() { evr_up=${1#*:}; printf '%s\n' "${evr_up%%-*}"; }
# A terminal in the user's Plasma session, where plasma-fusion update can record the set.
in_plasma_session() {
  case "${XDG_CURRENT_DESKTOP:-}" in *KDE*) : ;; *) return 1 ;; esac
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && has plasma-fusion
}
# The fork's KWin alone carries the pf distag (6.8.2-3.fc44.pf3); stock and fork report the same
# version string, so the distag - not a version comparison - is what tells them apart. On Arch the
# fork is a package of its own, kwin-fusion, which provides kwin: pacman's query of kwin names it.
kwin_is_fork() {
  if [ "$LANE" = aur ]; then
    [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null)" = kwin-fusion ]
    return
  fi
  case $(pkg_evr kwin) in *.pf[0-9]*) return 0 ;; esac
  return 1
}
full_meta_installed() { [ -n "$(pf_installed plasma-fusion-full)" ]; }
# The upstream version of the fork's KWin on Arch, what the running KWin reports: kwin-fusion
# carries pfN in its pkgver (6.8.4.pf1-157 is 6.8.4). Read as tools/plasma-fusion's profile_lines
# reads the pin, only for a full set's pkgrel (101 or more), never on a guess; empty otherwise.
arch_fork_upstream() {
  afu=$(LC_ALL=C pacman -Q kwin 2>/dev/null | awk '$1 == "kwin-fusion" {print $2}' | sed 's/^[0-9]*://' |
    sed -n 's/^\([0-9][0-9]*\(\.[0-9][0-9]*\)\{2,3\}\)\.pf[1-9][0-9]*-\([1-9][0-9]*\)$/\1 \3/p')
  [ -n "$afu" ] && [ "${afu#* }" -ge 101 ] && printf '%s\n' "${afu% *}"
}
# This installer has no way back from the full profile on Arch yet: a safe one needs a clean build
# of the seven packages on stock KWin, which comes before the public Arch release. Until then
# uninstall and --full-restore change nothing on a full Arch machine and print no manual steps
# (Fedora's restore never runs there).
arch_full_no_way_back() {
  refuse "this system runs the full profile on Arch, and this installer cannot take it back to stock KWin yet: a safe way back needs a clean build of the seven packages, and it arrives before the public Arch release of the full profile."
}
full_restore_file() { printf '%s/var/lib/plasma-fusion/full-restore.txt' "$TEST_ROOT"; }
# Whether the record may be there without this user being able to read it. Its directory can
# be root's alone: greeter-apply.sh keeps the login screen's backups in it and makes it 0700,
# before --full or after it. The installer runs as the user, so a plain read then finds
# nothing where the record is.
full_record_hidden() {
  rf=$(full_restore_file)
  [ ! -r "$rf" ] && { [ -e "$rf" ] || { [ -d "${rf%/*}" ] && [ ! -x "${rf%/*}" ]; }; }
}
# The record's lines: as the user where the user can read them, through sudo where only root
# can (the restore has sudo by then; the plan, which asks for nothing, does not come here).
# Status 1 where the record may be there and sudo could not say: a sudo that may not run cat
# or test (a policy that names its commands) gives no answer, and no answer is not "no record".
full_record_lines() {
  rf=$(full_restore_file)
  if [ -r "$rf" ]; then
    cat "$rf"
  elif full_record_hidden; then
    if $SUDO test -e "$rf" 2>/dev/null; then
      $SUDO cat "$rf" 2>/dev/null || return 1
    else
      # No record in there - when sudo can look into the directory at all.
      $SUDO test -d "${rf%/*}" 2>/dev/null || return 1
    fi
  fi
}
# What --full recorded, for the plan; empty when the record is gone or this user cannot read
# it (full_record_hidden tells the two apart).
full_recorded() { grep -E "^(kwin|kwin-common|kwin-libs)=" "$(full_restore_file)" 2>/dev/null | paste -sd, - ; }
# The recorded EVRs as dnf specs (kwin-6.7.5-1.fc44): the restore's target, per the contract -
# the machine returns to the stock KWin it had, not to whatever the repositories offer now.
# Status 1 with the record's read (above).
full_recorded_specs() {
  rl=$(full_record_lines) || return 1
  printf '%s\n' "$rl" | sed -n 's/^\([a-z-]*\)=\([0-9][0-9.]*-[0-9][^ ]*\)$/\1-\2/p' | paste -sd' ' -
}

# The full profile's package step: record the stock KWin this system runs, swap in the pinned fork
# through the full profile's own repository, then lock the set so a distribution update can never
# half-upgrade it (dnf5's versionlock pins each package at its just-installed version). The
# per-user setup is unchanged and runs after this.
full_swap_packages() {
  # A KWin the user already pins themselves is not taken over: dnf's versionlock delete works by
  # name only, so a pre-existing entry could not be given back at restore time, and a user who
  # holds KWin's version is deliberately pinning it. The names are shell globs in dnf5 (kwin*
  # pins every KWin build, and a wider pattern can cover the set just the same), so each lock
  # is matched as the pattern it is - with pathname expansion off, because a file shaped like
  # the glob in the working directory would otherwise take the pattern's place in the for-list.
  # Nothing has changed yet at this point.
  locks=$($SUDO dnf versionlock list 2>/dev/null | sed -n 's/^Package name: //p')
  set -f
  for p in $FULL_KWIN_PKGS; do
    for name in $locks; do
      # shellcheck disable=SC2254 # the lock name IS the pattern to match against
      case $p in $name)
        set +f
        refuse "versionlock already holds $name (covering $p); remove those entries first (dnf versionlock delete <name>) so the full profile can own the pin." ;;
      esac
    done
  done
  set +f
  evrs=
  for p in $FULL_KWIN_PKGS; do
    e=$(pkg_evr "$p")
    [ -n "$e" ] && evrs="$evrs $p=$e"
  done
  say "recording the stock KWin for --full-restore:$evrs"
  $SUDO mkdir -p "$TEST_ROOT/var/lib/plasma-fusion"
  {
    echo "# Plasma Fusion full profile: the stock KWin before install.sh --full (undo: --full-restore)"
    echo "fedora=$FEDORA"
    for p in $FULL_KWIN_PKGS; do
      e=$(pkg_evr "$p")
      [ -n "$e" ] && echo "$p=$e"
    done
  } | $SUDO tee "$(full_restore_file)" >/dev/null || die "could not write the restore record."
  has dnf && dnf copr --help >/dev/null 2>&1 || $SUDO dnf -y install dnf5-plugins || $SUDO dnf -y install dnf-plugins-core
  $SUDO dnf -y copr enable "$FULL_REPO" "fedora-$FEDORA-x86_64" ||
    die "could not enable the full profile's repository ($FULL_REPO); the stock KWin is untouched."
  $SUDO dnf -y install plasma-fusion-full ||
    die "dnf could not install the full profile (the metapackage pulls the seven packages and the pinned KWin). Fix and run --full again, or take the repository off: sudo dnf -y copr remove $FULL_REPO"
  # shellcheck disable=SC2086 # one lock per package, right after the transaction
  $SUDO dnf -y versionlock add $FULL_KWIN_PKGS ||
    die "the full profile is installed but its version lock failed; run it now: sudo dnf -y versionlock add $FULL_KWIN_PKGS (until then a system update can replace the fork)."
}

# Undo the full profile's package step: the lock, the metapackage, the repository, then
# distro-sync the KWin set back to stock and verify it arrived there (a repository left enabled
# would win the sync, so the check catches it). The seven Plasma Fusion packages stay; they run on
# stock KWin. WHY is "uninstall" when the seven go next.
full_restore_kwin() {
  # The record first, while nothing has changed: where it may be there and sudo cannot read
  # it, going on would take the failed read for "no record" and sync by the names alone.
  recs=$(full_recorded_specs) ||
    die "could not read the restore record ($(full_restore_file)) through sudo; nothing was changed. The record's directory is root's alone: run the restore where sudo may run test and cat."
  # shellcheck disable=SC2086 # one spec per package
  $SUDO dnf -y versionlock delete $FULL_KWIN_PKGS ||
    die "could not remove the version lock; run: sudo dnf -y versionlock delete $FULL_KWIN_PKGS"
  if full_meta_installed; then
    # --no-autoremove: on a fresh --full the seven came in as the metapackage's dependencies, and
    # dnf's clean_requirements_on_remove default would take them with it - the restore promises
    # they stay (they run on stock KWin); the regular uninstall removes them explicitly.
    $SUDO dnf -y remove --no-autoremove plasma-fusion-full ||
      die "could not remove plasma-fusion-full (the lock is already gone); run: sudo dnf -y remove --no-autoremove plasma-fusion-full"
  fi
  $SUDO dnf -y copr remove "$FULL_REPO" ||
    say "note: the full profile's repository was not enabled through copr; if it is still on, remove it: sudo dnf -y copr remove $FULL_REPO"
  # The recorded EVRs are the target (ADR 0001): the machine returns to the stock KWin it had.
  # Fedora keeps only a package's newest build, so a stock that advanced while the machine was
  # on the fork can no longer be reinstalled - then the honest fallback is the current stock,
  # said out loud, because the alternative (a KWin the repositories do not carry) helps nobody.
  # A failure that is not that (a transient repository or solver trouble) must not quietly
  # become the fallback: the recorded EVRs are verified present before it runs.
  if [ -n "$recs" ]; then
    # shellcheck disable=SC2086 # one spec per package
    if ! $SUDO dnf -y distro-sync $recs; then
      # Why it failed decides what happens next. The lookup's own failure is no answer: an
      # empty output from a failed repoquery would read as the EVRs being gone, and a
      # transient metadata or network error would then quietly become the fallback.
      # shellcheck disable=SC2086 # one spec per package
      if ! $SUDO dnf -q repoquery $recs >"$TMP/repoquery" 2>/dev/null; then
        die "dnf could not look up the recorded $recs (the failed sync may be transient); try again."
      fi
      if [ ! -s "$TMP/repoquery" ]; then
        say "the recorded stock KWin ($recs) is not in the repositories any more; syncing to the current stock."
        # shellcheck disable=SC2086 # one spec per package
        $SUDO dnf -y distro-sync $FULL_KWIN_PKGS || die "dnf could not return KWin to stock."
      else
        die "dnf could not sync KWin back to the recorded $recs (the packages are in the repositories); try again."
      fi
    fi
  else
    # No record (a --full from before the record, or the file was removed): the names alone.
    # shellcheck disable=SC2086 # one spec per package
    $SUDO dnf -y distro-sync $FULL_KWIN_PKGS || die "dnf could not return KWin to stock."
  fi
  kwin_is_fork &&
    die "KWin is still the fork ($(pkg_evr kwin)): a repository still offers it. Check 'dnf repolist | grep $FULL_REPO', remove it, then: sudo dnf -y distro-sync $FULL_KWIN_PKGS"
  say "KWin is stock again ($(pkg_evr kwin))."
  $SUDO rm -f "$(full_restore_file)"
  [ "${1:-}" = uninstall ] || say "The seven Plasma Fusion packages stay installed; they run on stock KWin."
}

# ---------- the full profile on Arch ----------

# What a full Arch machine is told wherever pacman may ask it (docs/full-profile.md): a set holds
# Plasma at its series, so Arch's next series conflicts with the metapackage, and pacman's question
# would take the full profile's bounds away while the fork stays built for the old Plasma.
FULL_ARCH_WARNING='If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.'
arch_conf() { printf '%s/etc/pacman.conf' "$TEST_ROOT"; }
# The KWin the full profile's steps compare and show: Fedora's EVR (its upstream part counts);
# on Arch the fork's upstream version, or the stock kwin's.
full_kwin_version() {
  if [ "$LANE" = aur ]; then
    fkv=$(arch_fork_upstream)
    [ -n "$fkv" ] || fkv=$(pkg_version kwin)
    printf '%s\n' "$fkv"
  else
    pkg_evr kwin
  fi
}
full_kwin_label() {
  if [ "$LANE" = aur ]; then LC_ALL=C pacman -Q kwin 2>/dev/null; else pkg_evr kwin; fi
}
# pacman in arch_full_check's scratch root, as the user: it reads the scratch sync databases and,
# through the link, the installed packages; the lock it takes is the scratch directory's own.
arch_pm() {
  LC_ALL=C pacman --config "$TMP/arch/scratch.conf" --dbpath "$TMP/arch/db" --noconfirm "$@" \
    </dev/null
}
# FIELD NAME: the words of FIELD in the scratch root's pacman -Si NAME, one per line, from its first
# entry (the repository pacman -S takes NAME from); "None" is no word. A field goes on over the
# lines that start with spaces, where pacman wraps it.
arch_si_field() {
  arch_pm -Si "$2" 2>/dev/null | awk -v re="^$1 +: " '
    /^$/ { exit }
    /^[^ ]/ { on = sub(re, "") }
    on { for (i = 1; i <= NF; i++) if ($i != "None") print $i }'
}
# VERSION OP BOUND: VERSION satisfies OP BOUND as pacman compares a versioned dependency.
arch_ver_holds() {
  avh=$(vercmp "$1" "$3")
  case $2 in
    '>=') [ "$avh" -ge 0 ] ;; '>') [ "$avh" -gt 0 ] ;; '<=') [ "$avh" -le 0 ] ;;
    '<') [ "$avh" -lt 0 ] ;; '=') [ "$avh" -eq 0 ] ;; *) return 1 ;;
  esac
}
# DEPEND: sets AV_NAME, AV_OP and AV_BOUND from a pacman dependency (bluedevil>=1:6.8.80); the
# last two are empty for a name alone.
arch_dep_split() {
  for avo in '>=' '<=' '>' '<' '='; do
    case $1 in *"$avo"*) AV_NAME=${1%%"$avo"*} AV_OP=$avo AV_BOUND=${1#*"$avo"}; return 0 ;; esac
  done
  AV_NAME=$1 AV_OP='' AV_BOUND=''
}

# The check before --full changes anything on Arch (docs/parts/installer.md). pacman resolves the
# transaction the install will run in a scratch root under $TMP/arch: its own configuration, with
# the full profile's section first and then the system's repositories in their order (the user's
# testing repositories too: their next pacman -Syu uses them), and its own database directory,
# whose sync databases are fresh and whose local database is a link to the system's, which
# nothing there writes (-Sy refreshes sync databases only; -Sup and -Si read). So it judges the
# system as pacman -Syu plasma-fusion-full would leave it, not as it is now: a system merely
# behind passes, one whose Plasma would move outside the set's series is refused. Print mode skips
# conflicts (pacman 7.1), so the metapackage's versioned conflicts are compared with vercmp here.
# It also checks the embedded key, and where the section would go. It refuses (exit 3, nothing
# changed) or sets ARCH_KEY_STATE and ARCH_SECTION_STATE (added or present: what this run does),
# ARCH_KEY_REC, ARCH_SECTION_REC and ARCH_FIRST_BACKUP (what the record says, below), and leaves
# arch_full_swap the checked key and the new pacman.conf.
arch_full_check() {
  say "checking the full profile against this system in a scratch pacman root (nothing changes)"
  for c in pacman-conf pacman-key vercmp gpg; do
    has "$c" || refuse "$c is missing; it comes with pacman, which the full profile needs."
  done
  has sha256sum || refuse "sha256sum is missing; coreutils is required."
  ac=$TMP/arch conf=$(arch_conf) s=$FULL_ARCH_SECTION
  { mkdir -p "$ac/gnupg" "$ac/db/sync" "$ac/cache" && chmod 700 "$ac/gnupg"; } ||
    refuse "cannot make the scratch root in $TMP."

  # The key: one primary key, the pinned one (pacman-key --add would add every key in the block).
  printf '%s\n' "$ARCH_KEY_ASC" >"$ac/key.asc"
  key_fps=$(GNUPGHOME=$ac/gnupg gpg --batch --with-colons --show-keys "$ac/key.asc" 2>/dev/null |
    awk -F: '$1 == "pub" { p = 1; next } $1 == "fpr" && p { print $10; p = 0 }' | paste -sd' ' -)
  [ "$key_fps" = "$ARCH_KEY_FP" ] ||
    refuse "the full profile's repository key is not the pinned key $ARCH_KEY_FP (it holds: ${key_fps:-no key}); no key was added."

  # pacman.conf, read once: the check and the insertion work on this copy.
  cp -- "$conf" "$ac/pacman.conf.old" 2>/dev/null || refuse "cannot read $conf."
  repos=$(pacman-conf --config "$ac/pacman.conf.old" --repo-list 2>/dev/null)
  [ -n "$repos" ] || refuse "pacman-conf finds no repository in $conf."
  first=$(printf '%s\n' "$repos" | head -n 1)
  if printf '%s\n' "$repos" | grep -qxF -- "$s"; then
    # Kept only as the installer would write it: once, first (a stock kwin upgrade in an earlier
    # repository wins over the fork's replacement), this server, and no SigLevel of its own.
    [ "$(printf '%s\n' "$repos" | grep -cxF -- "$s")" = 1 ] ||
      refuse "$conf defines [$s] more than once; keep one section before every other repository, then run this again."
    [ "$first" = "$s" ] ||
      refuse "$conf has a [$s] section after [$first]: the full profile's section goes before every other repository, or a stock kwin upgrade wins over the fork. Move it first, then run this again."
    srv=$(pacman-conf --config "$ac/pacman.conf.old" -r "$s" Server 2>/dev/null)
    [ "$srv" = "$FULL_ARCH_SERVER" ] ||
      refuse "$conf has a [$s] section with another Server ($(printf '%s' "$srv" | paste -sd' ' -)) than the full profile's $FULL_ARCH_SERVER. Correct it or take it out, then run this again."
    [ -z "$(pacman-conf --config "$ac/pacman.conf.old" -r "$s" SigLevel 2>/dev/null)" ] ||
      refuse "$conf's [$s] section sets a SigLevel of its own; the full profile's has none, so that pacman checks its signatures as the system's default says. Take that line out, then run this again."
    ARCH_SECTION_STATE=present want=$repos
    cp -- "$ac/pacman.conf.old" "$ac/pacman.conf.new" || refuse "cannot write in $TMP."
  else
    # Directly before the first repository's header line, matched as pacman reads a header (the
    # whole line, its surrounding spaces aside): never before [options], a commented-out section
    # or an Include of the [options] part. A first repository that only an Include brings in has
    # no header here, and the check below refuses.
    ARCH_SECTION_STATE=added want=$(printf '%s\n%s' "$s" "$repos")
    awk -v first="[$first]" -v s="$s" -v srv="$FULL_ARCH_SERVER" '
      { line = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line) }
      !done && line == first { print "[" s "]"; print "Server = " srv; print ""; done = 1 }
      { print }' "$ac/pacman.conf.old" >"$ac/pacman.conf.new" || refuse "cannot write in $TMP."
  fi
  # The new pacman.conf, as pacman reads it: the section first, alone with its server, and the
  # system's repositories after it in their order.
  new_srv=$(pacman-conf --config "$ac/pacman.conf.new" -r "$s" Server 2>/dev/null)
  [ "$(pacman-conf --config "$ac/pacman.conf.new" --repo-list 2>/dev/null)" = "$want" ] &&
    [ "$new_srv" = "$FULL_ARCH_SERVER" ] &&
    [ -z "$(pacman-conf --config "$ac/pacman.conf.new" -r "$s" SigLevel 2>/dev/null)" ] ||
    refuse "cannot place the full profile's section before [$first] in $conf (an Include may bring that repository in). Add these two lines before it yourself, then run this again: [$s] and Server = $FULL_ARCH_SERVER"

  # Whether pacman has the key already (a run stopped after adding it), and can sign it: a
  # keyring pacman-key --init made holds its own secret key. gpg only reads here.
  gpgdir=$(pacman-conf --config "$ac/pacman.conf.old" GPGDir 2>/dev/null)
  gpgdir=${gpgdir:-/etc/pacman.d/gnupg/}
  # shellcheck disable=SC2016 # the sh -c script takes the directory as $1
  $SUDO sh -c 'ls -A "$1/private-keys-v1.d" 2>/dev/null | grep -q .' sh "${gpgdir%/}" ||
    refuse "sudo found no key of pacman's keyring's own in ${gpgdir%/}/private-keys-v1.d to sign the repository's key with: where the keyring has none, run sudo pacman-key --init, then this again."
  if $SUDO gpg --homedir "$gpgdir" --no-permission-warning --no-auto-check-trustdb --batch \
    --list-keys "$ARCH_KEY_FP" >/dev/null 2>&1; then
    ARCH_KEY_STATE=present
  else
    ARCH_KEY_STATE=added
  fi
  # What the record says (ARCH_KEY_REC, ARCH_SECTION_REC) is what the installer added, which an
  # interrupted --full (its record without complete=1) may have done already: the key and section
  # are then present, yet still the installer's to take off (the way back, stage 2), and its
  # backup stays the pacman.conf from before the first change (ARCH_FIRST_BACKUP). A complete
  # record on a system without the full profile is no interrupted run: this run records afresh.
  ARCH_KEY_REC=$ARCH_KEY_STATE ARCH_SECTION_REC=$ARCH_SECTION_STATE ARCH_FIRST_BACKUP=
  earlier=$(full_record_lines) ||
    refuse "sudo cannot read the restore record $(full_restore_file) of an earlier --full, which says what that run added."
  if printf '%s\n' "$earlier" | grep -qx 'system=arch' &&
    ! printf '%s\n' "$earlier" | grep -qx 'complete=1'; then
    ! printf '%s\n' "$earlier" | grep -qx 'key=added' || ARCH_KEY_REC=added
    if [ "$ARCH_SECTION_STATE" = present ] &&
      printf '%s\n' "$earlier" | grep -qx 'section=added'; then
      ARCH_SECTION_REC=added
      b=$(printf '%s\n' "$earlier" | sed -n 's/^pacman_conf_backup=//p' | head -n 1)
      if [ -n "$b" ] && $SUDO test -f "$b" 2>/dev/null; then
        ARCH_FIRST_BACKUP=$b
      fi
    fi
    say "an earlier --full stopped before it installed; its record stays: key $ARCH_KEY_REC, section $ARCH_SECTION_REC${ARCH_FIRST_BACKUP:+, the backup $ARCH_FIRST_BACKUP}"
  fi

  # The scratch root. SigLevel Never: it only resolves; the real transaction checks signatures.
  # The options that change what pacman resolves or how it downloads come from the system's.
  dbpath=$(pacman-conf --config "$ac/pacman.conf.old" DBPath 2>/dev/null)
  dbpath=${dbpath:-/var/lib/pacman/}
  [ -d "${dbpath%/}/local" ] || refuse "cannot find pacman's local database in ${dbpath%/}/local."
  ln -s "${dbpath%/}/local" "$ac/db/local" || refuse "cannot write in $TMP."
  {
    printf '[options]\nSigLevel = Never\nLogFile = %s/pacman.log\nCacheDir = %s/cache/\n' \
      "$ac" "$ac"
    for o in Architecture IgnorePkg IgnoreGroup XferCommand; do
      pacman-conf --config "$ac/pacman.conf.old" "$o" 2>/dev/null | sed "s|^|$o = |"
    done
    # Boolean directives whose values are the directives themselves (DisableSandbox covers both
    # DisableSandboxFilesystem and DisableSandboxSyscalls in pacman 7.1; none before pacman 7).
    # DownloadUser is omitted so pacman does not drop to a user that cannot enter $TMP (0700).
    for o in DisableDownloadTimeout DisableSandbox; do
      pacman-conf --config "$ac/pacman.conf.old" "$o" 2>/dev/null
    done
    printf '%s\n' "$want" | while read -r r; do
      printf '[%s]\n' "$r"
      u=$(pacman-conf --config "$ac/pacman.conf.new" -r "$r" Usage 2>/dev/null | paste -sd' ' -)
      [ -z "$u" ] || printf 'Usage = %s\n' "$u"
      pacman-conf --config "$ac/pacman.conf.new" -r "$r" Server 2>/dev/null | sed 's|^|Server = |'
    done
  } >"$ac/scratch.conf" || refuse "cannot write in $TMP."
  # pacman refreshes databases as root only. The fresh ones are then the user's, so that the
  # temporary directory goes as a whole.
  $SUDO pacman --config "$ac/scratch.conf" --dbpath "$ac/db" -Sy </dev/null >"$ac/sync.log" 2>&1
  sy=$?
  $SUDO chown -R "$(id -u):$(id -g)" "$ac/db/sync" 2>/dev/null || :
  [ "$sy" = 0 ] ||
    refuse "pacman could not read the repositories (in the scratch root): $(tail -n 3 "$ac/sync.log" | paste -sd' ' -)"

  # The transaction the install runs: the full upgrade and the metapackage.
  why='' ahead=0
  if ! arch_pm -Sup --print-format 'pf-plan %n %v' plasma-fusion-full >"$ac/plan" 2>&1; then
    for d in $(sed -n -e "s/.*unable to satisfy dependency '\([^']*\)'.*/\1/p" \
      -e "s/.*breaks dependency '\([^']*\)'.*/\1/p" "$ac/plan" | sort -u); do
      arch_dep_split "$d"
      have=$(arch_si_field Version "$AV_NAME" | head -n 1)
      case $AV_OP in
        '<' | '<=')
          if [ -n "$have" ] && ! arch_ver_holds "$have" "$AV_OP" "$AV_BOUND"; then
            why="$why${why:+; }$AV_NAME $have, a Plasma series ahead of the set (it needs $d)" ahead=1
            continue
          fi ;;
      esac
      why="$why${why:+; }the set needs $d, which the repositories do not offer${have:+ (they have $AV_NAME $have)}"
    done
    [ -n "$why" ] ||
      why="pacman: $(grep -E '^(error|::)' "$ac/plan" | tail -n 3 | paste -sd' ' -)"
    arch_misfit "$why" "$ahead"
  fi
  # The members the metapackage holds by a versioned conflict, at the version the transaction
  # leaves them: the printed upgrade, else the installed one. One not installed stays out.
  for c in $(arch_si_field 'Conflicts With' plasma-fusion-full); do
    arch_dep_split "$c"
    have=$(awk -v n="$AV_NAME" '$1 == "pf-plan" && $2 == n { print $3; exit }' "$ac/plan")
    [ -n "$have" ] ||
      have=$(arch_pm -Q "$AV_NAME" 2>/dev/null | awk -v n="$AV_NAME" '$1 == n { print $2 }')
    [ -n "$have" ] || continue
    [ -z "$AV_OP" ] || arch_ver_holds "$have" "$AV_OP" "$AV_BOUND" || continue
    case $AV_OP in
      '>=' | '>') why="$why${why:+; }$AV_NAME $have, a Plasma series ahead of the set (it holds $AV_NAME below $AV_BOUND)" ahead=1 ;;
      *) why="$why${why:+; }$AV_NAME $have, which the set conflicts with ($c)" ;;
    esac
  done
  [ -z "$why" ] || arch_misfit "$why" "$ahead"
  say "the check passed: pacman can install the full profile with this system's next upgrade"
}
# WHY AHEAD: refuse --full for what would not fit after pacman -Syu; AHEAD is 1 where Arch's
# Plasma is a series ahead of the set, and the only way is the set for that series.
arch_misfit() {
  if [ "$2" = 1 ]; then
    refuse "the full profile does not fit this system's Plasma after pacman -Syu: $1. Arch's Plasma is a series ahead of the full profile's set: wait for its release for that series, then run this again."
  fi
  refuse "the full profile does not fit this system after pacman -Syu: $1."
}

# --full's changes on Arch, after arch_full_check, in the design's order: the restore record, the
# key, a backup of pacman.conf and the section, then one pacman -Syu --noconfirm transaction, which
# takes pacman's defaults: yes to replacing stock packages, no to removing a conflicting one, so an
# unexpected conflict stops it with no package changed. A failure says what the installer added
# (an interrupted earlier run's share too) and how to take it off; the record (for the way back,
# C2) stays, complete=1 only once installed.
arch_full_swap() {
  ac=$TMP/arch conf=$(arch_conf) rdir=$TEST_ROOT/var/lib/plasma-fusion rf=$(full_restore_file)
  undo='' arch_backup_missing=0
  s_now=$(sha256sum <"$conf" 2>/dev/null)
  s_old=$(sha256sum <"$ac/pacman.conf.old" 2>/dev/null)
  [ -n "$s_now" ] && [ "$s_now" = "$s_old" ] ||
    refuse "$conf changed while it was checked; run this again."
  stock=$(LC_ALL=C pacman -Q kwin 2>/dev/null | awk '$1 == "kwin" { print $2 }')
  say "recording the stock KWin (${stock:-none}) and what --full adds, for the way back"
  { $SUDO mkdir -p "$rdir" &&
    {
      printf '%s\n' \
        "# Plasma Fusion full profile on Arch: the system before install.sh --full (complete=1: it installed)" \
        system=arch "kwin=$stock" "key=$ARCH_KEY_REC" "section=$ARCH_SECTION_REC"
      if [ "$ARCH_SECTION_STATE" = present ]; then
        printf 'pacman_conf_backup=%s\n' "$ARCH_FIRST_BACKUP"
      fi
    } | $SUDO tee "$rf" >/dev/null; } ||
    die "could not write the restore record $rf; nothing else was changed."
  # The undo commands take off what the installer added, an interrupted run's share included.
  if [ "$ARCH_SECTION_STATE" = present ] && [ "$ARCH_SECTION_REC" = added ]; then
    if [ -n "$ARCH_FIRST_BACKUP" ]; then
      undo="  sudo cp $ARCH_FIRST_BACKUP $conf"
    else
      arch_backup_missing=1
    fi
  fi
  if [ "$ARCH_KEY_STATE" = present ] && [ "$ARCH_KEY_REC" = added ]; then
    undo="${undo:+$undo
}  sudo pacman-key --delete $ARCH_KEY_FP"
  fi
  if [ "$ARCH_KEY_STATE" = added ]; then
    $SUDO pacman-key --add - <"$ac/key.asc" >&2 ||
      arch_full_undo "pacman-key could not add the full profile's repository key; pacman.conf and the packages are unchanged."
    undo="${undo:+$undo
}  sudo pacman-key --delete $ARCH_KEY_FP"
  fi
  # Again where pacman had it: a run that stopped after --add left it unsigned.
  $SUDO pacman-key --lsign-key "$ARCH_KEY_FP" >&2 ||
    arch_full_undo "pacman-key could not sign the repository key $ARCH_KEY_FP; pacman.conf and the packages are unchanged."
  if [ "$ARCH_SECTION_STATE" = added ]; then
    s_now=$(sha256sum <"$conf" 2>/dev/null)
    [ -n "$s_now" ] && [ "$s_now" = "$s_old" ] ||
      arch_full_undo "$conf changed while the repository key was added; $conf and the packages are unchanged. Run this again."
    backup=$($SUDO mktemp "$rdir/pacman.conf.XXXXXX") && $SUDO cp -- "$conf" "$backup" ||
      arch_full_undo "could not back up $conf in $rdir; it is unchanged."
    printf 'pacman_conf_backup=%s\n' "$backup" | $SUDO tee -a "$rf" >/dev/null ||
      arch_full_undo "could not add the backup's path to the record $rf; $conf is unchanged."
    undo="  sudo cp $backup $conf${undo:+
$undo}"
    $SUDO cp -- "$ac/pacman.conf.new" "$conf" ||
      arch_full_undo "could not write the full profile's section into $conf."
    say "added [$FULL_ARCH_SECTION] to $conf, as its first repository (the old file: $backup)"
  fi
  before=$(LC_ALL=C pacman -Q 2>/dev/null)
  say "pacman -Syu --noconfirm plasma-fusion-full: one transaction replaces the stock KWin and the seven packages, and upgrades the rest of the system"
  if ! $SUDO pacman -Syu --noconfirm plasma-fusion-full </dev/null; then
    [ "$(LC_ALL=C pacman -Q 2>/dev/null)" != "$before" ] ||
      arch_full_undo "pacman did not install the full profile, and no package changed (pacman says why above)."
    die "pacman stopped partway and packages changed (/var/log/pacman.log says which). Fix what pacman says, then run: sudo pacman -Syu plasma-fusion-full. The record $rf stays."
  fi
  bad=
  if [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null)" != kwin-fusion ]; then
    bad="kwin is $(LC_ALL=C pacman -Q kwin 2>/dev/null), not kwin-fusion"
  elif [ -z "$(arch_fork_upstream)" ]; then
    bad="kwin-fusion is $(LC_ALL=C pacman -Q kwin 2>/dev/null), not a full-set build"
  fi
  for p in $PKGS; do
    rel=$(LC_ALL=C pacman -Q "$p" 2>/dev/null |
      awk -v n="$p" '$1 == n { v = $2; sub(/.*-/, "", v); sub(/\..*/, "", v); print v }')
    case $rel in
      '' | *[!0-9]*) bad="$bad${bad:+; }$p is not installed" ;;
      *) [ "$rel" -ge 101 ] || bad="$bad${bad:+; }$p is not a full build (pkgrel $rel)" ;;
    esac
  done
  [ -e "$TEST_ROOT/usr/share/plasma-fusion/full-profile" ] ||
    bad="$bad${bad:+; }the package's record /usr/share/plasma-fusion/full-profile is missing"
  [ -z "$bad" ] ||
    die "pacman installed plasma-fusion-full, but this is not the full profile: $bad. The record $rf stays incomplete."
  echo complete=1 | $SUDO tee -a "$rf" >/dev/null ||
    die "the full profile is installed, but the record $rf could not be marked complete=1."
  say "$FULL_ARCH_WARNING"
  say "This installer has no way back to stock KWin on Arch yet: it arrives before the public Arch release of the full profile."
}
# WHY: stop, with the commands that take off what --full added (arch_full_swap's undo).
arch_full_undo() {
  say "$1"
  if [ -n "$undo" ]; then
    say "To take off what --full added (or fix the cause and run --full again):"
    printf '%s\n' "$undo" >&2
  fi
  if [ "${arch_backup_missing:-0}" = 1 ]; then
    say "Note: the earlier run's backup of $(arch_conf) is missing; remove [$FULL_ARCH_SECTION] from $(arch_conf) by hand to undo it."
  fi
  die "The record $(full_restore_file) stays, without complete=1."
}
# update on a full Arch machine: the system's own pacman -Syu, through the full profile's
# repository, which moves the set with the system. It keeps pacman's questions (no --noconfirm):
# the one that offers to remove plasma-fusion-full is the user's to answer, and the warning says
# how. They are asked on the terminal wherever there is one, with --yes too; without one pacman
# reads no answer, which it takes for no, and stops before it changes anything.
arch_full_update() {
  upd_in=/dev/null
  # In a subshell: on dash a failed redirection of a special builtin would end the script.
  if (: </dev/tty) 2>/dev/null; then upd_in=/dev/tty; fi
  upd_rc=0
  $SUDO pacman -Syu <"$upd_in" || upd_rc=$?
  say "$FULL_ARCH_WARNING"
  [ "$upd_rc" = 0 ] ||
    die "pacman -Syu stopped (exit $upd_rc), so the per-user update did not run: once pacman -Syu completes, run plasma-fusion update in your Plasma session."
}

# ---------- detection ----------

detect_lane() {
  osr=$TEST_ROOT/etc/os-release
  [ -r "$osr" ] || osr=$TEST_ROOT/usr/lib/os-release
  [ -r "$osr" ] || refuse "cannot read os-release; unsupported system."
  # Read the keys in a subshell: os-release's variables never enter this script's scope.
  eval "$(
    # shellcheck disable=SC1090
    . "$osr"
    for k in ID ID_LIKE VERSION_ID VERSION_CODENAME UBUNTU_CODENAME VARIANT_ID PRETTY_NAME; do
      eval "v=\${$k:-}"
      printf "OS_%s='%s'\n" "$k" "$(printf '%s' "$v" | sed "s/'/'\\\\''/g")"
    done
  )"
  family=" $OS_ID $OS_ID_LIKE "
  SERIES=${OS_UBUNTU_CODENAME:-$OS_VERSION_CODENAME}
  LANE='' DEB_TAG=''
  if [ "$OS_ID" = nixos ]; then
    LANE=nix
  elif case $family in *" fedora "*) true ;; *) false ;; esac; then
    if [ -e "$TEST_ROOT/run/ostree-booted" ]; then
      LANE=atomic
    else
      FEDORA=$(rpm -E %fedora 2>/dev/null || true)
      case $FEDORA in '' | *[!0-9]*) refuse "$OS_PRETTY_NAME: only Fedora itself has a Plasma Fusion repository (Copr)." ;; esac
      # A full-profile system must always be able to get back, also from a Fedora release this
      # release's stamp does not carry (an upgraded system, a newer installer that dropped the
      # old series): the stock refusal gates installs and updates, not the recovery paths.
      in_list "$FEDORA" "$PF_COPR_FEDORA" ||
        { case $MODE in full-restore | uninstall) ;; *)
          refuse "Fedora $FEDORA has no Plasma Fusion build (the Copr repository builds Fedora $PF_COPR_FEDORA)." ;; esac }
      LANE=copr
    fi
  elif [ "$OS_ID" = steamos ]; then
    refuse "SteamOS has a read-only system image; Plasma Fusion cannot be installed on it."
  elif case $family in *" arch "*) true ;; *) false ;; esac; then
    LANE=aur
  elif [ "$OS_ID" = neon ]; then
    LANE=deb DEB_TAG=neon
  elif [ "$OS_ID" = ubuntu ] && in_list "$SERIES" "$PF_PPA_SERIES"; then
    LANE=ppa
  elif [ "$OS_ID" = debian ] && case " $OS_VERSION_CODENAME " in " forky " | " sid " | "  ") true ;; *) false ;; esac; then
    LANE=deb DEB_TAG=testing
  elif case $family in *" debian "* | *" ubuntu "*) true ;; *) false ;; esac; then
    LANE=deb DEB_TAG=
  else
    refuse "unrecognised system ($OS_PRETTY_NAME, ID=$OS_ID); see docs/parts/installer.md for the supported ones."
  fi
}

# The version of the KWin that runs this session (D-Bus; no Plasma program is started).
running_kwin() {
  has busctl || return 0
  busctl --user call org.kde.KWin /KWin org.kde.KWin supportInformation 2>/dev/null |
    grep -o 'KWin version: [0-9][0-9.]*' | head -n 1 | sed 's/KWin version: //'
}

check_plasma() {
  PLASMA=$(pkg_version plasma-workspace)
  KWIN=$(pkg_version kwin)
  [ -n "$KWIN" ] || KWIN=$(pkg_version kwin-wayland)
  if [ -z "$PLASMA" ]; then
    case $LANE in
      copr) refuse "Plasma is not installed. This installer does not install Plasma: sudo dnf install @kde-desktop-environment, log in to Plasma, then run it again." ;;
      aur) refuse "Plasma is not installed. This installer does not install Plasma: sudo pacman -S plasma-meta, log in to Plasma, then run it again." ;;
      nix) refuse "Plasma is not in this NixOS system (services.desktopManager.plasma6.enable = true)." ;;
      *) refuse "Plasma is not installed. This installer does not install Plasma." ;;
    esac
  fi
  ver_ge "$PLASMA" 6.7 || {
    case $LANE in
      copr) refuse "Plasma $PLASMA is too old (6.7 or later is needed): sudo dnf upgrade --refresh, reboot, then run this again." ;;
      nix) refuse "Plasma $PLASMA is too old (6.7 or later): NixOS 26.11 or nixos-unstable has it." ;;
      ppa | deb) refuse "Plasma $PLASMA is too old (6.7 or later is needed); Kubuntu 26.10 and Debian testing have 6.7." ;;
      *) refuse "Plasma $PLASMA is too old (6.7 or later is needed)." ;;
    esac
  }
  s=$(series_of "$PLASMA")
  in_list "$s" "$PF_PLASMA_SERIES" ||
    refuse "Plasma $PLASMA is newer than Plasma Fusion $PF_VERSION was tested with (Plasma $PF_PLASMA_SERIES). A release tested with Plasma $s will follow."
}

check_session() {
  [ "$PACKAGE_ONLY" = 1 ] && return 0
  case "${XDG_CURRENT_DESKTOP:-}" in *KDE*) : ;; *)
    refuse "run this in a terminal inside your Plasma session (or use --package-only and run 'plasma-fusion setup' there later)." ;;
  esac
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] ||
    refuse "no session bus: run this in a terminal inside your Plasma session (or use --package-only)."
  [ "${XDG_SESSION_TYPE:-}" = wayland ] || warn "this is not a Wayland session; Plasma Fusion is tested on Wayland."
  running=$(running_kwin)
  installed_kwin=$KWIN
  if [ "$LANE" = aur ] && kwin_is_fork; then
    up=$(arch_fork_upstream)
    [ -z "$up" ] || installed_kwin=$up
  fi
  if [ -n "$running" ] && [ -n "$installed_kwin" ] && [ "$running" != "$installed_kwin" ]; then
    refuse "Plasma was updated since you logged in (KWin $running runs, $installed_kwin is installed): log out and in, then run this again."
  fi
}

# ---------- release files ----------

# Fetch and verify SHA256SUMS into $TMP (once).
fetch_sums() {
  [ -s "$TMP/SHA256SUMS" ] && return 0
  curl -fsSL "$RELEASE_BASE/SHA256SUMS" -o "$TMP/SHA256SUMS" || die "could not fetch SHA256SUMS of Plasma Fusion $PF_VERSION."
  if [ "$INSECURE" = 1 ]; then
    warn "--insecure-no-sig: the release signature is not checked (HTTPS and SHA256 only)."
    return 0
  fi
  has gpg || die "gpg is needed to check the release signature: install gnupg (or, not recommended, use --insecure-no-sig)."
  curl -fsSL "$RELEASE_BASE/SHA256SUMS.asc" -o "$TMP/SHA256SUMS.asc" ||
    die "SHA256SUMS.asc is missing: every Plasma Fusion release is signed, so the download may have been tampered with. Nothing was installed."
  mkdir -p "$TMP/gnupg" && chmod 700 "$TMP/gnupg"
  printf '%s\n' "$KEY_ASC" | GNUPGHOME=$TMP/gnupg gpg --batch --import >/dev/null 2>&1 || die "could not import the pinned release key."
  # VALIDSIG's last field is the primary key's fingerprint, the first the signing (sub)key's: a
  # signature by any subkey of the pinned key counts, nothing else does.
  GNUPGHOME=$TMP/gnupg gpg --batch --status-fd 1 --verify "$TMP/SHA256SUMS.asc" "$TMP/SHA256SUMS" 2>/dev/null |
    awk -v fp="$KEY_FP" '$1 == "[GNUPG:]" && $2 == "VALIDSIG" && $NF == fp { ok = 1 } END { exit !ok }' ||
    die "SHA256SUMS is not signed by the Plasma Fusion release key $KEY_FP; refusing to install."
  say "release checksums: signature verified (key $KEY_FP)"
}
# Download one release file named in SHA256SUMS and check it; prints its path.
fetch_asset() {
  line=$(awk -v n="$1" '$2 == n || $2 == "*" n' "$TMP/SHA256SUMS")
  [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ] || die "$1 is not in the release's SHA256SUMS."
  # GitHub renames release files on upload: a character other than a letter, digit, '-', '_' or '.'
  # becomes '.' (the '~' of the Debian versions), so the file may sit there under that name.
  gh_name=$(printf '%s\n' "$1" | sed 's/[^A-Za-z0-9._-]/./g')
  curl -fsSL "$RELEASE_BASE/$1" -o "$TMP/$1" 2>/dev/null ||
    { [ "$gh_name" != "$1" ] && curl -fsSL "$RELEASE_BASE/$gh_name" -o "$TMP/$1"; } ||
    die "download of $1 failed."
  (cd "$TMP" && printf '%s\n' "$line" | sha256sum -c - >/dev/null 2>&1) || die "checksum mismatch on $1; refusing to install."
  printf '%s\n' "$TMP/$1"
}
# The .deb set for this system: a target build when the release has one, else the shared part.
deb_assets() {
  fetch_sums
  names=$(awk '{print $2}' "$TMP/SHA256SUMS" | sed 's/^\*//')
  # The version inside the patterns below, its dots and plus signs taken literally.
  vre=$(printf '%s' "$PF_VERSION" | sed 's/[.+]/\\&/g')
  DEBS='' DEB_PARTIAL=0
  if [ -n "$DEB_TAG" ] && in_list "$DEB_TAG" "$PF_DEB_TARGETS"; then
    for p in $PKGS; do
      n=$(printf '%s\n' "$names" | grep -E "^${p}_${vre}-[0-9]+~${DEB_TAG}[0-9]+_(all|amd64)\.deb\$" || true)
      [ "$(printf '%s\n' "$n" | grep -c .)" = 1 ] || die "the release has no single $p package for $DEB_TAG."
      DEBS="$DEBS $n"
    done
  else
    n=$(printf '%s\n' "$names" | grep -E "^plasma-fusion_${vre}-[0-9]+_all\.deb\$" || true)
    [ "$(printf '%s\n' "$n" | grep -c .)" = 1 ] || die "the release has no shared plasma-fusion package."
    DEBS=" $n" DEB_PARTIAL=1
  fi
}

# ---------- plan and channels ----------

# The plan's line for a KWin set whose upstream version changes: the full profile's pin replacing
# Fedora's KWin is a downgrade while Fedora's is newer, and the plan names it before the
# transaction (#198); --full-restore's is the same line the other way. Both EVRs have to be known -
# the pin from the stamp, the installed KWin from rpm, the restore's target from the record - and
# the upstream versions have to differ: 6.8.2-3.fc44 and 6.8.2-3.fc44.pf5 are the same version, and
# the swap is only a rebuild.
kwin_note() { # NEW_EVR OLD_EVR "NEW_NAME" "OLD_NAME"
  [ -n "$1" ] && [ -n "$2" ] || return 0
  note_new=$(upstream_of "$1") note_old=$(upstream_of "$2")
  [ "$note_new" != "$note_old" ] || return 0
  note_dir='a newer upstream version'
  ver_ge "$note_new" "$note_old" || note_dir='an older upstream version'
  echo "  note: $3 $1 replaces $4 $2 ($note_dir)."
}

# For update: the packages of PKGS installed now (HAVE_PKGS) and those a newer release added
# (NEW_PKGS). dnf refuses to upgrade a package that is not installed, and apt's --only-upgrade skips
# it, so the new ones are installed apart.
split_installed() {
  HAVE_PKGS='' NEW_PKGS=''
  for p in $PKGS; do
    if [ -n "$(pf_installed "$p")" ]; then HAVE_PKGS="$HAVE_PKGS $p"
    else NEW_PKGS="$NEW_PKGS $p"; fi
  done
  HAVE_PKGS=${HAVE_PKGS# } NEW_PKGS=${NEW_PKGS# }
}

plan() {
  [ "$MODE" != update ] || split_installed
  case $LANE in
    copr)
      if [ "$FULL" = 1 ]; then
        echo "  sudo tee /var/lib/plasma-fusion/full-restore.txt   (records the stock KWin for --full-restore)"
        echo "  sudo dnf -y copr enable $FULL_REPO fedora-$FEDORA-x86_64"
        echo "  sudo dnf -y install plasma-fusion-full   (the seven packages + the pinned kwin, kwin-common, kwin-libs; replaces the stock KWin)"
        echo "  sudo dnf -y versionlock add $FULL_KWIN_PKGS   (the pin: the set moves together or not at all)"
        kwin_note "$PF_FULL_PIN" "$(pkg_evr kwin)" "the full profile's KWin" "Fedora's"
        echo "  note: the fork takes KWin security fixes on its weekly cadence, which can lag Fedora by days (ADR 0001)."
      elif [ "$MODE" = update ] && full_meta_installed; then
        echo "  sudo dnf -y versionlock delete $FULL_KWIN_PKGS   (the pin goes first: it would hold KWin at the old fork)"
        echo "  sudo dnf -y upgrade --refresh $HAVE_PKGS plasma-fusion-full   (the metapackage pulls the new pin)"
        echo "  sudo dnf -y versionlock add $FULL_KWIN_PKGS   (the pin again, at the new fork)"
      elif [ "$MODE" = update ]; then
        echo "  sudo dnf -y upgrade --refresh $HAVE_PKGS"
        [ -z "$NEW_PKGS" ] || echo "  sudo dnf -y install $NEW_PKGS   (new in this release)"
      elif [ -n "$DEV_DNF_REPO" ]; then
        echo "  sudo tee /etc/yum.repos.d/plasma-fusion-test.repo   (test repository $DEV_DNF_REPO)"
        echo "  sudo dnf -y install $PKGS"
      else
        echo "  sudo dnf -y copr enable $REPO fedora-$FEDORA-x86_64"
        echo "  sudo dnf -y install $PKGS"
      fi ;;
    aur)
      if [ "$FULL" = 1 ]; then
        echo "  sudo pacman -Sy, then pacman -Sup plasma-fusion-full, in a scratch root in a temporary directory   (the check, once you agree: it stops with nothing changed where the full profile does not fit this system)"
        echo "  sudo tee /var/lib/plasma-fusion/full-restore.txt   (records the stock KWin and what --full adds, for the way back)"
        echo "  sudo pacman-key --add -; sudo pacman-key --lsign-key $ARCH_KEY_FP   (the repository's key, checked against that fingerprint; added only if pacman lacks it)"
        echo "  sudo cp /etc/pacman.conf /var/lib/plasma-fusion/pacman.conf.XXXXXX   (a backup), then [$FULL_ARCH_SECTION] with Server = $FULL_ARCH_SERVER before the first repository in /etc/pacman.conf   (if it is not there)"
        echo "  sudo pacman -Syu --noconfirm plasma-fusion-full   (one transaction: kwin-fusion replaces kwin, the seven become the full builds, and the rest of the system is upgraded)"
        echo "  note: $FULL_ARCH_WARNING"
        echo "  note: this installer has no way back to stock KWin on Arch yet; it arrives before the public Arch release of the full profile."
      elif [ "$ARCH_FULL_UPDATE" = 1 ]; then
        echo "  sudo pacman -Syu   (the full profile's repository moves the set with the whole system; pacman asks its own questions)"
        echo "  note: $FULL_ARCH_WARNING"
      elif [ -n "$DEV_AUR_SRC" ]; then echo "  (cd $DEV_AUR_SRC && makepkg -si)   (test PKGBUILD)"
      elif has yay; then echo "  yay -S --needed $PKGS"
      elif has paru; then echo "  paru -S --needed $PKGS"
      fi ;;
    ppa)
      if [ "$MODE" = update ]; then
        echo "  sudo apt-get update"
        echo "  sudo apt-get install -y --only-upgrade $HAVE_PKGS"
        [ -z "$NEW_PKGS" ] || echo "  sudo apt-get install -y $NEW_PKGS   (new in this release)"
      else
        if [ -n "$DEV_APT_REPO" ]; then echo "  sudo tee /etc/apt/sources.list.d/plasma-fusion-test.list   (test repository)"
        else echo "  sudo add-apt-repository -y ppa:$REPO"; fi
        echo "  sudo apt-get update"
        echo "  sudo apt-get install -y $PKGS"
      fi ;;
    deb)
      echo "  download from $RELEASE_BASE:$DEBS (checked against the signed SHA256SUMS)"
      echo "  sudo apt-get install -y <those files>" ;;
  esac
  if [ "$PACKAGE_ONLY" = 1 ]; then
    echo "  then, as each user in their Plasma session: plasma-fusion setup"
  elif [ "$FULL" = 1 ] && [ -n "$installed" ]; then
    echo "  plasma-fusion update   (only if the full profile brings newer packages, or another KWin version for the login check to record; your setup otherwise stays)"
  else
    echo "  plasma-fusion $SETUP_CMD$SETUP_FLAGS   (as you, in this session; it backs up first)"
  fi
}

# apt's own dry run of the package step (ARGS: what apt-get install gets). On a system behind the
# packages of this release, apt would upgrade part of Plasma with them (they need a newer KWin, and
# with it libplasma) and keep the rest: on KDE neon still at Plasma 6.7.5, libplasma6 6.8.0 replaced
# libPlasmaQuick.so.7 under plasmashell 6.7.5, which then did not start (2026-10-18). The system's
# own update brings all of Plasma at once; until then nothing is installed. A dry run that fails
# stops the installer too: its answer would be unknown.
plasma_behind() {
  LC_ALL=C apt-get -s install -y "$@" >"$TMP/apt-dry-run" 2>"$TMP/apt-dry-run.err" ||
    die "apt's dry run of the install failed, so nothing was installed: $(tail -n 3 "$TMP/apt-dry-run.err" | tr '\n' ' ')"
  BEHIND=$(awk '$1 == "Inst" && substr($3, 1, 1) == "[" &&
    $2 ~ /^(kwin|kwin-[a-z0-9-]+|libkwin[a-z0-9-]*|libplasma[a-z0-9-]*|kf6-plasma-framework|plasma-workspace|plasma-desktop)(:[a-z0-9]+)?$/ {
      gsub(/[][]/, "", $3); gsub(/[()]/, "", $4); printf "%s%s %s -> %s", sep, $2, $3, $4; sep = ", " }' "$TMP/apt-dry-run")
  [ -n "$BEHIND" ]
}

# The release's .deb files, downloaded into the temporary directory and checked against the signed
# SHA256SUMS before the plan, so that --dry-run checks them too: no downgrade, and apt's dry run of
# their install (plasma_behind).
deb_fetch() {
  DEB_FILES=
  for n in $DEBS; do
    f=$(fetch_asset "$n") || exit 1
    DEB_FILES="$DEB_FILES $f"
  done
  # No downgrade: the shared package must be newer than or equal to the installed one.
  have=$(pf_installed plasma-fusion)
  new=$(dpkg-deb -f "$TMP/$(printf '%s\n' $DEBS | head -n 1)" Version)
  if [ -n "$have" ] && dpkg --compare-versions "$new" lt "$have"; then
    refuse "Plasma Fusion $have is installed, newer than this release's $new."
  fi
  # shellcheck disable=SC2086 # package lists split on purpose
  ! plasma_behind $DEB_FILES || behind_stop "Nothing was changed."
}
behind_stop() { # WHAT_STAYS
  printf '[plasma-fusion] %s
' "Installing Plasma Fusion would also upgrade part of Plasma ($BEHIND): this system is behind this release's packages, and Plasma would be left half updated. Update the system first (KDE neon: sudo pkcon update, or Discover; Debian and Ubuntu: sudo apt full-upgrade), log out and in, then run this again." >&2
  say "$1"
  exit 3
}

install_packages() {
  case $LANE in
    copr)
      if [ -n "$DEV_DNF_REPO" ]; then
        printf '[plasma-fusion-test]\nname=Plasma Fusion test repository\nbaseurl=%s\ngpgcheck=0\nenabled=1\n' "$DEV_DNF_REPO" |
          $SUDO tee /etc/yum.repos.d/plasma-fusion-test.repo >/dev/null
      else
        has dnf && dnf copr --help >/dev/null 2>&1 || $SUDO dnf -y install dnf5-plugins || $SUDO dnf -y install dnf-plugins-core
        $SUDO dnf -y copr enable "$REPO" "fedora-$FEDORA-x86_64" || die "could not enable the Copr repository."
      fi
      # shellcheck disable=SC2086
      $SUDO dnf -y install $PKGS || die "dnf could not install Plasma Fusion." ;;
    aur)
      if [ -n "$DEV_AUR_SRC" ]; then
        (cd "$DEV_AUR_SRC" && makepkg -si --noconfirm) || die "makepkg failed."
      else
        # The helper asks its own questions (PKGBUILD review, sudo) on the terminal; --yes answers them.
        if [ "$YES" = 1 ]; then noconfirm=--noconfirm input=/dev/null; else noconfirm='' input=/dev/tty; fi
        if has yay; then
          # shellcheck disable=SC2086
          yay -S --needed $noconfirm $PKGS <"$input" || die "yay could not build Plasma Fusion."
        elif has paru; then
          # shellcheck disable=SC2086
          paru -S --needed $noconfirm $PKGS <"$input" || die "paru could not build Plasma Fusion."
        fi
      fi ;;
    ppa)
      if [ -n "$DEV_APT_REPO" ]; then
        printf '%s\n' "$DEV_APT_REPO" | $SUDO tee /etc/apt/sources.list.d/plasma-fusion-test.list >/dev/null
      else
        has add-apt-repository || die "add-apt-repository is missing: sudo apt-get install software-properties-common, then run this again."
        $SUDO add-apt-repository -y "ppa:$REPO" || die "could not add the PPA."
      fi
      apt_update || die "apt-get update failed."
      # shellcheck disable=SC2086
      ! plasma_behind $PKGS || behind_stop "The PPA stays added; nothing was installed."
      # shellcheck disable=SC2086
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $PKGS -o "$APT_LOCK" || die "apt could not install Plasma Fusion." ;;
    deb)
      # Downloaded and checked before the plan (deb_fetch).
      # shellcheck disable=SC2086
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $DEB_FILES -o "$APT_LOCK" || die "apt could not install the packages."
      [ "$DEB_PARTIAL" = 0 ] ||
        warn "this system has no build of the compiled parts (the window decoration, settings page, tablet gestures, Quick Look, copy text's selection and widget style); the themes, widgets and tools are installed." ;;
  esac
}

print_nix() {
  cat >&2 <<EOF
[plasma-fusion] NixOS: add Plasma Fusion to your system configuration (this installer never edits
it). With flakes, in flake.nix:

  inputs.plasma-fusion.url = "github:$REPO/v$PF_VERSION";
  inputs.plasma-fusion.inputs.nixpkgs.follows = "nixpkgs";
  # in nixosConfigurations.<host>.modules:
  plasma-fusion.nixosModules.default
  { programs.plasma-fusion.enable = true; }

Without flakes, as /etc/nixos/plasma-fusion.nix imported from configuration.nix:

  { ... }:
  let src = builtins.fetchGit { url = "https://github.com/$REPO"; ref = "refs/tags/v$PF_VERSION"; };
  in { imports = [ (src + "/packaging/nix/module.nix") ]; programs.plasma-fusion = { enable = true; inherit src; }; }

Then: sudo nixos-rebuild switch, and in your Plasma session: plasma-fusion setup
EOF
}

print_atomic() {
  cat >&2 <<EOF
[plasma-fusion] Fedora Atomic: layer the packages, reboot, then run this again in your Plasma
session for the setup step:

  sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:archledger:plasma-fusion.repo \\
    https://copr.fedorainfracloud.org/coprs/$REPO/repo/fedora-$(rpm -E %fedora 2>/dev/null)/archledger-plasma-fusion-fedora-$(rpm -E %fedora 2>/dev/null).repo
  rpm-ostree install $PKGS
  systemctl reboot
EOF
}

print_aur_steps() {
  cat >&2 <<EOF
[plasma-fusion] No AUR helper (yay or paru) was found. Build the package yourself:

  sudo pacman -S --needed base-devel git
  gpg --recv-keys $KEY_FP
  git clone https://aur.archlinux.org/plasma-fusion.git && cd plasma-fusion && makepkg -si

Then run this installer again in your Plasma session for the setup step.
EOF
}

# The profile question (#179), before the plan: on a fresh install, on a Fedora release this
# release builds the full profile for. Stock is the default (ADR 0001: the full profile is opt-in).
# Never with --yes (a scripted install stays stock) or without a terminal; it reads the terminal as
# consent() does, so it works under curl | sh. 2 sets FULL, as --full does.
ask_profile() {
  [ "$YES" != 1 ] && [ "$LANE" = copr ] && [ -n "$PF_FULL_FEDORA" ] && in_list "$FEDORA" "$PF_FULL_FEDORA" || return 0
  # In a subshell: on dash a failed redirection of a special builtin would end the script.
  (: <"$ASK_TTY") 2>/dev/null || return 0
  say "Two ways to install on Fedora $FEDORA:"
  echo "  1) Stock (default): Plasma Fusion on Fedora's own KWin." >&2
  echo "  2) Full: also replaces KWin with Plasma Fusion's maintained fork, for dynamic tiling." >&2
  echo "     KWin is locked at the fork's version, and its security fixes can lag Fedora's by days." >&2
  echo "     Undo it later with --full-restore." >&2
  printf '[plasma-fusion] Which one? [1/2] (Enter: 1) ' >&2
  read -r answer <"$ASK_TTY" || answer=
  case $answer in
    2) FULL=1 ;;
    '' | 1) : ;;
    *) say "'$answer' is not 1 or 2: the stock profile." ;;
  esac
}

consent() {
  [ "$YES" = 1 ] && return 0
  # In a subshell: on dash a failed redirection of a special builtin would end the script.
  if ! (: </dev/tty) 2>/dev/null; then
    die "no terminal to ask in: run it again with --yes to go ahead with the plan above."
  fi
  printf '[plasma-fusion] Go ahead? [y/N] ' >&2
  read -r answer </dev/tty || answer=
  case $answer in y | Y | yes | Yes) : ;; *) say "Declined; nothing was changed."; exit 4 ;; esac
}

# The system-wide looks applied by the package's root tools, which an uninstall undoes before the
# packages (and the tools, the Global Theme and the wallpaper the greeter would point at) are gone:
# the login screen and the boot splash (plymouth-install.sh copies its theme into Plymouth's
# themes). greeter-apply.sh points plasmalogin.conf's greeter wallpaper at Plasma Fusion's
# backgrounds (in a marked block, or as plain keys when the file had a [Greeter] group already, and
# a later edit by the Login Screen settings drops the mark) and gives the greeter user Plasma
# Fusion's Global Theme: any of the three counts. On SDDM it chooses the Plasma Fusion theme and
# cursors in System Settings' kde_settings.conf (and with a wallpaper variant writes the theme's
# theme.conf.user), and its backup says greeter=sddm; what is chosen now counts, not a backup of a
# run that was undone since. Each greeter is restored on its own (greeter-restore.sh --greeter),
# so the other's later settings stay.
SYS_TOOLS=/usr/share/plasma-fusion/tools/system
greeter_styled() {
  [ -x "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" ] || return 1
  # shellcheck disable=SC2016 # the sh -c script takes the root as $1
  $SUDO sh -c 'grep -qs -e "^# Plasma Fusion: login screen wallpaper" -e "plasma-fusion/backgrounds/" "$1/etc/plasmalogin.conf" && exit 0
    h=$(getent passwd plasmalogin | cut -d: -f6)
    [ -n "$h" ] && grep -qs "^LookAndFeelPackage=org\.plasmafusion\." "$1$h/.config/kdeglobals"' sh "$TEST_ROOT"
}
sddm_backups() {
  # shellcheck disable=SC2016 # the sh -c script takes the root as $1
  $SUDO sh -c 'grep -qsx "greeter=sddm" "$1"/var/lib/plasma-fusion/greeter-backup-*/info' sh "$TEST_ROOT"
}
sddm_styled() {
  [ -x "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" ] && sddm_backups || return 1
  # shellcheck disable=SC2016 # the sh -c script takes the root as $1
  # As SDDM reads the file: everything from a # on is a comment, so it is cut off before matching.
  $SUDO sh -c 'sed "s/#.*//" "$1/etc/sddm.conf.d/kde_settings.conf" 2>/dev/null |
      grep -qxE "[[:space:]]*(Current[[:space:]]*=[[:space:]]*plasmafusion|CursorTheme[[:space:]]*=[[:space:]]*PlasmaFusion-cursors)[[:space:]]*" ||
    [ -e "$1/usr/share/sddm/themes/plasmafusion/theme.conf.user" ]' sh "$TEST_ROOT"
}
# The SDDM configuration files that still choose the Plasma Fusion theme after the restore (read as
# SDDM reads them, comments cut off): a choice greeter-apply.sh did not make, or one made since by
# hand, which the restore keeps. Without the package SDDM shows its own built-in theme (it falls
# back when the chosen one is missing), so the uninstall goes on and says where to change it.
sddm_names_theme() {
  # shellcheck disable=SC2016 # the sh -c script takes the root as $1
  $SUDO sh -c 'for f in "$1"/usr/lib/sddm/sddm.conf.d/* "$1"/etc/sddm.conf.d/* "$1/etc/sddm.conf"; do
      [ -f "$f" ] || continue
      sed "s/#.*//" "$f" | grep -qxE "[[:space:]]*Current[[:space:]]*=[[:space:]]*plasmafusion[[:space:]]*" &&
        printf "%s " "${f#"$1"}"
    done; true' sh "$TEST_ROOT"
}
# plasma-login-manager or SDDM's Qt 6 greeter (the one the Plasma Fusion SDDM theme runs in).
greeter_present() {
  [ -e "$TEST_ROOT/etc/plasmalogin.conf" ] || [ -x "$TEST_ROOT/usr/bin/sddm-greeter-qt6" ] ||
    getent passwd plasmalogin >/dev/null 2>&1
}
splash_installed() {
  [ -x "$TEST_ROOT$SYS_TOOLS/plymouth-uninstall.sh" ] || return 1
  [ ! -d "$TEST_ROOT/usr/share/plymouth/themes/plasma-fusion" ] || return 0
  # The greeter can make the parent private (root:root 0700). Before consent the plan can only
  # name a possible cleanup; after sudo -v, check the actual state without opening permissions.
  if [ "${1:-}" = root ]; then
    splash_state=$($SUDO sh -c 'if [ -d "$1" ]; then echo yes; fi' sh \
      "$TEST_ROOT/var/lib/plasma-fusion/plymouth") || die "cannot check the pending boot splash cleanup."
    [ "$splash_state" = yes ]
  else
    [ -d "$TEST_ROOT/var/lib/plasma-fusion" ]
  fi
}
# The packages the splash installer added (a script or text plugin, Arch's Plymouth) go with the
# splash where no other installed package needs them. plymouth-uninstall.sh's help says when it
# checks that; one from 0.6.0 or before removes them unchecked, so they stay then.
splash_flags() {
  grep -qs "no other installed package needs" "$TEST_ROOT$SYS_TOOLS/plymouth-uninstall.sh" && echo " --remove-plugin"
}

status() {
  echo "system: $OS_PRETTY_NAME (channel: $LANE)"
  if [ "$LANE" = copr ] && { full_meta_installed || kwin_is_fork; }; then
    echo "profile: full (the pinned KWin fork, $(pkg_evr kwin))"
  elif [ "$LANE" = aur ] && { full_meta_installed || kwin_is_fork; }; then
    echo "profile: full (the KWin fork, $(LC_ALL=C pacman -Q kwin 2>/dev/null))"
  else
    echo "profile: stock"
  fi
  echo "Plasma: ${PLASMA:-not installed}${KWIN:+, KWin $KWIN}"
  for p in $PKGS; do
    v=$(pf_installed "$p")
    echo "  $p: ${v:-not installed}"
  done
  if has plasma-fusion; then plasma-fusion status; fi
}

main() {
  MODE=install YES=${PLASMA_FUSION_YES:-0} DRY=${PLASMA_FUSION_DRY_RUN:-0} FULL=0 ARCH_FULL_UPDATE=0
  PACKAGE_ONLY=${PLASMA_FUSION_PACKAGE_ONLY:-0} INSECURE=${PLASMA_FUSION_INSECURE_NO_SIG:-0} SETUP_FLAGS=
  while [ $# -gt 0 ]; do
    case $1 in
      install | update | uninstall | status) MODE=$1 ;;
      --full) FULL=1 ;;
      --full-restore) MODE=full-restore ;;
      --yes | -y) YES=1 ;;
      --dry-run) DRY=1 ;;
      --package-only) PACKAGE_ONLY=1 ;;
      --insecure-no-sig) INSECURE=1 ;;
      --light | --dark | --auto | --no-auto | --keep-layout | --keep-shortcuts) SETUP_FLAGS="$SETUP_FLAGS $1" ;;
      -h | --help) sed -n '5,43p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' >&2 || say "see docs/parts/installer.md"; exit 0 ;;
      *) say "unknown option: $1 (see --help)"; exit 2 ;;
    esac
    shift
  done
  if [ "$FULL" = 1 ] && [ "$MODE" != install ]; then
    say "--full is an install choice (install is the default); --full-restore is its opposite."
    exit 2
  fi

  # An unstamped copy (the repository's) runs only for tests, with the endpoints they give; a
  # release copy takes none of these from the environment.
  DEV_DNF_REPO='' DEV_APT_REPO='' DEV_AUR_SRC='' RELEASE_BASE='' TEST_ROOT='' ASK_TTY=/dev/tty
  case $PF_VERSION in
    @*)
      [ "${PLASMA_FUSION_DEV:-}" = 1 ] || refuse "this copy of the installer is not from a release: use the release URL (docs/parts/installer.md)."
      PF_VERSION=${PLASMA_FUSION_DEV_VERSION:?} PF_PLASMA_SERIES=${PLASMA_FUSION_DEV_SERIES:-6.7}
      PF_COPR_FEDORA=${PLASMA_FUSION_DEV_COPR_FEDORA:-44} PF_PPA_SERIES=${PLASMA_FUSION_DEV_PPA_SERIES:-stonking}
      PF_DEB_TARGETS=${PLASMA_FUSION_DEV_DEB_TARGETS:-neon testing} PF_FULL_FEDORA=${PLASMA_FUSION_DEV_FULL_FEDORA:-}
      PF_FULL_REPO=${PLASMA_FUSION_DEV_FULL_REPO:-archledger/plasma-fusion-full}
      PF_FULL_PIN=${PLASMA_FUSION_DEV_FULL_PIN:-} PF_FULL_ARCH=${PLASMA_FUSION_DEV_FULL_ARCH:-}
      PF_FULL_ARCH_REPO=${PLASMA_FUSION_DEV_FULL_ARCH_REPO:-plasma-fusion-full=https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download}
      DEV_DNF_REPO=${PLASMA_FUSION_DEV_DNF_REPO:-} DEV_APT_REPO=${PLASMA_FUSION_DEV_APT_REPO:-}
      DEV_AUR_SRC=${PLASMA_FUSION_DEV_AUR_SRC:-} RELEASE_BASE=${PLASMA_FUSION_DEV_RELEASE_BASE:-}
      TEST_ROOT=${PLASMA_FUSION_DEV_ROOT:-} ASK_TTY=${PLASMA_FUSION_DEV_TTY:-/dev/tty}
      if [ -n "${PLASMA_FUSION_DEV_KEY:-}" ]; then
        KEY_ASC=$(cat "$PLASMA_FUSION_DEV_KEY") KEY_FP=${PLASMA_FUSION_DEV_KEY_FP:?}
      fi
      if [ -n "${PLASMA_FUSION_DEV_ARCH_KEY:-}" ]; then
        ARCH_KEY_ASC=$(cat "$PLASMA_FUSION_DEV_ARCH_KEY")
        ARCH_KEY_FP=${PLASMA_FUSION_DEV_ARCH_KEY_FP:?}
      fi
      warn "test mode (unstamped installer, PLASMA_FUSION_DEV=1)" ;;
  esac
  RELEASE_BASE=${RELEASE_BASE:-https://github.com/$REPO/releases/download/v$PF_VERSION}
  # The full profile's project, OWNER/NAME only: it is handed to dnf copr and shown in the plan.
  FULL_REPO=$PF_FULL_REPO
  case $FULL_REPO in
    */*/* | /* | */ | *[!a-z0-9._/-]*) refuse "the full profile's Copr project '$FULL_REPO' is not OWNER/NAME." ;;
    */*) : ;;
    *) refuse "the full profile's Copr project '$FULL_REPO' is not OWNER/NAME." ;;
  esac
  # The full profile's Arch repository, SECTION=URL: --full writes the two into pacman.conf, so
  # only a plain section name and an https:// (file:// for the tests) URL of plain characters pass.
  FULL_ARCH_SECTION=${PF_FULL_ARCH_REPO%%=*} FULL_ARCH_SERVER=${PF_FULL_ARCH_REPO#*=} arch_repo_ok=1
  case $PF_FULL_ARCH_REPO in *=*) : ;; *) arch_repo_ok=0 ;; esac
  case $FULL_ARCH_SECTION in '' | [!a-z0-9]* | *[!a-z0-9-]*) arch_repo_ok=0 ;; esac
  case $FULL_ARCH_SERVER in https://?* | file://?*) : ;; *) arch_repo_ok=0 ;; esac
  case $FULL_ARCH_SERVER in *[!A-Za-z0-9._~:/%+-]*) arch_repo_ok=0 ;; esac
  [ "$arch_repo_ok" = 1 ] ||
    refuse "the full profile's Arch repository '$PF_FULL_ARCH_REPO' is not SECTION=URL (a section of a-z, 0-9 and -; an https:// or file:// server)."

  [ "$(id -u)" != 0 ] || refuse "run it as your own user, not as root (or with sudo): it asks for sudo when it needs it."
  has curl || die "this installer needs curl."
  [ "$(uname -m)" = x86_64 ] || refuse "Plasma Fusion packages are built for x86-64 only for now."
  detect_lane
  say "Plasma Fusion $PF_VERSION installer on $OS_PRETTY_NAME"

  # The full profile (ADR 0001): Fedora's Copr channel and Arch's repository, and - for --full -
  # only a release that stamps the full build there. --full-restore needs no stamp: a system on the
  # full profile must always be able to get back.
  if [ "$FULL" = 1 ] || [ "$MODE" = full-restore ]; then
    [ "$LANE" = copr ] || [ "$LANE" = aur ] ||
      refuse "the full profile is for Fedora and Arch only for now (ADR 0001): this channel keeps the stock profile."
    if [ "$FULL" = 1 ] && [ "$LANE" = aur ]; then
      [ "$PF_FULL_ARCH" = 1 ] ||
        refuse "this Plasma Fusion $PF_VERSION release does not offer the full profile on Arch yet; this system keeps the stock profile."
      # The lanes test Arch itself; a derivative's own builds can differ from Arch's.
      [ "$OS_ID" = arch ] ||
        warn "$OS_PRETTY_NAME is not Arch itself: no lane has tested the full profile with its own builds. The check before the install still refuses wherever its versions do not match."
    elif [ "$FULL" = 1 ]; then
      [ -n "$PF_FULL_FEDORA" ] || refuse "this Plasma Fusion $PF_VERSION release has no full profile yet; the full Copr project $FULL_REPO follows the pinned fork tag."
      in_list "$FEDORA" "$PF_FULL_FEDORA" || refuse "the full profile builds Fedora $PF_FULL_FEDORA only (this is Fedora $FEDORA)."
    fi
  fi

  case $LANE in
    nix) check_plasma; print_nix; exit 0 ;;
    atomic) check_plasma; print_atomic; exit 0 ;;
  esac
  # The recovery paths run on systems the gates refuse: --full-restore always (an upgraded
  # Fedora, a stamp that moved on), and a full-profile uninstall the same way - its job is to
  # return KWin to stock, not to install anything. A stock uninstall keeps the Plasma check.
  case $MODE in
    full-restore) : ;;
    uninstall) full_meta_installed || kwin_is_fork || check_plasma ;;
    *) check_plasma ;;
  esac
  if [ "$MODE" = status ]; then status; exit 0; fi

  installed=$(pf_installed plasma-fusion)
  case $MODE in
    install)
      [ "$FULL" = 1 ] || [ -n "$installed" ] || ask_profile
      if [ "$FULL" = 1 ] && [ "$LANE" = aur ]; then
        full_meta_installed && { say "the full profile is already installed ($(full_kwin_label)); pacman -Syu keeps it current."; exit 0; }
        kwin_is_fork &&
          refuse "kwin-fusion, the full profile's KWin, is installed without its metapackage plasma-fusion-full, an unsupported state: install it with sudo pacman -Syu plasma-fusion-full once its repository has a set for this Plasma."
      elif [ "$FULL" = 1 ]; then
        full_meta_installed && { say "the full profile is already installed (KWin $(pkg_evr kwin)); --full-restore returns to stock KWin."; exit 0; }
        kwin_is_fork &&
          refuse "the fork's KWin ($(pkg_evr kwin)) is installed without the full profile's metapackage, an unsupported state (ADR 0001). Return to stock first: sudo dnf -y distro-sync kwin kwin-common kwin-libs, then run --full again."
      fi
      if [ "$FULL" = 1 ] && [ -n "$installed" ]; then
        [ -z "$SETUP_FLAGS" ] || refuse "switching to the full profile keeps your choices and takes no setup options."
      fi
      if [ -n "$installed" ] && [ "$FULL" != 1 ]; then
        say "Plasma Fusion $installed is already installed: use 'update' to update it, or 'plasma-fusion setup' for your account."
        exit 0
      fi
      SETUP_CMD=setup ;;
    update)
      [ -n "$installed" ] || refuse "Plasma Fusion is not installed (use install)."
      [ -z "$SETUP_FLAGS" ] || refuse "update keeps your choices and takes no setup options."
      SETUP_CMD=update
      # A full Arch machine (as for uninstall and status) updates with the whole system: an AUR
      # helper would install part of the repository's set without the system upgrade it needs.
      if [ "$LANE" = aur ] && { full_meta_installed || kwin_is_fork; }; then
        ARCH_FULL_UPDATE=1
      fi ;;
    uninstall)
      if [ "$LANE" = aur ] && { full_meta_installed || kwin_is_fork; }; then arch_full_no_way_back; fi
      [ -n "$installed" ] || { say "Plasma Fusion is not installed; nothing to do."; exit 0; } ;;
    full-restore)
      [ -z "$SETUP_FLAGS" ] || refuse "--full-restore runs no setup and takes no setup options."
      full_meta_installed || kwin_is_fork || { say "the full profile is not installed (this system runs the stock profile); nothing to do."; exit 0; }
      [ "$LANE" != aur ] || arch_full_no_way_back ;;
  esac
  [ "$MODE" = full-restore ] || check_session

  TMP=$(mktemp -d) || die "cannot make a temporary directory."
  trap 'rm -rf "$TMP"' EXIT INT TERM
  SUDO=sudo
  has sudo || die "this installer needs sudo for the package step."

  if [ "$MODE" = uninstall ]; then
    say "Plan:"
    if full_meta_installed || kwin_is_fork; then
      echo "  sudo dnf -y versionlock delete $FULL_KWIN_PKGS   (the full profile's pin goes first)" >&2
      full_meta_installed && echo "  sudo dnf -y remove --no-autoremove plasma-fusion-full   (the metapackage)" >&2
      echo "  sudo dnf -y copr remove $FULL_REPO   (the full profile's repository)" >&2
      echo "  sudo dnf -y distro-sync $FULL_KWIN_PKGS   (KWin back to stock)" >&2
    fi
    [ "$PACKAGE_ONLY" = 1 ] || echo "  plasma-fusion restore   (your desktop as it was before Plasma Fusion)" >&2
    if [ -x "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" ] && greeter_present; then
      echo "  sudo $SYS_TOOLS/greeter-restore.sh   (the login screen, if Plasma Fusion styled it)" >&2
    fi
    splash_installed && echo "  sudo $SYS_TOOLS/plymouth-uninstall.sh$(splash_flags)   (the boot splash)" >&2
    case $LANE in
      copr) echo "  sudo dnf -y remove $PKGS" >&2 ;;
      aur) echo "  sudo pacman -Rns $PKGS plasma-fusion-debug (the ones installed)" >&2 ;;
      ppa | deb) echo "  sudo apt-get remove -y $PKGS" >&2 ;;
    esac
    [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
    consent
    if [ "$PACKAGE_ONLY" = 0 ] && has plasma-fusion; then
      plasma-fusion restore </dev/null || die "restoring your desktop stopped; the packages stay installed."
    fi
    $SUDO -v || die "sudo failed."
    if full_meta_installed || kwin_is_fork; then
      full_restore_kwin uninstall
    fi
    if greeter_styled; then
      # Only plasma-login-manager's runs where SDDM's are on record too; a greeter-restore.sh from
      # before the SDDM mode knows no --greeter and has made no SDDM backup.
      only=
      if sddm_backups; then only='--greeter plasmalogin'; fi
      # shellcheck disable=SC2086 # $only is empty or two words
      $SUDO "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" $only </dev/null ||
        die "restoring the login screen stopped; the packages stay installed."
    fi
    if sddm_styled; then
      $SUDO "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" --greeter sddm </dev/null ||
        die "restoring the login screen stopped; the packages stay installed."
    fi
    if splash_installed root; then
      # shellcheck disable=SC2046 # splash_flags prints nothing or one option
      $SUDO "$TEST_ROOT$SYS_TOOLS/plymouth-uninstall.sh" $(splash_flags) </dev/null ||
        die "removing the boot splash stopped; the packages stay installed."
    fi
    names=$(sddm_names_theme)
    if [ -n "$names" ]; then
      say "note: SDDM's configuration still chooses the Plasma Fusion login theme (${names% }); without the package SDDM shows its own login screen. Choose another in System Settings > Login Screen (SDDM)."
    fi
    installed_pkgs=
    # An AUR helper also installs the debug package makepkg builds by default; pacman does not
    # remove it with the others (dnf and apt remove their debug packages as dependents).
    all_pkgs=$PKGS
    [ "$LANE" = aur ] && all_pkgs="$PKGS plasma-fusion-debug"
    for p in $all_pkgs; do [ -z "$(pf_installed "$p")" ] || installed_pkgs="$installed_pkgs $p"; done
    # shellcheck disable=SC2086 # package lists split on purpose
    case $LANE in
      copr) $SUDO dnf -y remove $installed_pkgs ;;
      aur) $SUDO pacman -Rns --noconfirm $installed_pkgs ;;
      ppa | deb) $SUDO env DEBIAN_FRONTEND=noninteractive apt-get remove -y $installed_pkgs -o "$APT_LOCK" ;;
    esac || die "the package removal failed."
    say "Plasma Fusion was removed. Log out and in once."
    exit 0
  fi

  if [ "$MODE" = full-restore ]; then
    rec=$(full_recorded)
    if [ -n "$rec" ]; then
      rec=" (recorded: $rec)"
    elif full_record_hidden; then
      rec=": the recorded versions, which sudo reads"
    fi
    rec_kwin=$(full_recorded | tr ',' '\n' | sed -n 's/^kwin=//p')
    say "Plan:"
    echo "  sudo dnf -y versionlock delete $FULL_KWIN_PKGS   (the pin goes)" >&2
    full_meta_installed && echo "  sudo dnf -y remove --no-autoremove plasma-fusion-full   (the metapackage)" >&2
    echo "  sudo dnf -y copr remove $FULL_REPO   (the full profile's repository)" >&2
    echo "  sudo dnf -y distro-sync $FULL_KWIN_PKGS   (back to the stock KWin$rec)" >&2
    # The note speaks of the fork only where the fork is what runs: not after a KWin the user
    # already synced back (the restore then only finishes the job).
    if kwin_is_fork; then
      kwin_note "$rec_kwin" "$(pkg_evr kwin)" "the stock KWin" "the full profile's KWin" >&2
    fi
    echo "  the seven Plasma Fusion packages stay installed (they run on stock KWin)" >&2
    # The login check compares KWin's upstream version, so a restore that changes it has the new
    # set recorded, as plasma-fusion update does: here in the user's Plasma session, by the user
    # there otherwise (#198). The record names the sync's target, but a recorded KWin the
    # repositories no longer carry gives way to the current stock (full_restore_kwin): the step
    # follows what the sync did, and the plan names a change only where the record shows one.
    step="  plasma-fusion update"
    in_plasma_session || step="  then, in your Plasma session: plasma-fusion update"
    if [ -n "$rec_kwin" ] && [ "$(upstream_of "$rec_kwin")" != "$(upstream_of "$(pkg_evr kwin)")" ]; then
      echo "$step   (KWin $(upstream_of "$(pkg_evr kwin)") becomes the recorded $(upstream_of "$rec_kwin"): records it for the login check)" >&2
    else
      echo "$step   (if the sync changes KWin's version: records it for the login check)" >&2
    fi
    [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
    consent
    $SUDO -v || die "sudo failed."
    kwin_was=$(pkg_evr kwin)
    full_restore_kwin
    kwin_now=$(pkg_evr kwin)
    if [ "$(upstream_of "$kwin_was")" != "$(upstream_of "$kwin_now")" ]; then
      if in_plasma_session; then
        say "KWin $(upstream_of "$kwin_was") is now the stock $(upstream_of "$kwin_now"): recording it for the login check"
        plasma-fusion update </dev/null ||
          die "recording the stock KWin stopped; until it is recorded, a login is in safe mode (KDE's own lock screen and desktop, the Aurorae title bars): run plasma-fusion update in your Plasma session."
      else
        say "KWin $(upstream_of "$kwin_was") is now the stock $(upstream_of "$kwin_now"): in your Plasma session, run: plasma-fusion update (until then a login is in safe mode: KDE's own lock screen and desktop, the Aurorae title bars)."
      fi
    fi
    say "Plasma Fusion now runs on stock KWin. Log out and in once."
    exit 0
  fi

  # The full profile on Arch comes from its pacman repository, and so does its update: no AUR
  # helper takes part.
  if [ "$LANE" = aur ] && [ "$FULL" != 1 ] && [ "$ARCH_FULL_UPDATE" != 1 ] &&
     [ -z "$DEV_AUR_SRC" ] && ! has yay && ! has paru; then
    print_aur_steps
    exit 3
  fi
  if [ "$LANE" = deb ]; then
    deb_assets
    deb_fetch
  fi
  say "Plan:"
  plan >&2
  [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
  consent
  $SUDO -v || die "sudo failed."
  if [ "$MODE" = update ]; then
    say "updating the packages"
    # shellcheck disable=SC2086 # package lists split on purpose
    split_installed
    case $LANE in
      copr)
        if full_meta_installed; then
          # The pin moves with the metapackage (ADR 0001's one-transaction update): the lock
          # goes first - it would hold KWin at the old fork while the new metapackage requires
          # the new one - and comes back at the newly installed EVR after the transaction.
          # plasma-fusion-full requires every split package in the release, so any NEW_PKGS join
          # this same RPM transaction instead of running a separate dnf install.
          say "updating the full profile (the pin moves with the metapackage)"
          # shellcheck disable=SC2086 # one spec per package
          $SUDO dnf -y versionlock delete $FULL_KWIN_PKGS ||
            die "could not remove the version lock; run: sudo dnf -y versionlock delete $FULL_KWIN_PKGS"
          # shellcheck disable=SC2086 # package list splits on purpose
          $SUDO dnf -y upgrade --refresh $HAVE_PKGS plasma-fusion-full ||
            die "dnf could not update the full profile (the lock is already gone; re-apply it or restore: sudo dnf -y versionlock add $FULL_KWIN_PKGS)."
          # shellcheck disable=SC2086 # one lock per package, right after the transaction
          $SUDO dnf -y versionlock add $FULL_KWIN_PKGS ||
            die "the full profile is updated but its version lock failed; run it now: sudo dnf -y versionlock add $FULL_KWIN_PKGS (until then a system update can replace the fork)."
        else
          { $SUDO dnf -y upgrade --refresh $HAVE_PKGS && { [ -z "$NEW_PKGS" ] || $SUDO dnf -y install $NEW_PKGS; }; } ||
            die "dnf could not update Plasma Fusion."
        fi ;;
      aur)
        if [ "$ARCH_FULL_UPDATE" = 1 ]; then arch_full_update; else install_packages; fi ;;
      ppa)
        apt_update || die "apt-get update failed."
        # shellcheck disable=SC2086
        ! plasma_behind --only-upgrade $HAVE_PKGS || behind_stop "Nothing was changed."
        # shellcheck disable=SC2086
        ! { [ -n "$NEW_PKGS" ] && plasma_behind $NEW_PKGS; } || behind_stop "Nothing was changed."
        { $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade $HAVE_PKGS -o "$APT_LOCK" &&
          { [ -z "$NEW_PKGS" ] || $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $NEW_PKGS -o "$APT_LOCK"; }; } ||
          die "apt could not update Plasma Fusion." ;;
      deb) install_packages ;;
    esac
  else
    if [ "$FULL" = 1 ] && [ "$LANE" = aur ]; then
      kwin_was=$(full_kwin_version)
      arch_full_check
      say "installing the full profile"
      arch_full_swap
    elif [ "$FULL" = 1 ]; then
      say "installing the full profile"
      kwin_was=$(pkg_evr kwin)
      full_swap_packages
    else
      say "installing the packages"
      install_packages
    fi
  fi
  has plasma-fusion || die "the packages were installed but the plasma-fusion command is missing."
  if [ "$FULL" = 1 ]; then
    say "installed: Plasma Fusion $(plasma-fusion version) with the pinned KWin fork ($(full_kwin_label))"
  else
    say "installed: Plasma Fusion $(plasma-fusion version)"
  fi
  if [ "$PACKAGE_ONLY" = 1 ]; then
    say "Now, as each user in their Plasma session: plasma-fusion setup"
    exit 0
  fi
  if [ "$FULL" = 1 ] && [ -n "$installed" ]; then
    kwin_now=$(full_kwin_version)
    if [ "$(pf_installed plasma-fusion)" != "$installed" ]; then
      plasma-fusion update </dev/null ||
        die "the package update stopped; your previous desktop is in the backup: plasma-fusion restore --latest"
    elif [ "$(upstream_of "$kwin_was")" != "$(upstream_of "$kwin_now")" ]; then
      # The login check compares KWin's upstream version: Fedora's KWin newer or older than the
      # pin's would otherwise have the next login in safe mode (#198).
      say "KWin $(upstream_of "$kwin_was") is now the fork's $(upstream_of "$kwin_now"): recording it for the login check"
      plasma-fusion update </dev/null ||
        die "recording the fork's KWin stopped; until it is recorded, a login is in safe mode (KDE's own lock screen and desktop, the Aurorae title bars): run plasma-fusion update in your Plasma session."
    else
      say "your Plasma Fusion setup is unchanged (the same packages on the pinned KWin)."
    fi
  else
    # shellcheck disable=SC2086
    plasma-fusion "$SETUP_CMD" $SETUP_FLAGS </dev/null ||
      die "the setup stopped; your previous desktop is in the backup: plasma-fusion restore --latest"
  fi
  say "Done. Log out and back in once."
  # greeter-apply.sh styles plasma-login-manager and SDDM; plymouth-install.sh works with dracut,
  # mkinitcpio and initramfs-tools (NixOS: the module's option; Fedora Atomic builds its own).
  if [ -e "$TEST_ROOT/etc/plasmalogin.conf" ] || [ -d "$TEST_ROOT/usr/lib/plasmalogin" ] ||
     [ -x "$TEST_ROOT/usr/bin/sddm-greeter-qt6" ]; then
    say "Optional: the login screen (sudo $SYS_TOOLS/greeter-apply.sh)."
  fi
  case $LANE in
    copr | aur | ppa | deb) say "Optional: the boot splash (sudo $SYS_TOOLS/plymouth-install.sh --select)." ;;
  esac
}

# Runs only once the whole script has been read: a truncated download does nothing.
main "$@"
