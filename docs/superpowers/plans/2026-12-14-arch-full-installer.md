<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The full profile's installer on Arch (Plan C, stage 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** On every Arch-like system, `install.sh --full` installs the full profile from the signed
Arch repository. Before changing anything, it checks the system in a scratch pacman root. It warns
about removing the metapackage, and it never runs Fedora's paths. `update`, `status`, `uninstall`
and `--full-restore` behave correctly on a full Arch machine.

**Architecture:**
- The Arch path joins `scripts/install.sh`'s existing `aur` lane behind a new stamp, like
  `--full-fedora`.
- The pre-check is a pacman run with its own configuration and database directory.
  - Its sync databases are fresh. Its local database is a link to the installed one, which it
    only reads.
  - It resolves the same transaction the real install will run.
- The swap is one `pacman -Syu --noconfirm plasma-fusion-full` after the key and the section have
  been added.

**Tech Stack:**
- POSIX `sh` (dash, BusyBox): `scripts/install.sh`.
- bash: `packaging/stamp-installer.sh` and the tests.
- pacman 7.x, `pacman-key`, `vercmp` and `repo-add`, in `docker.io/library/archlinux:base`.

**Spec:** [the installer design](../specs/2026-12-14-arch-full-installer-design.md) (approved
2026-12-14), within the parent
[Arch full profile design](../specs/2026-12-10-arch-full-profile-design.md), section C.

## Global Constraints

- **`scripts/install.sh` stays POSIX `sh`:** no bash syntax and no `pipefail`. It must pass
  `dash -n`, `busybox sh -n` and `shellcheck -s sh -S warning`.
- It must not use `python3` or `jq`. It may use `pacman`, `pacman-key`, `vercmp`, `awk`, `sed`,
  `grep` and `sort`.
- **The live section** is exactly:

  ```
  [plasma-fusion-full]
  Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download
  ```

  It goes before the first repository section and has no `SigLevel` line.
- **The repository key:** `.github/arch-repo-signing-key.asc`, fingerprint
  `1F324F69214A9DCCCDD8B33857056F29967C6E0E` (`docs/RELEASING.md:11`). Check the fingerprint
  before `pacman-key --add -` and `--lsign-key`.
- Nothing on the system changes before every check has passed.
- No `IgnorePkg`, no `--ask`, no separate `-S`/`-U` step for part of the swap.
- Run pacman with `LC_ALL=C` wherever its output is parsed.
- Every behaviour change gets a test that fails without it, and its `docs/parts/` page is updated
  (AGENTS.md).
- Commits are signed (`git commit -S -s`) with exactly one DCO trailer and no attribution.
- Text lines are wrapped at 100 columns. Every new file gets an SPDX header.

## Review Focus

1. **`pacman.conf` shapes.** The section must go before the first *repository* section, never
   before `[options]`. That must still hold with `Include =` lines, commented-out sections and
   custom repositories above `[core]`. Owned by Task 3, `check_section_goes_before_core`.
2. **A section the user already has.** An identical `[plasma-fusion-full]` is kept. Another
   `Server` makes `--full` refuse with nothing changed. Owned by Task 3,
   `check_existing_section`.
3. **Rerun after an interruption** (key added, no transaction yet). The second run proceeds
   without adding the key or section twice. Owned by Task 3, `check_rerun_after_interruption`.
4. **Testing repositories enabled.** The pre-check includes `[extra-testing]` when the user has
   it, because `-Syu` would use it. Owned by Task 3, `check_testing_repos_are_judged`.
5. **Another pacman holds the lock.** The scratch check never touches the real lock. The real
   transaction's failure is reported with the undo commands, and no package changes. Owned by
   Task 3, `check_locked_database_reports`.

---

### Task 1: Arch full detection, gate, stamp and the full-machine fixes

**Files:**
- Modify: `scripts/install.sh`:
  - placeholders (:43-56);
  - the dev block (:803-818);
  - `kwin_is_fork` (:146-149);
  - the full gate (:837-843);
  - `status()` (:762-775);
  - `check_session` (:377-392);
  - uninstall (:893-956);
  - full-restore (:958-1006).
