<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The full profile's installer, status and login check on Arch (Plan C, stage 1)

Parent design: [Arch full profile](2026-12-10-arch-full-profile-design.md), section C. Interface
from the repository plan: [Plan C uses](../plans/2026-12-10-arch-repository.md) ("**Plan C
(installer, status, login check) uses:**"). Where this document is silent, those two decide.

## Intent

The Arch full-profile repository exists, but no live set does yet
(archledger/plasma-fusion-full-arch, `main` `ff45a8b`). Its hourly watch is paused until test
lanes exist. A lane (Plan D) must test what users will actually run, and on Arch nothing runs
the full profile yet: `install.sh --full` knows only Fedora's Copr.

This stage gives Arch users these:
- `install.sh --full`, which installs the full profile from the signed repository;
- `install.sh update`;
- `plasma-fusion status`, which tells the truth on a full machine;
- the login check, which reads the fork's KWin correctly.

Plan D's Arch lane then exercises exactly this path and posts the results that promotion needs.

## Decided with the owner (2026-12-14)

- **Order:** this installer stage first, then the Arch lane (Plan D), then `--full-restore`.
  This is the spec's rollout order (steps 4 and 5).
- **Staging:** `install.sh --full-restore` on Arch is stage 2 (C2).
  - It must land before the first public Arch release (spec rollout step 8, unchanged).
  - Until then, the lane does not test the way back. No public users are affected, because a
    released installer offers `--full` on Arch only from step 8 on (see "Calls").
  - Stage 1 says so wherever it would otherwise offer a restore (see "Restore until C2").
- **Plasma check before install:** ask pacman in a scratch root (approach B below). No JSON
  parsing in the installer.
- **Systems:** every Arch-like system the installer's `aur` lane matches today (`ID_LIKE=arch`),
  not only Arch itself.

## Calls made in this design (for the owner to check)

- **The pre-check judges the system as `pacman -Syu plasma-fusion-full` would leave it, not as
  it is now.**
  - At a series change Arch's `[extra]` may already have 6.9 while the user still runs 6.8.
  - Only the post-upgrade state shows the refusal that the real install would meet.
- **A released installer does not offer `--full` on Arch until a release stamps it on,** as
  `--full-fedora` gates Fedora today.
  - That stamp is the spec's rollout step 8 (the first public Arch release, with the owner's
    approval), after C2.
  - So no public users run the profile before `--full-restore` exists. Only lanes and test
    machines use it before then.
- **The lane installs with a stamped installer** whose stamp names the candidates section and
  server, as Fedora's lane stamps the candidate Copr project (`fulltest.sh`,
  `stamp-installer.sh --full-repo`). A `PLASMA_FUSION_DEV_*` override is not used.
- **`--full` writes the installer restore record** that C2 needs (spec C: "record stock KWin
  for restore"). It holds:
  - the stock KWin version it replaced;
  - whether the section and the key were added by the installer or were already present;
  - the path of the `pacman.conf` backup.
- **Before C2, `--full-restore` and `uninstall` on a full Arch machine refuse** with an
  explanation. They print no manual steps: a safe way back needs a clean build of the seven, which
  is C2's work.
- **On a system whose os-release `ID` is not `arch`,** `--full` warns that no lane has tested that
  system's own builds. The pre-check still refuses wherever versions do not match.

## Goals

1. **Install.** On Arch, `install.sh --full`:
   - checks the system;
   - adds the repository's key and the live section;
   - installs `plasma-fusion-full` in one pacman transaction that replaces stock `kwin` and
     the seven stock Plasma Fusion packages, with a stock `kwin` upgrade pending or not;
   - leaves the system unchanged whenever it refuses.
2. **Update.** `install.sh update` on a full Arch machine runs `pacman -Syu` with pacman's own
   prompts.
3. **Warn about removal.** The installer and `plasma-fusion status` tell full-profile users:
   if `pacman -Syu` asks `Remove plasma-fusion-full? [y/N]`, answer **no** and wait for a
   matching set (spec C).
4. **Status.** `plasma-fusion status` reports the full profile on Arch as it does on Fedora:
   - the profile from the record (`tag=`), not from a pacman version string;
   - no AUR rebuild hint on a full machine: the full build ships no rebuild hook, and the
     repository rebuilds parts.
5. **Login check.** It reads `kwin-fusion` as KWin.
   - Today, on a full machine, `pacman -Q kwin` answers `kwin-fusion 6.8.4.pf1-<R>`.
   - Plan 1 found the check dropping that line. Current `main` already names `kwin-fusion` at
     `tools/device/gate/plasma-fusion-gate.sh:1431` and `:1501`, so verify what still breaks
     before changing anything.
   - Decide and test how the fork's version is compared and recorded.
6. **Lane hook.** A stamped installer can install from the candidates repository, so that Plan D's
   lane installs a candidate through the real path (see "Calls").
7. **Gate and record.** `--full` on Arch runs only from a stamped installer, and it writes the
   installer restore record that C2 needs (see "Calls").

## Non-goals

- `--full-restore` on Arch (C2) and the lane itself (Plan D).
- Tracking KDE (Plan A), Copr, the Fedora path's behaviour, and AUR packaging.
- Whether candidates get their own signing key. That is still the owner's decision before the
  first promotion. The installer embeds the live repository's key, which is the existing key
  either way.

## Anti-goals (a failure even if it works)

- Changing `/etc/pacman.conf`, the pacman keyring or any package before every check has passed.
- A partial upgrade: holding packages with `IgnorePkg`, or a separate `pacman -S`/`-U` step for
  part of the swap.
- Trusting the repository key without checking its pinned fingerprint.
- A stock (non-`--full`) install ever adding the full repository.
- Answering pacman's conflict question for the user (`--ask`, or anything that removes
  `plasma-fusion-full` without the user's consent).

## Constraints

- `scripts/install.sh` is POSIX `sh`, tested with dash and BusyBox. It never gains `pipefail`
  (AGENTS.md).
  - No `python3` or `jq` is assumed on the user's machine.
  - `pacman`, `pacman-key` and `vercmp` are.
- **The key:** `.github/arch-repo-signing-key.asc`, fingerprint
  `1F324F69214A9DCCCDD8B33857056F29967C6E0E`, stated in `docs/RELEASING.md`.
  - Embed it the way `KEY_ASC` and `KEY_FP` are embedded, check the fingerprint before use, and
    run `pacman-key --add -` and `--lsign-key`.
  - A test compares the embedded block with the file.
- **The live section:**
  `[plasma-fusion-full]` /
  `Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`.
  - It goes FIRST among the repository sections, before `[core]` and `[extra]`, and has no
    `SigLevel` line. That is the full repository's README and ruling R32; the spec says "before
    `[extra]`", and first satisfies both.
  - With the section first, pacman's replace question defaults to yes, so the whole swap fits
    one transaction (Plan 1, pacman 7.1).
- **pacman's print mode (`-Sp`) skips conflict checks** (pacman 7.1, `pacman.c:1292-1298`,
  `sync.c:509`; established in Task 10).
