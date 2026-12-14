<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# The full profile's Arch test lane and status posting (Plan D)

Parent design: [Arch full profile](2026-12-10-arch-full-profile-design.md), section D and rollout
step 5. Interface from the repository plan: [Plan D uses](../plans/2026-12-10-arch-repository.md)
("**Plan D (lanes) uses:**"). Prerequisite completed: [Arch full installer stage
1](2026-12-14-arch-full-installer-design.md) (`3816a638`). Where this document is silent, those
three decide.

## Intent

The Arch full-profile repository (`archledger/plasma-fusion-full-arch`, `main` `ff45a8b`) and
stage 1 of the Arch installer (`install.sh --full`, `update`, `plasma-fusion status`, login check)
are both merged. No live Arch set has been published and the hourly `watch.yml` remains paused
because the qualification lanes that verify candidates and write GitHub commit statuses do not
exist yet.

Promotion in `archledger/plasma-fusion-full-arch` (`arch_repo/promote.py`, `arch_repo/decide.py`)
checks commit statuses directly on GitHub:
- `full-profile/arch` with exact description `set=<R>` on each new source commit (and always on
  the fork commit, including when verifying a live Qt rebuild under
  `record-refreshed-by-qt-rebuild`);
- `full-profile/fedora` on each new fork or Plasma Fusion commit (and on the fork commit for a
  fork update). Fedora's `fulltest.sh` runs the VM checks today but does not post this status.

Plan D delivers the on-demand Arch full-profile VM lane, cryptographic verification of candidate
and live repository metadata against installed package metadata, opt-in commit-status posting for
both Arch and Fedora, offline stand-in tests wired into CI, and the rollout step 5 documentation
updates.

## Decided with the owner (2026-12-14)

- **Scope (Option A):** Build the on-demand Arch full-profile VM lane (`fresh`, `switch`,
  `update`, `live-check`), signed `artifact-<R>.json` binding verification, opt-in GitHub commit
  status posting for both `full-profile/arch` (`set=<R>`) and `full-profile/fedora`, offline
  stand-in tests, and rollout step 5 documentation updates
  (`docs/adr/0001-two-profile-distribution.md`, `docs/full-profile.md`,
  `docs/parts/release-tests.md`).
- **No unattended timer yet:** A `systemd --user` polling timer on archhost is deferred until the
  on-demand lane is proven against a real candidate.
- **Staging with Plan C stage 2 (`--full-restore` on Arch):** Stage 1 (`3816a638`) refuses
  `--full-restore` and `uninstall` on a full Arch machine with exit 3 and changes nothing. Plan D
  tests that refusal explicitly and leaves a clean phase boundary for stage 2 (C2) to replace with
  the real restore and stock-fallback checks before the first public Arch release (rollout step 8).

## Calls made in this design (for the owner to check)

- **Dedicated `fulltest-arch.sh` + shared `full-common.sh` + Python helper `full-lane-tool.py`**
  rather than branching inside `fulltest.sh` (Approach B below). Fedora's existing CLI and 76
  stand-in tests stay intact while session and feature checks stay in one shared file.
- **Commit-status posting is strictly opt-in** (`--post-status` on `fulltest-arch.sh`;
  `PF_POST_STATUS=1` or `--post-status` on `fulltest.sh`). Default local runs never mutate GitHub.
- **No status (neither `success` nor `failure`) is posted until the target set is verified
  installed.** Because `promote.py` reads only the newest status per `(repo, commit, context)`,
  a local QEMU boot failure, Arch mirror timeout, mid-run candidates database replacement (which
  clobbers assets while `install.sh` is running), or tampered unsigned `set.json` in `live-check`
  must never write a false `failure` onto a commit. On Arch, failure posting is armed only after
  `verify-installed` positively confirms all nine installed packages' signed `%XDATA%` match
  set `<R>` and its expected source commits; earlier failures still exit non-zero and preserve the
  failed overlay (and absence of `success` blocks promotion). On Fedora, failure posting is armed
  only after `check_full_packages` succeeds AND the GitHub commit upstream-version cross-check
  confirms the explicit commits match the installed RPMs.
- **Fedora status posting requires explicit commit SHAs and cross-checks them.** Fedora RPMs from
  Copr do not carry git commit hashes in their headers, and candidate builds run before tags exist.
  Fedora status posting therefore requires explicit 40-hex commits (`PF_STATUS_KWIN_COMMIT`,
  `PF_STATUS_PF_COMMIT`, optional repo overrides defaulting to `archledger/kwin` and
  `archledger/plasma-fusion`). Right after `check_full_packages`, the tool cross-checks each commit
  on GitHub (`VERSION` at `pf_commit`, `CMakeLists.txt` `PROJECT_VERSION` at `kwin_commit`) against
  the upstream versions actually installed in the VM before arming status posting.
