# Contributing to Plasma Fusion

Plasma Fusion is maintained by one person. Bug reports, fixes, translations, and ideas are welcome.
Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md); how decisions are made is
in [`GOVERNANCE.md`](GOVERNANCE.md). For how the desktop is put together, read
[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md); for packaging and distribution channels, read
[`docs/PACKAGING.md`](docs/PACKAGING.md); for translations, read [`po/README.md`](po/README.md).
If you use a coding agent or automate changes, [`AGENTS.md`](AGENTS.md) has the hard rules, the
exact commands, and where the facts live.

## Reporting

- **Bugs:** open an issue with your distribution, Plasma, KDE Frameworks, and Qt versions, the
  output of `plasma-fusion status`, whether the machine is in laptop or tablet posture, what you
  did, what you expected, and a screenshot if it is visual.
- **Security problems:** do not open a public issue; follow [`SECURITY.md`](SECURITY.md).
- **Questions and ideas:** GitHub Discussions.

## Changing something

1. Fork the repository and make a branch from `main`.
2. Read [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) and the part's page in `docs/parts/` first;
   the design boards in [`design/`](design/README.md) decide every colour, size, and drawing.
3. Keep the change to one subject, following the coding standards below and the style of the
   surrounding code and comments. Update the part's page in `docs/parts/` in the same change when
   behaviour changes.
4. Run the checks that cover your change:
   - **Staged parts & lints:** `tools/build.sh` (every part, with its built-in QML, a11y, motion,
     id-scope, config-notify, and translation lints) and `tools/checks/tests/run.sh`;
   - **Coding style:** `ruff check` for Python (`ruff.toml`), `git clang-format --diff main` for
     C++ (KDE's style, `.clang-format`), and `tools/checks/shellcheck.sh` for shell scripts; QML
     follows the surrounding code (4-space indentation). See [`docs/parts/ci.md`](docs/parts/ci.md),
     "Coding style";
   - **Compiled C++ parts** (`packages/{decoration,kcm,navigation,quicklook,copytext,style,notifications}-cpp`):
     configure and test locally with CMake and CTest:
     ```bash
     cmake -S packages/<part>-cpp -B build/<part> -G Ninja
     cmake --build build/<part>
     tools/tests/ctest-required.sh packages/<part>-cpp build/<part>
     ctest --test-dir build/<part> --output-on-failure
     ```
     To reproduce CI's AddressSanitizer + UndefinedBehaviorSanitizer checks in a Fedora 44
     container, run `tools/sanitizers/run.sh packages/<part>-cpp /tmp/build`; to build RPMs
     including all compiled parts, run `packaging/build-rpm.sh --compiled`
     ([`docs/PACKAGING.md`](docs/PACKAGING.md));
   - **Translations:** see [`po/README.md`](po/README.md) and run `tools/build.sh translations`
     (plus `tools/build.sh sddm` when `.ts` catalogs change);
   - **Part tests:** run the part's own suites (for example `tools/device/tests/gate-unit.sh`,
     `packages/common/tests/icontile.sh`, `packages/appicons/tests/*.py`), listed on its page;
   - **Test policy:** new behaviour and every bug fix need a test in an automated suite that fails
     without the change ([`docs/parts/coverage.md`](docs/parts/coverage.md#test-policy)).
5. Give every new file an SPDX header or a `REUSE.toml` entry (`reuse lint` must pass).
6. Open a pull request against `main`. It needs `DCO and attribution`, `REUSE compliance`, and
   `plasma-fusion RPM (Fedora 44)` to pass (plus `compiled` and `sanitizers` for compiled parts);
   the maintainer reviews and merges it.

## Coding standards

Contributions follow these styles. Where a checker or formatter configuration is in the repository,
it is the exact rule; the build and CI run the checks listed in
[`docs/parts/ci.md`](docs/parts/ci.md).

- **Every file:** UTF-8 text with Unix line ends, indented with spaces. Comments say why, in plain
  sentences, wrapped at 100 characters. Files kept from upstream projects stay as they are.
- **Bash** (`#!/bin/bash`): clean under [ShellCheck](https://www.shellcheck.net/) at warning level
  (`shellcheck -S warning`). Start with `set -euo pipefail`; a script that must never stop on an
  error (such as the login check, which must always exit 0) says so in a comment instead. Quote
  every expansion, pass argument lists as arrays, run no data through `eval`, make temporary files
  with `mktemp`. Two-space indentation. A usage comment at the top that `--help` prints.
- **Python** (`python3`; the standard library and Pillow, PySide6 only where Qt must render):
  [PEP 8](https://peps.python.org/pep-0008/) for names, imports, spacing, and four-space
  indentation. Comments and docstrings wrap at 100 characters; code lines stay within the line
  length of `ruff.toml`. Run programs with `subprocess` and an argument list, never `shell=True`,
  with a timeout.
- **C++** (the compiled parts): the
  [KDE Frameworks coding style](https://community.kde.org/Policies/Frameworks_Coding_Style), as
  KDE's clang-format configuration
  ([KDEClangFormat](https://api.kde.org/ecm/kde-module/KDEClangFormat.html)) formats it. No new
  compiler warnings under `KDECompilerSettings`.
- **QML and JavaScript:** [Qt's QML coding conventions](https://doc.qt.io/qt-6/qml-codingconventions.html)
  as Plasma's own QML uses them, four-space indentation. Type function parameters. User-visible
  text goes through `i18n()`. Every interactive item has an accessible name
  (`tools/checks/a11y-lint.py`); animation durations come from the `Motion` tokens, never literal
  numbers (`tools/checks/motion-lint.sh`). Values from outside a widget that go into a command are
  typed, allowlisted, or quoted ([`docs/SECURITY-ASSURANCE.md`](docs/SECURITY-ASSURANCE.md),
  section 6).
- **Commit messages:** see below.

These rules apply to all new and changed code; existing files are brought in line incrementally as
they are touched without unrelated mass reformatting.

## Commits

Every commit is signed off under the
[Developer Certificate of Origin](https://developercertificate.org/): `git commit -s` adds the line
`Signed-off-by: Your Name <you@example.org>`. Keep this as the only trailer in each proposed
commit. The check also rejects messages that name AI tools. Write what changed and why, in
plain sentences. GitHub may append co-author lines for the bot and maintainer when merging a
[Dependabot pull request](docs/parts/ci.md#when-something-speaks-up) into `main`.

Contributions are licensed like the files they change (see [`COPYING`](COPYING), `REUSE.toml`, and
[`docs/PACKAGING.md`](docs/PACKAGING.md)).
