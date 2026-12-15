<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Restoring stock KWin and uninstalling the full profile on Arch (Plan C, stage 2)

Parent design: [Arch full profile](2026-12-10-arch-full-profile-design.md), section C. Repository
plan contract: [Plan C `--full-restore`](../plans/2026-12-10-arch-repository.md) (lines 368–447).
Stage 1 spec: [Arch full installer (stage 1)](2026-12-14-arch-full-installer-design.md). Lane
spec: [Arch full-profile VM test lane](2026-12-14-arch-full-lane-design.md) (Step 7 seam). Where
this document is silent, those four documents decide.

## Intent

Plan C stage 1 (`3816a638`) shipped `install.sh --full`, `install.sh update`, `plasma-fusion
status`, and the login check on Arch, and Plan D (`a681613b`) shipped the Arch full-profile VM
qualification lane. Both stages intentionally left `--full-restore` and `uninstall` on a full Arch
machine refusing with exit 3 until stage 2 lands, because the first public Arch full-profile
release (rollout step 8) cannot ship without a verified way back to stock KWin.

Returning from the full profile on Arch is fundamentally harder than on Fedora:

- On Arch, `kwin-fusion` provides `kwin` on the host, so building stock `plasma-fusion` directly on
  the host could link `plasma-fusion-navigation` against the fork.
- Building stock `plasma-fusion` in a clean chroot against a newer `[extra]` (for example when
  `[extra]` is a Plasma series ahead of the installed full set) carries the opposite hazard: the
  stock AUR `PKGBUILD` does not pin a Plasma series, so a separate `pacman -U` could leave the
  seven stock packages installed against the old Plasma series.
- Downgrading the seven packages from full `pkgrel` (>= 101) to AUR `pkgrel` (<= 99) at the same
  `pkgver` while simultaneously removing `plasma-fusion-full` and `kwin-fusion`, installing stock
  `kwin`, and upgrading held `plasma` group members plus the rest of the system cannot be done
  safely with two `pacman` invocations. It requires **one `libalpm` transaction** with strict
  target and post-commit verification.

Stage 2 implements that safe way back, qualifies every required success and failure path in real
disposable Arch roots, replaces the stage 1 refusal seam in `fulltest-arch.sh` with real
`--full-restore`, stock-fallback, and `uninstall` verification, and completes the documentation
updates ahead of rollout step 8.

## Decided with the owner (2026-12-14)

- **Helper delivery (Option A):** Implement the `libalpm` transaction helper as a small,
  self-contained C11 source file (`tools/system/arch-full-restore.c`, linked only against
  `-lalpm`) shipped in the `plasma-fusion` package (`/usr/share/plasma-fusion/tools/system/`) and
  as a signed GitHub release asset (`arch-full-restore.c`, verified by `SHA256SUMS` +
  `SHA256SUMS.asc`). Compile it on demand against the host's own `/usr/include` and `/usr/lib`
  headers and `libalpm.so`: directly via host `cc`/`gcc` when installed, or via `gcc --sysroot`
  inside the disposable chroot with host `/usr/include` and `/usr/lib` bind-mounted read-only.
  This requires zero changes to `archledger/plasma-fusion-full-arch`, keeps `plasma-fusion` and
  `plasma-fusion-full` `arch=(any)`, survives future `libalpm` SONAME bumps, and can restore older
  pre-stage-2 full sets (such as candidate set `103`).
- **Clean chroot without `devtools`:** Bootstrap the clean build chroot using Arch `base` tools
  only (`pacman -r` with the host's non-full repositories in priority order + `systemd-nspawn`,
  with a plain `chroot` fallback for unprivileged CI containers). Never require or install
  `devtools` or `arch-install-scripts` on the host.
- **Plasma-stopped boundary and full `uninstall`:**
  - Keep Plasma stopped through the `libalpm` swap and Step 5 verification.
  - Refuse to execute the swap when invoked from inside an active Plasma graphical session
    (preventing the installer from killing its own terminal), telling the user to log out to a TTY
    or SSH.
  - On full-Arch `uninstall`, run one `libalpm` transaction that removes `plasma-fusion-full`,
    `kwin-fusion`, and the installed `plasma-fusion*` packages while installing stock `kwin` and
    upgrading held `plasma` members + full sysupgrade, without building the seven stock AUR
    packages only to delete them.
- **Fold in PR #322 polish:** Include the 1-sentence Fedora provenance wording clarification in
  `docs/full-profile.md` (separating Arch `%XDATA%` cryptographic verification from Fedora's
  version/snapshot cross-check + operator Copr provenance) and the two small test tightenings
  (`test-fulltest-arch.py` `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` assertion; `test-fulltest.py`
  `_clean_lane_env` inherited `PF_POST_STATUS` regression check).

## Calls made in this design (for the owner to check)

