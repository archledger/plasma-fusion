<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Auditing Plasma Fusion in 30 Minutes

A critical-path code tour for security reviewers, distribution packagers, and sceptical users.
Most of Plasma Fusion is unprivileged QML, themes, and artwork; this guide skips that surface and
points directly at every line that runs as root, enters KWin or every Qt 6 process, holds a
restricted D-Bus permission, parses untrusted network or package data, or runs before the desktop
starts.

All line counts below are measured directly from this repository at release `0.12.0` (production
sources, excluding `tests/`). For the full threat model and known gaps, see
[`../SECURITY-ASSURANCE.md`](../SECURITY-ASSURANCE.md).

## Critical-path code inventory

### Tier 1 — Root, `sudo`, polkit, and early boot (9,459 lines)

| Component | Path | Lines | Runs as |
|---|---|---|---|
| Release installer (+ inline `ns-chroot.c` at L1210–1324, 115 L) | `scripts/install.sh` | 3,333 | User -> `sudo` for packages/repos; userns for Arch chroot |
| Arch full-profile atomic `libalpm` restore & uninstall helper | `tools/system/arch-full-restore.c` | 2,949 | `root` (compiled on host during Arch `--full-restore` / full `uninstall`) |
| Charge-limit helper, polkit policy & boot/resume persistence | `packages/power/charge-limit/plasma-fusion-charge-limit`<br>`packages/power/charge-limit/org.plasmafusion.charge-limit.policy`<br>`packages/power/charge-limit/plasma-fusion-charge-limit.service`<br>`packages/power/charge-limit/90-plasma-fusion-charge-limit.rules`<br>`packages/power/charge-limit/plasma-fusion-charge-limit-sleep` | 271<br>21<br>40<br>8<br>11 | `root` via `pkexec` (`org.plasmafusion.charge-limit`), static udev-triggered oneshot unit, and `system-sleep` resume hook |
| Login greeter apply / restore | `tools/system/greeter-apply.sh`<br>`tools/system/greeter-restore.sh` | 1,323<br>566 | `root` (drops to `plasmalogin` / file owner via `setpriv`) |
| Plymouth boot splash install / uninstall | `tools/system/plymouth-install.sh`<br>`tools/system/plymouth-uninstall.sh` | 504<br>304 | `root` (install time); Plymouth early boot |
| Arch AUR pacman rebuild-notice hook | `packaging/arch/plasma-fusion-rebuild` | 129 | `root` (`libalpm` post-transaction, read-only print) |

### Tier 2 — Compositor, greeter, restricted D-Bus, and in-process C++ (49,246 lines)

| Component | Path | C/C++ | QML/JS | Other | Context |
|---|---|---|---|---|---|
| Copy-text selection overlay + OCR helper | `packages/copytext-cpp/src/`<br>`packages/copytext/plasma-fusion-copytext` | 2,467 | 1,269 | 255 (Bash) | Restricted `org.kde.KWin.ScreenShot2` D-Bus interface; `LayerShellQt::LayerTop` pin windows; OKLCH picker; ZXing QR/barcode decoder |
| KDecoration3 window decoration | `packages/decoration-cpp/src/` | 2,970 | 0 | — | In-process inside `kwin_wayland` (`#305` exact `kdecoration`+`qt` ABI gate) |
| Tablet navigation KWin effect | `packages/navigation-cpp/src/` | 2,635 | 1,975 | — | In-process inside `kwin_wayland` |
| Qt 6 widget style plugin (`PlasmaFusion`) | `packages/style-cpp/src/` | 5,606 | 0 | — | In-process inside **every Qt 6 app** |
| Unity LauncherEntry QML module (`org.plasmafusion.launcherentry`) | `packages/launcherentry-cpp/src/` | 840 | 0 | — | Optional in-process `plasmashell` dock QML module; public `Qt6::{Core,DBus,Qml}` only; ref-counted `/Unity` + `com.canonical.Unity` registration and sanitized session-bus `Update` signals (`256`/`64` caps) |
| System Settings KCM (`kcm_plasmafusion`) | `packages/kcm-cpp/src/` | 10,057 | 3,046 | — | In-process inside `systemsettings` |
| Quick Look file viewer | `packages/quicklook-cpp/src/` | 3,103 | 1,400 | — | Standalone user Qt/QML viewer (`libarchive` allowlist, `MarkdownNoHTML` + deny-all `OfflineNetworkAccessManagerFactory`, RFC 4180 CSV) |
| Optional notification applet + gate/watcher (Fedora 44+) | `packages/notifications-cpp/src/`<br>`packages/notifications-cpp/gate/` | 1,695 | 4,905 | 504 (sh/Py) | Private-path `plasmashell` plugin + `pidfd`/`SIGUSR2` watcher |
| Lock screen shell | `packages/lockscreen/org.plasmafusion.lockshell/` | 0 | 4,578 | — | `kscreenlocker_greet` (PAM auth unchanged) |
| SDDM login theme | `packages/sddm-theme/` | 0 | 1,941 | — | Unprivileged `sddm` greeter user |
| Optional full-profile KWin fork | `archledger/kwin` (separate repo) | external | — | — | Replaces distro KWin when `--full` is enabled |

