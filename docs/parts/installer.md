# Part: installer

`scripts/install.sh`: a single POSIX `sh` helper that detects the system, installs the Plasma
Fusion packages through its channel, and runs the per-user setup in the user's Plasma session.

If you prefer to manage repositories and packages directly through your distribution's native
tools (Fedora Copr `archledger/plasma-fusion`, Arch AUR `plasma-fusion`, Ubuntu PPA
`ppa:archledger/plasma-fusion`, verified Debian testing / KDE neon `.deb`s, or the NixOS flake),
follow [`docs/user/SETUP.md`](../user/SETUP.md#native-distribution-channels) directly instead of
running `install.sh`.

Every release attaches a stamped `install.sh` alongside `SHA256SUMS` and `SHA256SUMS.asc`. Always
verify the GPG signature against the pinned release key
([`.github/release-signing-key.asc`](../../.github/release-signing-key.asc)) in an isolated
`GNUPGHOME` and inspect the script before running it (full verification steps, tarball/`.deb`
checks, and Arch full-profile key verification live in
[`docs/security/VERIFY.md`](../security/VERIFY.md)):

```bash
(
  set -euo pipefail
  v=v0.14.1  # Choose a published tag. Fedora 45 Full requires v0.14.1 or later.
  fp=F35053398E3C80FE20891B82C10B8492BD7F30C6
  work=$(mktemp -d)
  gpg_tmp="$work/gnupg"
  mkdir -p -m 700 "$gpg_tmp"
  trap 'rm -rf "$work"' EXIT

  curl -fsSL \
    "https://raw.githubusercontent.com/archledger/plasma-fusion/$v/.github/release-signing-key.asc" \
    -o "$work/release-signing-key.asc"
  for f in install.sh SHA256SUMS SHA256SUMS.asc; do
    curl -fsSL \
      "https://github.com/archledger/plasma-fusion/releases/download/$v/$f" \
      -o "$work/$f"
  done
  GNUPGHOME="$gpg_tmp" gpg --batch --import "$work/release-signing-key.asc"
  GNUPGHOME="$gpg_tmp" gpg --batch --status-fd 1 \
    --verify "$work/SHA256SUMS.asc" "$work/SHA256SUMS" \
    | grep -Eq "^\[GNUPG:\] VALIDSIG $fp "
  (
    cd "$work"
    line=$(awk '$2 == "install.sh" || $2 == "*install.sh"' SHA256SUMS)
    [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ]
    printf '%s\n' "$line" | sha256sum -c -
  )
  less "$work/install.sh"           # press q when done inspecting
  sh "$work/install.sh" --dry-run   # every check and the plan; nothing changes
  # sh "$work/install.sh"           # install (uncomment once satisfied)
)
```

Common invocations (inside the verified subshell above, replacing `--dry-run`):

```sh
sh "$work/install.sh" update         # upgrade packages, then run plasma-fusion update
sh "$work/install.sh" uninstall      # restore account, greeter and boot splash, then remove packages
sh "$work/install.sh" status         # report channel, profile and installed versions
sh "$work/install.sh" --dry-run      # every check and the plan; nothing changes
sh "$work/install.sh" --full         # on a release offering Full for your system (ADR 0001)
sh "$work/install.sh" --full-restore # return to stock KWin and keep Plasma Fusion
```

The release key in `.github/release-signing-key.asc` also signs the annotated release tags.

## Channels

The `PKGS` list in `scripts/install.sh` names [eight core packages](system.md): the shared
`plasma-fusion` package and seven compiled parts, including `plasma-fusion-launcherentry` for
dock badges and download progress. Both profiles use all eight. The installer calls them
“core packages” in its help and plans. The signed `v0.12.0` and `v0.13.0` installers still
say “seven packages” in some messages. Neither profile installs Fedora's optional
`plasma-fusion-notifications` applet.

| System (`/etc/os-release`) | Channel | What it runs |
|---|---|---|
| Fedora (a release Copr builds) | Copr `archledger/plasma-fusion` | `sudo dnf copr enable archledger/plasma-fusion fedora-N-x86_64`, `sudo dnf install` the eight core packages |
| Fedora Atomic (`/run/ostree-booted`) | prints the steps | the Copr repository file, `rpm-ostree install`, reboot |
| RHEL family, other Fedora-likes | refused | no Copr chroot |
| Arch and derivatives (`arch` in `ID`/`ID_LIKE`) | AUR | `yay -S --needed` (or `paru`) for the eight core packages, as the user; without a helper it prints the makepkg steps and stops. Arch derivatives lack full-profile VM coverage. On the full profile `update` runs `sudo pacman -Syu` |
| SteamOS | refused | read-only image |
| Ubuntu (`ID=ubuntu`) on a series the PPA builds (`stonking`, 26.10) | PPA `ppa:archledger/plasma-fusion` | `add-apt-repository`, `apt-get install` the eight core packages |
| KDE neon (`ID=neon`) | release `.deb`s for neon | the eight `~neon1` packages from the release, checked against the signed `SHA256SUMS`, in one `apt-get install` |
| Debian testing or unstable (`forky`, `sid`) | release `.deb`s for Debian testing | the eight `~testing1` packages, as for neon |
| another Debian or Ubuntu family system with Plasma 6.7 or later | release `.deb` | the shared part only (`X.Y.Z-1_all`); the compiled parts need a build for that system's KWin |
| NixOS | prints the lines | the flake input and module, or the `fetchGit` import (nixos.md); it never edits `/etc/nixos` |
| anything else | refused | |

`install.sh update` upgrades installed packages and adds new ones such as `launcherentry` in
0.12.0. On stock Copr and the PPA it installs the additions separately: dnf refuses to upgrade
an absent package and apt's `--only-upgrade` skips it. Fedora's `plasma-fusion-full` pulls new
packages into the same upgrade transaction. The AUR and release `.deb` channels install the
whole set for their target. A full Arch machine updates with `sudo pacman -Syu`.

An early stock Arch install could miss `plasma-fusion-launcherentry` while the AUR index still
listed the 0.11.0 packages. If `plasma-fusion status` shows `launcherentry: not installed`, run
`sh "$work/install.sh" update` inside the verified subshell above, then log out and back in.
`plasma-fusion update` alone reapplies settings and cannot install a missing package.

The release stamps the lists: `PF_COPR_FEDORA` (Fedora releases), `PF_PPA_SERIES`, `PF_DEB_TARGETS`
(`neon testing`), `PF_PLASMA_SERIES` (`packaging/tested-plasma.txt`) and `PF_FULL_FEDORA` (the
Fedora releases with Full builds, empty to refuse `--full`), the full profile's Copr project, `PF_FULL_REPO` (OWNER/NAME: the live
`archledger/plasma-fusion-full` in a release; the release tests stamp a candidate's own project,
docs/RELEASING.md), and `PF_FULL_PIN` (one exact KWin version per selected release, separated
by spaces). The plan selects the version matching the machine's Fedora number. A single-target
test can override it with `--full-pin`. The Arch settings are `PF_FULL_ARCH` (`1`
where the release offers `--full` on Arch, else empty; `packaging/release-assets.sh` passes
`--full-arch` by default via `PF_FULL_ARCH`, default `1`, omitted when set to empty or `0`) and the
Arch repository, `PF_FULL_ARCH_REPO`
(`SECTION=URL`: the live `plasma-fusion-full` section at
`https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download` in a release; the
release tests stamp their candidates section and server), with `packaging/stamp-installer.sh`
(`--full-fedora`, `--full-pin`, `--full-repo`, `--full-arch`, `--full-arch-repo`). The stamp refuses
a pin that is not a version-release EVR and an Arch repository whose section is not `a-z`, `0-9`
and `-` or whose server is not `https://` or `file://` in plain characters (exit 2); the installer
refuses a project that is not OWNER/NAME and an Arch repository of another shape (exit 3). An
unstamped copy (the repository's) refuses to run outside test mode.

## The full profile (`--full`, `--full-restore`)

[ADR 0001](../adr/0001-two-profile-distribution.md): the full profile replaces the stock KWin with
the maintained fork through a **separate repository** (`archledger/plasma-fusion-full` on Copr for
Fedora, and the signed `[plasma-fusion-full]` pacman repository `archledger/plasma-fusion-full-arch`
on Arch), so a stock user can never be offered a KWin replacement. On Fedora it is the Copr channel
only, and only
on a release that stamps `PF_FULL_FEDORA` for that Fedora release; Arch has a gate of its own ("On
Arch", below). Anything else is refused with exit 3 before anything changes (the other channels and
Fedora Atomic keep the stock profile). The plan
states the fork's honest limit: KWin security fixes arrive on the fork's weekly integration
cadence, which can lag distribution updates by days.

Without `--full`, a fresh install on such a Fedora release asks which profile, before the plan
(#179). Stock is the default (Enter or `1`), `2` is the full profile, and any other answer stays
stock and says so. The full option says what it does: KWin replaced by the fork and locked at its
version, security fixes that can lag Fedora's by days, and `--full-restore` to undo it. The question
reads the terminal as the consent question does, so it works under `curl | sh`. Nothing else asks:
not `--yes` (a scripted install stays stock), not without a terminal, not an installed system or
`update`, and not another Fedora release or system.

`--full` (an install choice; a plain stock install never gets near the fork):

1. refuses to take over a KWin the user already pins themselves (`dnf versionlock` holding
   `kwin`, `kwin-common` or `kwin-libs`): dnf's `versionlock delete` works by name only, so a
   pre-existing entry could not be given back at restore time — nothing has changed at that
   point;
2. records the installed stock KWin EVRs (`kwin`, `kwin-common`, `kwin-libs`) to
   `/var/lib/plasma-fusion/full-restore.txt`;
3. enables the full project (`PF_FULL_REPO`: `archledger/plasma-fusion-full` in a release) and
   installs `plasma-fusion-full`. Its exact-EVR dependencies pull in the eight core packages
   and the pinned fork in one transaction. Where the pin's upstream version differs from the stock
   KWin's, the plan names the change ("the full profile's KWin 6.8.2-3.fc44.pf5 replaces Fedora's
   6.8.3-1.fc44 (an older upstream version)"): the transaction is a downgrade then, and it says
   so (#198). The same upstream version on both sides (`6.8.2-3.fc44` and `6.8.2-3.fc44.pf5`) is
   only a rebuild swap, and then the plan says nothing of versions;
4. locks the KWin set (`dnf versionlock add kwin kwin-common kwin-libs`; dnf5 pins each package at
   its just-installed version), so a distribution update can never half-upgrade the set;
5. runs the unchanged per-user setup. On a stock install it switches only the compositor: no setup
   rerun, except `plasma-fusion update` when the transaction moved the packages or changed KWin's
   upstream version. The login check compares that version (gate.md), so when Fedora's KWin is
   another version than the pin's (Fedora's 6.8.3 against the fork's 6.8.2) the new set is
   recorded right away, and the next login is not in safe mode (#198).

Already on the full profile, `--full` says so and does nothing. A fork KWin without the metapackage
(an unsupported manual state) is refused with the way back to stock.

`update` on a full system moves the pin with the metapackage in one transaction (ADR 0001's
within-series path): the version lock goes first (it would hold KWin at the old fork while the
new metapackage requires the new one). The upgrade includes the installed packages and
`plasma-fusion-full`, which pulls in new parts such as `plasma-fusion-launcherentry`.
The installer then locks the newly installed fork.

When the restore below changes KWin's upstream version (the stock KWin is another version than the
pin's), it records the new set the same way: `plasma-fusion update` after the sync, in the user's
Plasma session. Run outside one (from a text console, to recover), it says to run `plasma-fusion
update` there, and until then a login is in safe mode (gate.md: KDE's own lock screen and desktop,
the Aurorae title bars). The step follows what the sync did: the record names the sync's target,
but a recorded KWin the repositories no longer carry gives way to the current stock, as after
Fedora pushes a newer KWin. So the plan names the change where the record shows one, and the step
as conditional otherwise; outside a session it names the step as the user's, to run there. It also
names the KWin the restore brings back where that one's upstream version differs from the fork's
("the stock KWin 6.8.3-1.fc44 replaces the full profile's KWin 6.8.2-3.fc44.pf5 (a newer upstream
version)", #198); a record it cannot read, or the same upstream version, leaves the plan as it was.

`--full-restore` works even on a Fedora release outside the installer's stamped list.
It removes the version lock, the metapackage and the repository. `--no-autoremove` keeps the core
packages that came in as dependencies of `plasma-fusion-full` on a fresh install; otherwise
dnf's `clean_requirements_on_remove` default would remove them too. The installer then runs
`dnf distro-sync` to return the KWin packages **to the recorded EVRs**.
Fedora keeps only a package's newest build, so a stock that advanced
while the machine was on the fork can no longer be reinstalled: the fallback says so out loud
and takes the current stock — but only after verifying the recorded EVRs are really gone
(`dnf -q repoquery`); a transient repository or solver failure stops instead of quietly
becoming that fallback. The record's directory, `/var/lib/plasma-fusion`, can be root's alone:
`greeter-apply.sh` keeps the login screen's backups there and makes it `0700`, before `--full`
or after it. The installer runs as the user, so the restore reads the record through sudo
where the user cannot, and the plan, which asks for nothing, says "the recorded versions, which
sudo reads" in place of the versions (found on the ThinkPad, where a plain read had found
nothing and the restore had gone by the names alone). The record is read first, before the lock
goes: where it may be there and sudo cannot say (a sudo policy that names its commands and has
neither `test` nor `cat`), the restore stops with nothing changed, instead of taking the failed
read for "no record". A directory that only root can enter and that holds no record is "no
record", once sudo has looked. The restore then **verifies the distag is gone** — a repository
left enabled would win the sync, so the check catches it and says what to do. Fedora keeps
the installed core packages. Restoring a seven-package installation from before 0.12.0
does not add `plasma-fusion-launcherentry`. If the upstream KWin version changes, tablet
navigation stays off until its build matches stock KWin ([gate.md](gate.md)).
`uninstall` on a full system (also
usable outside the stamp and through the Plasma-version gate, for the same reason: its job is
to return KWin to stock) runs the same restore first, then the normal uninstall.
The installer's `status` reports the profile (`full` with the pinned
KWin, or `stock`); the packaged
`plasma-fusion status` reports the profile, the pin, the fork tag and what the running KWin
advertises (system.md, "The profile and the compositor's capabilities").

**On Arch** the full profile comes from its own signed pacman repository (docs/full-profile.md),
behind a stamp of its own: `--full` runs on the `aur` channel only where the release stamps
`PF_FULL_ARCH=1` (`stamp-installer.sh --full-arch`; test mode: `PLASMA_FUSION_DEV_FULL_ARCH=1`).
Without it, `--full` there is refused with exit 3: the release does not offer the full profile on
Arch yet. On an Arch-like system whose `ID` is not `arch` (EndeavourOS, Manjaro), `--full` warns
that no lane has tested the full profile with that system's own builds: the lanes test Arch itself;
the check before the install still refuses wherever its versions do not match.

A stamped `--full` on Arch takes the full profile's own path: no AUR helper takes part (none need
be installed), and Fedora's swap never runs. Once the user agrees, the check runs (below, "Checks
before anything changes"); then come the changes, in this order, each saying what it changed if it
fails:

1. The installer's restore record, `/var/lib/plasma-fusion/full-restore.txt`, for the way back:
   a `#` line, `system=arch`, `kwin=` the stock `kwin`'s version (empty without one), `key=` and
   `section=` (`added`, or `present` where pacman.conf or the keyring had them before the
   installer), `section_name=` (`FULL_ARCH_SECTION`) and `key_fp=` (`ARCH_KEY_FP`), then
   `pacman_conf_backup=` (empty when the section was already present or an earlier backup file is
   gone) and, last, `complete=1` once the profile is installed. A rerun after an interrupted
   `--full` (a record without `complete=1`) keeps that record's `added` values (and its recorded
   `section_name=` / `key_fp=` where the section or key is already present) and, while the section
   is still present and the backup file exists, writes its backup path right away and seeds the
   undo command before `pacman-key` runs, so a later key-signing failure never loses the original
   backup. If the user already ran the printed undo commands, the section is absent again and a
   rerun creates a fresh backup of the current `/etc/pacman.conf`. By contrast, if a completed Arch
   record (`system=arch` with `complete=1`) still remains on a system without full packages (for
   example after an interrupted Step 5 cleanup of `--full-restore` or full-Arch `uninstall`),
   `--full` refuses with exit 3 and changes nothing so pending cleanup finishes first via
   `install.sh --full-restore` (or `install.sh uninstall`) without overwriting installer ownership
   of the repository section or signing key.
