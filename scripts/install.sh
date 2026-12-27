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
#   ... | sh -s -- --full             Fedora: the full profile - the core packages with the pinned
#                                    KWin fork from its own Copr repository (ADR 0001); without
#                                    it, a fresh install there asks which profile (Enter: stock).
#                                    Arch, where a release offers it: the same from its signed
#                                    pacman repository, in one pacman -Syu
#   ... | sh -s -- --full-restore     back to stock KWin; the core packages stay (they run on stock)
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
# Options: --yes, -y (no question; needed without a terminal), --dry-run, --package-only (packages
# only, no setup step: SSH, or for other users), --light, --dark, --auto, --no-auto, --keep-layout,
# --keep-shortcuts (passed to plasma-fusion setup), --insecure-no-sig (release files: HTTPS and
# SHA256 only), --full (Fedora, and Arch where offered: the full profile, the KWin fork's own
# repository), --full-restore (back to stock KWin; the core packages stay). Exit codes: 0 done or
# nothing to do, 1 error, 2 usage, 3 refused (nothing changed), 4 declined.
#
# Integrity: dnf and apt check the Copr and PPA signatures; the AUR package builds the signed git tag;
# release files are checked against SHA256SUMS, whose signature must verify against the pinned key
# below (a missing signature stops the installer). Safety: it runs as your user and asks for sudo
# for the package step only; it checks everything before it asks (Arch's --full checks its
# repository with sudo once you agree, before it changes anything); it never downgrades the core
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
# Exact KWin EVRs, one per supported Fedora release (e.g. 6.8.4-3.fc45.pf4). The --full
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
PKGS="$PKGS plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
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
    die "dnf could not install the full profile (the metapackage pulls the core packages and the pinned KWin). Fix and run --full again, or take the repository off: sudo dnf -y copr remove $FULL_REPO"
  # shellcheck disable=SC2086 # one lock per package, right after the transaction
  $SUDO dnf -y versionlock add $FULL_KWIN_PKGS ||
    die "the full profile is installed but its version lock failed; run it now: sudo dnf -y versionlock add $FULL_KWIN_PKGS (until then a system update can replace the fork)."
}

# Undo the full profile's package step: the lock, the metapackage, the repository, then
# distro-sync the KWin set back to stock and verify it arrived there (a repository left enabled
# would win the sync, so the check catches it). The core packages stay; they run on
# stock KWin. WHY is "uninstall" when the core packages go next.
full_restore_kwin() {
  # The record first, while nothing has changed: where it may be there and sudo cannot read
  # it, going on would take the failed read for "no record" and sync by the names alone.
  recs=$(full_recorded_specs) ||
    die "could not read the restore record ($(full_restore_file)) through sudo; nothing was changed. The record's directory is root's alone: run the restore where sudo may run test and cat."
  # shellcheck disable=SC2086 # one spec per package
  $SUDO dnf -y versionlock delete $FULL_KWIN_PKGS ||
    die "could not remove the version lock; run: sudo dnf -y versionlock delete $FULL_KWIN_PKGS"
  if full_meta_installed; then
    # --no-autoremove: on a fresh --full the core packages came in as the metapackage's dependencies, and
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
  [ "${1:-}" = uninstall ] || say "The core packages stay installed; they run on stock KWin."
}

# ---------- the full profile on Arch ----------

# What a full Arch machine is told wherever pacman may ask it (docs/full-profile.md): a set holds
# Plasma at its series, so Arch's next series conflicts with the metapackage, and pacman's question
# would take the full profile's bounds away while the fork stays built for the old Plasma.
FULL_ARCH_WARNING='If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.'
arch_conf() { printf '%s/etc/pacman.conf' "$TEST_ROOT"; }
arch_pc() { # CONF PACMAN-CONF-ARGS...
  _pc_conf=$1
  shift
  if [ -n "$TEST_ROOT" ]; then
    pacman-conf --config "$_pc_conf" --rootdir "$TEST_ROOT" "$@"
  else
    pacman-conf --config "$_pc_conf" "$@"
  fi
}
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
  earlier=$(full_record_lines) ||
    refuse "sudo cannot read the restore record $(full_restore_file) of an earlier --full, which says what that run added."
  if printf '%s\n' "$earlier" | grep -qx 'system=arch' &&
    printf '%s\n' "$earlier" | grep -qx 'complete=1'; then
    refuse "a completed Arch restore record ($(full_restore_file)) is still present from a previous full-profile install whose cleanup did not finish. Finish pending cleanup first with 'install.sh --full-restore' (or 'install.sh uninstall') from a TTY or SSH session, then run '--full' again."
  fi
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
  # backup stays the pacman.conf from before the first change (ARCH_FIRST_BACKUP). A remaining
  # completed Arch record (complete=1) was already refused above so pending Step 5 cleanup cannot
  # lose ownership of the repository section or signing key.
  ARCH_KEY_REC=$ARCH_KEY_STATE ARCH_SECTION_REC=$ARCH_SECTION_STATE ARCH_FIRST_BACKUP=
  ARCH_SECTION_NAME_REC=$FULL_ARCH_SECTION ARCH_KEY_FP_REC=$ARCH_KEY_FP
  if printf '%s\n' "$earlier" | grep -qx 'system=arch' &&
    ! printf '%s\n' "$earlier" | grep -qx 'complete=1'; then
    ! printf '%s\n' "$earlier" | grep -qx 'key=added' || ARCH_KEY_REC=added
    if [ "$ARCH_KEY_STATE" = present ] && [ "$ARCH_KEY_REC" = added ]; then
      kf=$(printf '%s\n' "$earlier" | sed -n 's/^key_fp=//p' | head -n 1)
      [ -z "$kf" ] || ARCH_KEY_FP_REC=$kf
    fi
    if [ "$ARCH_SECTION_STATE" = present ] &&
      printf '%s\n' "$earlier" | grep -qx 'section=added'; then
      ARCH_SECTION_REC=added
      sn=$(printf '%s\n' "$earlier" | sed -n 's/^section_name=//p' | head -n 1)
      [ -z "$sn" ] || ARCH_SECTION_NAME_REC=$sn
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
        system=arch "kwin=$stock" "key=$ARCH_KEY_REC" "section=$ARCH_SECTION_REC" \
        "section_name=$ARCH_SECTION_NAME_REC" "key_fp=$ARCH_KEY_FP_REC"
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
  say "pacman -Syu --noconfirm plasma-fusion-full: one transaction replaces the stock KWin and the core packages, and upgrades the rest of the system"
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
  say "To return to stock KWin later: --full-restore (the core packages stay installed)."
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