- Modify: `packaging/stamp-installer.sh` (options :23-36, validation :40-47, sed :48-56).
- Test: `tools/tests/installer/run.sh`. Extend the fake pacman (:59-63) to answer `-Qq NAME`.
- Docs: `docs/parts/installer.md`, "## The full profile (--full, --full-restore)" (:66) and the
  Arch row (:40).

**Interfaces:**
- Produces, in `install.sh`:
  - the placeholders `PF_FULL_ARCH='@PF_FULL_ARCH@'` (empty or `1`) and
    `PF_FULL_ARCH_REPO='@PF_FULL_ARCH_REPO@'` (`SECTION=URL`);
  - the dev overrides `PLASMA_FUSION_DEV_FULL_ARCH` (default empty) and
    `PLASMA_FUSION_DEV_FULL_ARCH_REPO` (default the live `SECTION=URL`);
  - the variables `FULL_ARCH_SECTION` and `FULL_ARCH_SERVER`, split from the repo value and
    validated: the section matches `^[a-z0-9][a-z0-9-]*$`, the server is `https://` or `file://`;
  - `kwin_is_fork`, true on `aur` when `pacman -Qq kwin` prints `kwin-fusion`.
- Produces, in `stamp-installer.sh`: `--full-arch` (turns the gate on) and
  `--full-arch-repo SECTION=URL` (default `plasma-fusion-full=` plus the live URL).

- [ ] **Step 1: Write the failing tests** in `run.sh`'s style (`osr`, `run`, `no_change`):
  - `full_arch_unstamped_refuses`: `ID=arch`, `--full` without `DEV_FULL_ARCH` exits 3, and the
    message names the Arch full profile as not yet offered. `no_change`.
  - `full_arch_derivative_warns`: `ID=endeavouros ID_LIKE=arch` with `DEV_FULL_ARCH=1` prints
    `no lane has tested`. On `ID=arch` that line is absent.
  - `full_arch_uninstall_refuses`: a full machine (fake `pacman -Q plasma-fusion-full` installed,
    `-Qq kwin` prints `kwin-fusion`). `uninstall` exits 3, the log has no `dnf` line and no
    `pacman -R`, and the message says the restore arrives before the public Arch release.
  - `full_arch_restore_refuses`: the same machine, `--full-restore` exits 3, `no_change`.
  - `full_arch_status_full`: `status` prints `profile: full` on that machine.
  - `full_arch_session_fork_kwin`: `pacman -Q kwin` gives `kwin-fusion 6.8.4.pf1-157` and the
    running KWin's D-Bus version is `6.8.4`. `update`'s session check passes. With the running
    version `6.8.3`, it refuses as today.
  - In the stamp checks (:826-855):
    - `--full-arch` replaces `PF_FULL_ARCH` with `1`;
    - `--full-arch-repo` with a bad section or server exits 2;
    - with no option the default repo is the live `SECTION=URL`;
    - no `@PF_` placeholder remains.
- [ ] **Step 2: Run them and see them fail:** `tools/tests/installer/run.sh build/installer-tests`.
- [ ] **Step 3: Implement.**
  - The Arch gate sits beside the Fedora one (:837-843). On `aur` with `FULL=1`, require
    `PF_FULL_ARCH=1`. Elsewhere, Fedora's checks are unchanged.
  - `kwin_is_fork` gains an `aur` branch.
  - Full-machine uninstall and `--full-restore` on `aur` refuse before any plan line, exit 3.
  - `status()` reports `profile: full` on `aur` from `full_meta_installed`.
  - `check_session` compares the running KWin with the upstream part of a fork version: strip
    `.pf<N>` the way `profile_lines` does in `tools/plasma-fusion`.
  - Keep `-h`'s `sed -n` range correct if the header grows.
- [ ] **Step 4: Run them and see them pass,** together with `dash -n scripts/install.sh`,
  `shellcheck -s sh -S warning scripts/install.sh` and `bash -n packaging/stamp-installer.sh`.
- [ ] **Step 5: Commit:** `Recognise the full profile on Arch and refuse what is not ready yet`.

### Task 2: The embedded Arch repository key