2. The repository's key, checked against its pinned fingerprint before anything (`ARCH_KEY_FP`,
   docs/RELEASING.md): `pacman-key --add -` unless pacman has it, then `--lsign-key` (again where
   pacman had it: a run that stopped after `--add` left it unsigned).
3. A backup of `/etc/pacman.conf` in `/var/lib/plasma-fusion/pacman.conf.XXXXXX`, then the section
   `[plasma-fusion-full]` with its `Server` and no `SigLevel` line (Arch's default then requires the
   packages' signatures), directly before the first repository's header: never before `[options]`
   or a commented-out section. An identical section that is already the first repository stays as
   it is.
4. One `sudo pacman -Syu --noconfirm plasma-fusion-full`. `--noconfirm` takes pacman's defaults:
   yes to replacing stock packages, no to removing a conflicting one. With the section first,
   `kwin-fusion` replaces `kwin` in the same transaction as the eight core packages, even when
   `[extra]` has a `kwin` upgrade pending (a `kwin` upgrade in an earlier repository would win over
   the replacement); an unexpected conflict stops the transaction with no package changed. No
   `IgnorePkg`, no `--ask`, no separate step for part of the swap. The rest of the system is
   upgraded with it, as with any `-Syu`.
5. If pacman fails and no package changed (the installer compares `pacman -Q` before and after),
   the record stays without `complete=1`, and the installer prints the commands that take off what
   the record says it added: `sudo cp <backup> /etc/pacman.conf` and `sudo pacman-key --delete
   <fingerprint>`. Where packages did change (a failure while committing), it says so and names
   `sudo pacman -Syu plasma-fusion-full`.
6. On success it verifies the result (`pacman -Qq kwin` answers `kwin-fusion` with a full-set
   version and `pkgrel` of 101 or more, all eight core packages have a `pkgrel` of 101 or more,
   the package's record `/usr/share/plasma-fusion/full-profile` is there), appends `complete=1` and
   prints the warning
   `If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.`
   (`FULL_ARCH_WARNING`; the plan says it too), and `--full-restore` to return to stock KWin. The
   per-user step follows as on Fedora.

`--full` on a machine that has the metapackage says so and changes nothing; `kwin-fusion` without
the metapackage is refused, naming `sudo pacman -Syu plasma-fusion-full`.

A full Arch machine has `plasma-fusion-full` installed, or `kwin-fusion` answering pacman's query
of `kwin` (`pacman -Qq kwin`; the fork provides `kwin`). There the installer's `status` reports
`profile: full` with the fork's package (`kwin-fusion 6.8.4.pf1-157`), and the session check reads
the fork's KWin as the one that runs: kwin-fusion carries `pfN` in its pkgver, so `6.8.4.pf1-157`
counts as the running `6.8.4`. That is the rule `plasma-fusion status` reads the pin with: only a
full set's pkgrel (101 or more) is read that way, never a guess.

`--full-restore` and `uninstall` on a full Arch machine require no `--full-arch` stamp and bypass
the Plasma-series gate (matching Fedora's recovery guarantee; Fedora's restore never runs on Arch).
`--dry-run` works anywhere without `sudo`, prints the plan, and exits 0 (when
`/var/lib/plasma-fusion` is root-only `0700` on a stock system, `--dry-run` notes that `sudo` is
needed to inspect `full-restore.txt` instead of calling `sudo`). Real runs enforce a strict
pre-consent and Plasma-stopped boundary:

- **Pre-consent refusals (before `consent()`, `plasma-fusion restore`, and `sudo -v`, exit 3, zero
  mutations):** refused if invoked from inside a running graphical Plasma session (stopping Plasma
  from inside the desktop would kill the terminal; run from a TTY or SSH), or on `uninstall`
  without `--package-only` when `plasma-fusion` is installed (run `plasma-fusion restore`
  in-session first if desktop settings should be restored, then log out and run `install.sh
  uninstall --package-only`; `kwin-fusion` alone proceeds directly without `--package-only`).
- **`XferCommand` refusal:** `libalpm` does not run `XferCommand` wrappers, so configured
  `XferCommand` is refused with exit 3 before any database or package change (`arch-full-restore.c`
  checks `pacman-conf XferCommand` as well).
- **Step 1 (`--full-restore` only, before stopping Plasma or touching the host):** authenticates
  `packaging/arch/PKGBUILD` from the GPG-signed release tarball (`plasma-fusion-$PF_VERSION.tar.gz`
  fetched through `SHA256SUMS` / `SHA256SUMS.asc`, never an unauthenticated AUR snapshot), extracts
  only `packaging/arch/PKGBUILD` as a single regular file, verifies `pkgbase`, all eight expected
  `pkgname` entries, `pkgver == $PF_VERSION`, `validpgpkeys` against the pinned release key, absence
  of any `install=` / `install+=` scriptlet assignment, and single-file `PKGBUILD` staging into
  the build directory; bootstraps a disposable clean chroot under `/var/tmp` using only Arch
  `base` tools (`pacman -r` with the host's non-full repositories in priority order and `CacheDir`
  inside `$CHROOT/var/cache/pacman/pkg/` so build-dependency archives stay on disk rather than
  `/tmp` `tmpfs`, plus `systemd-nspawn`, a plain `chroot` VFS bind-mount fallback, or user-namespace
  `chroot` helper; never `devtools` or `arch-install-scripts`), captures sync DB digests, stock
  `kwin` version (skipping repositories whose `Usage` omits `Install`/`All`), and resolved
  `dep<TAB><repo><TAB><pkg><TAB><ver>` records for `kwin` and every direct runtime dependency of
  `kwin` and the eight stock packages (resolving `%PROVIDES%` inside the chroot) into
  `build-manifest.tsv`, builds the packages, checks that staged `pkgrel <= 99` without `xdata`
  `set=`, verifies a single non-empty `built-against/navigation` `kwin=` entry against the chroot's
  stock `kwin`, and compares each staged `pkgver` against the installed full `pkgver` via `vercmp`.
  If any staged `pkgver` is older, Step 1 refuses with exit 3 before stopping Plasma or refreshing
  host sync databases.
- **Single `libalpm` transaction (`tools/system/arch-full-restore.c`):** compiled on demand against
  the host's `/usr/include` and `/usr/lib` (`cc`/`gcc` on the host, or `gcc --sysroot=/host` inside
  the chroot — using `$CHROOT/var/cache/pacman/pkg/` when bootstrapping a minimal compiler chroot —
  with host headers and libraries bind-mounted read-only and hardened compiler flags
  `-U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fstack-clash-protection -fPIE
  -pie -Wl,-z,relro,-z,now`, also applied to inline `ns-chroot.c` builds and verified across all
  five `gcc` paths in `tools/tests/installer/run.sh`). The installer uses
  `/usr/share/plasma-fusion/tools/system/arch-full-restore.c` if it names every core package.
  If it is missing or predates `launcherentry`, the installer fetches `arch-full-restore.c`
  from the signed release assets and checks the package names again.
  `pgrep` is required (failing closed with exit 3 if missing or if process inspection fails); if
  Plasma is running on another VT, `arch_stop_plasma` stops display managers (`getty@tty1.service`
  on graphical `tty1` sessions too, refusing exit 3 and naming already-stopped units if a unit
  remains active after `systemctl stop`), terminates KDE logind sessions, stops Plasma 6
  `systemd --user` units individually (`systemctl --machine=<user>@.host --user stop <unit>`,
  preventing `user@<uid>.service` from keeping `kwin_wayland` or `plasmashell` alive across SSH/TTY
  sessions and avoiding batch-stop failures on unloaded X11 units), and keeps Plasma stopped through
  swap, verification, and cleanup (refusing exit 3 if still running after 20 s). On
  `--full-restore`, `pf-arch-restore --mode restore` runs one `libalpm` transaction excluding the
  full repository: removes `plasma-fusion-full` and `kwin-fusion`, installs stock `kwin` and
  upgrades installed held `plasma` group members (read from installed `plasma-fusion-full` bounds
  and conflicts, never pulling in absent members) plus full sysupgrade, and installs the eight
  staged stock packages. On full-Arch `uninstall`, `pf-arch-restore --mode uninstall` runs one
  `libalpm` transaction removing `plasma-fusion-full`, `kwin-fusion`, and installed
  `plasma-fusion*` packages (plus `plasma-fusion-debug`) while installing stock `kwin`, held
  `plasma` upgrades, and sysupgrade, without building stock Plasma Fusion packages. Under the
  transaction lock, `pf-arch-restore --mode restore` requires exact repository count/order and
  accepts unchanged `.db` digests directly; if a sync `.db` rotated during the clean-chroot build
  (common on Arch `[extra]`), it fails closed with exit 4 unless the manifest carries `dep` records
  covering `kwin` and every direct non-`plasma-fusion*` dependency of `kwin` and the eight staged
  packages (`alpm_find_satisfier`) and every recorded `(repo, pkg, ver)` still matches the live
  sync DBs (re-checking pre-commit `.db` digests post-commit). Repository-order or ABI-dependency
  drift makes `pf-arch-restore` exit 4, which `install.sh` maps to exit 3 (refused: no packages
  changed; earlier steps may have refreshed host sync databases and stopped Plasma).
- **Step 5 cleanup and recovery:** only after `ALPM_EVENT_TRANSACTION_DONE` and fresh-handle
  post-commit verification confirm stock `kwin` (and `built-against/navigation` on `--full-restore`)
  does `install.sh` clean up in order: resolve `section_name=` / `key_fp=` from `full-restore.txt`
  against live `pacman-conf --repo-list` (with unique-section fallback), capture a `pacman.conf`
  snapshot and verify repository order, `DBPath`, and `Server` from that same snapshot before
  removing only the managed `[section]` stanza in-place (atomic replace after verifying remaining
  repository order, preserving later user edits such as `[multilib]`), inspect `GPGDir` and
  keyring state with `gpg --with-colons --list-keys` (stopping cleanup on inspection errors instead
  of treating them as absent) before deleting the managed repository key (`pacman-key --delete`),
  and delete `pacman_conf_backup` and `full-restore.txt` last. If cleanup stops partway,
  `full-restore.txt` stays and a retry rechecks stock state (including a single non-empty
  `built-against/navigation` `kwin=` line) and finishes the remaining cleanup; if `kwin` is missing
  or partial full packages remain (post-removal commit failure), `--full-restore` and `uninstall`
  keep `full-restore.txt`, print exact package state and recovery steps, and exit 1 (including
  instructing the user to inspect `/var/log/pacman.log` and recover stock `kwin` before starting
  Plasma when neither `plasma-fusion-full` nor `kwin-fusion` remains). Interrupted full-Arch
  `uninstall` (missing `kwin` while `plasma-fusion` remains, including under a `0700` directory)
  and readable leftover `full-restore.txt` records route into pending-record handling rather than
  stock `pacman -Rns`. For pending cleanup after `--full-restore`, the installer accepts the
  eight stock packages or a legacy seven-package set missing only `plasma-fusion-launcherentry`.
  Both must pass the stock KWin, package and navigation checks. In either case `uninstall`
  refuses with exit 3 until `--full-restore` finishes cleanup. If the restore changes KWin's
  upstream version, run `plasma-fusion update` in the next Plasma session.

`update` on a full Arch machine is the system's own `sudo pacman -Syu`: the full profile's
repository moves the set with the whole system, and an AUR helper would install part of that set
without the system upgrade it needs, so none takes part (none need be installed). It keeps pacman's
questions: no `--noconfirm`, so the question that offers to remove `plasma-fusion-full` once Arch
moves past the set stays the user's to answer. pacman asks on the terminal wherever there is one,
with `--yes` too; without one it reads no answer, which it takes for no, and stops before it changes
anything (pacman 7.1, checked in `archlinux:base`). The plan and the end of the update both print
`FULL_ARCH_WARNING`, also when pacman stops; a pacman that stops ends the update with exit 1 before
the per-user `plasma-fusion update`. `plasma-fusion status` says the same on a full Arch machine
(system.md, "The profile and the compositor's capabilities").

## Checks before anything changes

All of them read only, and all come before the question:

- a release copy; not root (it asks for `sudo` for the package step only); `curl`; x86-64;
- the system and its channel (above);
- Plasma installed, 6.7 or later and in a tested series (`plasma-workspace` from the package
  database; no Plasma program is started). Plasma 6.7 and 6.8 are tested (`packaging/tested-plasma.txt`);
  an untested newer series (such as 6.9 or a pre-release beta `6.8.90`) is refused until a release
  tested with it;
- for install, update and uninstall: a Plasma session (`XDG_CURRENT_DESKTOP` with KDE, a session
  bus), unless `--package-only`; the running KWin (D-Bus `supportInformation`) the same as the
  installed one, otherwise "log out and in first". Exception for full-Arch `uninstall` (and
  pending-record cleanup without `plasma-fusion` installed): `--dry-run` works anywhere without
  `sudo`, while real runs skip the graphical-session requirement, refuse (exit 3) inside a running
  graphical Plasma session, and require `--package-only` when `plasma-fusion` is installed;
- install: Plasma Fusion not installed yet (else "use update"); update: installed; no setup options
  with update (it keeps the user's choices);
- `--full`: Fedora's Copr channel, a release that stamps the full build (`PF_FULL_FEDORA`), not
  already on the full profile, and no fork KWin without the metapackage; on Arch, the stamp
  (`PF_FULL_ARCH`), the same two states, and the check of the repositories below;
  `--full-restore` needs no session on Fedora (it can defer the per-user update) and does nothing
  without the full profile; on Arch, `--full-restore` refuses (exit 3) inside a running graphical
  Plasma session and must run from a TTY or SSH session outside Plasma, and when
  `plasma-fusion-full` and `kwin-fusion` are absent it is "nothing to do" only when no
  `system=arch` restore record exists — if `full-restore.txt` (or a `0700` `/var/lib/plasma-fusion`
  directory) is present, it inspects the record and either finishes pending cleanup or reports a
  broken missing-`kwin` state with exit 1;
- the `.deb` channel: the release's `SHA256SUMS` and its signature, then its `.deb` files
  (downloaded into a temporary directory, each against its sum), no downgrade, and apt's dry run of
  their install (below), all before the plan is shown, so `--dry-run` runs them too.

Then it shows the plan with its commands and asks to go ahead on the terminal (`--yes` answers;
without a terminal and without `--yes` it stops). Where there is a choice of profile, the profile
question comes before the plan (the full profile, above). `sudo -v` comes before the first change.

**`--full` on Arch** is checked once more after the question, before its first change: pacman
refreshes databases as root only, so this check needs `sudo`, which the installer asks for after
the question and not before (`--dry-run` shows the plan without it). Each refusal is exit 3 with
nothing changed: no record, no key, `pacman.conf` and the packages as they were.

- The embedded key holds exactly one primary key, the pinned one (`gpg --show-keys` in a temporary
  keyring): `pacman-key --add` would add every key of the block. pacman's keyring has a key of its
  own to sign with (`pacman-key --init` made one).
- `pacman.conf`, read once with `pacman-conf` and changed only in a copy: a `[plasma-fusion-full]`
  section that is there already must appear once, be the first repository, use this `Server` and
  set no `SigLevel` of its own. The copy with the new section, read back with `pacman-conf`, must
  list it first and the system's repositories after it in their order; a first repository that only
  an `Include` brings in fails that, and the user adds the two lines by hand. Before changing
  anything and again right before backing up and writing the file after `pacman-key`, the swap
  verifies with `sha256sum` (`coreutils`; `diffutils` is not in Arch `base`) that `pacman.conf` did
  not change since the check.
- **The scratch root.** pacman resolves the transaction the install will run in a scratch root
  under the installer's temporary directory, never in `/etc` or `/var/lib/pacman`: a configuration
  with `SigLevel = Never` (it only resolves), the full profile's section first and then the
  system's repositories in their order with their servers (`pacman-conf --repo-list`, `-r NAME
  Server`, `Usage`; `[*-testing]` and `[kde-unstable]` too, as the user's next `pacman -Syu` uses
  them), the system's `Architecture`, `IgnorePkg`, `IgnoreGroup`, `XferCommand`,
  `DisableDownloadTimeout` and sandbox options (`DownloadUser` is omitted so pacman does not drop
  to a user that cannot enter the private temporary directory), and a database directory of its
  own: fresh sync databases (`sudo pacman -Sy` there, which then gives them to the user, so the
  temporary directory goes as a whole) and `local`, a symbolic link to the system's local
  database. Nothing there writes it: `-Sy` refreshes sync databases only, and `-Sup` and `-Si` run
  as the user and only read. The lock and the log are the scratch root's own, so another pacman
  holding the system's lock does not stop the check (the transaction then fails, with no package
  changed). The container test compares every entry of the local database, its size and time,
  before and after a refusal.
- **The post-upgrade state.** `pacman -Sup plasma-fusion-full` resolves the full upgrade and the
  metapackage together, so the system is judged as the transaction would leave it, not as it is: a
  system merely behind passes (the same transaction upgrades it), and an unsatisfied dependency
  refuses, naming the package and, where Arch has it a series ahead, saying to wait for the full
  profile's release for that series. Print mode skips conflicts (pacman 7.1, `pacman.c:1292-1298`),
  so each of the metapackage's versioned conflicts (`bluedevil>=1:6.8.80`, the members it holds
  without depending on them) is compared with `vercmp` against the version the transaction leaves:
  the printed upgrade, else the installed one; a member not installed stays out.

On the apt channels apt is first asked for a dry run of the install (`apt-get -s install`): for the
release `.deb`s before the plan (above), on the PPA in the package step, after the PPA is added and
`apt-get update` (the dry run cannot see the PPA before). If that would upgrade part of Plasma with
it (KWin, libplasma, `plasma-workspace`, `plasma-desktop`), the system is behind the release's
packages, which were built against a newer Plasma, and apt would leave Plasma half updated: on KDE
neon still at Plasma 6.7.5, the 6.8.0 packages took `libplasma6` 6.8.0 along, which replaced the
`libPlasmaQuick.so.7` that plasmashell 6.7.5 needs, and plasmashell no longer started (release test,
2026-10-18). The installer then stops with what apt would upgrade and says to update the system
first (KDE neon: `sudo pkcon update` or Discover; Debian and Ubuntu: `sudo apt full-upgrade`) and
log out and in; nothing is installed (on the PPA, the PPA stays added). The same goes for `update`
on the PPA. A dry run that fails stops the installer as well (exit 1, with apt's last lines): its
answer would be unknown.

The package steps wait while another package manager holds dpkg's lock (`-o
DPkg::Lock::Timeout=600`, up to 10 minutes; apt says what it waits for). `apt-get` gives up at once
by default, where `apt` itself waits (without end on a terminal, else 120 s;
`apt-private/private-cmndline.cc`), and unattended-upgrades holds the lock while it runs: its daily
run catches up at a random time within the first hour after a boot. In the release VMs it started on
Ubuntu 26.10 two minutes after boot, at the second the installer did, and the install failed ("Could
not get lock /var/lib/dpkg/lock-frontend. It is held by process 2969 (unattended-upgr)", 2026-10-21).
`apt-get update` cannot wait that way: the package lists' lock is not dpkg's (`pkgAcquire::GetLock`
takes it without a timeout), and another update (apt's daily one, Discover's) holds it for a while,
so it is tried three times, 15 s apart. The boot splash tools wait for dpkg's lock the same way.

## Options and exit codes

| Option | Effect |
|---|---|
| `install` (default), `update`, `uninstall`, `status` | mode |
| `--full` | with install: the full profile (Fedora, and Arch, each where the release stamps it; above) |
| `--full-restore` | return to stock KWin; Fedora keeps the installed core packages, Arch replaces them with stock builds |
| `--yes`, `-y` | no question |
| `--dry-run` | checks and plan only |
| `--package-only` | packages only, no session needed; prints `plasma-fusion setup` for each user |
| `--light`, `--dark`, `--auto`, `--no-auto`, `--keep-layout`, `--keep-shortcuts` | passed to `plasma-fusion setup` |
| `--insecure-no-sig` | release files: HTTPS and SHA256 without the signature |
| `-h`, `--help` | print usage to stdout and exit 0 (embedded heredoc, so `curl ... \| sh -s -- --help` matches a local run) |

The same as environment variables: `PLASMA_FUSION_YES=1`, `PLASMA_FUSION_DRY_RUN=1`,
`PLASMA_FUSION_PACKAGE_ONLY=1`, `PLASMA_FUSION_INSECURE_NO_SIG=1`.

Exit codes: 0 done or nothing to do, 1 error, 2 usage, 3 refused (nothing changed), 4 declined.

## Integrity and safety

- Copr and the PPA: dnf and apt check the repositories' signatures. The AUR package builds the git
  tag `vX.Y.Z?signed` with the release key's full fingerprint in `validpgpkeys`.
- Release files: `SHA256SUMS` must carry a signature by the pinned key (embedded in the script,
  imported into a temporary keyring; the user's keyring is never read). A missing signature, a
  signature by another key, an edited `SHA256SUMS` or a file whose checksum differs stops the
  installer before anything is installed.
- The full profile's Arch repository: its key is embedded and pinned by fingerprint (above), and
  its section has no `SigLevel` line, so pacman requires its packages' signatures as Arch's
  default says.
- No downgrade: a release `.deb` older than the installed package is refused.
- The whole script is one function called on its last line, so a truncated download does nothing.
- The stock installer requires an existing Plasma desktop and sets no package holds. Optional next
  steps it prints but never runs: the login screen (`greeter-apply.sh`, only where
  plasma-login-manager or SDDM's Qt 6 greeter is installed) and the boot splash
  (`plymouth-install.sh --select`, on Fedora, Arch, Debian, Ubuntu and KDE neon; not on NixOS,
  whose module has the option, or Fedora Atomic).
- Uninstall undoes those two first, when they were applied, because the greeter would otherwise
  point at the removed Global Theme and wallpaper: `greeter-restore.sh` when the greeter carries
  greeter-apply.sh's look (its marked block or a greeter wallpaper from Plasma Fusion's backgrounds in
  `/etc/plasmalogin.conf`, or Plasma Fusion's Global Theme in the greeter user's `kdeglobals`), and
  `greeter-restore.sh --greeter sddm` while SDDM's `kde_settings.conf` still chooses Plasma Fusion's
  theme or cursors (read as SDDM reads it, comments cut off; or the theme has a `theme.conf.user`)
  and an SDDM backup exists; each greeter is
  restored on its own, so the other's later settings stay. A theme choice the restore keeps (made by
  hand, or in a file greeter-apply.sh does not write) is named in a note; SDDM falls back to its
  built-in theme once the package is gone, so the uninstall goes on. `plymouth-uninstall.sh` when
  Plymouth's themes hold `plasma-fusion`, with `--remove-plugin`: the packages the splash installer
  added go too where no other installed package needs them (its help says when it checks that; one
   from 0.6.0 or before removes them unchecked, so the installer keeps them there). Pending splash
   state also triggers cleanup when a previous attempt removed the theme files but failed to remove
   the packages. That state is checked with sudo after confirmation because the greeter can make
   its parent directory private. If any helper stops, the Plasma Fusion packages stay installed.
- The setup step runs as the user in the session (`plasma-fusion setup`, which backs up first);
  when it stops, the installer names `plasma-fusion restore --latest` and leaves the packages.

## Test mode and tests

With `PLASMA_FUSION_DEV=1` an unstamped copy runs with test values: `PLASMA_FUSION_DEV_VERSION`,
`_SERIES`, `_COPR_FEDORA`, `_PPA_SERIES`, `_DEB_TARGETS`, `_FULL_FEDORA`, `_FULL_PIN`, `_FULL_REPO`
(default `archledger/plasma-fusion-full`), `_FULL_ARCH` (default empty), `_FULL_ARCH_REPO`
(default the live `SECTION=URL`), test channels
(`PLASMA_FUSION_DEV_DNF_REPO` a dnf base URL, `_APT_REPO` an apt line, `_AUR_SRC` a directory with a
PKGBUILD, `_RELEASE_BASE` a release URL), `_ROOT` (a directory with `etc/os-release`), `_TTY` (a
file the profile question reads its answer from, instead of the terminal), `_KEY`,
`_KEY_FP` (a test signing key), `_ARCH_KEY` and `_ARCH_KEY_FP` (a test Arch repository key in
place of the pinned one), and the Stage 2 Arch restore test hooks (`_ARCH_BUILD_HOOK`,
`_ARCH_RESTORE_HELPER`, `_ARCH_RESTORE_SRC`, `_ARCH_PLASMA_CHECK`, `_ARCH_STOP_HOOK`). A stamped
copy reads none of these.

`tools/tests/installer/run.sh` runs the installer under dash and bash against fake systems (one
os-release file per system), fake package managers that only log their calls, a strict allowlisted
utility `PATH` (projecting only required POSIX/core utilities from the host or `FAKE_PATH_TAIL`, so
host AUR helpers such as `yay`/`paru`, package managers, privilege/system mutators, compilers, and
`plasma-fusion` stay hidden unless listed in a case's fake-tool set), and a fake release signed with
a throwaway key: every channel and refusal above, the session checks, update and
uninstall (with the login screen and boot splash undone first), the signature and checksum failures,
no downgrade, truncated downloads (seven cut points) and a stamped copy that must ignore test
endpoints in the environment (154 checks, 2026-10-02; 8 more for the uninstall and the optional
steps, 2026-10-11; 208 in all on 2026-10-18, with the six packages and an update from a release
before Quick Look and copy text, whose fake dnf refuses to upgrade a package that is not installed,
as dnf5 does; 236 with the apt dry run, whose fake apt-get -s prints a set simulation or fails: neon
(also with `--dry-run`), the PPA and a PPA update behind the release's Plasma refused, a failed dry
run stopping it, an install that upgrades nothing of Plasma let through; 268 with the lock wait on
every apt install and remove and `apt-get update` tried again, 2026-10-21; the full profile's
Copr project from the stamp or `_FULL_REPO`, never from a stamped copy's environment, 2026-11-14;
the profile question with Enter, `1`, `2` and another answer, and no question without a terminal,
with `--full` or `--yes`, on an installed system or `update`, without the full profile for that
Fedora, or on Arch, 2026-11-15; the pin in the plan's words, with a stock KWin newer or older than
it, of its own version, with no pin from the stamp and with no KWin to compare, 2026-11-16; the full
profile on Arch, whose fake pacman answers `-Qq` and resolves a provider (kwin-fusion for kwin):
the stamp's gate and repository, the derivative's warning, and a full machine's status and session
check; and `-h` printing the whole header, 2026-12-14; the Arch full profile's plan, with no AUR
helper, and `--full` on a full Arch machine or with `kwin-fusion` alone, 2026-12-14; `update` on a
full Arch machine or with `kwin-fusion` alone, its plan and its run: `sudo pacman -Syu` with no
`--noconfirm`, no AUR helper (also with none installed), the warning in the plan and after pacman,
also after a pacman that stops (exit 1, no per-user update), and a stock Arch machine's update
still through yay, 2026-12-14; and Stage 2 Arch `--full-restore` and `uninstall`: `--dry-run`
plans without `sudo` including `0700` hidden-record notice, graphical-session and missing
`--package-only` pre-consent refusals, `kwin-fusion`-alone `uninstall`, `0700` missing-`kwin` and
unreadable-record recovery, `pkgver` pre-stop refusal, Step 5 in-place section removal preserving
later user edits, key deletion, record-last deletion, interrupted cleanup retry keeping
  `section_name`, helper exit 4 mapped to exit 3, interrupted full-Arch `uninstall` recovery
  (readable and `0700` hidden records, plus exit-3 refusal on pending `--full-restore` cleanup),
  pre-stop `pgrep` errors and missing `pgrep` refusals, stuck or uninspectable display-manager and
  `getty@tty1.service` stop refusals naming stopped units, unreadable local `desc` metadata errors,
  `gpg.conf` invalid-option keyring inspection errors, duplicate/empty `kwin=` entries in
  `built-against/navigation`, `pacman-conf` `DBPath`/`GPGDir` cleanup refusals, helper exit 3/4
  uninstall wording, Plasma 6 per-user `systemd --user` shutdown (preserving >8-char usernames and
  continuing past unloaded units while skipping idle display managers), disk-backed
  `/var/tmp/pf-arch-chroot.*/var/cache/pacman/pkg/` `CacheDir` for clean and compiler chroots,
  stamped copies ignoring all `PLASMA_FUSION_DEV_ARCH_*` hooks, 2026-12-15; and `PATH` isolation
  regression checks proving unlisted host tools (`yay`, `paru`, `plasma-fusion`, `rpm`, `pgrep`,
  and other package/system mutators in `FAKE_PATH_TAIL` or default host `PATH`) cannot be resolved
  or invoked while `FAKE_PATH_TAIL` still narrows allowlisted utilities, and
  `packaging/release-assets.sh` stamping checks (with stand-in `git` and `podman` under the same
  strict utility allowlist) proving `PF_FULL_ARCH='1'` is stamped by default, `sh -n` and
  `sha256sum -c SHA256SUMS` pass, `PF_FULL_ARCH=''` and `PF_FULL_ARCH=0` omit `--full-arch`,
  invalid values fail with exit 2, and on Arch hosts default vs opt-out stamped copies accept or
  refuse `--full --dry-run`; plus Arch `--full-restore` signed-release `PKGBUILD` authentication
  (signed `file://` tarball extraction ignoring sibling decoy files, rejecting tampered tarballs,
  unsigned `SHA256SUMS`, `install=` / `install+=` scriptlets, and mismatched `pkgver`, never
  contacting `aur.archlinux.org`) and Arch `--full` exit-3 refusal on a pending `complete=1`
  restore record, plus embedded `--help`/`-h` checks verifying stdout output (empty stderr),
  `-y`/`--no-auto` documentation, and identical output when piped via `sh -s -- --help`,
  2026-12-16).
