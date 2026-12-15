<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plan C Stage 2: Arch `--full-restore` and Full-Arch `uninstall` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement, qualify against real `libalpm`, and integrate `install.sh --full-restore`
and full-Arch `install.sh uninstall` (Plan C stage 2), replacing the stage 1 exit-3 refusal seam
in `fulltest-arch.sh` and completing stage 2 documentation before rollout step 8.

**Architecture:** Deliver the `libalpm` transaction engine as a self-contained C11 source file
(`tools/system/arch-full-restore.c`, linking only `-lalpm` and libc), installed by
`packaging/install-tree.sh` into `/usr/share/plasma-fusion/tools/system/` (keeping `plasma-fusion`
and `plasma-fusion-full` `arch=(any)`) and published as a signed release asset. `scripts/install.sh`
builds the seven stock AUR packages in a disposable Arch `base` clean chroot (`pacman -r` +
`systemd-nspawn` / `chroot` fallback, zero `devtools`), verifies staged `built-against/navigation`
and `pkgver` before stopping Plasma, compiles `arch-full-restore.c` against host `/usr/include` +
`/usr/lib` (`cc` on host or `gcc --sysroot=/host` in chroot), runs one verified `libalpm`
transaction with Plasma stopped, and performs ordered section/key/record cleanup only after
fresh-handle Step 5 verification passes.

**Tech Stack:** C11 (`libalpm` 16 / `<alpm.h>`, `pacman-conf`), POSIX `sh` (`scripts/install.sh`,
tested with `dash`, `bash`, and `busybox sh`), Bash (`arch-full-restore.sh`, `fulltest-arch.sh`,
`full-arch-guest.sh`), Python 3 (`unittest` stand-in suites), Podman (`archlinux:base`).

**Spec:** `docs/superpowers/specs/2026-12-14-arch-full-restore-design.md` (parent contracts:
`docs/superpowers/specs/2026-12-10-arch-full-profile-design.md` section C and
`docs/superpowers/plans/2026-12-10-arch-repository.md` lines 368–447).

## Global Constraints

- `scripts/install.sh` stays strict POSIX `sh`, parsed cleanly by `dash -n` and `busybox sh -n`
  and warning-free under `shellcheck -s sh -S warning`; never add `pipefail`.
- `tools/system/arch-full-restore.c` compiles with `-std=c11 -Wall -Wextra -Werror -lalpm`
  (zero external libs beyond `libalpm` and libc), formatted to `.clang-format` (KDE style,
  checked by `git clang-format --extensions c,cc,cpp,cxx,h,hh,hpp,hxx --diff`), with zero
  fault-injection CLI backdoors in the shipped binary.
- Zero changes to `archledger/plasma-fusion-full-arch`; keep `plasma-fusion` and
  `plasma-fusion-full` `arch=(any)`.
- Never install `devtools`, `arch-install-scripts`, `gcc`, or `pyalpm` onto the host; only Arch
  `base` tools are assumed on the host.
- `install.sh` public exit codes remain `0` done/nothing to do, `1` error, `2` usage, `3` refused
  (nothing changed), `4` declined (`pf-arch-restore` exit `4` maps to `install.sh` exit `3`).
- Every new/modified file keeps SPDX headers (`reuse lint` clean), wraps prose/code at <= 100
  columns, carries sole `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>` DCO trailer,
  GPG signature (`git commit -S -s`), and zero AI attribution.

## Review Focus

1. **Tampered or non-AUR staged `.pkg.tar.*` under lock:** A staged package carrying full
   `pkgrel >= 101` (including `101.1` or non-numeric), `xdata` key `set`, or mismatched `pkgname`
   must be rejected inside `arch-full-restore.c` under lock even if the manifest claims otherwise
   -> pinned in **Task 1** (`arch-full-restore-unit.c`) and **Task 3** (`arch-full-restore.sh`).
2. **Epoch-bearing held members and `IgnorePkg` blocking `kwin` or a held upgrade:** Held
   packages with non-zero epoch (`bluedevil 1:6.8.4-1` -> `1:6.9.0-1`) must compare and upgrade
   accurately, and `IgnorePkg` matching `kwin` or an installed held member must refuse cleanly
   before prepare rather than silently skipping the upgrade -> pinned in **Task 1**
   (`arch-full-restore-unit.c`) and **Task 3** (`arch-full-restore.sh`).
3. **Commented or adjacent sections in `/etc/pacman.conf` during Step 5 cleanup:** In-place
   removal of `[<RESTORE_SECTION>]` must never strip `# [plasma-fusion-full]` comments or bleed
   into `[core]`, must preserve later user edits (e.g. `[multilib]`), and must abort without
   modifying `/etc/pacman.conf` if `pacman-conf --repo-list` differs from expected -> pinned in
   **Task 2** (`run.sh`) and **Task 3** (`arch-full-restore.sh`).
4. **Missing or fork-versioned `built-against/navigation` record:** Both Step 1 staging and
   Step 5 verification must reject a missing `usr/share/plasma-fusion/built-against/navigation`
   file or a `kwin=` value carrying `.pfN` / a different upstream version -> pinned in **Task 1**
   (`arch-full-restore-unit.c`) and **Task 3** (`arch-full-restore.sh`).
5. **Post-removal missing-`kwin` state under `0700` `/var/lib/plasma-fusion`:** When
   `kwin-fusion` and `plasma-fusion-full` were removed without installing stock `kwin` and
   `full-restore.txt` sits in a `0700` directory, `--dry-run` must not call `sudo`, and real
   `--full-restore` / `uninstall` must report partial-commit recovery diagnostics (exit `1`) and
   keep `full-restore.txt` instead of exiting `0` ("nothing to do") -> pinned in **Task 2**
   (`run.sh`) and **Task 3** (`arch-full-restore.sh`).

---

## File Structure

- Create: `tools/system/arch-full-restore.c` — C11 `libalpm` restore/uninstall transaction helper
  (Steps 2–5).
- Create: `tools/system/tests/arch-full-restore-unit.c` — C11 unit & synthetic-verification test
  harness compiling against `arch-full-restore.c`'s pure verification/parsing functions (including
  `-fsanitize=address,undefined` coverage).
- Modify: `packaging/install-tree.sh` — install `tools/system/arch-full-restore.c` (`0644`) into
  `$dest/plasma-fusion/tools/system/`.
- Modify: `packaging/release-assets.sh` — include `arch-full-restore.c` in `$OUT/release/` before
  `SHA256SUMS`.