*(In `packages/notifications-cpp/src/`, most lines are KDE's upstream Plasma 6.8.4 notification
applet tracked in `packages/notifications-cpp/UPSTREAM-FILES`; the Plasma Fusion delta is the
banner keyboard triage, version gate, and `gate/` wrapper.)*

### Tier 3 — Network, login gate, user services, parsers, and shell callers (19,202 lines + 13 QML files)

| Component | Path | Lines | Exposure |
|---|---|---|---|
| Captive-portal sign-in resolver | `packages/portal-login/plasma-fusion-portal-login` | 1,115 | Hostile Wi-Fi DHCP/HTTP/HTML/JS/JSON/gzip (click-initiated only; ClusterFuzzLite fuzzed) |
| Pre-desktop login compatibility gate | `tools/device/gate/plasma-fusion-gate.sh` | 3,411 | Runs before KWin/plasmashell on every login (`timeout -k 1 4`, always exits 0) |
| Profile portability & tiling-shortcut CLI | `tools/device/profile-io.py` | 6,506 | Untrusted v1/v2 JSON profile import (8 MiB cap, `O_NOFOLLOW` symlink/FIFO refusal, shortcut allowlist, atomic `0600` writes) |
| Named Workspace Sets helper | `packages/workspacesets/plasma-fusion-workspace-set` | 1,430 | Local-only `.desktop` parsing, strict `SET_ID_RE`/`DESKTOP_ID_RE` validation, `O_NOFOLLOW` + `0600` atomic JSON/IPC writes (1 MiB / 32 sets / 1..12 apps), zero `shell=True`, zero network |
| Discrete-GPU `.desktop` launcher helper | `packages/gpu-launch/plasma-fusion-gpu-launch` | 550 | Parses third-party `.desktop` `Exec=`/`Path=` without shell evaluation (strict `DESKTOP_ID_RE`, spawns via `kstart --`) |
| Wayland plain-text clipboard reader | `packages/clipboard-plain/plasma-fusion-clipboard-plain` | 482 | Raw Wayland `ext_data_control_v1`/`zwlr_data_control_v1` wire reader (honors `x-kde-passwordManagerHint=secret`, 1 MiB / 64 KiB frame caps) |
| Wayland Drag Shelf helper | `packages/dragshelf/plasma-fusion-dragshelf` | 1,876 | Parses local file URIs & XDG `kio/servicemenus/*.desktop` (`O_NOFOLLOW`, 256 KiB cap, shell-free `Exec=` expansion), builds bounded `dir_fd` symlink-refusing private `0600` no-clobber ZIPs, queries `busctl NameHasOwner` without activating `kdeconnectd`, and runs user-initiated KDE Connect / `localsend-cli` sends |
| Direct V4L2 camera reader detector | `packages/livechips-v4l2/plasma-fusion-v4l2-readers` | 385 | Read-only `/proc/<pid>/fd/*` `readlink` scanner (never opens `/dev/video*`; control/BiDi sanitization, pure ASCII JSON) |
| Software camera kill switch helper | `packages/privacy-killswitch/plasma-fusion-camera-kill` | 608 | User WirePlumber drop-in (`O_NOFOLLOW`, `0600` atomic write, marker check before unlink) + bounded `pw-dump`/`pw-link`/`systemctl --user` calls |
| Presentation Privacy Curtain orchestrator | `packages/presentation/plasma-fusion-presentation` | 1,489 | Atomic `0600` (`O_NOFOLLOW`) crash-safe state persistence, strict `--excluded-apps` token validation, `plasma-fusion-config-write` and `busctl` D-Bus calls |
| Familiar app icons daemon | `packages/appicons/plasma-fusion-app-icons` | 744 | Reads third-party `.desktop` files and renders untrusted SVGs |
| Power tiers daemon | `packages/powerfx/plasma-fusion-powerfx` | 606 | Listens to UPower / power-profiles-daemon D-Bus signals |
| Weather card | `packages/plasmoids/org.plasmafusion.weathercard/` | — | Opt-in Plasma `weather` data engine (`>= 10 min` polling, `isSafeSource`) |
| `plasma5support` `executable` callers | 13 QML files (`dock`, `launcher`, `quicksettings`, `pen`, `meters`, `systemcard`, `livechips`, `dragshelf`, `desktop`, `plasmafusion-snap`) | — | Shell command lines built from widget state |