- **Record `section_name` and `key_fp` in `full-restore.txt`, with live-config fallback:** Stage 1
  wrote `system=arch`, `kwin=`, `key=`, `section=`, `pacman_conf_backup=`, and `complete=1`,
  without recording which section name or key fingerprint was added. Stage 2 extends stage 1's
  `arch_full_swap` to also record `section_name=<SECTION>` and `key_fp=<FP>`. At restore or
  uninstall time, `RESTORE_SECTION` is resolved against the live `pacman-conf --repo-list`:
  recorded `section_name=` only if currently configured, else `$FULL_ARCH_SECTION` if configured,
  else a unique configured member of `{plasma-fusion-full, plasma-fusion-full-candidates,
  plasma-fusion-full-beta}` whose `Server` matches `archledger/plasma-fusion-full-arch` or
  `$FULL_ARCH_SERVER`. This keeps `full-arch-guest.sh switch-repo` untouched (preserving
  `fulltest-arch.sh`'s `switch-repo changed no restore record` invariant) and handles users who
  moved between `-candidates`/`-beta` and live `[plasma-fusion-full]`, while refusing to delete
  any unrecorded third-party repository.
- **In-place section removal at cleanup instead of overwriting `/etc/pacman.conf` from backup:**
  During Step 5 cleanup when `section=added`, remove only the `[<RESTORE_SECTION>]` stanza from
  `/etc/pacman.conf` atomically (verifying via `pacman-conf --repo-list` that only that section
  was removed and every other repository remains intact) instead of blindly restoring a potentially
  months-old `pacman_conf_backup` that would clobber later user edits (such as enabling
  `[multilib]` or `[extra-testing]`). Delete the backup file and `full-restore.txt` last.
- **Refuse `XferCommand` cleanly in `arch-full-restore.c`:** `libalpm` does not execute
  `XferCommand` natively; implementing a custom `alpm_cb_fetch` fork/exec/sandbox handler inside
  a root C binary adds unnecessary privilege-escalation surface, while silently ignoring it would
  bypass a host's configured downloader/proxy. `arch-full-restore.c` therefore checks
  `pacman-conf XferCommand` and refuses with exit `3` (nothing changed) if set, instructing the
  user to comment out `XferCommand` temporarily so `libalpm`'s built-in downloader runs.
- **Exit-code boundary (`install.sh` keeps exit `4` strictly `declined`):** `pf-arch-restore`
  exits `4` internally on snapshot drift / repository-order mismatch under lock, and `install.sh`
  translates that exit `4` to `install.sh` exit `3` (`refused (nothing changed)`), preserving
  `install.sh`'s documented exit-code contract (`0`/`1`/`2`/`3`/`4`).
- **Pre-consent refusal of active graphical sessions and non-`--package-only` full `uninstall`:**
  `--dry-run` works anywhere without `sudo` (skipping `check_session`). On a real run, after
  printing the plan and **before** `consent()`, `plasma-fusion restore`, and `sudo -v`,
  `install.sh` refuses (exit `3`, zero mutations) if invoked from inside a running graphical
  Plasma session (`arch_in_graphical_session`) or on full-Arch `uninstall` without
  `--package-only` (when `plasma-fusion` is installed, so the user runs `plasma-fusion restore`
  in-session first). When invoked from a TTY/SSH while Plasma is still running on another VT,
  Step 1 builds and runs the `pkgver` refusal check while Plasma stays untouched, and only then
  stops Plasma before Step 2.
- **Root-only (`0700`) `/var/lib/plasma-fusion` pending-cleanup and partial-commit detection:**
  When `plasma-fusion-full` and `kwin-fusion` are absent and `full_record_hidden` is true:
  `--dry-run` prints an honest note without calling `sudo` and exits `0`; a real run asks for
  consent + `sudo -v`, inspects `full-restore.txt`, and handles three distinct states:
  1. No `system=arch` record -> exit `0` ("nothing to do").
  2. `system=arch` record with verified stock `kwin` and clean stock (or uninstalled) state ->
     finishes interrupted section/key cleanup and deletes `full-restore.txt` last.
  3. `system=arch` record with missing `kwin` or leftover partial full packages (post-removal
     commit failure) -> refuses to claim "stock", keeps `full-restore.txt`, prints exact package
     state and recovery steps, and exits `1`.
- **No `--inject-fault` backdoor in the shipped root C helper:** Shipped `arch-full-restore.c`
  contains zero fault-injection flags. Container tests exercise real failure paths via fixture
  repositories, config edits, and (only for post-removal commit failure / missing
  `ALPM_EVENT_TRANSACTION_DONE` and prepare-verifier edge cases) real `SIGINT` interruption
  (`alpm_trans_interrupt`) or a test-only `-DPF_TEST_HOOKS` / C unit build in
  `tools/tests/packages/arch-full-restore.sh`.
- **Stage 2 Step 7 scope and `--aur-channel local` in `fulltest-arch.sh`:**
  - Step 7 targets post-stage-2 candidate sets (which ship `/usr/share/plasma-fusion/tools/system/
    arch-full-restore.c` inside `plasma-fusion`; post-stage-2 releases also publish
    `arch-full-restore.c` signed by `SHA256SUMS.asc` for partial-removal recovery).
  - Allow `--aur-channel public|local` in `fresh` mode as well as `switch` mode (default
    `public`). On `public`, Step 7 runs the stamped `~/install.sh --full-restore --yes`. On
    `local` (pre-release candidate whose tag is not yet in public AUR), `fulltest-arch.sh` stages
    only `PKGBUILD` + source tarball into `~/aur` without touching host `pacman` (never calling
    `lane-env.sh`'s `pacman -Syu base-devel git`) and runs an unstamped copy of `install.sh` with
    `PLASMA_FUSION_DEV=1 PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` (where Step 1 skips the
    `validpgpkeys` check for local uncommitted tarballs, matching `arch.sh`).
  - When restored stock `kwin` has a different upstream version than the fork, Step 7 checks that
    first login reports `profile: stock` (in login-check safe mode), runs `insession
    "plasma-fusion update"` + `relogin` (as `--full-restore` instructs), and then asserts
    `switched off: nothing`, intact Plasma Fusion theme, rebuilt idle `navigation`, working
    switcher, and refused tiler.

## Goals

1. **`install.sh --full-restore` on Arch:** Return a full-profile Arch machine to stock `kwin` and
   freshly clean-chroot-built stock versions of all seven Plasma Fusion packages in one verified
   `libalpm` transaction, honoring host repository order, mirrors, signature policy, hooks, and
   package protections (`IgnorePkg`, `IgnoreGroup`, `HoldPkg`, `NoUpgrade`, `NoExtract`), leaving
   the host untouched on any pre-commit failure and deleting `full-restore.txt` only after full
   verification and cleanup succeed.
2. **`install.sh uninstall` on a full Arch machine:** Remove `plasma-fusion-full`, `kwin-fusion`,
   and all installed `plasma-fusion*` packages (including `plasma-fusion-debug` if present) while
   installing stock `kwin` and upgrading installed held `plasma` group members + full sysupgrade
   in one verified `libalpm` transaction, followed by the same verified section/key/record cleanup.
3. **No stamp gate on recovery:** `--full-restore` and full-Arch `uninstall` work from any
   stamped or unstamped installer copy without requiring `PF_FULL_ARCH=1` and bypass the
   Plasma-series gate (matching Fedora's recovery guarantee).
4. **Status consistency:** Update `tools/plasma-fusion` so an Arch full-profile KWin mismatch note
   also names `install.sh --full-restore` once stage 2 ships, keeping `status-unit.sh` passing.
5. **Comprehensive real-`libalpm` qualification tests in CI:** Add
   `tools/tests/packages/arch-full-restore.sh` (wired into `.github/workflows/packages.yml`'s
   `arch-full` job) exercising every single scenario and failure mode required by
   `2026-12-10-arch-repository.md` (lines 427–447) using the actual compiled `arch-full-restore.c`
   binary and real `libalpm` in disposable Arch roots, plus `tools/tests/installer/run.sh` unit
   checks under `dash` and `bash`.
6. **End-to-end VM lane integration:** Replace Step 7's stage 1 refusal seam in
   `tools/tests/release-vm/fulltest-arch.sh` with `--full-restore` (in `fresh`), stock relogin,
   stock fallback probes, and `uninstall` (in all modes), updating `test-fulltest-arch.py` and
   `test-fulltest.py`.
7. **Documentation:** Update `docs/parts/installer.md`, `docs/full-profile.md` (including the
   Fedora provenance clarification), `docs/parts/release-tests.md`, and `docs/parts/system.md`.

## Non-goals

- Changes to `archledger/plasma-fusion-full-arch` (`build-set.sh`, `stamp.sh`, `manifest.py`,
  `watch.yml`).
- Changing `plasma-fusion` or `plasma-fusion-full` from `arch=(any)` to `arch=(x86_64)`.
- Enabling `watch.yml`, dispatching hosted candidate builds, or stamping `--full-arch` in
  `packaging/release-assets.sh` (rollout step 8 remains a separate owner-approved release step).
- Changes to Fedora's `--full-restore` path, Debian/Ubuntu/NixOS channels, or `kwin` fork code.
- Allowing general package downgrades (only the seven `plasma-fusion*` packages may downgrade,
  and only from full `pkgrel >= 101` to stock `pkgrel <= 99` at equal `pkgver`).

## Anti-goals (a failure even if it technically works)

- Using two `pacman` transactions (e.g. `pacman -Rdd` followed by `pacman -S`/`-U`) or a mock in
  place of one real `libalpm` transaction.
- Building stock `plasma-fusion` on the host where `kwin-fusion` provides `kwin`.
- Stopping Plasma, refreshing host sync databases, or mutating any host package/config/keyring
  before Step 1's build, `built-against/navigation` check, and `pkgver` refusal check pass.
- Running the swap while Plasma is still running, or killing the user's own Konsole terminal.
- Allowing `libalpm` question callbacks to auto-answer yes to conflicts, replacements, ignored
  packages, corrupted package deletion, provider selection, or unknown key imports.
- Deleting `/etc/pacman.conf`'s full section, the repository key, or `full-restore.txt` before
  Step 5 verification passes, or deleting `full-restore.txt` before section and key cleanup
  succeed and are verified.
- Relying on `alpm_trans_commit() == 0` alone without confirming `ALPM_EVENT_TRANSACTION_DONE`.
- Pulling in absent `plasma` group members or reading held names from today's `[extra]` `plasma`
  group instead of the installed `plasma-fusion-full` package's `depends` and `conflicts`.
- Installing `devtools`, `arch-install-scripts`, `gcc`, or `pyalpm` onto the host system.

## Constraints

- `scripts/install.sh` remains strict POSIX `sh`, tested under `dash`, `bash`, and `busybox sh`
  (`shellcheck -s sh -S warning`, `dash -n`, `busybox sh -n`), never using `pipefail`.
- `tools/system/arch-full-restore.c` is C11 (`-std=c11 -Wall -Wextra -Werror`), formatted with
  `.clang-format` (KDE style, enforced by `.github/workflows/style.yml`), analyzed by CodeQL
  `c-cpp`, linking only `-lalpm` and libc, with SPDX GPL-2.0-or-later header.
- Only Arch `base` tools are assumed on the host (`pacman`, `pacman-conf`, `pacman-key`, `vercmp`,
  `gpg`, `curl`, `sudo`, `systemd-nspawn`, `chroot`, `unshare`, `tar`/`bsdtar`, `sha256sum`,
  `awk`, `sed`, `grep`, `glibc` headers/CRT, `libalpm.so`/`alpm.h`, `libarchive` headers).
- Every new/changed file stays REUSE-compliant (`reuse lint`), wrapped at 100 columns, with GPG
  signed commits carrying sole `Signed-off-by` DCO trailer and zero AI attribution.

## Approaches considered

### Delivering the `libalpm` transaction helper

| Approach | Trade-offs | Decision |
| --- | --- | --- |
| **A. C11 source (`tools/system/arch-full-restore.c`) in `plasma-fusion` + release assets, compiled on demand against host headers/`libalpm`** | Zero changes to `plasma-fusion-full-arch`; keeps `plasma-fusion` and `plasma-fusion-full` `arch=(any)`; immune to future `libalpm` SONAME bumps; restores pre-stage-2 full sets too. Minor cost: full `uninstall` on a host without `gcc` briefly bootstraps a disposable compiler chroot (~30 s). | **Chosen by owner** |
| **B. Prebuilt ELF binary inside `plasma-fusion-full` (`arch=(x86_64)`)** | Instant `uninstall` and automatic `libalpm.so` soname tracking in `full-arch`. Requires coordinated PR across `plasma-fusion-full-arch` (`build-set.sh`, `stamp.sh`, `arch-full-stamp.sh`, fixtures) and cannot restore pre-stage-2 sets like `103`. | Rejected |
| **C. Python + `ctypes` or `pyalpm`** | `pyalpm` is not installed by default on Arch KDE; `ctypes` cannot safely handle `alpm_cb_log`'s `va_list` or ABI-volatile `alpm_event_t`/`alpm_question_t` C unions. | Rejected |

### Clean chroot build (Step 1)

| Approach | Trade-offs | Decision |
| --- | --- | --- |
| **1. `pacman -r` + `systemd-nspawn` (with `chroot` fallback)** | Uses only Arch `base` tools (`pacman`, `systemd`, `coreutils`, `util-linux`); zero host packages installed; honors host's exact non-full repository order and mirrors. | **Chosen** |
| **2. `devtools` (`mkarchroot`/`makechrootpkg`)** | Not installed on default Arch KDE or `prov-arch.sh` VMs; pulls ~100 MB of maintainer VCS/TUI deps onto the host, violating the zero-host-mutation rule before restore. | Rejected |

## Design

### 1. Restore record extension and compatibility (`scripts/install.sh`)

Stage 1's `arch_full_swap` writes `/var/lib/plasma-fusion/full-restore.txt`:

```text
# Plasma Fusion full profile on Arch: the system before install.sh --full (complete=1: it installed)
system=arch
kwin=<stock-kwin-version>
key=<added|present>
section=<added|present>
section_name=<FULL_ARCH_SECTION>
key_fp=<ARCH_KEY_FP>
pacman_conf_backup=<path-or-empty>
complete=1
```

- `section_name` and `key_fp` are newly written by `arch_full_swap` (and preserved across
  interrupted `--full` reruns).
- When `--full-restore` or full-Arch `uninstall` reads `full-restore.txt` (via `full_record_lines`,
  using `sudo` when `/var/lib/plasma-fusion` is `0700`):
  - If `full_record_lines` fails (record hidden and `sudo` cannot read it): refuse/die with
    nothing changed, matching Fedora's behavior.
  - Determine `RESTORE_SECTION` against the live `pacman-conf --repo-list`:
    1. `section_name=` from record if valid AND currently present in `pacman-conf --repo-list`;
    2. else `$FULL_ARCH_SECTION` if currently present in `pacman-conf --repo-list`;
    3. else if exactly one of `{plasma-fusion-full, plasma-fusion-full-candidates,
       plasma-fusion-full-beta}` is currently present in `pacman-conf --repo-list` with a
       `Server` matching `https://github.com/archledger/plasma-fusion-full-arch/` or
       `$FULL_ARCH_SERVER`, use that (handling `fulltest-arch.sh update`'s `switch-repo` and
       manual channel moves without touching `full-restore.txt` during `switch-repo`);
    4. else `$FULL_ARCH_SECTION`.
  - Determine `RESTORE_KEY_FP`: `key_fp=` from record if present and valid (40 uppercase hex);
    otherwise `$ARCH_KEY_FP`.
  - Determine `RESTORE_SECTION_MANAGED` (`added` vs `present`): `added` when `section=added` in
    the record AND `RESTORE_SECTION` either matches `section_name=` or is one of the three known
    `plasma-fusion-full*` sections with matching `archledger/plasma-fusion-full-arch` /
    `$FULL_ARCH_SERVER` server (never deleting an unrelated third-party repository); `present`
    otherwise. When no record exists, `RESTORE_SECTION_MANAGED=added` only if `RESTORE_SECTION`
    equals `$FULL_ARCH_SECTION` with matching `$FULL_ARCH_SERVER`, else `present`.
  - Determine `RESTORE_KEY_MANAGED` (`added` vs `present`, default `present` when no record exists
    so an unknown pre-existing key is never deleted).

### 2. Entry checks, dry run, and Plasma-stopped gate (`scripts/install.sh`)

#### 2.1 Mode gating (`main`)

- Remove `arch_full_no_way_back` refusals for `--full-restore` and `uninstall` on Arch.
- `--full-restore` on Arch:
  - Requires no `--full-arch` stamp and skips `check_plasma` and `check_session`.
  - Rejects setup flags (`--light`, `--dark`, etc.), exit 3.
  - Enters the Arch restore flow whenever ANY of these hold:
    - `full_meta_installed || kwin_is_fork`, OR
    - `full-restore.txt` is readable with `system=arch` (`arch_has_readable_record`), OR
    - `full_record_hidden` is true (root-only `0700` `/var/lib/plasma-fusion`: cannot know
      without `sudo` whether a `system=arch` record awaits cleanup or recovery).
  - If none hold: prints `"the full profile is not installed (this system runs the stock
    profile); nothing to do."` and exits `0`.
- `uninstall` on Arch:
  - Skips `check_plasma` when `full_meta_installed || kwin_is_fork` (existing line 1288) or when
    `arch_has_readable_record` / `full_record_hidden` with no `plasma-fusion` installed.
  - Skips `check_session` on full-Arch `uninstall` (`full_meta_installed || kwin_is_fork`) and on
    pending-record cleanup so `--dry-run` works anywhere (both inside Plasma and from TTY/SSH).
  - If neither full-Arch nor `installed` nor `arch_has_readable_record` nor `full_record_hidden`:
    prints `"Plasma Fusion is not installed; nothing to do."` and exits `0`.
- `status` and `install.sh --full`:
  - Update stage 1's `--full` plan and post-install notes to say `--full-restore` returns to stock
    KWin (removing the `"no way back to stock KWin on Arch yet"` text).

#### 2.2 Dry run (`--dry-run`)

Both `install.sh --full-restore --dry-run` and `install.sh uninstall --dry-run` on Arch work
anywhere (inside or outside Plasma), ask for no `sudo`, touch nothing, and exit `0`:

- When `full_meta_installed || kwin_is_fork` is true:
  - For `--full-restore`: prints the ordered 5-step plan (Step 1 clean chroot build + `pkgver`
    check before stopping Plasma; keeping Plasma stopped; Step 2–4 single `libalpm` transaction
    excluding `[<RESTORE_SECTION>]` removing `plasma-fusion-full` + `kwin-fusion`, installing
    stock `kwin`, upgrading held `plasma` members + full sysupgrade, installing the seven staged
    stock packages; Step 5 verification + ordered removal of section, key, and `full-restore.txt`
    last; note to run `plasma-fusion update` in the next Plasma session if KWin's upstream version
    changes).
  - For full-Arch `uninstall`: prints the ordered plan (run `plasma-fusion restore` in-session
    first unless `--package-only`; greeter/splash restore if styled; keeping Plasma stopped;
    single `libalpm` transaction removing `plasma-fusion-full`, `kwin-fusion`, and installed
    `plasma-fusion*` packages while installing stock `kwin` + held upgrades + full sysupgrade;
    Step 5 verification + ordered cleanup).
- When `full_meta_installed || kwin_is_fork` is false:
  - If `arch_has_readable_record` is true: prints the pending-cleanup/recovery check plan
    (recheck stock state, finish section/key cleanup if stock, or report broken state if `kwin` is
    missing) and exits `0`.
  - If `full_record_hidden` is true: prints a note that `/var/lib/plasma-fusion` is root-only so
    `--dry-run` cannot inspect `full-restore.txt` without `sudo` (re-run without `--dry-run` to
    check and finish pending cleanup if needed) and exits `0` without calling `sudo`.

#### 2.3 Active Plasma detection, pre-consent refusals, and stopping

Helper `arch_plasma_running()` checks whether any `kwin_wayland`, `kwin_x11`, or `plasmashell`
process is running (via `pgrep -x`, or test override in `PLASMA_FUSION_DEV=1` mode via
`PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK`).

Helper `arch_in_graphical_session()` checks whether the installer itself is running inside a
graphical session (`[ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${DISPLAY:-}" ]` combined with
`arch_plasma_running` or `XDG_CURRENT_DESKTOP` containing `KDE`).

Exact control flow for full-Arch `--full-restore` and full-Arch `uninstall`:

1. Print `Plan:`.
2. If `DRY=1`: print `"Dry run: nothing was changed."` and exit `0`.
3. **Pre-consent refusals (BEFORE `consent()`, `plasma-fusion restore`, and `sudo -v`, exit `3`,
   zero mutations):**
   - When `full_meta_installed || kwin_is_fork` is true:
     - If `arch_in_graphical_session` is true: refuse exit `3`, explaining that Plasma must be
       stopped during the Arch swap and stopping it from inside the desktop would kill the
       terminal; instruct the user to log out (for `uninstall` when `plasma-fusion` is installed,
       after running `plasma-fusion restore` in-session), switch to a TTY (`Ctrl+Alt+F3`) or SSH,
       and re-run the command there.
     - For full-Arch `uninstall` when `PACKAGE_ONLY=0` and `plasma-fusion` is installed (even from
       TTY/SSH): refuse exit `3`, telling the user to run `plasma-fusion restore` inside their
       Plasma session first (if they want their desktop settings restored), then log out and run
       `install.sh uninstall --package-only`. (When `kwin-fusion` is installed alone without
       `plasma-fusion`, no per-user restore is needed, so `uninstall` proceeds directly.)
4. `consent` -> `$SUDO -v`.
5. If `full_meta_installed || kwin_is_fork` is false (entered via `arch_has_readable_record` or
   `full_record_hidden`): read `full-restore.txt` via `full_record_lines`:
   - If absent or not `system=arch`: print `"nothing to do"` and exit `0`.
   - If `system=arch` and stock `kwin` is present with verified clean stock (or uninstalled) state:
     finish Step 5 cleanup (section, key, then delete `full-restore.txt` last) and exit `0`.
   - If `system=arch` and `kwin` is absent or partial full packages remain (post-removal commit
     failure): keep `full-restore.txt`, section, and key intact, print exact package state and
     recovery commands before starting Plasma, and exit `1`.
6. Run **Step 1** (`--full-restore` only: clean chroot build + `built-against/navigation` check +
   `pkgver` refusal check). Nothing on the host is changed and Plasma (if still running on another
   VT) has NOT been stopped yet.
7. **Before Step 2 (`arch_stop_plasma`):** If `arch_plasma_running` is still true (invoked from
   TTY/SSH while Plasma is running on another VT):
   - Stop any active display manager service (`sddm`, `plasmalogin`, `plasma-login-manager`) and
     `getty@tty1` only if `tty1` owns a Plasma session, terminate active graphical KDE logind
     sessions (`loginctl terminate-session`), and poll up to 20 s for `arch_plasma_running` to
     become false.
   - If `arch_plasma_running` is STILL true after 20 s: refuse/die with nothing on the host
     changed (section, key, packages, and record untouched).
   - Never restart Plasma automatically during Step 2–5; keep it stopped through swap,
     verification, and cleanup. At exit `0`, tell the user to start their display manager or log
     back into Plasma.

### 3. Step 1: Clean chroot build, snapshot capture, and preflight check

Implemented in `scripts/install.sh` (calling a dedicated POSIX/bash-free or helper-driven flow;
note `install.sh` itself stays strict POSIX `sh`):

1. **Validate host prerequisites:** `pacman`, `pacman-conf`, `pacman-key`, `vercmp`, `gpg`,
   `sha256sum`, `bsdtar` (or `tar`), and either `systemd-nspawn` or `chroot` (and `cc`/`gcc`
   only optional on host).
2. **Generate non-full `chroot-pacman.conf`:**
   - Query host `/etc/pacman.conf` with `pacman-conf --config <conf>`.
   - Verify `[<RESTORE_SECTION>]` is excluded and at least one Arch repository (including `[core]`
     and `[extra]`) remains.
   - Preserve exact repository order (e.g. `[kde-unstable]`, `[core-testing]`, `[core]`,
     `[extra-testing]`, `[extra]`), all `Server` / `CacheServer` / `Usage` / `SigLevel` settings,
     and global options (`Architecture`, `SigLevel`, `IgnorePkg`, `IgnoreGroup`, `XferCommand`,
     `DisableDownloadTimeout`, `DisableSandbox*`, `ParallelDownloads`).
   - Point `GPGDir` at the host's pacman keyring (`/etc/pacman.d/gnupg/`) so official Arch
     packages verify against the host's trusted keyring; omit `DownloadUser` or ensure chroot
     parent is traversable (`0755`) so `alpm` works reliably under pacman 7.1.
3. **Obtain stock AUR `PKGBUILD`:**
   - Production: download `https://aur.archlinux.org/cgit/aur.git/snapshot/plasma-fusion.tar.gz`
     into `$TMP/aur-src/`, extract, verify `PKGBUILD` exists, has `pkgbase=plasma-fusion`, defines
     all seven expected `pkgname` entries, and carries `validpgpkeys` containing `$KEY_FP` (no
     unverified third-party key).
   - Test mode (`PLASMA_FUSION_DEV=1` with `PLASMA_FUSION_DEV_AUR_SRC`): copy `$DEV_AUR_SRC`
     (including local source tarball if present) and skip the `validpgpkeys` requirement so local
     uncommitted tarballs build cleanly (matching `tools/tests/packages/arch.sh`).
4. **Bootstrap clean chroot & build the 7 stock packages:**
   - Create disposable root `$CHROOT` via `$SUDO mktemp -d /var/tmp/pf-arch-chroot.XXXXXX`
     (chmod `0755`; cleaned up on `EXIT`/`INT`/`TERM` trap).
   - Ensure `$CHROOT/var/lib/pacman`, `$CHROOT/var/cache/pacman/pkg`, `$CHROOT/etc`, `$CHROOT/tmp`
     exist; copy `/etc/resolv.conf` into `$CHROOT/etc/resolv.conf`.
   - Run `$SUDO pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath "$CHROOT/var/lib/pacman"
     -Sy` to populate fresh sync DBs from the host's non-full repos.
   - Install `base`, `base-devel`, `git`, and the `PKGBUILD`'s `makedepends` (specifically stock
     `kwin`, never `kwin-fusion`, because `[<RESTORE_SECTION>]` is absent from `chroot-pacman.conf`)
     into `$CHROOT` with `pacman --config "$CHROOT_CONF" --root "$CHROOT" --dbpath
     "$CHROOT/var/lib/pacman" -S --needed --noconfirm ...`.
   - **Record the build snapshot** immediately from `$CHROOT` into `$TMP/restore/build-manifest.tsv`
     (plain line-oriented key-value format so both POSIX `sh` and C11 parse it with zero JSON
     library dependency):
     - `repo=<name> <sha256>` (one line per non-full repo, in exact priority order, hashing
       `$CHROOT/var/lib/pacman/sync/<name>.db`).
     - `kwin_repo=<repo>` and `kwin_ver=<full-version>` (looked up by exact name `kwin` in repo
       order via `pacman --config "$CHROOT_CONF" --dbpath "$CHROOT/var/lib/pacman" -Si <repo>/kwin`,
       cross-checked against `pacman --root "$CHROOT" -Qq kwin` == `kwin` and `pacman --root
       "$CHROOT" -Q kwin` == `kwin <kwin_ver>`).
   - Create unprivileged `builder` user inside `$CHROOT`, copy the AUR `PKGBUILD` directory into
     `$CHROOT/build`, import embedded `$KEY_ASC` into `builder`'s `GNUPGHOME` (verifying single
     primary fingerprint == `$KEY_FP`), and execute `makepkg --noconfirm --noprogressbar` as
     `builder` inside `$CHROOT` via `systemd-nspawn --quiet --register=no --keep-unit -D "$CHROOT"
     --as-pid2 --user=builder ...` (with bind-mounted `/proc`, `/sys`, `/dev` + `chroot` +
     `runuser -u builder` fallback when `systemd-nspawn` is unavailable in a container).
   - **Compile `arch-full-restore.c` against host `libalpm`:**
     - Locate `arch-full-restore.c` (test override ->
       `$TEST_ROOT/usr/share/plasma-fusion/tools/system/arch-full-restore.c` -> signed release
       asset download from `$RELEASE_BASE` via `fetch_sums` + `fetch_asset`).
     - If host has `cc` or `gcc`: compile on host (`cc -std=c11 -O2 -Wall -Wextra -o
       "$TMP/pf-arch-restore" "$src" -lalpm`).
     - Else: bind-mount host `/usr/include` and `/usr/lib` read-only at `/host/usr/include` and
       `/host/usr/lib` inside `$CHROOT` (or a minimal `gcc`+`binutils` disposable chroot for
       `uninstall` when host lacks `gcc`), and compile with `gcc --sysroot=/host -std=c11 -O2
       -Wall -Wextra -o /out/pf-arch-restore /in/arch-full-restore.c -lalpm` so the resulting
       binary links strictly against the host's exact `glibc` and `libalpm.so` SONAME.
5. **Private staging and built-against verification:**
   - Stage the 7 built `.pkg.tar.*` archives (excluding `plasma-fusion-debug`) into a private
     `0700` directory (`$STAGE`).
   - Verify all 7 exact `pkgname` values are present (no missing, no extra, no duplicates), every
     staged `pkgrel` is numeric and `<= 99`, and none carries `xdata = set=...`.
   - Extract `usr/share/plasma-fusion/built-against/navigation` from the staged
     `plasma-fusion-navigation` archive and verify its `kwin=<upstream>` matches the upstream
     version of `kwin_ver` from the build snapshot (`upstream_of` stripping epoch and `-pkgrel`).
   - Append `pkg=<name> <ver> <abs-path>` for all 7 staged files to `build-manifest.tsv`.
6. **Pre-stop `pkgver` check (before stopping Plasma, refreshing host DBs, or changing host):**
   - For each of the 7 packages: compare staged `pkgver` (epoch + pkgver, `pkgrel` stripped) with
     installed full `pkgver` (`pacman -Q <pkg>`, `pkgrel` stripped) using `vercmp`.
   - If ANY staged `pkgver` compares `< 0` (older than installed):
     - Print each older package with both versions (`installed <full-ver>, AUR built <aur-ver>`).
     - Refuse with **exit 3** (`Nothing was changed.`), telling the user to retry
       `install.sh --full-restore` with a fresh clean build once the AUR offers all seven packages
       at matching or newer `pkgver`.
     - Host Plasma, `/etc/pacman.conf`, keyring, sync DBs, packages, and `full-restore.txt` remain
       completely untouched.
7. **Test-mode build hook (`PLASMA_FUSION_DEV=1` only):**
   - When `PLASMA_FUSION_DEV=1` and `PLASMA_FUSION_DEV_ARCH_BUILD_HOOK` is set to an executable
     path, `install.sh` invokes that hook instead of bootstrapping a full CMake/Qt chroot, passing
     `--conf <chroot-pacman.conf> --stage <stage-dir> --manifest <build-manifest.tsv> --aur-src
     <dir>`. The hook still uses real sync DBs and writes real `.pkg.tar.zst` files +
     `build-manifest.tsv`, and `install.sh` STILL runs the real staging checks, `built-against`
     check, `pkgver` refusal check, and real compiled `pf-arch-restore` `libalpm` transaction!
   - A stamped installer ignores `PLASMA_FUSION_DEV_ARCH_BUILD_HOOK`,
     `PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER`, `PLASMA_FUSION_DEV_ARCH_RESTORE_SRC`, and
     `PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK` completely.

### 4. Steps 2–5: The C11 `libalpm` helper (`tools/system/arch-full-restore.c`)

#### 4.1 CLI and exit codes

```text
pf-arch-restore --mode restore|uninstall
                --config PATH
                --exclude-repo SECTION
                [--root PATH]
                [--manifest PATH]   (required for --mode restore)
```

Exit codes:
- `0`: transaction committed with `ALPM_EVENT_TRANSACTION_DONE` AND all Step 5 post-commit
  verifications passed.
- `1`: transaction, resolution, prepare, commit, or post-commit verification error (detailed
  diagnostic + actual installed package state + recovery instructions printed to `stderr`).
- `2`: CLI usage / manifest parse error (nothing changed).
- `3`: refusal before any package change (e.g. `pkgver` downgrade detected under lock, or
  non-full state).
- `4`: snapshot drift / repository order mismatch under lock (internal helper exit code;
  `install.sh` translates exit `4` to `install.sh` exit `3` (`refused (nothing changed)`) so
  `install.sh` exit `4` remains strictly `declined`, while telling the user to retry from a
  fresh clean build).

#### 4.2 Configuration fidelity (Step 2)

- Invoke `pacman-conf --config <conf> [--rootdir <root>]` to read all host options and repository
  definitions (handling `Include`, `$repo`, `$arch`, and default values identically to `pacman`):
  - Check `XferCommand`: if configured in `pacman.conf`, refuse cleanly with exit `3` before any
    network or database change (`arch-full-restore` does not execute custom `XferCommand`
    wrappers as root and will not silently bypass a configured downloader; instruct the user to
    comment out `XferCommand` temporarily and retry).
  - `RootDir`, `DBPath`, `CacheDir` (all), `HookDir` (all), `GPGDir`, `LogFile`, `Architecture`
    (all), `HoldPkg`, `IgnorePkg`, `IgnoreGroup`, `NoUpgrade`, `NoExtract`, `CheckSpace`,
    `UseSyslog`, `DisableDownloadTimeout`, `ParallelDownloads`, `DownloadUser` (via
    `alpm_option_set_sandboxuser`), `DisableSandbox`, `DisableSandboxFilesystem`,
    `DisableSandboxSyscalls`, global `SigLevel`, `LocalFileSigLevel`, `RemoteFileSigLevel`.
  - Initialize `alpm_initialize(rootdir, dbpath, &err)`.
  - Register every sync DB from `pacman-conf --repo-list` in exact order **EXCEPT**
    `--exclude-repo`. Apply each repo's `Server`, `CacheServer`, `SigLevel` (repo override or
    global `SigLevel`), and `Usage` bitmask.
  - Install signal handlers for `SIGINT` and `SIGTERM` that call `alpm_trans_interrupt(handle)`
    when a transaction is active.
  - Install strict fail-closed `alpm_cb_question`:
    - Always answer `0` (`install=0`, `replace=0`, `remove=0`, `import=0`).
    - Set `unexpected_question = 1` and record the question type/description on
      `ALPM_QUESTION_REPLACE_PKG`, `ALPM_QUESTION_CONFLICT_PKG`, `ALPM_QUESTION_CORRUPTED_PKG`,
      `ALPM_QUESTION_REMOVE_PKGS`, `ALPM_QUESTION_SELECT_PROVIDER`, and
      `ALPM_QUESTION_IMPORT_KEY`, so prepare/abort rejects any silent fallback or provider pick.
  - Install `alpm_cb_event` recording `ALPM_EVENT_TRANSACTION_DONE` and logging package operations
    and scriptlet output.
  - Refresh sync DBs with `alpm_db_update(handle, syncdbs, 0)` BEFORE `alpm_trans_init(handle, 0)`.
    Treat return `< 0` as error (`0` updated and `1` up-to-date are success).