- Modify: `tools/tests/release-vm/channels.sh` — copy `tools/system/arch-full-restore.c` into
  `$C/release/` when present and hash it in `SHA256SUMS`.
- Modify: `scripts/install.sh` — stage 2 Arch `--full-restore`, full-Arch `uninstall`, Step 1
  clean chroot + `--sysroot` compiler path, `section_name`/`key_fp` in `full-restore.txt`,
  Plasma-stopped checks, Step 5 cleanup/retry.
- Modify: `tools/plasma-fusion` — Arch full-profile KWin mismatch note mentions
  `install.sh --full-restore`.
- Modify: `tools/tests/installer/run.sh` — dash + bash unit coverage for Arch `--full-restore`
  and full-Arch `uninstall` dry-run, pre-consent refusals, `0700` hidden record, `section_name`,
  and stamped env-override rejection.
- Modify: `tools/tests/status-unit.sh` — update check `6a` for the updated Arch mismatch note.
- Create: `tools/tests/packages/arch-full-restore.sh` — real-`libalpm` container qualification
  suite covering all 19 scenarios under `dash` and `sh` in `archlinux:base`.
- Modify: `.github/workflows/packages.yml` — install `gcc` and run `arch-full-restore.sh` in the
  `arch-full` job.
- Modify: `tools/tests/release-vm/full-arch-guest.sh` & `test-full-arch-guest.py` — add and test
  `stop-plasma` and `start-plasma`.
- Modify: `tools/tests/release-vm/fulltest-arch.sh` & `test-fulltest-arch.py` — replace Step 7
  refusal seam with real `--full-restore`, differing-KWin-upstream handling, stock fallbacks, and
  `uninstall`, plus `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` tightening.
- Modify: `tools/tests/release-vm/test-fulltest.py` — add `_clean_lane_env` inherited
  `PF_POST_STATUS` regression test.
- Modify: `docs/parts/installer.md`, `docs/full-profile.md`, `docs/parts/release-tests.md`,
  `docs/parts/system.md` — document stage 2 restore/uninstall, container & VM tests, and split
  Fedora vs Arch status-arming wording in `docs/full-profile.md`.

---

### Task 1: C11 `libalpm` Transaction Helper, Packaging Hooks, and C Unit Harness

**Files:**
- Create: `tools/system/arch-full-restore.c`
- Create: `tools/system/tests/arch-full-restore-unit.c`
- Modify: `packaging/install-tree.sh:170-201`
- Modify: `packaging/release-assets.sh:40-75`
- Modify: `tools/tests/release-vm/channels.sh:30-38`

**Interfaces:**
- Consumes:
  - System `<alpm.h>` / `-lalpm` and `pacman-conf` CLI (`--config`, `--rootdir`, `--repo-list`,
    `-r <repo>`).
  - Build manifest TSV format (written by Task 2 / Task 3 for `--mode restore`):
    - `repo\t<name>\t<64-hex-sha256>` (one line per non-full repo in priority order)
    - `kwin_repo\t<repo>`
    - `kwin_ver\t<full-version>`
    - `pkg\t<pkgname>\t<full-version>\t<abs-filepath>` (exactly 7 lines for the 7
      `plasma-fusion*` packages)