The `packages` workflow runs it with ShellCheck, `dash -n` and `busybox sh -n`.

`tools/tests/packages/arch-full-install.sh` runs `--full` on Arch for real, as root in an
`archlinux:base` container: the installer runs as a user whose `sudo` needs no password, with the
real pacman, pacman-key, vercmp and gpg (only `busctl` and `plasma-fusion` are fakes, and a wrapper
logs each `pacman-key` call). `[core]` and `[extra]` are `file://` repositories of metadata-only
packages (`mkpkg` and `publish` in `arch-full-lib.sh`); the full set mirrors
`fixtures/pins-6.8.4.json` (set 157) and is signed with a disposable key that `_ARCH_KEY` and
`_ARCH_KEY_FP` name. Each check starts from the same system (stock `kwin`, eight stock packages and
`plasma-workspace`; `pacman.conf`, the keyring and the local database from a snapshot): one
transaction with a `kwin` upgrade pending, with the record (`section_name`, `key_fp`), the key's
local signature and the section first; a held member a series ahead and an unsatisfied dependency
refused with nothing changed; a system behind upgraded; a conflict print mode cannot see stopping
the transaction with no package changed and the printed undo commands restoring `pacman.conf` and
the keyring; a wrong fingerprint, a second key or a keyring without a key of its own refused before
`pacman-key`; the section's place past `[options]`, a commented-out section and an `Include`, and
a first repository only an `Include` brings in refused; an existing section kept (without creating
a backup), or refused with another server, in another place, duplicated or carrying a `SigLevel`
line; a rerun after a run stopped once the key and section were added, including a `--lsign-key`
failure on rerun, a fresh `--add` failure (no `--delete` undo), a missing backup file and a rerun
after the user executed the printed undo commands and edited `pacman.conf`, whose record keeps the
right backup; a key present before any run recorded as `present`, and a leftover `complete=1` Arch
record refused with exit 3 leaving `pacman.conf`, the keyring and the record untouched;
a testing repository judged; pacman's lock held by another pacman; a concurrent edit to
`pacman.conf` during `pacman-key` leaving the user's edit untouched and printing only the key undo;
`DisableDownloadTimeout` preserved in `scratch.conf` only when configured; and a malformed set
whose `kwin-fusion` `pkgrel` is below 101 rejected without `complete=1` (16 checks, each under
dash and sh, with `cmp` shadowed on PATH, 2026-12-14). The `packages` workflow's `arch-full` job
runs it.