- **The record** `/usr/share/plasma-fusion/full-profile` (`kwin=`, `tag=`) is shipped by the
  `plasma-fusion-full` package (`packaging/arch/plasma-fusion-full.PKGBUILD:35`). The installer
  does not write it.
- Every behaviour change has a test that fails without it, and its `docs/parts/` page is updated
  (AGENTS.md).
- Commits are signed, with one DCO trailer and no attribution.

## Approaches

**Staging `--full-restore`:**
- *Stage it (chosen):* a tested first live set comes sooner and each plan stays smaller; the way
  back arrives before the public release.
- *All of Plan C now:* the lane tests restore from day one, but the first live set waits for
  the largest and riskiest piece (a libalpm transaction helper and about 15 failure cases).

**The Plasma check before install:**
- *A. Parse `set.json`'s pins in the installer:* needs `python3` or `jq`, and duplicates rules
  the metapackage already enforces.
- *B. Ask pacman in a scratch root (chosen):* a temporary configuration and database directory,
  outside `/etc` and `/var/lib/pacman`, with the live section first and the target's Arch
  repositories. The installed packages are visible to it. pacman answers with the same rules
  the real install will meet, and on refusal nothing on the system has changed.
- *C. No pre-check:* the real install refuses, after `pacman.conf` and the keyring have already
  changed, with pacman's raw error.

## Design

### 1. Detection and checks

These run before any change.
- **Lane:** Arch-like systems are detected from os-release, as the existing `aur` lane does
  (`ID_LIKE=arch`). When `ID` is not `arch`, the installer warns as stated under "Calls".
- **Gate:** `--full` on Arch runs only when the installer is stamped for it (a new
  `stamp-installer.sh` option, like `--full-fedora`). Unstamped, it refuses as Fedora's path does
  today.
- **Plasma:** installed and in a supported series (`check_plasma`). `--full` on another system
  keeps today's messages.
- **Already full:** if `plasma-fusion-full` is installed, say so and run nothing but `update`'s
  advice.
- **The scratch root (approach B):**
  - Use the installer's private temporary directory.
  - Its pacman configuration lists the live section first, then the system's own repository
    sections in their order. That keeps `[*-testing]` and `[kde-unstable]` if the user has
    them, because the user's next `pacman -Syu` uses them.
  - Its database directory holds a fresh `sync/` and sees the installed packages, for example
    through a read-only view of `/var/lib/pacman/local`. The builder picks the mechanism and
    shows it never writes the real database.
  - Refresh the scratch databases. This needs the privilege `-Sy` asks for; use the installer's
    `$SUDO`.
- **Judge the post-upgrade state.** Resolve the transaction the real install will run,
  `-Sup plasma-fusion-full` (the full upgrade plus the metapackage), against the installed
  packages.
  - **Dependencies:** every unsatisfied entry is a refusal and names the package.
  - **Conflicts:** print mode skips them. For each package named in the metapackage's versioned
    `conflicts`, take the version the transaction would leave: the printed upgrade if there is
    one, else the installed version. Compare it with the bound using `vercmp`. These are the held
    Plasma members, bounded at the next series. Read the bounds from the scratch database
    (`pacman -Si`).
  - A system that is merely behind passes, because the same transaction upgrades it.