- Produces:
  - `tools/system/arch-full-restore.c` compiled into `pf-arch-restore`:
    - CLI: `pf-arch-restore --mode restore|uninstall --config PATH --exclude-repo SECTION
      [--root PATH] [--manifest PATH]`
    - Exit codes: `0` success + `ALPM_EVENT_TRANSACTION_DONE` + Step 5 post-checks passed;
      `1` transaction/resolution/prepare/commit/post-check failure (prints actual local DB state
      and recovery guidance); `2` usage/manifest parse error; `3` pre-change refusal (`XferCommand`
      configured, `pkgver` downgrade under lock, `IgnorePkg` blocking `kwin`/held member, or
      non-full state); `4` snapshot drift or repo-order mismatch under lock.
  - Exportable (via `#ifdef PF_ARCH_RESTORE_TESTING`) pure functions tested by
    `tools/system/tests/arch-full-restore-unit.c`:
    - `pf_parse_pkgrel_stock(const char *ver, long *out_rel)` (accepts strictly numeric `pkgrel`
      `1..99`, rejects `>= 101`, `0`, `101.1`, non-numeric)
    - `pf_strip_pkgrel(const char *ver, char *buf, size_t cap)` (keeps epoch + pkgver)
    - `pf_upstream_version(const char *ver, char *buf, size_t cap)` (strips epoch and `-pkgrel`)
    - `pf_parse_manifest(const char *path, struct pf_manifest *m, char *err, size_t errcap)`
    - `pf_check_built_against_kwin(const char *path, const char *want_upstream, char *err,
      size_t errcap)`
    - `pf_verify_prepared_lists(...)` (exact add/remove target verifier rejecting queued
      lower-priority `kwin`, skipped held upgrade, extra removal, non-seven downgrade, excluded
      repo origin, missing staged file, or `kwin-fusion`/`plasma-fusion-full` in add list)
  - Optional test-only build macro `#ifdef PF_TEST_HOOKS` (never defined in production builds,
    strictly for Task 3's container harness): when compiled with `-DPF_TEST_HOOKS`, honors
    `PF_TEST_COMMIT_FAULT=fail_after_remove` (calls `alpm_trans_interrupt(handle)` after
    `kwin-fusion` removal completes so `alpm_trans_commit` stops after removals) and
    `PF_TEST_COMMIT_FAULT=drop_done_event` (suppresses recording `saw_transaction_done` so a
    `ret == 0` commit without `ALPM_EVENT_TRANSACTION_DONE` is rejected).

- [ ] **Step 1: Write failing C unit tests (`tools/system/tests/arch-full-restore-unit.c`)**

  Write `tools/system/tests/arch-full-restore-unit.c` (SPDX GPL-2.0-or-later, C11, KDE
  `.clang-format` style) defining `#define PF_ARCH_RESTORE_TESTING` and `#include
  "../arch-full-restore.c"`, with failing assertions covering:
  - `test_pkgrel_and_version_helpers`: `0.9.1-1` -> stock `1`; `0.9.1-99` -> stock `99`;
    `0.9.1-100` / `0.9.1-101` / `0.9.1-101.1` / `0.9.1-abc` -> rejected; epoch preservation in
    `pf_strip_pkgrel("1:6.8.4-1")` == `"1:6.8.4"`; `pf_upstream_version("1:6.8.4-1")` == `"6.8.4"`
    and `pf_upstream_version("6.8.4.pf1-157")` == `"6.8.4.pf1"`.
  - `test_manifest_parsing`: valid TSV with ordered repos, `kwin_repo`, `kwin_ver`, and 7 `pkg`
    lines succeeds; rejects duplicate pkg, missing one of the 7, bad SHA-256 length, empty repo
    list, or unknown key.
  - `test_built_against_navigation`: valid `kwin=6.9.0\nqt=6.12.1\n` matches `"6.9.0"`; rejects
    missing file, `kwin=6.8.4.pf1`, mismatched `kwin=6.8.4`, or missing `kwin=` line.
  - `test_verify_prepared_lists`: accepts exact restore plan (2 removals: `plasma-fusion-full`,
    `kwin-fusion`; add list: `kwin` from `extra-testing`, held `plasma-workspace` from
    `extra-testing`, held `bluedevil` `1:6.9.0-1` from `extra`, 7 `ALPM_PKG_FROM_FILE` staged
    packages downgrading `0.9.1-157` -> `0.9.1-1`, unrelated upgrade `foo 1.0-1` -> `2.0-1`);
    rejects each fault separately: (a) queued lower-priority `kwin` (repo `extra` instead of
    `extra-testing`), (b) wrong `kwin` version, (c) skipped held upgrade, (d) extra removal,
    (e) unexpected non-seven downgrade (`foo 2.0-1` -> `1.0-1`), (f) staged package with
    `ALPM_PKG_FROM_SYNCDB` instead of `ALPM_PKG_FROM_FILE`, (g) excluded repo origin,
    (h) `kwin-fusion` or `plasma-fusion-full` in add list, (i) staged package with `xdata set=157`
    or `pkgrel >= 101`, (j) uninstall mode with any `plasma-fusion*` in add list.
  - `test_siglevel_and_usage_parsing`: parses `pacman-conf` `SigLevel` tokens (`PackageRequired`,
    `PackageOptional`, `PackageNever`, `PackageTrustedOnly`, `PackageTrustAll`,
    `DatabaseRequired`, `DatabaseOptional`, `DatabaseNever`, `DatabaseTrustedOnly`,
    `DatabaseTrustAll`) and `Usage` tokens (`Sync`, `Search`, `Install`, `Upgrade`, `All`).

- [ ] **Step 2: Run the C unit test compile to verify it fails**

  Run:
  ```bash
  gcc -std=c11 -Wall -Wextra -Werror tools/system/tests/arch-full-restore-unit.c -lalpm -o /tmp/pf-unit
  ```
  Expected: FAIL (`../arch-full-restore.c: No such file or directory`).

- [ ] **Step 3: Implement `tools/system/arch-full-restore.c`**

  Implement the complete C11 `libalpm` helper per Spec Section 4
  (`docs/superpowers/specs/2026-12-14-arch-full-restore-design.md`):
  - Exact CLI argument parsing (`--mode restore|uninstall`, `--config`, `--exclude-repo`,
    optional `--root`, `--manifest`).
  - `pacman-conf` reader via `fork`/`execvp` + `pipe` (no `popen`/shell interpolation!):
    - First check `XferCommand`: if non-empty, print clear error and exit `3`.
    - Read global options (`RootDir`, `DBPath`, `CacheDir`, `HookDir`, `GPGDir`, `LogFile`,
      `Architecture`, `HoldPkg`, `IgnorePkg`, `IgnoreGroup`, `NoUpgrade`, `NoExtract`,
      `CheckSpace`, `UseSyslog`, `DisableDownloadTimeout`, `ParallelDownloads`, `DownloadUser` ->
      `alpm_option_set_sandboxuser`, `DisableSandbox`, `DisableSandboxFilesystem`,
      `DisableSandboxSyscalls`, `SigLevel`, `LocalFileSigLevel`, `RemoteFileSigLevel`).
    - Read `--repo-list` in order; register every repo EXCEPT `--exclude-repo` with
      `alpm_register_syncdb`, setting per-repo `Server`, `CacheServer`, `SigLevel`, and `Usage`.
  - Callbacks & signal handling:
    - `SIGINT`/`SIGTERM` handler calling `alpm_trans_interrupt(g_active_handle)`.
    - `alpm_cb_log` printing `ALPM_LOG_ERROR` / `ALPM_LOG_WARNING` to `stderr`.
    - `alpm_cb_event` setting `saw_transaction_done = 1` on `ALPM_EVENT_TRANSACTION_DONE` and
      logging operations / scriptlets.
    - Fail-closed `alpm_cb_question` answering `0` to every question and setting
      `unexpected_question = 1` on `REPLACE_PKG`, `CONFLICT_PKG`, `CORRUPTED_PKG`, `REMOVE_PKGS`,
      `SELECT_PROVIDER`, and `IMPORT_KEY`.
  - Pre-lock `alpm_db_update(handle, syncdbs, 0)` (treat `< 0` as error; `0` and `1` as success).
  - Under `alpm_trans_init(handle, 0)` (guaranteed `alpm_trans_release` on every exit path):
    - In `restore`: verify exact sync DB list order + `alpm_compute_sha256sum` of every
      `<dbpath>/sync/<repo>.db` against `manifest` (exit `4` on mismatch).
    - Re-read `localdb`, load the 7 staged files with `alpm_pkg_load(handle, path, 1,
      local_siglevel, &pkg)` verifying `pkgname`, `pkgrel <= 99`, no `xdata` key `"set"`, and
      re-checking `alpm_pkg_vercmp(staged_pkgver, installed_pkgver) >= 0` (exit `3` on downgrade).
    - Read held names from installed `plasma-fusion-full`'s `alpm_pkg_get_depends` (minus
      `kwin-fusion` and the 7 `plasma-fusion*` names) and `alpm_pkg_get_conflicts` (fallback to
      `kwin-fusion`'s Plasma depends if `plasma-fusion-full` is absent in partial recovery).
    - Check `IgnorePkg`/`IgnoreGroup` does not match `kwin` or any installed held upgrade (exit
      `3` before prepare).
    - Queue exact removals (`alpm_remove_pkg`), stock `kwin` (exact first match in repo order,
      matching `kwin_repo` + `kwin_ver` in `restore`), upgrades of installed held members (never
      pulling in absent members; rejecting missing targets or held downgrades), the 7 staged files
      (in `restore`), and `alpm_sync_sysupgrade(handle, 0)`.
    - Call `alpm_trans_prepare(handle, &data)`, reject `unexpected_question != 0`, and run
      `pf_verify_prepared_lists(...)`.
    - Call `alpm_trans_commit(handle, &data)`, release transaction, require BOTH `ret == 0` AND
      `saw_transaction_done == 1` (else dump live local DB state + partial-change recovery advice,
      exit `1`).
  - Step 5 fresh-handle post-commit verification:
    - Recheck sync DB order and SHA-256 digests (`restore`).
    - Open a fresh `alpm_handle_t` on `(rootdir, dbpath)` and verify exact `kwin` provider (no
      `kwin-fusion`), `plasma-fusion-full` and `/usr/share/plasma-fusion/full-profile` absent,
      held members at exact Step 3 versions and absent ones still absent, plus in `restore`: all 7
      at staged versions (`pkgrel <= 99`, no `xdata` `"set"`) and
      `<root>/usr/share/plasma-fusion/built-against/navigation` `kwin=<upstream(kwin_ver)>`; in
      `uninstall`: all 7 + `plasma-fusion-debug` absent.
  - Format both C files with `clang-format -i tools/system/arch-full-restore.c
    tools/system/tests/arch-full-restore-unit.c`.

- [ ] **Step 4: Wire packaging and release-asset delivery**

  - `packaging/install-tree.sh`: install `tools/system/arch-full-restore.c` (`install -m 0644`) into
    `$dest/plasma-fusion/tools/system/arch-full-restore.c` (preserving `0644` in the final
    permission pass at lines 198–201).
  - `packaging/release-assets.sh`: copy `$ROOT/tools/system/arch-full-restore.c` into
    `$OUT/release/arch-full-restore.c` before `sha256sum -- * >SHA256SUMS`.
  - `tools/tests/release-vm/channels.sh`: if `$R/src/tools/system/arch-full-restore.c` exists,
    copy it into `$C/release/` and include `arch-full-restore.c` in `$C/release/SHA256SUMS` when
    signing `SHA256SUMS.asc`.

- [ ] **Step 5: Compile and run unit tests (normal + ASan/UBSan + clang-format + reuse)**

  Run:
  ```bash
  gcc -std=c11 -O2 -Wall -Wextra -Werror tools/system/arch-full-restore.c -lalpm -o /tmp/pf-arch-restore
  /tmp/pf-arch-restore --help
  gcc -std=c11 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined \
    tools/system/tests/arch-full-restore-unit.c -lalpm -o /tmp/pf-arch-restore-unit
  /tmp/pf-arch-restore-unit
  rm -f /tmp/pf-arch-restore /tmp/pf-arch-restore-unit
  git clang-format --extensions c,cc,cpp,cxx,h,hh,hpp,hxx --diff HEAD
  shellcheck -x -S warning packaging/install-tree.sh packaging/release-assets.sh tools/tests/release-vm/channels.sh
  uvx reuse lint
  ```
  Expected: 0 compiler warnings, all unit tests PASS under ASan/UBSan, empty `clang-format` diff,
  0 ShellCheck warnings, REUSE 3.3 compliant.

- [ ] **Step 6: Commit Task 1**

  ```bash
  git add tools/system/arch-full-restore.c tools/system/tests/arch-full-restore-unit.c \
    packaging/install-tree.sh packaging/release-assets.sh tools/tests/release-vm/channels.sh
  git commit -S -s -m "feat(arch-restore): add C11 libalpm restore helper and packaging wiring"
  ```

---

### Task 2: `scripts/install.sh` Stage 2, `tools/plasma-fusion` Status, and Unit Suites

**Files:**
- Modify: `scripts/install.sh`
- Modify: `tools/plasma-fusion:155-175`
- Modify: `tools/tests/installer/run.sh:985-1105`
- Modify: `tools/tests/status-unit.sh` (check `6a`)

**Interfaces:**
- Consumes:
  - `tools/system/arch-full-restore.c` CLI & exit codes (`0`, `1`, `2`, `3`, `4` -> mapped to `3`)
    and `build-manifest.tsv` format from Task 1.
- Produces:
  - Extended `full-restore.txt` keys written by `arch_full_swap`: `section_name=<SECTION>` and
    `key_fp=<FP>` (backward-compatible reader with live `pacman-conf --repo-list` fallback).
  - Full-Arch `install.sh --full-restore` and `install.sh uninstall` paths (no stamp required,
    Plasma-series check bypassed, `--dry-run` works anywhere without `sudo`, pre-consent exit-3
    refusal for active graphical session and non-`--package-only` full-Arch `uninstall` when
    `plasma-fusion` is installed, `0700` hidden-record & post-removal missing-`kwin` handling,
    Step 1 clean chroot + `--sysroot` compile, `arch_stop_plasma`, `pf-arch-restore` invocation,
    and Step 5 in-place atomic section removal -> key deletion -> record deletion last + retry).
  - Test-mode overrides (strictly inside `PLASMA_FUSION_DEV=1`, ignored by stamped installers):
    - `PLASMA_FUSION_DEV_ARCH_BUILD_HOOK` (invoked with `--conf <path> --stage <dir> --manifest
      <path> --aur-src <dir>`)
    - `PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER` (prebuilt helper path)
    - `PLASMA_FUSION_DEV_ARCH_RESTORE_SRC` (alternate C source path)
    - `PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK` (executable returning 0 if Plasma running, 1 if stopped)
    - `PLASMA_FUSION_DEV_ARCH_STOP_HOOK` (optional test hook for stopping Plasma in container tests)

- [ ] **Step 1: Write failing unit tests in `run.sh` and `status-unit.sh`**

  - In `tools/tests/installer/run.sh` (replacing stage 1 exit-3 refusal expectations at lines
    1012–1034 and extending them):
    - `--full-restore --dry-run` on full Arch exits `0`, prints the 5-step plan (naming
      `section_name` from `full-restore.txt`, clean chroot build, `pkgver` refusal check, Plasma
      stopped, single `libalpm` transaction, ordered cleanup), runs no `dnf`/`yay`/`sudo`, and
      changes nothing.
    - `--full-restore --dry-run` with `0700` hidden `/var/lib/plasma-fusion` on stock Arch prints
      the root-only note without calling `sudo` and exits `0`.
    - `--full-restore` invoked inside a graphical session (`WAYLAND_DISPLAY=wayland-0` +
      `XDG_CURRENT_DESKTOP=KDE`) refuses with exit `3` BEFORE `consent()`/`sudo` and changes
      nothing (also works without `--yes` and without a terminal).
    - Full-Arch `uninstall --dry-run` works from TTY/SSH (without session) and from inside Plasma,
      prints the single-`libalpm`-transaction plan without building the 7 AUR packages, asks for
      no `sudo`, and exits `0`.
    - Full-Arch `uninstall` inside a graphical session (and full-Arch `uninstall` without
      `--package-only` when `plasma-fusion` is installed) refuses exit `3` BEFORE `consent()`,
      `plasma-fusion restore`, and `sudo`, with `no_change`.
    - Full-Arch `uninstall` with `kwin-fusion` alone (no `plasma-fusion` installed) does NOT
      refuse for missing `--package-only` on TTY/SSH.
    - Stamped installer ignores `PLASMA_FUSION_DEV_ARCH_BUILD_HOOK`,
      `PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER`, `PLASMA_FUSION_DEV_ARCH_RESTORE_SRC`,
      `PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK`, and `PLASMA_FUSION_DEV_ARCH_STOP_HOOK`.
    - `--full-restore` on stock Arch with readable absent record exits `0` ("nothing to do").
    - Step 5 in-place section removal helper test: preserves `# [plasma-fusion-full]` comments
      and later user `[multilib]` edits, removes only `[<RESTORE_SECTION>]`, and aborts untouched
      if `pacman-conf --repo-list` differs from expected.
  - In `tools/tests/status-unit.sh` check `6a`: assert Arch full-profile KWin mismatch note names
    both checking the full-profile set and `install.sh --full-restore`.

- [ ] **Step 2: Run unit tests to verify they fail**

  Run:
  ```bash
  tools/tests/status-unit.sh "$(mktemp -d -p /var/tmp)"
  podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
    bash -c 'pacman -Sy --noconfirm --needed dash >/dev/null && /src/tools/tests/installer/run.sh /tmp/inst-test'
  ```
  Expected: FAIL on the new stage 2 assertions.

- [ ] **Step 3: Implement Stage 2 in `scripts/install.sh` and update `tools/plasma-fusion`**

  - In `scripts/install.sh` (strict POSIX `sh`):
    - Add `section_name=$FULL_ARCH_SECTION` and `key_fp=$ARCH_KEY_FP` to `arch_full_swap`'s
      `full-restore.txt` writer (preserving them across interrupted reruns).
    - Update `--full` plan and post-install notes to say `--full-restore` returns to stock KWin.
    - Wire test-mode dev variables strictly inside the `case $PF_VERSION in @*)` block.
    - Implement `arch_resolve_restore_target` (live `pacman-conf --repo-list` lookup + server
      validation for `RESTORE_SECTION`, `RESTORE_SECTION_MANAGED`, `RESTORE_KEY_FP`,
      `RESTORE_KEY_MANAGED`).
    - Implement `arch_plasma_running`, `arch_in_graphical_session`, and `arch_stop_plasma` (stop
      display manager / `getty@tty1` if owning Plasma + `loginctl terminate-session`, poll up to
      20 s, refuse/die if still running).
    - Implement `arch_build_stock_chroot` (Step 1: generate `chroot-pacman.conf` excluding
      `$RESTORE_SECTION`, fetch AUR snapshot + verify `validpgpkeys` matching `$KEY_FP` unless
      `DEV_AUR_SRC`, bootstrap `$CHROOT` with `pacman -r` using host keyring, capture
      `build-manifest.tsv` with ordered repo SHA-256 digests and stock `kwin` repo/ver, build as
      `builder` via `systemd-nspawn` with bind-mounted `chroot` fallback, OR invoke
      `DEV_ARCH_BUILD_HOOK` in test mode; privately stage all 7 packages in `0700` dir, verify
      `pkgname`/stock `pkgrel <= 99`/no `set=` xdata/`built-against/navigation` `kwin=`, run
      pre-stop `vercmp` `pkgver` refusal check exiting `3` on older stock).
    - Implement `arch_compile_restore_helper` (locate `DEV_ARCH_RESTORE_HELPER` /
      `DEV_ARCH_RESTORE_SRC` / `$TEST_ROOT/usr/share/plasma-fusion/tools/system/arch-full-restore.c`
      / signed `$RELEASE_BASE/arch-full-restore.c` via `fetch_sums` + `fetch_asset`; compile with
      host `cc`/`gcc` or inside `$CHROOT` / minimal disposable `gcc`+`binutils` chroot using
      `gcc --sysroot=/host` with host `/usr/include` + `/usr/lib` bind-mounted read-only).
    - Implement `arch_remove_pacman_section` (in-place atomic removal of only `[<RESTORE_SECTION>]`,
      verified with `pacman-conf --repo-list`, removing stale `<dbpath>/sync/<section>.db*`),
      `arch_cleanup_restore_state` (section -> verify -> key -> verify -> backup +
      `full-restore.txt` LAST; keep record and report remaining steps on any failure), and
      `arch_handle_pending_record` (clean stock -> finish cleanup; missing `kwin` or partial full
      -> report state + recovery commands, keep record, exit `1`).
    - Implement `arch_full_restore_run` and `arch_full_uninstall_run`, mapping `pf-arch-restore`
      exit `4` -> `install.sh` exit `3` (`refuse`).
    - Update `main()` control flow for `--full-restore` and `uninstall` per Spec Section 2.
  - In `tools/plasma-fusion` (`profile_lines`): for `is_arch_full_pin "$pin"` on KWin mismatch,
    name both checking the set and `install.sh --full-restore`.

- [ ] **Step 4: Run all installer, syntax, ShellCheck, and status tests**

  Run:
  ```bash
  shellcheck -s sh -S warning scripts/install.sh
  shellcheck -x -S warning tools/plasma-fusion tools/tests/installer/run.sh tools/tests/status-unit.sh
  d=$(mktemp -d -p /var/tmp) && trap 'rm -rf "$d"' EXIT && tools/tests/status-unit.sh "$d"
  podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
    bash -c 'pacman -Sy --noconfirm --needed dash busybox >/dev/null && dash -n /src/scripts/install.sh && busybox sh -n /src/scripts/install.sh && /src/tools/tests/installer/run.sh /tmp/inst-test'
  ```
  Expected: 0 ShellCheck warnings, `dash -n` and `busybox sh -n` exit 0, `status-unit.sh` 100%
  PASS, `tools/tests/installer/run.sh` 100% PASS under both `dash` and `bash`.

- [ ] **Step 5: Commit Task 2**

  ```bash
  git add scripts/install.sh tools/plasma-fusion tools/tests/installer/run.sh tools/tests/status-unit.sh
  git commit -S -s -m "feat(installer): implement Arch --full-restore and full-Arch uninstall"
  ```

---

### Task 3: Real-`libalpm` Container Qualification Suite and CI Wiring

**Files:**
- Create: `tools/tests/packages/arch-full-restore.sh`
- Modify: `.github/workflows/packages.yml:111-132`

**Interfaces:**
- Consumes:
  - `tools/tests/packages/arch-full-lib.sh` (`mkpkg`, `publish`, `run`, `fail`, `has`, `lacks`)
  - `tools/system/arch-full-restore.c` & `tools/system/tests/arch-full-restore-unit.c` (Task 1)
  - `scripts/install.sh` stage 2 restore/uninstall + `PLASMA_FUSION_DEV_ARCH_*` hooks (Task 2)
- Produces:
  - `tools/tests/packages/arch-full-restore.sh`: runnable directly in
    `docker.io/library/archlinux:base` as root (mirroring `arch-full-install.sh`), running all 19
    scenarios under both `dash` and `sh`, plus `arch-full-restore-unit.c` under ASan/UBSan and
    `arch-full-install.sh` regression pass.

- [ ] **Step 1: Write `tools/tests/packages/arch-full-restore.sh` covering all 19 spec scenarios**

  Follow `tools/tests/packages/arch-full-install.sh`'s structure (snapshot/reset of
  `/etc/pacman.conf`, `/etc/pacman.d/gnupg`, `/var/lib/pacman/local`, unprivileged `tester` user
  with `NOPASSWD` sudo, real `pacman`, `pacman-key`, `vercmp`, `gpg`, compiled `pf-arch-restore`
  binary, and `file://` signed full repository + Arch repos), implementing all 19 checks:
  1. `check_series_ahead_extra_restore`: full 6.8 set (`0.9.1-157`) -> `[extra]` 6.9 (`kwin
     6.9.0-1`, `plasma-workspace 6.9.0-1`, `plasma-desktop 6.9.0-1`, `bluedevil 1:6.9.0-1`,
     `plasma-nm 6.9.0-1`, absent `plasma-pa`, unrelated `unrelated-app 1.0-1` -> `2.0-1`),
     asserting single prepare & commit (verified in `/var/log/pacman.log`), stock `kwin`, 7 stock
     `0.9.1-1` without `xdata set=`, absent `plasma-pa` stays absent, `built-against/navigation`
     `kwin=6.9.0`, section removed (preserving a `# [plasma-fusion-full]` comment and `[multilib]`
     stub), key removed, `full-restore.txt` removed last.
  2. `check_testing_priority_restore`: `[extra-testing]` ahead of `[extra]` with newer `kwin` +
     `plasma-workspace` in `[extra-testing]` and `bluedevil` only in `[extra]`; require
     `[extra-testing]` versions for `kwin`/`plasma-workspace`, `[extra]` for `bluedevil`,
     `navigation` built against `[extra-testing]` `kwin`.
  3. `check_beta_priority_restore`: `[kde-unstable]` ahead of `[extra-testing]` and `[extra]`;
     require `[kde-unstable]` `kwin` + held member and `[extra]` held member.
  4. `check_fallback_to_extra_kwin`: `[extra-testing]` / `[kde-unstable]` enabled without `kwin`;
     require build and swap to take `[extra]`'s `kwin`.
  5. `check_older_pkgver_refused_before_stop`: stock `0.9.0-1` vs installed `0.9.1-157` refused
     with exit `3` BEFORE Plasma stop hook runs, BEFORE host DB refresh, and with host/record
     unchanged; retry message printed.
  6. `check_version_drift_under_lock_refused`: advance installed `plasma-fusion` `pkgver` to
     `0.9.2-158` between Step 1 and Step 2 -> exit `3` under lock before prepare, zero host
     changes.
  7. `check_matching_and_newer_stock_retries`: from original `0.9.1-157`, succeed cleanly with
     `0.9.1-1` and separately with `0.9.2-1`.
  8. `check_build_failure_leaves_host_unchanged`: failing build hook stops before Plasma stop /
     transaction; host, section, key, and `full-restore.txt` intact.
  9. `check_reordered_repos_same_digests`: swap `[extra-testing]` and `[extra]` order in
     `/etc/pacman.conf` keeping identical `.db` digests -> direct helper exit `4`, `install.sh`
     exit `3`, nothing changed.
  10. `check_snapshot_drift`: republish `[extra]` `.db` between Step 1 and Step 2 -> helper exit
      `4`, `install.sh` exit `3`, nothing changed.
  11. `check_missing_held_target`: remove installed held `bluedevil` from sync repos -> exit `1`
      before prepare, nothing changed.
  12. `check_prepare_conflict`: add a conflicting sync package -> `alpm_trans_prepare` fails,
      exit `1`, zero package changes, recovery data intact.
  13. `check_prepare_verification_guards`: (a) `IgnorePkg = bluedevil` refuses cleanly before
      prepare (exit `3`); (b) unexpected sync downgrade / conflict removal rejected before commit;
      (c) runs `tools/system/tests/arch-full-restore-unit.c` (compiled with `-fsanitize=address,
      undefined` if available) proving queued lower-priority `kwin`, skipped held upgrade, extra
      removal, non-seven downgrade, and tampered `xdata`/`pkgrel` are rejected.
  14. `check_commit_failure_after_removal_and_missing_done`: build test-only `-DPF_TEST_HOOKS`
      copy to exercise (a) commit failure after `kwin-fusion` removal and (b) `ret == 0` without
      `ALPM_EVENT_TRANSACTION_DONE`; verify non-zero exit, actual package state + recovery
      guidance printed, section/key/`full-restore.txt` kept intact, and subsequent `--full-restore`
      on that broken missing-`kwin` state (including under `0700` `/var/lib/plasma-fusion`) exits
      `1` rather than `0` ("nothing to do").
  15. `check_failed_post_check_keeps_recovery_data`: mismatch `built-against/navigation` `kwin=`
      post-commit check -> exit `1`, section/key/`full-restore.txt` kept intact.
  16. `check_interrupted_cleanup_and_retry`: fail `pacman-key --delete` after verified swap ->
      `full-restore.txt` stays, remaining step named; retry `--full-restore` (including with
      `0700` `/var/lib/plasma-fusion`) rechecks stock state, deletes key, removes
      `full-restore.txt` last, exits `0`.
  17. `check_preexisting_section_and_key_preserved`: `section=present` and `key=present` in
      `full-restore.txt` -> swap succeeds, section and key remain untouched, `full-restore.txt`
      removed.
  18. `check_full_arch_uninstall_single_transaction`: `install.sh uninstall --package-only --yes`
      removes `plasma-fusion-full`, `kwin-fusion`, all 7 + `plasma-fusion-debug`, installs stock
      `kwin` + held upgrades + sysupgrade in one transaction, cleans up section/key/record.
  19. `check_real_chroot_makepkg_sysroot_and_xfercommand`: (a) real `pacman -r` + `chroot`
      `makepkg` of a minimal 7-split fixture PKGBUILD against `file://` Arch repos (verifying
      real Step 1 without `DEV_ARCH_BUILD_HOOK`); (b) real `--sysroot` host-ABI compile check;
      (c) `XferCommand = /bin/true` in `/etc/pacman.conf` refused with exit `3` and nothing
      changed.