cleanup_tmp() {
  trap - EXIT INT TERM
  arch_chroot_unmount_vfs
  if [ -n "${CHROOT:-}" ] && [ -d "$CHROOT" ]; then
    _still_mounted=0
    if [ -r /proc/mounts ]; then
      while IFS=' ' read -r _dev _mp _rest; do
        case $_mp in "$CHROOT"/* | "$CHROOT") _still_mounted=1; break ;; esac
      done </proc/mounts
    fi
    if [ "$_still_mounted" = 0 ]; then
      $SUDO rm -rf -- "$CHROOT" 2>/dev/null || true
    else
      warn "leaving $CHROOT because a mountpoint inside it is still mounted."
    fi
  fi
  [ -z "${TMP:-}" ] || rm -rf -- "$TMP" 2>/dev/null || true
}

arch_has_readable_record() {
  _rf=$(full_restore_file)
  [ -r "$_rf" ] && grep -qx 'system=arch' "$_rf" 2>/dev/null
}

arch_valid_section_name() {
  case $1 in '' | [!a-z0-9]* | *[!a-z0-9-]*) return 1 ;; esac
  return 0
}

arch_valid_key_fp() {
  printf '%s\n' "$1" | grep -qxE '[0-9A-F]{40}'
}

arch_server_is_full() {
  case $1 in
    https://github.com/archledger/plasma-fusion-full-arch/* | "$FULL_ARCH_SERVER") return 0 ;;
    *) return 1 ;;
  esac
}

arch_is_known_full_section() {
  case $1 in
    plasma-fusion-full | plasma-fusion-full-candidates | plasma-fusion-full-beta) return 0 ;;
    *) return 1 ;;
  esac
}

arch_resolve_restore_target() { # MODE: dry | run
  _ar_mode=${1:-run}
  _ar_conf=$(arch_conf)
  _ar_lines=''
  if [ "$_ar_mode" = dry ]; then
    _ar_rf=$(full_restore_file)
    [ -r "$_ar_rf" ] && _ar_lines=$(cat "$_ar_rf" 2>/dev/null || true)
  else
    _ar_lines=$(full_record_lines) ||
      die "could not read the restore record ($(full_restore_file)) through sudo; nothing was changed. The record's directory is root's alone: run this where sudo may run test and cat."
  fi
  RESTORE_HAS_ARCH_RECORD=0
  _ar_rec_sec='' _ar_rec_sec_state='' _ar_rec_key_fp='' _ar_rec_key_state='' _ar_rec_backup=''
  if printf '%s\n' "$_ar_lines" | grep -qx 'system=arch'; then
    RESTORE_HAS_ARCH_RECORD=1
    _ar_rec_sec=$(printf '%s\n' "$_ar_lines" | sed -n 's/^section_name=//p' | head -n 1)
    _ar_rec_sec_state=$(printf '%s\n' "$_ar_lines" | sed -n 's/^section=//p' | head -n 1)
    _ar_rec_key_fp=$(printf '%s\n' "$_ar_lines" | sed -n 's/^key_fp=//p' | head -n 1)
    _ar_rec_key_state=$(printf '%s\n' "$_ar_lines" | sed -n 's/^key=//p' | head -n 1)
    _ar_rec_backup=$(printf '%s\n' "$_ar_lines" | sed -n 's/^pacman_conf_backup=//p' | head -n 1)
  fi
  RESTORE_BACKUP=$_ar_rec_backup

  _ar_repos=$(pacman-conf --config "$_ar_conf" --repo-list 2>/dev/null || true)
  RESTORE_SECTION=''
  if [ -n "$_ar_rec_sec" ] && arch_valid_section_name "$_ar_rec_sec"; then
    if printf '%s\n' "$_ar_repos" | grep -qxF -- "$_ar_rec_sec" ||
       ! { full_meta_installed || kwin_is_fork; }; then
      RESTORE_SECTION=$_ar_rec_sec
    fi
  fi
  if [ -z "$RESTORE_SECTION" ]; then
    if printf '%s\n' "$_ar_repos" | grep -qxF -- "$FULL_ARCH_SECTION"; then
      RESTORE_SECTION=$FULL_ARCH_SECTION
    else
      _ar_cmatch='' _ar_ccnt=0
      for _ar_cand in plasma-fusion-full plasma-fusion-full-candidates plasma-fusion-full-beta; do
        if printf '%s\n' "$_ar_repos" | grep -qxF -- "$_ar_cand"; then
          _ar_csrv=$(pacman-conf --config "$_ar_conf" -r "$_ar_cand" Server 2>/dev/null | head -n 1 || true)
          if arch_server_is_full "$_ar_csrv"; then
            _ar_cmatch=$_ar_cand
            _ar_ccnt=$((_ar_ccnt + 1))
          fi
        fi
      done
      if [ "$_ar_ccnt" = 1 ]; then
        RESTORE_SECTION=$_ar_cmatch
      else
        RESTORE_SECTION=$FULL_ARCH_SECTION
      fi
    fi
  fi

  if [ -n "$_ar_rec_key_fp" ] && arch_valid_key_fp "$_ar_rec_key_fp"; then
    RESTORE_KEY_FP=$_ar_rec_key_fp
  else
    RESTORE_KEY_FP=$ARCH_KEY_FP
  fi

  RESTORE_SECTION_MANAGED=present
  _ar_rsrv=$(pacman-conf --config "$_ar_conf" -r "$RESTORE_SECTION" Server 2>/dev/null | head -n 1 || true)
  if [ "$RESTORE_HAS_ARCH_RECORD" = 1 ]; then
    if [ "$_ar_rec_sec_state" = added ]; then
      if [ -n "$_ar_rec_sec" ] && [ "$RESTORE_SECTION" = "$_ar_rec_sec" ]; then
        if ! printf '%s\n' "$_ar_repos" | grep -qxF -- "$_ar_rec_sec" ||
           arch_server_is_full "$_ar_rsrv"; then
          RESTORE_SECTION_MANAGED=added
        else
          RESTORE_SECTION_MANAGED=mismatch
        fi
      elif arch_is_known_full_section "$RESTORE_SECTION" && arch_server_is_full "$_ar_rsrv"; then
        RESTORE_SECTION_MANAGED=added
      fi
    fi
  elif [ "$RESTORE_SECTION" = "$FULL_ARCH_SECTION" ] && arch_server_is_full "$_ar_rsrv"; then
    RESTORE_SECTION_MANAGED=added
  fi

  if [ "$RESTORE_HAS_ARCH_RECORD" = 1 ] && [ "$_ar_rec_key_state" = added ]; then
    RESTORE_KEY_MANAGED=added
  else
    RESTORE_KEY_MANAGED=present
  fi
}

arch_plasma_running() {
  if [ -n "$DEV_ARCH_PLASMA_CHECK" ]; then
    _pr_rc=0
    "$DEV_ARCH_PLASMA_CHECK" >/dev/null 2>&1 || _pr_rc=$?
    case $_pr_rc in
      0 | 1) return "$_pr_rc" ;;
      *) return 2 ;;
    esac
  fi
  has pgrep || return 2
  for _p in kwin_wayland kwin_x11 plasmashell; do
    _pr_rc=0
    pgrep -x "$_p" >/dev/null 2>&1 || _pr_rc=$?
    case $_pr_rc in
      0) return 0 ;;
      1) : ;;
      *) return 2 ;;
    esac
  done
  return 1
}

arch_in_graphical_session() {
  [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${DISPLAY:-}" ] || return 1
  case ${XDG_CURRENT_DESKTOP:-} in *KDE*) return 0 ;; esac
  _ig_rc=0
  arch_plasma_running || _ig_rc=$?
  case $_ig_rc in
    0) return 0 ;;
    1) return 1 ;;
    *) refuse "could not inspect running Plasma processes (pgrep failed or is missing); run this outside a graphical session from a TTY or SSH." ;;
  esac
}

arch_stop_refuse() {
  if [ -n "${_stopped_units:-}" ]; then
    say "$1 (the package swap did not run; units stopped by this run: $_stopped_units)."
    exit 3
  fi
  refuse "$1"
}

arch_unit_is_active() { # [sudo] UNIT -> 0 active, 1 inactive/absent, 2 error/unknown
  _ua_rc=0
  if [ "$1" = sudo ]; then
    $SUDO systemctl is-active --quiet "$2" 2>/dev/null || _ua_rc=$?
  else
    systemctl is-active --quiet "$1" 2>/dev/null || _ua_rc=$?
  fi
  case $_ua_rc in
    0) return 0 ;;
    3 | 4) return 1 ;;
    *) return 2 ;;
  esac
}

arch_stop_plasma() {
  _stopped_units=''
  _sp_rc=0
  arch_plasma_running || _sp_rc=$?
  [ "$_sp_rc" != 2 ] ||
    refuse "could not inspect running Plasma processes (pgrep failed or is missing); verify Plasma is stopped from a TTY or SSH and run this again."
  if [ -n "$DEV_ARCH_STOP_HOOK" ]; then
    [ "$_sp_rc" = 0 ] || return 0
    say "stopping Plasma before changing KWin (Plasma stays stopped through verification and cleanup)"
    "$DEV_ARCH_STOP_HOOK" || die "Plasma stop hook failed; nothing on the host was changed."
  else
    _sp_running=0
    _sp_proc_running=0
    _pusers=''
    if [ "$_sp_rc" = 0 ]; then
      _sp_running=1
      _sp_proc_running=1
      say "stopping Plasma before changing KWin (Plasma stays stopped through verification and cleanup)"
    fi
    if has systemctl; then
      for _dm in sddm plasmalogin plasma-login-manager display-manager; do
        _unit=$_dm.service
        _ua_st=0
        arch_unit_is_active "$_unit" || _ua_st=$?
        case $_ua_st in
          0)
            if [ "$_sp_running" = 0 ]; then
              _sp_running=1
              say "stopping active display manager before changing KWin (stays stopped through verification and cleanup)"
            fi
            $SUDO systemctl stop "$_unit" >/dev/null 2>&1 || true
            _ua_post=0
            arch_unit_is_active sudo "$_unit" || _ua_post=$?
            if [ "$_ua_post" != 1 ]; then
              arch_stop_refuse "could not stop $_unit; stop it manually from a TTY or SSH and run this again"
            fi
            _stopped_units="${_stopped_units:+$_stopped_units }$_unit" ;;
          1) : ;;
          *) arch_stop_refuse "could not inspect $_unit state; verify display managers are stopped from a TTY or SSH and run this again" ;;
        esac
      done
    fi
    if has loginctl; then
      for _sid in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
        _sinfo=$(loginctl show-session "$_sid" -p Type -p Desktop -p TTY -p Class -p Name 2>/dev/null || true)
        _stype=$(printf '%s\n' "$_sinfo" | sed -n 's/^Type=//p' | head -n 1)
        _sdesk=$(printf '%s\n' "$_sinfo" | sed -n 's/^Desktop=//p' | head -n 1)
        _stty=$(printf '%s\n' "$_sinfo" | sed -n 's/^TTY=//p' | head -n 1)
        _sclass=$(printf '%s\n' "$_sinfo" | sed -n 's/^Class=//p' | head -n 1)
        _sname=$(printf '%s\n' "$_sinfo" | sed -n 's/^Name=//p' | head -n 1)
        case $_stype in
          wayland | x11)
            if [ "$_stty" = tty1 ] && has systemctl; then
              case "$_sdesk:$_sclass" in
                *KDE* | *plasma* | *Plasma* | *:user)
                  _ua_st=0
                  arch_unit_is_active getty@tty1.service || _ua_st=$?
                  case $_ua_st in
                    0)
                      $SUDO systemctl stop getty@tty1.service >/dev/null 2>&1 || true
                      _ua_post=0
                      arch_unit_is_active sudo getty@tty1.service || _ua_post=$?
                      if [ "$_ua_post" != 1 ]; then
                        arch_stop_refuse "could not stop getty@tty1.service; stop it manually from a TTY or SSH and run this again"
                      fi
                      _stopped_units="${_stopped_units:+$_stopped_units }getty@tty1.service" ;;
                    1) : ;;
                    *) arch_stop_refuse "could not inspect getty@tty1.service state; stop it manually from a TTY or SSH and run this again" ;;
                  esac ;;
              esac
            fi
            case $_sdesk in
              *KDE* | *plasma* | *Plasma*)
                if [ "$_sp_running" = 0 ]; then
                  _sp_running=1
                  say "stopping Plasma before changing KWin (Plasma stays stopped through verification and cleanup)"
                fi
                [ -z "$_sname" ] || _pusers="${_pusers:+$_pusers
}$_sname"
                $SUDO loginctl terminate-session "$_sid" >/dev/null 2>&1 || true ;;
            esac ;;
        esac
      done
    fi
    # Plasma 6 runs kwin_wayland and plasmashell under user@<uid>.service, which outlives
    # session-N.scope whenever the user also holds an SSH/TTY session. Stop each unit
    # individually because systemctl rejects a batch stop if any unit (e.g. plasma-kwin_x11) is unloaded.
    if [ "$_sp_proc_running" = 1 ] && has ps; then
      _ps_out=$(ps -eo user:64=,comm= 2>/dev/null || ps -eo user=,comm= 2>/dev/null || true)
      _ps_users=$(printf '%s\n' "$_ps_out" |
        awk '$2 == "kwin_wayland" || $2 == "kwin_x11" || $2 == "plasmashell" { print $1 }' || true)
      [ -z "$_ps_users" ] || _pusers="${_pusers:+$_pusers
}$_ps_users"
    fi
    if [ -n "$_pusers" ] && has systemctl; then
      for _pu_user in $(printf '%s\n' "$_pusers" | awk 'NF && !seen[$0]++'); do
        for _pu_unit in graphical-session.target plasma-workspace.target \
          plasma-workspace-wayland.target plasma-workspace-x11.target plasma-core.target \
          plasma-kwin_wayland.service plasma-kwin_x11.service plasma-plasmashell.service; do
          $SUDO systemctl --machine="${_pu_user}@.host" --user stop "$_pu_unit" >/dev/null 2>&1 || true
        done
      done
    fi
  fi
  _wi=0
  while [ "$_wi" -lt 20 ]; do
    _sp_rc=0
    arch_plasma_running || _sp_rc=$?
    case $_sp_rc in
      1) return 0 ;;
      2) arch_stop_refuse "could not verify that Plasma stopped (pgrep failed or is missing); stop your graphical session from a TTY or SSH and run this again" ;;
    esac
    sleep 1
    _wi=$((_wi + 1))
  done
  _sp_rc=0
  arch_plasma_running || _sp_rc=$?
  case $_sp_rc in
    1) return 0 ;;
    2) arch_stop_refuse "could not verify that Plasma stopped (pgrep failed or is missing); stop your graphical session from a TTY or SSH and run this again" ;;
  esac
  arch_stop_refuse "Plasma is still running after 20 s (kwin_wayland, kwin_x11, or plasmashell); stop your graphical session from a TTY or SSH and run this again"
}

arch_check_restore_prereqs() { # MODE: restore | uninstall
  for _c in pacman pacman-conf pacman-key vercmp gpg sha256sum; do
    has "$_c" || refuse "$_c is missing; Arch base tools are required."
  done
  if [ -z "$DEV_ARCH_PLASMA_CHECK" ]; then
    has pgrep || refuse "pgrep is missing; procps-ng is required to check whether Plasma is running."
  fi
  if [ "${1:-}" = restore ]; then
    has bsdtar || has tar || refuse "bsdtar or tar is required."
    if [ -z "$DEV_ARCH_BUILD_HOOK" ]; then
      has systemd-nspawn || has chroot || refuse "systemd-nspawn or chroot is required for the clean build."
    fi
  fi
}

arch_refuse_xfercommand() {
  _xc=$(arch_pc "$(arch_conf)" XferCommand 2>/dev/null | head -n 1 || true)
  [ -z "$_xc" ] ||
    refuse "XferCommand is configured in $(arch_conf) ($_xc); libalpm does not run custom XferCommand downloaders safely. Comment out XferCommand temporarily so libalpm's built-in downloader runs, then retry."
}

arch_pkg_cat() {
  if has bsdtar; then
    bsdtar -xOf "$1" "$2" 2>/dev/null
  else
    tar -xOf "$1" "$2" 2>/dev/null
  fi
}

arch_pkgbuild_array_words() {
  awk -v var="$2" '
    BEGIN { in_arr = 0 }
    {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      if (!in_arr) {
        if (line ~ "^[[:space:]]*" var "=\\(") {
          sub("^[[:space:]]*" var "=\\(", "", line)
          in_arr = 1
        } else if (line ~ "^[[:space:]]*" var "=") {
          sub("^[[:space:]]*" var "=", "", line)
          gsub(/[\047"]/, "", line)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
          if (line != "") print line
          exit
        } else {
          next
        }
      }
      if (in_arr) {
        end_here = (index(line, ")") > 0)
        if (end_here) sub(/\).*$/, "", line)
        gsub(/[\047"]/, "", line)
        n = split(line, a, /[[:space:]]+/)
        for (i = 1; i <= n; i++) if (a[i] != "") print a[i]
        if (end_here) exit
      }
    }
  ' "$1"
}

arch_pkgbuild_verify() {
  _pb=$1/PKGBUILD
  [ -f "$_pb" ] && [ ! -L "$_pb" ] && [ -s "$_pb" ] && [ -r "$_pb" ] ||
    die "stock build source lacks a regular PKGBUILD ($_pb)."
  if awk '
    /^[[:space:]]*#/ { next }
    {
      line = $0
      sub(/[[:space:]]#.*$/, "", line)
      if (line ~ /(^|[[:space:];&|{(])install(\+)?=/) { found = 1; exit }
    }
    END { exit !found }
  ' "$_pb"; then
    die "PKGBUILD defines an install= scriptlet, which is refused."
  fi
  _pb_base=$(arch_pkgbuild_array_words "$_pb" pkgbase | paste -sd' ' -)
  [ "$_pb_base" = plasma-fusion ] || die "PKGBUILD has pkgbase='$_pb_base', expected 'plasma-fusion'."
  _pb_names=$(arch_pkgbuild_array_words "$_pb" pkgname)
  for _pn in $PKGS; do
    printf '%s\n' "$_pb_names" | grep -qxF -- "$_pn" ||
      die "PKGBUILD does not define expected split package '$_pn'."
  done
  if [ -z "$DEV_AUR_SRC" ]; then
    _pb_entries=$(LC_ALL=C ls -A "$1" | paste -sd' ' -)
    [ "$_pb_entries" = PKGBUILD ] ||
      die "unexpected files alongside release PKGBUILD: ${_pb_entries:-none}."
    _pb_ver=$(arch_pkgbuild_array_words "$_pb" pkgver | paste -sd' ' -)
    [ "$_pb_ver" = "$PF_VERSION" ] ||
      die "release PKGBUILD pkgver ('${_pb_ver:-none}') does not match release version $PF_VERSION."
    _pb_keys=$(arch_pkgbuild_array_words "$_pb" validpgpkeys | paste -sd' ' -)
    [ "$_pb_keys" = "$KEY_FP" ] ||
      die "release PKGBUILD validpgpkeys ('${_pb_keys:-none}') does not match release key $KEY_FP."
  fi
}

arch_write_chroot_conf() {
  _wc_src=$1 _wc_out=$2 _wc_cache=$3 _wc_log=$4 _wc_gpg=${5:-}
  _wc_all=$(arch_pc "$_wc_src" --repo-list 2>/dev/null) ||
    die "pacman-conf could not read repositories from $_wc_src."
  CHROOT_REPOS=$(printf '%s\n' "$_wc_all" | grep -vxF -- "$RESTORE_SECTION" || true)
  [ -n "$CHROOT_REPOS" ] ||
    refuse "no non-full repositories remain in $_wc_src after excluding [$RESTORE_SECTION]."
  printf '%s\n' "$CHROOT_REPOS" | grep -qx core ||
    refuse "$_wc_src does not configure [core] outside [$RESTORE_SECTION]."
  printf '%s\n' "$CHROOT_REPOS" | grep -qx extra ||
    refuse "$_wc_src does not configure [extra] outside [$RESTORE_SECTION]."
  if [ -n "$_wc_gpg" ]; then
    _wc_gpg_val=$_wc_gpg
  else
    _wc_gpg_raw=$(arch_pc "$_wc_src" GPGDir 2>/dev/null) ||
      die "pacman-conf could not read GPGDir from $_wc_src."
    CHROOT_GPGDIR=$(printf '%s\n' "$_wc_gpg_raw" | head -n 1)
    CHROOT_GPGDIR=${CHROOT_GPGDIR:-$TEST_ROOT/etc/pacman.d/gnupg/}
    _wc_gpg_val=$CHROOT_GPGDIR
  fi
  arch_pc "$_wc_src" 2>/dev/null |
    awk -v excl="$RESTORE_SECTION" -v gpgdir="$_wc_gpg_val" -v cachedir="$_wc_cache" -v logfile="$_wc_log" '
      BEGIN { sec = ""; skip = 0 }
      /^\[/ {
        s = $0; sub(/^\[/, "", s); sub(/\]$/, "", s)
        sec = s
        if (sec == excl) { skip = 1; next }
        skip = 0
        print $0
        if (sec == "options") {
          printf "GPGDir = %s\n", gpgdir
          printf "CacheDir = %s\n", cachedir
          printf "LogFile = %s\n", logfile
        }
        next
      }
      skip { next }
      sec == "options" {
        k = $0; sub(/[[:space:]]*=.*/, "", k); gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
        if (k == "RootDir" || k == "DBPath" || k == "CacheDir" || k == "HookDir" ||
            k == "GPGDir" || k == "LogFile" || k == "DownloadUser" || k == "CheckSpace") {
          next
        }
      }
      { print $0 }
    ' >"$_wc_out" || die "could not write $_wc_out."
}