`tools/tests/packages/arch-full-restore.sh` qualifies Stage 2 Arch `--full-restore` and full-Arch
`uninstall` against real `libalpm` as root in an `archlinux:base` container (19 scenarios under
both `dash` and `sh`, plus the 8-suite C unit harness `tools/system/tests/arch-full-restore-unit.c`
compiled under ASan/UBSan and `-DPF_TEST_HOOKS` commit-fault binaries): series-ahead upgrade (6.8
full to 6.9 stock `[extra]` with dependency/conflict-held `plasma` members and epoch `1:` while
keeping absent members absent), `[extra-testing]` and `[kde-unstable]` repository priority and
`[extra]` fallback, pre-stop and under-lock `pkgver` refusals, matching and newer retries, build
failure leaving host untouched, reordered repositories with identical `.db` digests, ABI-scoped
snapshot drift (tolerating unrelated `[extra]` updates while rejecting build-dependency drift,
incomplete `dep` closures, and zero-`dep` manifests with helper exit 4 mapped to installer exit 3,
both via build hook and real Step 1 clean-chroot `makepkg`), missing held targets, prepare conflicts, strict
prepare verification guards, `-DPF_TEST_HOOKS` commit faults (`PF_TEST_COMMIT_FAULT` set to
`signal_before_tx` or `signal_before_tx_fileconflicts` in `--full-restore`, and `fail_after_remove`
plus `drop_done_event` in both `--full-restore` and `uninstall`, with `0700` broken-state retry
checks on `fail_after_remove` in both modes), failed post-commit checks, interrupted Step 5 key
deletion and retry, pre-existing `section=present`/`key=present` preservation, single-transaction
`uninstall --package-only --yes`, `XferCommand` exit-3 refusal, and end-to-end Step 1 `pacman -r`
(honoring repository `Usage`) + `chroot` `makepkg` (without `devtools`) plus `--sysroot=/host`
compilation without host `cc`/`gcc` on both `--full-restore` and `uninstall` (2026-12-15). The
`packages` workflow's `arch-full` job runs it after `arch-full-install.sh`.

The release-test VMs (docs/RELEASING.md) run it for real on Fedora 44, Arch, Ubuntu 26.10, KDE neon
and Debian testing, with the channels served from the test host.