- [ ] **Step 2: Wire `arch-full-restore.sh` into `.github/workflows/packages.yml`**

  Update `.github/workflows/packages.yml` `arch-full` job:
  - Add `gcc` to the `pacman -Sy --noconfirm --needed ...` package list.
  - Add step `install.sh --full-restore and full uninstall with real libalpm (fixture repositories)`
    running `tools/tests/packages/arch-full-restore.sh` after `arch-full-install.sh`.

- [ ] **Step 3: Run `arch-full-install.sh` and `arch-full-restore.sh` in `archlinux:base`**

  Run:
  ```bash
  podman run --rm -v "$PWD:/src:ro,z" docker.io/library/archlinux:base \
    bash -c 'bash /src/tools/tests/packages/arch-full-install.sh && bash /src/tools/tests/packages/arch-full-restore.sh'
  shellcheck -x -S warning tools/tests/packages/arch-full-restore.sh
  ```
  Expected: `arch-full-install: ok (16 checks under dash and sh)` AND
  `arch-full-restore: ok (19 checks under dash and sh)` with 0 failures and 0 ShellCheck warnings.

- [ ] **Step 4: Commit Task 3**

  ```bash
  git add tools/tests/packages/arch-full-restore.sh .github/workflows/packages.yml
  git commit -S -s -m "test(packages): add real-libalpm Arch full-restore container suite in CI"
  ```