**Files:**
- Modify: `scripts/install.sh`. Add `ARCH_KEY_FP` and `ARCH_KEY_ASC` beside `KEY_FP`/`KEY_ASC`
  (:65-75). Add dev overrides `PLASMA_FUSION_DEV_ARCH_KEY` and `PLASMA_FUSION_DEV_ARCH_KEY_FP`,
  like `_KEY`/`_KEY_FP`.
- Test: `tools/tests/installer/run.sh` (a new check) and `tools/tests/packages/arch-repo-key.sh`.

**Interfaces:**
- Produces: `ARCH_KEY_FP=1F324F69214A9DCCCDD8B33857056F29967C6E0E`, and `ARCH_KEY_ASC`, the
  armored block. The literal holds the file's content without its final newline, as `KEY_ASC`
  does; the test compares the two that way.

- [ ] **Step 1: Write the failing tests:**
  - `arch-repo-key.sh` extracts the `ARCH_KEY_ASC` literal from `scripts/install.sh` and
    compares it byte for byte with `.github/arch-repo-signing-key.asc`;
  - it checks that `ARCH_KEY_FP` equals the fingerprint `gpg --show-keys` prints for the file and
    the pin in `docs/RELEASING.md:11`.
- [ ] **Step 2: Run and see them fail** (podman `archlinux:base`, as `arch-repo-key.sh`'s header
  shows).
- [ ] **Step 3: Implement:** the literal and the fingerprint, in the same quoting style as
  `KEY_ASC`.
- [ ] **Step 4: Run and see them pass,** with `shellcheck -s sh` and `dash -n`.
- [ ] **Step 5: Commit:** `Embed the Arch repository key in the installer`.

### Task 3: The pre-check and the install on Arch (real pacman)

**Files:**
- Modify: `scripts/install.sh`. Add the Arch full functions next to the Fedora ones (:151-292).
  On `aur` with `FULL=1`, `main()` calls them instead of the plan/install lines for yay.
- Modify: `tools/tests/packages/arch-full-lib.sh`. Move `mkpkg` and `publish` there from
  `arch-full-pins.sh` (:77-90, :337-349) and source them from both scripts. No behaviour change
  for `arch-full-pins.sh`.
- Create: `tools/tests/packages/arch-full-install.sh`, run as root in `archlinux:base`.
- Modify: `.github/workflows/packages.yml`, the `arch-full` job (:110-128): run the new script
  and install `sudo` if the test needs the real one.
- Docs: `docs/parts/installer.md` "## Checks before anything changes" (:157);
  `docs/full-profile.md` "## Arch: the full profile's repository", the "Where." bullet (:58-65):
  `install.sh --full` now does this for the user.

**Interfaces:**
- Consumes: Task 1's `FULL_ARCH_SECTION`, `FULL_ARCH_SERVER` and `kwin_is_fork`, and Task 2's
  `ARCH_KEY_ASC`/`ARCH_KEY_FP`.
- Produces, in `install.sh`:
  - `arch_full_check`. It returns 0, or calls `refuse` (exit 3) with nothing changed.
  - `arch_full_swap`. It writes the record, adds the key and the section, runs the transaction
    and verifies. On failure it `die`s with the undo commands. On success it prints
    `FULL_ARCH_WARNING`.
  - `FULL_ARCH_WARNING`, the warning text used verbatim everywhere: `If pacman -Syu asks
    "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.`
  - The record `$(full_restore_file)`:
    - a `#` header line;
    - `system=arch`;
    - `kwin=<stock kwin version>`, or `kwin=` when none is installed;
    - `key=added|present`;
    - `section=added|present`;
    - `pacman_conf_backup=<path>`;
    - `complete=1`, appended last.

