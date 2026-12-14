<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Arch Full-Profile Test Lane and Status Posting Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the on-demand Arch full-profile VM test lane (`fresh`, `switch`, `update`,
`live-check`), cryptographic candidate/live metadata and installed `%XDATA%` verification, opt-in
GitHub commit-status posting for both `full-profile/arch` (`set=<R>`) and `full-profile/fedora`,
offline stand-in tests wired into CI, and Rollout step 5 documentation updates.

**Architecture:** Extract shared VM session and feature helpers from `fulltest.sh` into
`full-common.sh`, add an Arch guest helper (`full-arch-guest.sh`) and dedicated Arch VM driver
(`fulltest-arch.sh`), and place all structured cryptographic verification, installed-package
inspection, and GitHub commit-status API calls in one stdlib Python 3 CLI (`full-lane-tool.py`)
consumed by both `fulltest-arch.sh` and `fulltest.sh`.

**Tech Stack:** Bash (`set -euo pipefail`, ShellCheck), Python 3 standard library (`unittest`,
`pty`, `tarfile`, `urllib`, `subprocess`, `ruff`), GnuPG (`gpg`, `gpgv`), `gh` CLI, QEMU/KVM
(`vm.sh`, `vm-keys.py`), GitHub Actions (`.github/workflows/build.yml`).

**Spec:** [Arch full-profile test lane design](../specs/2026-12-14-arch-full-lane-design.md)
(committed as `d599da57`). Parent spec:
[Arch full profile](../specs/2026-12-10-arch-full-profile-design.md).
Repository interface: [Arch repository plan](2026-12-10-arch-repository.md).

## Global Constraints

- New shell scripts use `#!/bin/bash`, `set -euo pipefail`, SPDX `GPL-2.0-or-later`, pass
  `tools/checks/shellcheck.sh`, and wrap at 100 columns.
- New Python files use standard library only, SPDX `GPL-2.0-or-later`, pass `ruff check`, and wrap
  at 100 columns.
- Documentation uses SPDX `CC-BY-SA-4.0` and wraps at 100 columns.
- Every commit is GPG-signed (`git commit -S -s`), carries the single DCO trailer
  `Signed-off-by: Wisbendji Fimerlus <archledger236@gmail.com>`, and contains zero AI attribution.
- Never weaken existing tests or checks, never install via `PLASMA_FUSION_DEV_*` overrides in the
  Arch full lane, never write to GitHub without explicit `--post-status` / `PF_POST_STATUS=1`, and
  never touch host packages, host `/etc/pacman.conf`, or `base.qcow2`.
- Keep Stage 1 installer files (`scripts/install.sh`, `packaging/stamp-installer.sh`,
  `tools/tests/packages/arch-repo-key.sh`) and `arch-repo-trial.sh` unmodified.
- Signature checks fail closed with `gpgv` against a private keyring holding only the single pinned
  primary key, refusing the owner's release key `F35053398E3C80FE20891B82C10B8492BD7F30C6`,
  bundles, secret keys, expired/revoked keys, and any `BADSIG`/`ERRSIG`/`EXPSIG`/`EXPKEYSIG`/
  `REVKEYSIG`/`KEYEXPIRED`/`KEYREVOKED`/`NO_PUBKEY`/`SIGEXPIRED` status.

## Review Focus

1. Non-canonical JSON, repeated keys in `artifact-<R>.json`, or a `<db>.db` signed by the same
   repository key for a different set than `<R>`: `verify-candidate` must reject all three before
   a VM boots (Task 1).
2. `/etc/pacman.conf` with multiple `[options]` blocks, commented `[core-testing]` headers, leading
   whitespace, or `[core]` carrying extra directives (`Usage`, `SigLevel`): `configure-repos` and
   `switch-repo` must preserve all `[options]` blocks, copy only `[core]`'s `Include`/`Server`
   lines, keep file mode and owner, and refuse missing `[core]` or wrong leading section (Task 3).
3. `pty-update` receiving chunked prompts, ANSI escapes, a no-prompt exit, or an unexpected
   `[y/N]` question (`Remove plasma-fusion-full? [y/N]` or another removal): must buffer cleanly,
   reply `n\n` and fail on any `[y/N]` prompt, and never hang (Task 3).
4. `pacman.log` containing an incomplete/aborted transaction or two split transactions for the nine
   packages, or a guest carrying `plasma-fusion-debug` alongside a stray non-debug
   `plasma-fusion-*` package at a wrong `pkgrel`: `verify-installed` must reject split/aborted
   transactions and non-debug stray packages while allowing `plasma-fusion-debug` (Task 1).
5. `--post-status` / `PF_POST_STATUS=1` when `gh api` fails mid-way (e.g. second of three commits)
   or when a lane fails after arming (`status_armed=1`): a posting failure after a passing run must
   fail the lane and report which commits succeeded/failed; a post-arming failure must post
   `failure`, preserve the failed overlay, and exit non-zero (Tasks 1, 2, 4).

---

## File Structure

- Create `tools/tests/release-vm/full-lane-tool.py`: metadata verification (`verify-candidate`,
  `verify-live`), installed Arch set verification (`verify-installed`), Fedora commit cross-check
  (`check-fedora-commits`), and opt-in GitHub status posting (`post-status`).