---

### Task 4: VM Lane Step 7 (`fulltest-arch.sh`, `full-arch-guest.sh`) and Stand-In Suites

**Files:**
- Modify: `tools/tests/release-vm/full-arch-guest.sh`
- Modify: `tools/tests/release-vm/test-full-arch-guest.py`
- Modify: `tools/tests/release-vm/fulltest-arch.sh`
- Modify: `tools/tests/release-vm/test-fulltest-arch.py`
- Modify: `tools/tests/release-vm/test-fulltest.py`

**Interfaces:**
- Consumes:
  - `scripts/install.sh` stage 2 `--full-restore` and full-Arch `uninstall --package-only --yes`
    (Task 2).
- Produces:
  - `full-arch-guest.sh stop-plasma` (stops `getty@tty1.service`, terminates active `tty1` session
    via `loginctl terminate-session`, waits up to 30 s until `kwin_wayland`, `kwin_x11`, and
    `plasmashell` are all gone; exits 1 on timeout).
  - `full-arch-guest.sh start-plasma` (starts `getty@tty1.service`).
  - `fulltest-arch.sh` accepting `--aur-channel public|local` in both `fresh` and `switch` modes,
    and replacing Step 7's stage 1 refusal checks with:
    - `fresh`: `--full-restore --dry-run` -> `stop-plasma` -> `--full-restore --yes` (stamped on
      `public`; unstamped dev copy with staged `~/aur` without host `pacman` mutation on `local`)
      -> snapshot & stock verification -> `start-plasma` + `wait_plasma` -> status (plus
      `insession "plasma-fusion update"` + `relogin` when restored stock `kwin` upstream differs
      from fork upstream) -> stock fallback probes (navigation idle, switcher, tiler refused,
      zero script errors, zero crashes).
    - All modes (`fresh`, `switch`, `update`, `live-check`): `insession "plasma-fusion restore"`
      -> `stop-plasma` -> stamped `install.sh uninstall --package-only --yes` (`fresh` Step 7
      restores stock `kwin` and clears `full-restore.txt` first, so its trailing uninstall tests
      the stock uninstall path; `switch`, `update`, and `live-check` enter with the full profile
      installed and exercise `pf-arch-restore --mode uninstall`) -> verify stock `kwin`, zero
      `plasma-fusion*`/`kwin-fusion`/`plasma-fusion-full`, section/key/record gone ->
      `start-plasma` + `wait_plasma` -> verify previous desktop restored and zero crashes.