- [ ] **Step 1: Write the failing tests** in `arch-full-install.sh`.
  - **Setup:**
    - Use `mkpkg` and `publish` to build fixture repositories under `file://`: an Arch `[core]`
      and `[extra]` with SigLevel Never, and a full repository signed with a disposable key that
      `PLASMA_FUSION_DEV_ARCH_KEY`/`_FP` names.
    - Start from stub stock `kwin 6.8.4-1`, the seven stock Plasma Fusion packages at
      `0.9.1-1`, and `plasma-workspace 6.8.4-1`.
    - The full set mirrors `tools/tests/packages/fixtures/pins-6.8.4.json` (set 157): `depends`
      bounds `X>=6.8.0 X<6.8.80` and `conflicts` `bluedevil>=1:6.8.80 plasma-nm>=6.8.80
      plasma-pa>=6.8.80`.
    - Run `install.sh` unstamped as a non-root user, with `PLASMA_FUSION_DEV=1`, `DEV_FULL_ARCH=1`
      and `DEV_FULL_ARCH_REPO=plasma-fusion-full=file://…`, and a fake `busctl` that answers the
      session check.
    - Reset `/etc/pacman.conf`, the keyring and `/var/lib/pacman/local` between cases from a
      snapshot.
  - **Cases:**
    - `check_installs_in_one_transaction`:
      - `[extra]` also offers stock `kwin 6.8.4-2`, a pending upgrade;
      - `--full --yes` exits 0;
      - `pacman.log` has one "transaction started";
      - `pacman -Qq kwin` prints `kwin-fusion`, and the seven have `pkgrel` 157;
      - the section is first and has no SigLevel;
      - the key is locally signed;
      - the record ends with `complete=1`.
    - `check_series_ahead_refuses`: installed `bluedevil 1:6.8.4-1`, and `[extra]` offers
      `bluedevil 1:6.9.0-1`. Exits 3 naming `bluedevil`. `pacman.conf`, keyring and packages are
      unchanged, and no record exists.
    - `check_behind_passes`: installed `plasma-workspace 6.8.3-1`, `[extra]` offers `6.8.4-1`.
      Installs, and `plasma-workspace` ends at `6.8.4-1`.
    - `check_unsatisfied_refuses`: `[extra]` offers `plasma-desktop 6.9.0-1`, outside
      `<6.8.80`. Exits 3 naming `plasma-desktop`, with nothing changed.
    - `check_conflict_aborts_without_change`: a conflict print mode cannot see. `[extra]` offers a
      new version of an installed, non-held package that conflicts with `kwin-fusion`, which is
      not in the metapackage's `conflicts`. The pre-check passes and the real transaction aborts.
      Exits 1, no package changes, the section and key stay, the record has no `complete=1`,
      and the output prints the two undo commands.
    - `check_wrong_key_refuses`: the dev key's fingerprint does not match `_FP`. Exits before
      `pacman-key --add`, with nothing changed.
    - `check_section_goes_before_core` (Review Focus 1): a `pacman.conf` with `[options]`, a
      commented `#[testing]`, a custom `[mine]` with `Include =`, then `[core]`. The new section
      lands directly before `[mine]` and `[options]` is untouched.
    - `check_existing_section` (Review Focus 2): an identical section is kept and recorded as
      `section=present`. A different `Server` refuses with nothing changed.
    - `check_rerun_after_interruption` (Review Focus 3): the key is already added by a first
      run. The second run records `key=present`, does not add it again and installs.
    - `check_testing_repos_are_judged` (Review Focus 4): `[extra-testing]` is enabled and offers
      `plasma-nm 6.9.0-1`. Refuses, naming `plasma-nm`.
    - `check_locked_database_reports` (Review Focus 5): create `/var/lib/pacman/db.lck` before
      the run. The pre-check, which uses its own database directory, passes. The swap exits 1
      with the undo commands and no package changes.
- [ ] **Step 2: Run and see them fail:**
  `podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base bash
  /src/tools/tests/packages/arch-full-install.sh`.
- [ ] **Step 3: Implement `arch_full_check` and `arch_full_swap`.**
  - **The scratch root,** under `$TMP`:
    - a `pacman.conf` with `[options]` `SigLevel = Never` (it only resolves), the live (or
      stamped) section first, then the system's repository sections in order (from
      `pacman-conf --repo-list` and `pacman-conf -r NAME Server`);
    - `DBPath` `$TMP/db`, whose `local` is a symbolic link to `/var/lib/pacman/local`.
  - **The check:**
    - `$SUDO pacman --config … --dbpath … -Sy`;
    - then `LC_ALL=C pacman … -Sup --print-format '%n %v' plasma-fusion-full`. Any
      `unable to satisfy` line is a refusal naming the package;
    - read `Conflicts With` from `-Si plasma-fusion-full`. For each `NAME>=VER`, take the version
      `-Sup` printed for NAME, else the installed one. Refuse when `vercmp` gives at least 0.
  - **The swap,** in the design's order: record, key, `pacman.conf` backup and insert, then
    `pacman -Syu --noconfirm plasma-fusion-full`, then verify, then `complete=1`.