- Create `tools/tests/release-vm/test-full-lane-tool.py`: offline unit tests for all five
  subcommands of `full-lane-tool.py`.
- Create `tools/tests/release-vm/full-common.sh`: shared VM session, relogin, KSplash wait,
  switcher, tiler, kwinlog, status, crash, assertion, and cleanup helpers.
- Modify `tools/tests/release-vm/full-guest.sh`: Arch `/usr/lib/plasma-fusion` lookup in
  `gesturelock` and `systemsettings` fallback when `kwrite` is absent in `windows`/`close`.
- Modify `tools/tests/release-vm/fulltest.sh`: source `full-common.sh` and add opt-in
  `full-profile/fedora` status posting via `full-lane-tool.py`.
- Modify `tools/tests/release-vm/test-fulltest.py`: copy `full-common.sh` and `full-lane-tool.py`
  into the stand-in harness and add Fedora status-posting tests alongside the 76 existing tests.
- Create `tools/tests/release-vm/full-arch-guest.sh`: Arch guest repo configuration, atomic
  `switch-repo`, tar snapshot collection (9-package `pacman -Qi`, `%XDATA%`, policy, group pins),
  `pacman.log` slicing, and safe `pty-update`.
- Create `tools/tests/release-vm/test-full-arch-guest.py`: offline unit tests for
  `full-arch-guest.sh` (real `pacman.conf` rewrites, real `desc` `%XDATA%` snapshot parsing, real
  PTY prompt/abort tests).
- Create `tools/tests/release-vm/fulltest-arch.sh`: on-demand Arch full-profile VM lane (`fresh`,
  `switch`, `update`, `live-check`) with opt-in `full-profile/arch` status posting.
- Create `tools/tests/release-vm/test-fulltest-arch.py`: stand-in VM test suite covering all four
  modes, target repo ordering, PTY update, Stage 1 exit-3 refusals, `status_armed` guard, and
  fault injection.
- Modify `.github/workflows/build.yml`: run `test-full-lane-tool.py`, `test-full-arch-guest.py`,
  and `test-fulltest-arch.py` in the Release VM unit tests step.
- Modify `docs/adr/0001-two-profile-distribution.md`, `docs/full-profile.md`, and
  `docs/parts/release-tests.md`: Rollout step 5 docs.

---

### Task 1: Metadata, installed-set verification, and status posting (`full-lane-tool.py`)

**Files:**
- Create: `tools/tests/release-vm/full-lane-tool.py`
- Create: `tools/tests/release-vm/test-full-lane-tool.py`

**Interfaces:**
- Consumes: `.github/arch-repo-signing-key.asc`, `docs/RELEASING.md` (`Arch repository key:`),
  `packaging/arch/full-repo/recipe-read.sh` (`DB_PACKAGES[pacman]` format), `gpg`, `gpgv`, `gh`.
- Produces CLI `python3 tools/tests/release-vm/full-lane-tool.py <subcmd>` (exits `0` pass, `1`
  check/API failure, `2` usage/pre-flight refusal, `4` installed `%XDATA%` set mismatch):
  - `verify-candidate --server URL --db DB [--set R] [--repo OWNER/NAME] [--repo-root PATH]`
    `[--key-file PATH --key-fp FPR] [--allow-local-url] --out DIR`
    Writes `DIR/verified.json` with keys `mode` (`"candidate"`), `set` (`int`), `db`, `kind`,
    `target`, `guest_target` (`== target`), `server`, `kwin_version`, `kwin_tag`, `pf_version`,
    `status_targets` (deduplicated list of `"REPO@SHA"` for `kwin`, `plasma_fusion`, `recipes`),
    `manifest` (full schema-1 manifest dict). Prints shell-safe `KEY=VALUE` lines (`SET`, `DB`,
    `KIND`, `TARGET`, `GUEST_TARGET`, `KWIN_VERSION`, `KWIN_TAG`, `PF_VERSION`, `STATUS_TARGETS`
    space-separated).
  - `verify-live --server URL [--db DB] [--set R] [--require-rebuild] [--repo-root PATH]`
    `[--key-file PATH --key-fp FPR] [--allow-local-url] --out DIR`
    Default `DB`: `plasma-fusion-full`. Accepts `target` in `{"extra", "testing"}` (rejects
    `"kde-unstable"`). Writes `DIR/verified.json` with `mode` (`"live"`), `guest_target`
    (`"extra"`), and `status_targets` (`["<kwin.repo>@<kwin.commit>"]`). Prints the same
    `KEY=VALUE` lines.
  - `verify-installed --verified FILE --guest-dir DIR [--pacman-log FILE] [--before-pkgs FILE]`
    Reads `provider.txt`, `local-kwin.txt`, `packages.txt`, `xdata.json`, `rebuild-files.txt`,
    `full-profile.txt`, `policy.json`, `qi-packages.txt`, `qt-versions.txt`, `plasma-group.txt`,
    `si-group.txt`, `gate.sh` from `DIR` and the incremental slice collected by
    `full-arch-guest.sh pacman-log-since` via `--pacman-log`. Prints `ok   ...` / `FAIL ...` lines;
    returns `0`, `4` (installed `%XDATA%` `set` disagrees with `verified.json`), or `1`.
  - `check-fedora-commits --kwin-target REPO@SHA --pf-target REPO@SHA --pin PIN --meta META`
    Uses `gh api` to check `VERSION` at `pf` commit and `CMakeLists.txt` `PROJECT_VERSION` at
    `kwin` commit. Exits `0` on match, `1` on mismatch/API failure, `2` on invalid args.
  - `post-status --context CONTEXT --state success|failure [--description TEXT]`
    `[--target-url URL] --target REPO@SHA [--target REPO@SHA ...]`
    Validates inputs, deduplicates targets preserving order, posts via
    `gh api --method POST repos/{repo}/statuses/{sha}`. Exits `0` when all succeed, `1`
    with per-target report if any fails, `2` on invalid args.

