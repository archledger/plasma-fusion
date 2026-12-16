# Security policy

Plasma Fusion runs mostly as the logged-in user inside Plasma's own processes, but several
components cross privilege, compositor, restricted D-Bus, early-boot, or network boundaries:

- **Root / polkit / early-boot:** the release installer (`scripts/install.sh`, including its
  in-memory namespace chroot helper), the Arch full-profile restore helper
  (`tools/system/arch-full-restore.c`, `libalpm`), the battery charge-limit helper
  (`/usr/libexec/plasma-fusion/plasma-fusion-charge-limit`, via `pkexec` and polkit action
  `org.plasmafusion.charge-limit`), the login greeter and Plymouth boot-splash installers
  (`tools/system/greeter-{apply,restore}.sh`, `tools/system/plymouth-{install,uninstall}.sh`), and
  the Arch AUR pacman rebuild-notice hook.
- **Compositor / greeter / restricted D-Bus / in-process C++:** the optional full-profile KWin fork
  (`archledger/kwin`), the lock screen shell (`org.plasmafusion.lockshell`), the SDDM login theme
  (`packages/sddm-theme/`), `copytext`'s selection overlay (granted KWin's restricted
  `org.kde.KWin.ScreenShot2` interface), the compiled Qt and KWin plugins (`style-cpp` loaded in
  Qt 6 apps, `decoration-cpp`, `navigation-cpp`, `kcm-cpp`, `quicklook-cpp`), and the optional
  Fedora `notifications-cpp` wrapper and `pidfd` watcher.
- **Network / login path / user services:** the click-initiated captive-portal sign-in client
  (`plasma-fusion-portal-login`), the pre-desktop login check (`plasma-fusion-gate.sh`), and the
  per-user services (`plasma-fusion-app-icons`, `plasma-fusion-powerfx`).

What users can and cannot expect from each boundary is documented in the security assurance case
([`docs/SECURITY-ASSURANCE.md`](docs/SECURITY-ASSURANCE.md)). For cryptographic release
verification, see [`docs/security/VERIFY.md`](docs/security/VERIFY.md); for a critical-path code
walkthrough, see [`docs/security/AUDIT-GUIDE.md`](docs/security/AUDIT-GUIDE.md).

## Reporting a vulnerability

Please report security problems privately: on GitHub, open the repository's **Security** tab and
choose **Report a vulnerability**. Include:

- what you found and its security impact;
- steps to reproduce it, including laptop or tablet posture;
- your distribution, Plasma, KDE Frameworks, and Qt versions, plus `plasma-fusion status` output
  and the installed package version (`rpm -q plasma-fusion`, `pacman -Q plasma-fusion`,
  `dpkg -l 'plasma-fusion*'`, or your NixOS flake pin / `nixos-version`).

Do not open a public issue for a security problem. Reports are read by the maintainer, a single
person: expect an answer within a week. Fixes are made on `main`; there is no bounty.

## How a report is handled

1. **Acknowledge.** The maintainer answers in the private report within a week.
2. **Triage.** The maintainer reproduces the problem on the supported baseline — Plasma 6.7 and 6.8
   (tested on Plasma 6.8.4, KDE Frameworks 6.33, and Qt 6.11.3 across Fedora 44, Arch Linux, Ubuntu
   26.10, Debian testing, KDE neon, and NixOS) — and decides whether it is a vulnerability in Plasma
   Fusion. A problem in KDE's or a distribution's code is passed on to them, with the reporter's
   agreement (<https://kde.org/info/security/>). The reporter hears the result and severity.
3. **Fix.** The fix is prepared privately in the report's temporary fork, with a test that fails
   without it where one can be written, and goes to `main` through the usual checks. The maintainer
   tells the reporter when to expect it and agrees on the publication date with them.
4. **Publish.** A GitHub security advisory describes the problem, the affected versions, and the
   fix, with a CVE identifier where the problem affects users. Advisories are listed in the
   repository's **Security** tab.
5. **Credit.** The advisory names the reporter, and so does the text of the fix's commit message or
   pull request, unless the reporter asks to stay anonymous. (Commit messages carry no trailers
   besides `Signed-off-by`, so the credit is in the text.)

## Supported versions

The latest release and the current `main` branch. Fixes go into `main` and the next release; an
older release gets no fixes of its own (every channel updates to the latest). Problems in KDE Plasma
itself belong to KDE: <https://kde.org/info/security/>.