arch_chroot_unmount_vfs() {
  if [ -n "${CHROOT_MOUNTS:-}" ]; then
    for _cm in $CHROOT_MOUNTS; do
      $SUDO umount "$_cm" 2>/dev/null || true
    done
    CHROOT_MOUNTS=''
  fi
}

arch_chroot_mount_vfs() {
  CHROOT_MOUNTS=''
  $SUDO mount -t proc proc "$CHROOT/proc" 2>/dev/null ||
    $SUDO mount --bind /proc "$CHROOT/proc" 2>/dev/null || return 1
  CHROOT_MOUNTS="$CHROOT/proc"
  $SUDO mount --make-private "$CHROOT/proc" 2>/dev/null || true
  $SUDO mount -t sysfs sysfs "$CHROOT/sys" 2>/dev/null ||
    $SUDO mount --bind /sys "$CHROOT/sys" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
  CHROOT_MOUNTS="$CHROOT/sys $CHROOT_MOUNTS"
  $SUDO mount --make-private "$CHROOT/sys" 2>/dev/null || true
  $SUDO mount --bind /dev "$CHROOT/dev" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
  CHROOT_MOUNTS="$CHROOT/dev $CHROOT_MOUNTS"
  $SUDO mount --make-private "$CHROOT/dev" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
  if [ -d /dev/pts ] && [ ! -L /dev/pts ]; then
    $SUDO mkdir -p "$CHROOT/dev/pts" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
    $SUDO mount --bind /dev/pts "$CHROOT/dev/pts" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
    CHROOT_MOUNTS="$CHROOT/dev/pts $CHROOT_MOUNTS"
    $SUDO mount --make-private "$CHROOT/dev/pts" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
  fi
  if [ -d /dev/shm ] && [ ! -L /dev/shm ]; then
    $SUDO mkdir -p "$CHROOT/dev/shm" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
    $SUDO mount --bind /dev/shm "$CHROOT/dev/shm" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
    CHROOT_MOUNTS="$CHROOT/dev/shm $CHROOT_MOUNTS"
    $SUDO mount --make-private "$CHROOT/dev/shm" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
  fi
  # User-namespace containers can bind-mount /dev/{null,zero,...} individually over non-device stubs.
  for _dn in null zero full random urandom tty; do
    if [ -c "/dev/$_dn" ] && ! $SUDO test -c "$CHROOT/dev/$_dn" 2>/dev/null; then
      $SUDO mount --bind "/dev/$_dn" "$CHROOT/dev/$_dn" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
      CHROOT_MOUNTS="$CHROOT/dev/$_dn $CHROOT_MOUNTS"
      $SUDO mount --make-private "$CHROOT/dev/$_dn" 2>/dev/null || { arch_chroot_unmount_vfs; return 1; }
    fi
  done
  return 0
}

arch_build_ns_helper() {
  _ns_c=$TMP/restore/ns-chroot.c
  _ns_bin=$TMP/restore/ns-chroot
  [ -x "$_ns_bin" ] && return 0
  cat >"$_ns_c" <<'EOF'
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static int write_map(const char *path, const char *text)
{
    int fd = open(path, O_WRONLY);
    if (fd < 0) {
        perror(path);
        return -1;
    }
    size_t len = strlen(text);
    ssize_t wr = write(fd, text, len);
    if (wr != (ssize_t)len) {
        if (wr >= 0) {
            errno = EIO;
        }
        perror(path);
        close(fd);
        return -1;
    }
    if (close(fd) != 0) {
        perror(path);
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    if (argc < 4) {
        fprintf(stderr, "usage: ns-chroot UID GID CMD [ARGS...]\n");
        return 2;
    }
    int p1[2], p2[2];
    if (pipe(p1) != 0 || pipe(p2) != 0) {
        perror("pipe");
        return 1;
    }
    pid_t pid = fork();
    if (pid < 0) {
        perror("fork");
        return 1;
    }
    if (pid == 0) {
        close(p1[1]);
        close(p2[0]);
        if (unshare(CLONE_NEWUSER | CLONE_NEWNS) != 0) {
            perror("unshare");
            return 1;
        }
        if (write(p2[1], "1", 1) != 1) {
            perror("write");
            return 1;
        }
        close(p2[1]);
        char c;
        ssize_t r = read(p1[0], &c, 1);
        if (r < 0) {
            perror("read");
            return 1;
        }
        if (r != 1) {
            fprintf(stderr, "ns-chroot: sync pipe closed before exec\n");
            return 1;
        }
        close(p1[0]);
        execvp(argv[3], argv + 3);
        perror("execvp");
        return 127;
    }
    close(p1[0]);
    close(p2[1]);
    char c;
    ssize_t r = read(p2[0], &c, 1);
    if (r < 0) {
        perror("read");
        return 1;
    }
    if (r != 1) {
        fprintf(stderr, "ns-chroot: child exited before userns setup\n");
        return 1;
    }
    close(p2[0]);
    char path[128], map[128];
    snprintf(path, sizeof(path), "/proc/%d/uid_map", (int)pid);
    snprintf(map, sizeof(map), "0 0 1\n%s %s 1\n", argv[1], argv[1]);
    if (write_map(path, map) != 0) {
        return 1;
    }
    snprintf(path, sizeof(path), "/proc/%d/gid_map", (int)pid);
    snprintf(map, sizeof(map), "0 0 1\n%s %s 1\n", argv[2], argv[2]);
    if (write_map(path, map) != 0) {
        return 1;
    }
    if (write(p1[1], "1", 1) != 1) {
        perror("write");
        return 1;
    }
    close(p1[1]);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0) {
        if (errno != EINTR) {
            perror("waitpid");
            return 1;
        }
    }
    return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}
EOF
  if has cc || has gcc; then
    _nsc=$(command -v cc 2>/dev/null || command -v gcc)
    "$_nsc" -std=c11 -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 \
      -fstack-protector-strong -fstack-clash-protection -fPIE -pie -Wl,-z,relro,-z,now \
      -Wall -Wextra -Werror "$_ns_c" -o "$_ns_bin" ||
      die "could not compile userns chroot helper."
  else
    $SUDO mkdir -p "$CHROOT/in" "$CHROOT/out"
    $SUDO cp -- "$_ns_c" "$CHROOT/in/ns-chroot.c"
    $SUDO unshare -U -m -r chroot "$CHROOT" /usr/bin/gcc -std=c11 -O2 \
      -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fstack-clash-protection \
      -fPIE -pie -Wl,-z,relro,-z,now -Wall -Wextra -Werror \
      /in/ns-chroot.c -o /out/ns-chroot ||
      die "could not compile userns chroot helper inside clean chroot."
    $SUDO cp -- "$CHROOT/out/ns-chroot" "$_ns_bin"
    $SUDO chmod 755 "$_ns_bin"
  fi
}

arch_chroot_run_as_builder() { # SCRIPT
  _cb_script=$1
  _cb_prep='(id -u builder >/dev/null 2>&1 || useradd -M -d /home/builder builder) && mkdir -p /home/builder && chown -R builder:builder /home/builder /build'
  if has systemd-nspawn &&
     $SUDO systemd-nspawn --quiet --register=no --keep-unit -D "$CHROOT" /bin/true >/dev/null 2>&1; then
    $SUDO systemd-nspawn --quiet --register=no --keep-unit -D "$CHROOT" \
      /bin/sh -c "$_cb_prep" ||
      die "failed to prepare builder user in clean chroot."
    $SUDO systemd-nspawn --quiet --register=no --keep-unit -D "$CHROOT" --as-pid2 --user=builder \
      /bin/sh -c "$_cb_script" || die "stock AUR package build failed inside clean chroot."
  elif arch_chroot_mount_vfs; then
    _cb_rc=0
    if $SUDO chroot "$CHROOT" /bin/sh -c "$_cb_prep"; then
      _b_uid=$($SUDO chroot "$CHROOT" id -u builder)
      _b_gid=$($SUDO chroot "$CHROOT" id -g builder)
      if $SUDO chroot "$CHROOT" /bin/sh -c 'command -v setpriv >/dev/null 2>&1'; then
        $SUDO chroot "$CHROOT" setpriv --reuid="$_b_uid" --regid="$_b_gid" --init-groups \
          -- /bin/sh -c "$_cb_script" || _cb_rc=$?
      else
        $SUDO chroot "$CHROOT" runuser -u builder -- /bin/sh -c "$_cb_script" || _cb_rc=$?
      fi
    else
      _cb_rc=1
    fi
    arch_chroot_unmount_vfs
    [ "$_cb_rc" = 0 ] || die "stock AUR package build failed inside clean chroot."
  else
    has unshare || die "cannot mount /proc or unshare inside clean chroot."
    $SUDO chroot "$CHROOT" /bin/sh -c \
      '(id -u builder >/dev/null 2>&1 || useradd -M -d /home/builder builder) && mkdir -p /home/builder' ||
      die "failed to prepare builder user in clean chroot."
    _b_uid=$($SUDO chroot "$CHROOT" id -u builder)
    _b_gid=$($SUDO chroot "$CHROOT" id -g builder)
    $SUDO chroot "$CHROOT" chown -R "$_b_uid:$_b_gid" /home/builder /build ||
      die "failed to assign /build ownership in clean chroot."
    arch_build_ns_helper
    if $SUDO chroot "$CHROOT" /bin/sh -c 'command -v setpriv >/dev/null 2>&1'; then
      # shellcheck disable=SC2016 # inner /bin/sh expands positional parameters
      $SUDO "$TMP/restore/ns-chroot" "$_b_uid" "$_b_gid" /bin/sh -c \
        'mount --rbind /proc "$1/proc" && mount --rbind /dev "$1/dev" && mount --rbind /sys "$1/sys" && exec chroot "$1" setpriv --reuid="$3" --regid="$4" --init-groups -- /bin/sh -c "$2"' \
        sh "$CHROOT" "$_cb_script" "$_b_uid" "$_b_gid" || die "stock AUR package build failed inside clean chroot."
    else
      # shellcheck disable=SC2016 # inner /bin/sh expands positional parameters
      $SUDO "$TMP/restore/ns-chroot" "$_b_uid" "$_b_gid" /bin/sh -c \
        'mount --rbind /proc "$1/proc" && mount --rbind /dev "$1/dev" && mount --rbind /sys "$1/sys" && exec chroot "$1" runuser -u builder -- /bin/sh -c "$2"' \
        sh "$CHROOT" "$_cb_script" || die "stock AUR package build failed inside clean chroot."
    fi
  fi
}

arch_nav_kwin_ver() {
  awk '
    /^kwin=/ {
      cnt++
      val = substr($0, 6)
    }
    END {
      if (cnt != 1 || val == "") exit 1
      print val
    }
  '
}