- [ ] **Step 4: Run and see them pass.** Also run `bash tools/tests/packages/arch-full-pins.sh
  --stubs /tmp/w /tmp/set` (unchanged behaviour after the helper move), `shellcheck` and
  `dash -n`.
- [ ] **Step 5: Commit:** `Install the full profile on Arch after checking it in a scratch root`.

### Task 4: Update, the warnings and the rebuild advice on a full Arch machine

**Files:**
- Modify: `scripts/install.sh`, update (:1021-1058) on `aur` when `full_meta_installed`.
- Modify: `tools/plasma-fusion`, `status()` (:415-463), for the conflict-prompt warning on a full
  Arch machine.
- Modify: `tools/device/gate/plasma-fusion-gate.sh`, `style_way` for `DB=pacman` (:1668-1674),
  so a full machine does not advise `yay -S --rebuild`.
- Tests: `tools/tests/installer/run.sh`, `tools/tests/status-unit.sh` and
  `tools/device/tests/gate-unit.sh`.
- Docs: `docs/parts/installer.md` (update); `docs/parts/system.md` "## The profile and the
  compositor's capabilities" (:77); `docs/parts/gate.md` (:221/:247 rows and :736-739).

**Interfaces:**
- Consumes: Task 1's `kwin_is_fork` and `full_meta_installed`, and Task 3's
  `FULL_ARCH_WARNING`. `tools/plasma-fusion` repeats the same text; a test compares the two.

- [ ] **Step 1: Write the failing tests:**
  - `run.sh` `full_arch_update`: on a full Arch machine, `update` runs `pacman -Syu` without
    `--noconfirm` and without yay. The log has `sudo pacman -Syu`, and the output has the
    warning.
  - `status-unit.sh`: with an Arch pin record (`6.8.4.pf1-157 v6.8.4-pf1`), `status` prints the
    warning. A Fedora record does not.
  - `gate-unit.sh`: with `DB=pacman` and `kwin-fusion` installed, the style advice names the
    repository update (`pacman -Syu`) and not `yay -S --rebuild`. A stock pacman machine keeps
    today's advice.
- [ ] **Step 2: Run and see them fail:** `tools/tests/installer/run.sh build/installer-tests`;
  `tools/tests/status-unit.sh build/status-unit`; `tools/device/tests/gate-unit.sh build/gate`.
- [ ] **Step 3: Implement.** Keep pacman's prompts in update (no `--noconfirm`). Print the
  warning after `-Syu` and in status. In the gate's `style_way`, choose the advice from whether
  `kwin-fusion` is installed.
- [ ] **Step 4: Run them and see them pass,** with `tools/checks/shellcheck.sh` on the changed
  scripts and `bash -n tools/plasma-fusion`.
- [ ] **Step 5: Commit:** `Update a full Arch machine through pacman and say what not to answer`.

---

## Self-review (done when writing)

- **Spec coverage:**
  - goal 1 is Tasks 2 and 3;
  - goal 2 is Task 4;
  - goal 3 is Tasks 3 and 4 (the swap, update and status print `FULL_ARCH_WARNING`);
  - goal 4 is the profile line (Task 1) and status (Task 4);
  - goal 5: the login check already reads `kwin-fusion` (gate-unit v1b, `:1929-1958`), so there
    is no task;
  - goal 6 (the lane hook) is Task 1's stamp;
  - goal 7 (gate and record) is Tasks 1 and 3;
  - the calls: post-upgrade check (Task 3), stamp gate (Task 1), stamped lane (Task 1), record
    (Task 3), refusals before C2 (Task 1), derivative warning (Task 1).
- **Names used across tasks:** `kwin_is_fork`, `full_meta_installed`, `FULL_ARCH_SECTION`,
  `FULL_ARCH_SERVER`, `ARCH_KEY_ASC`, `ARCH_KEY_FP`, `arch_full_check`, `arch_full_swap`,
  `FULL_ARCH_WARNING`.