#### 4.3 Under the transaction lock (`alpm_trans_init(handle, 0)`)

Every failure path after `alpm_trans_init` MUST call `alpm_trans_release(handle)` and
`alpm_release(handle)`.

1. **Snapshot binding check (`--mode restore`):**
   - Compare the registered non-full sync DB names (count and exact order) against `repo=` lines
     in `build-manifest.tsv`.
   - Compute SHA-256 of `<dbpath>/sync/<repo>.db` for every registered repo (using `libalpm`'s
     built-in `alpm_compute_sha256sum`!) and require exact match with `build-manifest.tsv`.
   - Note: checking BOTH order and per-repo digest catches reordered repositories even when every
     `.db` digest is unchanged, as well as mirror drift!
   - On mismatch: release transaction and exit `4` (zero changes).
2. **Read local DB and recheck `pkgver` under lock:**
   - Query `localdb = alpm_get_localdb(handle)`.
   - Locate `plasma-fusion-full` and `kwin-fusion` in `localdb`.
   - For `--mode restore`:
     - Require `plasma-fusion-full` and `kwin-fusion` both present (or if `plasma-fusion-full` is
       absent while `kwin-fusion` is present — e.g. partial manual state — still queue
       `kwin-fusion` for removal and clearly note that held names could not be read from
       `plasma-fusion-full`, using `kwin-fusion`'s Plasma depends as held names; in normal full
       state BOTH must be present and queued).
     - Load all 7 staged local packages with `alpm_pkg_load(handle, path, 1, local_siglevel, &pkg)`.
       (Take ownership carefully: any loaded pkg NOT added to the transaction must be freed with
       `alpm_pkg_free`; packages added via `alpm_add_pkg` are freed by `alpm_trans_release`.)
     - Re-read installed versions of all 7 packages in `localdb` and re-run the `pkgver`-only
       comparison (`alpm_pkg_vercmp` on epoch+pkgver without pkgrel). If any staged `pkgver` <
       installed `pkgver`: release transaction and exit `3` (zero changes; handles version drift
       between preflight and lock!).
     - Read bounded and conflict-held names from installed `plasma-fusion-full`:
       - Every `alpm_depend_t->name` in `alpm_pkg_get_depends(meta)` EXCEPT `kwin-fusion` and the 7
         `plasma-fusion*` names (deduplicated, since bounded deps appear twice as `>=` and `<`).
       - Every `alpm_depend_t->name` in `alpm_pkg_get_conflicts(meta)`.
       - Do NOT read today's `[extra]` `plasma` group!