- [ ] **Step 1: Write failing tests for `full-arch-guest`, `fulltest-arch`, and `fulltest`**

  - `test-full-arch-guest.py`: unit tests for `stop-plasma` (stops `getty@tty1.service`,
    terminates `tty1` session, succeeds when processes exit, fails on timeout) and `start-plasma`
    (starts `getty@tty1.service`, rejects extra args with exit 2).
  - `test-fulltest-arch.py`:
    - Tighten existing `local` switch assertion to
      `self.assertIn("PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur", loc_installs[0])`.
    - Update `fresh`, `switch`, `update`, and `live-check` stand-ins to simulate Step 7 restore
      and uninstall (verifying `stop-plasma`, `--full-restore --dry-run`, `--full-restore --yes`,
      stock snapshot checks, `start-plasma`, stock status/fallbacks, `plasma-fusion restore`, and
      `uninstall --package-only --yes`).
    - Add test for `fresh --aur-channel local` verifying local `PKGBUILD` + tarball staged without
      host `pacman -Syu base-devel git` and unstamped dev `install.sh` invoked with
      `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur`.
    - Add test for differing stock `kwin` upstream version after `--full-restore` verifying safe
      mode on first login -> `plasma-fusion update` -> `relogin` -> `switched off: nothing` +
      rebuilt idle `navigation`.
    - Add fault tests: `--full-restore` failure, leftover `kwin-fusion` or full section/record
      after restore, stock tiler not refused, and `uninstall` failure (each stops VM, preserves
      overlay, and posts `failure` when `--post-status` is set because `status_armed=1`).
  - `test-fulltest.py`: add explicit regression test setting `PF_POST_STATUS=1` and
    `PF_STATUS_KWIN_COMMIT=...` in `os.environ` (via `unittest.mock.patch.dict`) and asserting
    `_clean_lane_env()` strips them while preserving explicit `overrides`.