arch_verify_staged_packages() {
  _vs_stage=$1 _vs_manifest=$2
  [ -s "$_vs_manifest" ] || die "build manifest is missing or empty ($_vs_manifest)."
  _vs_kwin_repo=$(awk -F'\t' '$1 == "kwin_repo" { print $2; exit }' "$_vs_manifest")
  _vs_kwin_ver=$(awk -F'\t' '$1 == "kwin_ver" { print $2; exit }' "$_vs_manifest")
  [ -n "$_vs_kwin_repo" ] && [ -n "$_vs_kwin_ver" ] ||
    die "build manifest lacks kwin_repo or kwin_ver."
  _vs_kwin_up=$(upstream_of "$_vs_kwin_ver")
  [ -n "$_vs_kwin_up" ] || die "cannot determine upstream KWin version from '$_vs_kwin_ver'."

  _vs_seen='' _vs_count=0 _vs_nav_pkg='' _vs_pkg_lines=''
  for _f in "$_vs_stage"/*; do
    [ -e "$_f" ] || continue
    case $_f in
      *.sig) die "unexpected signature file in private staging directory: $_f" ;;
      *.pkg.tar | *.pkg.tar.*) : ;;
      *) die "unexpected file in private staging directory: $_f" ;;
    esac
    _pinfo=$(arch_pkg_cat "$_f" .PKGINFO) || die "cannot read .PKGINFO from staged archive $_f."
    _pname=$(printf '%s\n' "$_pinfo" | sed -n 's/^pkgname = //p' | head -n 1)
    _pver=$(printf '%s\n' "$_pinfo" | sed -n 's/^pkgver = //p' | head -n 1)
    [ -n "$_pname" ] && [ -n "$_pver" ] || die "staged archive $_f lacks pkgname or pkgver."
    in_list "$_pname" "$PKGS" || die "unexpected staged package '$_pname' ($_f)."
    in_list "$_pname" "$_vs_seen" && die "duplicate staged package '$_pname' ($_f)."
    _prel=${_pver##*-}
    case $_prel in
      '' | *[!0-9]*) die "staged package $_pname ($_pver) has non-numeric pkgrel." ;;
    esac
    [ "$_prel" -ge 1 ] && [ "$_prel" -le 99 ] ||
      die "staged package $_pname ($_pver) does not carry a stock AUR pkgrel (1..99)."
    if printf '%s\n' "$_pinfo" | grep -qE '^xdata = set='; then
      die "staged package $_pname ($_pver) carries full-profile xdata set=."
    fi
    _vs_seen="$_vs_seen $_pname"
    _vs_count=$((_vs_count + 1))
    [ "$_pname" != plasma-fusion-navigation ] || _vs_nav_pkg=$_f
    _vs_pkg_lines="$_vs_pkg_lines
pkg	$_pname	$_pver	$_f"
  done
  for _pn in $PKGS; do
    in_list "$_pn" "$_vs_seen" || die "missing staged stock package '$_pn'."
  done
  [ "$_vs_count" = 8 ] || die "expected 8 staged stock packages, found $_vs_count."

  _nav_rec=$(arch_pkg_cat "$_vs_nav_pkg" usr/share/plasma-fusion/built-against/navigation) ||
    die "staged plasma-fusion-navigation lacks usr/share/plasma-fusion/built-against/navigation."
  _nav_kwin=$(printf '%s\n' "$_nav_rec" | arch_nav_kwin_ver) ||
    die "staged built-against/navigation has missing, empty, or duplicate kwin= line."
  case $_nav_kwin in *.pf*) die "staged built-against/navigation records fork KWin '$_nav_kwin'." ;; esac
  [ "$_nav_kwin" = "$_vs_kwin_up" ] ||
    die "staged plasma-fusion-navigation was built against kwin=$_nav_kwin, expected kwin=$_vs_kwin_up."

  if ! grep -q '^pkg	' "$_vs_manifest"; then
    printf '%s\n' "$_vs_pkg_lines" | sed '/^$/d' >>"$_vs_manifest"
  else
    for _pn in $PKGS; do
      _mp=$(awk -F'\t' -v p="$_pn" '$1 == "pkg" && $2 == p { print $4 }' "$_vs_manifest")
      [ -n "$_mp" ] && [ -f "$_mp" ] || die "manifest entry for '$_pn' is missing or invalid."
    done
  fi
}

arch_check_staged_pkgver() {
  _cp_manifest=$1
  _cp_older=''
  for _pn in $PKGS; do
    _inst_ver=$(pf_installed "$_pn")
    [ -n "$_inst_ver" ] || continue
    _staged_ver=$(awk -F'\t' -v p="$_pn" '$1 == "pkg" && $2 == p { print $3; exit }' "$_cp_manifest")
    _inst_pv=${_inst_ver%-*}
    _staged_pv=${_staged_ver%-*}
    _vc=$(vercmp "$_staged_pv" "$_inst_pv" 2>/dev/null || echo 0)
    if [ "$_vc" -lt 0 ]; then
      _cp_older="$_cp_older${_cp_older:+, }$_pn (installed $_inst_ver, AUR built $_staged_ver)"
    fi
  done
  if [ -n "$_cp_older" ]; then
    refuse "staged AUR stock packages are older than the installed pkgver: $_cp_older. Retry install.sh --full-restore with a fresh clean build once the AUR offers all core packages at matching or newer pkgver."
  fi
}

arch_record_chroot_deps() { # STAGE MANIFEST INSTALL_REPOS KWIN_VER
  _dc_stage=$1 _dc_manifest=$2 _dc_irepos=$3 _dc_kwin_ver=$4
  _dc_toks=$TMP/restore/dep-tokens.txt
  _dc_local=$TMP/restore/chroot-local.tsv
  _dc_sync=$TMP/restore/chroot-sync.tsv
  _dc_raw=$TMP/restore/dep-lines.raw
  _dc_out=$TMP/restore/dep-lines.tsv

  printf 'kwin\n' >"$_dc_toks"
  _dc_kwin_desc=$CHROOT/var/lib/pacman/local/kwin-$_dc_kwin_ver/desc
  [ -r "$_dc_kwin_desc" ] || die "clean chroot kwin metadata is missing: $_dc_kwin_desc"
  awk '
    /^%DEPENDS%$/ { on = 1; next }
    /^%/ { on = 0 }
    on && NF {
      tok = $0
      sub(/[<>=].*$/, "", tok)
      if (tok != "") print tok
    }
  ' "$_dc_kwin_desc" >>"$_dc_toks"

  for _dc_f in "$_dc_stage"/*; do
    [ -e "$_dc_f" ] || continue
    case $_dc_f in *.pkg.tar | *.pkg.tar.*) : ;; *) continue ;; esac
    _dc_pinfo=$(arch_pkg_cat "$_dc_f" .PKGINFO) ||
      die "cannot read .PKGINFO from staged archive $_dc_f."
    printf '%s\n' "$_dc_pinfo" | awk '
      /^depend = / {
        tok = substr($0, 10)
        sub(/[<>=].*$/, "", tok)
        if (tok != "") print tok
      }
    ' >>"$_dc_toks"
  done

  find "$CHROOT/var/lib/pacman/local" -mindepth 2 -maxdepth 2 -name desc -exec awk '
    function flush_pkg() {
      if (name != "" && ver != "") printf "%s\t%s\t%s\n", name, ver, provs
      name = ""; ver = ""; provs = ""; sec = ""
    }
    FNR == 1 { flush_pkg() }
    /^%NAME%$/ { sec = "n"; next }
    /^%VERSION%$/ { sec = "v"; next }
    /^%PROVIDES%$/ { sec = "p"; next }
    /^%/ { sec = ""; next }
    NF {
      if (sec == "n") name = $0
      else if (sec == "v") ver = $0
      else if (sec == "p") {
        p = $0; sub(/=.*$/, "", p)
        if (p != "") provs = provs (provs == "" ? "" : " ") p
      }
    }
    END { flush_pkg() }
  ' {} + >"$_dc_local" || die "could not inspect clean chroot package metadata."

  # shellcheck disable=SC2086 # repo list splits on purpose in priority order
  LC_ALL=C pacman --config "$CHROOT_CONF" --dbpath "$CHROOT/var/lib/pacman" \
    -Sl $_dc_irepos >"$_dc_sync" ||
    die "could not list non-full sync repositories for build dependency snapshot."

  [ -s "$_dc_local" ] && [ -s "$_dc_sync" ] && [ -s "$_dc_toks" ] ||
    die "clean chroot build dependency metadata is incomplete."

  awk -v pkgs_skip="$PKGS" '
    BEGIN {
      n = split(pkgs_skip, sp, " ")
      for (i = 1; i <= n; i++) if (sp[i] != "") skip[sp[i]] = 1
      fidx = 0
      bad = 0
    }
    FNR == 1 { fidx++ }
    fidx == 1 {
      split($0, a, "\t")
      if (a[1] != "" && a[2] != "") {
        lver[a[1]] = a[2]
        np = split(a[3], ps, " ")
        for (i = 1; i <= np; i++) {
          if (ps[i] != "") prov[ps[i]] = prov[ps[i]] (prov[ps[i]] == "" ? "" : " ") a[1]
        }
      }
      next
    }
    fidx == 2 {
      split($0, a, " ")
      if (a[1] != "" && a[2] != "" && a[3] != "" && !(a[2] in srepo)) {
        srepo[a[2]] = a[1]
        sver[a[2]] = a[3]
      }
      next
    }
    fidx == 3 {
      tok = $0
      if (tok == "" || (tok in skip)) next
      if (tok in lver) {
        want[tok] = 1
      } else if (tok in prov) {
        no = split(prov[tok], owners, " ")
        for (i = 1; i <= no; i++) {
          if (owners[i] != "" && !(owners[i] in skip)) want[owners[i]] = 1
        }
      } else if (tok in srepo) {
        want_sync[tok] = 1
      } else {
        printf "unresolved build dependency token: %s\n", tok > "/dev/stderr"
        bad = 1
      }
    }
    END {
      if (bad) exit 1
      for (p in want) {
        if (!(p in srepo)) {
          printf "build dependency not found in non-full sync repos: %s\n", p > "/dev/stderr"
          exit 1
        }
        if (sver[p] != lver[p]) {
          printf "build dependency %s version mismatch: chroot %s != sync %s\n", p, lver[p], sver[p] > "/dev/stderr"
          exit 1
        }
        printf "dep\t%s\t%s\t%s\n", srepo[p], p, sver[p]
      }
      for (p in want_sync) {
        if (!(p in want)) printf "dep\t%s\t%s\t%s\n", srepo[p], p, sver[p]
      }
    }
  ' "$_dc_local" "$_dc_sync" "$_dc_toks" >"$_dc_raw" ||
    die "could not resolve build dependency snapshot from clean chroot."
  LC_ALL=C sort -u "$_dc_raw" >"$_dc_out" ||
    die "could not sort build dependency snapshot."

  [ -s "$_dc_out" ] || die "build dependency snapshot produced no entries."
  cat "$_dc_out" >>"$_dc_manifest"
}

arch_build_stock_chroot() {
  _rd=$TMP/restore
  _stage=$_rd/stage
  mkdir -p "$_rd" "$_stage" "$_rd/cache"
  chmod 700 "$_stage"
  ARCH_BUILD_MANIFEST=$_rd/build-manifest.tsv
  CHROOT_CONF=$_rd/chroot-pacman.conf
  _aur_dir=$_rd/aur-src
  rm -rf "$_aur_dir"
  mkdir -p "$_aur_dir"

  arch_write_chroot_conf "$(arch_conf)" "$CHROOT_CONF" "$_rd/cache/" "$_rd/chroot-pacman.log"

  if [ -n "$DEV_AUR_SRC" ]; then
    [ -d "$DEV_AUR_SRC" ] || die "PLASMA_FUSION_DEV_AUR_SRC directory is missing: $DEV_AUR_SRC"
    cp -a "$DEV_AUR_SRC/." "$_aur_dir/" || die "could not copy $DEV_AUR_SRC."
    if [ ! -f "$_aur_dir/PKGBUILD" ] && [ -f "$_aur_dir/plasma-fusion/PKGBUILD" ]; then
      cp -a "$_aur_dir/plasma-fusion/." "$_aur_dir/"
    fi
    arch_pkgbuild_verify "$_aur_dir"
  elif [ -z "$DEV_ARCH_BUILD_HOOK" ]; then
    # Authenticate packaging/arch/PKGBUILD from the GPG-signed release tarball verified against
    # SHA256SUMS.asc rather than fetching an unauthenticated AUR snapshot; extract only PKGBUILD
    # as a single regular file so no sibling scriptlets can enter the build directory.
    fetch_sums
    _tarball=$(fetch_asset "plasma-fusion-$PF_VERSION.tar.gz") || exit 1
    _pb_member="plasma-fusion-$PF_VERSION/packaging/arch/PKGBUILD"
    if has bsdtar; then
      bsdtar -xOf "$_tarball" "$_pb_member" >"$_aur_dir/PKGBUILD" 2>/dev/null
    else
      tar -xOzf "$_tarball" "$_pb_member" >"$_aur_dir/PKGBUILD" 2>/dev/null
    fi || die "could not extract $_pb_member from plasma-fusion-$PF_VERSION.tar.gz."
    [ -f "$_aur_dir/PKGBUILD" ] && [ ! -L "$_aur_dir/PKGBUILD" ] && [ -s "$_aur_dir/PKGBUILD" ] ||
      die "extracted $_pb_member from plasma-fusion-$PF_VERSION.tar.gz is empty or missing."
    arch_pkgbuild_verify "$_aur_dir"
  fi

  if [ -n "$DEV_ARCH_BUILD_HOOK" ]; then
    [ -x "$DEV_ARCH_BUILD_HOOK" ] ||
      die "PLASMA_FUSION_DEV_ARCH_BUILD_HOOK is not executable: $DEV_ARCH_BUILD_HOOK"
    "$DEV_ARCH_BUILD_HOOK" --conf "$CHROOT_CONF" --stage "$_stage" \
      --manifest "$ARCH_BUILD_MANIFEST" --aur-src "$_aur_dir" ||
      die "stock build hook failed; nothing on the host was changed."
  else
    mkdir -p "$_rd/gnupg" && chmod 700 "$_rd/gnupg"
    printf '%s\n' "$KEY_ASC" >"$_rd/release-key.asc"
    _kfps=$(GNUPGHOME=$_rd/gnupg gpg --batch --with-colons --show-keys "$_rd/release-key.asc" 2>/dev/null |
      awk -F: '$1 == "pub" { p = 1; next } $1 == "fpr" && p { print $10; p = 0 }' | paste -sd' ' -)
    [ "$_kfps" = "$KEY_FP" ] ||
      refuse "the embedded release key does not match $KEY_FP (got: ${_kfps:-none})."

    _makedeps=$(arch_pkgbuild_array_words "$_aur_dir/PKGBUILD" makedepends | paste -sd' ' -)
    CHROOT=$($SUDO mktemp -d /var/tmp/pf-arch-chroot.XXXXXX) ||
      die "could not create clean chroot in /var/tmp."
    $SUDO chmod 755 "$CHROOT"
    $SUDO mkdir -p "$CHROOT/var/lib/pacman" "$CHROOT/var/cache/pacman/pkg" "$CHROOT/etc" \
      "$CHROOT/etc/pacman.d/gnupg" "$CHROOT/tmp" "$CHROOT/var/log" "$CHROOT/dev" "$CHROOT/proc" \
      "$CHROOT/sys" "$CHROOT/build"
    $SUDO chmod 1777 "$CHROOT/tmp"
    if [ -e /etc/resolv.conf ]; then
      $SUDO cp -L /etc/resolv.conf "$CHROOT/etc/resolv.conf" 2>/dev/null ||
        $SUDO cp /etc/resolv.conf "$CHROOT/etc/resolv.conf" 2>/dev/null || true
    fi
    arch_write_chroot_conf "$(arch_conf)" "$CHROOT_CONF" "$CHROOT/var/cache/pacman/pkg/" "$_rd/chroot-pacman.log"
    arch_write_chroot_conf "$(arch_conf)" "$_rd/chroot-inner-pacman.conf" \
      "/var/cache/pacman/pkg/" "/var/log/pacman.log" "/etc/pacman.d/gnupg/"
    $SUDO cp -- "$_rd/chroot-inner-pacman.conf" "$CHROOT/etc/pacman.conf"

    say "Step 1: bootstrapping clean chroot (excluding [$RESTORE_SECTION]) and building stock packages"
    $SUDO pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" \
      -Sy </dev/null || die "could not sync clean chroot databases."
    # shellcheck disable=SC2086 # package list splits on purpose
    $SUDO pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" \
      -S --needed --noconfirm base base-devel git kwin $_makedeps </dev/null ||
      die "could not install stock build dependencies into clean chroot."

    : >"$ARCH_BUILD_MANIFEST"
    for _r in $CHROOT_REPOS; do
      _db="$CHROOT/var/lib/pacman/sync/$_r.db"
      [ -f "$_db" ] || die "sync database for [$_r] is missing in clean chroot."
      _sha=$(sha256sum "$_db" | awk '{print $1}')
      printf 'repo\t%s\t%s\n' "$_r" "$_sha" >>"$ARCH_BUILD_MANIFEST"
    done
    _kwin_repo='' _kwin_ver='' _install_repos=''
    for _r in $CHROOT_REPOS; do
      _r_usage=$(pacman-conf --config "$CHROOT_CONF" -r "$_r" Usage 2>/dev/null) ||
        die "could not inspect Usage for repository [$_r] in $CHROOT_CONF."
      if [ -n "$_r_usage" ]; then
        printf '%s\n' "$_r_usage" |
          awk '{ for (i = 1; i <= NF; i++) if ($i == "Install" || $i == "All") { ok = 1; exit } } END { exit !ok }' ||
          continue
      fi
      _install_repos="${_install_repos:+$_install_repos }$_r"
      if [ -z "$_kwin_repo" ]; then
        _si=$(LC_ALL=C pacman --config "$CHROOT_CONF" --dbpath "$CHROOT/var/lib/pacman" -Si "$_r/kwin" 2>/dev/null || true)
        if [ -n "$_si" ]; then
          _kwin_ver=$(printf '%s\n' "$_si" | awk '/^Version[[:space:]]*:/ { print $3; exit }')
          if [ -n "$_kwin_ver" ]; then
            _kwin_repo=$_r
          fi
        fi
      fi
    done
    [ -n "$_kwin_repo" ] && [ -n "$_kwin_ver" ] ||
      die "stock kwin was not found in non-full sync repositories."
    [ "$(LC_ALL=C pacman --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" -Qq kwin 2>/dev/null || true)" = kwin ] ||
      die "clean chroot did not install stock kwin."
    [ "$(LC_ALL=C pacman --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" -Q kwin 2>/dev/null || true)" = "kwin $_kwin_ver" ] ||
      die "clean chroot kwin version mismatch (expected $_kwin_ver)."
    printf 'kwin_repo\t%s\n' "$_kwin_repo" >>"$ARCH_BUILD_MANIFEST"
    printf 'kwin_ver\t%s\n' "$_kwin_ver" >>"$ARCH_BUILD_MANIFEST"

    if [ -z "$DEV_AUR_SRC" ]; then
      $SUDO cp -- "$_aur_dir/PKGBUILD" "$CHROOT/build/PKGBUILD"
      $SUDO cp -- "$_rd/release-key.asc" "$CHROOT/build/.release-key.asc"
    else
      $SUDO cp -a "$_aur_dir/." "$CHROOT/build/"
    fi
    _jobs=$(nproc 2>/dev/null || echo 1)
    _bcmd='export HOME=/home/builder PKGDEST=/build MAKEFLAGS="-j'"$_jobs"'"'
    _bcmd="$_bcmd"'; if [ -f /build/.release-key.asc ]; then export GNUPGHOME=/home/builder/.gnupg; rm -rf "$GNUPGHOME" && mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME" && gpg --batch --import /build/.release-key.asc >/dev/null 2>&1 || exit 1; fi'
    _bcmd="$_bcmd"'; cd /build && makepkg --noconfirm --noprogressbar'
    arch_chroot_run_as_builder "$_bcmd"

    _staged_any=0
    for _built in "$CHROOT"/build/*.pkg.tar*; do
      [ -e "$_built" ] || continue
      case $_built in
        *.sig | */plasma-fusion-debug-*) continue ;;
        *.pkg.tar | *.pkg.tar.*)
          $SUDO cp -- "$_built" "$_stage/${_built##*/}" || die "failed to stage $_built."
          $SUDO chown "$(id -u):$(id -g)" "$_stage/${_built##*/}"
          chmod 644 "$_stage/${_built##*/}"
          _staged_any=1 ;;
      esac
    done
    [ "$_staged_any" = 1 ] || die "makepkg produced no staged packages in clean chroot."
    arch_record_chroot_deps "$_stage" "$ARCH_BUILD_MANIFEST" "$_install_repos" "$_kwin_ver"
  fi

  arch_verify_staged_packages "$_stage" "$ARCH_BUILD_MANIFEST"
  arch_check_staged_pkgver "$ARCH_BUILD_MANIFEST"
}