3. **Queueing (Step 3):**
   - Queue removals via `alpm_remove_pkg`:
     - `--mode restore`: `plasma-fusion-full` and `kwin-fusion`.
     - `--mode uninstall`: `plasma-fusion-full`, `kwin-fusion`, and every installed package among
       the 7 `plasma-fusion*` + `plasma-fusion-debug`.
   - Look up stock `kwin` by exact name walking registered sync DBs in order (`alpm_db_get_pkg(db,
     "kwin")`), taking the **first** non-NULL match regardless of version:
     - `--mode restore`: require `alpm_db_get_name(db) == kwin_repo` AND `alpm_pkg_get_version(p)
       == kwin_ver` from `build-manifest.tsv`.
     - Reject if `kwin` is in `IgnorePkg` or `IgnoreGroup` or missing.
     - Queue via `alpm_add_pkg(handle, kwin_pkg)`.
   - For each held name collected from `plasma-fusion-full`:
     - Check `alpm_db_get_pkg(localdb, name)`. If `NULL` (not installed locally): skip (never pull
       in absent members!).
     - Walk registered sync DBs in order with `alpm_db_get_pkg(db, name)`; take the **first**
       non-NULL match regardless of version. Record `(name, first_repo, first_ver, local_ver)`.
     - If no sync DB carries `name`: fail cleanly (exit `1`, missing target, zero changes).
     - If `strcmp(first_ver, local_ver) != 0`:
       - Require `alpm_pkg_vercmp(first_ver, local_ver) > 0` (reject held downgrade!).
       - Queue via `alpm_add_pkg(handle, held_pkg)`.
     - If equal: leave in place (do not force reinstall; verify at prepare & Step 5 it stays at
       `first_ver`).
   - For `--mode restore`: verify each of the 7 loaded packages has exact expected `pkgname`,
     numeric `pkgrel <= 99`, no `xdata` entry with `name == "set"`, and (if currently installed)
     either `pkgver` strictly newer OR equal `pkgver` with installed full `pkgrel >= 101`; queue
     each via `alpm_add_pkg(handle, staged_pkg)`.
   - Call `alpm_sync_sysupgrade(handle, 0)` (no general downgrades; skips already-queued names).
