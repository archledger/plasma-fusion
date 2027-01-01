<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# AGENTS.md — working in this repository

Dense guidance for coding agents (and anyone automating changes) contributing to Plasma Fusion.
For the human process, read [CONTRIBUTING.md](CONTRIBUTING.md); for the deep context of each part,
read its page in [`docs/parts/`](docs/parts/) before touching it. This file adds what an agent
needs on top: the hard rules, the exact commands, and where the facts live.

## The project in one paragraph

A KDE Plasma 6 desktop built from the Plasma Fusion design concept (macOS, GNOME and Windows 11
ideas on Plasma's Global Theme structure): themes, widgets, KWin scripts and effects, a lock
shell, a launcher, a dock, installers and per-channel packaging, in one source tree. Plasma 6.7 and
6.8 are both supported and tested (6.8-only parts load only where the API is present).
Project-authored code is GPL-2.0-or-later; files kept from
KDE's own sources (parts of the desktop, lock screen, task switcher and the notification
applet) keep their original licence (GPL-2.0-or-later, LGPL-2.0-or-later, LGPL-2.1-or-later or
the KDE-accepted GPL); artwork and documentation are CC-BY-SA-4.0,
data CC0-1.0, fonts OFL-1.1 — README.md has the table. The design boards in `design/` decide
every colour, size and drawing.

## Hard rules (never work around them)

Some of these are checks (a red check blocks a merge); the rest are project policy even where no
checker sees them.

- **One sign-off per commit in the author's own name.** Every commit carries exactly one
  `Signed-off-by` trailer — the *author's* name and email, which `git commit -s` fills in from the
  git configuration (for example `Signed-off-by: Jane Doe <jane@example.com>`). Commit under your
  own identity and never sign off as anyone else. Add no other trailer. Only on a verified
  Dependabot squash into `main` may GitHub append the bot and maintainer co-author lines
  ([`docs/parts/ci.md`](docs/parts/ci.md)). The `commits` workflow counts
  the trailers of every non-merge commit proposed (a squash merge counts as the one commit it
  makes), so an unsigned commit fails before a merge; a merge commit made while merging the base
  branch in is skipped by that check, but the rule still applies to it.
- **No AI attribution, anywhere in git or on GitHub.** Commit messages, branch and tag names,
  pull request and issue titles and bodies, review comments and release notes must not name or
  credit an AI agent, model or harness, must not link to AI products or sessions, and must not
  carry `Co-Authored-By`, `Generated-by`, `Claude-Session` or similar lines crediting such tools.
  The Dependabot exception above never permits AI attribution.
- **Sign your commits** (project policy; no workflow checks signatures). The repository's history
  is signed; keep it that way when you work in this repository's checkouts.
- **Stay REUSE-compliant**: every new file gets an SPDX header or a `REUSE.toml` entry;
  `reuse lint` must pass.
- **Never weaken a check to pass.** Do not delete, skip or rewrite tests, loosen CI, or silence a
  warning the check is right about — fix the cause; if the check itself is wrong, say so with
  evidence in the pull request. A warning that genuinely does not apply takes the repository's
  documented narrow suppression instead (for ShellCheck, a `# shellcheck disable=SCxxxx` line with
  the reason in a comment — [`docs/parts/ci.md`](docs/parts/ci.md)), never a blanket exemption.
- **Report security problems privately**: follow [`SECURITY.md`](SECURITY.md); never open a
  public issue for a vulnerability.
- **A behaviour change updates the same change's part page** in `docs/parts/` and needs a test
  that fails without it (the test policy is [`docs/parts/coverage.md`](docs/parts/coverage.md),
  "Test policy").

## Layout

