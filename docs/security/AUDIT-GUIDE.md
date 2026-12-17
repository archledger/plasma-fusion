<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Auditing Plasma Fusion in 30 Minutes

A critical-path code tour for security reviewers, distribution packagers, and sceptical users.
Most of Plasma Fusion is unprivileged QML, themes, and artwork; this guide skips that surface and
points directly at every line that runs as root, enters KWin or every Qt 6 process, holds a
restricted D-Bus permission, parses untrusted network or package data, or runs before the desktop
starts.

All line counts below are measured directly from this repository at release `0.10.0` (production
sources, excluding `tests/`). For the full threat model and known gaps, see
[`../SECURITY-ASSURANCE.md`](../SECURITY-ASSURANCE.md).

## Critical-path code inventory

### Tier 1 — Root, `sudo`, polkit, and early boot (9,005 lines)

| Component | Path | Lines | Runs as |
|---|---|---|---|
| Release installer (+ inline `ns-chroot.c` at L1206–1320, 115 L) | `scripts/install.sh` | 3,316 | User -> `sudo` for packages/repos; userns for Arch chroot |
| Arch full-profile atomic `libalpm` restore & uninstall helper | `tools/system/arch-full-restore.c` | 2,947 | `root` (compiled on host during Arch `--full-restore` / full `uninstall`) |
| Charge-limit helper + polkit policy | `packages/power/charge-limit/plasma-fusion-charge-limit`<br>`packages/power/charge-limit/org.plasmafusion.charge-limit.policy` | 102<br>21 | `root` via `pkexec` (`org.plasmafusion.charge-limit`) |
| Login greeter apply / restore | `tools/system/greeter-apply.sh`<br>`tools/system/greeter-restore.sh` | 1,164<br>547 | `root` (drops to `plasmalogin` / file owner via `setpriv`) |
| Plymouth boot splash install / uninstall | `tools/system/plymouth-install.sh`<br>`tools/system/plymouth-uninstall.sh` | 504<br>304 | `root` (install time); Plymouth early boot |
| Arch AUR pacman rebuild-notice hook | `packaging/arch/plasma-fusion-rebuild` | 100 | `root` (`libalpm` post-transaction, read-only print) |

### Tier 2 — Compositor, greeter, restricted D-Bus, and in-process C++ (35,254 lines)

| Component | Path | C/C++ | QML/JS | Other | Context |
|---|---|---|---|---|---|
| Copy-text selection overlay + OCR helper | `packages/copytext-cpp/src/`<br>`packages/copytext/plasma-fusion-copytext` | 512 | 170 | 164 (Py) | Restricted `org.kde.KWin.ScreenShot2` D-Bus interface |
| KDecoration3 window decoration | `packages/decoration-cpp/src/` | 2,818 | 0 | — | In-process inside `kwin_wayland` |
| Tablet navigation KWin effect | `packages/navigation-cpp/src/` | 2,635 | 1,971 | — | In-process inside `kwin_wayland` |
| Qt 6 widget style plugin (`PlasmaFusion`) | `packages/style-cpp/src/` | 4,298 | 0 | — | In-process inside **every Qt 6 app** |
| System Settings KCM (`kcm_plasmafusion`) | `packages/kcm-cpp/src/` | 5,276 | 2,427 | — | In-process inside `systemsettings` |
| Quick Look file viewer | `packages/quicklook-cpp/src/` | 741 | 677 | — | Standalone user Qt/QML viewer |
| Optional notification applet + gate/watcher (Fedora 44+) | `packages/notifications-cpp/src/`<br>`packages/notifications-cpp/gate/` | 1,695 | 4,905 | 504 (sh/Py) | Private-path `plasmashell` plugin + `pidfd`/`SIGUSR2` watcher |
| Lock screen shell | `packages/lockscreen/org.plasmafusion.lockshell/` | 0 | 4,562 | — | `kscreenlocker_greet` (PAM auth unchanged) |
| SDDM login theme | `packages/sddm-theme/` | 0 | 1,899 | — | Unprivileged `sddm` greeter user |
| Optional full-profile KWin fork | `archledger/kwin` (separate repo) | external | — | — | Replaces distro KWin when `--full` is enabled |

*(In `packages/notifications-cpp/src/`, most lines are KDE's upstream Plasma 6.8.4 notification
applet tracked in `packages/notifications-cpp/UPSTREAM-FILES`; the Plasma Fusion delta is the
banner keyboard triage, version gate, and `gate/` wrapper.)*