4. **Prepare & strict target verification (Step 4):**
   - Call `alpm_trans_prepare(handle, &data)`. On `< 0`: format exact `alpm_errno` + `data`
     (missing deps, conflicts, unresolvable targets), free `data`, release trans, exit `1`.
   - Reject if `unexpected_question != 0`.
   - Verify `alpm_trans_get_remove(handle)`:
     - `--mode restore`: exact set `{plasma-fusion-full, kwin-fusion}` (count == 2 when both were
       installed; zero extra removals!).
     - `--mode uninstall`: exact set of queued removals only (zero extra removals!).
   - Verify `alpm_trans_get_add(handle)`:
     - Every added package must NOT come from `--exclude-repo` and must NOT be `kwin-fusion` or
       `plasma-fusion-full`.
     - `kwin` MUST be present with `ALPM_PKG_FROM_SYNCDB`, exact `first_repo` (`kwin_repo`), and
       exact `first_ver` (`kwin_ver`).
     - `--mode restore`: all 7 staged packages MUST be present with `ALPM_PKG_FROM_FILE`, exact
       expected version, and matching staged filepath.
     - `--mode uninstall`: ZERO `plasma-fusion*` packages may appear in `add`.
     - Every installed held member:
       - If `first_ver != local_ver`: MUST appear in `add` with `ALPM_PKG_FROM_SYNCDB`, exact
         `first_repo`, and exact `first_ver` (rejects skipped upgrades and lower-priority picks!).
       - If `first_ver == local_ver`: MUST NOT be in `remove` and if present in `add` must still
         match `(first_repo, first_ver)`.
     - Every OTHER package in `add`: if locally installed, MUST satisfy `alpm_pkg_vercmp(new_ver,
       old_ver) >= 0` (rejects any non-seven downgrade!).