---

## Minutes 0–5: Highest-privilege Tier 1 boundaries

Start with the code that actually runs as `root` on a user's machine.

1. **Charge-limit helper, polkit policy, and persistence files (351 lines total — read every line):**
   - `packages/power/charge-limit/org.plasmafusion.charge-limit.policy` (21 L)
   - `packages/power/charge-limit/plasma-fusion-charge-limit` (271 L)
   - `packages/power/charge-limit/plasma-fusion-charge-limit.service` (40 L)
   - `packages/power/charge-limit/90-plasma-fusion-charge-limit.rules` (8 L)
   - `packages/power/charge-limit/plasma-fusion-charge-limit-sleep` (11 L)
   - Verify: `exec.path` points only to the single helper; `allow_inactive=no` and `allow_any=no`;
     `PATH` is pinned to trusted system directories (preserving only immutable Nix store entries
     when wrapped); `PF_CHARGE_LIMIT_ROOT` is refused as root; commands are allowlisted to `get`,
     `set` (`^(5[0-9]|[6-9][0-9]|100)$`), `clear`, and `apply`; only internal battery
     `charge_control_*_threshold` sysfs nodes are touched; `/var/lib/plasma-fusion/charge-limit.conf`
     refuses symlinks/non-regular files, is capped at `1..64` bytes, and is parsed strictly against
     `^END=([5-9][0-9])$` without sourcing; the static unit is sandboxed and conditioned on that file.
2. **Installer verification and elevation paths (`scripts/install.sh`):**
   - Inspect pinned key constants (`KEY_FP`, `ARCH_KEY_FP`), `SHA256SUMS.asc` verification
     (`gpg --batch --status-fd 1 --verify`), the Arch `PKGBUILD` validation checks in the
     `--full-restore` path, the inline 115-line `ns-chroot.c` helper (lines 1210–1324), and the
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

## Minutes 5–15: Arch `libalpm` restore, restricted D-Bus, parsers, and in-process C++ (Tier 1 & 2)

4. **Arch `libalpm` restore helper (`tools/system/arch-full-restore.c`):**
   - Focus on transaction construction (`alpm_trans_init` / `alpm_trans_prepare` /
     `alpm_trans_commit`), pre-flight version-drift and snapshot checks, refusal to remove `kwin`
     before verifying stock candidates, and the 19-scenario container + ASan/UBSan harness
     (`tools/tests/packages/arch-full-restore.sh` and `tools/system/tests/arch-full-restore-unit.c`).