- **Messages:** a refusal says which Plasma package is outside the set's series and what to do.
  If Arch's Plasma is a series ahead, the advice is to wait for the release for that series.

### 2. Changes, in order

Each step reports what it changed if it fails.
1. Write the installer restore record (see "Calls"): the stock KWin version, and whether the
   section and key are already present. Nothing else has changed yet.
2. Check the embedded key's fingerprint, then `pacman-key --add -` and `--lsign-key`, unless the
   record says the key was already present.
3. Back up `/etc/pacman.conf`, then insert the live section before the first repository section.
   If a `[plasma-fusion-full]` section already exists, leave it once its `Server` line matches;
   otherwise refuse. Add the backup's path to the record.
4. Run `pacman -Syu --noconfirm plasma-fusion-full`.
   - `--noconfirm` takes pacman's defaults: yes to replacing stock packages, no to removing a
     conflicting package. So an unexpected conflict aborts the transaction and changes no
     package.
5. If step 4 fails, nothing was installed. Keep the record and the `pacman.conf` backup, and print
   the two exact commands that take the section and key off again, as the Fedora path prints its
   "take the repository off" command.
6. On success, verify:
   - `pacman -Qq kwin` prints `kwin-fusion` (`-Qq`, because a plain `-Q` can match a provider);
   - the seven are the full builds (`pkgrel` 101 or more);
   - the package's `full-profile` record exists.

   Then mark the installer restore record complete, and print the conflict-prompt warning
   (goal 3) and the restore note below.

### 3. Update and status

- `install.sh update` on a full Arch machine runs `pacman -Syu` and keeps pacman's prompts. Then it
  repeats the conflict-prompt warning.
- `plasma-fusion status`:
  - It reads the profile from the record (`tag=`). On Arch the package version looks like
    `6.8.4.pf1`, so the upstream version comes from the tag.
  - It replaces the AUR rebuild advice with "the repository rebuilds the parts" on a full
    machine.
  - It repeats the conflict-prompt warning.
  - Its only pacman query, `pacman -Q kdecoration`, must stay unaffected by `kwin-fusion`
    providing `kwin`, with a test.

### 4. Login check

Read `kwin-fusion` as KWin in the check's pacman query, and decide how `6.8.4.pf1` is compared and
recorded. Keep `fusion-config.sh`'s record consistent with the check. Add a unit test with a fake
pacman whose `-Q kwin` answers `kwin-fusion 6.8.4.pf1-157`, expecting KWin read correctly and not
as absent.

### 5. Restore until C2

Before C2, `--full-restore` and `uninstall` on a full Arch machine refuse with an explanation and
change nothing. They print no manual steps, because a safe way back needs C2's clean build of the
seven. The installer never runs Fedora's restore path on Arch.

### 6. The gate and the lane hook

- `stamp-installer.sh` gains an option that turns `--full` on for Arch, like `--full-fedora`.
  Unstamped, `--full` on Arch refuses.
- It also stamps the section name and server. Releases stamp the live section. Plan D's lane
  stamps the candidates section, `[plasma-fusion-full-candidates]` (or `-beta`) at
  `https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates`, as
  Fedora's lane stamps the candidate Copr project.
- If the owner later gives candidates their own key, the stamp also carries that key and its
  fingerprint.

### 7. Tests

- **Offline (unit):**
  - the embedded key matches the file;
  - the scratch-root check judges the post-upgrade state. It refuses when `[extra]` is a series
    ahead of an installed held member (installed 6.8, repository 6.9), and passes a system that
    is merely behind;
  - it refuses for each case: a dependency outside the series, a held conflict reached, a missing
    package;
  - no change happens on refusal (test mode with `TEST_ROOT`);
  - an unstamped installer refuses `--full` on Arch;
  - the record is written before any change, kept on failure and completed on success;
  - `--full-restore` and `uninstall` refuse on a full Arch machine;
  - a system whose `ID` is not `arch` gets the warning;
  - status on a full machine;
  - the login check with a fake pacman.
- **Real pacman in a disposable Arch root or container**, with `file://` fixture repositories,
  as Task 10's probes do:
  - `pacman -Syu --noconfirm plasma-fusion-full` replaces stock `kwin` and the seven in one
    transaction, with a stock `kwin` upgrade pending (Plan 1 requires this);
  - an unexpected conflict aborts it with no package changed.
- **End to end:** Plan D's lane, in a VM, with the login check and no crash. Not in this stage.

## Left to the builder

- The scratch root's exact mechanism (how it sees the installed packages without writing them).
- The `sh` helpers' names, and where the Arch path sits in `install.sh`.
- The exact message texts, within the content stated here.
- The fixture repositories' contents.
- The docs pages: `docs/full-profile.md`, `docs/parts/installer.md`, the status and gate pages.