arch_restore_src_supports_pkgs() {
  _rs_file=$1
  [ -r "$_rs_file" ] || return 1
  for _rs_pkg in $PKGS; do
    grep -Fq "\"$_rs_pkg\"" "$_rs_file" || return 1
  done
}

arch_compile_restore_helper() {
  if [ -n "$DEV_ARCH_RESTORE_HELPER" ]; then
    [ -x "$DEV_ARCH_RESTORE_HELPER" ] ||
      die "PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER is not executable: $DEV_ARCH_RESTORE_HELPER"
    ARCH_RESTORE_HELPER=$DEV_ARCH_RESTORE_HELPER
    return 0
  fi

  _src=''
  if [ -n "$DEV_ARCH_RESTORE_SRC" ]; then
    [ -r "$DEV_ARCH_RESTORE_SRC" ] ||
      die "PLASMA_FUSION_DEV_ARCH_RESTORE_SRC is not readable: $DEV_ARCH_RESTORE_SRC"
    _src=$DEV_ARCH_RESTORE_SRC
  elif arch_restore_src_supports_pkgs "$TEST_ROOT$SYS_TOOLS/arch-full-restore.c"; then
    _src=$TEST_ROOT$SYS_TOOLS/arch-full-restore.c
  else
    fetch_sums
    _src=$(fetch_asset arch-full-restore.c) || exit 1
    arch_restore_src_supports_pkgs "$_src" ||
      die "release arch-full-restore.c does not match the release package set ($PKGS)."
  fi

  mkdir -p "$TMP/restore"
  ARCH_RESTORE_HELPER=$TMP/restore/pf-arch-restore
  if has cc || has gcc; then
    _hc=$(command -v cc 2>/dev/null || command -v gcc)
    "$_hc" -std=c11 -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 \
      -fstack-protector-strong -fstack-clash-protection -fPIE -pie -Wl,-z,relro,-z,now \
      -Wall -Wextra -o "$ARCH_RESTORE_HELPER" "$_src" -lalpm ||
      die "failed to compile arch-full-restore.c against host libalpm."
    chmod 755 "$ARCH_RESTORE_HELPER"
    return 0
  fi

  if [ -z "${CHROOT:-}" ]; then
    _rd=$TMP/restore
    mkdir -p "$_rd"
    CHROOT_CONF=$_rd/chroot-pacman.conf
    CHROOT=$($SUDO mktemp -d /var/tmp/pf-arch-chroot.XXXXXX) ||
      die "could not create compiler chroot in /var/tmp."
    $SUDO chmod 755 "$CHROOT"
    $SUDO mkdir -p "$CHROOT/var/lib/pacman" "$CHROOT/var/cache/pacman/pkg" "$CHROOT/etc" \
      "$CHROOT/etc/pacman.d/gnupg" "$CHROOT/tmp" "$CHROOT/var/log"
    $SUDO chmod 1777 "$CHROOT/tmp"
    arch_write_chroot_conf "$(arch_conf)" "$CHROOT_CONF" "$CHROOT/var/cache/pacman/pkg/" "$_rd/chroot-pacman.log"
    $SUDO pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" \
      -Sy </dev/null || die "could not sync minimal compiler chroot databases."
    $SUDO pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman" \
      -S --needed --noconfirm base gcc binutils </dev/null ||
      die "could not install gcc and binutils into minimal compiler chroot."
  fi

  $SUDO mkdir -p "$CHROOT/host/usr/include" "$CHROOT/host/usr/lib" "$CHROOT/in" "$CHROOT/out"
  $SUDO ln -sfn usr/lib "$CHROOT/host/lib"
  $SUDO ln -sfn usr/lib "$CHROOT/host/lib64"
  $SUDO cp -- "$_src" "$CHROOT/in/arch-full-restore.c"
  _host_inc=$TEST_ROOT/usr/include
  _host_lib=$TEST_ROOT/usr/lib
  [ -d "$_host_inc" ] || _host_inc=/usr/include
  [ -d "$_host_lib" ] || _host_lib=/usr/lib

  _compiled=0
  if $SUDO mount --bind "$_host_inc" "$CHROOT/host/usr/include" 2>/dev/null; then
    CHROOT_MOUNTS="$CHROOT/host/usr/include${CHROOT_MOUNTS:+ $CHROOT_MOUNTS}"
    $SUDO mount --make-private "$CHROOT/host/usr/include" 2>/dev/null || true
    if $SUDO mount -o remount,ro,bind "$CHROOT/host/usr/include" 2>/dev/null &&
       $SUDO mount --bind "$_host_lib" "$CHROOT/host/usr/lib" 2>/dev/null; then
      CHROOT_MOUNTS="$CHROOT/host/usr/lib $CHROOT_MOUNTS"
      $SUDO mount --make-private "$CHROOT/host/usr/lib" 2>/dev/null || true
      if $SUDO mount -o remount,ro,bind "$CHROOT/host/usr/lib" 2>/dev/null; then
        $SUDO chroot "$CHROOT" /usr/bin/gcc --sysroot=/host -Wl,-rpath-link,/host/usr/lib \
          -std=c11 -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 \
          -fstack-protector-strong -fstack-clash-protection -fPIE -pie -Wl,-z,relro,-z,now \
          -Wall -Wextra -o /out/pf-arch-restore /in/arch-full-restore.c -lalpm &&
          _compiled=1
      fi
    fi
    arch_chroot_unmount_vfs
  fi
  if [ "$_compiled" != 1 ]; then
    has unshare || die "cannot bind-mount host sysroot or unshare to compile arch-full-restore.c."
    # shellcheck disable=SC2016 # inner /bin/sh expands positional parameters
    $SUDO unshare -U -m -r /bin/sh -c '
      mount --bind "$2" "$1/host/usr/include" &&
      mount -o remount,ro,bind "$1/host/usr/include" &&
      mount --bind "$3" "$1/host/usr/lib" &&
      mount -o remount,ro,bind "$1/host/usr/lib" &&
      exec chroot "$1" /usr/bin/gcc --sysroot=/host -Wl,-rpath-link,/host/usr/lib \
        -std=c11 -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 \
        -fstack-protector-strong -fstack-clash-protection -fPIE -pie -Wl,-z,relro,-z,now \
        -Wall -Wextra -o /out/pf-arch-restore /in/arch-full-restore.c -lalpm
    ' sh "$CHROOT" "$_host_inc" "$_host_lib" ||
      die "failed to compile arch-full-restore.c against host sysroot."
  fi
  cp -- "$CHROOT/out/pf-arch-restore" "$ARCH_RESTORE_HELPER" ||
    die "could not retrieve compiled helper from $CHROOT/out."
  chmod 755 "$ARCH_RESTORE_HELPER"
}