5. **Restricted KWin screenshot permission & capture modes (`packages/copytext-cpp/` + `packages/copytext/plasma-fusion-copytext`):**
   - Read `packages/copytext-cpp/src/capture.cpp` (112 L), `overlay.cpp` (633 L), `pin.cpp` (546 L),
     `barcode.cpp` (195 L), `colorpicker.cpp` (208 L), `ocrlang.cpp` (265 L), and the Bash helper
     `packages/copytext/plasma-fusion-copytext` (255 L).
   - Verify: `Start()` takes and returns nothing; capture always covers screens visibly (no silent
     capture); pipe framing validates `raw` format, dimensions, and stride (`readRawImage`); cropped
     OCR images are written to a `0700` temp directory under `XDG_RUNTIME_DIR` and deleted once
     `plasma-fusion-copytext` exits; `LayerShellQt::LayerTop` pin windows are bounded (`kMaxPins=8`,
     `kMaxTotalBytes=96 MiB`); QR/barcode decoding (`ZXing` with `zbarimg --quiet --oneshot --raw`
     fallback) enforces valid UTF-8 and BiDi/control sanitization and never auto-opens URLs; OKLCH
     color sampling stays in memory; OCR language codes are allowlisted (`1..4` installed languages)
     before persisting to `spectaclerc`.
6. **Quick Look untrusted-input parsers (`packages/quicklook-cpp/src/`):**
   - Read `archivelist.cpp` (739 L), `markdown.cpp` (256 L), `offlinenetwork.cpp` (58 L), and
     `csv.cpp` (419 L).
   - Verify: `libarchive` enables only an explicit format/filter allowlist (`zip`, `tar`, `7z`,
     `cpio`, `ar`/`deb`, `rar`/`rar5`; `gzip`/`bzip2`/`xz`/`zstd`/`lzma`/`none`), never extracts
     to disk or follows symlinks, strips traversal/control/ANSI/BiDi characters from paths and
     symlink targets, and enforces entry/compressed/decompressed caps (`2,000` / `64 MiB` / `256 MiB`);
     Markdown sets `QTextDocument::MarkdownNoHTML`, strips images to `[alt]`, allowlists only
     `http://`/`https://` links, and wires a deny-all `OfflineNetworkAccessManagerFactory` onto the
     QML engine; RFC 4180 CSV bounds reads to `512 KiB`, `2,000` rows, `100` columns, and `4,096`
     chars/cell; all three parsers run under `quicklook-fuzz` with ASan/UBSan.
7. **In-process ABI gates (`decoration-cpp`, `style-cpp`, `navigation-cpp`, `notifications-cpp`):**
   - Check `decoration_abi_ok()` (line 667, `#305` exact `kdecoration` + `qt` match strictly from
     system `XDG_DATA_DIRS`, never compared against `kwin`), `style_abi_ok()` (line 931), and
     `navigation_abi_ok()` (line 1009) in `tools/device/gate/plasma-fusion-gate.sh`, plus
     `packages/navigation-cpp/src/plugin/fusionnavigation.cpp` (version + capability guard).
   - Check `packages/notifications-cpp/gate/plasma-fusion-notifications-select.in` (exact
     `plasma-workspace` source+build check) and `plasma-fusion-notifications-watch.in`
     (`os.pidfd_open` + `signal.pidfd_send_signal(..., SIGUSR2)`), plus `make_backup()` (line 668)
     and the vendor unit SHA-256 check (lines 5285 and 5385) in `tools/device/fusion-config.sh`.
8. **Lock screen and SDDM authentication delegation:**
   - Verify `packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/LockScreenUi.qml`,
     `MainBlock.qml`, and `PasswordField.qml` never bypass `authenticator` and default
     `showNotificationSummaries` to `false` in `config.xml`.

## Minutes 15–30: Untrusted network, third-party inputs, shell exec, and CI (Tier 3)

9. **Captive-portal client (`packages/portal-login/plasma-fusion-portal-login`, 1,115 L):**
   - Audit URL allowlisting (`http://`/`https://`, strict TLS on CAPPORT, credential/control-char/
     loopback/HSTS rejection), socket timeout (4 s), response cap (64 KiB), `allow_redirects=False`,
     zero cookies, and confirm it is only invoked on user click from `PortalLogin.qml`.
   - Fuzz coverage: exercised by `fuzz/portal_login_fuzzer.py` (with `fuzz/portal_login_fuzzer.dict`
     and `fuzz/corpus/portal_login_fuzzer/`, wired into `.github/workflows/cflite-pr.yml` and
     replayed in `packages/portal-login/tests/portal_login_test.py`).