- **Live sets accept `target` in `{"extra", "testing"}` and always test on `[extra]`.**
  `arch_repo/promote.py` preserves a build-ahead candidate's `"testing"` target in live's `set.json`
  (`livegate.py` rejects only `"kde-unstable"`). `verify-live` therefore accepts `target` in
  `{"extra", "testing"}` while `fulltest-arch.sh` always configures guest Arch repositories as
  `extra` when installing a live set. `live-check` can smoke-test any published live set without
  `--post-status`, and requires `kind == "rebuild"` when `--post-status` is set (matching
  `decide.py`'s `record-refreshed-by-qt-rebuild` rule, R15).
- **Arch `update` mode defaults to starting from live, with an override for pre-live testing.**
  Without `--from-repo`, `update` starts from verified live `[plasma-fusion-full]` (optional
  `--from-set P` pins the expected live set number). Explicit `--from-repo SECTION=URL` (with
  optional `--from-set P`) verifies candidate layout when `SECTION` is
  `plasma-fusion-full-candidates` or `plasma-fusion-full-beta` and live layout (`set.json` +
  `<SECTION>.db[.sig]`) otherwise, requiring `P < R`.
- **Guest Arch repositories switch only when entering target testing.** In `switch`, the guest
  stays on `extra` while installing stock AUR Plasma Fusion (`lane-env.sh`) and switches to `<R>`'s
  `manifest.target` right before target `--full`. In `update`, the guest uses the starting set's
  Arch repositories (`extra` for live layout; `<P>`'s `manifest.target` for candidate layout) while
  installing `<P>`, then atomically switches both the leading full-profile section and the Arch
  repositories to `<R>`'s `manifest.target` at the transition into target testing.
- **Exempt `plasma-fusion-debug` during `verify-installed`.** Arch's default `/etc/makepkg.conf`
  builds and installs `plasma-fusion-debug` during AUR installs (`switch` mode), and the full
  repository publishes no debug packages (`scripts/install.sh:1388-1391`). Keeping Stage 1's
  `scripts/install.sh` untouched, `verify-installed` exempts only `plasma-fusion-debug` from the
  "no other `plasma-fusion*` package at a different `pkgrel`" invariant; every other
  `plasma-fusion*` package must match set `<R>`.
- **Keep key-override flags internal to `full-lane-tool.py`.** Stage 1's
  `packaging/stamp-installer.sh` and `scripts/install.sh` embed the live repository key literally
  without key-stamping options (deferred until the owner decides whether candidates get a separate
  key). `fulltest-arch.sh` always verifies against `.github/arch-repo-signing-key.asc` and
  `docs/RELEASING.md` without adding key-stamping to Stage 1 files; `full-lane-tool.py` keeps
  `--key-file`/`--key-fp` for offline unit tests and future split-key adoption.
- **Guest PTY driver for `install.sh update` on Arch.** By design (`scripts/install.sh`), Arch's
  `install.sh update` never passes `--noconfirm` to `pacman -Syu` so pacman's conflict question
  (`Remove plasma-fusion-full? [y/N]`) stays the user's to answer; without a terminal, pacman
  reads EOF as "no" and aborts upgrades. In `update` mode, the guest runs `install.sh update --yes`
  under a PTY helper that confirms `:: Proceed with installation? [Y/n]` (and any expected
  `:: Replace ...? [Y/n]`) and immediately answers `n` and fails the run on any
  `Remove plasma-fusion-full` or unexpected removal prompt.
- **Third switcher test window on Arch.** `prov-arch.sh` installs `plasma-meta konsole dolphin`
  (no `kwrite`), whereas Fedora's `@kde-desktop-environment` includes `kwrite`. `full-guest.sh`
  uses `kwrite` when installed and otherwise `systemsettings` (present in `plasma-meta` and
  `@kde-desktop-environment`), so the lane runs on existing provisioned Arch bases without
  reprovisioning while Fedora's behavior and `test-fulltest.py` remain unchanged.
- **Keep `arch-repo-trial.sh` intact.** It stays as the standalone low-level pacman and
  throwaway-key trial tool with its 39 existing tests.

## Goals

1. **Pre-flight cryptographic verification.** Before booting a VM:
   - for a candidate (`plasma-fusion-full-candidates` or `plasma-fusion-full-beta` at
     `https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates`), read
     `current-<db>.json` (or explicit `--set <R>`), verify `.github/arch-repo-signing-key.asc`
     against `docs/RELEASING.md`, verify `artifact-<R>.json.sig` with `gpgv`, enforce canonical
     JSON and exact `RECORD_FIELDS`, verify `manifest_sha256` against `set-<R>.json`,
     `database_sha256` against `set-<R>.db`, `inputs`/`run_url`/`signed_files_sha256` against
     `set-<R>.json`, and confirm `<db>.db` equals `set-<R>.db` and `<db>.db.sig` matches
     `signed_files_sha256` and passes `gpgv`;
   - for a live set (`live-check` or `update`'s live baseline), read `set.json`, `<db>.db` and
     `<db>.db.sig` (default `plasma-fusion-full` from `releases/latest/download`), verify
     `.db.sig` with `gpgv`, accept `target` in `{"extra", "testing"}` (rejecting `"kde-unstable"`),
     and confirm `set.json` matches the signed database's entries and `%SHA256SUM%`.
2. **Arch full-profile VM lane (`fulltest-arch.sh`).** Exercise the real stamped installer
   (`packaging/stamp-installer.sh --full-arch --full-arch-repo SECTION=URL`) across four modes:
   `fresh`, `switch`, `update`, and `live-check`. Configure guest Arch repositories in
   `bin/repos.sh` order at the right phase for each mode. Verify:
   - dry run changes nothing and prints the expected plan (including `FULL_ARCH_WARNING`);
   - single pacman transaction installs or updates all nine packages;
   - `pacman -Qq kwin` is `kwin-fusion`, no `/var/lib/pacman/local/kwin-[0-9]*`, all nine versions
     match the verified manifest, no other `plasma-fusion*` package (except `plasma-fusion-debug`)
     is at a different `pkgrel`, and every package's `/var/lib/pacman/local/<pkg>-<ver>/desc`
     `%XDATA%` carries the exact expected `set=<R>`, `source=<repo>@<commit>`, and
     `recipes=<commit>`;
   - no AUR rebuild hook or script remains;
   - `/etc/pacman.conf` places the stamped section first with the exact `Server`, no section
     `SigLevel`, and default global `SigLevel`;
   - `/usr/share/plasma-fusion/full-profile` holds the exact `kwin=` and `tag=`, and the installer
     restore record `/var/lib/plasma-fusion/full-restore.txt` holds `system=arch`, stock `kwin=`,
     backup path, and `complete=1`;
   - whole-set Qt exact pins across all nine packages (matching `arch_repo/livegate.py:qt_pins`,
     allowing plain unversioned `qt6-declarative` on `plasma-fusion` per R39), all
     `pins.plasma_deps` bounds on `kwin-fusion`, and `plasma-fusion-full`'s bounds and conflicts
     across Arch's whole `plasma` group (with epochs) matching `pins.bounds` and the installed
     login check, with no newly installed absent group member;
   - pre-relogin and post-relogin `plasma-fusion status` (full profile, pin, tag,
     `FULL_ARCH_WARNING`, three fork capabilities, no unexpected notes, AUR rebuild hint absent,
     login check `switched off: nothing`, look-and-feel Plasma Fusion);
   - gated features on the fork (navigation follows gesture lock and is not idle; Alt+Tab switcher
     changes active window among three test windows; tiler starts and ends a session; zero KWin
     script errors);
   - `install.sh update` dry run and run;
   - until C2 lands: `--full-restore --yes` and `uninstall --yes` both exit 3, print the refusal,
     and leave the installed full profile unchanged;
   - zero crashes from boot (`sudo -n python3 - < crash-count.py`).
3. **Opt-in commit-status posting for both Arch and Fedora.** Post exact `full-profile/arch`
   (`description="set=<R>"`) and `full-profile/fedora` statuses matching `promote.py` and
   `decide.py`'s contract, strictly when `--post-status` is requested and only after installation
   and metadata verification succeed.
4. **Offline stand-in tests in CI.** Comprehensive unit tests for metadata verification, installed
   package/`%XDATA%`/transaction/pin verification, commit-status posting, `fulltest-arch.sh` across
   all modes and fault classes, and `fulltest.sh`'s new status-posting path, wired into
   `.github/workflows/build.yml`.
5. **Rollout step 5 documentation.** Update `docs/adr/0001-two-profile-distribution.md`,
   `docs/full-profile.md`, and `docs/parts/release-tests.md`.

## Non-goals

- An unattended `systemd --user` polling timer or queue runner on archhost (deferred).
- `install.sh --full-restore` on Arch (Plan C stage 2, next after Plan D).
- Enabling `watch.yml`, dispatching new hosted candidate builds, or running the first
  `promote_set` in `archledger/plasma-fusion-full-arch` (separate owner approvals).
- Modifying `archledger/plasma-fusion-full-arch` (`promote.py`, `decide.py`, etc.).
- Adding Arch signing-key stamping to `scripts/install.sh` / `packaging/stamp-installer.sh`
  (deferred until a dedicated candidates signing key is adopted).
- Replacing `arch-repo-trial.sh`.

## Anti-goals (a failure even if it works)

- Reporting `full-profile/arch` `success` (or `failure`) for `set=<R>` without positively verifying
  BOTH signed repository metadata (`artifact-<R>.json` for candidates; signed `.db` for live) AND
  all nine installed packages' `%XDATA%` in the guest.
- Reporting `set=<R>` when the candidates database alias moved to another set before or during the
  VM run.
- Posting `failure` on a commit because of host pre-flight errors, bad arguments, VM startup
  failures, mirror timeouts, mid-run database replacement, or an unverified `set.json`.
- Installing via `PLASMA_FUSION_DEV_*` overrides instead of a stamped installer.
- Writing to GitHub without explicit `--post-status` / `PF_POST_STATUS=1`.
- Breaking Fedora's `fulltest.sh` CLI or any of its 76 existing stand-in tests.
- Modifying the host system, `base.qcow2`, or live repositories.

## Constraints

- **Shell & Python standards (`AGENTS.md`):** New bash scripts use `set -euo pipefail`, SPDX
  `GPL-2.0-or-later`, pass `tools/checks/shellcheck.sh`, and wrap at 100 columns. Python uses
  standard library only, SPDX `GPL-2.0-or-later`, and passes `ruff check`. Documentation uses
  SPDX `CC-BY-SA-4.0` and wraps at 100 columns.
- **No AI attribution** in any file, commit, PR, status description, or doc; commits are
  GPG-signed with the single DCO trailer.
- **Arch guest path differences (verified on `main` `3816a638`):**
  - `plasma-fusion-config-write` installs under `/usr/lib/plasma-fusion/` on Arch
    (`packaging/arch/PKGBUILD:77`) versus `/usr/libexec/plasma-fusion/` on Fedora. `full-guest.sh
    gesturelock` must locate the packaged helper in either `/usr/libexec/plasma-fusion/` or
    `/usr/lib/plasma-fusion/` and fail if neither exists (never falling back to
    `kwriteconfig6 --notify`).
  - `crash-count.py` runs under `sudo -n` on Arch (`arch-repo-trial.sh:265`) so `coredumpctl`
    sees system-wide coredumps, not only user-journal records.
  - KDE bug 524392 (`kde-baloo.service`): apply `vmtest.sh`'s user-unit workaround on the Arch
    overlay before creating files in `~` (`not-found` skipped, `loaded` configured, anything else
    fails).
- **Signature verification fails closed:** `gpgv` verifies detached signatures against a private
  temporary keyring containing only the single pinned primary public key (refusing `BADSIG`,
  `ERRSIG`, `EXPSIG`, `EXPKEYSIG`, `REVKEYSIG`, `KEYEXPIRED`, `KEYREVOKED`, `NO_PUBKEY`,
  `SIGEXPIRED`, bundles, secret keys, expired/revoked keys, or the owner's release key
  `F35053398E3C80FE20891B82C10B8492BD7F30C6`), mirroring `arch_repo/live.py:Verifier` and
  `tools/tests/packages/arch-repo-key.sh`.
- **GitHub status API limits:** `POST repos/{repo}/statuses/{commit}` caps `description`
  at 140 characters and requires `state` in `{success, failure}`. `promote.py` reads
  `GET repos/{repo}/commits/{commit}/statuses?per_page=100` newest first and requires exact
  `description == "set=<R>"` for `full-profile/arch`.
- **Real Arch host validation carry-over:** Running `fulltest-arch.sh` on a real Arch VM overlay
  exercises Plan C stage 1's `arch_full_check` under real `pacman 7.1` Landlock/seccomp sandbox
  with `DownloadUser = alpm` in `/etc/pacman.conf`.

## Approaches

- **Approach A: Branch inside `fulltest.sh`.** Add Arch branches throughout the existing 646-line
  Fedora/DNF script. Rejected: DNF/RPM/Copr and pacman/Arch-repo have completely different
  package, metadata, signing, transaction, and restore models; interleaving them doubles script
  complexity and risks breaking Fedora's 76 tests.
- **Approach B (chosen): Dedicated `fulltest-arch.sh` + shared `full-common.sh` + focused Python
  helper `full-lane-tool.py`.**
  - `full-common.sh` holds the truly shared VM session and feature helpers (`insession`,
    `session_runs`, `wait_plasma`, `relogin`, `shot`, `kwinlog`, `switcher`, `tiler`, `status`,
    `want`/`same`/`has`/`hasf`/`hasnot`/`phase`, `cleanup_vm`), sourced by both `fulltest.sh` and
    `fulltest-arch.sh`.
  - `full-guest.sh` stays the session-agnostic KWin/Plasma guest probe (gaining `/usr/lib` lookup
    for `plasma-fusion-config-write` and `systemsettings` fallback when `kwrite` is absent).
  - `full-arch-guest.sh` holds Arch-specific guest operations (configuring Arch target repos in
    `bin/repos.sh` order, switching leading full-profile section + Arch repos atomically,
    collecting pacman facts + whole-set `pacman -Qi` + local `desc` `%XDATA%` + group/pin snapshots
    + `pacman.log` slices, and running `install.sh update` under a safe PTY).
  - `full-lane-tool.py` (stdlib Python 3) handles structured verification and GitHub API calls:
    pre-flight candidate and live verification (`gpgv` + canonical `artifact-<R>.json` + DB check),
    post-install Arch set/`%XDATA%`/transaction/whole-set pin verification, Fedora commit-version
    cross-check, and opt-in commit-status posting for both Arch and Fedora.
  - `fulltest.sh` keeps its exact Fedora CLI and tests, adding only opt-in status posting through
    `full-lane-tool.py`.
- **Approach C: Rewrite both Fedora and Arch lanes in Python.** Rejected: unnecessary churn to a
  working, heavily tested Fedora harness.

## Design

### 1. Metadata, installed-set, and status helper (`tools/tests/release-vm/full-lane-tool.py`)

One stdlib Python CLI with five subcommands, returning exit 0 on success, 1 on verification or
posting failure, and 2 on invalid arguments or pre-flight refusal:

1. `verify-candidate --server URL --db DB [--set R] [--key-file PATH --key-fp FPR] --out DIR`:
   - `DB` is `plasma-fusion-full-candidates` or `plasma-fusion-full-beta`.
   - `URL` must be `https://...` (or `file://...` / `http://127.0.0.1:...` only when
     `--allow-local-url` is passed for offline tests).
   - Resolves key: by default reads `.github/arch-repo-signing-key.asc` and checks its primary
     fingerprint against `docs/RELEASING.md` (`Arch repository key:`), refusing the owner's
     release key (`F35053398E3C80FE20891B82C10B8492BD7F30C6`), bundles, secret keys, or revoked /
     expired keys. Explicit `--key-file` + `--key-fp` (both required together) is supported for
     offline tests and future split-key adoption without silent fallback.
   - If `--set` is omitted, fetches `current-<db>.json` and reads its integer `set` (>100).
   - Fetches `set-<R>.json`, `set-<R>.db`, `artifact-<R>.json`, `artifact-<R>.json.sig`,
     `<db>.db`, and `<db>.db.sig` into `DIR`.
   - Verifies `artifact-<R>.json.sig` over `artifact-<R>.json` with `gpgv` against a temporary
     dearmored keyring containing only the pinned key (strict status-fd check: single `NEWSIG`,
     single `GOODSIG`, single binary `VALIDSIG` matching exact primary fingerprint, zero refused
     status tokens).
   - Validates `artifact-<R>.json` identically to `arch_repo/promote.py:record_of` and
     `check_binding`: no duplicate keys, exact `RECORD_FIELDS`, canonical JSON formatting, positive
     integer `set`/`run_id`/`run_attempt`/`artifact_id`, regex-checked `repository` (default
     `archledger/plasma-fusion-full-arch`, overridable with `--repo` for tests), `head_sha`, and
     hashes.
   - Validates `set-<R>.json`: `schema == 1`, `set == R`, `signing == "repo"`,
     `kind == "candidate"`, `target` matches `DB` (`extra`/`testing` -> `candidates`,
     `kde-unstable` -> `beta`), `sha256(set-<R>.json) == record["manifest_sha256"]`,
     `sha256(set-<R>.db) == record["database_sha256"]`, `run_url` matches `record["run_id"]`,
     `inputs` agrees with `manifest` (`kind`, `target`, `signing`, `sources`, non-empty `pf_tag`,
     empty/absent `live_set`), and `signed_files_sha256` keys equal exactly
     `{<db>.db.sig, <db>.files, <db>.files.sig}` plus `{<pkg.file>.sig}` for all nine packages.
   - Confirms `sha256(<db>.db) == record["database_sha256"]`,
     `sha256(<db>.db.sig) == record["signed_files_sha256"][f"{db}.db.sig"]`, and `gpgv` passes on
     `<db>.db.sig` over `<db>.db`. (If another set replaced the candidates alias, fails closed
     before any VM boots.)
   - Writes `DIR/verified.json` (normalized manifest, `set`, `db`, `kind`, `target`, `guest_target`
     equal to `target`, `server`, `kwin_version`, `kwin_tag`, `pf_version`, and deduplicated status
     targets) and prints shell-safe `KEY=VALUE` lines for `fulltest-arch.sh`.

2. `verify-live --server URL [--db DB] [--set R] [--require-rebuild]`
   `[--key-file PATH --key-fp FPR] --out DIR`:
   - Used for `live-check` and `update` mode's live-layout starting baseline.
   - Default `URL`:
     `https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`; default `DB`:
     `plasma-fusion-full`.
   - Fetches `set.json`, `<db>.db`, and `<db>.db.sig`.
   - Verifies `<db>.db.sig` over `<db>.db` with `gpgv` using the same strict single-key keyring.
   - Parses the signed tar database (`%FILENAME%`, `%NAME%`, `%VERSION%`, `%SHA256SUM%`), matching
     `arch_repo/livegate.py:database_entries`.
   - Validates `set.json`: `schema == 1`, `signing == "repo"`, `target in {"extra", "testing"}`
     (rejecting `"kde-unstable"`, matching `livegate.py`), `set > 100` (and `set == R` if `--set`
     is passed), `kind == "rebuild"` when `--require-rebuild` is passed, and its nine packages
     match the signed database's entries one-for-one (names, versions, filenames, `%SHA256SUM%`).
   - Writes `DIR/verified.json` with `db = DB`, `guest_target = "extra"` (live always runs against
     `[extra]`), and status target limited to live's `kwin` commit. `set.json`'s `sources` and
     `set` are cryptographically bound to signed package bytes when `verify-installed` checks all
     nine installed packages' `%XDATA%` (R41), before any status posting is armed.

3. `verify-installed --verified DIR/verified.json --guest-dir DIR`
   `[--pacman-log FILE] [--before-pkgs FILE]`:
   - Reads the guest facts bundle collected by `full-arch-guest.sh`:
     - `provider.txt` (`pacman -Qq kwin` must be `kwin-fusion`), `local-kwin.txt` (no
       `/var/lib/pacman/local/kwin-[0-9]*` dir);
     - `packages.txt` (`pacman -Q` snapshot: all nine packages match `verified.json` exact
       versions; no other `plasma-fusion*` package except `plasma-fusion-debug` at a different
       `pkgrel`);
     - `xdata.json` (parsed `%XDATA%` lines from `/var/lib/pacman/local/<name>-<ver>/desc` for all
       nine packages: every package has `set=<R>` and `recipes=<recipes.commit>`; `kwin-fusion` has
       `source=<kwin.repo>@<kwin.commit>`; the seven `plasma-fusion*` packages have
       `source=<pf.repo>@<pf.commit>`; `plasma-fusion-full` has
       `source=<recipes.repo>@<recipes.commit>`);
     - `rebuild-files.txt` (must be empty: no AUR hook or script);
     - `full-profile.txt` (`/usr/share/plasma-fusion/full-profile`: single `kwin=<kwin ver>` and
       single `tag=<kwin.tag>`);
     - `policy.json` (`pacman-conf --repo-list` starts with `<db>`, `Server` equals `<server>`,
       section `SigLevel` is empty, global `SigLevel` is Arch's default four lines);
     - `qi-packages.txt` (`pacman -Qi` for all nine set packages), `qt-versions.txt`,
       `plasma-group.txt`, `si-group.txt`, `gate.sh`:
       - whole-set exact Qt pins across all nine packages matching `arch_repo/livegate.py:qt_pins`:
         every versioned dependency on a module in `pins.qt_modules` must equal
         `MODULE=<built_against[MODULE]>` (matching the installed Qt module's upstream version),
         plain unversioned `qt6-declarative` on `arch=(any)` `plasma-fusion` is allowed (R39), and
         every module in `pins.qt_modules` is pinned by at least one package in the set;
       - `kwin-fusion` bounds every package in `pins.plasma_deps` with `>= <epoch><bounds[0]>` and
         `< <epoch><bounds[1]>`;
       - `plasma-fusion-full` holds every non-`kwin` member of Arch's `plasma` group in
         `pins.bounds` (with each member's sync-database epoch): both `>=` and `<` in `Depends On`
         for watched/held-depends members, and `>= <epoch><bounds[1]>` in `Conflicts With` for the
         rest; when `--before-pkgs` is given, no previously absent `plasma` group member was newly
         installed;
     - `pacman.log` slice (`--pacman-log FILE`, collected incrementally by
       `full-arch-guest.sh pacman-log-since`): parses `[ALPM] transaction started` ..
       `[ALPM] transaction completed` blocks added since before the install/update and requires
       that exactly one transaction installed or upgraded all nine packages.
   - Emits a structured pass/fail report (`ok` / `FAIL`) and distinguishes a **set mismatch**
     (installed `%XDATA%` `set=<other>` != `<R>`, exit 4) from other verification failures
     (exit 1). Only exit 0 arms commit-status posting in `fulltest-arch.sh`.

4. `check-fedora-commits --kwin-target REPO@SHA --pf-target REPO@SHA --pin PIN --meta META`:
   - Queries GitHub via `gh api` for `VERSION` at the `plasma-fusion` commit and `CMakeLists.txt`
     at the `kwin` commit.
   - Refuses (exit 1) if `VERSION` does not match `META`'s upstream version (before `-` or `~`) or
     if `PROJECT_VERSION` does not match `PIN`'s upstream version (exact or `X.Y.Z` prefix for
     `X.Y.Z.1`, matching `build-fork-rpm.sh`).
   - Used by `fulltest.sh` right after `check_full_packages` to arm Fedora status posting.

5. `post-status --context CONTEXT --state success|failure [--description TEXT]`
   `[--target-url URL] --target REPO@SHA [--target REPO@SHA ...]`:
   - Validates `CONTEXT` in `{"full-profile/arch", "full-profile/fedora"}`, `STATE` in
     `{"success", "failure"}`, every `REPO@SHA` (`^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+@[0-9a-f]{40}$`),
     description length `<= 140` (and exact `^set=[1-9][0-9]*$` when context is
     `full-profile/arch`), and optional `https://` `target_url`.
   - Deduplicates `(repo, sha)` preserving order.
   - Posts each status with `gh api --method POST repos/{repo}/statuses/{sha}` passing
     `state`, `context`, optional `description`, and optional `target_url`. Any `gh` error fails
     nonzero and reports which targets succeeded and which failed.

### 2. Shared session helpers (`full-common.sh`) and guest scripts

- **`full-common.sh`:** Extracted from `fulltest.sh` without changing Fedora's behavior or log
  lines: `vm`, `log`, `cleanup_vm` (parameterized with failure-overlay prefix), `insession`,
  `session_runs`, `wait_plasma`, `relogin`, `shot`, `want`, `same`, `has`, `hasf`, `hasnot`,
  `phase`, `kwinlog`, `switcher`, `tiler`, `status`, `crashes` (accepting optional `sudo -n` flag
  for Arch).
  - `switcher` accepts `org.kde.konsole | org.kde.dolphin | org.kde.kwrite | systemsettings` as
    valid test window classes.
- **`full-guest.sh`:** Keeps all existing commands (`facts`, `kwinlog`, `navigation`, `active`,
  `windows`, `close`, `gesturelock`, `tile`), with two backwards-compatible Arch fixes:
  - `gesturelock` looks for `plasma-fusion-config-write` at
    `/usr/libexec/plasma-fusion/plasma-fusion-config-write` then
    `/usr/lib/plasma-fusion/plasma-fusion-config-write` (failing if neither executable exists).
  - `windows` / `close` picks `konsole dolphin kwrite` when `kwrite` is in `PATH`, else
    `konsole dolphin systemsettings`.
- **`full-arch-guest.sh`:** Copied into the Arch VM alongside `full-guest.sh`:
  - `configure-repos TARGET`: rewrites `/etc/pacman.conf` in place with `[options]` preserved and
    Arch repositories in `bin/repos.sh`'s exact order (`extra`: `core extra`; `testing`:
    `core-testing core extra-testing extra`; `kde-unstable`: `kde-unstable core-testing core
    extra-testing extra`), taking `Include`/`Server` lines from `[core]` and keeping file mode and
    ownership. Exits 2 on missing `[core]` or unknown target.
  - `switch-repo OLD_SECTION NEW_SECTION NEW_SERVER TARGET`: used in `update` mode to atomically
    rewrite `/etc/pacman.conf` with `[options]` preserved, `[NEW_SECTION]` + `Server = NEW_SERVER`
    (no `SigLevel`) placed FIRST, and `TARGET`'s Arch repositories in `bin/repos.sh` order taking
    mirrors from `[core]`, without touching any package or restore record. Refuses if
    `[OLD_SECTION]` is not currently the first section.
  - `snapshot`: collects `provider.txt`, `local-kwin.txt`, `packages.txt`, `pkg-names.txt`,
    `xdata.json` (reading `/var/lib/pacman/local/<pkg>-<ver>/desc` for all nine packages),
    `rebuild-files.txt`, `full-profile.txt`, `restore-record.txt` (via `sudo -n`), `policy.json`,
    `qi-packages.txt` (`pacman -Qi` for all nine packages), `qt-versions.txt`, `plasma-group.txt`,
    `si-group.txt`, and `gate.sh`, emitted as a tar archive on stdout for the host to unpack.
  - `pacman-log-lines` / `pacman-log-since N`: captures exact `/var/log/pacman.log` slices around
    the install or update transaction.
  - `pty-update SCRIPT`: runs `sh SCRIPT update --yes` inside a Python `pty` in the user's session
    environment; echoes all output verbatim; responds `Y\n` only to
    `:: Proceed with installation? [Y/n]` and `:: Replace ...? [Y/n]`; immediately sends `n\n` and
    exits nonzero if `Remove plasma-fusion-full` or any other `[y/N]` prompt appears.

### 3. Arch full-profile lane (`tools/tests/release-vm/fulltest-arch.sh`)

CLI:

```sh
fulltest-arch.sh NAME [fresh|switch|update|live-check] [OPTIONS]
```

Options:
- `--db plasma-fusion-full-candidates|plasma-fusion-full-beta` (default
  `plasma-fusion-full-candidates`; fixed to `plasma-fusion-full` in `live-check`)
- `--set R` (optional explicit set number; default reads `current-<db>.json` or live `set.json`)
- `--server URL` (default `.../releases/download/candidates`, or `.../releases/latest/download` for
  `live-check`)
- `--from-repo SECTION=URL` and `--from-set P` (`update` mode only; without `--from-repo`, starts
  from live `[plasma-fusion-full]`, and `--from-set P` alone pins the expected live set number)
- `--post-status` (opt-in GitHub commit-status posting; default off)
- `--status-url URL` (optional `https://` `target_url` attached to posted commit statuses)
- `--aur-channel public|local` (`switch` mode only; default `public` using `lane-env.sh`
  `PF_PUBLIC=1`, or `local` for served `channels.sh` AUR source)

Results directory: `$PF_VM_HOME/results/NAME-arch-full[-MODE]/`.

Lifecycle and status-posting phases:
- **Pre-flight (before `vm start`):** validate CLI flags, `--post-status` prerequisites (`gh`
  available when posting), run `full-lane-tool.py verify-candidate` (or `verify-live`, passing
  `--require-rebuild` when `live-check` has `--post-status`), verify `update` mode's starting set
  `<P> < <R>` (via `verify-candidate` for `-candidates`/`-beta` or `verify-live --db SECTION`
  otherwise), and stamp `install.sh` via `packaging/stamp-installer.sh --full-arch
  --full-arch-repo <db>=<server>` (and a second starting installer for `update`). Any failure here
  exits 2 and posts NOTHING.
- **VM boot & base preparation (`status_armed=0`):** start fresh overlay (`vm start NAME run`),
  trap `cleanup_vm`, wait for SSH, copy `full-guest.sh` and `full-arch-guest.sh`, apply KDE bug
  524392 workaround (`kde-baloo.service`) and `powerdevilrc`, wait for Plasma, verify clean stock
  base (`pacman -Qq kwin` = `kwin`, no `plasma-fusion*` packages, no `full-profile`, no restore
  record).
- **Mode setup & Arch repository timing (`status_armed=0`):**
  - `fresh`: configure guest Arch repos to `<R>`'s `manifest.target` (`extra`, `testing`, or
    `kde-unstable`).
  - `live-check`: configure guest Arch repos to `extra`.
  - `switch`: keep guest Arch repos at `extra`; install stock AUR Plasma Fusion (`lane-env.sh`),
    relogin, verify stock KWin untouched and AUR rebuild hook present, check `plasma-fusion status`,
    verify 0 crashes, set `/var/lib/plasma-fusion` to `0700` root-only; THEN configure guest Arch
    repos to `<R>`'s `manifest.target`.
  - `update`: configure guest Arch repos to the starting set's `guest_target` (`extra` for live
    layout, `<P>`'s `manifest.target` for candidate layout); install lower full set `<P>` with the
    starting stamped installer, verify `<P>` with `verify-installed`, relogin, verify
    `plasma-fusion status` and 0 crashes; THEN run `full-arch-guest.sh switch-repo <start-db>
    <db> <server> <R-target>` and verify zero package or restore-record changes.
- **Target set install & verification:**
  1. **Dry run (`status_armed=0`):**
     - `fresh`/`switch`/`live-check`: `sh ~/install.sh --full --dry-run` (exit 0; plan names
       `full-restore.txt`, `[<db>]`, `pacman -Syu --noconfirm plasma-fusion-full`, and
       `FULL_ARCH_WARNING`; package snapshot and `/etc/pacman.conf` unchanged).
     - `update`: `sh ~/install.sh update --dry-run` (exit 0; plan names `sudo pacman -Syu`,
       `FULL_ARCH_WARNING`, `plasma-fusion update`; package snapshot unchanged).
  2. **Install / Update (`status_armed=0`):**
     - `fresh`/`switch`/`live-check`: record `pacman.log` line offset and package list, run
       `sh ~/install.sh --full --yes` (exit 0, output includes `FULL_ARCH_WARNING`).
     - `update`: record `pacman.log` line offset and package list, run
       `full-arch-guest.sh pty-update ~/install.sh` (exit 0, no removal prompt, output includes
       `FULL_ARCH_WARNING`).
  3. **Cryptographic installed-set verification (arms `status_armed=1` on exit 0):**
     - Capture guest snapshot and `pacman.log` slice, run `full-lane-tool.py verify-installed`.
     - Only if `verify-installed` exits 0 (proving all nine installed packages' signed `%XDATA%`
       match set `<R>` and its expected source commits, in one transaction, with exact pins and
       policy) does the lane set `status_armed=1`. Any failure before or during step 3 exits
       non-zero, preserves the failed overlay, and posts NOTHING.
     - Verify installer restore record (`/var/lib/plasma-fusion/full-restore.txt` via `sudo -n`:
       `system=arch`, `kwin=<stock kwin>`, `complete=1`; in `switch`, verify user cannot read it
       while root can).
     - Pre-relogin `plasma-fusion status`: full profile with expected pin and tag,
       `FULL_ARCH_WARNING`, note that session still runs the KWin from before (in `fresh`/`switch`/
       `live-check`).
  4. **Relogin, status, and login check (`status_armed=1`):**
     - `relogin`, screenshot, `plasma-fusion status`:
       - `profile: full (the maintained KWin fork, pinned at <kwin ver>, fork tag <tag>)`;
       - all three fork capabilities advertised (`thumbnail source lifecycle: version 1`,
         `offscreen opacity: version 1`, `transient tiling (dynamic tiling): yes`);
       - `FULL_ARCH_WARNING` note present;
       - no AUR rebuild hint ("update or rebuild that package" must not appear);
       - zero unexpected `note:` lines (every `note:` line must be `FULL_ARCH_WARNING`, proving
         compiled parts match the installed system and, in `live-check`, that Qt rebuild's
         refreshed parts carry no stale rebuild note);
       - `switched off: nothing` from login check;
       - `LookAndFeelPackage` is `org.plasmafusion.*`.
  5. **Gated features on the fork (`status_armed=1`):**
     - `kwinlog`: navigation not idle, follows gesture lock on and off;
     - `switcher`: Alt+Tab switches active window between three test windows (screenshot taken);
     - `tiler`: starts a tiling session and ends it (screenshot taken);
     - `close`, final KWin journal has zero `TypeError|ReferenceError|SyntaxError`.
  6. **Update check (in `fresh`, `switch`, `live-check`; `status_armed=1`):**
     - `sh ~/install.sh update --dry-run` exits 0 and names `sudo pacman -Syu`, `FULL_ARCH_WARNING`,
       and `plasma-fusion update`.
     - `sh ~/install.sh update --yes` on an already current set exits 0 (`there is nothing to do`,
       runs `plasma-fusion update`, prints `FULL_ARCH_WARNING`) and leaves installed set unchanged.
  7. **Stage 1 restore/uninstall refusal check (until C2; `status_armed=1`):**
     - `sh ~/install.sh --full-restore --yes` exits 3 and leaves all nine packages, `kwin-fusion`,
       `full-profile`, and `/etc/pacman.conf` unchanged.
     - `sh ~/install.sh uninstall --yes` exits 3 and leaves the full profile unchanged.
     - (Marked clearly in code as the C2 seam: stage 2 replaces step 7 with `--full-restore`,
       relogin, stock-KWin fallback checks, and `uninstall`.)
  8. **Crash gate (`status_armed=1`):** `crashes "on the full profile"`
     (`sudo -n python3 - < crash-count.py` == 0).
- **Status posting at cleanup (only when `--post-status` is set AND `status_armed=1`):**
  - If exit 0: post `full-profile/arch` `state=success`, `description=set=<R>` on the verified
    targets (the three source commits deduplicated for `fresh`/`switch`/`update`, or live's `kwin`
    commit only for `live-check`). If posting fails, the lane exits 1.
  - If exit non-zero: post `full-profile/arch` `state=failure`, `description=set=<R>` on the same
    targets (best-effort; lane still exits non-zero and preserves the failed overlay).
  - If `status_armed=0` (any pre-flight, boot, setup, mirror, mid-run replacement, or
    `verify-installed` failure): post nothing.

### 4. Fedora `fulltest.sh` opt-in status posting

Keep `fulltest.sh NAME [fresh|switch|update]` backwards-compatible and add opt-in status posting
via environment variables (`PF_POST_STATUS=1`, `PF_STATUS_KWIN_COMMIT`, `PF_STATUS_PF_COMMIT`,
optional `PF_STATUS_KWIN_REPO` defaulting to `archledger/kwin`, `PF_STATUS_PF_REPO` defaulting to
`archledger/plasma-fusion`, and optional `PF_STATUS_URL`):
- Pre-flight: if `PF_POST_STATUS=1`, validate both commits are 40-hex lowercase SHAs, repo names
  match `OWNER/NAME`, optional URL is `https://...`, and `gh` is available; refuse with exit 2
  before any VM starts.
- Arming: right after `check_full_packages 12-facts.txt` passes on the target full profile, run
  `full-lane-tool.py check-fedora-commits` against `12-facts.txt`'s `pin` and
  `pkg plasma-fusion-full`. Only when that cross-check succeeds does `fulltest.sh` set
  `status_armed=1` (if it fails, the run fails and posts nothing).
- At cleanup (only when `PF_POST_STATUS=1` AND `status_armed=1`):
  - On full pass: post `full-profile/fedora` `state=success` with concise description
    `"<name> <mode>: kwin <pin>, plasma-fusion <meta>"` (`<= 140` chars) on both commits. A posting
    error fails the lane (exit 1).
  - On non-zero exit: post `full-profile/fedora` `state=failure` with
    `"<name> <mode>: failed"` on both commits (best-effort; failed overlay preserved).
  - When `status_armed=0`: post nothing.

### 5. Offline tests, CI wiring, and live qualification

- **Offline Python & stand-in suites (zero network, deterministic):**
  1. `tools/tests/release-vm/test-full-lane-tool.py`:
     - real disposable GnuPG keys (same pattern as `test-arch-repo-trial.py`);
     - `verify-candidate`: valid set passes; wrong key, release key, bundle, revoked/expired key,
       bad `.sig`, non-canonical JSON, extra/missing `RECORD_FIELDS`, duplicate JSON keys, wrong
       `manifest_sha256`, wrong `database_sha256`, mismatched `<db>.db` (alias moved), wrong
       `inputs`/`run_url`/`signed_files_sha256`, `kind != candidate`, `signing != repo`, wrong DB
       for target all fail closed;
     - `verify-live`: valid signed DB + matching `set.json` passes for both `target == "extra"` and
       promoted `target == "testing"` (recording `guest_target == "extra"`); `target ==
       "kde-unstable"`, `--require-rebuild` on `kind == "candidate"`, bad `.db.sig`, package digest
       or version mismatch between DB and `set.json`, and wrong `--set` all fail closed;
     - `verify-installed`: valid 9-package snapshot + `%XDATA%` + single transaction + whole-set
       Qt pins (including `qt6-multimedia` on `plasma-fusion-quicklook` and plain `qt6-declarative`
       on `plasma-fusion`) + `plasma-fusion-debug` exemption + `plasma` group pins passes; set
       mismatch in `%XDATA%` exits 4; wrong `source`/`recipes` in `%XDATA%`, 2 transactions, stock
       `kwin` provider/local dir, leftover AUR hook, stray non-debug `plasma-fusion*` package at
       wrong `pkgrel`, missing Qt pin on a compiled package, wrong `kwin-fusion` `plasma_deps`
       bound, unheld group member, wrong epoch conflict, newly installed absent group member,
       broken `full-profile`, reordered/custom-SigLevel `pacman.conf` all fail;
     - `check-fedora-commits` & `post-status`: stand-in `gh` verifies exact API path and JSON
       payload, deduplication when `plasma_fusion` and `recipes` share a commit, single `kwin`
       commit for `live-check`, 140-char description guard, `set=<R>` enforcement for Arch, and
       Fedora `VERSION` / `CMakeLists.txt` cross-check pass and mismatch refusal.
  2. `tools/tests/release-vm/test-fulltest-arch.py`:
     - stand-in `vm.sh`, `vm-keys.py`, `stamp-installer.sh`, local HTTP fixture server serving
       signed candidate and live sets (with disposable GnuPG key placed into the temp checkout's
       `.github/arch-repo-signing-key.asc` and `docs/RELEASING.md`), stand-in `gh`;
     - passing runs for `fresh` (`extra`, `testing`, `kde-unstable` repo ordering verified),
       `switch` (stays on `extra` during stock AUR install, handles leftover `plasma-fusion-debug`,
       switches to `<R>`'s target before `--full`, root-only `/var/lib/plasma-fusion`, AUR hook
       removed), `update` (live -> candidate with promoted `testing` live set installing on `extra`
       first, plus `--from-repo`/`--from-set` candidate -> candidate, atomic `switch-repo`, PTY
       prompt handling), and `live-check` (both smoke test without `--post-status` and rebuild
       single-`kwin` status target with `--post-status`);
     - fault runs (each fails, stops VM, preserves overlay): pre-flight bad signature/alias moved
       (VM never starts, no status posted), `live-check --post-status` on non-rebuild live set
       (refused exit 2 before VM start), install failure / mirror timeout / mid-run set replacement
       (exit non-zero, `status_armed=0`, NO status posted), dry-run mutation, 2-transaction install
       or update, unexpected `Remove plasma-fusion-full` prompt during PTY update, wrong `kwin`
       provider, leftover AUR hook, missing `FULL_ARCH_WARNING`, AUR rebuild hint present,
       unexpected `note:` line, safe-mode login check, navigation/switcher/tiler failure,
       `--full-restore` or `uninstall` returning non-3 or modifying packages, crash count 1,
       collector failure, and status posting (`--post-status` posts `success` on pass, `failure` on
       post-`verify-installed` fault, nothing on pre-`verify-installed` fault).
  3. `tools/tests/release-vm/test-fulltest.py` additions:
     - existing 76 tests unchanged and passing;
     - new tests for Fedora opt-in status posting (default posts nothing; missing/malformed commit
       refused exit 2 before VM start; passing run with `PF_POST_STATUS=1` posts
       `full-profile/fedora` `success` on both commits after `VERSION`/`CMakeLists.txt` check;
       version mismatch fails and posts nothing; pre-arming failure posts nothing; post-arming
       failure posts `failure`).
  4. CI registration in `.github/workflows/build.yml` under the existing "Release VM tools' unit
     tests" step (adding `test-full-lane-tool.py` and `test-fulltest-arch.py`).
- **Live Arch VM qualification during Plan D implementation:**
  - Run `fulltest-arch.sh arch fresh` (WITHOUT `--post-status`) against a disposable overlay of
    `~/pf-vm/vms/arch/base.qcow2` (read-only base, overlay discarded on pass) to validate real
    `pacman 7.1` Landlock/seccomp sandbox + `DownloadUser = alpm`, real `install.sh --full`,
    real KWin fork session/capabilities/gated features, and real `full-arch-guest.sh` against
    current candidates set `103` (or document exact KF 6.33 outcome if `[extra]`'s KF move blocks
    set `103` — never dispatching unapproved hosted builds and never mutating `base.qcow2` or
    GitHub statuses).

### 6. Rollout step 5 documentation updates

1. **`docs/adr/0001-two-profile-distribution.md`:** Update channel and cadence notes (preserving
   the historical Accepted 2026-11-11 decision while adding an explicit amendment/note for Arch's
   signed full-profile repository and owner decision 2's fork-update cadence without a full Plasma
   Fusion release).
2. **`docs/full-profile.md`:**
   - Replace "The pin moves only through a release, never in place" with owner decision 2's rule
     for both Fedora and Arch: a fork update ships after both full-profile lanes pass and the owner
     approves, without requiring a full Plasma Fusion release (a new Plasma series still ships with
     a Plasma Fusion release);
   - Update the status/verification sections to include the Arch full-profile lane
     (`fulltest-arch.sh`), its pins, commit-status posting, and the C2 `--full-restore` gate before
     the first public Arch release.
3. **`docs/parts/release-tests.md`:** Document `fulltest-arch.sh`, `full-common.sh`,
   `full-arch-guest.sh`, `full-lane-tool.py`, `fulltest.sh` opt-in status posting, offline suites
   (`test-full-lane-tool.py`, `test-fulltest-arch.py`), and the Stage 1 vs C2 restore check seam.

## Left to the builder

- Internal module structure and helper function names inside `full-lane-tool.py`, `full-common.sh`,
  and `full-arch-guest.sh`.
- Exact numbered log filenames (`01-facts.txt`, etc.) and human-readable log phrasing within the
  documented check contracts.
- Stand-in fixture layout and test method grouping inside `test-full-lane-tool.py` and
  `test-fulltest-arch.py`.
- Whether `fulltest.sh` accepts status options via flags in addition to environment variables (env
  vars are required; flags are optional convenience if clean).