5. **Commit (Step 4):**
   - Set `saw_transaction_done = 0`.
   - Call `ret = alpm_trans_commit(handle, &data)`.
   - Always call `alpm_trans_release(handle)`.
   - Require BOTH `ret == 0` AND `saw_transaction_done == 1`.
   - On failure (or `saw_transaction_done == 0`): dump exact error/file conflicts, re-read actual
     local DB state (`kwin`, `kwin-fusion`, `plasma-fusion-full`, the 7 packages), warn that
     partial changes may exist (releasing a transaction does not roll back removals), remind that
     the repository section, key, and `full-restore.txt` remain intact, print recovery guidance
     before starting Plasma, and exit `1`.
6. **Post-commit verification (Step 5, before cleanup):**
   - Recheck sync DB order and SHA-256 digests (`--mode restore`) against `build-manifest.tsv`.
   - Open a **fresh** `alpm_handle_t` for `(rootdir, dbpath)` (zero stale cache!) and verify:
     - Exact provider check matching `pacman -Qq kwin`: scan `localdb` for `kwin` (or provider of
       `kwin`) — require package named `kwin` present at exact `kwin_ver`, and `kwin-fusion` absent!
     - `plasma-fusion-full` absent, `<root>/usr/share/plasma-fusion/full-profile` absent.
     - Every installed held member matches Step 3's exact `first_ver`; every absent held member
       remains absent!
     - `--mode restore`:
       - All 7 `plasma-fusion*` packages installed at exact staged versions (`pkgrel <= 99`), with
         NO `xdata` key `"set"`.
       - `<root>/usr/share/plasma-fusion/built-against/navigation` exists and contains
         `kwin=<upstream(kwin_ver)>`.
     - `--mode uninstall`:
       - All 7 `plasma-fusion*` packages and `plasma-fusion-debug` are absent from `localdb`.
   - If ANY post-check fails: print detailed failure + current package state, keep section, key,
     and `full-restore.txt` intact, exit `1`.