| Path | What |
| --- | --- |
| `packages/` | the parts: `plasmoids/` (the bar and its widgets, dock, launcher, quick settings, meters, ...), `lockscreen/`, `sddm-theme/`, `kwin/` (the snap script and the effects), `decoration-cpp/`, `navigation-cpp/` (CTest + Python tests), `kcm-cpp/` (the settings module), `style-cpp/`, `quicklook-cpp/`, `copytext-cpp/`, `notifications-cpp/`, `portal-login/`, `power/`, `powerfx/`, `appicons/`, `apppairs/`, `config-write/`, `keyboard/`, `gtk/`, `konsole/`, `ktexteditor/`, `color-schemes/`, `look-and-feel/`, `plymouth/`, `compat/`, `common/` — many carry their own `tests/`; the part's page in `docs/parts/` lists each part's tests |
| `generators/` | the design sources: `plasma-style/`, `icons/`, `cursors/`, `wallpapers/`, `fonts/`, `decoration/`, `look-and-feel/`, `plymouth/` — the drawing pipeline from the boards |
| `tools/` | `build.sh` and `build.d/` (one script per part), `checks/` (the lints and their fixtures), `device/` (setup, restore, field log, gate — machine-facing tools), `tests/` (the packaging and release-VM harnesses), `plasma-fusion/` (the command-line tool) |
| `scripts/` | `install.sh` — the one-line installer (its test mode is also what the release VMs install from) |
| `docs/` | `PLAN.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `PACKAGING.md`, `SECURITY-ASSURANCE.md`, `security/{VERIFY,AUDIT-GUIDE}.md`, `parts/*.md` (one page per part: architecture, tests, how CI runs), `RELEASING.md` |
| `design/` | the 36 design boards — the reference; the boards decide visuals, not the code |
| `packaging/` | `fedora/`, `arch/`, `debian/`, `nix/`, `check-version.sh`, `release-assets.sh` |
| `fuzz/` | the fuzz targets (`app_icons`, `keyboard_keys`, `portal_login`, `previous_theme`) |

If you are not sure where a task lives, the part pages map it: widgets and the shell are under
`docs/parts/shell-*.md` (top bar, dock, launcher, quick settings, meters); the theme, icons and
cursors have their generator pages (`plasma-style.md`, `consistency.md`, `icons.md`,
`app-icons.md`, `cursors.md`), wallpapers are `foundation.md`; packaging and installs are
`system.md`, `installer.md`, `nixos.md`;
the device scripts are `device.md`, the login check `gate.md`, the terminal and editor themes
and the shared foundations `foundation.md`, the test harnesses `testing.md` and `ci.md`, the VM
harness `release-tests.md`.

## Generated outputs: change the source, regenerate

Most of the drawings the desktop ships — the Plasma styles' SVGs, the icon themes, cursors,
wallpapers — are **generated** from the design boards (`design/boards/*.dc.html`) and the sources
in `generators/` (the wallpaper SVGs under `generators/wallpapers/svg/`); the build scripts write
them into the staged tree (`STAGE`), not into the source `packages/` directory (only some art,
such as the Global Theme previews, is committed). The part's page in `docs/parts/` names the
generator, its inputs, its command and its own tests (for example
`generators/plasma-style/gen_plasma_style.py` writes complete theme packages). Do not hand-edit
generated files: change the generator, regenerate, and run the generator's tests and the part's
suite over the output. Some files are deliberately kept by hand
(for example the Breeze fallback set) — the part page says which. The boards decide the style,
but part pages also define work derived in that style rather than drawn on a board (the derived
icon and cursor sets, documented deviations — docs/parts/icons.md and cursors.md): maintain those
as their pages prescribe, and do not invent values beyond the boards and those derived sets.

## Build and check (exactly these commands)

- `tools/build.sh [NAME...]` — build the staged parts into a HOME tree under `STAGE` (default
  `stage/home`); it first runs the QML lints in `tools/checks/` (motion, a11y, id scope, calendar
  tile, QML compile) and `config-notify-lint.py` over what the packages install and, with
  `--tests`, over the test code (no setting written with `kwriteconfig6 --notify`;
  docs/parts/config-write.md, docs/parts/testing.md); `PF_LINTS=fail|warn|off`, default
  fail. `NAME` is a part name: a `tools/build.d/` script without its numeric prefix and `.sh`
  (`20-plasma-style.sh` builds as `plasma-style`; `ls tools/build.d/` lists them). If any name
  is unknown, the script reports it and exits 2 before creating the stage, running checks or
  building any part. Test offline with `bash tools/tests/build-selection.sh`. The compiled parts
  (`decoration-cpp`, `kcm-cpp`, `navigation-cpp`, `quicklook-cpp`, `copytext-cpp`, `style-cpp`, and
  `notifications-cpp`, packaged only for Fedora 44 and later as the optional notification applet)
  are CMake projects with ctest suites, packaged with `packaging/build-rpm.sh --compiled` — their
  part page has the details.
- `tools/checks/tests/run.sh` — the lints' own fixtures.
- `tools/checks/shellcheck.sh` — ShellCheck over every script.
- `ruff check` — Python, configuration in `ruff.toml`.
- `git clang-format --diff main` — C++, KDE's style (`.clang-format`).
- `packaging/check-version.sh` — `VERSION` against the spec, the PKGBUILD and the Debian changelog.
- A part's own suites, listed on the part's page in `docs/parts/` — the build names are not all page
  names (`dock` → `shell-dock.md`, `desktopcards` → `desktop-cards.md`, `keyboard-keys` →
  `keyboard.md`; the routing above maps the rest). CI runs most of them; a suite with no workflow
  (the plasma-style generator's `tests/`, for example) is yours to run. The QML suites are Python
  and run offscreen; the suite's usage comment or its part page names the exact command —
  several need a private bus
  (`cd packages/<...>/tests && QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 <suite>.py <stage-home>`,
  e.g. the quick-settings and dock suites), others run with `QT_QPA_PLATFORM=offscreen` alone
  (e.g. the calendar-date, backdrop-reload and wheel-guard checks). A bare `python3 <suite>.py`
  on a live display is never the right run. The JavaScript suites run with `node`; the C++ parts
  run their ctest suites, which CI runs under the `sanitizers` workflow's flags.
- Packaging a snapshot: `packaging/build-rpm.sh` (add `--compiled` to include the compiled
  parts; the default builds the shared part only); the other distribution channels have
  container-driven builders in `tools/tests/packages/`. NixOS is the exception: it is the flake
  (`packaging/nix/`, checked with `nix flake check` locally — no CI job runs Nix —
  docs/parts/nixos.md).

Run the checks a change touches locally before proposing it. CI covers the checks that have jobs
(a red check is never waved through), but not every suite does: `nix flake check` is local-only —
no workflow runs Nix — and a part suite without a workflow (the plasma-style generator's `tests/`,
for example) is local-only too. The Fedora jobs run in Fedora 44 containers, the package-channel
jobs in a container of their target system (Arch, Debian testing, Ubuntu, KDE neon) and several
other workflows on Ubuntu runners; a Fedora 44 KDE machine with `podman` can reproduce all of them
except the VM harness, which needs QEMU with KVM and the images its page describes. The compiled
parts need the dependencies their part page lists (`dnf builddep`).

## What every change arrives with

- A test in an automated suite that fails without the change — new behaviour and every bug fix. The
  test policy's two exceptions carry over: behaviour only a person can judge (a look against the
  design boards) is stated in the pull request with the screenshots, and a bug that cannot be
  reproduced without hardware or inside Plasma says why
  ([`docs/parts/coverage.md`](docs/parts/coverage.md), "Test policy").
- The part's page in `docs/parts/` updated in the same change when behaviour changes.
- The checks that cover it run locally, with the commands and their results named in the pull
  request (the house style: what was verified, how, and what was not).
- One subject per pull request; commits with exactly one DCO trailer and a signature. The required
  checks are `DCO and attribution`, `REUSE compliance` and `plasma-fusion RPM (Fedora 44)`;
  changes to compiled parts also wait for `compiled` and, where it applies, `sanitizers`. The
  maintainer reviews and merges.

## Deferred and blocked work

Follow [docs/DEFERRED.md](docs/DEFERRED.md) when a required design, dependency or validation blocks
progress, or approved work is intentionally deferred. Link the issue, evidence and concrete
re-entry condition; continue only independent work. Deferral never permits skipped tests, weaker
checks, changed compatibility contracts or treating an incomplete feature as shipped.

## Conventions

- English, plain sentences, **why-first comments**, wrapped at 100 columns; the style of the
  surrounding code wins. QML: 4 spaces. Shell: bash with `set -euo pipefail` and an SPDX header.
  Three scripts are exempt by contract. The two POSIX `sh` scripts — `scripts/install.sh` (parsed
  and tested with dash and BusyBox; docs/parts/installer.md) and the pacman hook
  `packaging/arch/plasma-fusion-rebuild` (ShellCheck reads its shebang) — keep their interpreters
  and never gain `pipefail`. `tools/device/gate/plasma-fusion-gate.sh` is bash but must continue
  after errors and always exit 0 (the login check; CONTRIBUTING.md exempts it too), so it states
  that in a comment instead of setting `-e`; do not add strict mode there either.
- QML rules the lints enforce: no literal animation durations and no endless animations
  (`motion-lint`; the login splash, `packages/look-and-feel/common/contents/splash/Splash.qml`, is
  exempt — it runs only while logging in), every interactive item has an accessible name
  (`a11y-lint.py`), an `id` is used only inside the component that declares it
  (`id-scope-lint.py`), and every QML and JavaScript source file compiles with Qt's own compiler
  (`qml-compile.sh`; a newer Qt can reject what an older one accepted, so CI also runs it with the
  newest Qt).
- Commits: one subject each; a short imperative title, a blank line, a wrapped body that says why,
  then the DCO trailer. No tool banners, no emoji, no attribution lines.
- Keep diffs to the change: no unrelated cleanup, no reformatting of neighbours. Preserve public
  behaviour and user data formats unless the task changes them.
- Verify external facts (Plasma/KDE API shapes, package versions, upstream fixes) against the
  actual sources for the version at hand before relying on them; say what was verified and what
  is inference.

## KDE-aligned design and review

Write code a KDE contributor can readily understand and maintain. Follow the language-specific
standards in [CONTRIBUTING.md](CONTRIBUTING.md), not just the formatter. Existing dense or
inconsistent code is not a precedent for new work. When a maintainability pass is the agreed
priority, complete its scoped steps before starting new features.

- Before implementing, read the affected part and its tests; find an analogous local or
  version-matched KDE/Qt implementation. For upstream submissions, also read prior maintainer
  feedback and relevant merged patches with their review discussions. Passing CI alone does
  not establish that a design fits upstream.
- Fix behavior at the layer that owns it. Reuse existing components, helpers and state instead
  of adding parallel machinery. Add an abstraction only when it removes real duplication or
  makes responsibilities clearer; fewer lines alone are not an improvement.
- In C++, make ownership and lifetimes clear using the appropriate QObject ownership,
  connection contexts and RAII. In QML, prefer declarative bindings, explicit property types,
  typed functions and existing Plasma/Qt components. Preserve Fusion's design tokens and
  version-compatibility behavior. Python and shell keep their own documented conventions.
- Keep functions and components focused, names descriptive and comments about non-obvious
  reasons or constraints. Document public contracts; do not narrate obvious operations or
  hide necessary lifecycle and error handling to shorten a patch.
- Separate behavior-preserving cleanup from fixes and features. Limit it to a named scope,
  preserve regression coverage and run the affected checks. Do not mass-reformat the tree or
  introduce new formatter rules as incidental cleanup. Address existing issues incrementally;
  validate each step before starting the next.
- Describe the problem, correction and validation briefly in the pull request. Put detailed
  investigation evidence where it can be referenced. Distinguish formatting checks, source
  review and runtime tests; report which were actually completed.

## Testing: offline first, then a session, a VM, or hardware

Prove the logic offline; use the lower rungs only for what genuinely needs a desktop.

1. **Offline** — the part's suites (`docs/parts/<part>.md`, `docs/parts/ci.md`), `tools/build.sh`
   with its QML lints, and the C++ parts' ctest suites. Nothing here touches a session; start
   here. (The separate regression harnesses — icon positions, the performance gate, the adaptive
   matrix — are [`docs/parts/testing.md`](docs/parts/testing.md).)
2. **An isolated session on this machine** — `tools/vsession/vsession.sh NAME SCENARIO [WxH]
   [TIMEOUT]` runs a headless Plasma session (its own D-Bus bus and Wayland socket; it never
   touches the logged-in desktop) and sources `SCENARIO`, a bash file, inside it; the scenario can
   `shot NAME` screenshots, and everything lands under `/var/tmp/pfv-NAME` (`PFV_BASE` overrides).
   `tools/vsession/cvsession.sh NAME SCENARIO SEED_DIR [WxH] [TIMEOUT]` runs the same scenario in a
   Plasma test container (the seed directory is required; build the image with
   `tools/container/test/build.sh BASE TAG`; the base images cover Fedora 44's Plasma and the beta
   COPR — docs/parts/containers.md), results in `./vsession-out/NAME`. This is the cheapest
   rung that shows QML under a real plasmashell and KWin.
3. **A VM** — `tools/tests/release-vm/`: provision a system once (`provision.sh`), drive it
   (`vm.sh create|start|wait|ssh|shot|stop`), run the end-to-end installer and login check
   (`vmtest.sh NAME LANE`), and the release matrix (`build-all.sh`, `channels.sh`, `run-all.sh`;
   docs/parts/release-tests.md). Use it for install, upgrade, uninstall and login paths, and for
   anything that ends the session — never experiment with a logout, lock screen or power action on
   a machine you cannot recover unattended.
4. **Real hardware** — a convertible or touch device answers what emulation cannot: touches, pen,
   postures, brightness, suspend, hotspots. The device scripts (`tools/device/`, the
   `plasma-fusion setup|update|status|restore` command, docs/parts/device.md) are built for that.
   To validate a freshly built `stage/home` there, **deploy it first**:
   `tools/device/fusion-config.sh --install stage/home`, then restart the shell
   (`systemctl --user restart plasma-plasmashell`). `plasma-fusion update` is for an installed
   package after an upgrade and does *not* deploy a stage; the login screen, splash and fonts
   need a logout. Take a screenshot for a visual change and read the journal
   (`journalctl --user -f`, `coredumpctl`) for errors. Leave the machine as you found it, and
   never leave a test in a state the next person cannot undo.

The test containers and the `compiled` workflow's beta build are the stable and beta Plasma
lanes; the release-VM harness runs each system's own (stable) Plasma. When a change touches a part
that depends on Plasma internals, test it on the series it is built for — the beta lane is the
container and compiled-build one.

## Releases

`VERSION` is the only version (the spec, the PKGBUILD and the Debian changelog follow it,
`check-version.sh`). The process — version bump pull request, the VM matrix on the merged commit,
the signed tag, release assets and the channels — is [`docs/RELEASING.md`](docs/RELEASING.md).
Do not tag, change packaging metadata or touch `.github/` release plumbing without following it.
