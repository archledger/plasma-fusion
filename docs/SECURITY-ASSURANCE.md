# Security assurance case

Why Plasma Fusion's security requirements are met, and where they are not yet. It covers what
users can and cannot expect, the threat model, the trust boundaries, the secure design principles
applied, the common weaknesses countered, input validation, and hardening. The claims point to
the files that show them. Updated 2026-12-20 for release `0.12.0`; report problems as
[`SECURITY.md`](../SECURITY.md) says.

For release verification commands, see [`security/VERIFY.md`](security/VERIFY.md). For a 30-minute
critical-path walkthrough of the privileged and boundary code, see
[`security/AUDIT-GUIDE.md`](security/AUDIT-GUIDE.md).

## At a glance: Security Boundary Matrix

| Tier | Component | Privilege / Execution Context | Primary Guard | Reference |
|---|---|---|---|---|
| **Tier 1** (root, polkit, early boot) | `scripts/install.sh` (3,333 L) + inline `ns-chroot.c` (115 L) | User-run, elevates via `sudo` for package & repo operations; `CLONE_NEWUSER\|CLONE_NEWNS` for Arch clean-chroot builds | Dry-run plan + prompt, pinned GPG release & Arch repo keys, `SHA256SUMS.asc` verification, strict `PKGBUILD` validation, hardened runtime `gcc` flags (PIE/RELRO/FORTIFY) | [§3.11](#311-the-installer-and-arch-full-profile-restore-scriptsinstallsh-arch-full-restorec), [§6](#6-input-validation-at-each-boundary) |
| **Tier 1** | `tools/system/arch-full-restore.c` (2,949 L) | Root (`sudo`), compiled on host against `libalpm` for Arch `--full-restore` and full-Arch `uninstall` | Single `libalpm` transaction, pre-flight snapshot/version-drift refusal, hardened `gcc` flags, 19 container scenarios + ASan/UBSan unit suite | [§3.11](#311-the-installer-and-arch-full-profile-restore-scriptsinstallsh-arch-full-restorec) |
| **Tier 1** | `packages/power/charge-limit/plasma-fusion-charge-limit` (271 L) + static boot unit, udev rule & `system-sleep` hook | Root via `pkexec` + polkit action `org.plasmafusion.charge-limit`, on-demand boot unit, and `system-sleep` hook | Exact `exec.path`, `allow_active=yes` / `allow_inactive=no` / `allow_any=no`, trusted `PATH` pinning, `get`/`set 50..100`/`clear`/`apply` allowlist, symlink-refusing atomic state file (strict `^END=([5-9][0-9])$`, never sourced), `PF_CHARGE_LIMIT_ROOT` refused as root, hardened static systemd unit, internal battery sysfs only | [§3.1](#31-the-charge-limit-helper-user-to-root-through-pkexec-and-polkit) |
| **Tier 1** | `tools/system/greeter-{apply,restore}.sh` (1,323 / 566 L) | Root (`sudo`), drops to `plasmalogin` / file owner via `setpriv --no-new-privs` | Symlink refusal, 1 MiB cap, `env -i`, `python3 -I`, 0700 backups, refuses `PF_GREETER_ROOT` as root | [§3.5](#35-the-login-greeter-styling-root-writing-into-the-greeters-home) |
| **Tier 1** | `tools/system/plymouth-{install,uninstall}.sh` (504 / 304 L) + initramfs script | Root (`sudo`) at install; Plymouth early boot | Filtered greeting/layout (`python3 -I`), copies only `*.png`/`*.script`/`*.plymouth`, initramfs never sees passphrase text | [§3.4](#34-the-boot-splash-installer-root-and-the-boot-splash-early-boot) |
| **Tier 1** | `packaging/arch/plasma-fusion-rebuild` (129 L) | Root (Arch AUR `libalpm` post-transaction hook) | Read-only version comparison; prints rebuild hints only, changes no files | [§1](#1-what-users-can-and-cannot-expect) |
| **Tier 2** (compositor, greeter, restricted D-Bus, in-process C++) | `archledger/kwin` (optional full profile) | User compositor (`kwin_wayland`); replaces distro KWin package | Opt-in only (`--full`); signed fork tags, version-locked set, reversible `--full-restore` | [§3.13](#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin) |
| **Tier 2** | `packages/lockscreen/org.plasmafusion.lockshell/` | User inside `kscreenlocker_greet` | PAM/kscreenlocker authentication unchanged; QML error falls back to stock lock screen; message text never shown | [§3.2](#32-the-lock-screen-the-locked-session) |
| **Tier 2** | `packages/sddm-theme/` | SDDM greeter user (`sddm`) | Opt-in via `greeter-apply.sh`; delegates authentication to SDDM/PAM | [§3.5](#35-the-login-greeter-styling-root-writing-into-the-greeters-home), [§3.12](#312-in-process-c-plugins-sddm-theme-and-notifications-wrapper) |
| **Tier 2** | `packages/copytext-cpp/` (`plasma-fusion-copytext-overlay`) + `packages/copytext/plasma-fusion-copytext` (255 L Bash) | Session-bus user helper with KWin `X-KDE-DBUS-Restricted-Interfaces` (`ScreenShot2`) | Compiled root-owned binary only; `Start()` always covers screens visibly and returns nothing; mode 0700 runtime dir cleaned after OCR; bounded `LayerTop` pins (8 / 96 MiB); ZXing QR/barcode decoder never auto-opens URLs; allowlisted OCR languages | [§3.10](#310-copy-texts-selection-overlay-kwins-screenshot-permission) |
| **Tier 2** | `packages/decoration-cpp/`, `packages/navigation-cpp/` | In-process C++ plugins inside `kwin_wayland` | Exact KDecoration + Qt ABI gate on `decoration-cpp` (`#305`) and exact KWin ABI gate + runtime version check on `navigation-cpp`; ASan/UBSan + `pfdeco-fuzz` in CI | [§3.8](#38-compiled-plugins-inside-kwin) |
| **Tier 2** | `packages/style-cpp/` (`plasmafusionstyle.so`) | In-process `QProxyStyle` loaded by every Qt 6 application in the session | Exact-Qt + min-KF6 ABI gate (`built-against/style`) falls back to Breeze; ASan/UBSan in CI | [§3.12](#312-in-process-c-plugins-sddm-theme-and-notifications-wrapper) |
| **Tier 2** | `packages/launcherentry-cpp/` (`org.plasmafusion.launcherentry`) | In-process QML module loaded optionally by the dock inside `plasmashell` | Links only public `Qt6::{Core,DBus,Qml}`; strict URI/key validation, numeric clamping, bounded senders/apps (`256` / `64`), automatic `serviceUnregistered` cleanup, silent fallback when absent; ASan/UBSan in CI | [§3.12](#312-in-process-c-plugins-sddm-theme-and-notifications-wrapper) |
| **Tier 2** | `packages/notifications-cpp/` (Fedora 44+ optional) | Private-path `plasmashell` plugin + launch selector + `pidfd`/`SIGUSR2` watcher | Exact `plasma-workspace` source+build version match, vendor unit SHA-256 pin, verified plugin load check, auto-fallback to stock | [§3.12](#312-in-process-c-plugins-sddm-theme-and-notifications-wrapper) |
| **Tier 2** | `packages/kcm-cpp/`, `packages/quicklook-cpp/` | In-process System Settings KCM / standalone Qt viewer (`plasma-fusion-quicklook`) | KCM uses arg-list `QProcess` with timeouts and 8 MiB import cap; Quick Look enforces `libarchive` format/filter allowlist (no extraction), `MarkdownNoHTML` + deny-all `OfflineNetworkAccessManagerFactory`, and bounded RFC 4180 CSV; both tested under ASan/UBSan (`kcmctl-fuzz`, `quicklook-fuzz`) | [§3.7](#37-shell-widgets-running-commands), [§3.12](#312-in-process-c-plugins-sddm-theme-and-notifications-wrapper) |
| **Tier 3** (network, login gate, user services, parsers, shell exec) | `packages/portal-login/plasma-fusion-portal-login` (1,115 L) | User helper invoked only on explicit Quick Settings **Sign in** click | Strict `http`/`https` allowlist, HSTS/loopback/credential rejection, 4 s timeout, 64 KiB read cap, `allow_redirects=False`, zero cookies, ClusterFuzzLite Atheris fuzzer | [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `packages/plasmoids/org.plasmafusion.weathercard/` | User inside `plasmashell` (opt-in after picking a location) | Uses Plasma's own `weather` data engine; `isSafeSource` allowlist; polling `>= 10 min` | [§1](#1-what-users-can-and-cannot-expect), [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `tools/device/gate/plasma-fusion-gate.sh` (3,411 L) | Pre-desktop login environment stub (`timeout -k 1 4`) | Always exits 0; no GUI/D-Bus/systemd calls; atomic same-dir rename; fail-safe disable on unknown versions | [§3.3](#33-the-login-check-before-the-desktop-starts) |
| **Tier 3** | `tools/device/profile-io.py` (6,506 L) | User CLI (`plasma-fusion export` / `import` / `tiling-shortcuts`) | `O_NOFOLLOW` / `O_NONBLOCK` regular-file reads (8 MiB profile cap), strict shortcut allowlist, snippet bounds, App Pair `Exec` injection refusal, Workspace Set bounds (`32` sets / `1..12` apps), atomic `0600` writes | [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `packages/workspacesets/plasma-fusion-workspace-set` (1,430 L), `packages/gpu-launch/plasma-fusion-gpu-launch` (550 L), `packages/clipboard-plain/plasma-fusion-clipboard-plain` (482 L) | User helpers (Named Workspace Sets; launcher discrete-GPU launch; clipboard plain-text strip) | Local-only `.desktop` parsing, strict `SET_ID_RE`/`DESKTOP_ID_RE` validation, `O_NOFOLLOW` + `0600` atomic JSON/IPC writes, zero `shell=True`, zero network; shell-free `.desktop` `Exec=` dispatch via `kstart --`; Wayland `ext_data_control_v1`/`zwlr_data_control_v1` reader honoring `x-kde-passwordManagerHint=secret` with 1 MiB / 64 KiB caps | [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `packages/dragshelf/plasma-fusion-dragshelf` (1,876 L) | User helper (`org.plasmafusion.dragshelf` staging shelf) | Local-only `file://` allowlist (`MAX_BATCH_ITEMS=64`); `O_NOFOLLOW` bounded XDG `kio/servicemenus/*.desktop` parsing (256 KiB cap, raw `Exec=` never returned, shell-free `run-action`); `dir_fd` symlink-refusing private `0600` no-clobber ZIPs (`4,096` entries / `512 MiB`); `NameHasOwner` query without activating `kdeconnectd`; strictly user-initiated local-network KDE Connect / `localsend-cli` sends | [§1](#1-what-users-can-and-cannot-expect), [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `packages/livechips-v4l2/plasma-fusion-v4l2-readers` (385 L), `packages/privacy-killswitch/plasma-fusion-camera-kill` (608 L), `packages/presentation/plasma-fusion-presentation` (1,489 L) | User helpers (V4L2 camera reader detection; zero-root WirePlumber camera kill switch; Presentation Privacy Curtain orchestrator) | Readlink-only `/proc` scan (never opens `/dev/video*`); `O_NOFOLLOW` atomic `0600` drop-in/state writes with marker-checked unlink; strict `--excluded-apps` token regex; bounded `shell=False` subprocesses | [§3.7](#37-shell-widgets-running-commands), [§6](#6-input-validation-at-each-boundary) |
| **Tier 3** | `packages/appicons/`, `packages/powerfx/` | User systemd services (`NoNewPrivileges=yes`, `LockPersonality=yes`, `RestrictNamespaces=yes`, `SystemCallFilter=@system-service`, `RestrictAddressFamilies=AF_UNIX`, `UMask=0077`, memory/CPU/IO limits) | Path-traversal & symlink refusal in `app-icons`; child-process timeout; private `0700` state-dir lock fallback in `powerfx`; ClusterFuzzLite on `app-icons` parser | [§3.6](#36-user-services-data-from-other-packages) |
| **Tier 3** | `plasma5support` `executable` callers (13 QML files) | User inside `plasmashell` and KWin scripts | Typed params, regex allowlists, and explicit single-quoting before shell invocation | [§3.7](#37-shell-widgets-running-commands), [§5](#5-common-weaknesses-countered) |

## 1. What users can and cannot expect

Plasma Fusion is a theme and shell for KDE Plasma 6 ([`ARCHITECTURE.md`](ARCHITECTURE.md)). Almost
all of it runs as the logged-in user inside Plasma's own processes. The parts that run as root,
extend the compositor or every Qt 6 process, request restricted D-Bus interfaces, make explicit
network requests, or run before the desktop starts are what this case is about.

### You can expect

- **The per-user install stays in your HOME.** `fusion-config.sh` (`plasma-fusion setup`) changes
  files in your HOME only, copies every file it may change to
  `~/.local/state/plasma-fusion/backup-<time>/` first, and `plasma-fusion restore`
  (`fusion-restore.sh`) puts them back ([`parts/device.md`](parts/device.md)). `--dry-run` shows
  every change without making one.
- **Root only where it is needed, and only when you ask.** Apart from package installation and
  updates (and `scripts/install.sh` / `tools/system/arch-full-restore.c` when you invoke them), the
  components that run as root are the charge-limit helper (through `pkexec`, section 3.1), the
  optional installers for the login greeter and boot splash (started with `sudo`, sections 3.4 and
  3.5), and the Arch AUR pacman hook (`packaging/arch/plasma-fusion-rebuild`, which only reads
  versions and prints rebuild advice). The packages have no install scriptlets, no setuid files, and
  no persistent system daemons (`packaging/fedora/plasma-fusion.spec`, `packaging/arch/PKGBUILD`,
  `packaging/debian/`); the only shipped system unit is a static, disabled-by-default oneshot
  (`plasma-fusion-charge-limit.service`, no `[Install]` section) triggered on demand by udev only
  when `/var/lib/plasma-fusion/charge-limit.conf` exists (section 3.1).
- **The lock screen does not decide who gets in.** The Plasma Fusion lock screen is QML that
  `kscreenlocker`'s greeter loads; the password is checked by `kscreenlocker` and PAM, unchanged
  from upstream Plasma 6.7/6.8. If the QML fails to load, `kscreenlocker`'s built-in lock screen is
  used ([`parts/lockscreen.md`](parts/lockscreen.md), "Authentication contract").
- **Notifications stay private on the lock screen.** By default the lock screen shows one card per
  app with a count, no titles, and never message text (`showNotificationSummaries` defaults to
  `false`; `packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/config.xml`).
- **The boot splash never sees your disk passphrase.** Plymouth gives the theme script only the
  prompt and the number of typed characters (`pf_display_password(prompt, bullets)` in
  `packages/plymouth/plasma-fusion.script.in`).
- **Zero unsolicited background network traffic and no telemetry.** Plasma Fusion opens no
  background network connections by default and binds no listening sockets. Network activity occurs
  only in four explicit user-initiated paths: (1) `scripts/install.sh` when you run it to fetch
  verified release assets or configure repositories, (2) `plasma-fusion-portal-login` only when you
  click **Sign in** on a portal-flagged Wi-Fi connection ([`parts/portal-login.md`](parts/portal-login.md)),
  (3) the weather card (`packages/plasmoids/org.plasmafusion.weathercard/contents/ui/main.qml`),
  which asks Plasma's own `weather` data engine only after you configure a location (polling
  interval enforced at `>= 10` minutes), and (4) `plasma-fusion-dragshelf`
  ([`parts/shell-dragshelf.md`](parts/shell-dragshelf.md)), which performs zero background probes
  while idle (closed without a drop, or open while empty), checks `org.freedesktop.DBus.NameHasOwner`
  so `kdeconnectd` is never unsolicitedly activated, and initiates KDE Connect or `localsend-cli`
  transfers over the local network only when you click a send target.
- **After a Plasma or Qt update, version-bound parts step aside.** After an update of Plasma, KWin,
  `kscreenlocker`, `libplasma`, `KDecoration`, or Qt, the login check switches version-bound parts
  off until the new versions are tested or rebuilt: KDE's own lock screen and Folder View desktop
  come back, the tablet navigation effect stays off unless `built-against/navigation` matches the
  installed KWin version, the widget style falls back to Breeze unless `built-against/style` matches
  the installed Qt version and a compatible KDE Frameworks 6 release, and the compiled decoration is
  replaced by the Plasma Fusion Aurorae theme ([`parts/gate.md`](parts/gate.md)). The check reads
  versions from `rpm`, `pacman`, `dpkg`, or Nix; when none answers, the versions count as unknown
  and the parts step aside with a notification saying why.
- **Cryptographically signed releases.** Annotated release tags (`vX.Y.Z`) and `SHA256SUMS.asc` are
  signed by the pinned Ed25519 release key (`.github/release-signing-key.asc`); Copr RPMs, Launchpad
  PPA packages, and the Arch `[plasma-fusion-full]` repository database and packages
  (`.github/arch-repo-signing-key.asc`) are signed by their channel keys
  ([`security/VERIFY.md`](security/VERIFY.md)).

### You cannot expect

- **Protection from programs that run as you.** Any program running under your account can change
  your Plasma Fusion files, including the lock screen QML in `~/.local/share`, which Plasma loads
  before the system copy. This is how Plasma works for every theme; Plasma Fusion adds no defence
  against it.
- **A password prompt for the charge limit by default.** Whoever sits at the active local session
  can change the battery charge limit without a password, by design (section 3.1). Remote and
  inactive sessions cannot. Hardened installations can override this with a 3-line polkit rule
  ([`security/AUDIT-GUIDE.md`](security/AUDIT-GUIDE.md#requiring-authentication-for-charge-limit)).
- **Signed CI artifacts or digest-pinned CI base images.** Releases and channel packages are signed,
  but CI workflow artifact RPMs (kept 14 days) are unsigned, and CI workflow containers use mutable
  distribution tags (`fedora:44`, `archlinux:base`, `debian:testing`, `ubuntu:26.10`, and KDE
  neon's `plasma:user`). Install a signed release or build from verified source.
- **Review by more than one person.** One maintainer writes, reviews, and signs every release
  ([`GOVERNANCE.md`](../GOVERNANCE.md), bus factor 1). There has been no independent third-party
  security audit.
- **Zero-day parity with distro KWin patches on the opt-in full profile.** The stock profile uses
  your distribution's stock KWin with zero lag. The opt-in full profile replaces stock KWin with the
  maintained `archledger/kwin` fork, which tracks KDE's stable `Plasma/6.8` branch on a tag-day /
  weekly integration cadence and can lag distro security backports by days (section 3.13).
- **Support outside the tested platform.** Plasma Fusion targets Plasma 6.7 and 6.8 (tested on
  Plasma 6.8.4, KDE Frameworks 6.33, and Qt 6.11.3 across Fedora 44, Arch Linux, Ubuntu 26.10,
  Debian testing, KDE neon, and NixOS). Older Plasma series (`<= 6.6`) are refused.
- **Fixes for KDE's own code.** Security problems in Plasma, KWin, `kscreenlocker`, PAM, SDDM, or
  Plymouth belong to their upstream projects ([`SECURITY.md`](../SECURITY.md)).

## 2. Threat model

### What is protected

| Asset | Why it matters |
|---|---|
| The locked session | A locked screen must not open without authentication. |
| Passwords and passphrases | Typed into the lock screen, SDDM greeter, and boot splash prompt. |
| The system (root) | The installer, Arch restore helper, charge-limit helper, and root installers must not grant privilege beyond their narrow task. |
| The user's settings and files | Setup and user services edit many KDE files; changes must be bounded and reversible. |
| Being able to log in | The login check and optional notification wrapper run before the desktop starts; neither may block login. |
| Private data on the lock screen and screen captures | Notification contents on a locked session and screen images captured by `copytext`. |
| The source, packages, and repositories | What users install comes from signed tags, verified release assets, and distribution channels. |

### Who might attack, and how

| Actor | Can | Wants |
|---|---|---|
| A1: another local user at the computer (a shared machine) | use the active session's polkit rights while at the console, or plant files/symlinks in shared paths | root, or tampering with another user's files |
| A2: a remote or inactive session (SSH, a second seat) | run commands as some user | the charge-limit action, root |
| A3: someone at a locked screen, greeter, or boot prompt | type, touch, plug in devices | get past the lock, read notifications |
| A4: a package or Flatpak with crafted metadata, or a USB/network peer | supply `.desktop` files, SVGs, device names, or hostile captive-portal HTTP/HTML/DHCP replies | code execution or unsafe browser URLs as the user |
| A5: a contributor or a pull request | propose code, open pull requests | get malicious code merged or run in CI with secrets |
| A6: a compromised upstream action, package, or mirror | change what CI runs, tamper with release mirrors, or serve altered packages | tamper with builds, hijack installs, or shadow system packages |

Out of scope: a program already running as the user (it owns the session; section 1), root on the
machine, and defects in KDE's or the distribution's own code.

## 3. Trust boundaries

Each boundary, what crosses it, and how it is guarded.

### 3.1 The charge-limit helper (user to root, through pkexec and polkit)

- The quick settings tile runs `pkexec /usr/libexec/plasma-fusion/plasma-fusion-charge-limit set N`
  (`packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/services/ChargeLimit.qml`;
  `/usr/lib/plasma-fusion/` on Arch, store path on NixOS).
- The polkit action `org.plasmafusion.charge-limit` allows only that one program
  (`org.freedesktop.policykit.exec.path`) and only for the active local session: `allow_active=yes`,
  `allow_inactive=no`, `allow_any=no`
  (`packages/power/charge-limit/org.plasmafusion.charge-limit.policy`).
- `pkexec` starts it with a minimal environment. The helper sets `set -euo pipefail` and `LC_ALL=C`,
  pins `PATH` to trusted system directories, refuses `PF_CHARGE_LIMIT_ROOT` whenever run as root,
  accepts only `get`, `set` with a whole number from 50 to 100, `clear`, or `apply`, refuses
  privileged operations without root (exit 77) and `set` while TLP manages the thresholds (exit 69),
  and writes only the `charge_control_*_threshold` files of built-in batteries (not of a pen or
  mouse battery) (`packages/power/charge-limit/plasma-fusion-charge-limit`).
- When `set` succeeds with `50..99`, it atomically persists `END=<N>` to
  `/var/lib/plasma-fusion/charge-limit.conf` (via `mktemp` inside `/var/lib/plasma-fusion`,
  `chmod 0644`, and `mv -fT`), refusing symlinks and non-regular files on both the directory and
  state file; `set 100` and `clear` remove the state file.
- Across reboots and suspend/resume, `90-plasma-fusion-charge-limit.rules` triggers the static
  sandboxed unit `plasma-fusion-charge-limit.service` (only when `charge-limit.conf` exists) and
  `plasma-fusion-charge-limit-sleep` invokes `plasma-fusion-charge-limit apply` on `post` resume
  (NixOS wires `systemd.packages`, `services.udev.packages`, and `powerManagement.resumeCommands` in
  `packaging/nix/module.nix`). `apply` never `source`s the state file: it enforces size `1..64`
  bytes and a single line matching `^END=([5-9][0-9])$`, steps aside silently if the file is absent,
  TLP manages thresholds (with offline `systemctl --root=/` fallback when `AF_UNIX` is blocked), or
  no threshold-capable battery exists.

### 3.2 The lock screen (the locked session)

- `kscreenlocker_greet` loads the QML of `org.plasmafusion.lockshell`; KWin starts it, with the
  shell chosen by `PLASMA_DEFAULT_SHELL` in KWin's environment only
  (`tools/device/lockscreen-enable.sh`).
- The QML keeps every authentication handler of upstream Plasma 6.7/6.8's lock screen; PAM decides
  ([`parts/lockscreen.md`](parts/lockscreen.md), "Authentication contract"). The QML cannot unlock
  on its own: the greeter checks the authenticator before it quits (same page).
- The password field keeps Plasma's rules: no undo, sensitive-data input-method hints, reveal only
  when KDE's `lineedit_reveal_password` permission allows it, cleared before the computer suspends
  (`PasswordField.qml`, `MainBlock.qml`, and `LockScreenUi.qml` in
  `packages/lockscreen/org.plasmafusion.lockshell/contents/lockscreen/`).
- With notification cards switched off, the lock screen does not even register with the
  notification server ([`parts/lockscreen.md`](parts/lockscreen.md), review findings).
- Recovery if it ever misbehaves: `loginctl unlock-session` from a text console or SSH
  ([`parts/lockscreen.md`](parts/lockscreen.md)).

### 3.3 The login check (before the desktop starts)

- `startplasma` sources `~/.config/plasma-workspace/env/plasma-fusion-gate.sh` at every login and
  waits for it without a time limit. The stub therefore runs the check as its own process under
  `timeout -k 1 4`, with no input and its output discarded, and never exits the sourcing shell
  ([`parts/gate.md`](parts/gate.md), "When a login runs it").
- The check always exits 0, starts no GUI program, and makes no D-Bus or systemd call at login
  (`tools/device/gate/plasma-fusion-gate.sh`, header). It records each change before making it,
  writes each file to a temporary file next to it and renames it over the original (permissions
  kept), and undoes a change only while the value is still the one it wrote (same file).

### 3.4 The boot splash installer (root) and the boot splash (early boot)

- `tools/system/plymouth-install.sh` is run by an administrator with `sudo`. It refuses unknown
  options, needs root (except `--dry-run`), does not install the script plugin with `dnf` while an
  offline update is scheduled, copies only `*.png`, `*.script`, and `*.plymouth` files from the
  theme directory, installs a fresh copy and swaps it in, and restores SELinux labels. With
  `--select` it first keeps the previous initramfs, theme name, and `plymouthd.conf` for
  `plymouth-uninstall.sh`.
- The greeting name and the keyboard label it draws come from the account database and
  `/etc/vconsole.conf` and are filtered first (section 6). The greeting is drawn by
  `python3 -I -B`, which ignores the caller's Python environment, user site packages, and the
  current directory; the keyboard label's short name is looked up in `evdev.xml` by `python3 -I -`
  the same way.
- In the initramfs the theme script only draws; Plymouth and `systemd-cryptsetup` handle the
  passphrase (section 1).

### 3.5 The login greeter styling (root writing into the greeter's home)

- `tools/system/greeter-apply.sh` runs as root but does everything inside the `plasmalogin` user's
  home as that user, through `setpriv --reuid ... --no-new-privs`, so a link planted there cannot
  make root write elsewhere. The KDE tools run with a cleared environment (`env -i`).
- `--display-from FILE` refuses a link and files over 1 MiB, reads the file as its owner, not as
  root, and accepts it only if it parses as KWin's output configuration. That parse
  (`display_summary`) runs `python3 -I -c` as root with a cleared environment (`env -i`), so
  nothing from the caller's directory or environment is imported.
- Work directories come from `mktemp -d` with mode 0700; backups go to
  `/var/lib/plasma-fusion/greeter-backup-<time>/` with mode 0700; `greeter-restore.sh` puts them
  back and never follows symlinks stored in backups.
- On SDDM it writes only root's files: `/etc/sddm.conf.d/kde_settings.conf`, `/etc/sddm.conf`, and
  the theme's `theme.conf.user`, each next to its target first and then renamed. It refuses a theme
  directory anyone but root can write to and any of the three files that is a link (root would copy
  what it points to, the rename would replace it), and `greeter-restore.sh` leaves a link it finds
  there alone. `PF_GREETER_ROOT`, the tests' system tree, is refused for root by both scripts, so
  root never writes through a tree another user prepared. `--check` reads only files every user can
  read and needs no root.

### 3.6 User services (data from other packages)

- `plasma-fusion-powerfx` and `plasma-fusion-app-icons` run as the user with `NoNewPrivileges=yes`,
  a memory limit (32 MiB and 512 MiB), lower CPU priority (`Nice=10`), and, for the icons, idle I/O
  priority (`packages/powerfx/plasma-fusion-powerfx.service`,
  `packages/appicons/plasma-fusion-app-icons.service`).
- The app icons service reads every installed app's `.desktop` file and icon, including Flatpaks
  and the user's own entries: data from any package (actor A4). Icon names that contain `/` are
  skipped, desktop ids have `/` replaced, files are copied without following links, and the drawing
  runs in a child process with time limits (`packages/appicons/plasma-fusion-app-icons`).

### 3.7 Shell widgets running commands

- Thirteen QML files across widgets (including `org.plasmafusion.launcher` and
  `org.plasmafusion.dragshelf`) and the snap script run
  KDE tools or bundled helpers through Plasma's `plasma5support` `executable` data engine, which
  passes a command line to a shell. Values that come from outside the widget are typed, allowlisted,
  or single-quoted before they are put in a command (section 6).
- The settings module runs its tools with an argument list (`QProcess`) and time limits, without a
  shell (`PlasmaFusionKcm::runTool` in `packages/kcm-cpp/src/kcm.cpp`), and caps imported settings
  files at 8 MiB while refusing FIFOs and special files.

### 3.8 Compiled plugins inside KWin

- The window decoration (`packages/decoration-cpp`) and the tablet navigation effect
  (`packages/navigation-cpp`) run inside `kwin_wayland`, which sees all input. They are compiled C++
  plugins built on KDE's and Qt's libraries ([`ARCHITECTURE.md`](ARCHITECTURE.md), "Compiled
  parts").
- The login check verifies `built-against/decoration` (read strictly from system `XDG_DATA_DIRS`,
  never `~/.local/share`) against both the installed `kdecoration` and `qt` upstream versions
  exactly (`#305`; never compared against `kwin`, `#194`) and falls back to Aurorae (or Breeze) on
  mismatch across logins and `deploy` (sections 1 and 3.3, [`parts/gate.md`](parts/gate.md)).
- The navigation effect checks the running KWin version at start and stays idle when it does not
  match the version it was built against (or when stock KWin lacks the offscreen opacity capability)
  (`packages/navigation-cpp/src/plugin/fusionnavigation.cpp`). In addition, the login check verifies
  `built-against/navigation` against the installed KWin package before login and disables the effect
  on mismatch (sections 1 and 3.3).

### 3.9 CI and the supply chain

- Every GitHub Action is pinned to a commit hash; every workflow starts with a read-only or empty
  token and widens it per job only where needed; checkouts do not keep credentials
  (`persist-credentials: false`) ([`parts/ci.md`](parts/ci.md), `.github/workflows/`).
- Workflows are audited by `zizmor` and `actionlint` (`workflow-audit`), code by CodeQL for
  Actions, C/C++, JavaScript, and Python (`codeql`; C/C++ uses `build-mode: none`), and repository
  controls by OpenSSF Scorecard (`scorecard`). Dependabot proposes action updates after a 7-day
  cooldown (`.github/dependabot.yml`). Secret scanning and push protection are on.
- The labeler runs on pull requests from forks with a write token (`pull_request_target`) but checks
  out and executes nothing from the pull request (`.github/workflows/labeler.yml`).
- The `main` branch cannot be deleted or force-pushed; pull requests require three passing checks
  (`DCO and attribution`, `REUSE compliance`, `plasma-fusion RPM (Fedora 44)`). No approval is
  required because the maintainer is the only reviewer ([`parts/ci.md`](parts/ci.md), "Repository
  settings").
- Official releases sign the git tag (`vX.Y.Z`) and `SHA256SUMS.asc` with the Ed25519 release key
  (`.github/release-signing-key.asc`), Copr signs RPMs with its project key, Launchpad signs PPA
  packages after `debsign` source upload, and `archledger/plasma-fusion-full-arch` verifies build
  provenance attestations before signing Arch full-profile sets with the dedicated Arch repository
  key (`.github/arch-repo-signing-key.asc`). By contrast, CI workflow artifact RPMs (kept 14 days)
  are unsigned, and CI jobs use mutable base image tags (`fedora:44`, `archlinux:base`,
  `debian:testing`, `ubuntu:26.10`, and KDE neon's `plasma:user`).
- `packaging/patches/` holds optional local rebuild recipes for Fedora packages needing an upstream
  fix ahead of Fedora's release; nothing there is installed automatically.

### 3.10 Copy text's selection overlay (KWin's screenshot permission)

- `plasma-fusion-copytext-overlay` (package `plasma-fusion-copytext`) may call KWin's restricted
  `org.kde.KWin.ScreenShot2`, as Spectacle and `plasmashell` may: KWin allows it to the executable
  that its desktop file names in `Exec=` (`X-KDE-DBUS-Restricted-Interfaces`), the installed
  program in the helper directory, which only root writes. No other program gets it: a script could
  not be given the permission without giving it to its interpreter, hence a compiled program
  ([`parts/copytext-cpp.md`](parts/copytext-cpp.md)).
- It takes pictures only when `Start()` (or `StartMode()`) is called on the session bus, and each
  call shows them at once over every screen (or, when KWin refuses, Spectacle's selection): a capture
  is never silent. `Start()` takes nothing and returns nothing, so a caller cannot get a picture
  through it; any program of the user can call it, and such a program is out of scope (section 2).
- The pictures stay in the program's memory until the selection ends:
  - **OCR mode:** only the chosen area is written, into a new directory of mode 0700 in the user's
    runtime directory, for the Bash helper beside the program (`plasma-fusion-copytext --image`,
    255 lines), and the directory is removed once the helper ends (`Overlay::read` in
    `packages/copytext-cpp/src/overlay.cpp`; the `copytext-flow` test checks the mode and removal).
    The inline OCR language selector (`ocrlang.cpp`) allowlists `1..4` installed language codes
    before persisting them to `spectaclerc`.
  - **Pin-to-Screen mode (`pin.cpp`):** floats cropped pixels in `LayerShellQt::LayerTop` windows
    backed by an in-memory `image://pin/<id>` provider capped at 8 pins and 96 MiB total pixel
    bytes; nothing is written to disk unless the user explicitly presses `Ctrl+S`.
  - **Color picker mode (`colorpicker.cpp`):** samples the in-memory capture directly to compute
    OKLCH, HEX, and RGB strings without writing files.
  - **QR/barcode mode (`barcode.cpp`):** decodes cropped pixels offline via `ZXing` (with argument-
    list `zbarimg --quiet --oneshot --raw` fallback), validates strict UTF-8 and strips control and
    BiDi characters from OSD previews, never writes binary payloads to the clipboard, and never
    auto-opens decoded URLs (the OSD explicitly notes `(URL not opened)`).

### 3.11 The installer and Arch full-profile restore (`scripts/install.sh`, `arch-full-restore.c`)

- `scripts/install.sh` (POSIX `sh`) runs as the unprivileged user, performs read-only
  system checks first, prints the exact commands it will run, and asks for confirmation before
  calling `sudo` for package installation or repository setup (`--dry-run` stops before any change).
- By default, all downloaded release files (`.deb` packages, release tarball for Arch
  `--full-restore`, `arch-full-restore.c`) are verified against `SHA256SUMS` signed by the pinned
  release key (`F35053398E3C80FE20891B82C10B8492BD7F30C6`, verified via `gpg --status-fd 1` in a
  temporary `GNUPGHOME`). Signature verification is skipped only when the user explicitly opts out
  via `--insecure-no-sig` or `PLASMA_FUSION_INSECURE_NO_SIG=1`, in which case downloads are checked
  only against unsigned `SHA256SUMS`. For Arch `--full`, `install.sh` embeds and verifies the Arch
  repository key (`1F324F69214A9DCCCDD8B33857056F29967C6E0E`) and validates any pre-existing
  `[plasma-fusion-full]` section before modifying `/etc/pacman.conf`.
- On Arch, a full-profile restore or uninstall requires a TTY or SSH session outside Plasma
  (exit 3 inside Plasma, except for `--dry-run`). Only `--full-restore` builds the eight stock
  packages. It takes `packaging/arch/PKGBUILD` from the verified release tarball and builds
  in a clean chroot. The inline `ns-chroot.c` helper (`CLONE_NEWUSER | CLONE_NEWNS`) is a
  fallback when the usual chroot mounts are unavailable.
- Both operations compile `arch-full-restore.c` against the host's `libalpm`. If the installed
  source is missing or lacks a core package name such as `plasma-fusion-launcherentry`, the
  installer fetches the signed release asset and checks the names again. The helper runs as
  root and restores stock `kwin` in one transaction. Restore checks package versions and
  repository snapshots before the swap; uninstall removes Plasma Fusion. A failed commit can
  leave a partial installation. The [installer](parts/installer.md) keeps the recovery record
  until it verifies the result and finishes cleanup.

### 3.12 In-process C++ plugins, SDDM theme, and notifications wrapper

- **`packages/style-cpp` (`plasmafusionstyle.so`):** Because a Qt 6 widget style plugin is loaded
  into every Qt Widgets and Kirigami (`qqc2-desktop-style`) application in the session, an ABI
  mismatch against Qt can crash every Qt app on launch. The login check (`plasma-fusion-gate.sh`)
  compares `built-against/style` (`qt=`, `kf=`) against the installed Qt version (exact match,
  stripping only Debian/Ubuntu `+dfsg`/`+ds`/`+repack` suffixes) and KDE Frameworks version
  (`>= built`, same major series); any mismatch or missing record switches the session back to
  Breeze before the desktop starts ([`parts/style-cpp.md`](parts/style-cpp.md)).
- **`packages/notifications-cpp` (optional Fedora 44+ RPM):** Installed outside Qt's default plugin
  search path (`%{_libdir}/libexec/plasma-fusion/qt6/`). `plasma-fusion setup` installs a user
  drop-in (`20-plasma-fusion-notifications.conf`) for `plasma-plasmashell.service` that checks the
  SHA-256 digest of the vendor unit, runs `plasma-fusion-notifications-select` (which verifies exact
  equality between installed `plasma-workspace` and both `source-plasma-workspace=` and
  `plasma-workspace=` in `built-against/notifications`, confirms a Fusion theme is active, and runs
  `plasma-fusion-notifications-check` to test plugin load), and prepends `QT_PLUGIN_PATH` only on an
  exact single-line match. After launch, `plasma-fusion-notifications-watch` monitors the admitted
  `plasmashell` invocation via Linux `pidfd` (`os.pidfd_open` / `signal.pidfd_send_signal` with
  `SIGUSR2`) so a QML failure records `qml-blocked` and restarts on stock automatically
  ([`parts/notifications-cpp.md`](parts/notifications-cpp.md)).
- **`packages/quicklook-cpp` (`plasma-fusion-quicklook`):** Runs as a regular user Qt/QML process
  rendering local files selected in Dolphin via Qt Quick, Qt PDF, Qt Multimedia, and KIO
  thumbnailers; it holds no extra privileges and exposes no network server. `quicklook-fuzz`
  exercises the bounds of three local file parsers under ASan/UBSan:
  - **Streaming archive inspector (`archivelist.cpp`):** uses an explicit `libarchive` format/filter
    allowlist (`zip`, `tar`, `7z`, `cpio`, `ar`/`deb`, `rar`/`rar5`; `gzip`, `bzip2`, `xz`, `zstd`,
    `lzma`, `none`), never extracts files to disk or follows symlinks, strips leading slashes,
    traversal segments, NUL/C0/C1/ANSI/BiDi controls from entry paths and symlink targets, and caps
    inspection at 2,000 entries, 64 MiB compressed reads, 256 MiB decompressed skips, and 512-char
    display paths.
  - **Offline Markdown viewer (`markdown.cpp`, `offlinenetwork.cpp`):** renders up to 256 KiB via
    `QTextDocument::MarkdownNoHTML` (raw HTML disabled), strips images to `[alt]` placeholders,
    allowlists only `http://` and `https://` links, and installs a deny-all
    `OfflineNetworkAccessManagerFactory` on the QML engine so previewed Markdown can never initiate
    network requests.
  - **RFC 4180 CSV/TSV parser (`csv.cpp`):** bounds input at 512 KiB, 2,000 rows, 100 columns, and
    4,096 chars per cell.
- **`packages/launcherentry-cpp` (`org.plasmafusion.launcherentry`):** Loaded optionally by
  `org.plasmafusion.dock` inside `plasmashell` via `LauncherEntries.qml` to advertise Unity
  launcher availability (`/Unity` and `com.canonical.Unity` via a ref-counted per-connection
  registration that tolerates existing owners) and receive `com.canonical.Unity.LauncherEntry.Update`
  D-Bus signals from browsers and Electron apps. Links
  only public `Qt6::Core`, `Qt6::DBus`, and `Qt6::Qml` (zero private Plasma/KWin headers, zero
  elevated privileges, zero network or filesystem access). Untrusted D-Bus payloads are sanitized
  before reaching QML: URIs reject non-`application://` schemes, path separators, traversal
  segments, NUL/control characters, invalid percent-escapes, oversized IDs (`> 256` chars), and
  JavaScript prototype keys (`__proto__`, `constructor`, `prototype`); counts clamp to `0..999999`
  and progress clamps to `0.0..1.0` with `NaN`/infinity/wrong types ignored; tracked state is
  bounded to `256` senders and `64` apps per sender, cleaned up automatically on
  `QDBusServiceWatcher::serviceUnregistered`; and `/org/kde/notificationmanager/jobs` is ignored so
  Plasma's KIO job bridge stays isolated in `TransferJobs.qml`. Exercised under ASan/UBSan in CI.
- **`packages/sddm-theme/`:** Installed to `/usr/share/sddm/themes/plasmafusion/` as inactive files
  until an administrator explicitly runs `greeter-apply.sh`. Runs under the unprivileged `sddm`
  greeter user and delegates all credential checks to SDDM and PAM.

### 3.13 Stock vs Full Profile Trust Comparison and `archledger/kwin`

Plasma Fusion ships two explicitly separate distribution profiles
([`full-profile.md`](full-profile.md), [ADR 0001](adr/0001-two-profile-distribution.md)):

| Trust Dimension | Stock Profile (Default) | Full Profile (`--full`, opt-in on Fedora 44, Fedora 45 and Arch) |
|---|---|---|
| **Compositor binary** | Distribution's stock `kwin` | Maintained `archledger/kwin` fork (`kwin` `.pfN` on Fedora Copr; `kwin-fusion` on Arch) |
| **KWin security update cadence** | Distribution's own zero-day cadence | Fork's tag-day / weekly integration cadence; can lag distro security fixes by days |
| **Repository trust & precedence** | Standard distro repos + Copr (`archledger/plasma-fusion`) / AUR / PPA / signed release `.deb` / NixOS | **Fedora:** separate unlisted Copr `archledger/plasma-fusion-full` with DNF versionlock on KWin.<br>**Arch:** separate signed repo `[plasma-fusion-full]` placed **above `[core]` and `[extra]`** in `/etc/pacman.conf` and locally signed via `pacman-key --lsign-key` |
| **Root package-shadowing authority** | None (Plasma Fusion packages do not provide or replace distro base packages) | **High on Arch:** because `[plasma-fusion-full]` precedes `[core]`/`[extra]`, anyone who compromises the Arch repo signing key (`1F324F69214A9DCCCDD8B33857056F29967C6E0E`) and can publish repository files can sign and serve arbitrary package names out of band to `pacman -Syu`; pinned CI provenance attestations and single-purpose release workflows in `archledger/plasma-fusion-full-arch` guard the legitimate build/signing workflow, not theft of the signing key itself |
| **Maintainer / signing bus factor** | 1 maintainer (`GOVERNANCE.md`) | 1 maintainer across `plasma-fusion`, `archledger/kwin`, and `plasma-fusion-full-arch` |
| **Reversibility** | `plasma-fusion restore` + standard package uninstall | **Arch:** `install.sh --full-restore` installs stock `kwin` and the eight stock Plasma Fusion packages in one `libalpm` transaction. A failed commit can require recovery (section 3.11).<br>**Fedora:** `install.sh --full-restore` removes the DNF version lock, `plasma-fusion-full`, and the full-profile Copr repo before running `dnf distro-sync`, so a mid-step `dnf` failure can leave the fork installed with those earlier steps already applied until re-run |

Users who require immediate upstream distribution KWin security updates or who do not wish to place
a third-party pacman repository above `[core]`/`[extra]` should stay on the **stock profile**.

## 4. Secure design principles applied

The principles of Saltzer and Schroeder, as the OpenSSF Best Practices criteria list them.

| Principle | Where |
|---|---|
| Economy of mechanism | In daily desktop use, the only part that runs as root is a 271-line shell script with four commands (`get`, `set`, `clear`, `apply`) plus its static boot unit and 11-line `system-sleep` hook (`packages/power/charge-limit/`). Root setup/restore helpers (`install.sh`, `arch-full-restore.c`, `greeter-apply.sh`, `plymouth-install.sh`) run only when explicitly invoked. Everything else runs inside Plasma's usual user processes ([`ARCHITECTURE.md`](ARCHITECTURE.md)). |
| Fail-safe defaults | After a Plasma/Qt/KWin update, the login check falls back to KDE's lock screen, desktop, Breeze widget style, and Aurorae decoration (`plasma-fusion-gate.sh`); missing or unreadable version records count as untested ([`parts/gate.md`](parts/gate.md)). The polkit action denies remote and inactive sessions. Lock screen notification text is off by default. A QML error in the lock screen or optional notifications applet falls back to stock KDE. |
| Complete mediation | Every charge-limit change goes through `pkexec` and polkit, and the helper checks root and its argument itself on every call. |
| Open design | All code, packaging recipes, build-provenance checks, and signing public keys are public in this repository; nothing depends on secrecy. |
| Separation of privilege | Reading the charge limit needs no privilege; writing needs `pkexec` ([`parts/charge-limit.md`](parts/charge-limit.md)). The greeter tool writes `/etc/plasmalogin.conf` (or SDDM's root-owned configuration) as root but the greeter's home as the greeter user (`tools/system/greeter-apply.sh`). Release signing and Arch full-repo signing use separate Ed25519 keys. |
| Least privilege | Per-user setup needs no root. The charge-limit polkit action is bound to one helper. User services run with `NoNewPrivileges=yes`. The greeter tool drops to the greeter user and to a file's owner to read it. Arch `--full-restore` builds packages in an unprivileged user/mount namespace (`ns-chroot.c`). CI tokens default to read-only. |
| Least common mechanism | Plasma Fusion adds no persistent daemon shared between users; per-user state stays in each HOME ([`ARCHITECTURE.md`](ARCHITECTURE.md), "Where state lives"), and the only shared runtime state is the single-line `/var/lib/plasma-fusion/charge-limit.conf` hardware threshold restored by a static oneshot unit. |
| Psychological acceptability | Safe defaults need no setup; every change can be previewed (`--dry-run`) and undone (`plasma-fusion restore`, `greeter-restore.sh`, `plymouth-uninstall.sh`, `install.sh --full-restore`); the login check explains itself in a notification. |
| Limited attack surface | Zero unsolicited background network traffic, no listening sockets, no setuid files, and no package install scriptlets. Network activity is restricted to user-invoked `install.sh` downloads, click-initiated `plasma-fusion-portal-login` probes, opt-in `weathercard` polling (`>= 10 min`) through Plasma's weather engine, and click-initiated local-network KDE Connect / `localsend-cli` sends from `plasma-fusion-dragshelf`. |
| Input validation with allowlists | Section 6. |

## 5. Common weaknesses countered

| CWE | Weakness | How it is countered |
|---|---|---|
| CWE-78 | OS command injection | Widgets put outside values into commands only typed (`setLimit(value: int)` in `ChargeLimit.qml`; integer device ids in `packages/plasmoids/org.plasmafusion.pen/contents/ui/services/PenDevice.qml`), allowlisted (`isSafeDesktopId` in `packages/plasmoids/org.plasmafusion.launcher/contents/code/context-actions.js`, `WORKSPACE_SET_ID_RE` in `workspaceSetCommand` of `packages/plasmoids/org.plasmafusion.launcher/contents/code/commands.js`), or single-quoted (`shellQuote` in `packages/plasmoids/org.plasmafusion.dock/contents/ui/main.qml` and `packages/plasmoids/org.plasmafusion.dragshelf/contents/code/shelf.js`, `quote` in `packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/services/TabletPolicy.qml`, `q` in `packages/plasmoids/org.plasmafusion.pen/contents/ui/PenSettings.qml`). Python tools (including `plasma-fusion-workspace-set`, `plasma-fusion-gpu-launch`, `plasma-fusion-dragshelf`, and `profile-io.py`) never use `shell=True` or `os.system`; the settings module runs programs with an argument list (`QProcess`). |
| CWE-20 | Improper input validation | Allowlists at each boundary (section 6). |
| CWE-22 | Path traversal | The app icons service skips icon names containing `/` and replaces `/` in desktop ids before using them as file names (`packages/appicons/plasma-fusion-app-icons`). |
| CWE-59 | Link following | The greeter tool works in the greeter's home as the greeter user, refuses symlinks for `--display-from` and SDDM targets, and never follows symlinks on restore; the charge-limit helper refuses symlinks on `/var/lib/plasma-fusion` and `/var/lib/plasma-fusion/charge-limit.conf` across `set`, `clear`, and `apply`; the app icons service copies without following links. |
| CWE-250, CWE-269 | Unnecessary or badly managed privilege | Section 4, least privilege; the polkit action is bound to one program by `exec.path`; Arch package rebuilds run inside a user namespace. |
| CWE-862 | Missing authorization | Writing the charge limit needs polkit's `allow_active` and root in the helper. |
| CWE-377 | Insecure temporary files | `mktemp -d` with mode 0700 in the root tools and `copytext` overlay; the charge-limit helper (`mktemp` inside `/var/lib/plasma-fusion`, `chmod 0644`, `mv -fT`) and login check write temporary files next to the target and rename atomically. |
| CWE-400 | Resource exhaustion | Time limits on the login check (4 s), on `portal-login` HTTP probes (4 s, 64 KiB cap), on child processes in `app-icons`, and on the settings module's tools; memory limits on `powerfx` and `app-icons`; 1 MiB limit on `--display-from`; 8 MiB limit on KCM settings imports. |
| CWE-426 | Untrusted search path | The charge-limit helper is called by absolute path and started by `pkexec` with a minimal environment; every Python call in the root tools runs isolated (`python3 -I`); the greeter tool runs KDE tools with `env -i` and a fixed `PATH`. |
| CWE-200, CWE-359 | Private information shown on the lock screen | Notification titles off and text never shown (`config.xml`); no notification watcher at all when cards are off. |
| CWE-549 | Unmasked password | Lock screen, SDDM greeter, and boot splash show bullets; the lock screen reveals the password only where KDE's permission allows it. |
| CWE-798 | Hard-coded credentials | None in the code; secret scanning and push protection on the repository. |
| CWE-829, CWE-1357 | Untrusted or unreliable third-party components | Actions pinned by hash, audited by `zizmor`, updated by Dependabot after a 7-day cooldown; release tags and `SHA256SUMS.asc` signed by pinned Ed25519 keys; Arch full-profile sets require verified build-provenance attestations before signing. |
| CWE-1104 | Unmaintained third-party components | Dependabot for actions; `plasma-watch` opens an issue when Fedora 44 ships a newer Plasma or Qt or when the Arch full-repo watch stalls ([`parts/ci.md`](parts/ci.md)). |
| CWE-787, CWE-416, CWE-134 | Memory safety and format strings in C/C++ | `sanitizers.yml` runs tests for all eight C++ projects under ASan+LSan+UBSan, including randomized `pfdeco-fuzz`, `kcmctl-fuzz`, and `quicklook-fuzz`. `arch-full-restore-unit.c` runs under ASan+UBSan (`packages.yml`); RPMs build with Fedora hardened flags (section 7); CodeQL scans C/C++ (`build-mode: none`). |

## 6. Input validation at each boundary

Widget files named here without a path are under
`packages/plasmoids/org.plasmafusion.<widget>/contents/`; the helper is
`packages/power/charge-limit/plasma-fusion-charge-limit`.

| Boundary | Input | Check |
|---|---|---|
| Charge-limit helper (root) | the command, END, and `/var/lib/plasma-fusion/charge-limit.conf` | `get`, `set`, `clear`, or `apply` only (exact argument count); END must be 50..100 without a leading zero (`^(5[0-9]\|[6-9][0-9]\|100)$`), else exit 64 before the root check; `apply` refuses symlinks/non-regular files, caps size at 64 bytes, and parses a single line matching `^END=([5-9][0-9])$` without sourcing (`plasma-fusion-charge-limit`; `tests/args_test.sh` in the build) |
| Quick settings to the helper | the limit | an `int` parameter (`ChargeLimit.qml`) |
| Quick settings, notifications | an app's desktop entry name, put into a `kwriteconfig6` command | must match `^[A-Za-z0-9._-]+$`, else nothing is written (`NotificationCentreContent.qml`, `setAppKey`) |
| Quick settings, light and dark | a Global Theme id from the configuration | reduced to `[A-Za-z0-9._-]` and checked against `plasma-apply-lookandfeel --list` before it is applied (`Backend.qml`) |
| Weather card | the configured weather source | at most 512 characters, three or four `\|` fields, a provider name of `[a-z0-9_.-]`, the word `weather` (`isSafeSource` in `packages/plasmoids/org.plasmafusion.weathercard/contents/code/weather.js`); update interval clamped to `>= 10` minutes |
| Pen settings | the pen's device name from KWin (set by the device) | single-quoted; vendor and product ids are integers (`PenSettings.qml`, `PenDevice.qml`) |
| App icons service | `.desktop` files and icons of any package | only `[Desktop Entry]` keys are read; hidden and non-application entries skipped; icon names with `/` skipped; rendering in a child process with time limits |
| Boot splash installer (root) | options; the theme directory; the greeting name; the keyboard layout | unknown options refused; only three file types copied; the name has control and separator characters replaced and is drawn only if the font covers it (`generators/plymouth/greeting.py`, `clean`); the label is reduced to `[A-Z0-9+_()-]`, at most 6 characters |
| Greeter styling (root) | `--display-from FILE` | no link, a regular file, at most 1 MiB, read as its owner, must parse as a KWin output configuration |
| Login check | KDE configuration files, `built-against/*`, and package versions | values compared with fixed Plasma Fusion ids; strict version regexes; an unreadable record or a package database that takes over 3 s counts as untested ([`parts/gate.md`](parts/gate.md)) |
| Settings module | the user's choices and imported settings files | stored as enumerated names (`kcm.cpp`); imports refuse FIFOs, `/dev/zero`, files over 8 MiB, and unknown/malformed keys (`kcmctl-settingsfile`) |
| Copy text's overlay & capture modes | KWin's picture pipe, QR/barcode payloads, pin crops, and OCR language selections | `readRawImage` checks `raw` type, positive dimensions, known format, and stride (`capture.cpp`; `copytext-core`); `barcode.cpp` enforces strict UTF-8 and control/BiDi stripping, refuses binary clipboard writes, and never auto-opens URLs; `pin.cpp` caps pins at 8 / 96 MiB; `ocrlang.cpp` allowlists `1..4` installed language codes |
| Quick Look parsers (`archivelist.cpp`, `markdown.cpp`, `offlinenetwork.cpp`, `csv.cpp`) | Local archives, Markdown documents, and CSV/TSV files | `libarchive` explicit format/filter allowlist (no disk extraction, traversal/control/BiDi path defanging, 2,000 entries / 64 MiB compressed / 256 MiB decompressed caps); Markdown `MarkdownNoHTML` + 256 KiB cap + `http(s)` href allowlist + deny-all `OfflineNetworkAccessManagerFactory`; CSV 512 KiB / 2,000 rows / 100 cols / 4,096 chars per cell (`quicklook-fuzz`) |
| Named Workspace Sets helper (`plasma-fusion-workspace-set`) | Workspace set store JSON, KWin IPC INIs, CLI `--app` specs, and local `.desktop` entries | Strict `SET_ID_RE` (`^[a-z0-9][a-z0-9._-]{0,63}$`) and `DESKTOP_ID_RE` (`^[A-Za-z0-9._-]+\.desktop$`, rejecting leading dots / `..` / path separators); control & BiDi stripping on display/screen names; `O_NOFOLLOW` symlink/FIFO refusal and `0600` atomic temp-file renames on `plasmafusion-workspacesets.json` (1 MiB, max 32 sets, 1..12 apps) and separate `plasmafusion-workspacesets-apply.ini` / `plasmafusion-workspacesets-capture.ini` (256 KiB each, `flock`-serialized); local-only `.desktop` parsing with shell-free launch (`kstart --application` or `Exec=` arg-list fallback, zero `shell=True`, zero network) |
| Launcher discrete-GPU helper (`plasma-fusion-gpu-launch`) | `.desktop` app id and `[Desktop Entry]` `Exec=`/`Path=` | Strict `^[A-Za-z0-9._-]+\.desktop$` id check in both `context-actions.js` and Python; shell-free `Exec=` parsing; dispatched via `kstart --` without `shell=True` |
| Plain-text clipboard reader (`plasma-fusion-clipboard-plain`) | Live Wayland data-control selection | Honors `x-kde-passwordManagerHint=secret` (skips password-manager entries); enforces 2 s default (10 s max) timeout, 1 MiB payload cap, 64 KiB wire frame cap, 128 offers / 256 MIMEs per offer |
| Wayland Drag Shelf (`plasma-fusion-dragshelf`, `shelf.js`, `Exec.qml`) | Dropped URIs, XDG `kio/servicemenus/*.desktop`, local ZIP targets, and KDE Connect device IDs | Constant `sh -c` lookup with single-quoted positional args; local-only `file://` URI allowlist (`MAX_BATCH_ITEMS=64`, rejects non-local hosts, queries, fragments, NULs); `O_NOFOLLOW` regular-file desktop reads (`256 KiB` / `256` files) validated by `DESKTOP_FILE_RE` / `ACTION_ID_RE`, never returning raw `Exec=` to QML and expanding field codes without shell evaluation; `dir_fd` symlink-refusing private `0600` no-clobber ZIPs (`4,096` entries / `512 MiB` uncompressed caps); `busctl NameHasOwner` prevents unsolicited `kdeconnectd` activation; `DEVICE_ID_RE` validation; C0/C1/BiDi sanitization + `Text.PlainText` rendering |
| Portable profile CLI (`tools/device/profile-io.py`) | Imported v1/v2 JSON profiles and shortcut presets | `O_NOFOLLOW \| O_NONBLOCK` regular-file read capped at 8 MiB (stdin capped too), strict allowlist of Plasma Fusion shortcuts, snippet count/length caps, App Pair `Exec` injection refusal, Workspace Set schema/bounds validation, atomic `0600` writes |
| Notifications wrapper (`plasma-fusion-notifications-select`) | vendor systemd unit, `built-against/notifications`, `plasmashell` exit status | verifies SHA-256 digest of vendor unit, strict `^[0-9]+\.[0-9]+\.[0-9]+$` match of installed `plasma-workspace` against both recorded versions, exact single-line path match under `lastpipe` + `pipefail`, and `pidfd`-bound `SIGUSR2` fallback watcher |
| Captive-portal sign-in (`plasma-fusion-portal-login`, `PortalLogin.qml`) | DHCP option 114/103 URI, HTTP redirect / HTML meta-refresh / script target from untrusted network | constant zero-arg shell lookup command; strict `https://`/`http://` allowlist (`https://` only for CAPPORT with default strict TLS), rejects control chars, whitespace, credentials, length > 2048, loopback/unspecified/numeric-shorthand IPs and HSTS probe hosts in both Python and `portal.js`; 4 s timeout, 64 KiB read cap, `allow_redirects=False`, zero cookies; browser opened via `Qt.openUrlExternally` |
| Arch `--full-restore` build recipe (`scripts/install.sh`) | `PKGBUILD` used in the clean chroot to build packages installed as root via `libalpm` | fetched only from the release tarball (`plasma-fusion-$PF_VERSION.tar.gz`); by default the installer verifies `SHA256SUMS.asc` with the pinned release key and checks the tarball against `SHA256SUMS` (section 3.11). Single-member extraction of `packaging/arch/PKGBUILD` into a fresh regular file; verifies `pkgbase`, all eight expected `pkgname` entries, `pkgver == $PF_VERSION`, `validpgpkeys` against the release key, no `install=` / `install+=` scriptlet assignments, and single-file `PKGBUILD` staging |

## 7. Hardening

### In place

- **Polkit scoping and static boot-unit sandboxing:** `org.plasmafusion.charge-limit` is limited to
  one helper path and active local sessions (section 3.1). `plasma-fusion-charge-limit.service` is
  static (no `[Install]` section), conditioned on `/var/lib/plasma-fusion/charge-limit.conf`, and
  sandboxed with `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, `PrivateNetwork=yes`,
  `NoNewPrivileges=yes`, `ProtectKernelTunables=no` (needed for `/sys/class/power_supply` symlinks
  into `/sys/devices/`), `ProtectControlGroups=yes`, `ProtectKernelModules=yes`,
  `ProtectKernelLogs=yes`, `ReadWritePaths=/sys/class/power_supply`,
  `ReadOnlyPaths=/var/lib/plasma-fusion`, `RestrictAddressFamilies=none`, `LockPersonality=yes`,
  `MemoryDenyWriteExecute=yes`, `RestrictRealtime=yes`, `RestrictSUIDSGID=yes`,
  `RestrictNamespaces=yes`, `SystemCallArchitectures=native`, `SystemCallFilter=@system-service`,
  and `CapabilityBoundingSet=` (checked by `tools/build.d/87-charge-limit.sh`).
- **User service limits:** `plasma-fusion-powerfx` and `plasma-fusion-app-icons` set
  `NoNewPrivileges=yes`, `MemoryMax` (32 MiB / 512 MiB), `Nice=10`, `Slice=background.slice`, and
  idle I/O for icons (section 3.6). `plasma-fusion-gate-notify.service` sets `NoNewPrivileges=yes`
  and `MemoryMax=64M`. The optional unpackaged `plasma-fusion-fieldlog.service` adds
  `LockPersonality`, `RestrictRealtime`, `RestrictSUIDSGID`, `RestrictNamespaces`,
  `MemoryDenyWriteExecute`, `SystemCallArchitectures=native`, `SystemCallFilter=@system-service`,
  `RestrictAddressFamilies=AF_UNIX`, and `UMask=0077`.
- **Root tools:** `greeter-apply.sh` drops to `plasmalogin` or the file owner with
  `setpriv --no-new-privs`, clears environments (`env -i`), runs isolated Python (`python3 -I`),
  creates 0700 temporary/backup directories, and provides `--dry-run` and undo scripts (sections
  3.4, 3.5).
- **Compiled C++ hardening:** Fedora RPM builds use Fedora's `%cmake` macros, applying
  `-D_FORTIFY_SOURCE=3`, `-D_GLIBCXX_ASSERTIONS`, `-fstack-protector-strong`,
  `-fstack-clash-protection`, `-fcf-protection`, `-Werror=format-security`, position-independent
  executables, and `-z relro -z now` (`rpm --eval '%{optflags}'` and `'%{build_ldflags}'` on Fedora
  44); Arch (`makepkg.conf`) and Debian (`dpkg-buildflags`) apply their standard distro hardening
  flags.
- **Runtime-compiled installer C hardening:** Every host and chroot `gcc` invocation in
  `scripts/install.sh` compiling `ns-chroot.c` and `arch-full-restore.c` passes
  `-U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fstack-clash-protection -fPIE
  -pie -Wl,-z,relro,-z,now` (verified across all five paths in `tools/tests/installer/run.sh`).
- **Shipped user unit sandboxing:** `plasma-fusion-powerfx.service` and
  `plasma-fusion-app-icons.service` apply `NoNewPrivileges=yes`, `LockPersonality=yes`,
  `RestrictRealtime=yes`, `RestrictSUIDSGID=yes`, `RestrictNamespaces=yes`,
  `SystemCallArchitectures=native`, `SystemCallFilter=@system-service`,
  `RestrictAddressFamilies=AF_UNIX`, and `UMask=0077` (checked by `tools/build.d/85-powerfx.sh` and
  `89-app-icons.sh`).
- **Root `PATH` pinning and private lock-file fallbacks:** `plasma-fusion-charge-limit` pins `PATH`
  to trusted system directories (preserving only immutable NixOS store entries when wrapped), and
  `plasma-fusion-copytext` and `plasma-fusion-powerfx` fall back to a private `0700` directory under
  `${XDG_STATE_HOME:-$HOME/.local/state}/plasma-fusion/` rather than `/tmp` when `XDG_RUNTIME_DIR`
  is unset.
- **ABI gates:** `plasma-fusion-gate.sh` (for `decoration-cpp` `#305`, `navigation-cpp`, and
  `style-cpp`), the navigation effect's own startup version check, and
  `plasma-fusion-notifications-select` keep mismatched compiled plugins from loading after
  KDecoration, KWin, Qt, or `plasma-workspace` updates (sections 3.8, 3.12).
- **Shell strict mode:** The root tools, charge-limit helper, `fusion-config.sh`, and
  `fusion-restore.sh` enable `set -euo pipefail`. Three
  installed helpers intentionally omit `-e`: the login check (`plasma-fusion-gate.sh`, must always
  exit 0), `plasma-fusion-powerfx` (`set -u`, restores values on error), and
  `plasma-fusion-libreoffice` (`set -u`); the two POSIX `sh` scripts (`scripts/install.sh` and
  `packaging/arch/plasma-fusion-rebuild`) omit `pipefail` for `dash`/BusyBox compatibility.

### Missing (known gaps)

- **App-icons renderer sandbox:** `plasma-fusion-app-icons` renders untrusted third-party SVGs with
  QtSvg or `rsvg-convert` in a time- and memory-limited child process, without a separate filesystem
  namespace or dedicated renderer seccomp sandbox (`ProtectSystem=strict` / `PrivateTmp=yes` in a
  systemd user unit requires unprivileged user namespaces).
- **CodeQL C/C++ build mode:** `.github/workflows/codeql.yml` runs `c-cpp` with `build-mode: none`
  (no full KDE compiler database), which reduces interprocedural depth compared to a compiled build.
- **Coverage-guided C++ fuzzing:** C++ tests run under ASan/UBSan with generation-based random
  inputs (`pfdeco-fuzz`, `kcmctl-fuzz`, `quicklook-fuzz`), not coverage-guided libFuzzer/AFL++
  harnesses.
- **Widget shell execution:** Thirteen QML files pass command strings through Plasma's `executable`
  data engine; safety relies on the typing, allowlists, and quoting in section 6 rather than an
  argument-list API.
- **CI artifacts, container tags, and key lifecycle:** CI artifact RPMs (kept 14 days) are unsigned;
  CI container images use mutable tags (`fedora:44`, `archlinux:base`, `debian:testing`,
  `ubuntu:26.10`, neon `plasma:user`) rather than digests; `.github/arch-repo-signing-key.asc`
  currently has no expiration date (unlike the release key expiring `2028-07-02`).
- **Single-maintainer governance:** The maintainer is repository admin and sole reviewer, so branch
  protection requires no second approval ([`GOVERNANCE.md`](../GOVERNANCE.md)).

## 8. Assurance evidence and its limits

- **Automated tests:** Every push and pull request runs `tools/build.sh` (QML compile, motion, a11y,
  id-scope, config-notify, and translation lints), lint self-tests, `gate-unit.sh`, and the Fedora
  44 RPM `%check` (`.github/workflows/build.yml`). Packaging workflows test Fedora 44, Arch Linux
  (including 19 `libalpm` scenarios for `arch-full-restore.c` under both `dash` and `sh`), Debian
  testing, Ubuntu 26.10, and KDE neon (`.github/workflows/packages.yml`, `plymouth.yml`). Each
  release runs end-to-end KVM VM lanes across all six distributions (`tools/tests/release-vm/`,
  [`parts/release-tests.md`](parts/release-tests.md)).
- **Sanitizers (ASan + LSan + UBSan):** `.github/workflows/sanitizers.yml` builds and runs CTest
  under AddressSanitizer, LeakSanitizer, and UndefinedBehaviorSanitizer for all eight C++ projects:
  the seven core parts (`decoration-cpp`, `kcm-cpp`, `navigation-cpp`, `quicklook-cpp`,
  `copytext-cpp`, `style-cpp`, `launcherentry-cpp`) and the optional Fedora `notifications-cpp`
  applet. The tests include randomized `pfdeco-fuzz` (200 scenes on PR, 1,000
  weekly), `kcmctl-fuzz` (25 rounds on PR, 100 weekly), and `quicklook-fuzz` (200 rounds on PR, 500
  weekly). In `.github/workflows/packages.yml`, `tools/system/tests/arch-full-restore-unit.c`
  also runs eight suites under ASan+UBSan against real `libalpm`.
- **Static analysis:** CodeQL (Actions, C/C++ with `build-mode: none`, JavaScript, Python),
  `zizmor`, `actionlint`, ShellCheck (`tools/checks/shellcheck.sh`), `ruff`, `clang-format`, and
  OpenSSF Scorecard.
- **Fuzzing (ClusterFuzzLite):** `.github/workflows/cflite-pr.yml` and `cflite-batch.yml` fuzz the
  Python parsers of `plasma-fusion-app-icons`, `plasma-fusion-keyboard-keys`,
  `plasma-fusion-portal-login`, and `previous-theme.py` (Atheris + UBSan) on pull requests (5
  minutes) and weekly (30 minutes), with property checks beyond crash detection
  ([`parts/ci.md`](parts/ci.md), "Fuzzing").
- **Limits:** No independent third-party audit, single maintainer (bus factor 1), and the hardening
  gaps listed in section 7 remain open. This case is updated when a trust boundary or control
  changes.