arch_gpg_key_state() { # GPGDIR FP: returns 0 present, 1 absent, 2 inspection error
  _gk_dir=$1 _gk_fp=$2
  $SUDO test -d "$_gk_dir" >/dev/null 2>&1 || return 2
  _gk_out=$($SUDO gpg --homedir "$_gk_dir" --no-permission-warning --no-auto-check-trustdb --batch \
    --with-colons --list-keys 2>/dev/null) || return 2
  printf '%s\n' "$_gk_out" |
    awk -F: -v fp="$_gk_fp" '$1 == "fpr" && $10 == fp { found = 1; exit } END { exit !found }'
}

arch_remove_pacman_section() {
  _rs_conf=$(arch_conf)
  _rs_sec=$RESTORE_SECTION
  mkdir -p "$TMP/restore" || {
    warn "cannot create temporary directory in $TMP."
    return 1
  }
  _rs_orig=$TMP/restore/pacman.conf.before
  _rs_new=$TMP/restore/pacman.conf.after
  _rs_now=$TMP/restore/pacman.conf.now
  $SUDO cat "$_rs_conf" >"$_rs_orig" || {
    warn "could not read $_rs_conf for section removal."
    return 1
  }
  _rs_sha_orig=$(sha256sum <"$_rs_orig" 2>/dev/null || true)
  [ -n "$_rs_sha_orig" ] || {
    warn "could not checksum $_rs_conf snapshot."
    return 1
  }
  _rs_old=$(arch_pc "$_rs_orig" --repo-list 2>/dev/null) || {
    warn "could not read repository list from $_rs_conf."
    return 1
  }
  _rs_db_raw=$(arch_pc "$_rs_orig" DBPath 2>/dev/null) || {
    warn "could not read DBPath from $_rs_conf."
    return 1
  }
  _rs_dbpath=$(printf '%s\n' "$_rs_db_raw" | head -n 1)
  _rs_dbpath=${_rs_dbpath:-$TEST_ROOT/var/lib/pacman/}
  _rs_dbpath=${_rs_dbpath%/}

  if ! printf '%s\n' "$_rs_old" | grep -qxF -- "$_rs_sec"; then
    if ! $SUDO rm -f -- "$_rs_dbpath/sync/$_rs_sec.db" "$_rs_dbpath/sync/$_rs_sec.db.sig" \
      "$_rs_dbpath/sync/$_rs_sec.files" "$_rs_dbpath/sync/$_rs_sec.files.sig"; then
      warn "could not remove stale sync database files for [$_rs_sec] in $_rs_dbpath/sync."
      return 1
    fi
    return 0
  fi

  [ "$(printf '%s\n' "$_rs_old" | grep -cxF -- "$_rs_sec")" = 1 ] || {
    warn "$_rs_conf defines [$_rs_sec] more than once; leaving $_rs_conf untouched."
    return 1
  }
  _rs_srvs=$(arch_pc "$_rs_orig" -r "$_rs_sec" Server 2>/dev/null) || {
    warn "could not read Server entries for [$_rs_sec] from $_rs_conf."
    return 1
  }
  _rs_srv_ok=0
  if [ -n "$_rs_srvs" ]; then
    _rs_srv_ok=1
    while IFS= read -r _rs_sline; do
      [ -n "$_rs_sline" ] || continue
      if ! arch_server_is_full "$_rs_sline"; then
        _rs_srv_ok=0
        break
      fi
    done <<EOF
$_rs_srvs
EOF
  fi
  if [ "$_rs_srv_ok" != 1 ]; then
    warn "[$_rs_sec] in $_rs_conf does not point to a Plasma Fusion full repository; leaving $_rs_conf untouched."
    return 1
  fi
  _rs_want=$(printf '%s\n' "$_rs_old" | grep -vxF -- "$_rs_sec" || true)
  [ -n "$_rs_want" ] || {
    warn "removing [$_rs_sec] would leave no repositories in $_rs_conf; leaving $_rs_conf untouched."
    return 1
  }

  if ! awk -v target="[$_rs_sec]" '
    BEGIN { skip = 0; seen = 0 }
    {
      trimmed = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", trimmed)
      if (trimmed ~ /^\[[^][]+\]$/) {
        if (trimmed == target) {
          skip = 1
          seen = 1
          next
        }
        if (skip) skip = 0
      }
      if (skip) next
      print $0
    }
    END { if (!seen) exit 2 }
  ' "$_rs_orig" >"$_rs_new"; then
    warn "could not locate [$_rs_sec] directly in $_rs_conf; leaving $_rs_conf untouched."
    return 1
  fi

  _rs_check=$(arch_pc "$_rs_new" --repo-list 2>/dev/null || true)
  if [ "$_rs_check" != "$_rs_want" ]; then
    warn "removing [$_rs_sec] produced unexpected repository order; leaving $_rs_conf untouched."
    return 1
  fi

  _rs_dir=${_rs_conf%/*}
  _rs_mode=$(stat -c '%a' "$_rs_conf" 2>/dev/null || echo 644)
  _rs_owner=$(stat -c '%u:%g' "$_rs_conf" 2>/dev/null || true)
  _rs_tmp=$($SUDO mktemp "$_rs_dir/.pacman.conf.XXXXXX") || {
    warn "could not create temporary file in $_rs_dir."
    return 1
  }
  if ! $SUDO tee "$_rs_tmp" >/dev/null <"$_rs_new" ||
     ! $SUDO chmod "$_rs_mode" "$_rs_tmp" ||
     { [ -n "$_rs_owner" ] && ! $SUDO chown "$_rs_owner" "$_rs_tmp" 2>/dev/null; }; then
    $SUDO rm -f -- "$_rs_tmp" 2>/dev/null || true
    warn "could not prepare updated $_rs_conf."
    return 1
  fi
  _rs_sha_live=''
  if $SUDO cat "$_rs_conf" >"$_rs_now" 2>/dev/null; then
    _rs_sha_live=$(sha256sum <"$_rs_now" 2>/dev/null || true)
  fi
  if [ -z "$_rs_sha_orig" ] || [ "$_rs_sha_live" != "$_rs_sha_orig" ]; then
    $SUDO rm -f -- "$_rs_tmp" 2>/dev/null || true
    warn "$_rs_conf changed concurrently while removing [$_rs_sec]; leaving $_rs_conf untouched so a retry uses the newer file."
    return 1
  fi
  if ! $SUDO mv -f "$_rs_tmp" "$_rs_conf"; then
    $SUDO rm -f -- "$_rs_tmp" 2>/dev/null || true
    warn "could not atomically update $_rs_conf."
    return 1
  fi

  _rs_live=$(arch_pc "$_rs_conf" --repo-list 2>/dev/null || true)
  if [ "$_rs_live" != "$_rs_want" ]; then
    warn "live pacman-conf verification failed after updating $_rs_conf."
    return 1
  fi
  if ! $SUDO rm -f -- "$_rs_dbpath/sync/$_rs_sec.db" "$_rs_dbpath/sync/$_rs_sec.db.sig" \
    "$_rs_dbpath/sync/$_rs_sec.files" "$_rs_dbpath/sync/$_rs_sec.files.sig"; then
    warn "could not remove sync database files for [$_rs_sec] in $_rs_dbpath/sync."
    return 1
  fi
  return 0
}

arch_cleanup_restore_state() {
  _cl_rem=''
  if [ "$RESTORE_SECTION_MANAGED" = mismatch ]; then
    warn "[$RESTORE_SECTION] in $(arch_conf) does not point to a Plasma Fusion full repository; leaving $(arch_conf) untouched."
    _cl_rem="resolve or remove [$RESTORE_SECTION] in $(arch_conf)"
    [ "$RESTORE_KEY_MANAGED" != added ] || _cl_rem="$_cl_rem, remove repository key $RESTORE_KEY_FP"
    _cl_rem="$_cl_rem, then re-run install.sh --full-restore"
    die "Step 5 cleanup stopped before removing $(full_restore_file). Remaining steps: $_cl_rem."
  elif [ "$RESTORE_SECTION_MANAGED" = added ]; then
    if ! arch_remove_pacman_section; then
      _cl_rem="remove [$RESTORE_SECTION] from $(arch_conf)"
      [ "$RESTORE_KEY_MANAGED" != added ] || _cl_rem="$_cl_rem, remove repository key $RESTORE_KEY_FP"
      _cl_rem="$_cl_rem, then re-run install.sh --full-restore"
      die "Step 5 cleanup stopped before removing $(full_restore_file). Remaining steps: $_cl_rem."
    fi
  fi

  if [ "$RESTORE_KEY_MANAGED" = added ]; then
    _cl_gpg_raw=$(arch_pc "$(arch_conf)" GPGDir 2>/dev/null) ||
      die "Step 5 cleanup could not read GPGDir from $(arch_conf); $(full_restore_file) is kept. Remaining steps: remove key $RESTORE_KEY_FP (sudo pacman-key --delete $RESTORE_KEY_FP) and re-run install.sh --full-restore."
    _cl_gpg=$(printf '%s\n' "$_cl_gpg_raw" | head -n 1)
    _cl_gpg=${_cl_gpg:-$TEST_ROOT/etc/pacman.d/gnupg/}
    _ks_rc=0
    arch_gpg_key_state "$_cl_gpg" "$RESTORE_KEY_FP" || _ks_rc=$?
    if [ "$_ks_rc" = 2 ]; then
      die "Step 5 cleanup could not inspect repository keyring $_cl_gpg for key $RESTORE_KEY_FP; $(full_restore_file) is kept. Remaining steps: remove key $RESTORE_KEY_FP (sudo pacman-key --delete $RESTORE_KEY_FP) and re-run install.sh --full-restore."
    elif [ "$_ks_rc" = 0 ]; then
      _pk_ok=1
      if [ -n "$TEST_ROOT" ] || [ "${_cl_gpg%/}" != /etc/pacman.d/gnupg ]; then
        $SUDO pacman-key --config "$(arch_conf)" --gpgdir "$_cl_gpg" --delete "$RESTORE_KEY_FP" >/dev/null 2>&1 || _pk_ok=0
      else
        $SUDO pacman-key --delete "$RESTORE_KEY_FP" >/dev/null 2>&1 || _pk_ok=0
      fi
      _ks_after=0
      arch_gpg_key_state "$_cl_gpg" "$RESTORE_KEY_FP" || _ks_after=$?
      if [ "$_pk_ok" != 1 ] || [ "$_ks_after" != 1 ]; then
        die "Step 5 cleanup failed to delete or re-verify repository key $RESTORE_KEY_FP in $_cl_gpg; $(full_restore_file) is kept. Remaining steps: remove key $RESTORE_KEY_FP (sudo pacman-key --delete $RESTORE_KEY_FP) and re-run install.sh --full-restore."
      fi
    fi
  fi

  if [ -n "$RESTORE_BACKUP" ]; then
    _rdir_prefix=$TEST_ROOT/var/lib/plasma-fusion/
    case $RESTORE_BACKUP in
      */../* | */..) : ;;
      "$_rdir_prefix"[!/]*) $SUDO rm -f -- "$RESTORE_BACKUP" || die "could not remove backup $RESTORE_BACKUP; $(full_restore_file) is kept." ;;
    esac
  fi

  _cl_rf=$(full_restore_file)
  $SUDO rm -f -- "$_cl_rf" || die "could not remove restore record $_cl_rf."
  if $SUDO test -e "$_cl_rf" 2>/dev/null; then
    die "restore record $_cl_rf still exists after deletion."
  fi
}