- [ ] **Step 2: Run the Python stand-in suites to verify the new tests fail**

  Run:
  ```bash
  python3 tools/tests/release-vm/test-full-arch-guest.py -v
  python3 tools/tests/release-vm/test-fulltest-arch.py -v
  python3 tools/tests/release-vm/test-fulltest.py -v
  ```
  Expected: FAIL on the newly added Step 7 / `stop-plasma` / `_clean_lane_env` tests.

- [ ] **Step 3: Implement `stop-plasma`/`start-plasma` and Step 7 in `fulltest-arch.sh`**

  - Add `stop-plasma` and `start-plasma` to `tools/tests/release-vm/full-arch-guest.sh` (using
    `sudo -n systemctl` / `loginctl` when non-root, clean argument validation, bounded 30 s wait).
  - Update `tools/tests/release-vm/fulltest-arch.sh`:
    - Permit `--aur-channel public|local` in `fresh` and `switch` (still reject in `update` and
      `live-check`).
    - Add helper `stage_local_aur_restore` fetching only `PKGBUILD` + tarball from
      `http://10.0.2.2:8088/arch/` into `~/aur` (zero host `pacman` calls).
    - Replace lines 913–954 with the Step 7 restore (in `fresh`), differing-KWin-upstream
      `plasma-fusion update` + `relogin`, stock fallback checks, and `uninstall --package-only
      --yes` (all modes), keeping `status_armed=1` intact so any post-install Step 7 regression
      still reports `failure` when `--post-status` is enabled.