10. **Profile portability, workspace sets, discrete-GPU launch, Wayland clipboard, drag shelf, and privacy helpers:**
    - `tools/device/profile-io.py` (6,506 L): verify `read_regular_bounded` (`O_NOFOLLOW | O_NONBLOCK`,
      8 MiB portable profile cap), strict shortcut allowlist, snippet bounds (`200` items / `16 KiB`
      body), `Exec` injection refusal on App Pairs, `workspaceSets` bounds (`32` sets / `1..12` apps),
      and `0600` atomic writes.
    - `packages/workspacesets/plasma-fusion-workspace-set` (1,430 L): verify strict `SET_ID_RE` /
      `DESKTOP_ID_RE` validation, `O_NOFOLLOW` + `0600` atomic writes on
      `plasmafusion-workspacesets.json` (1 MiB cap) and separate
      `plasmafusion-workspacesets-apply.ini` / `plasmafusion-workspacesets-capture.ini`
      (256 KiB cap each), shell-free app launching (`kstart --application` or `[Desktop Entry]` `Exec=`
      fallback without `shell=True`), and zero network activity.
    - `packages/gpu-launch/plasma-fusion-gpu-launch` (550 L): verify `DESKTOP_ID_RE` validation,
      shell-free `[Desktop Entry]` `Exec=` parsing, and `kstart --` dispatch without `shell=True`.
    - `packages/clipboard-plain/plasma-fusion-clipboard-plain` (482 L): verify `x-kde-passwordManagerHint=secret`
      skipping and bounded Wayland wire/MIME/payload limits (`1 MiB` default, `64 KiB` frame cap).
    - `packages/dragshelf/plasma-fusion-dragshelf` (1,876 L): verify `file://` local-only URI
      normalization (`MAX_BATCH_ITEMS=64`), `O_NOFOLLOW` bounded `kio/servicemenus/*.desktop`
      parsing (`256 KiB` / `256` files, raw `Exec=` never returned to QML, shell-free expansion on
      `run-action`), `dir_fd` symlink-refusing private `0600` no-clobber ZIP caps (`4,096` entries /
      `512 MiB`), and `NameHasOwner` query avoiding unsolicited `kdeconnectd` activation.
    - `packages/livechips-v4l2/plasma-fusion-v4l2-readers` (385 L): verify strictly `os.readlink`
      scanning of `/proc/<pid>/fd/*` (never opening `/dev/video*`), control/BiDi text sanitization,
      and daemon/terminal-scope filtering.
    - `packages/privacy-killswitch/plasma-fusion-camera-kill` (608 L) and
      `packages/presentation/plasma-fusion-presentation` (1,489 L): verify `O_NOFOLLOW` + atomic
      `0600` state/drop-in writes, marker-checked unlinks, strict `--excluded-apps` token regex,
      and `shell=False` bounded subprocess calls.
11. **Login gate (`tools/device/gate/plasma-fusion-gate.sh`, 3,411 L) and user services:**
    - Confirm `plasma-fusion-gate.sh` never calls GUI/D-Bus/systemd during `login`, uses atomic
      same-directory renames, and always exits 0 under its 4 s timeout wrapper.
    - Audit `packages/appicons/plasma-fusion-app-icons` (744 L) for path traversal (`/` stripping),
      `follow_symlinks=False`, and child-process rendering limits. Inspect systemd units in
      `packages/{appicons,powerfx}/*.service`.
12. **Audit every `plasma5support` `executable` caller in one command:**
    ```bash
    grep -rn 'engine: "executable"' packages/ | grep -v '/tests/'
    ```
    For each of the 13 files (including `packages/plasmoids/org.plasmafusion.launcher/contents/ui/main.qml`
    and `packages/plasmoids/org.plasmafusion.dragshelf/contents/ui/Exec.qml`),
    verify every non-constant argument is integer-typed, regex-allowlisted, or passed through a
    single-quoting helper (`shellQuote`, `quote`, `q`, or `ContextActions.dedicatedGpuCommand`).
13. **Inspect CI supply-chain controls and package manifests:**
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