### Tier 3 — Network, login gate, user services, and shell callers (4,701 lines + 11 QML files)

| Component | Path | Lines | Exposure |
|---|---|---|---|
| Captive-portal sign-in resolver | `packages/portal-login/plasma-fusion-portal-login` | 1,115 | Hostile Wi-Fi DHCP/HTTP/HTML/JS/JSON/gzip (click-initiated only; ClusterFuzzLite fuzzed) |
| Pre-desktop login compatibility gate | `tools/device/gate/plasma-fusion-gate.sh` | 2,275 | Runs before KWin/plasmashell on every login (`timeout -k 1 4`, always exits 0) |
| Familiar app icons daemon | `packages/appicons/plasma-fusion-app-icons` | 705 | Reads third-party `.desktop` files and renders untrusted SVGs |
| Power tiers daemon | `packages/powerfx/plasma-fusion-powerfx` | 606 | Listens to UPower / power-profiles-daemon D-Bus signals |
| Weather card | `packages/plasmoids/org.plasmafusion.weathercard/` | — | Opt-in Plasma `weather` data engine (`>= 10 min` polling, `isSafeSource`) |
| `plasma5support` `executable` callers | 11 QML files (`dock`, `quicksettings`, `pen`, `meters`, `systemcard`, `livechips`, `desktop`, `plasmafusion-snap`) | — | Shell command lines built from widget state |

---

## Minutes 0–5: Highest-privilege Tier 1 boundaries

Start with the code that actually runs as `root` on a user's machine.

1. **Charge-limit helper and polkit policy (123 lines total — read every line):**
   - `packages/power/charge-limit/org.plasmafusion.charge-limit.policy`
   - `packages/power/charge-limit/plasma-fusion-charge-limit`
   - Verify: `exec.path` points only to the single helper; `allow_inactive=no` and `allow_any=no`;
     `PATH` is pinned to trusted system directories; input is validated against
     `^(5[0-9]|[6-9][0-9]|100)$` before root writes; only internal battery
     `charge_control_*_threshold` sysfs nodes are touched.
2. **Installer verification and elevation paths (`scripts/install.sh`):**
   - Inspect pinned key constants (`KEY_FP`, `ARCH_KEY_FP`), `SHA256SUMS.asc` verification
     (`gpg --batch --status-fd 1 --verify`), the Arch `PKGBUILD` validation checks in the
     `--full-restore` path, the inline 115-line `ns-chroot.c` helper (lines 1206–1320), and the
     hardened `gcc` flags (`-U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 -fstack-protector-strong
     -fstack-clash-protection -fPIE -pie -Wl,-z,relro,-z,now`).
   - Check where `sudo` is called and confirm `--dry-run` exits before any mutation:
     ```bash
     grep -nE '\$SUDO|sudo |KEY_FP|VALIDSIG|CLONE_NEW' scripts/install.sh
     ```
3. **Greeter and Plymouth privilege drops:**
   - In `tools/system/greeter-apply.sh` and `greeter-restore.sh`, verify every write inside
     `plasmalogin`'s home uses `setpriv --reuid ... --no-new-privs`, `env -i`, `python3 -I`, and
     refuses symlinks and `PF_GREETER_ROOT` when invoked as root.
   - In `tools/system/plymouth-install.sh`, verify `*.png`/`*.script`/`*.plymouth` allowlisting and
     isolated `python3 -I -B` greeting/layout rendering.

## Minutes 5–15: Arch `libalpm` restore, restricted D-Bus, and in-process C++ (Tier 1 & 2)

4. **Arch `libalpm` restore helper (`tools/system/arch-full-restore.c`):**
   - Focus on transaction construction (`alpm_trans_init` / `alpm_trans_prepare` /
     `alpm_trans_commit`), pre-flight version-drift and snapshot checks, refusal to remove `kwin`
     before verifying stock candidates, and the 19-scenario container + ASan/UBSan harness
     (`tools/tests/packages/arch-full-restore.sh` and `tools/system/tests/arch-full-restore-unit.c`).
5. **Restricted KWin screenshot permission (`packages/copytext-cpp/`):**
   - Read `packages/copytext-cpp/src/capture.cpp` (112 L) and `overlay.cpp` (259 L).
   - Verify: `Start()` takes and returns nothing; capture always covers screens visibly (no silent
     capture); pipe framing validates `raw` format, dimensions, and stride (`readRawImage`); cropped
     image is written to a `0700` temp directory under `XDG_RUNTIME_DIR` and deleted once
     `plasma-fusion-copytext` exits.