- [ ] **Step 1: Write failing unit tests in `tools/tests/release-vm/test-full-lane-tool.py`**

Create `test-full-lane-tool.py` with a disposable GnuPG key fixture (ed25519 repo key + separate
release key + expired/revoked key, served from a local `http.server` or `file://` directory) and
stand-in `gh` script covering:
- `test_verify_candidate_passes_and_writes_verified_json`: valid set 103 (`extra`, `testing`,
  `kde-unstable` -> `beta`), checks `verified.json`, `KEY=VALUE` output, and deduplicated
  `status_targets` (both 3 distinct commits and when `plasma_fusion` == `recipes`).
- `test_verify_candidate_rejects_bad_keys_and_signatures`: wrong key, release key fingerprint
  `F35053398E3C80FE20891B82C10B8492BD7F30C6`, key bundle, secret key, expired key, bad `.sig`,
  textmode `.sig`, missing `.sig`.
- `test_verify_candidate_rejects_binding_and_alias_faults`: non-canonical JSON, duplicate JSON
  keys, missing/extra `RECORD_FIELDS`, wrong `manifest_sha256`, wrong `database_sha256`,
  `<db>.db` validly signed for another set (Review Focus #1), mismatched `inputs`/`run_url`/
  `signed_files_sha256`, `kind != "candidate"`, `signing != "repo"`, `target` mismatch for DB,
  `http://` URL without `--allow-local-url`.
- `test_verify_live_passes_for_extra_and_promoted_testing`: both `target == "extra"` and promoted
  `target == "testing"` pass with `guest_target == "extra"`, `--db` custom section supported,
  `--set R` pinning passes/fails, `--require-rebuild` accepts `kind == "rebuild"` and refuses
  `kind == "candidate"`, `target == "kde-unstable"` refused, bad `.db.sig` or DB-vs-`set.json`
  `%SHA256SUM%`/version mismatch refused.
- `test_verify_installed_passes_with_whole_set_qt_and_debug_exemption`: valid 9-package snapshot
  (including `qt6-multimedia=6.12.1` on `plasma-fusion-quicklook`, plain `qt6-declarative` on
  `plasma-fusion`, `plasma-fusion-debug 0.9.1-1` present from AUR switch, single pacman
  transaction, epochs on `bluedevil`/`print-manager`/`spectacle`, `DB_PACKAGES[pacman]` parsed
  from `gate.sh`).
- `test_verify_installed_exits_4_on_xdata_set_mismatch`: installed `%XDATA%` has `set=104` vs
  verified `103` -> exit 4.
- `test_verify_installed_rejects_package_pin_policy_and_transaction_faults`: wrong `source` or
  `recipes` in `%XDATA%`, stock `kwin` provider or `/var/lib/pacman/local/kwin-6.8.4-1`, leftover
  rebuild hook/script, stray non-debug `plasma-fusion-notifications 0.9.1-1` (Review Focus #4),
  missing Qt pin on a compiled package, wrong Qt version pin, missing `kwin-fusion` `plasma_deps`
  bound, unheld `plasma` group member, wrong epoch conflict, newly installed absent group member
  (`--before-pkgs`), broken `full-profile`, wrong `pacman.conf` priority/Server/SigLevel, two
  split transactions in `pacman.log`, aborted transaction without `transaction completed` (Review
  Focus #4).
- `test_check_fedora_commits_matches_and_rejects_mismatches`: exact `VERSION` and `PROJECT_VERSION`
  match (including `0.9.1~1.gitabc-1.fc44.full` -> `0.9.1` and `6.8.4.1-1.fc44.pf1` -> `6.8.4`),
  mismatched `VERSION`, mismatched `PROJECT_VERSION`, missing/duplicate `PROJECT_VERSION`, `gh`
  failure.
- `test_post_status_payload_dedup_limits_and_partial_failure`: exact `gh api` method/path/fields,
  deduplication preserving order, single `kwin` target, 140-char description limit, exact `set=<R>`
  enforced for `full-profile/arch`, invalid context/state/SHA/URL refused exit 2, failure on second
  of three commits exits 1 and reports succeeded vs failed targets (Review Focus #5).

- [ ] **Step 2: Run tests to verify they fail**

Run: `python3 tools/tests/release-vm/test-full-lane-tool.py`
Expected: FAIL (`full-lane-tool.py` missing).

- [ ] **Step 3: Implement `tools/tests/release-vm/full-lane-tool.py`**

Implement the five subcommands matching the spec's Section 1 rules and the exact contracts of
`arch_repo/promote.py` (`RECORD_FIELDS`, canonical JSON, `no_repeated_keys`, `signed_files_sha256`,
`inputs`), `arch_repo/live.py` (`Verifier` strict `gpgv` status tokens, release key refusal), and
`arch_repo/livegate.py` (`database_entries`, `qt_pins` whole-set validation, R39 plain
`qt6-declarative` allowance). Parse `pacman -Qi` / `-Si` multiline continuation fields and
`DB_PACKAGES[pacman]` cleanly; compare package versions using `vercmp` or Arch-compatible
`vercmp` subprocess. Ensure `chmod +x tools/tests/release-vm/full-lane-tool.py`.

- [ ] **Step 4: Run tests and linters to verify Task 1 passes**

Run:
```bash
python3 tools/tests/release-vm/test-full-lane-tool.py -v
ruff check tools/tests/release-vm/full-lane-tool.py tools/tests/release-vm/test-full-lane-tool.py
```
Expected: all tests OK, `ruff check` 0 warnings.

- [ ] **Step 5: Commit Task 1**

```bash
git add tools/tests/release-vm/full-lane-tool.py tools/tests/release-vm/test-full-lane-tool.py
git commit -S -s -m "feat(release-vm): add full-lane-tool.py for verification and status"
```

---

### Task 2: Shared session library, guest fixes, and Fedora opt-in status posting

**Files:**
- Create: `tools/tests/release-vm/full-common.sh`
- Modify: `tools/tests/release-vm/full-guest.sh:32,127-151`
- Modify: `tools/tests/release-vm/fulltest.sh`
- Modify: `tools/tests/release-vm/test-fulltest.py`

**Interfaces:**
- Consumes: `full-lane-tool.py` (`check-fedora-commits`, `post-status`).
- Produces:
  - `full-common.sh` (sourced with `HERE`, `H`, `name`, `OUT`, `mode`, optional
    `FAIL_OVERLAY_PREFIX` defaulting to `failed-full-run`, optional `LANE_LABEL` defaulting to
    `full profile`, optional `CRASH_SUDO` defaulting to `0`, optional `on_cleanup_status` hook
    function taking `$status`): provides `vm`, `log`, `cleanup_vm`, `insession`, `guest`,
    `session_runs`, `wait_plasma`, `TTY1`, `relogin`, `shot`, `bad`, `want`, `same`, `has`,
    `hasf`, `hasnot`, `phase`, `crashes`, `kwinlog`, `switcher` (accepting
    `org.kde.konsole | org.kde.dolphin | org.kde.kwrite | systemsettings`), `tiler`, `status`.
  - `full-guest.sh`: `gesturelock` checks `/usr/libexec/plasma-fusion/plasma-fusion-config-write`
    then `/usr/lib/plasma-fusion/plasma-fusion-config-write`; `windows`/`close` selects `kwrite`
    if in `PATH`, else `systemsettings`.
  - `fulltest.sh`: preserves exact `fulltest.sh NAME [fresh|switch|update]` CLI; supports opt-in
    `PF_POST_STATUS=1` with `PF_STATUS_KWIN_COMMIT`, `PF_STATUS_PF_COMMIT`, optional
    `PF_STATUS_KWIN_REPO` (default `archledger/kwin`), `PF_STATUS_PF_REPO` (default
    `archledger/plasma-fusion`), and optional `PF_STATUS_URL`.

- [ ] **Step 1: Add failing tests to `tools/tests/release-vm/test-fulltest.py`**

Add tests to `FullLaneTest` (updating `run_lane` to copy `full-common.sh` and `full-lane-tool.py`
and support an optional stand-in `gh` on `PATH`):
- `test_default_run_never_calls_gh`: passing `fresh` without `PF_POST_STATUS` never invokes `gh`.
- `test_post_status_requires_valid_commits_before_vm_starts`: `PF_POST_STATUS=1` with missing,
  short, uppercase, or non-hex `PF_STATUS_KWIN_COMMIT` / `PF_STATUS_PF_COMMIT`, bad repo format,
  or non-`https://` `PF_STATUS_URL` exits `2` with no `results/` created.
- `test_post_status_posts_success_after_version_cross_check`: `PF_POST_STATUS=1` with matching
  stand-in `gh` (`VERSION` = `0.8.0`, `CMakeLists.txt` `PROJECT_VERSION` = `6.8.2`) passes and
  posts `full-profile/fedora` `state=success` to both commits with description `<= 140` chars.
- `test_post_status_version_mismatch_fails_without_posting`: stand-in `gh` returning wrong
  `VERSION` (`0.7.0`) or wrong `PROJECT_VERSION` (`6.8.1`) fails the run, preserves overlay, and
  posts zero commit statuses.
- `test_post_status_pre_arming_failure_posts_nothing`: `FAULT=wait` or `FAULT=half-fork` with
  `PF_POST_STATUS=1` fails, preserves overlay, and posts zero commit statuses.
- `test_post_status_post_arming_failure_posts_failure`: `FAULT=switcher` or `FAULT=crash` with
  `PF_POST_STATUS=1` fails, preserves overlay, and posts `full-profile/fedora` `state=failure` to
  both commits (Review Focus #5).
- `test_post_status_api_error_fails_passing_run`: stand-in `gh` failing on `POST .../statuses`
  causes `fulltest.sh` to exit non-zero (Review Focus #5).
- `test_full_guest_gesturelock_accepts_usr_lib_and_windows_falls_back_to_systemsettings`: direct
  subprocess checks on `full-guest.sh` verifying `/usr/lib/plasma-fusion/plasma-fusion-config-write`
  and `systemsettings` fallback when `kwrite` is absent.

- [ ] **Step 2: Run tests to verify new tests fail**

Run: `python3 tools/tests/release-vm/test-fulltest.py`
Expected: existing 76 tests pass; new tests FAIL.

- [ ] **Step 3: Extract `full-common.sh`, update `full-guest.sh` and `fulltest.sh`**

1. Create `tools/tests/release-vm/full-common.sh` with the shared functions from `fulltest.sh`,
   keeping Fedora's exact log lines and `cleanup_vm` behavior (calling `on_cleanup_status "$status"`
   before exiting; if `status == 0` and `on_cleanup_status` fails, override `status=1`).
2. Update `tools/tests/release-vm/full-guest.sh` `gesturelock` to locate
   `plasma-fusion-config-write` across `PF_CONFIG_WRITE_DIRS` (default
   `/usr/libexec/plasma-fusion:/usr/lib/plasma-fusion`), failing if no executable helper is found
   (never falling back to `kwriteconfig6 --notify`). Update `windows`/`close` to choose
   `konsole dolphin kwrite` when `kwrite` is in `PATH`, else `konsole dolphin systemsettings`.
3. Update `tools/tests/release-vm/fulltest.sh` to source `full-common.sh`, validate `PF_POST_STATUS`
   inputs before `vm start`, run `full-lane-tool.py check-fedora-commits` right after
   `check_full_packages 12-facts.txt` (setting `status_armed=1` on success, failing without arming
   otherwise), and implement `on_cleanup_status` calling `full-lane-tool.py post-status`.

- [ ] **Step 4: Run tests and linters to verify Task 2 passes**

Run:
```bash
python3 tools/tests/release-vm/test-fulltest.py -v
tools/checks/shellcheck.sh
ruff check tools/tests/release-vm/test-fulltest.py
```
Expected: all 76 existing + new tests OK; ShellCheck and ruff clean.

- [ ] **Step 5: Commit Task 2**

```bash
git add tools/tests/release-vm/full-common.sh tools/tests/release-vm/full-guest.sh \
  tools/tests/release-vm/fulltest.sh tools/tests/release-vm/test-fulltest.py
git commit -S -s -m "feat(release-vm): share full-lane helpers and add Fedora status posting"
```

---

### Task 3: Arch guest helper (`full-arch-guest.sh` + `test-full-arch-guest.py`)

**Files:**
- Create: `tools/tests/release-vm/full-arch-guest.sh`
- Create: `tools/tests/release-vm/test-full-arch-guest.py`

**Interfaces:**
- Consumes: guest `pacman`, `pacman-conf`, `sudo -n`, `python3`, `tar`.
- Produces CLI `bash ~/full-arch-guest.sh <cmd>` (executable, `set -euo pipefail`):
  - `configure-repos TARGET [CONF]`: `TARGET` in `{extra, testing, kde-unstable}`, default `CONF`
    `/etc/pacman.conf` (runs via `sudo -n` when writing `/etc/pacman.conf` as non-root; direct
    when writable for offline tests). Preserves every `[options]` block and header comments, copies
    only `[core]`'s `Include`/`Server` lines into `TARGET`'s Arch sections in `bin/repos.sh` order,
    preserves file mode and owner, exits `2` on unknown target or missing `[core]` / mirrors.
  - `switch-repo OLD_SECTION NEW_SECTION NEW_SERVER TARGET [CONF]`: verifies `[OLD_SECTION]` is
    currently the first non-`[options]` repository section, validates `NEW_SECTION`, `NEW_SERVER`,
    and `TARGET`, then atomically rewrites `CONF` with `[options]` blocks preserved,
    `[NEW_SECTION]\nServer = NEW_SERVER\n` first, followed by `TARGET`'s Arch sections with
    `[core]`'s `Include`/`Server` lines, preserving mode and owner. Exits `2` on validation error
    leaving `CONF` untouched.
  - `snapshot SECTION [DB_ROOT]`: collects `provider.txt`, `local-kwin.txt`, `packages.txt`,
    `pkg-names.txt`, `xdata.json` (JSON mapping each of the 9 package names to its `%XDATA%` list
    parsed from `<DB_ROOT>/local/<pkg>-<ver>/desc`), `rebuild-files.txt`, `full-profile.txt`,
    `restore-record.txt` (via `sudo -n` if unreadable), `policy.json` (`repo_list`, `server`,
    `section_siglevel`, `global_siglevel`), `qi-packages.txt`, `qt-versions.txt`,
    `plasma-group.txt`, `si-group.txt`, and `gate.sh`, writing a `.tar` stream to stdout.
  - `pacman-log-lines [LOG]`: prints line count of `/var/log/pacman.log` (`0` if absent).
  - `pacman-log-since N [LOG]`: prints lines after `N` of `/var/log/pacman.log`.
  - `pty-update SCRIPT`: runs `sh SCRIPT update --yes` in a Python `pty`, echoing output verbatim,
    sending `Y\n` only to `:: Proceed with installation? [Y/n]` and `:: Replace ...? [Y/n]`, and
    sending `n\n` + exiting `1` immediately on `Remove plasma-fusion-full` or any `[y/N]` prompt.

- [ ] **Step 1: Write failing unit tests in `tools/tests/release-vm/test-full-arch-guest.py`**

Test every subcommand directly (using temp `pacman.conf`, temp `local/` DB with real `desc`
`%XDATA%` blocks, stand-in `pacman`/`pacman-conf`/`sudo`, and real interactive fake scripts for
`pty-update`):
- `test_configure_repos_order_and_preserves_options_and_mode`: tests `extra`, `testing`,
  `kde-unstable` on a config with two `[options]` sections, commented `[core-testing]`, leading
  whitespace around `[core]`, and extra `Usage`/`SigLevel` in `[core]` that must NOT be copied
  (Review Focus #2); checks mode preserved; refuses unknown target or missing `[core]` without
  modifying file.
- `test_switch_repo_replaces_leading_section_and_target_atomically`: verifies `[old]` first ->
  `[new]` first with exact `Server` and no `SigLevel`, followed by `TARGET`'s Arch repos; refuses
  when `[old]` is missing or not first, or on config-injection newlines in `NEW_SERVER` (Review
  Focus #2).
- `test_snapshot_emits_tar_with_parsed_xdata_and_nine_qi`: populates temp `local/<pkg>-<ver>/desc`
  files with `%XDATA%`, runs `snapshot` with stand-in `pacman`/`pacman-conf`, unpacks tar stream,
  asserts exact `xdata.json`, `policy.json`, `qi-packages.txt`, and all required bundle files.
- `test_pacman_log_lines_and_since`: handles missing file (`0`), existing file, and incremental
  slice after `N`.
- `test_pty_update_confirms_proceed_and_replace_prompts`: fake script outputs chunked
  `:: Replace kwin with ...? [Y/n] ` and `:: Proceed with installation? [Y/n] ` (with ANSI escapes
  and split writes, Review Focus #3), verifies `Y` answers and exit `0`.
- `test_pty_update_aborts_on_remove_prompt_and_handles_no_prompt_exit`: fake script asking
  `:: Remove plasma-fusion-full? [y/N] ` or `:: Remove foo? [y/N] ` receives `n` and `pty-update`
  exits non-zero; fake script printing `there is nothing to do` and exiting `0` completes without
  hanging (Review Focus #3).

- [ ] **Step 2: Run tests to verify they fail**

Run: `python3 tools/tests/release-vm/test-full-arch-guest.py`
Expected: FAIL (`full-arch-guest.sh` missing).

- [ ] **Step 3: Implement `tools/tests/release-vm/full-arch-guest.sh`**

Write `full-arch-guest.sh` (`chmod +x`), implementing `configure-repos`, `switch-repo`, `snapshot`,
`pacman-log-lines`, `pacman-log-since`, and `pty-update` with inline `python3 -I` for safe atomic
file replacement, `desc` `%XDATA%` parsing, JSON emission, and non-blocking `select`+`pty` driving
with a bounded timeout.

- [ ] **Step 4: Run tests and linters to verify Task 3 passes**

Run:
```bash
python3 tools/tests/release-vm/test-full-arch-guest.py -v
tools/checks/shellcheck.sh
ruff check tools/tests/release-vm/test-full-arch-guest.py
```
Expected: all tests OK; ShellCheck and ruff clean.

- [ ] **Step 5: Commit Task 3**

```bash
git add tools/tests/release-vm/full-arch-guest.sh tools/tests/release-vm/test-full-arch-guest.py
git commit -S -s -m "feat(release-vm): add Arch full-lane guest helper and unit tests"
```

---

### Task 4: Arch full-profile VM lane (`fulltest-arch.sh` + `test-fulltest-arch.py`)

**Files:**
- Create: `tools/tests/release-vm/fulltest-arch.sh`
- Create: `tools/tests/release-vm/test-fulltest-arch.py`

**Interfaces:**
- Consumes: `full-common.sh`, `full-guest.sh`, `full-arch-guest.sh`, `full-lane-tool.py`,
  `lane-env.sh`, `crash-count.py`, `vm.sh`, `vm-keys.py`, `packaging/stamp-installer.sh`.
- Produces CLI:
  ```sh
  fulltest-arch.sh NAME [fresh|switch|update|live-check]
    [--db plasma-fusion-full-candidates|plasma-fusion-full-beta]
    [--set R] [--server URL]
    [--from-repo SECTION=URL] [--from-set P]
    [--post-status] [--status-url URL]
    [--aur-channel public|local]
  ```
  Exits `0` on full pass (and status posted when `--post-status`), `1` on lane or status-post
  failure (VM stopped, failed overlay preserved as `failed-arch-full-run-*.qcow2`), `2` on usage
  or pre-flight failure (no VM started, no status posted).

- [ ] **Step 1: Write failing stand-in VM tests in `tools/tests/release-vm/test-fulltest-arch.py`**

Build a disposable temp checkout (with real disposable GnuPG key in
`.github/arch-repo-signing-key.asc` and `docs/RELEASING.md`), local HTTP fixture server serving
signed candidate (`103` `extra`, `104` `testing`, `105` `kde-unstable`) and live (`101` promoted
`testing`, `102` Qt `rebuild`) repositories, stand-in `vm.sh`, `vm-keys.py`, `stamp-installer.sh`,
and stand-in `gh`. Cover:
- Passing modes:
  - `test_fresh_extra_testing_and_kde_unstable`: all three targets pass, configure exact guest
    Arch repos, remove overlay, never call `gh` without `--post-status`.
  - `test_switch_stays_on_extra_for_aur_handles_debug_and_hides_record`: installs AUR stock on
    `extra` with `plasma-fusion-debug` present, switches to target repos before `--full`, hides
    `/var/lib/plasma-fusion` `0700`, verifies AUR hook removed and `status` passes.
  - `test_update_from_promoted_testing_live_and_from_candidate_override`: verifies live promoted
    `testing` set installs on `extra` first, `switch-repo` moves to candidate section + target
    without package/record change, `pty-update` runs cleanly, and `--from-repo SECTION=URL
    --from-set P` works for pre-live testing (`P < R`, refuses `P >= R`).
  - `test_live_check_smoke_and_rebuild_post_status`: without `--post-status` passes on any live
    set; with `--post-status` refuses non-rebuild exit `2` before VM start and posts single `kwin`
    commit `full-profile/arch` `set=<R>` on `kind == "rebuild"`.
- Status-posting and fault-injection tests (each failing run stops VM, preserves failed overlay):
  - `test_post_status_fresh_dedup_and_api_failure`: `--post-status` posts `success` with exact
    `set=<R>` on deduplicated 3 commits; `gh` API error fails the lane (Review Focus #5).
  - `test_pre_flight_and_pre_arming_faults_post_nothing`: bad signature / alias moved (exit `2`,
    no VM start), VM wait failure, `install.sh --full` mirror failure, mid-run set replacement
    (`verify-installed` exit `4`), bad `verify-installed` (`xdata`/2 transactions/provider/hook/
    pin) -> zero commit statuses posted!
  - `test_post_arming_faults_post_failure_and_preserve_overlay`: missing `FULL_ARCH_WARNING`, AUR
    rebuild hint present, unexpected `note:` line, safe-mode login check, navigation idle, switcher
    stuck, tiler missing, `--full-restore` or `uninstall` exiting non-3 or mutating packages,
    `crash-count.py` returning `1` or failing -> preserves overlay and (with `--post-status`)
    posts `full-profile/arch` `state=failure` `description=set=<R>` (Review Focus #5).
  - `test_dry_run_mutation_and_pty_removal_prompt_rejected`: `--dry-run` changing state fails;
    `pty-update` hitting `Remove plasma-fusion-full? [y/N]` fails cleanly before arming.

- [ ] **Step 2: Run tests to verify they fail**

Run: `python3 tools/tests/release-vm/test-fulltest-arch.py`
Expected: FAIL (`fulltest-arch.sh` missing).

- [ ] **Step 3: Implement `tools/tests/release-vm/fulltest-arch.sh`**

Implement `fulltest-arch.sh` (`chmod +x`) following Spec Section 3 verbatim:
- Strict CLI argument parsing and pre-flight validation (`verify-candidate` / `verify-live`,
  `update` starting baseline verification with `P < R`, `stamp-installer.sh --full-arch
  --full-arch-repo`).
- Source `full-common.sh` with `FAIL_OVERLAY_PREFIX=failed-arch-full-run`,
  `LANE_LABEL="Arch full profile"`, `CRASH_SUDO=1`, and `on_cleanup_status` gated strictly on
  `POST_STATUS=1` AND `status_armed=1`.
- Apply KDE bug 524392 workaround (`kde-baloo.service`) and `powerdevilrc` on boot.
- Mode-specific setup & repo timing (`fresh`, `live-check`, `switch`, `update`).
- Target dry-run, install / `pty-update`, `verify-installed` (the ONLY gate setting
  `status_armed=1`), restore-record check, pre-relogin status, relogin, post-relogin status +
  login check + theme, gated features (navigation/switcher/tiler/KWin journal), update check,
  clearly marked C2 seam checking `--full-restore --yes` and `uninstall --yes` exit `3` with
  unchanged full profile, and final `sudo -n` crash check.

- [ ] **Step 4: Run tests and linters to verify Task 4 passes**

Run:
```bash
python3 tools/tests/release-vm/test-fulltest-arch.py -v
tools/checks/shellcheck.sh
ruff check tools/tests/release-vm/test-fulltest-arch.py
```
Expected: all tests OK; ShellCheck and ruff clean.

- [ ] **Step 5: Commit Task 4**

```bash
git add tools/tests/release-vm/fulltest-arch.sh tools/tests/release-vm/test-fulltest-arch.py
git commit -S -s -m "feat(release-vm): add Arch full-profile VM lane and stand-in tests"
```

---

### Task 5: CI registration, Rollout step 5 documentation, and live Arch VM check

**Files:**
- Modify: `.github/workflows/build.yml:200-217`
- Modify: `docs/adr/0001-two-profile-distribution.md`
- Modify: `docs/full-profile.md`
- Modify: `docs/parts/release-tests.md`

**Interfaces:**
- Consumes: Tasks 1–4 scripts and offline test suites.
- Produces: CI coverage for all three new Python test suites and accurate Rollout step 5 docs.

- [ ] **Step 1: Register new test suites in `.github/workflows/build.yml`**

In the `rpm` job's "Release VM tools' unit tests" step (`.github/workflows/build.yml:200-217`),
update the step name and add:
```yaml
          python3 tools/tests/release-vm/test-full-lane-tool.py
          python3 tools/tests/release-vm/test-full-arch-guest.py
          python3 tools/tests/release-vm/test-fulltest-arch.py
```
(No new container packages needed: `gnupg2`, `gnupg2-gpg-agent`, `gnupg2-gpgconf`, `diffutils`,
and `python3` are already installed in that step.)

- [ ] **Step 2: Update Rollout step 5 documentation**

Update all three docs (wrapped at 100 columns, preserving SPDX headers):
1. `docs/adr/0001-two-profile-distribution.md`: add a dated 2026-12-14 amendment/channel note
   documenting Arch's signed full-profile repository (`archledger/plasma-fusion-full-arch`) and
   owner decision 2's fork-update cadence (a fork update ships after both full-profile lanes pass
   and owner approval, without requiring a full Plasma Fusion release; a new Plasma series still
   ships with a Plasma Fusion release), while keeping the original 2026-11-11 decision text
   historically intact.
2. `docs/full-profile.md`: update "The pin" to replace "The pin moves only through a release, never
   in place" with owner decision 2's fork-update rule for both Fedora and Arch; update "Verification
   before anything ships" and the Arch section to describe `fulltest-arch.sh`, `full-lane-tool.py`,
   opt-in `full-profile/arch` / `full-profile/fedora` status posting, and the Stage 2
   `--full-restore` gate before rollout step 8.
3. `docs/parts/release-tests.md`: document `fulltest-arch.sh`, `full-common.sh`,
   `full-arch-guest.sh`, `full-lane-tool.py`, `fulltest.sh` opt-in status posting, offline suites
   (`test-full-lane-tool.py`, `test-full-arch-guest.py`, `test-fulltest-arch.py`), and the Stage 1
   vs C2 restore check seam (plus actual live Arch VM run notes from Step 4).

- [ ] **Step 3: Run full offline verification suite**

Run:
```bash
python3 tools/tests/release-vm/test-crash-count.py
python3 tools/tests/release-vm/test-run-all.py
python3 tools/tests/release-vm/test-vm-cleanup.py
python3 tools/tests/release-vm/test-check-copytext.py
python3 tools/tests/release-vm/test-refresh.py
python3 tools/tests/release-vm/test-sddmtest.py
python3 tools/tests/release-vm/test-splashtest.py
python3 tools/tests/release-vm/test-fulltest.py
python3 tools/tests/release-vm/test-arch-repo-trial.py
python3 tools/tests/release-vm/test-full-lane-tool.py
python3 tools/tests/release-vm/test-full-arch-guest.py
python3 tools/tests/release-vm/test-fulltest-arch.py
tools/checks/shellcheck.sh
ruff check tools/tests/release-vm/
packaging/check-version.sh
```
Expected: every suite passes with 0 failures and 0 lint warnings.

- [ ] **Step 4: Run read-only live Arch VM qualification on disposable overlay**

Run WITHOUT `--post-status` (so GitHub is untouched, `base.qcow2` stays read-only):
```bash
tools/tests/release-vm/fulltest-arch.sh arch fresh
```
Verify: real `pacman 7.1` Landlock/seccomp sandbox + `DownloadUser = alpm` in `arch_full_check`,
real `install.sh --full`, real KWin fork session, capabilities, gated features, `update`, Stage 1
exit-3 refusal, and zero crashes on set `103` (or record exact `[extra]` KF 6.33 outcome if
upstream `[extra]` blocks set `103`, without dispatching any unapproved build). Confirm `base.qcow2`
unchanged and any failed overlay cleaned or inspected cleanly.

- [ ] **Step 5: Commit Task 5**

```bash
git add .github/workflows/build.yml docs/adr/0001-two-profile-distribution.md \
  docs/full-profile.md docs/parts/release-tests.md
git commit -S -s -m "docs(release-tests): wire Plan D tests in CI and update rollout step 5 docs"
```