arch_pkg_has_xdata_set() {
  _xd_pkg=$1 _xd_ver=$2
  _xd_db_raw=$(arch_pc "$(arch_conf)" DBPath 2>/dev/null) ||
    die "could not read DBPath from $(arch_conf) while checking package metadata."
  _xd_db=$(printf '%s\n' "$_xd_db_raw" | head -n 1)
  _xd_db=${_xd_db:-$TEST_ROOT/var/lib/pacman/}
  _xd_desc=${_xd_db%/}/local/$_xd_pkg-$_xd_ver/desc
  # sudo exits 1 when it denies the read, the same status as "no match". Print a marker
  # so a failed read or missing desc stops cleanup rather than looking like absent set=.
  _xd_seen=$($SUDO awk '
    /^%XDATA%$/ { on = 1; next }
    /^%/ { on = 0 }
    on && /^set=/ { print "set"; exit }
  ' "$_xd_desc" 2>/dev/null) ||
    die "could not read installed package metadata $_xd_desc; $(full_restore_file) is kept."
  [ "$_xd_seen" = set ]
}

arch_handle_pending_record() { # MODE: restore | uninstall
  _hp_mode=$1
  arch_resolve_restore_target run
  if [ "$RESTORE_HAS_ARCH_RECORD" != 1 ]; then
    if [ "$_hp_mode" = restore ]; then
      say "the full profile is not installed (this system runs the stock profile); nothing to do."
      exit 0
    fi
    _hp_kq=$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)
    if [ -n "$(pf_installed plasma-fusion)" ] || [ "$_hp_kq" != kwin ]; then
      if [ "$_hp_kq" != kwin ]; then
        die "no Arch full-profile restore record ($(full_restore_file)) was found and stock kwin is missing (found: $(LC_ALL=C pacman -Q kwin 2>/dev/null || echo absent)). Restore stock kwin first (e.g. sudo pacman -Syu kwin), then re-run install.sh uninstall."
      fi
      die "no Arch full-profile restore record ($(full_restore_file)) was found while Plasma Fusion is still installed; re-run install.sh uninstall."
    fi
    say "Plasma Fusion is not installed; nothing to do."
    exit 0
  fi

  _hp_kwin_q=$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)
  _hp_kwin_full=$(LC_ALL=C pacman -Q kwin 2>/dev/null || true)
  _hp_kf=$(pf_installed kwin-fusion)
  _hp_meta=$(pf_installed plasma-fusion-full)
  _hp_bad=''

  [ "$_hp_kwin_q" = kwin ] || _hp_bad="kwin is ${_hp_kwin_full:-missing} (not stock kwin)"
  [ -z "$_hp_kf" ] || _hp_bad="${_hp_bad:+$_hp_bad; }kwin-fusion ($_hp_kf) is still installed"
  [ -z "$_hp_meta" ] || _hp_bad="${_hp_bad:+$_hp_bad; }plasma-fusion-full ($_hp_meta) is still installed"
  [ ! -e "$TEST_ROOT/usr/share/plasma-fusion/full-profile" ] ||
    _hp_bad="${_hp_bad:+$_hp_bad; }/usr/share/plasma-fusion/full-profile is still present"

  _hp_cnt=0 _hp_missing='' _hp_state=''
  for _pn in $PKGS; do
    _pv=$(pf_installed "$_pn")
    _hp_state="$_hp_state  $_pn: ${_pv:-absent}
"
    if [ -z "$_pv" ]; then
      _hp_missing="${_hp_missing:+$_hp_missing }$_pn"
      continue
    fi
    _hp_cnt=$((_hp_cnt + 1))
    _prel=${_pv##*-}
    case $_prel in
      '' | *[!0-9]*) _hp_bad="${_hp_bad:+$_hp_bad; }$_pn ($_pv) has non-numeric pkgrel" ;;
      *) [ "$_prel" -le 99 ] || _hp_bad="${_hp_bad:+$_hp_bad; }$_pn ($_pv) is still a full build" ;;
    esac
    if arch_pkg_has_xdata_set "$_pn" "$_pv"; then
      _hp_bad="${_hp_bad:+$_hp_bad; }$_pn ($_pv) still carries xdata set="
    fi
  done
  _dbg=$(pf_installed plasma-fusion-debug)

  _hp_restored=0
  if [ "$_hp_cnt" -eq 0 ] && [ -z "$_dbg" ]; then
    : # Clean uninstalled state awaiting cleanup.
  elif [ "$_hp_cnt" -eq 8 ] || { [ "$_hp_cnt" -eq 7 ] && [ "$_hp_missing" = plasma-fusion-launcherentry ]; }; then
    # Accept both the current 8-package restored set and a validated legacy 7-package restore from
    # an earlier release that pre-dates plasma-fusion-launcherentry.
    _hp_restored=1
    if [ "$_hp_kwin_q" = kwin ] && [ -n "$_hp_kwin_full" ]; then
      _hp_kwin_up=$(upstream_of "${_hp_kwin_full#kwin }")
      _nav_path=$TEST_ROOT/usr/share/plasma-fusion/built-against/navigation
      if [ ! -r "$_nav_path" ]; then
        _hp_bad="${_hp_bad:+$_hp_bad; }$_nav_path is missing"
      elif ! _nav_k=$(arch_nav_kwin_ver <"$_nav_path"); then
        _hp_bad="${_hp_bad:+$_hp_bad; }built-against/navigation has missing, empty, or duplicate kwin= line"
      else
        case $_nav_k in *.pf*) _hp_bad="${_hp_bad:+$_hp_bad; }built-against/navigation records fork KWin '$_nav_k'" ;; esac
        [ "$_nav_k" = "$_hp_kwin_up" ] ||
          _hp_bad="${_hp_bad:+$_hp_bad; }built-against/navigation has kwin=$_nav_k, expected $_hp_kwin_up"
      fi
    fi
  else
    _hp_bad="${_hp_bad:+$_hp_bad; }only $_hp_cnt of 8 plasma-fusion packages are installed${_dbg:+ (plasma-fusion-debug $_dbg present)}"
  fi

  if [ -n "$_hp_bad" ]; then
    say "pending Arch restore record $(full_restore_file) found, and the system is NOT in a clean stock state: $_hp_bad."
    say "Current package state:"
    printf '  kwin: %s\n  kwin-fusion: %s\n  plasma-fusion-full: %s\n%s' \
      "${_hp_kwin_full:-absent}" "${_hp_kf:-absent}" "${_hp_meta:-absent}" "$_hp_state" >&2
    say "Do NOT start Plasma while kwin is missing or the swap is incomplete. [$(printf '%s' "$RESTORE_SECTION")], the repository key, and $(full_restore_file) stay intact."
    _hp_rerun='--full-restore'
    [ "$_hp_mode" != uninstall ] || _hp_rerun='uninstall --package-only'
    say "Recover stock kwin and complete the transaction from TTY/SSH (e.g. inspect /var/log/pacman.log, fix the repository/package error, and run sudo pacman -Syu kwin or reinstall stock packages), then re-run install.sh $_hp_rerun."
    exit 1
  fi

  if [ "$_hp_mode" = uninstall ] && [ "$_hp_restored" -eq 1 ]; then
    refuse "pending Arch full-profile cleanup from an earlier restore was found (stock kwin and the restored Plasma Fusion packages are installed). Run 'install.sh --full-restore' to finish cleanup first, then re-run 'install.sh uninstall'."
  fi

  arch_cleanup_restore_state
  say "Pending Arch full-profile cleanup finished; $(full_restore_file) removed."
  exit 0
}

undo_system_looks() {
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
}