6. **In-process ABI gates (`style-cpp`, `navigation-cpp`, `notifications-cpp`):**
   - Check `style_abi_ok()` and `navigation_abi_ok()` in `tools/device/gate/plasma-fusion-gate.sh`
     plus `packages/navigation-cpp/src/plugin/fusionnavigation.cpp` (version + capability guard).
   - Check `packages/notifications-cpp/gate/plasma-fusion-notifications-select.in` (exact
     `plasma-workspace` source+build check) and `plasma-fusion-notifications-watch.in`
     (`os.pidfd_open` + `signal.pidfd_send_signal(..., SIGUSR2)`), plus the vendor unit SHA-256
     check in `tools/device/fusion-config.sh` (around line 3360).
7. **Lock screen and SDDM authentication delegation:**
   - Verify `packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/LockScreenUi.qml`,
     `MainBlock.qml`, and `PasswordField.qml` never bypass `authenticator` and default
     `showNotificationSummaries` to `false` in `config.xml`.

## Minutes 15–30: Untrusted network, third-party inputs, shell exec, and CI (Tier 3)

8. **Captive-portal client (`packages/portal-login/plasma-fusion-portal-login`, 1,115 L):**
   - Audit URL allowlisting (`http://`/`https://`, strict TLS on CAPPORT, credential/control-char/
     loopback/HSTS rejection), socket timeout (4 s), response cap (64 KiB), `allow_redirects=False`,
     zero cookies, and confirm it is only invoked on user click from `PortalLogin.qml`.
   - Fuzz coverage: exercised by `fuzz/portal_login_fuzzer.py` (with `fuzz/portal_login_fuzzer.dict`
     and `fuzz/corpus/portal_login_fuzzer/`, wired into `.github/workflows/cflite-pr.yml` and
     replayed in `packages/portal-login/tests/portal_login_test.py`).
9. **Login gate (`tools/device/gate/plasma-fusion-gate.sh`) and user services:**
   - Confirm `plasma-fusion-gate.sh` never calls GUI/D-Bus/systemd during `login`, uses atomic
     same-directory renames, and always exits 0 under its 4 s timeout wrapper.
   - Audit `packages/appicons/plasma-fusion-app-icons` (705 L) for path traversal (`/` stripping),
     `follow_symlinks=False`, and child-process rendering limits. Inspect systemd units in
     `packages/{appicons,powerfx}/*.service`.
10. **Audit every `plasma5support` `executable` caller in one command:**
    ```bash
    grep -rn 'engine: "executable"' packages/ | grep -v '/tests/'
    ```
    For each of the 11 files, verify every non-constant argument is integer-typed, regex-allowlisted,
    or passed through a single-quoting helper (`shellQuote`, `quote`, `q`).
11. **Inspect CI supply-chain controls and package manifests:**
    - Check `.github/workflows/*.yml` for hash-pinned Actions, minimal `permissions:`, and
      `persist-credentials: false`.
    - Inspect `packaging/fedora/plasma-fusion.spec`, `packaging/arch/PKGBUILD`, and
      `packaging/debian/control` to confirm zero install scriptlets, zero setuid binaries, and
      pinned GPG verification.
    - If evaluating the **full profile**, read
      [`../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin`](../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin)
      and review `archledger/kwin` + `archledger/plasma-fusion-full-arch`.

---

## Requiring authentication for charge limit

By default, `org.plasmafusion.charge-limit` allows the active local session to adjust battery
thresholds (`50–100%`) without a password prompt (`allow_active=yes`). On shared or hardened
workstations where changing battery thresholds should require administrator authentication, create
`/etc/polkit-1/rules.d/50-plasma-fusion-charge-limit.rules` (owned by `root:root`, mode `0644`):

```javascript
polkit.addRule(function(action, subject) {
    if (action.id === "org.plasmafusion.charge-limit" && subject.local && subject.active) {
        return polkit.Result.AUTH_ADMIN;
    }
});
```

Restricting the rule to `subject.local && subject.active` preserves the policy's default denial
(`allow_inactive=no`, `allow_any=no`) for inactive and remote sessions rather than offering them an
authentication prompt. Use `polkit.Result.AUTH_ADMIN_KEEP` if you prefer caching admin authorization
for a few minutes. Polkit reloads `.rules` files automatically without restarting the desktop.