### 5. Step 5 Cleanup Order & Recovery (`scripts/install.sh`)

Runs ONLY after `pf-arch-restore` exits `0` (and after `pacman -Qq kwin` is confirmed to print
`kwin` on the target root):

1. **Remove installer-managed repository section (`RESTORE_SECTION_MANAGED=added`):**
   - Remove ONLY the `[<RESTORE_SECTION>]` section header and its directives (up to the next
     `[...]` section header or EOF) from `<TEST_ROOT>/etc/pacman.conf` via atomic temp file +
     `pacman-conf` validation:
     - Verify `pacman-conf --config <new> --repo-list` equals the previous repo list minus
       `[<RESTORE_SECTION>]` (exact same remaining repositories in exact same order!).
     - Replace `/etc/pacman.conf` preserving permissions.
     - Remove stale `<dbpath>/sync/<RESTORE_SECTION>.db` and `.db.sig` / `.files` if present.
   - Verify live `pacman-conf --config <conf> --repo-list` no longer lists `<RESTORE_SECTION>`.
2. **Remove installer-managed repository key (`RESTORE_KEY_MANAGED=added`):**
   - Check whether `$RESTORE_KEY_FP` is still present in pacman's keyring; if so, run
     `$SUDO pacman-key --delete "$RESTORE_KEY_FP"`.
   - Verify via `$SUDO gpg --homedir "$gpgdir" --batch --list-keys "$RESTORE_KEY_FP"` that the key
     is absent.
3. **Delete restore record LAST:**
   - Remove `pacman_conf_backup` file (if recorded and under `<TEST_ROOT>/var/lib/plasma-fusion/`)
     and delete `<TEST_ROOT>/var/lib/plasma-fusion/full-restore.txt`.
   - Verify `full-restore.txt` is absent.
4. **Interrupted cleanup failure & retry:**
   - If Step 1 or Step 2 fails: stop immediately, KEEP `full-restore.txt`, report exactly which
     cleanup steps remain (section and/or key), and tell the user to fix the cause and re-run
     `install.sh --full-restore` (which will recheck stock state first and finish cleanup before
     deleting `full-restore.txt`).
   - On a retry where `full-restore.txt` (`system=arch`) exists and `plasma-fusion-full` /
     `kwin-fusion` are already absent: recheck that `pacman -Qq kwin` == `kwin`, neither
     `plasma-fusion-full` nor `kwin-fusion` is installed, `/usr/share/plasma-fusion/full-profile`
     is absent, and (unless every `plasma-fusion*` package is uninstalled) all seven packages are
     stock (`pkgrel <= 99`, no `set=` xdata) with `built-against/navigation` matching stock KWin's
     upstream version; only then complete Steps 1–3 above.

### 6. Packaging, Release Assets, and Status Updates

- **`packaging/install-tree.sh`:** Install `tools/system/arch-full-restore.c` (mode `0644`) into
  `$dest/plasma-fusion/tools/system/arch-full-restore.c` alongside the `.sh` system tools.
  (`packaging/arch/PKGBUILD` stays `arch=(any)`; `packaging/fedora/plasma-fusion.spec` already
  packages `%{_datadir}/plasma-fusion/tools/`.)
- **`packaging/release-assets.sh` & `tools/tests/release-vm/channels.sh`:** Copy
  `tools/system/arch-full-restore.c` into `$OUT/release/` (and `$C/release/` in `channels.sh`
  when present) before generating `SHA256SUMS`, so it is signed with `SHA256SUMS.asc` and
  available to `install.sh --full-restore` / `uninstall` even if `plasma-fusion` was removed
  partway. (Note: `packaging/release-assets.sh` still does NOT stamp `--full-arch` until rollout
  step 8.)
- **`tools/plasma-fusion` & `tools/tests/status-unit.sh`:** Update `profile_lines` for an Arch
  full-profile KWin mismatch so it mentions both checking the set and `install.sh --full-restore`,
  and update `status-unit.sh` check `6a` accordingly.

### 7. Test Plan

#### 7.1 Real-`libalpm` container suite (`tools/tests/packages/arch-full-restore.sh`)

Wired into `.github/workflows/packages.yml` (`arch-full` job) alongside `arch-full-install.sh`.
Runs as root in `docker.io/library/archlinux:base`, compiles `tools/system/arch-full-restore.c`
with `-std=c11 -Wall -Wextra -Werror -lalpm` (plus a sanitizer pass with
`-fsanitize=address,undefined` when `libasan`/`libubsan` are available), and runs
`scripts/install.sh` under both `dash` and `sh` covering **every required case** from
`2026-12-10-arch-repository.md` (lines 427–447):

1. **`[extra]` one series ahead (6.8 full -> 6.9 stock `[extra]`):** Single prepare and commit
   removing `plasma-fusion-full` + `kwin-fusion`, installing stock `kwin 6.9.0-1`, upgrading
   dependency-held (`plasma-workspace`, `plasma-desktop`) and conflict-held (`bluedevil` with
   epoch `1:`, `plasma-nm`), keeping absent conflict-held member (`plasma-pa`) absent, downgrading
   all 7 from `0.9.1-157` to `0.9.1-1`, upgrading an unrelated pending package (`unrelated-app`),
   verifying `built-against/navigation` `kwin=6.9.0`, and verifying Step 5 + ordered cleanup
   (section removed, key removed, `full-restore.txt` removed last).
2. **Testing lane (`[extra-testing]` ahead of `[extra]`):** `[extra-testing]` offers newer `kwin`
   and newer held `plasma-workspace` than `[extra]`, while `bluedevil` is only in `[extra]`;
   require `[extra-testing]` versions for `kwin` and `plasma-workspace`, `[extra]` version for
   `bluedevil`, `navigation` built against `[extra-testing]`'s `kwin`, single prepare/commit.
3. **Beta lane (`[kde-unstable]` ahead of `[extra-testing]` and `[extra]`):** Same priority check
   with `[kde-unstable]` supplying `kwin` + held member and `[extra]` supplying another held
   member.
4. **Fallback to `[extra]`:** `[extra-testing]` / `[kde-unstable]` enabled without `kwin`; require
   both build and swap to select `[extra]`'s `kwin`.
5. **Older stock `pkgver` refusal (`0.9.0-1` vs installed `0.9.1-157`):** Refused at Step 1 (exit
   3) BEFORE stopping Plasma, refreshing host sync DBs, or starting a transaction; verify retry
   message and completely unchanged host.
6. **Version drift between preflight and transaction lock:** Advance installed `pkgver` past
   staged `0.9.1-1` between Step 1 and Step 2; require refusal under lock before prepare (exit 3,
   no package changed).
7. **Matching (`0.9.1-1`) and newer (`0.9.2-1`) stock retries from original `0.9.1-157` state:**
   Verify single verified swap succeeds in both cases.
8. **Build failure:** Failing chroot build stops before Plasma stop / transaction; host, section,
   key, and `full-restore.txt` completely unchanged.
9. **Reordered repositories with unchanged digests:** Reorder `[extra-testing]` and `[extra]` in
   `/etc/pacman.conf` while keeping identical `.db` digests -> `pf-arch-restore` exits `4` and
   `install.sh` exits `3` (`refused (nothing changed)`) under lock before prepare.
10. **Snapshot drift:** Republish `[extra]` `.db` between Step 1 and Step 2 -> `pf-arch-restore`
    exits `4` and `install.sh` exits `3` (`refused (nothing changed)`) under lock before prepare.
11. **Missing target:** Remove an installed held member from sync repos -> fails before prepare,
    nothing changed.
12. **Prepare conflict:** Add a conflicting package in sync repo -> `alpm_trans_prepare` fails,
    nothing changed, recovery data intact.