arch_uninstall_uses_full_flow() {
  [ "$LANE" = aur ] && {
    full_meta_installed || kwin_is_fork || arch_has_readable_record ||
      { full_record_hidden && { [ -z "$(pf_installed plasma-fusion)" ] ||
        [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)" != kwin ]; }; }
  }
}

arch_full_restore_run() {
  _fr_full=0
  if full_meta_installed || kwin_is_fork; then _fr_full=1; fi
  if [ "$_fr_full" = 1 ]; then
    arch_resolve_restore_target dry
    say "Plan:"
    echo "  Step 1: build stock packages ($PKGS) from the signed release PKGBUILD in a clean chroot excluding [$RESTORE_SECTION], verify built-against/navigation and check pkgver >= installed (before stopping Plasma)" >&2
    echo "  keep Plasma stopped during the swap and verification (refuses if run inside a graphical session)" >&2
    echo "  Steps 2-4: run pf-arch-restore --mode restore (one libalpm transaction excluding [$RESTORE_SECTION]: remove plasma-fusion-full and kwin-fusion, install stock kwin, upgrade held plasma members + sysupgrade, install the staged stock packages)" >&2
    echo "  Step 5: verify stock state, then remove [$RESTORE_SECTION] (if added), repository key (if added), and /var/lib/plasma-fusion/full-restore.txt last" >&2
    if full_record_hidden; then
      echo "  note: /var/lib/plasma-fusion is root-only; sudo reads full-restore.txt after consent" >&2
    fi
    echo "  note: if KWin's upstream version changes, run plasma-fusion update in your next Plasma session" >&2
    [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
    if arch_in_graphical_session; then
      refuse "Plasma must be stopped during Arch --full-restore, and stopping it from inside the desktop would kill this terminal. Log out, switch to a TTY (Ctrl+Alt+F3) or SSH, and run this command there."
    fi
    consent
    $SUDO -v || die "sudo failed."
    arch_resolve_restore_target run
    _fr_kwin_was=$(full_kwin_version)
    arch_check_restore_prereqs restore
    arch_refuse_xfercommand
    arch_build_stock_chroot
    arch_compile_restore_helper
    arch_stop_plasma
    _fr_rc=0
    if [ -n "$TEST_ROOT" ]; then
      $SUDO "$ARCH_RESTORE_HELPER" --mode restore --config "$(arch_conf)" \
        --exclude-repo "$RESTORE_SECTION" --manifest "$ARCH_BUILD_MANIFEST" \
        --root "$TEST_ROOT" || _fr_rc=$?
    else
      $SUDO "$ARCH_RESTORE_HELPER" --mode restore --config "$(arch_conf)" \
        --exclude-repo "$RESTORE_SECTION" --manifest "$ARCH_BUILD_MANIFEST" || _fr_rc=$?
    fi
    if [ "$_fr_rc" = 4 ]; then
      say "repository snapshots or repository order changed between Step 1 build and transaction lock; no packages were changed (host sync databases may have been refreshed). Re-run install.sh --full-restore from a fresh clean build, and start your display manager or log back into Plasma if this run stopped it."
      exit 3
    elif [ "$_fr_rc" = 3 ]; then
      say "Arch --full-restore was refused before changing any package (no packages were changed; host sync databases may have been refreshed). Start your display manager or log back into Plasma if this run stopped it."
      exit 3
    elif [ "$_fr_rc" != 0 ]; then
      if ! full_meta_installed && ! kwin_is_fork &&
         [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)" != kwin ]; then
        die "Arch --full-restore stopped (exit $_fr_rc) with stock kwin absent. Keep [$RESTORE_SECTION], the repository key, and $(full_restore_file) intact; inspect /var/log/pacman.log and recover stock kwin (e.g. sudo pacman -Syu kwin or reinstall stock packages) before starting Plasma, then re-run install.sh --full-restore."
      fi
      die "Arch --full-restore stopped (exit $_fr_rc). Keep [$RESTORE_SECTION], the repository key, and $(full_restore_file) intact, resolve the error above before starting Plasma, and re-run install.sh --full-restore."
    fi
    [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)" = kwin ] ||
      die "expected stock kwin after restore, found $(LC_ALL=C pacman -Q kwin 2>/dev/null || echo missing); keeping recovery state intact."
    arch_cleanup_restore_state
    _fr_kwin_now=$(full_kwin_version)
    if [ -n "$_fr_kwin_was" ] && [ -n "$_fr_kwin_now" ] &&
       [ "$(upstream_of "$_fr_kwin_was")" != "$(upstream_of "$_fr_kwin_now")" ]; then
      say "KWin $(upstream_of "$_fr_kwin_was") is now stock $(upstream_of "$_fr_kwin_now"): in your next Plasma session, run: plasma-fusion update (until then a login is in safe mode: KDE's own lock screen and desktop, the Aurorae title bars)."
    fi
    say "Plasma Fusion now runs on stock KWin (the core packages stay installed). Start your display manager or log back into Plasma."
    exit 0
  fi

  say "Plan:"
  echo "  check $(full_restore_file) and verify stock kwin / package state" >&2
  echo "  finish pending cleanup (remove repository section/key if added, delete full-restore.txt last) or report broken state if kwin is missing" >&2
  if full_record_hidden; then
    echo "  note: /var/lib/plasma-fusion is root-only, so --dry-run cannot inspect full-restore.txt without sudo (re-run without --dry-run to check and finish pending cleanup if needed)" >&2
  fi
  [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
  if arch_in_graphical_session; then
    refuse "Plasma must be stopped or verified outside the desktop during Arch --full-restore cleanup. Log out, switch to a TTY (Ctrl+Alt+F3) or SSH, and run this command there."
  fi
  consent
  $SUDO -v || die "sudo failed."
  arch_handle_pending_record restore
}

arch_full_uninstall_run() {
  _fu_full=0
  if full_meta_installed || kwin_is_fork; then _fu_full=1; fi
  if [ "$_fu_full" = 1 ]; then
    arch_resolve_restore_target dry
    say "Plan:"
    if [ "$PACKAGE_ONLY" = 0 ] && [ -n "$installed" ]; then
      echo "  first, inside your Plasma session: plasma-fusion restore   (if you want your desktop settings restored; then log out to a TTY or SSH)" >&2
    fi
    if [ -x "$TEST_ROOT$SYS_TOOLS/greeter-restore.sh" ] && greeter_present; then
      echo "  sudo $SYS_TOOLS/greeter-restore.sh   (the login screen, if Plasma Fusion styled it)" >&2
    fi
    splash_installed && echo "  sudo $SYS_TOOLS/plymouth-uninstall.sh$(splash_flags)   (the boot splash)" >&2
    echo "  keep Plasma stopped during the swap and verification (refuses if run inside a graphical session)" >&2
    echo "  run pf-arch-restore --mode uninstall (one libalpm transaction excluding [$RESTORE_SECTION]: remove plasma-fusion-full, kwin-fusion, and installed $PKGS plasma-fusion-debug; install stock kwin + upgrade held plasma members + sysupgrade)" >&2
    echo "  Step 5: verify stock kwin and package removal, then remove [$RESTORE_SECTION] (if added), repository key (if added), and /var/lib/plasma-fusion/full-restore.txt last" >&2
    if full_record_hidden; then
      echo "  note: /var/lib/plasma-fusion is root-only; sudo reads full-restore.txt after consent" >&2
    fi
    [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
    if arch_in_graphical_session; then
      if [ -n "$installed" ]; then
        refuse "Plasma must be stopped during Arch uninstall, and stopping it from inside the desktop would kill this terminal. Run 'plasma-fusion restore' inside your Plasma session first (if you want your desktop settings restored), then log out, switch to a TTY (Ctrl+Alt+F3) or SSH, and run 'install.sh uninstall --package-only'."
      else
        refuse "Plasma must be stopped during Arch uninstall, and stopping it from inside the desktop would kill this terminal. Log out, switch to a TTY (Ctrl+Alt+F3) or SSH, and run this command there."
      fi
    fi
    if [ "$PACKAGE_ONLY" = 0 ] && [ -n "$installed" ]; then
      refuse "run 'plasma-fusion restore' inside your Plasma session first (if you want your desktop settings restored), then log out and run 'install.sh uninstall --package-only' from a TTY or SSH."
    fi
    consent
    $SUDO -v || die "sudo failed."
    arch_resolve_restore_target run
    arch_check_restore_prereqs uninstall
    arch_refuse_xfercommand
    arch_compile_restore_helper
    arch_stop_plasma
    undo_system_looks
    _fu_rc=0
    if [ -n "$TEST_ROOT" ]; then
      $SUDO "$ARCH_RESTORE_HELPER" --mode uninstall --config "$(arch_conf)" \
        --exclude-repo "$RESTORE_SECTION" --root "$TEST_ROOT" || _fu_rc=$?
    else
      $SUDO "$ARCH_RESTORE_HELPER" --mode uninstall --config "$(arch_conf)" \
        --exclude-repo "$RESTORE_SECTION" || _fu_rc=$?
    fi
    if [ "$_fu_rc" = 4 ]; then
      say "Arch repository state changed before the uninstall transaction could commit; the libalpm swap changed no packages (Plasma was stopped, login-screen/boot-splash restore may have already run, earlier boot-splash cleanup may have removed installer-added packages, and host sync databases may have been refreshed). Re-run install.sh uninstall --package-only, and start your display manager or log back into Plasma if this run stopped it."
      exit 3
    elif [ "$_fu_rc" = 3 ]; then
      say "Arch uninstall was refused before the libalpm swap; the libalpm swap changed no packages (Plasma was stopped, login-screen/boot-splash restore may have already run, earlier boot-splash cleanup may have removed installer-added packages, and host sync databases may have been refreshed). Start your display manager or log back into Plasma if this run stopped it."
      exit 3
    elif [ "$_fu_rc" != 0 ]; then
      if ! full_meta_installed && ! kwin_is_fork &&
         [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)" != kwin ]; then
        die "Arch uninstall stopped (exit $_fu_rc) with stock kwin absent. Keep [$RESTORE_SECTION], the repository key, and $(full_restore_file) intact; inspect /var/log/pacman.log and recover stock kwin (e.g. sudo pacman -Syu kwin or reinstall stock packages) before starting Plasma, then re-run install.sh uninstall --package-only."
      fi
      die "Arch uninstall stopped (exit $_fu_rc). Keep [$RESTORE_SECTION], the repository key, and $(full_restore_file) intact, resolve the error above before starting Plasma, and re-run install.sh uninstall --package-only."
    fi
    [ "$(LC_ALL=C pacman -Qq kwin 2>/dev/null || true)" = kwin ] ||
      die "expected stock kwin after uninstall, found $(LC_ALL=C pacman -Q kwin 2>/dev/null || echo missing); keeping recovery state intact."
    arch_cleanup_restore_state
    say "Plasma Fusion was removed and stock KWin is restored. Start your display manager or log back into Plasma."
    exit 0
  fi

  say "Plan:"
  echo "  check $(full_restore_file) and verify uninstalled / stock kwin state" >&2
  echo "  finish pending cleanup (remove repository section/key if added, delete full-restore.txt last) or report broken state if kwin is missing" >&2
  if full_record_hidden; then
    echo "  note: /var/lib/plasma-fusion is root-only, so --dry-run cannot inspect full-restore.txt without sudo (re-run without --dry-run to check and finish pending cleanup if needed)" >&2
  fi
  [ "$DRY" = 1 ] && { say "Dry run: nothing was changed."; exit 0; }
  if arch_in_graphical_session; then
    refuse "Plasma must be stopped or verified outside the desktop during Arch pending-record cleanup. Log out, switch to a TTY (Ctrl+Alt+F3) or SSH, and run this command there."
  fi
  consent
  $SUDO -v || die "sudo failed."
  arch_handle_pending_record uninstall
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
        echo "  sudo dnf -y install plasma-fusion-full   (the core packages + the pinned kwin, kwin-common, kwin-libs; replaces the stock KWin)"
        echo "  sudo dnf -y versionlock add $FULL_KWIN_PKGS   (the pin: the set moves together or not at all)"
        for pin in $PF_FULL_PIN; do
          case $pin in
            *.fc"$FEDORA".pf*) kwin_note "$pin" "$(pkg_evr kwin)" "the full profile's KWin" "Fedora's" ;;
          esac
        done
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
        echo "  sudo pacman -Syu --noconfirm plasma-fusion-full   (one transaction: kwin-fusion replaces kwin, the core packages become the full builds, and the rest of the system is upgraded)"
        echo "  note: $FULL_ARCH_WARNING"
        echo "  note: --full-restore returns to stock KWin (the core packages stay installed)."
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

usage() {
  cat <<'EOF'
Plasma Fusion installer: detects the system, installs the Plasma Fusion packages through its
channel and runs the per-user setup in your Plasma session (docs/parts/installer.md).

  curl -fsSL https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh | sh
  ... | sh -s -- update | uninstall | status
  ... | sh -s -- --dry-run          check everything, print the plan, change nothing
  ... | sh -s -- --full             Fedora: the full profile - the core packages with the pinned
                                   KWin fork from its own Copr repository (ADR 0001); without
                                   it, a fresh install there asks which profile (Enter: stock).
                                   Arch, where a release offers it: the same from its signed
                                   pacman repository, in one pacman -Syu
  ... | sh -s -- --full-restore     back to stock KWin; the core packages stay (they run on stock)

Channels:
  Fedora                  the signed Copr repository archledger/plasma-fusion (dnf)
  Fedora Atomic           prints the rpm-ostree steps
  Arch and derivatives    the AUR (yay or paru; otherwise prints the makepkg steps)
  Ubuntu / Kubuntu        the signed PPA ppa:archledger/plasma-fusion, for the series it builds
  KDE neon, Debian        the release's .deb packages built for that system, checked against the
  testing/unstable        signed SHA256SUMS; other Debian-family systems with Plasma 6.7 or later
                          get the shared part only (the compiled parts need a matching build)
  NixOS                   prints the flake or module lines; never edits /etc/nixos

Options: --yes, -y (no question; needed without a terminal), --dry-run, --package-only (packages
only, no setup step: SSH, or for other users), --light, --dark, --auto, --no-auto, --keep-layout,
--keep-shortcuts (passed to plasma-fusion setup), --insecure-no-sig (release files: HTTPS and
SHA256 only), --full (Fedora, and Arch where offered: the full profile, the KWin fork's own
repository), --full-restore (back to stock KWin; the core packages stay). Exit codes: 0 done or
nothing to do, 1 error, 2 usage, 3 refused (nothing changed), 4 declined.

Integrity: dnf and apt check the Copr and PPA signatures; the AUR package builds the signed git tag;
release files are checked against SHA256SUMS, whose signature must verify against the pinned key
below (a missing signature stops the installer). Safety: it runs as your user and asks for sudo
for the package step only; it checks everything before it asks (Arch's --full checks its
repository with sudo once you agree, before it changes anything); it never downgrades the core
packages (the full profile does replace Fedora's KWin with the pinned fork build, a downgrade
while Fedora's is newer, and its plan says so); it installs neither Plasma nor a login screen or
boot splash; the whole script is one function, so a truncated download does nothing. Read it first:
  curl -fsSLO https://github.com/archledger/plasma-fusion/releases/latest/download/install.sh
EOF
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
      -h | --help) usage; exit 0 ;;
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
  DEV_ARCH_BUILD_HOOK='' DEV_ARCH_RESTORE_HELPER='' DEV_ARCH_RESTORE_SRC=''
  DEV_ARCH_PLASMA_CHECK='' DEV_ARCH_STOP_HOOK=''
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
      DEV_ARCH_BUILD_HOOK=${PLASMA_FUSION_DEV_ARCH_BUILD_HOOK:-}
      DEV_ARCH_RESTORE_HELPER=${PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER:-}
      DEV_ARCH_RESTORE_SRC=${PLASMA_FUSION_DEV_ARCH_RESTORE_SRC:-}
      DEV_ARCH_PLASMA_CHECK=${PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK:-}
      DEV_ARCH_STOP_HOOK=${PLASMA_FUSION_DEV_ARCH_STOP_HOOK:-}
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
  CHECK_PLASMA_DEFERRED=0
  case $MODE in
    full-restore) : ;;
    uninstall)
      if full_meta_installed || kwin_is_fork || arch_uninstall_uses_full_flow; then
        :
      elif [ "$LANE" = aur ] && [ "$DRY" != 1 ] && full_record_hidden; then
        CHECK_PLASMA_DEFERRED=1
        KWIN=$(pkg_version kwin)
        [ -n "$KWIN" ] || KWIN=$(pkg_version kwin-wayland)
      else
        check_plasma
      fi ;;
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
      if arch_uninstall_uses_full_flow; then
        :
      else
        [ -n "$installed" ] || { say "Plasma Fusion is not installed; nothing to do."; exit 0; }
      fi ;;
    full-restore)
      [ -z "$SETUP_FLAGS" ] || refuse "--full-restore runs no setup and takes no setup options."
      if [ "$LANE" = aur ]; then
        full_meta_installed || kwin_is_fork || arch_has_readable_record || full_record_hidden ||
          { say "the full profile is not installed (this system runs the stock profile); nothing to do."; exit 0; }
      else
        full_meta_installed || kwin_is_fork ||
          { say "the full profile is not installed (this system runs the stock profile); nothing to do."; exit 0; }
      fi ;;
  esac
  if [ "$MODE" = full-restore ]; then
    :
  elif [ "$MODE" = uninstall ] && arch_uninstall_uses_full_flow; then
    :
  else
    check_session
  fi

  TMP=$(mktemp -d) || die "cannot make a temporary directory."
  CHROOT='' CHROOT_MOUNTS=''
  trap cleanup_tmp EXIT INT TERM
  SUDO=sudo
  has sudo || die "this installer needs sudo for the package step."

  if [ "$LANE" = aur ] && [ "$MODE" = full-restore ]; then
    arch_full_restore_run
  fi
  if [ "$MODE" = uninstall ] && arch_uninstall_uses_full_flow; then
    arch_full_uninstall_run
  fi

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
    _un_sudo_ok=0
    if [ "$LANE" = aur ] && full_record_hidden; then
      $SUDO -v || die "sudo failed."
      _un_sudo_ok=1
      arch_resolve_restore_target run
      if [ "$RESTORE_HAS_ARCH_RECORD" = 1 ]; then
        arch_handle_pending_record uninstall
      fi
    fi
    [ "$CHECK_PLASMA_DEFERRED" != 1 ] || check_plasma
    if [ "$PACKAGE_ONLY" = 0 ] && has plasma-fusion; then
      plasma-fusion restore </dev/null || die "restoring your desktop stopped; the packages stay installed."
    fi
    [ "$_un_sudo_ok" = 1 ] || $SUDO -v || die "sudo failed."
    if full_meta_installed || kwin_is_fork; then
      full_restore_kwin uninstall
    fi
    undo_system_looks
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
    echo "  the core packages stay installed (they run on stock KWin)" >&2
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
