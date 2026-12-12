<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Navigation admission implementation plan

**Goal:** Prevent Plasma Fusion from enabling or loading tablet navigation with incompatible KWin.

**Architecture:** The login check owns installed-version admission. Setup uses that decision
after deploy and checks the session before requesting a live load. The restore lane observes
the resulting key, load state and journal separately.

**Tech stack:** Bash, POSIX sh for the pacman hook, Python stand-in VM tests.

**Spec:** [Check the tablet navigation build](../specs/2026-12-12-navigation-admission-design.md).

## Global constraints

Keep login within its existing four-second timeout, with no new package query or session call.
Keep the helper standalone, preserve managed settings and retain the native capability checks.
Use private on-disk scratch directories for all tests. No real session or VM is needed.

## Review focus

1. A pre-fix pacman cache says `kwin=absent` on the full profile. Refresh it once.
2. Deploy runs before any login after an upgrade. Preserve the previous key before writing.
3. Two recorded versions or no readable database must not authorize navigation.
4. Setup on the new packages still runs under the old compositor. Defer the live load.
5. A silent journal alone is not evidence that the restored effect is unloaded.

### Task 1: Gate the installed navigation build

**Files:** `tools/device/gate/plasma-fusion-gate.sh`, `tools/device/tests/gate-unit.sh`,
`docs/parts/gate.md`, `packaging/arch/full-repo/records.tsv` (explanation only).

**Interface:** `navigation_abi_ok` returns success for one matching upstream version.
`bash plasma-fusion-gate.sh navigation-version` is read-only, prints that version alone
on a tested, matching installation and fails without a version otherwise.

- [ ] Exercise `kwin-fusion 6.8.4.pf1-157`, stale cache, malformed and mixed versions,
  no database, duplicate or absent records, disabled and absent effects, dry runs, simultaneous
  holds and recovery with user overrides. For a 6.8.2 build on 6.8.3 assert
  `[ "$(get kwinrc Plugins plasmafusion_navigationEnabled)" = false ]` even after deploy.
- [ ] Run `tools/device/tests/gate-unit.sh "$scratch/gate"` and confirm the new cases fail.
- [ ] Normalize the provider during the existing query. Use the same predicate at login,
  deploy and the read-only check. Save the previous key before writing. Include navigation
  in changed status, reasons, notification deduplication and rebuild advice.
- [ ] Rerun gate-unit and `bash tools/tests/gate_style_test.sh "$scratch/style"` with no failures.
- [ ] Commit the gate, fixtures and matching documentation together.

### Task 2: Defer setup's load

**Files:** `tools/device/fusion-config.sh`, `tools/device/tests/config-keys-unit.sh`,
`docs/parts/device.md`, `docs/parts/navigation-cpp.md`.

**Interface:** Consume Task 1's `navigation-version` after successful deploy. Obtain the
running version from KWin `supportInformation`, not the executable on disk.

- [ ] Stub the gate and bus. Assert `load_count=0` for failed deploy, failed admission,
  an override, unavailable or different running KWin and dry runs. Require `load_count=1`
  only for a match, with no enable or load before admission.
- [ ] Run `tools/device/tests/config-keys-unit.sh "$scratch/keys"` and confirm the failure.
- [ ] Move the managed enable after admission, respect prior holds and call `loadEffect`
  only after confirming the effective key and running version. Explain a deferred load.
- [ ] Rerun config-keys-unit and the style suite with no failures.
- [ ] Commit setup, tests and documentation.

### Task 3: Check stock restore behaviour

**Files:** `tools/tests/release-vm/{fulltest.sh,full-guest.sh,test-fulltest.py}`,
`docs/parts/release-tests.md`.

**Interface:** The guest reports the navigation key and KWin's `isEffectLoaded` answer.
Use the real gate's `status` format. A failed probe is not a negative answer.

- [ ] Model a different-version restore with only navigation held. Assert the lane rejects
  `enabled=true`, `loaded=true`, failed probes, wrong holds and any navigation initialization.
- [ ] Run `python3 tools/tests/release-vm/test-fulltest.py` and confirm the old lane fails.
- [ ] Verify both false answers, the rebuild note and the journal. Preserve matching-version
  stock capability and fork gesture checks, including their fault cases.
- [ ] Rerun the stand-ins with zero failures and run `ruff check` on the Python file.
- [ ] Commit the lane, stand-ins and documentation.

### Task 4: Correct the Arch notice and verify the combined change

**Files:** `packaging/arch/plasma-fusion-rebuild{,.hook}`, `tools/tests/packages/arch-hook-unit.sh`,
`docs/parts/system.md`, `docs/RELEASING.md` and `packaging/arch/PKGBUILD` header.

**Interface:** The hook prints package-specific advice only. The gate reports actual holds.

- [ ] Require both split rebuild commands and reject `keeps the parts` for non-style notices.
- [ ] Run `tools/tests/packages/arch-hook-unit.sh "$scratch/hook"` and confirm the failure.
- [ ] Correct the wording and channel instructions. Retain the style checks and package pins.
- [ ] Rerun the hook tests, affected suites, ShellCheck, REUSE and `git diff --check`.
- [ ] Commit, review the combined result and record any untested runtime paths.