13. **Queued lower-priority `kwin` / unexpected removal / unexpected non-seven downgrade:**
    Verify strict prepare inspection rejects each before commit (exercising both live `libalpm`
    scenarios such as a sync downgrade or conflict removal and a small C unit harness linked to
    the helper's exact `verify_prepared_transaction()` function).
14. **Commit failure after removal (and `ret == 0` without `ALPM_EVENT_TRANSACTION_DONE`):**
    Triggered via real `alpm_trans_interrupt` / test-only commit hook after `kwin-fusion` removal;
    verify helper reports actual post-failure package state, keeps section, key, and
    `full-restore.txt` intact, and exits non-zero.
15. **Failed post-check:** Corrupt `built-against/navigation` `kwin=` in staged package (or post-
    commit check) -> verify failure keeps section, key, and `full-restore.txt` intact.
16. **Interrupted cleanup & retry:** Simulate `pacman-key --delete` failure after swap succeeds ->
    verify `full-restore.txt` stays, diagnostic names remaining key cleanup, and retrying
    `--full-restore` rechecks stock state, deletes the key, and removes `full-restore.txt` last.
17. **Pre-existing section/key (`section=present`, `key=present`):** Verify cleanup leaves
    pre-existing config and key untouched while deleting `full-restore.txt`.
18. **Full Arch `uninstall --package-only --yes`:** Single `libalpm` transaction removes
    `plasma-fusion-full`, `kwin-fusion`, and all 7 `plasma-fusion*` + `plasma-fusion-debug`,
    installs stock `kwin` + held upgrades + sysupgrade, verifies stock state and cleans up
    section, key, and `full-restore.txt`.
19. **Real clean-chroot `makepkg` smoke check, `XferCommand` refusal, & `--sysroot` host-ABI
    compile check:** Prove the real `pacman -r` + `chroot` `makepkg` path, clean exit-3 refusal
    when `XferCommand` is configured, and `--sysroot` compilation against host `/usr/include` +
    `/usr/lib` work end-to-end inside `archlinux:base`.

#### 7.2 Installer unit tests (`tools/tests/installer/run.sh`)

Update the stage 1 refusal checks (lines 1012–1034) and add dash + bash unit tests for:
- `--full-restore --dry-run` plan on full Arch (including `section_name` from `full-restore.txt`,
  hidden `0700` record notice without calling `sudo`, and no `dnf` or `yay`).
- Active graphical Plasma session refusal (exit 3, BEFORE `consent()`/`sudo`, zero mutations) for
  both `--full-restore` and full-Arch `uninstall`, plus full-Arch `uninstall` refusal without
  `--package-only` when `plasma-fusion` is installed.
- Stamped installer ignoring `PLASMA_FUSION_DEV_ARCH_BUILD_HOOK`,
  `PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER`, `PLASMA_FUSION_DEV_ARCH_RESTORE_SRC`, and
  `PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK`.
- Full-Arch `uninstall --dry-run` plan (no 7-package AUR build, single `libalpm` swap, works
  without a running session and without `sudo`).
- `--full-restore` on stock Arch with no pending cleanup still exits 0 ("nothing to do").

#### 7.3 VM qualification lane (`tools/tests/release-vm/fulltest-arch.sh` & stand-in suites)

Replace Step 7 (`fulltest-arch.sh:913-954`) for post-stage-2 sets (which ship
`/usr/share/plasma-fusion/tools/system/arch-full-restore.c` inside `plasma-fusion`):
- Add `stop-plasma` and `start-plasma` subcommands to `full-arch-guest.sh` (stopping/starting
  `getty@tty1.service` + terminating `tty1` session and waiting for `kwin_wayland`/`plasmashell`
  exit) with unit tests in `test-full-arch-guest.py`.
- Allow `--aur-channel public|local` in `fresh` mode too (so local staged AUR source works for
  pre-release candidates whose tag is not yet on public AUR). On `--aur-channel local`, stage
  only `PKGBUILD` + source tarball into `~/aur` from `http://10.0.2.2:8088/arch/` without running
  `lane-env.sh`'s host `pacman -Syu base-devel git`, and run an unstamped copy of
  `scripts/install.sh` with `PLASMA_FUSION_DEV=1 PLASMA_FUSION_DEV_VERSION=<VERSION>
  PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur`. On `--aur-channel public`, run the stamped `~/install.sh`.
- In `fresh` mode:
  1. Run `install.sh --full-restore --dry-run` (exit 0, packages/pacman.conf/record unchanged).
  2. Stop Plasma over SSH (`full-arch-guest.sh stop-plasma`).
  3. Run `install.sh --full-restore --yes` over SSH (`public`: stamped; `local`: unstamped with
     `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur`).
  4. Verify stock packages (`pacman -Qq kwin` == `kwin`, `kwin-fusion` and `plasma-fusion-full`
     absent, all 7 stock `pkgrel <= 99` without `set=` xdata, AUR rebuild hook + script present,
     `built-against/navigation` `kwin=` matches stock `kwin`, full section removed from
     `/etc/pacman.conf`, repo key removed, `full-restore.txt` absent).
  5. Start Plasma (`full-arch-guest.sh start-plasma` + `wait_plasma`), screenshot
     `40-restored-desktop`, and check `plasma-fusion status`:
     - When restored stock `kwin` has the **same** upstream version as the fork: assert `profile:
       stock`, no fork capabilities, no `FULL_ARCH_WARNING`, `switched off: nothing`, and Plasma
       Fusion theme intact.
     - When restored stock `kwin` has a **different** upstream version than the fork: assert
       `profile: stock` and expected safe-mode state on first login (because Plasma was stopped
       during restore), then run `insession "plasma-fusion update"` + `relogin` (matching the
       installer's instructions) and assert `switched off: nothing` and Plasma Fusion theme intact.
  6. Verify stock fallbacks (rebuilt `navigation` idle with `compositor lacks offscreen opacity
     capability version 1`, switcher works, tiler refused with `the tiler needs the fork`, zero
     KWin script errors, zero crashes).
- In all modes (`fresh`, `switch`, `update`, `live-check`):
  1. Run `plasma-fusion restore` in session.
  2. Stop Plasma over SSH (`stop-plasma`).
  3. Run stamped `install.sh uninstall --package-only --yes` over SSH (`fresh` Step 7 restores
     stock KWin and cleans up `full-restore.txt` first so its trailing uninstall exercises the
     stock uninstall path; `switch`, `update`, and `live-check` enter uninstall with the full
     profile installed and exercise `pf-arch-restore --mode uninstall`).
  4. Verify stock `kwin`, zero `plasma-fusion*` / `kwin-fusion` / `plasma-fusion-full`, section,
     key, and `full-restore.txt` all absent.
  5. Start Plasma (`start-plasma` + `wait_plasma`), verify previous desktop is back and zero
     crashes.
- Update `test-fulltest-arch.py` (including `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` tightening and
  new restore/uninstall pass & fault cases, including differing-KWin-upstream post-restore flow)
  and `test-fulltest.py` (`_clean_lane_env` inherited `PF_POST_STATUS` regression test).

#### 7.4 Documentation updates

- `docs/parts/installer.md`: replace stage 1 refusal notes with full stage 2 `--full-restore` and
  full-Arch `uninstall` behavior, exit codes, cleanup order, Plasma-stopped requirement, and test
  coverage (`arch-full-restore.sh`).
- `docs/full-profile.md`: update Arch restore status (stage 2 implemented; rollout step 8 still
  gated on owner approval) and split lines 99–106 so Arch's cryptographic `%XDATA%` verification
  is clearly separated from Fedora's version/snapshot cross-check + operator Copr provenance.
- `docs/parts/release-tests.md`: replace stage 1 refusal description with Step 7 restore, stock
  fallback, and uninstall checks in `fulltest-arch.sh`.
- `docs/parts/system.md`: note `tools/system/arch-full-restore.c` installed in
  `/usr/share/plasma-fusion/tools/system/`.

## Left to the builder

- Internal C function decomposition, buffer sizes, and struct names inside
  `tools/system/arch-full-restore.c` (and its small C unit-test harness for prepared-target
  verification edge cases).
- Exact TSV field delimiters and temporary file paths inside `$TMP/restore/`.
- Exact human-readable diagnostic wording within the required facts (both versions on `pkgver`
  refusal, actual package state on commit failure, remaining steps on cleanup failure).
- Exact test helper factoring in `tools/tests/packages/arch-full-restore.sh` and
  `tools/tests/release-vm/test-fulltest-arch.py`.