- [ ] **Step 4: Run all release-VM tests, ShellCheck, ruff, and config-notify-lint**

  Run:
  ```bash
  python3 tools/tests/release-vm/test-full-arch-guest.py -v
  python3 tools/tests/release-vm/test-fulltest-arch.py -v
  PF_POST_STATUS=1 python3 tools/tests/release-vm/test-fulltest.py -v
  python3 tools/tests/release-vm/test-full-lane-tool.py -v
  shellcheck -x -S warning tools/tests/release-vm/full-arch-guest.sh tools/tests/release-vm/fulltest-arch.sh
  uvx ruff check tools/tests/release-vm/
  python3 tools/checks/config-notify-lint.py --tests tools/tests/release-vm
  ```
  Expected: 100% PASS across all suites, 0 ShellCheck warnings, 0 ruff findings, 0 lint findings.

- [ ] **Step 5: Commit Task 4**

  ```bash
  git add tools/tests/release-vm/full-arch-guest.sh tools/tests/release-vm/test-full-arch-guest.py \
    tools/tests/release-vm/fulltest-arch.sh tools/tests/release-vm/test-fulltest-arch.py \
    tools/tests/release-vm/test-fulltest.py
  git commit -S -s -m "feat(release-vm): exercise Arch --full-restore and uninstall in Step 7"
  ```

---

### Task 5: Stage 2 Documentation Updates and Final Repo Checks

**Files:**
- Modify: `docs/parts/installer.md`
- Modify: `docs/full-profile.md`
- Modify: `docs/parts/release-tests.md`
- Modify: `docs/parts/system.md`

**Interfaces:**
- Consumes: Final verified CLI flags, exit codes, cleanup order, test counts, and Step 7 flow
  from Tasks 1–4.
- Produces: Up-to-date part pages and full-profile overview matching `AGENTS.md` ("A behaviour
  change updates the same change's part page in `docs/parts/`").

- [ ] **Step 1: Update the four documentation files**

  - `docs/parts/installer.md`: replace stage 1 `--full-restore` / `uninstall` refusal notes with
    stage 2 behavior (clean chroot build without `devtools`, `pkgver` refusal before stopping
    Plasma, Plasma-stopped boundary & pre-consent refusals, single `libalpm` transaction via
    `arch-full-restore.c`, `XferCommand` exit-3 refusal, `section_name`/`key_fp` in
    `full-restore.txt`, ordered in-place section -> key -> record cleanup & retry, and
    `tools/tests/packages/arch-full-restore.sh` coverage).
  - `docs/full-profile.md`:
    - Update Arch status (stage 2 `--full-restore` and full `uninstall` implemented and qualified
      against real `libalpm`; rollout step 8 first public Arch release still awaits owner
      approval).
    - Split lines 99–106 so "cryptographically verifies the installed packages' signed `%XDATA%`
      against the candidate's commits" applies explicitly to Arch `verify-installed`, while Fedora
      `check-fedora-commits` is described honestly as cross-checking installed RPM versions
      (`VERSION`, `PROJECT_VERSION`, and snapshot `.git<short>`) against GitHub with full commit
      provenance relying on operator Copr confirmation.
  - `docs/parts/release-tests.md`: replace the stage 1 Step 7 refusal seam description with
    `fulltest-arch.sh`'s Step 7 restore, differing-KWin-upstream `plasma-fusion update` +
    `relogin`, stock fallback probes, and `uninstall --package-only` checks, plus
    `full-arch-guest.sh stop-plasma`/`start-plasma` and `--aur-channel` in `fresh`.
  - `docs/parts/system.md`: document `tools/system/arch-full-restore.c` installed in
    `/usr/share/plasma-fusion/tools/system/` (mode `0644`, keeping `plasma-fusion` `arch=(any)`).

- [ ] **Step 2: Run repository-wide docs, REUSE, version, and wrap checks**

  Run:
  ```bash
  packaging/check-version.sh
  uvx reuse lint
  git diff --unified=0 origin/main -- docs/ | awk '/^\+[^+]/ && length($0) > 101 && $0 !~ /^\+\|/'
  ```
  Expected: `check-version.sh` OK, `reuse lint` 100% compliant, 0 added non-table doc lines over
  100 columns.

- [ ] **Step 3: Commit Task 5**

  ```bash
  git add docs/parts/installer.md docs/full-profile.md docs/parts/release-tests.md docs/parts/system.md
  git commit -S -s -m "docs: document Arch --full-restore stage 2 and clarify Fedora status provenance"
  ```
