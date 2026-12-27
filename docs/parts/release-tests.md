# Part: release tests in virtual machines

Before a release ([RELEASING.md](../RELEASING.md), step 2) each channel gets a fresh virtual
machine with a real Plasma Wayland session:
Fedora 44 (Copr), Arch (AUR), Ubuntu 26.10 (PPA), Debian testing and KDE neon (release `.deb`s) and
NixOS (the flake's module). The test machine serves the stock packages and installer in place
of Copr, the AUR, Launchpad and GitHub ([installer test mode](installer.md)).
The NixOS image already includes the module; the installer prints configuration instructions.
The tools are in `tools/tests/release-vm/`.

## v0.12.0 qualification (2026-12-20)

All 21 pre-tag VM runs passed on `f78bc52f`: six stock installs, four SDDM tests, five boot
splash tests and three full-profile tests on each of Fedora 44 and Arch Linux. All six stock
sessions reported `launcherentry: installed` and `switched off: nothing` after login. SDDM
ran on Fedora, Arch, Ubuntu and Debian testing. The splash tests also covered KDE neon.

| Full-profile candidate | Fresh install and restore | Switch from stock | Upgrade from full |
|---|---:|---:|---:|
| Fedora 44, Copr `11564488` | 115 checks passed | 85 passed | 113 passed |
| Arch Linux, set `113` | 110 checks passed | 84 passed | 86 passed |

The Fedora upgrade from `0.11.0-1.fc44.full` took one RPM transaction for the eight core
packages and the metapackage. KWin stayed at `6.8.4-3.fc44.pf2`. Arch upgraded the nine
packages in set `110` to all ten in set `113`, adding `plasma-fusion-launcherentry` in the
same pacman transaction. The pre-tag Arch restore used the locally staged stock recipe
(`--aur-channel local`). Both fresh runs checked that stock KWin refused fork-only tiling
after restore.

## The machine

QEMU with KVM, user networking (the VMs reach the test machine as 10.0.2.2; IPv4 only, since QEMU's
user network announces an IPv6 route to the guest whether or not the host has one, and connections
over it hang: `PF_VM_IPV6=1` turns it on), no root and no libvirt. `PF_VM_HOME` (default `~/pf-vm`) holds the cloud images (`images/`), the VMs (`vms/NAME/`:
`base.qcow2`, the provisioned system; `run.qcow2`, a test run on top of it) and the results;
`PF_REL` (default `~/pf-rel`) the candidate's packages and the served channels. 4 GB of memory and
4 cores per VM; one VM at a time on a 16 GB machine. Keep a laptop on AC power: a critical battery
suspends the machine and with it the VMs (2026-10-02).

Fedora 45 uses [kmscon](https://fedoramagazine.org/modernizing-the-console-with-kmscon/).
In the test VM, provisioning reserves tty1 for the automatic Plasma login with agetty.
The installer leaves the machine's console configuration alone.

## Steps

```sh
# once per system: the cloud image in $PF_VM_HOME/images, then Plasma into it
tools/tests/release-vm/provision.sh fedora44 fedora44.qcow2 fedora
tools/tests/release-vm/provision.sh arch arch.qcow2 arch
tools/tests/release-vm/provision.sh ubuntu2610 ubuntu2610.img ubuntu
tools/tests/release-vm/provision.sh debian-testing debian-testing.qcow2 debian
tools/tests/release-vm/provision.sh neon noble.img neon
# NixOS: an image with the module, built on a machine with Nix
tools/tests/release-vm/nixos/build-image.sh SRC ~/pf-vm/id_ed25519.pub nixos.qcow2   # then vm.sh create nixos nixos.qcow2

tools/tests/release-vm/refresh.sh NAME...      # before a round: each base brought up to date
tools/tests/release-vm/build-all.sh [COMMIT]   # every channel's packages, built and checked in containers
tools/tests/release-vm/run-all.sh              # the VM tests, one after another
# the SDDM login screen on real boots, on the systems whose display manager is SDDM (needs Pillow)
tools/tests/release-vm/run-all.sh debian-testing:deb:sddm ubuntu2610:ppa:sddm arch:aur:sddm fedora44:copr:sddm
# the boot splash on real boots, on every system with an installer lane (needs Pillow)
tools/tests/release-vm/run-all.sh fedora44:copr:splash arch:aur:splash ubuntu2610:ppa:splash debian-testing:deb:splash neon:deb:splash
# the full profile (ADR 0001), on the full Copr project's builds: a fresh install, the restore and
# the uninstall; then the switch from the published stock profile
tools/tests/release-vm/fulltest.sh fedora44
tools/tests/release-vm/fulltest.sh fedora44 switch
# First Fedora 45 candidate, before a live Full build exists for that release
PF_FULL_REPO=archledger/plasma-fusion-full-candidates tools/tests/release-vm/fulltest.sh fedora45 fresh
PF_FULL_REPO=archledger/plasma-fusion-full-candidates tools/tests/release-vm/fulltest.sh fedora45 switch
# and the update from the last release's full profile to a candidate's (ADR 0001's round)
PF_FULL_REPO=archledger/plasma-fusion-full-candidates tools/tests/release-vm/fulltest.sh fedora44 update
# the Arch full-profile lane (on-demand; read-only to GitHub unless --post-status is passed)
tools/tests/release-vm/fulltest-arch.sh arch fresh
tools/tests/release-vm/fulltest-arch.sh arch switch
tools/tests/release-vm/fulltest-arch.sh arch update
tools/tests/release-vm/fulltest-arch.sh arch live-check
```

| Script | What |
|---|---|
| `vm.sh` | create, start (base or a fresh run overlay; QEMU's monitor on `mon.sock`, its QMP on `qmp.sock`; the display device is `virtio-vga`, or `PF_VM_VGA` where the QEMU build has none, for example `VGA,xres=1920,yres=1200,vgamem_mb=64`), wait, ssh as `pf` with the test key, QEMU screendump, stop (over ssh, then ACPI) |
| `provision.sh`, `prov-*.sh` | the cloud image with cloud-init (user `pf`, sudo, the test key), Plasma (Fedora: updates and `@kde-desktop-environment`; Arch: `plasma-meta`; Ubuntu and Debian: `kde-plasma-desktop`, on Debian the generic kernel, whose virtio-gpu driver KWin needs; neon: neon's archive and `neon-desktop`), then `prov-common.sh`: getty logs `pf` in on tty1 and `startplasma-wayland` runs there (no display manager, the same on every system) |
| `build-all.sh` | the candidate: `tools/tests/packages/` for Fedora, Arch, Debian testing, Ubuntu 26.10, neon and the shared `.deb`, each built, installed and checked (QML imports and QML parsing included) in a container of its system |
| `channels.sh` | from the candidate: a dnf repository (Copr's place), an apt repository (the PPA's), a release directory with `SHA256SUMS` signed by a throwaway key (never the release key), the Arch source, and the installer, served on 127.0.0.1:8088 |
| `vmtest.sh NAME LANE` | one VM from its base: KDE bug 524392's workaround for the test user (below); a widget style of the user's own (Qt's `Fusion`); the stock desktop; the installer's dry run and install in the session (test mode: the channel, and for `.deb`s the snapshot version and the test key); `plasma-fusion status`; a logout (`org.kde.Shutdown.logout`, as the logout dialog) and a new login; the desktop, the launcher and the lock screen; `plasma-fusion status` again (a failure fails the run), then copy text's own selection where it lists the copytext part as installed (`check-copytext.sh`); all eight core packages present and the optional `plasma-fusion-notifications` absent (package database check on every lane except NixOS); the `PlasmaFusion` widget style in force where status lists the style part as installed; the login check's log and the crashes of this boot; `uninstall` and no packages left (on NixOS, `plasma-fusion setup` and `plasma-fusion restore` leave the module installed); another login and the user's `Fusion` style given back |
| `check-copytext.sh` | in the session: `Start()` on the bus, then the overlay's "shown in" line in the journal (the user's, or the system journal for the user where there is none), KWin's refusal ("no picture of") or no answer failing; the overlay ended by the PID the bus names, and a pass whose overlay is not found on the bus or cannot be ended failing |
| `sddmtest.sh NAME LANE` | the SDDM login screen on real boots, in one VM from its base: SDDM made the display manager in place of the tty1 login (installed where the base lacks it, with the display server its greeter runs on: Fedora's `sddm-wayland-plasma`, Arch's `xorg-server`, Debian's and Ubuntu's `xserver-xorg-core`) and the test user given a password; the installer as `vmtest.sh` runs it, which must offer the login screen step; a reboot to the system's own greeter (`--check` exits 1; the screenshot must not look like the Login board); `greeter-apply.sh`; a reboot to the Plasma Fusion greeter: SDDM must start it with `--theme /usr/share/sddm/themes/plasmafusion`, no greeter message may name the theme's files (Qt's own components warn without them), and the screenshot must match the Login board (`greeter-compare.py`); the password typed through QEMU's monitor must start a session for the user from SDDM (`loginctl`: `Service=sddm`), whose `plasma-fusion status` names the login screen; no crash; the installer's `uninstall`, which restores the login screen; SDDM's files without the theme; a reboot to the system's own theme again, no crash. Before each reboot `vm_reboot.py` waits up to 300 s (`PF_VM_INHIBITOR_TIMEOUT`) for logind's `block` inhibitors covering `shutdown` to clear. With only `block-weak` or `delay` inhibitors it requests a normal reboot; an unknown mode fails the check. It logs the holders and the reboot's output and status. A refusal fails the step; even after an ssh disconnect (255), `/proc/sys/kernel/random/boot_id` must change within 600 s (`PF_VM_BOOT_TIMEOUT`) before the lane reads the greeter journal. Results in `NAME-sddm/` (`steps.log`, each reboot's log, the journals of each boot, the screenshots and their comparisons) |
| `greeter-compare.py SHOT` | a greeter screenshot against `design/previews/Login.webp` where the board shows only its background (four regions: mid-left, the sun, the far right, the hills between the session pill and the power buttons), the board scaled and cropped to the screen as the theme fills it: each region's mean colour within 4/255 (`--expect match`) or some region more than 12/255 off (`--expect differ`, another theme). Needs Pillow (on NixOS `nix-shell -p python3Packages.pillow`) |
| `splashtest.sh NAME LANE` | the boot splash on real boots, in one VM from its base: the kernel arguments of a desktop's boot through the system's boot loader (`quiet splash`; `plymouth.ignore-serial-consoles`, since the VMs also log to a serial console and Plymouth then shows only its text splash; `plymouth.debug` for Plymouth's log; Fedora's `grubby`, a drop-in in `/etc/default/grub.d` on Debian, Ubuntu and neon, `/etc/default/grub` on Arch); the installer as `vmtest.sh` runs it, which must offer the boot splash step; a reboot with the system's own splash (installing the package never changes it), which must not look like the Splash board; `plymouth-install.sh --select`, which must select the theme, with its installed packages recorded; a reboot with it: one frame must match the board (`splash-capture.py`), Plymouth's log must show a pixel display (not the text splash) and the script plugin; no crash; the installer's `uninstall`, which leaves no theme, state or recorded package, and the exact original theme selected again (on Arch, no Plymouth); a reboot without the board's look. Each captured boot runs without the tty1 log-in, since Plasma Fusion's log-in splash (KSplash) looks like the board too: the lane sets the base's autologin drop-in aside before the reboot and logs in after the capture, and the desktop must start. The lane passes `--vm NAME` to `splash-capture.py` for each reboot. Results in `NAME-splash/` (`steps.log`, each boot's reboot output and status, command line, Plymouth's log and capture: `frames.tsv`, the closest frame, the first match, the last frame and a sheet of every frame) |
| `splash-capture.py QMP OUT --vm NAME` | negotiates QMP, then keeps the connection open while waiting for shutdown blockers as in `sddmtest.sh`. It timestamps the request after that wait and reboots over ssh. Standalone `-- CMD` in place of `--vm NAME` runs the supplied command directly. Either command has 120 s; a refusal fails immediately. On success or an ssh disconnect (255), QEMU must report a `RESET` timestamped since the request within 240 s (`PF_VM_BOOT_TIMEOUT` in `splashtest.sh`) before the first screendump. Takes a screendump every 0.3 s for 60 s (`PF_SPLASH_SECONDS` in `splashtest.sh`), only the frames that changed kept in order; each measured against `design/previews/Splash.webp`: the logo's three circles where the theme centres its 1440x900 frame at the scale its script picks, the wallpaper where the script scales it to cover the screen (the sun, a plain area, the lower middle, the top): every region within 6/255 in some frame (`--expect match`) or more than 18/255 off in every frame (`--expect differ`). Only a completed comparison writes `pass` or `mismatch` to `--verdict FILE`. The lane checks it against the exit status before logging in on tty1, so a capture error cannot count as a mismatch. Needs Pillow |
| `fulltest.sh NAME [fresh\|switch\|update]` | the full profile in one Fedora VM from its base (below, "The full profile's lane"): the installer stamped as a release stamps it, `--full` (dry run, packages, lock, record, setup), a new login (status, both gated features, the tiler, no crash), `--full-restore` and the fallbacks on stock KWin, uninstall; `switch`: the published stock profile first, `--full` on top, uninstall on the full system; `update`: the last release's full profile from the live project, the move to the candidate's project, `install.sh update` in one rpm transaction to the new pin, the same checks on the new fork, uninstall on the full system; optional `PF_POST_STATUS=1` posts `full-profile/fedora` after cross-checking RPM versions against GitHub commits |
| `fulltest-arch.sh NAME [fresh\|switch\|update\|live-check] [OPTIONS]` | the Arch full-profile lane in one Arch VM from its base (below, "The full profile's Arch lane"): pre-flight metadata/signature verification (`full-lane-tool.py`) and `--full-arch` installer stamping, mode setup (`fresh`, `switch` from AUR, `update` from live or `--from-repo`, `live-check`), dry run, `--full --yes` or `pty-update`, cryptographic installed-set verification (`verify-installed`) before arming opt-in `--post-status` (`full-profile/arch` `set=<R>`), `plasma-fusion status`, gated features, current-set `update`, Step 7 `--full-restore` (in `fresh`), stock relogin/update and fallbacks, `uninstall --package-only --yes` (all modes), and zero crashes |
| `full-common.sh` | shared VM session, assertion, feature-probe (`switcher`, `tiler`, `kwinlog`, `status`, `crashes`), and overlay-preserving cleanup helpers sourced by `fulltest.sh` and `fulltest-arch.sh` |
| `full-guest.sh` | the guest's side of `fulltest.sh` and `fulltest-arch.sh`, copied into the VM: the Fedora package facts (`pkg`, `tid`, `from`, `locklist`, `lock`, `record`, `pin`, `tag`, `repo`, `recordfile` lines; `tid` is the rpm transaction that installed each package, rpm's `INSTALLTID`; `from` names the source repository for each installed core package; a package rpm cannot answer for is `error`, not `none`; a lock list dnf cannot read is `failed`, not empty; the repository as `dnf repo list` has it: enabled, disabled or not there), the journal of the session's KWin, the active window (a moment's KWin script), the test windows (`konsole`, `dolphin`, and `kwrite` or `systemsettings`), the gesture lock as quick settings writes it (the package's `plasma-fusion-config-write` in `/usr/libexec/plasma-fusion` or `/usr/lib/plasma-fusion`, overridable via `PF_CONFIG_WRITE_DIRS`; without it the step fails), the tiler's shortcut |
| `full-arch-guest.sh` | Arch guest helper copied into the VM alongside `full-guest.sh`: `configure-repos` in `bin/repos.sh` order, atomic `switch-repo` for `update`, `snapshot` collecting pacman state/`%XDATA%`/`policy.json`/`pacman -Qi`/group pins as tar, `pacman-log-lines` / `pacman-log-since`, `pty-update`, and `stop-plasma` / `start-plasma` |
| `full-lane-tool.py` | stdlib Python helper for cryptographic verification and opt-in GitHub commit-status posting: `verify-candidate`, `verify-live`, `verify-installed`, `check-fedora-commits`, and `post-status` |
| `vm-keys.py QMP STEP...` | keys on the VM's keyboard with screenshots in between, through QEMU's QMP socket (`down:alt tap:tab sleep:2 shot:FILE up:alt`): a switcher is on the screen only while its modifier is held, which a shortcut called over the bus cannot do; keys still down at the end are released |
| `lane-env.sh` | the installer and its test-mode environment for one lane (sourced by `vmtest.sh`, `sddmtest.sh` and `splashtest.sh`; `fulltest.sh` takes the published installer through it) |
| `refresh.sh NAME...` | each base updated the way its system updates itself (Fedora: `dnf upgrade`, with the RPM database verified, and rebuilt if it fails, before the upgrade and after it; Arch: `pacman -Syu`; KDE neon: `apt-get full-upgrade --allow-downgrades`, as neon's updater; Ubuntu, Debian: `apt-get full-upgrade`; on the apt systems `apt-get update --error-on=any`, since without it an index that failed to download is only a warning and the update exits 0; NixOS: nothing), the Plasma versions after; a failed update, or a VM that cannot be stopped after it, fails it |
| `run-all.sh` | `channels.sh`, then `vmtest.sh` for each VM (`sddmtest.sh` for a `NAME:LANE:sddm` entry, `splashtest.sh` for `NAME:LANE:splash`) |

Results: `$PF_VM_HOME/results/NAME/` (`steps.log`, the installer's output, status, logs and the
screenshots). Things the harness itself shows that are not Plasma Fusion's: on Ubuntu, a logout and
login on the tty session brings Plasma's "control network connections" password prompt in a stock
session too (the session is a tty one, not a display manager's).

## What the tests found (2026-10-02/03)

Each fixed before the final round:

| System | Found | Fix |
|---|---|---|
| Ubuntu 26.10 | KWin aborted during setup's shortcut step and the session ended: setup sent kglobalaccel key sequences with one key code; KF6 reads four, and Ubuntu's libdbus makes the failed check fatal | `fusion-config.sh` sends four (`08a17e6`) |
| Ubuntu 26.10, Debian testing | the dock failed to load: `org.kde.layershell` is a separate package there (`qml6-module-org-kde-layershell`; their `layer-shell-qt` is only the plugin) | Depends per target (`31d059d`); `tools/tests/packages/qml-imports.sh` |
| Debian testing | the clock pill failed to parse: Qt 6.10 reserves `short` | renamed (`7d55dbe`); `tools/tests/packages/qml-parse.sh` |
| Fedora 44 | Xournal++ as a weak dependency pulled in TeX Live, 322 MiB | suggested only (`0117bc2`) |
| every system | `plasma-fusion status` called the app icons layer a hiding per-user copy | `ec7d635` |
| NixOS | setup stopped with "python3 is missing" on a system without a system-wide Python, and the Python tools kept `#!/usr/bin/python3` | the Nix package brings a Python with Pillow and wraps the command and tools (`781b082`) |

The test images needed fixes of their own, not Plasma Fusion's: Debian's cloud kernel has no
virtio-gpu driver (the generic kernel), the NixOS image the QEMU guest profile and
`hardware.graphics.enable` (a display manager would turn it on), and the harness NixOS's wrapped
process names (`.plasmashell-wrapped`).

## What the 0.6.0 tests found (2026-10-18)

| System | Found | Fix |
|---|---|---|
| KDE neon | The installer's packages, built against neon's Plasma 6.8.0, upgraded KWin and `libplasma6` on a neon still at 6.7.5 and kept `plasma-workspace` 6.7.5. `libplasma6` 6.8.0 replaced the `libPlasmaQuick.so.7` that plasmashell 6.7.5 needs, so plasmashell did not start and the setup stopped. | The installer asks apt for a dry run first and stops when it would upgrade part of Plasma (#81; docs/parts/installer.md). |
| KDE neon (the test VM) | The refresh had left the VM at 6.7.5: plain `apt-get -y full-upgrade` refuses neon's pin downgrades. | `refresh.sh` and `prov-neon.sh` use `--allow-downgrades`, as neon's updater does. |
| Arch, KDE neon | `baloo_file_extractor` aborted in a loop (2514 core dumps in one run, the first before Plasma Fusion was installed) once a file appeared in `~`: KDE bug 524392 (KDE Frameworks 6.31 with Qt 6.12). On a stock Arch VM, one new file in `~` was enough. | Not Plasma Fusion's. `vmtest.sh` applies the bug's workaround for the test user before the installer's copy (`kde-baloo.service` with `QT_QPA_PLATFORM=offscreen`): skipped only where the user manager says the unit is not there (`LoadState` `not-found`), and any other failure fails the run. The crash gate is unchanged. Drop it once the tested frameworks have the fix. |
| Fedora 44 beta (the test VM) | After the refresh, the base's RPM database was malformed ("database disk image is malformed"), and the install failed. | `refresh.sh` verifies the database before the upgrade and after it, and rebuilds it if needed. |
| every system | Copy text's own selection (new in 0.6.0) was checked by a scratch after-login hook only. | `check-copytext.sh` runs in every `vmtest.sh`. It showed on all eight systems in the final round on `b0f7800` (73-128 ms after `Start()`), KWin 6.8.0 included, whose screenshot plugin changed since the beta. |

## What the SDDM lane found (2026-10-21)

The first runs of `sddmtest.sh`, on candidates from #101 (`0f5275b`, then `548c9ee`):

| System | Found | Fix |
|---|---|---|
| Debian testing | `sudo greeter-apply.sh` refused the packaged theme: "cannot be read by SDDM's greeter user". The check runs `find` as that user, `find` goes back to its starting directory, and `sudo` keeps the caller's, a 0700 home that user cannot enter. On every system with private homes (Debian, Fedora), since #98. | The check starts in `/` (#101, `548c9ee`); `greeter-sddm-root.sh` runs every apply from a directory only root may enter. |
| Fedora 44 | No greeter: SDDM logged in KDE's first-run wizard's own user (`plasma-setup`, `/etc/sddm.conf.d/99-plasma-setup.conf`), which runs until `/etc/plasma-setup-done` exists. Fedora's Wayland greeter does not log "Greeter session started successfully" either. | The lane marks the wizard done, as on an installed system, and waits for the greeter's own `Loading .../Main.qml` line, which names the theme it loaded (`embedded` for SDDM's own). |
| Arch | `pacman` timed out against the mirrors: the guest got an IPv6 route from QEMU's user network that goes nowhere on the test machine; with IPv4 only the mirrors still timed out now and then, and pacman has no retries of its own. | `vm.sh` gives the guests IPv4 only; the lane and the AUR lane's preparation (`lane-env.sh`) run pacman up to three times. |

Then all four passed on `548c9ee` (the merged `517bd03`), each from a fresh overlay:

| System | Plasma | SDDM, greeter | Stock theme (differs by) | Plasma Fusion greeter (largest delta) | Login | Restored |
|---|---|---|---|---|---|---|
| Debian testing | 6.7.4 | 0.21.0+git20260819, X11 | `debian-theme` (90.0) | `plasmafusion`, no theme warning (1.0) | Wayland session from SDDM, status "Plasma Fusion" | `debian-theme`, no crash |
| Ubuntu 26.10 | 6.7.5 | 0.21.0+git20251101, X11 | `ubuntu-budgie-login` (237.9) | as Debian (1.0) | as Debian | `ubuntu-budgie-login`, no crash |
| Arch | 6.8.0 | 0.21.0-7, X11 | SDDM's embedded theme (99.9) | as Debian (1.0) | as Debian | embedded, no crash |
| Fedora 44 | 6.7.5 | 0.21.0-13, Wayland (`sddm-wayland-plasma`) | `01-breeze-fedora` (100.7) | as Debian (1.0); no keyboard button on Wayland, as designed | as Debian | `01-breeze-fedora`, no crash |

Evidence archived outside the repository (`2026-10-21-sddm-vm-lane/run3-548c9ee/`).

## What the splash lane found (2026-10-21)

The first runs of `splashtest.sh`, on a candidate from `5ac4240` (the merged #105):

| System | Found | Fix |
|---|---|---|
| every system | Plymouth showed only its text splash: the VMs log to a serial console (`console=ttyS0`), and with a serial console active Plymouth manages the consoles alone, with details forced (`ply-device-manager.c`, `create_devices_from_terminals`, 24.004.60 and 26.134.222). | The lane adds `plymouth.ignore-serial-consoles`, Plymouth's own switch for it, next to `quiet splash`. A desktop has no serial console. |
| every system | Plasma Fusion's log-in splash (KSplash) looks like the Splash board, so a capture running into the session could match without Plymouth. | Each captured boot runs without the tty1 log-in, which follows the capture. |
| Ubuntu 26.10 | The installer failed: unattended-upgrades held dpkg's lock. Its daily run catches up at a random time within the first hour after a boot, and started at the second the installer did; `apt-get` gives up at once, where `apt` waits. | The installer waits for the lock as apt does (#106; docs/parts/installer.md). |
| Ubuntu 26.10 | The boot showed plymouthd's backtrace instead of the splash: Plymouth's script plugin dereferenced a missing console viewer, which it has when no text plugin can be loaded (fixed upstream after 26.134.222), and Ubuntu packs the FreeType one on its own. | `plymouth-install.sh` brings the text plugin where the script plugin needs it (#107; docs/parts/plymouth.md). |
| Arch | `pacman` timed out against the mirrors while `plymouth-install.sh` installed Plymouth. | The lane downloads Plymouth into pacman's cache first, three tries; the installer's own `pacman -S` installs it from there. |
| KDE neon | The installer's apt dry run failed ("held broken packages"): the base was at Plasma 6.7, the candidate built against neon's 6.8.1. | `refresh.sh neon` before the round, as the steps say. |

Then a final round on main at `f1c0597` (#106 and #107 merged): every channel built again, the
candidate's own installer served, no change by hand. All five pass, with no crash on any boot:

| System | Stock boot | After `--select` | After the uninstall | Kept by the uninstall |
|---|---|---|---|---|
| Fedora 44 | `bgrt`, differs (219.1) | matches (3.6) | `bgrt`, differs (214.5) | `plymouth-plugin-script` |
| Arch | no splash, differs (254.9) | matches (3.6) | `bgrt`, differs (219.1) | `plymouth` |
| Debian testing | `ceratopsian`, differs (205.0) | matches (3.6) | `ceratopsian`, differs (205.0) | nothing installed |
| Ubuntu 26.10 | no splash, differs (218.8) | matches (3.6) | no splash, differs (232.2) | `plymouth-label-ft` |
| KDE neon | `breeze`, differs (240.4) | matches (3.6) | `breeze`, differs (233.3) | nothing installed |

The figures are the closest frame's largest region delta (a match needs 6 or less, a difference
more than 18). Arch shows `bgrt` after the uninstall because the Plymouth the splash installer
added stays and then runs from the installed system; `plymouth-uninstall.sh --remove-plugin`
removes it. Debian's `plymouth-label` holds both text plugins and was already installed.

How long the splash shows in the VMs (Plymouth's log, from the pixel display added to removed, on
the boot after `--select`; the first round, then the final): Arch 9.4 and 9.7 s and KDE neon 6.1
and 5.3 s, from 1.5 to 2.1 s into the boot, in the initramfs; Debian testing 1.5 s and Ubuntu 26.10
1.4 s both times, the display coming only after the switch to the installed system (from 5.5 s).
Fedora 44 varies: 2.1 s with the display after the switch, then 4.5 s with it in the initramfs from
2.4 s; two of its six captured boots had it there. The lane takes a frame every 0.3 s: two or more
matched the board on each (after the fade-in).

Evidence archived outside the repository (`2026-10-21-splash-vm-lane/`,
`candidate-5ac4240/` and `final-f1c0597/`).

## Arch repository trial

This trial uses the `0.9.1` test versions. Start a fresh Arch overlay (`vm.sh start VM run`)
with stock KWin and the seven original AUR packages, including the rebuild hook and script.
Only the starting state may omit `plasma-fusion-launcherentry`. Set `SERVER` to the candidates
repository URL and `SET` to the set number. Choose the command for the key that signed the set:

- `arch-repo-trial.sh VM MODE SERVER KEY_URL FPR SET` for throwaway keys. Keep the same overlay
  running between `install` and `update`. For each set pass exactly `SERVER/trial-key-SET.asc`
  and the full fingerprint from that run's `publish-throwaway` log. The trial checks the
  downloaded key against that fingerprint.
- `arch-repo-trial.sh --repo-key VM install SERVER SET` for a repository-signed candidate.
  Use a separate fresh overlay and a reviewed checkout. Before touching the guest, the trial
  checks `.github/arch-repo-signing-key.asc` against the Arch repository fingerprint in
  `docs/RELEASING.md` and verifies `SERVER/plasma-fusion-full-candidates.db` against its
  `.db.sig` in a temporary GnuPG home containing only that key. It takes no key URL or
  fingerprint argument. Neither command falls back to the other's key.

Before a repository-key trial, verify the signed `artifact-SET.json` against the original
upload and both `set-SET` snapshots. Check that the database alias matches `set-SET.db` and
keep that set current throughout the trial. The guest must reject the expected fingerprint
before import, but a later database signed by the same key can pass that check. The trial
checks the installed set number after the transaction.

`install` inserts `[plasma-fusion-full-candidates]` with only `Server` before the first active
repository in `/etc/pacman.conf`. Otherwise a pending stock KWin upgrade can take precedence
over the fork's replacement. An existing candidates section or no matching insertion point
stops the trial. `pacman -Sy` must reject the unknown key before the guest imports the verified
bytes with `pacman-key --add -`, signs the key locally and installs `plasma-fusion-full` in
one system upgrade. `update` trusts the next set's key and upgrades without a package target.

Both modes check `pacman-conf --repo-list` for candidates first, the Server and the signature
policy before and after the transaction. They check all ten target versions (eight core
packages, `plasma-fusion-full` and `kwin-fusion`), KWin's provider and
local database, the Qt and Plasma pins (including the installed login check's list and each
group member's epoch), no newly installed group member, the full-profile record and removal of
both rebuild files. The crash collector runs under `sudo -n` to read the system journal for
this boot. A crash or a failed collector fails the trial. `test-arch-repo-trial.py` runs these
checks against a stand-in VM in CI. It signs fixture databases with disposable GnuPG keys and
checks that a wrong pin, substituted key or bad signature stops the trial before guest trust
changes. A hosted trial needs separate approval.

## The full profile's lane

`fulltest.sh` is ADR 0001's Fedora virtual-machine lane
([`../full-profile.md`](../full-profile.md)), sourcing `full-common.sh` for VM session, assertion,
feature-probe, and cleanup helpers. It runs separately from `run-all.sh` against a full-profile
Copr project's builds (the fork tag's KWin and the metapackage). The Arch lane uses its own
signed pacman repository.
The installer is the tree's own, stamped by `packaging/stamp-installer.sh` with `--full-fedora`
(`PF_FULL_FEDORA`, default `44 45`). For fresh installs, switches and updates with this tree's
installer, the test uses the guest's `VERSION_ID` to check the installed pin against the stamp.
Use the guest's release number to limit a trial to one target. Supply `--full-repo` (`PF_FULL_REPO`, default
the live `archledger/plasma-fusion-full`). A candidate runs with
`PF_FULL_REPO=archledger/plasma-fusion-full-candidates`: the live project has users and never
carries a candidate (RELEASING.md, step 2). `PF_PUBLIC=1` takes the published
installer instead, after a release, and that one names the live project. Before a VM starts, the
lane refuses a `PF_FULL_REPO` that is not OWNER/NAME, and `PF_PUBLIC=1` with any project but the
live one. Opt-in commit-status posting (`PF_POST_STATUS=1`, default `0`) requires 40-hex lowercase
SHAs in `PF_STATUS_KWIN_COMMIT` and `PF_STATUS_PF_COMMIT` (optional `PF_STATUS_KWIN_REPO`
defaulting to `archledger/kwin`, `PF_STATUS_PF_REPO` defaulting to `archledger/plasma-fusion`,
`PF_STATUS_URL` `https://...`, and `gh` on `PATH`); malformed or missing inputs fail pre-flight
with exit 2 before any VM starts. Results: `$PF_VM_HOME/results/NAME-full/`, `NAME-full-switch/`
and `NAME-full-update/`.

Every check is a line in `steps.log` (`ok` or `FAIL`, with what was found); a phase fails at its
end, with all of its checks known. Every login must bring a new session on tty1 and a running
shell and KWin within five minutes, and the session's start-up must end within 90 seconds after
that, the splash's unit (`plasma-ksplash.service`) read as `inactive` or `failed`, or the run
fails there (any other state, or one that cannot be read, is read again and counts as no end). A
start-up stage that misses KSplash keeps the splash up until its own timeout, and checks made
before then race the session's start. `fresh`, on a system without Plasma
Fusion:

| Phase | Checks |
|---|---|
| the base | the three KWin packages are stock ones (no `pf` distag), no full profile, no Plasma Fusion |
| `--full --dry-run` | the plan records the stock KWin, enables the stamped project (by its whole name: the live one's is a prefix of the candidates'), names the packages it replaces, locks the set and states the security cadence; the package facts are the same file as before |
| `--full` | `kwin`, `kwin-common`, `kwin-libs` at the pin the metapackage's record names, each locked there, the restore record with each one's stock version; all eight core packages at the metapackage's own version and from the stamped project's repository (the stock project can build the same version against Fedora's KWin, #197); the stamped project's repository enabled for dnf, found by its whole Copr id (a file with `enabled=0` does not count); a `distro-sync` to Fedora's KWin with that repository left out, by the same id, finds nothing to do and reports no conflict it skipped (without the lock dnf ends with the same words, after a "Problem:" report: the metapackage's exact requires hold the set then, checked by hand in the VM); status before the new login: the full profile with its pin and tag, and the note that the session still runs the KWin from before |
| the new login | status: the full profile, the three capabilities, no note but the decoration part's rebuild note (it compares with the installed KDecoration, which Fedora's updates move on their own, #194), the login check switched nothing off; the look-and-feel is Plasma Fusion's |
| the features on the fork | the navigation effect is not idle and follows the gesture lock (its two journal lines); the switcher is held open by a real Alt (a screenshot is taken then, for the eye: nothing reads it) and another of the three test windows is in front afterwards; the tiler's shortcut starts a session and ends it; no script error in the journal of the session's KWin (KWin's own QML included); no crash |
| `--full-restore` | the dry run names the three recorded versions and changes nothing; then the three KWin packages at the recorded versions, no lock (in a lock list that was read), no metapackage, no repository, no record, all eight core packages unchanged; status before the new login: the stock profile and the note to log in again, not the one about a fork installed by hand |
| the new login on stock KWin | status: the stock profile, none of the fork's capabilities; the session is still Plasma Fusion's; navigation checked against the pin (below), nothing follows the gesture lock; the switcher as above; the tiler's shortcut is refused ("the tiler needs the fork"); no script error, no crash |
| uninstall | the stock KWin, no lock, no repository, no package; after the login a session runs and its look-and-feel is not Plasma Fusion's; no crash |

The restore keeps navigation built for the fork's pin. Compare the upstream KWin versions,
without the RPM release. The decoration rebuild note is allowed in either case because Fedora
updates KDecoration independently (#194). The only other allowed note is the one required below.

- **Same version:** the login check switched nothing off. Navigation must say it stays idle
  because stock KWin lacks offscreen opacity capability version 1.
- **Different version:** status must name both versions in the navigation rebuild note and
  show exactly one `update` record, changing `kwinrc [Plugins] plasmafusion_navigationEnabled`
  from `true` to `false`. After the new login, `full-guest.sh navigation` reads the effective
  key with `kreadconfig6` and asks KWin `isEffectLoaded` for `plasmafusion_navigation`.
  Both must answer `false`. A failed probe or missing answer fails the run. The current KWin's
  journal must show no navigation activity, including import errors or either idle message,
  through the tiler check. Its refusal must appear in the final journal too. Even an idle
  message means the native library already ran (#305).

`switch` installs the stock profile first, with the published installer from the public Copr
project, checks that it left KWin alone, then runs the same `--full` phases on top (all eight
core packages must come from the stamped project). It ends with `uninstall` on the full system,
which returns stock KWin before removing the packages. In this mode the restore record's
directory, `/var/lib/plasma-fusion`, is made root's alone before `--full`, as
`greeter-apply.sh` leaves it (mode `0700`): the installer runs as the user, writes the record
with sudo and has to read it through sudo again (installer.md). The lane checks that the user
cannot read the record and that it is there with the stock versions, read as root; it cannot
tell whether the uninstall then synced to the recorded versions or to the names alone, since
both are the same KWin in the VM. The installer's own tests tell the two apart.

`update` is ADR 0001's security-cadence round, from the last release's full profile to a
candidate's (RELEASING.md, step 2). It starts with the published installer's `--full`, from the
live project (`lane-env.sh`), with the `--full` package checks against the live project's
repository, the release's pin and tag in status, and no crash. Its login check is logged, not
checked: a release from before #199 recorded no KWin version, so on a stock KWin of another
version than its pin that login is in safe mode, as its users have it until they update. Then
the VM moves to the stamped project (`dnf copr remove` the live one, `dnf copr enable` the
candidate's): the candidate's repository enabled, the live one gone, every package, lock and
record as before. The tree's installer runs `update`. Its dry run shows the unlock, one dnf
upgrade of the installed core packages and the metapackage, and the new lock. It changes nothing.
The starting release can have six core packages (before `style`), seven (before `launcherentry`)
or eight. The metapackage pulls in any new parts. After the update all eight core packages must
come from the stamped project and pass the `--full` checks at the stamped pin. The core packages
and metapackage share one new RPM transaction ID (`INSTALLTID`). The KWin packages share it
when the pin moves and keep their old IDs otherwise. The lock holds. Then the new login
and the features on the new fork as in `fresh`, and `uninstall` on the full system, as in
`switch`. Before a VM starts, the lane refuses `update` with the live project as `PF_FULL_REPO`
(and so with `PF_PUBLIC=1`): the live project holds the release it starts from.

What the lane shows of the two gated features is that the fork advertises them, that the features
run on it, and that they work by their fallbacks on stock KWin with the same packages. What each
does with its property is the subject of the parts' own tests (kwin.md, navigation-cpp.md).
When `PF_POST_STATUS=1`, `fulltest.sh` does not arm status posting until `check_full_packages`
succeeds on `12-facts.txt` and `full-lane-tool.py check-fedora-commits` confirms via GitHub
(`VERSION` at `PF_STATUS_PF_COMMIT`, `CMakeLists.txt` `PROJECT_VERSION` at `PF_STATUS_KWIN_COMMIT`,
and any snapshot `.git<short>` suffix on the installed metapackage) that those commits match the
installed RPM upstream versions; unlike Arch's signed `%XDATA%`, Fedora Copr RPM headers do not
embed full git commit SHAs, so this check guards against version/snapshot mismatches while relying
on the operator supplying the exact commits submitted to Copr. Only then does cleanup post
`full-profile/fedora` (`success` with `"<name> <mode>: kwin <pin>, plasma-fusion <meta>"`, capped
at 140 characters, or `failure` with `"<name> <mode>: failed"` on a later fault); any failure
before arming exits non-zero, preserves the overlay, and posts nothing, and a posting failure on a
passing run fails the lane with exit 1.

`test-fulltest.py` (CI `build`) runs the lane against a stand-in VM: the three modes pass
(`update` also with an unchanged pin, `fresh` with older, matching and newer stock KWin), plus the
opt-in `PF_POST_STATUS=1` paths (default silence including `_clean_lane_env` scrubbing inherited
`PF_POST_STATUS`, pre-flight commit/URL/`gh` refusals, cross-check match and mismatch refusal,
pre-arming silence, post-arming `failure`, and API failure), `full-guest.sh`
(`/usr/lib/plasma-fusion` writer lookup and `systemsettings` fallback), and `full-common.sh`
under `set -euo pipefail`. For a
different version the suite runs the guest's navigation probe with stand-ins for `kreadconfig6` and
`busctl`. The faults listed at the top of the file must fail the run, stop the VM and keep the
the file must fail the run, stop the VM and keep the overlay. Not every check has a fault: the
lane's plumbing (the copies into the VM, a crash collector that cannot count), the wording of the
`--full` plan and `update`'s check that its transaction is a new one (the pin and repository checks
fail first wherever it would) are covered by the passing runs only. Of the stamp, the tests check
the project it is given (the live one by default, the candidates' when named) and that the lock
check leaves out that project's repository by its exact id.

The first run (2026-11-14, on the first candidate builds) found one defect, in status: between
`--full-restore` and the next login it called the session's KWin "a fork installed by hand". The
packages are the distribution's by then and only the session still runs the fork; status now
tells the two apart (system.md).

The same checks on the ThinkPad found a second one, which no VM had: its
`/var/lib/plasma-fusion` was root's alone, from the login screen's setup weeks before, and the
installer did not find the restore record it had just written there. The VMs' directory was
always the installer's own, readable by all. `switch` now runs with the directory as the
ThinkPad's was.

## The full profile's Arch lane

`fulltest-arch.sh NAME [fresh|switch|update|live-check] [OPTIONS]` is the on-demand Arch
full-profile VM lane ([`../full-profile.md`](../full-profile.md)), sharing `full-common.sh` and
`full-guest.sh` with `fulltest.sh`. Unlike Fedora, Arch's full profile comes from the signed
pacman repository `archledger/plasma-fusion-full-arch` rather than Copr, so the lane uses
`full-lane-tool.py` for cryptographic pre-flight and installed-package verification and
`full-arch-guest.sh` for Arch repository switching, pacman snapshots, and PTY updates. Results land
in `$PF_VM_HOME/results/NAME-arch-full/` (`fresh`), `NAME-arch-full-switch/`,
`NAME-arch-full-update/`, or `NAME-arch-full-live-check/`. Exit codes: `0` pass, `1` lane or
status-posting failure, `2` usage or pre-flight refusal (before touching `OUT` or starting a VM).

### CLI options and environment (`fulltest-arch.sh`)

- `--db plasma-fusion-full-candidates|plasma-fusion-full-beta`: candidate database (default
  `plasma-fusion-full-candidates`; fixed to `plasma-fusion-full` in `live-check`, where any other
  `--db` exits 2).
- `--set R`: explicit set integer (`>= 101`); when omitted, pre-flight reads `current-<db>.json`
  (candidates) or live `set.json`.
- `--server URL`: repository base URL (default
  `https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates`, or
  `.../releases/latest/download` for `live-check`).
- `--from-repo SECTION=URL` and `--from-set P`: `update` mode only. Without `--from-repo`,
  `update` starts from live `plasma-fusion-full` at `.../releases/latest/download`; `--from-set P`
  pins the expected starting set `P < R`. When `SECTION` is `plasma-fusion-full-candidates` or
  `plasma-fusion-full-beta`, pre-flight verifies candidate layout; otherwise it verifies live
  layout (`set.json` + `<SECTION>.db[.sig]`).
- `--post-status`: opt-in GitHub commit-status posting (`full-profile/arch`, exact description
  `set=<R>`, requiring `gh` on `PATH`); default off so local runs never touch GitHub.
- `--status-url URL`: optional `https://` `target_url` attached to posted commit statuses.
- `--aur-channel public|local`: selects the stock source for `fresh` and `switch` (default
  `public`). For `switch`, `public` uses the published installer and AUR via `lane-env.sh`
  with `PF_PUBLIC=1`. For `fresh`, the stamped installer takes the restore recipe from the
  signed release tarball. Use `--aur-channel local` for a pre-tag restore before that release
  exists. In `fresh` mode, `local` stages only `PKGBUILD` and the source tarball into `~/aur` from
  `http://10.0.2.2:8088/arch/` without touching host `pacman` and runs an unstamped copy of
  `scripts/install.sh` with `PLASMA_FUSION_DEV=1` and `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` for
  `--full-restore`. Both local modes need the `channels.sh` test server.
- Environment: `PF_VM_HOME` (default `~/pf-vm`), `PF_REL` (default `~/pf-rel`),
  `PF_ALLOW_LOCAL_URL=0|1` (default `0`; passes `--allow-local-url` to `full-lane-tool.py` for
  offline loopback/`file://` tests), `PF_FULL_ARCH_REPO` (default
  `archledger/plasma-fusion-full-arch`), and installer stamp overrides (`PF_COPR_FEDORA`,
  `PF_PPA_SERIES`, `PF_DEB_TARGETS`, `PF_FULL_FEDORA`).

### Pre-flight, guest helper, and verification (`full-lane-tool.py`, `full-arch-guest.sh`)

`full-lane-tool.py` (stdlib Python 3; exit codes `0` ok, `1` verification/API error, `2` usage or
pre-flight error, `4` installed `%XDATA%` `set=` mismatch) provides five subcommands:

- `verify-candidate`: pins `.github/arch-repo-signing-key.asc` against `docs/RELEASING.md`'s `Arch
  repository key:` fingerprint (refusing the owner's release key
  `F35053398E3C80FE20891B82C10B8492BD7F30C6`, key bundles, secret keys, or revoked/expired keys),
  verifies `artifact-<R>.json.sig` with `gpgv` in a private temporary keyring, enforces canonical
  JSON and exact `RECORD_FIELDS`, validates `set-<R>.json` (`schema == 1`, `signing == "repo"`,
  `kind == "candidate"`, `target` matching `DB`, non-empty `sources.plasma_fusion.tag`), checks
  `manifest_sha256`, `database_sha256`, `run_url`, `inputs`, and `signed_files_sha256`, verifies
  `<db>.db` matches `database_sha256` and `<db>.db.sig` matches `signed_files_sha256`, verifies
  `<db>.db.sig` over `<db>.db` via `gpgv`, confirms the database entries match `set-<R>.json` via
  `verify_db_matches_manifest`, and emits `verified.json` plus `shlex`-quoted metadata (`SET`, `DB`,
  `KIND`, `TARGET`, `GUEST_TARGET`, `KWIN_VERSION`, `KWIN_TAG`, `PF_VERSION`, `STATUS_TARGETS`).
- `verify-live`: verifies `<db>.db.sig` over `<db>.db` via `gpgv`, validates `set.json` (`target`
  in `{"extra", "testing"}`, rejecting `"kde-unstable"`, `set >= 101`, non-empty
  `sources.plasma_fusion.tag`, non-empty `approval` when `kind == "candidate"`, and `kind ==
  "rebuild"` when `--require-rebuild` is passed — required by `live-check --post-status` for
  `record-refreshed-by-qt-rebuild`), matches database entries one-for-one via
  `verify_db_matches_manifest`, sets `guest_target` to `"extra"`, and targets live's `kwin` commit.
- `verify-installed --verified FILE --guest-dir DIR [--pacman-log FILE] [--before-pkgs FILE]`:
  checks the guest snapshot against the verified manifest. A current set has ten packages:
  the eight core packages, `kwin-fusion` and `plasma-fusion-full`. The checks cover the `kwin`
  provider (`kwin-fusion`), no `/var/lib/pacman/local/kwin-[0-9]*`, all packages at exact manifest
  versions with no other `plasma-fusion*` except `plasma-fusion-debug` (exempted from AUR `switch`
  builds), exact `%XDATA%` bindings (`set=<R>`, `source=<repo>@<commit>`, `recipes=<commit>`) on
  every package (exiting `4` if `set=` disagrees), empty `rebuild-files.txt`,
  `/usr/share/plasma-fusion/full-profile` `kwin=`/`tag=`, `/etc/pacman.conf` policy (`pacman-conf`:
  leading `[<db>]`, matching `Server`, empty section `SigLevel`, Arch's default 4-line global
  `SigLevel`), `pacman -Qi` for the whole set, exact Qt pins (allowing plain
  unversioned `qt6-declarative` on `plasma-fusion`), `kwin-fusion` `pins.plasma_deps` bounds,
  `plasma-fusion-full` `Depends On` / `Conflicts With` across Arch's `plasma` group with sync
  epochs (and no newly installed absent group member when `--before-pkgs` is given). With
  `--pacman-log`, one complete `[ALPM]` transaction must install or upgrade the entire set.
- `check-fedora-commits`: used by `fulltest.sh` to verify `VERSION` (plus any snapshot `.git<short>`
  suffix) and `CMakeLists.txt` `PROJECT_VERSION` on GitHub against installed RPM upstream versions;
  unlike Arch's signed package `%XDATA%`, Copr RPM headers do not embed full git commit SHAs, so
  this guards against mismatched versions while relying on the operator supplying the Copr commits.
- `post-status`: posts deduplicated `full-profile/arch` (`description` matching `^set=[1-9][0-9]*$`)
  or `full-profile/fedora` statuses via `gh api --method POST repos/{repo}/statuses/{sha}`.

`full-arch-guest.sh` is copied into the Arch VM alongside `full-guest.sh` and provides:
`configure-repos TARGET [CONF]` (preserving `[options]` and header comments while writing Arch
repositories in `bin/repos.sh` order — `extra`: `core extra`; `testing`: `core-testing core
extra-testing extra`; `kde-unstable`: `kde-unstable core-testing core extra-testing extra` — using
`[core]` mirrors and preserving file mode/ownership), `switch-repo OLD NEW SERVER TARGET [CONF]`
(atomically replacing the leading repository section and Arch repository order for `update` without
touching packages or restore records), `snapshot SECTION [DB_ROOT]` (collecting local `%XDATA%`,
`pacman -Qi`, `policy.json`, `plasma-group.txt`, `si-group.txt`, `gate.sh`, and `sudo -n` restore
record as a tar stream; honors `PF_GUEST_ROOT` and `PF_PACMAN_CONF` for offline tests),
`pacman-log-lines [LOG]` / `pacman-log-since N [LOG]`, `pty-update SCRIPT` (driving `sh SCRIPT
update --yes` in a Python PTY with `PF_PTY_TIMEOUT`, default `600` s, echoing output verbatim,
answering `Y\n` only to `:: Proceed with installation? [Y/n]` and `:: Replace ...? [Y/n]`, ignoring
`FULL_ARCH_WARNING`, and immediately sending `n\n` and failing non-zero on `Remove
plasma-fusion-full` or any other `[y/N]` / `[Y/n]` prompt), and `stop-plasma` / `start-plasma`
(stopping/starting `getty@tty1.service` as root or `sudo -n`, terminating active `tty1` login
sessions, stopping Plasma 6 `systemd --user` units individually via `systemctl --machine=<user>@.host
--user stop <unit>` for `tty1` and `ps` owners so `user@<uid>.service` does not keep `kwin_wayland`
or `plasmashell` alive over SSH, and polling up to `30` s until `kwin_wayland`, `kwin_x11`, and
`plasmashell` exit).

### Lifecycle, status-arming boundary, and Step 7 restore

Pre-flight verifies target (and `update` starting) metadata and stamps `install.sh` (plus
`install-start.sh` in `update`) via `packaging/stamp-installer.sh --full-arch --full-arch-repo
<db>=<server>`. For a verified nine-package starting set that predates `launcherentry`, the
current stamping tools use the installer template and version data from the starting commit.
That commit must be an ancestor of the checkout and its version must match the starting set.
For a live starting set the local release tag must also point to that commit. Git reads
these inputs without fetching missing objects. Use a checkout with the release history
and verified tags. The target installer still comes from the current checkout and verification
requires all ten packages.

The VM then boots a disposable overlay of `base.qcow2`, applies KDE bug 524392's
`kde-baloo.service` workaround (`02-workarounds.log`) and `powerdevilrc`, and checks the clean
stock base (`01-snap/`). Repository transitions depend on mode: `fresh` switches guest Arch repos
to `<R>`'s `target`; `live-check` uses `extra`; `switch` stays on `extra` to install stock AUR
Plasma Fusion (`05-stock-install.log`, `06-snap/`, verifying AUR rebuild hook present and zero
crashes), sets `/var/lib/plasma-fusion` to `0700` root-only, then configures `<R>`'s `target`;
`update` installs `<P>` on the starting set's `guest_target` (`05-start-install.log`, `06-snap/`,
`verify-installed`, `relogin`, status, crashes), then atomically moves to `[TARGET_DB]` +
`<R>`'s `target` with `switch-repo` (`07-snap/`).

Pre-flight refusals (`exit 2`, before `OUT` is created or QEMU starts) clean up temporary files,
create no overlay, and post nothing to GitHub. Through `--full --dry-run` (`10-dry-run.log`),
`--full --yes` or `pty-update` (`11-install.log`), and `verify-installed` (`12-verify-installed.log`
over `12-snap/` and `12-pacman.log`), `status_armed` stays `0`. Only after `verify-installed` exits
`0` does `fulltest-arch.sh` set `status_armed=1`. Any post-boot pre-arming failure (VM start/boot,
stock-base checks, mode setup, dry run, mirror/`pty-update`, mid-run alias replacement `exit 4` ->
`1`, or `verify-installed`) stops the VM, preserves
`$PF_VM_HOME/vms/NAME/failed-arch-full-run-<UTC>-<PID>.qcow2`, exits `1`, and posts nothing to
GitHub. Once armed, the lane checks the restore record (`system=arch`,
`kwin=<STOCK_KWIN>`, `complete=1`, hidden from user in `switch`), pre-relogin status
(`13-status-before-login.log`), `relogin`, post-relogin `plasma-fusion status` (`21-status.log`:
full profile, pin, tag, three fork capabilities, `FULL_ARCH_WARNING`, no AUR rebuild hint, zero
unexpected `note:` lines, `switched off: nothing`, `LookAndFeelPackage` `org.plasmafusion.*`), gated
features (`22-kwin.log`, `23-full` switcher across `konsole`/`dolphin`/`systemsettings`, `24-full`
tiler, `25-kwin.log` free of script errors), current-set `update --dry-run` / `update --yes`
(`27-update-dry-run.log`, `28-update-run.log` in `fresh`, `switch`, `live-check`), Step 7's restore
and uninstall checks, and crashes (`CRASH_SUDO=1`, `sudo -n python3 - < crash-count.py`). At
cleanup, `--post-status` posts `full-profile/arch` (`success` or `failure` with `set=<R>`) only if
`status_armed=1` (failing a passing run with exit 1 if posting fails).

**Stage 2 restore and uninstall (Step 7):** Targeting post-stage-2 candidate sets (which ship
`/usr/share/plasma-fusion/tools/system/arch-full-restore.c` inside `plasma-fusion`), Step 7 keeps
`status_armed=1` across all restore and uninstall gates:

- **In `fresh` mode:** runs `install.sh --full-restore --dry-run` in-session
  (`30-restore-dry-run.log`, verifying `pf-arch-restore --mode restore`, `[<TARGET_DB>]` exclusion,
  and unchanged packages, `kwin` provider, `/etc/pacman.conf`, and `full-restore.txt`), stops
  Plasma over SSH (`full-arch-guest.sh stop-plasma`), runs `install.sh --full-restore --yes`
  (`31-restore.log`: stamped `~/install.sh` on `public`, or unstamped `~/install-dev.sh` with
  `PLASMA_FUSION_DEV=1` and `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur` on `local`), verifies
  `32-snap` (`plasma-fusion-full` and `kwin-fusion` removed, `pacman -Qq kwin` == `kwin`, all eight
  stock packages at `pkgrel <= 99` without `set=` `%XDATA%`, AUR rebuild hook and script restored,
  `built-against/navigation` `kwin=` matching restored stock `kwin`, section/key/`full-restore.txt`
  removed, and signing key unchanged across the dry run), starts Plasma (`start-plasma` +
  `wait_plasma`), captures `40-restored-desktop`, checks capabilities, no `FULL_ARCH_WARNING`, and
  allows the `plasma-fusion update` note only when guest `setup-version` differs from installed
  `plasma-fusion`; when restored stock `kwin` matches fork upstream (`switched off: nothing`,
  running `plasma-fusion update` if `setup-version` differed) or differs (safe-mode
  `navigation` off verified via `41-status.log` and `full-guest.sh navigation` before
  `insession "plasma-fusion update"` + `relogin` -> `41-restored-updated` /
  `41-status-updated.log` asserting zero notes and `switched off: nothing`), and probes stock
  fallbacks (`42-kwin.log` / `45-kwin.log` idle `navigation` without gesture lock,
  `43-stock` switcher, `44-stock` tiler refused with `the tiler needs the fork`, zero script errors,
  zero crashes).
- **In all modes (`fresh`, `switch`, `update`, `live-check`):** runs `plasma-fusion restore`
  in-session (`50-user-restore.log`), stops Plasma (`stop-plasma`), runs stamped `install.sh
  uninstall --package-only --yes` over SSH (`51-uninstall.log`; `fresh` restores stock `kwin`
  and clears `full-restore.txt` first so its trailing uninstall tests the stock path, while
  `switch`, `update`, and `live-check` enter with the full profile installed and exercise
  `pf-arch-restore --mode uninstall`), verifies `52-snap` (no `plasma-fusion*` packages, stock
  `kwin`, section/key/`full-restore.txt` removed), starts Plasma (`start-plasma` +
  `wait_plasma`), and checks `53-after-uninstall` / `53-theme.txt` (starting desktop
  `LookAndFeelPackage` restored, zero crashes).

### Offline CI suites and live Arch VM check

Three offline Python suites run in CI (`build`):

- `test-full-lane-tool.py`: tests `verify-candidate`, `verify-live`, `verify-installed` (including
  exit-4 `%XDATA%` set mismatch, whole-set Qt pins, `plasma-fusion-debug` exemption, group holds,
  and single ALPM transaction), `check-fedora-commits`, and `post-status` using disposable GnuPG
  keys, a local HTTP server, and a stand-in `gh`.
- `test-full-arch-guest.py`: tests `configure-repos`, `switch-repo`, `snapshot`, `pacman-log-*`,
  real PTY `pty-update` prompt splitting and `[y/N]` abort handling, UID-0/non-root `stop-plasma`
  and `start-plasma` lifecycle and timeout handling, and end-to-end integration with
  `full-lane-tool.py verify-installed`.
- `test-fulltest-arch.py`: tests `fulltest-arch.sh` end-to-end against stand-in `vm.sh`,
  `vm-keys.py`, `stamp-installer.sh`, `gh`, and signed local HTTP candidate/live fixtures across
  all four modes, `extra`/`testing`/`kde-unstable` orderings, `switch` (`plasma-fusion-debug`,
  `0700` record, `--aur-channel local` asserting `PLASMA_FUSION_DEV_AUR_SRC=$HOME/aur`), `update`
  (live -> candidate and candidate -> candidate), `live-check` (smoke vs rebuild), Step 7
  `--full-restore` (both matching and differing KWin upstream post-restore flows, plus `fresh
  --aur-channel local`), stock fallback probes, `uninstall --package-only --yes`, `lane-env.sh`
  public AUR `pacman -Syu` retry and failure propagation, pre-flight/pre-arming status silence,
  post-arming `failure` posting, and fault classes.

**Live Arch VM check (2026-12-15, Set 105):** Read-only runs without `--post-status`
(`PF_VM_VGA='VGA,xres=1920,yres=1200,vgamem_mb=64' tools/tests/release-vm/fulltest-arch.sh arch
fresh --set 105` and `... arch switch --set 105`, disposable overlays, `base.qcow2` unchanged)
passed end to end against candidate set `105` (`kwin v6.8.4-pf1` `abee39ca`, `plasma-fusion`
`60149911`, `extra`, `signing=repo`):

- **`fresh` (exit 0, Steps 1–7, 0 crashes, 0 KWin script errors):** all 12 `verify-installed`
  invariants in a single pacman transaction, relogin, `plasma-fusion status` (full profile,
  all three fork capabilities, `FULL_ARCH_WARNING`, 0 notes), gated `navigation` + gesture lock,
  `switcher`, `tiler`, current-set `update --dry-run`/`--yes`, `--full-restore --dry-run` (all
  snapshots and key unchanged), `stop-plasma` (1 s), real `--full-restore --yes` (public AUR
  `0.9.1-1` clean-chroot `makepkg`, `gcc --sysroot=/host`, single-tx `libalpm` swap back to stock
  `kwin 6.8.4-1` + 7 stock `pkgrel <= 99` packages + AUR rebuild hook/script, Step 5 section/key/
  record removal), stock Plasma restart and fallback probes, `plasma-fusion restore`, and trailing
  `uninstall --package-only --yes`.
- **`switch` (exit 0, Steps 1–7, 0 crashes, 0 KWin script errors):** public AUR `0.9.1-1` stock
  install via `yay`, `/var/lib/plasma-fusion` `0700` hidden restore record, `--full --yes` switch
  to set `105`, relogin, gated features, `update`, `plasma-fusion restore`, `stop-plasma` (1 s),
  and real full-Arch `uninstall --package-only --yes` (`pf-arch-restore --mode uninstall` in one
  `libalpm` transaction + Step 5 cleanup + stock Plasma restart).

**Live Arch VM check (2026-12-14):** A read-only run without `--post-status`
(`PF_VM_VGA='VGA,xres=1920,yres=1200,vgamem_mb=64' tools/tests/release-vm/fulltest-arch.sh arch
fresh`, on a disposable overlay of `~/pf-vm/vms/arch/base.qcow2`, base unchanged) ran against
published candidate set `103` (built from pre-Stage-1 `v0.9.1` `abace0c4`, before `3816a638`):

- **Verified live:** GitHub Releases pre-flight (`artifact-103.json.sig` via `gpgv`, `set-103.json`,
  `set-103.db`, and `plasma-fusion-full-candidates.db` matched across GitHub 302 CDN redirects);
  VM boot, KDE bug 524392 workaround, and stock base (`kwin 6.8.4-1`, `plasma-workspace 6.8.4-1`);
  `--full --dry-run` (zero mutations); `install.sh --full --yes` (`rc=0`, real `pacman 7.1`
  Landlock/seccomp sandbox with `DownloadUser = alpm`, single transaction of 96 packages replacing
  `kwin-6.8.4-1` with `kwin-fusion-6.8.4.pf1-103` and installing all 9 set-103 packages alongside
  Arch's KF 6.33.0 upgrade); all 12 `full-lane-tool.py verify-installed` invariants (`kwin-fusion`
  provider, no `kwin-[0-9]*` local dir, 9 packages at set `103`, all 9 `%XDATA%` bindings, no AUR
  rebuild hook, `full-profile` record, `pacman.conf` policy, 9-package `pacman -Qi`, 6 whole-set Qt
  pins, 10 `kwin-fusion` `plasma_deps` bounds, 67 `plasma` group bounds/conflicts, single ALPM
  transaction); and the restore record (`system=arch`, `kwin=6.8.4-1`, `complete=1`).
- **Pending a post-stage-2 candidate:** the run stopped as expected at
  `13-status-before-login.log` (overlay preserved then discarded, `base.qcow2` unchanged) because
  set `103`'s packaged `plasma-fusion status` came from pre-Stage-1 `v0.9.1` (`abace0c4`), which
  lacked `FULL_ARCH_WARNING` and whose login check still reported `kwin=absent`. Post-relogin
  `plasma-fusion status`, gated features (`navigation`, `switcher`, `tiler`), `update`, Stage 2
  Step 7 (`--full-restore`, stock fallbacks, `uninstall`), and final crash gate on Arch wait for a
  post-stage-2 candidate set.

## Final round

Historical results from 2026-10-03:

Every channel built from `399fe3e` (Fedora 44, Arch, Debian testing, Ubuntu 26.10, KDE neon and the
shared `.deb`: built, installed, QML imports present, every QML file parsed by the system's Qt, no
lintian or rpmlint error), then the VMs, each from a fresh overlay of its provisioned system:

| System | Plasma | Installer | Setup | New login | Crashes | Uninstall |
|---|---|---|---|---|---|---|
| Fedora 44 | 6.7.5, Qt 6.11.2 | Copr lane (test repository), 27 s | 114 changes | Plasma Fusion desktop, launcher, lock screen; login check "versions=tested lock=tested; no change" | 0 | Fedora's desktop back, no package left |
| Arch | 6.7.5, Qt 6.11.2 | AUR lane, `makepkg -si` in the VM, about 3 min | 114 changes | as Fedora | 0 | as Fedora |
| Ubuntu 26.10 | 6.7.5, Qt 6.11.2 | PPA lane (test apt repository) | 114 changes | as Fedora, full dock | 0 | as Fedora |
| Debian testing | 6.7.4, Qt 6.10.2 | release `.deb` lane, `~testing1` set, signed `SHA256SUMS` | 114 changes | as Fedora, clock pill with date and time | 0 | as Fedora |
| KDE neon (noble) | 6.7.5, Qt 6.11.1 | release `.deb` lane, `~neon1` set | 114 changes | as Fedora | 0 | as Fedora |
| NixOS (unstable, image from `55afc07`) | 6.7.5, Qt 6.11.2 | prints the flake and module lines; the image has the module; `plasma-fusion setup` | 109 changes | as Fedora | 0 | `plasma-fusion restore`: the stock desktop back |

Every system passed (2026-10-03). Evidence archived outside the repository
(`2026-10-02-release/vm-tests/`).
