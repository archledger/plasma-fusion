# Part: continuous integration and repository automation

What runs on GitHub for `archledger/plasma-fusion`, what the repository settings are, and what to
do when one of them speaks up. Set up 2026-10-01 (CI) and 2026-10-02 (automation).

## Workflows (`.github/workflows/`)

| Workflow | When | What |
|---|---|---|
| `commits` | every push to `main`, every pull request | One `Signed-off-by` (DCO) per non-merge commit and no AI attribution. Only a verified Dependabot squash can also carry the co-author lines described below. |
| `reuse` | push, pull request | REUSE 3.3 compliance (`reuse lint`) |
| `build` | push, pull request | fedora:44: lint self-tests (including the documentation guard self-tests), the documentation drift/link/packaging-label/leak guard (`tools/checks/docs-lint.py`), and the settings writer's signal against `kwriteconfig6 --notify`'s with Fedora's busctl (systemd 259, which `POSIXLY_CORRECT` affects), and in archlinux:base with the newest Qt the QML compile check (`tools/checks/qml-compile.sh`) and the lint self-tests with it, and with the newest KConfig the settings writer's signal against `kwriteconfig6 --notify`'s and its callers' helper lookups (`packages/config-write/tests/notify_identity_test.py`, `lookup-unit.sh`; [`config-write.md`](config-write.md)), plus the captive-portal resolver suite (`packages/portal-login/tests/portal_login_test.py`, [`portal-login.md`](portal-login.md)) and live Wayland plain-clipboard reader suite (`packages/clipboard-plain/tests/clipboard_plain_test.py`); offline performance timing-oracle and window-log tests, the Quick Settings captive-portal status and launch suites (`portal_status_test.py`, `portal_login_qml_test.py`), the login-check unit tests, one version everywhere (`packaging/check-version.sh`), the full-profile spec branch (`packaging/check-full-profile.sh`) and Nix full-profile record (`packaging/nix/test_full_profile.py`), every Plasma Fusion directory the packages create owned by one of them, so that none is left after removal (`packaging/check-owned-dirs.py`), the patch lanes' source fetch (`packaging/patches/test_fetch_source.py`), the shared part's RPM (`packaging/build-rpm.sh`, `%check`, rpmlint), the RPMs as an artifact; a second job runs the SDDM login screen's apply and restore as root in fedora:44 with its sddm package (`tools/system/tests/greeter-sddm-root.sh`) |
| `packages` | changes to `packaging/`, the installer, the command, the login check (`tools/device/gate/`, whose package list the full profile's Arch metapackage is stamped from), `VERSION`, `docs/RELEASING.md` or either signing key in `.github/`; weekly (Tuesdays 06:10 UTC) | every channel from a source tarball of the commit, each in a container of its system: the Fedora RPMs (`%check`, rpmlint), the Arch PKGBUILD (namcap), the Debian packages for Debian testing, Ubuntu 26.10 and KDE neon (lintian); each installed and checked (`tools/tests/packages/`: among others, every compiled part's built-against record and `plasma-fusion status` naming each part, `parts.sh`); and the installer: ShellCheck, `dash -n`, `busybox sh -n`, `tools/tests/installer/run.sh`; the Arch package's pacman hook (`tools/tests/packages/arch-hook-unit.sh`, a fake pacman under sh, dash and busybox sh; `arch.sh` runs the installed hook against the system's database); `arch-full` in archlinux:base checks `.github/arch-repo-signing-key.asc` against `docs/RELEASING.md` and the installer's copy (`arch-repo-key.sh`), the full profile's recipe pins and stamps (`arch-full-stamp.sh`), then pacman's behaviour with them (`arch-full-pins.sh --stubs`) on a stub set, metadata-only packages of the stamped recipes, in a temporary root where every dependency has a metadata-only stand-in and nothing runs with `-dd`: one `pacman -Syu` replaces stock `kwin` and the stock packages with the set, and pacman refuses a Qt move, a Plasma package of the next series (its pre-releases from X.Y.80 included), a soname move and a set newer than the user's Qt, while a held member is kept by the metapackage's conflict without the metapackage being removed (given a built set's packages and its `set.json` instead of `--stubs`, the script checks that set, skipping, as its output says, a conflict case the set has no member for); and `install.sh --full` on Arch with the real pacman, pacman-key, vercmp and sudo against fixture repositories under dash and sh (`arch-full-install.sh`) |
| `compiled` | changes to the compiled parts, weekly | the seven compiled parts (navigation effect, decoration, settings module, Quick Look, copy text, notification applet copy and widget style): `dnf builddep`, cmake with `CXXFLAGS=-Werror -Wno-error=deprecated-declarations` (a compiler warning fails the build, a deprecation stays a warning), ctest (see "Dynamic analysis" for the tests), against Fedora 44's Plasma (**stable**) and against KDE's Plasma beta packages (**beta**, the `@kdesig/kde-beta` Copr; may fail without failing the run: an early warning for the next Plasma release) |
| `kwin-backport` | changes to the optional KWin backport (`packaging/patches/kwin/`) or the source fetch it shares (`packaging/patches/fetch-source.sh`), the placement memory, its session scenarios and their tools; nightly (04:15 UTC) | Fedora 44's newest KWin source package (it must be 6.7.5, 6.8.2, 6.8.3 or 6.8.4): **native**, the backported tests and the suites around them, built from the prepared source with Fedora's own configuration and flags plus `BUILD_TESTING`, with the backport and without it (`packaging/patches/kwin/native-tests.sh`), and **native-compare**, which rejects unhealthy startup and backport regressions; **sessions**, the rebuilt RPMs and placement scenarios on stock and patched KWin without a physical GPU (`tools/tests/kwin-backport/run.sh`). The rebuilt packages never leave the runner. See "KWin backport lane" |
| `coverage` | weekly (Wednesdays 06:10 UTC), by hand | `tools/tests/coverage.sh` in fedora:44: statement coverage of Python, shell and JavaScript over the build and the offline tests, and of each compiled part over its tests; the tables in the job summary, the reports as artifacts (docs/parts/coverage.md). It fails when a test fails (its `tests.tsv` row) or the measurement itself does |
| `plymouth` | changes to the boot splash scripts, weekly (Wednesdays 06:20 UTC) | `tools/system/tests/plymouth-root.sh` as root in a container per system with a kernel and its own initramfs builder and Plymouth: Fedora 44 (dracut), Debian testing (dracut, initramfs-tools), Ubuntu 26.10 (dracut, initramfs-tools as on KDE neon), Arch (mkinitcpio); docs/parts/plymouth.md |
| `workflow-audit` | changes to workflows | zizmor (security) and actionlint (correctness) over the workflows |
| `style` | push, pull request | Python: `ruff check` with `ruff.toml`; C++: `git clang-format` over the C++ lines the change touches, against `.clang-format` (KDE's style); shell: ShellCheck at severity warning (`tools/checks/shellcheck.sh`). See "Coding style" |
| `sanitizers` | changes to the compiled parts, weekly | the seven compiled parts built with AddressSanitizer and UndefinedBehaviorSanitizer and their tests run, the random tests among them (a fixed seed on pull requests, a new seed and more runs weekly), so that a memory error, a leak or undefined behaviour fails the job (`tools/sanitizers/run.sh`). See "Dynamic analysis" |
| `codeql` | push, pull request, weekly | CodeQL over the workflows, the C++ parts (without building), the shell's JavaScript and the Python tools; results in the Security tab |
| `plasma-watch` | daily 06:25 UTC, by hand | Fedora 44's versions (stable updates and updates-testing) of the packages the login check watches, against `packaging/tested-versions.txt`; opens or updates one issue labelled `plasma-update` when Fedora has a newer one. Its `arch-repo` job checks that the full profile's Arch repository is still watched (`tools/checks/arch-repo-alive.sh`, tested by `tools/checks/tests/arch-repo-alive-test.sh` with a fake `gh`): archledger/plasma-fusion-full-arch's `watch.yml` must be `active` with a successful run on `main` in the last 6 hours, or paused by a maintainer (`disabled_manually`, no alarm); otherwise it opens or updates one issue labelled `arch-repo`, and closes it once the watch runs again or is paused |
| `scorecard` | push to `main`, weekly, branch-protection changes | OpenSSF Scorecard: findings in the Security tab, published score for the README badge |
| `labeler` | pull requests | labels by the parts a pull request changes (`.github/labeler.yml`: icons, shell, kwin, settings, theme, boot, system, packaging, design, docs, ci) |
| `cflite-pr` | pull requests that change a fuzzed tool, `fuzz/` or `.clusterfuzzlite/` | ClusterFuzzLite: the fuzzers (below) for 5 minutes in all against the change; a crash fails the check |
| `cflite-batch` | Sundays 02:40 UTC and by hand; pruning Sundays 04:40 UTC | ClusterFuzzLite: the fuzzers for 30 minutes in all on `main`, building up the corpus the pull request runs start from; the 04:40 run prunes that corpus |

Every action is pinned to a commit hash with its version in a comment (the ClusterFuzzLite actions
still run container images by a moving tag: "Fuzzing", below); every job starts with a
read-only token and widens only what it needs (`issues: write` for the watcher's issues,
`pull-requests: write` for the labeler, `security-events`/`id-token` for Scorecard, `actions: read`
for the watcher's read of the Arch repository's watch and for ClusterFuzzLite's corpus
artifacts). The labeler
uses `pull_request_target` to label pull requests from forks; it checks nothing out and runs no
code from the pull request (zizmor's warning about the trigger is suppressed there, with that
reason).

## Fuzzing (`fuzz/`, `.clusterfuzzlite/`)

Set up 2026-10-02. The fuzzers run the runtime Python code that parses files other programs write,
on arbitrary input, and check properties beyond "no exception". Each is an atheris fuzzer that
loads its tool from the file that is installed (`fuzz/load_tool.py`: the tools have no `.py`
suffix, so `importlib`'s `SourceFileLoader`, with atheris' coverage instrumentation on the tool's
functions) and calls the pure functions the tool's readers use:

| Fuzzer | Tool | Input | Checked |
|---|---|---|---|
| `app_icons_fuzzer` | `packages/appicons/plasma-fusion-app-icons` | a desktop file's path below an applications directory (first line) and its bytes, which also stand for plasmafusionrc | keys and values stripped; a key seen twice keeps its first value; an icon only for a visible application; `app_tile_name` has no `-`; a name the tool builds fits in a file name; the mode is `familiar` or `designs` |
| `previous_theme_fuzzer` | `tools/device/previous-theme.py` | four files separated by NUL bytes: the user's KConfig files, kdedefaults, the previous Global Theme's `contents/defaults` and `metadata.json` | parsed values stripped text; a later value of a key wins; the package's defaults files, with the theme's name in their comment, read back as exactly the values the generator chose |
| `keyboard_keys_fuzzer` | `packages/keyboard/plasma-fusion-keyboard-keys` | plasma-keyboard's `symbols.qml` | either the reason the page was left alone, or Esc, Tab and the four arrows each added once, the trademark key removed once, the semicolon kept, two more long-press lists; no input slower than libFuzzer's timeout (exponential backtracking; a quadratic pattern needs longer inputs, which `packages/keyboard/tests/patch_test.py` times) |
| `portal_login_fuzzer` | `packages/portal-login/plasma-fusion-portal-login` | captive-portal URLs, RFC 8908 CAPPORT JSON payloads, HTML meta/JS/base redirects, and gzip-encoded HTTP responses | `validate_url` enforces `http`/`https`, rejects credentials, control chars, bracketed non-IPv6 hosts, loopback/unspecified/numeric-shorthand IPs, and HSTS probe hosts; `parse_capport_response`, HTML/JS extractors, and `decode_gzip_bounded` enforce size caps without unhandled exceptions or unsafe redirect targets |

The functions that read the files around those parsers are left to the unit tests: the icon
fuzzer decodes the bytes and derives the desktop id itself, so `mode()` and `designed_names()`
reading bytes that are not UTF-8, and `wanted()` leaving out a name too long for a file, are checked
by `packages/appicons/tests/parse_test.py` only.

Each has hand-written seeds in `fuzz/corpus/<fuzzer>/` (the cases fixed when the fuzzing was set
up among them) and a libFuzzer dictionary `fuzz/<fuzzer>.dict`. ClusterFuzzLite unpacks the seeds
only into a stored corpus of five files or fewer (the first run, or a corpus pruned to that few),
so a seed added later may never run there: a fixed input's regression check is its unit test, the
seeds serve local runs and an empty start. Setting it up found, and fixed
with tests: plasmafusionrc or `designed-apps.txt` with a byte that is not UTF-8 stopped the
familiar icon tool; a desktop id below Wine's nested start menu longer than a file name stopped
its refresh; a previous Global Theme whose `metadata.json` was not an object stopped "My previous
desktop", and a name with line breaks added lines to its defaults (on the old code the fuzzer
finds the first from an empty corpus within seconds). Local runs of 150 s each on the fixed code
(laptop, atheris 3.1.0, Python 3.14) found nothing further: 1.2 million inputs for the icons, 363
thousand for "My previous desktop", 15 million for the keyboard. The ClusterFuzzLite builds run
slower (Python 3.11 with the sanitizer's runtime preloaded; 30 s from the seeds on the laptop:
about 5 300, 1 500 and 30 000 inputs a second).

ClusterFuzzLite (`.clusterfuzzlite/`): `project.yaml` (`language: python`), a `Dockerfile` on
OSS-Fuzz's `base-builder-python` pinned by digest, and `build.sh`, which makes each
`fuzz/*_fuzzer.py` a PyInstaller package (`compile_python_fuzzer`) that ships the tool named in the
fuzzer's `TOOL` line as data at the same path (found below `sys._MEIPASS`), with the modules the
tool imports passed as hidden imports, next to the seed corpus and the dictionary. The workflows
use UndefinedBehaviorSanitizer: OSS-Fuzz builds Python fuzzers only with address or undefined, and
with an interpreter built with neither, AddressSanitizer finds nothing more in pure Python and ran
a fifth to two thirds as many inputs (about 1 100, 380 and 22 000 a second). The corpus lives
in the workflow artifacts (`cifuzz-corpus-<fuzzer>`, no storage repository): each batch run adds
every new input to it, so two hours after the weekly batch run `cflite-batch` runs again in prune
mode (ClusterFuzzLite asks for pruning where batch fuzzing runs), and libFuzzer's merge keeps the
inputs that add coverage (the local runs' corpora: 652 files to 47, 742 to 98, 463 to 4). It is
a run of its own because one run cannot store two artifacts of the same name. There is no coverage
job.

What the fuzzing trusts, and why its jobs keep `contents: read` and `actions: read` and no secrets
(no storage-repository token, no `security-events: write`, no SARIF upload):

- The actions are pinned to the v1 commit, but that commit runs
  `gcr.io/oss-fuzz-base/clusterfuzzlite-build-fuzzers:v1` and `clusterfuzzlite-run-fuzzers:v1`,
  images Google rebuilds often (both twice on 2026-10-02 alone). Pinning them would mean
  `uses: docker://…@sha256:…` with the inputs passed as environment variables, which Dependabot
  does not update; left as it is.
- ClusterFuzzLite clones the repository with the job's token in the remote's address and builds the
  image from that clone, `.git/config` included, so a pull request's own `build.sh` and fuzzers can
  read the token.
- Each run takes a fuzzer's corpus from the first unexpired artifact of that name GitHub lists for
  the whole repository, whichever run stored it, a fork pull request's included (first-time
  contributors' runs wait for approval, returning ones do not), and unpacks it without a path
  filter. The corpus is untrusted input.

Run a fuzzer locally (scratch on disk under `build/`; new inputs go to the first directory, never
the seed directory):

    python3 -m venv build/fuzzing/venv && build/fuzzing/venv/bin/pip install atheris
    mkdir -p build/fuzzing/corpus/app_icons_fuzzer
    build/fuzzing/venv/bin/python fuzz/app_icons_fuzzer.py -max_total_time=120 \
      -dict=fuzz/app_icons_fuzzer.dict -artifact_prefix=build/fuzzing/ \
      build/fuzzing/corpus/app_icons_fuzzer fuzz/corpus/app_icons_fuzzer
    build/fuzzing/venv/bin/python fuzz/app_icons_fuzzer.py build/fuzzing/crash-...   # replay one input

The ClusterFuzzLite build, as the workflows run it (from a clean export of the tree: `COPY .`
takes `build/` along otherwise), then OSS-Fuzz's checks of the result and one fuzzer:

    podman build -f .clusterfuzzlite/Dockerfile -t plasma-fusion-cflite .
    mkdir -p build/fuzzing/out
    podman run --rm -e FUZZING_LANGUAGE=python -e SANITIZER=undefined -e FUZZING_ENGINE=libfuzzer \
      -e ARCHITECTURE=x86_64 -v "$PWD/build/fuzzing/out:/out:Z" plasma-fusion-cflite compile
    podman run --rm -e FUZZING_LANGUAGE=python -e SANITIZER=undefined -e FUZZING_ENGINE=libfuzzer \
      -e ARCHITECTURE=x86_64 -v "$PWD/build/fuzzing/out:/out:Z" gcr.io/oss-fuzz-base/base-runner test_all.py
    podman run --rm ... gcr.io/oss-fuzz-base/base-runner run_fuzzer app_icons_fuzzer -max_total_time=60

Done on 2026-10-02 with the pinned builder and base-runner `sha256:5a37678b9610…`, with address and
with undefined: the three packages build (about 30 MB each), pass `test_all.py` and run from their
seed corpora; with a property broken on purpose the undefined build stops at the first failing
input ("Uncaught Python exception", exit code 77).

The base image's digest is not updated by Dependabot (it watches the actions only); to move it:
`skopeo inspect --format '{{.Digest}}' docker://gcr.io/oss-fuzz-base/base-builder-python:latest`.

## KWin backport lane (`kwin-backport`)

Set up 2026-10-26. The optional KWin backport (`packaging/patches/kwin`, never published) is
tested together with its consumer, the placement memory, which records a window's frame only once
KWin's request has settled (docs/parts/kwin.md). The lane runs nightly and on changes to the
backport, the placement memory or their test tools, against Fedora 44's newest KWin (stable
updates). Its first job fails when that is not 6.7.5, 6.8.2, 6.8.3 or 6.8.4: the backport then
needs a reviewed update (README; 6.8.3 and 6.8.4 take the 6.8.2 patches as they are). It also fails,
with the reason, while that build's source package is on none of the mirrors it reads. A stable update reaches
Fedora's source repositories on some mirrors hours after the binary ones, and dnf5's `download
--srpm` then exits 0 without a file (#203: on 2026-11-16 one fresh container in eight still met
such a mirror twelve hours after the 6.8.3 push). Every job that builds fetches it with
`packaging/patches/fetch-source.sh`, which judges the download by the file, tries four times
with fresh metadata (which lets the mirror list pick another mirror), and otherwise stops the job
with status 3; the next nightly takes the build.

- **native** (`packaging/patches/kwin/native-tests.sh [--stock] OUT_DIR VERSION-RELEASE`):
  Fedora's source package, prepared as `build.sh` prepares it (`rpmbuild -bp`), once with the patch
  and once without (`--stock`), in two parallel jobs. Each is configured with Fedora's `%cmake_kf6`
  (its flags: `-O2`, LTO, `_FORTIFY_SOURCE=3`, `_GLIBCXX_ASSERTIONS`) plus `BUILD_TESTING=ON`.
  Both run testTiles (with the backported tests), testXdgShellWindow, testQuickTiling,
  testMoveResize, testInternalWindow, testMaximized, testPlacement and testX11Window, each under its
  own `dbus-run-session`. On the backport a failing suite runs again, up to three attempts, as in
  KWin's own CI (`ctest --repeat until-pass:3` in its `.kde-ci.yml`). The stock build runs every
  suite ten times, so that a test which fails there now and then shows it; the suites take about
  15 s a round. Every attempt keeps its log. Fedora's
  spec builds without tests, so this is where the backported tests run against Fedora's current
  libraries. It is a release build, so `Q_ASSERT` is off; the Debug runs of the backport's review
  had it on.
- **native-compare** (`tools/tests/kwin-backport/native_compare.py`): upstream tests can fail in
  this configuration without the backport. On 2026-10-26 (ThinkPad, 20 alternating runs of each
  build), testX11Window's `testStackTopIfFromApplication` failed in 15 runs of either build and
  `testStackAboveFromApplication` in 6 of either; 4 backport runs and 3 stock runs passed the whole
  suite. Both passed in the Debug runs. So a failure counts only when the backport adds it:
  - a test function that fails in every backport attempt and in none of the ten stock runs;
  - a backported test (one the stock build does not have) that fails in any attempt;
  - a function the stock build ran that no backport attempt reached (also when both crash);
  - a suite that crashes in every attempt on the backport only.

  Failures that also happen on stock, and functions that failed in only some attempts, are listed
  in the job summary as passed.

  The two stacking tests fail on a race in KWin itself (#188). KWin gives an X11 window that sets no
  user time the X server's time at its creation (`_KDE_NET_WM_USER_CREATION_TIME`, in
  milliseconds; `events.cpp`), and grants an application's raise request in full when the request
  is not older than the active window's user time (`Workspace::allowFullClientRaising`:
  `time >= user_time`). When a test creates its windows within one millisecond, the two times are
  equal and the window goes above the other application's window too, which the test does not
  expect: the faster the runner, the more often (KWin 6.7.5 and 6.8.2; the tests are unchanged in
  KWin's master). The two builds run on different runners, so one can land on a fast runner and
  fail in all three attempts while the other passes all ten: in runs 43570629043, 43661256399 and
  43665657830 the backport did, and in 43590522888 stock failed once. The comparison reads KWin's
  own record of each decision (kwin_core: `Raising, compared: TIME : USER_TIME : true|false`) and
  of each window's user time (`User timestamp, final: ... : TIME`). A failed row (`FAIL!`) of one
  of the two stacking tests is the race when its last raise decision before the failure was
  granted on equal times, and that time is a real one (not 0 or 2^32 - 1, which windows without a
  creation time would share on every runner) that KWin gave at least two of the row's windows. An
  attempt in which every failed row of a function is the race does not count against the function,
  and a function that failed only on the race passes, listed with that reason. A stock attempt that
  failed a function only on the race does not count as a failure on stock either, so it cannot
  excuse a backport failure. A tied raise in any other test, a raise granted to a newer request, a
  refused one, a fatal row and backported tests get no such allowance. In those six runs all 13
  granted raises were ties on two windows' creation time, and they were exactly the 13 failed rows.
  Every attempt must first record successful compositor initialization. Missing initialization
  evidence or a failed startup is a setup failure on either side, never a tolerated baseline
  failure. The native entry point enables the corresponding debug log category.
- **sessions**: `build.sh` as the README gives it, then `tools/tests/kwin-backport/run.sh`. It
  uses two images: the stock test image (tools/container/test, built with Fedora's current Qt) and
  the same image with the rebuilt packages, installed by the README's command
  (`tools/container/test/backport.Containerfile`, which also runs `rpm -V`). Each image runs
  `scenario-placement-pending.sh` (bug 527821's order: on the backport the memory must keep the
  floating place; on stock that check is informational) and `scenario-placement.sh`, the latter
  with Xwayland (`PFV_XWAYLAND=1`) so that its X11 step runs. A run passes
  when its session ran to the end, every check passed, no log names a crash, `kwin.log` has no
  error from the script, the session saw its lane's KWin (the property and the package), and no core
  dump reached the runner's journal (`tools/tests/kwin-backport/verdict.py`).
  The default stock-image name follows the KWin version in `--rpms`; `--image` still selects an
  explicit image. `python3 tools/tests/kwin-backport/run_test.py` checks both paths, and the
  software render device a KWin 6.8 session gets without a GPU (below), without building or
  starting a container or a session.
- No GPU: `PFV_DRI=0` retains the QPainter path for KWin 6.7.5. KWin 6.8 instead needs a usable
  software render device: the backport driver also sets `PFV_SOFTWARE_DEVICE=1` for `/dev/udmabuf`.
  The device must open inside the actual container/test-user context, and the 6.8 session verdict
  requires successful OpenGL initialization. These sessions take no screenshots (`PFV_NO_SHOTS`);
  the two scenarios use screenshots only for review. On the ThinkPad without its render node, both
  scenarios gave the same results as with it on 2026-10-26: the pending scenario 12 of 12 on the
  backport and 11 of 11 with the INFO line on stock, the placement scenario 25 of 25 on both.
- Not covered: GPU rendering, and the Memcheck run of
  `testRequestedGeometryAfterMappingDestroysWindow` (README, "Checks"). X11 is covered only by the
  placement scenario's maximize step (an Xwayland KWrite; the lane sets `PFV_XWAYLAND=1`) and by
  testX11Window's notification order; the other scenario windows are Wayland clients.
- The rebuilt packages stay on the runner: the artifacts hold logs, the prepared spec, `SHA256SUMS`
  and the session results only. Publishing patched packages is the owner's decision.

## Repository settings

- Secret scanning and push protection: on.
- Dependabot alerts and security updates: on. Version updates for the workflows' actions:
  `.github/dependabot.yml` (weekly, a release proposed after 7 days, CodeQL's actions grouped).
- Code scanning: the `codeql` workflow (Actions, C/C++, JavaScript, Python; GitHub's default setup
  is off, because a workflow pins and audits the action like the others and Scorecard sees it), plus
  Scorecard's results.
- Private vulnerability reporting: on; `SECURITY.md` says how to report.
- Ruleset `main`: the branch cannot be deleted or force-pushed; changes come through pull requests
  on a branch up to date with `main`, with review threads resolved and the checks
  `DCO and attribution`, `REUSE compliance` and `plasma-fusion RPM (Fedora 44)` passing. No
  approval is required (since 2026-10-03): the project has one maintainer, who cannot approve their
  own pull requests, so a required approval only meant an admin bypass on every merge.
  `.github/CODEOWNERS` stays, so a second maintainer would be asked to review and one approval
  could be required again. Repository admins bypass the ruleset: the maintainer can push to `main`
  directly, and a deliberate history fix stays possible (as on 2026-10-02). Dependabot and outside
  contributions go through pull requests that the maintainer reviews before merging.
- Not required (yet): the `style` jobs (`Python style (ruff)`, `C++ style (clang-format, changed
  lines)`, `Shell (ShellCheck)`) report on every pull request, but a failure does not block the
  merge until they are added to the ruleset's required checks. They can be added as they are,
  because they run on every pull request. The `compiled` and `sanitizers` jobs must not be made
  required while their workflows have `paths` filters: a required check whose workflow did not run
  stays "Expected — Waiting for status to be reported", and every pull request that does not change
  a compiled part could not be merged.
- Discussions: on (questions and ideas; issues stay for defects).
- Social preview: the dark desktop board (`design/previews/Main.webp` scaled to 1024x640 and
  centred on 1280x640, each side filled with the board's edge colour row by row).
- OpenSSF Best Practices badge: passing, project 15168 (https://www.bestpractices.dev/projects/15168,
  registered 2026-10-02). Tagged releases (`v0.2.0` through `v0.12.0`, semantic versions, signed
  tags, `SHA256SUMS.asc`, and release notes) are active; dynamic analysis runs via ClusterFuzzLite
  ("Fuzzing", above) and `sanitizers.yml`.

## Coding style

The checks use tools that Fedora 44 packages (`ruff`, `git-clang-format`, `ShellCheck`) and run in
the `style` workflow on every pull request and push to `main`. They cover Python, C++ and shell.
QML, the language with the most files (232 tracked `.qml` files, against 149 `.sh`, 105 `.py` and
36 `.cpp`/`.h` when the shell check was added, 2026-10-02), has no style check yet: see **QML**
below.

**Python** follows the rules in `ruff.toml`, which are the rules the code already followed when the
check was added (2026-10-02): pyflakes (`F`) and pycodestyle's errors `E4`, `E7` and `E9` (the codes
the code's `# noqa` comments name), and lines of at most 160 characters, as in the C++ style.

- Not checked, because the code uses these forms on purpose: several modules on one import line
  (`E401`), several statements on one line (`E701`, `E702`), a lambda assigned to a name (`E731`), the
  names `l`, `I` and `O` (`E741`).
- Per file: the app tile batches (`generators/icons/apptiles/b_*.py`) import their drawing kit with
  `*` (`F405`) and keep SVG path data on one line per shape (`E501`), as do
  `generators/icons/art_files.py` and the contrast table of `packages/color-schemes/check_contrast.py`.
- The whole tree is checked since 2026-10-02. Until then the paths with open work on other
  branches were left out (`packages/appicons/`, `packages/kwin/`, `packages/navigation-cpp/`,
  `packages/power/`, `packages/powerfx/`, `tools/device/`, `tools/system/`); once that work was
  merged they gave three findings, fixed: two unused imports in
  `packages/kwin/tests/offscreen/keytest.py` and a 192-character line in
  `tools/device/fieldlog/tests/fieldlog_test.py`. The field log's script
  (`tools/device/fieldlog/plasma-fusion-fieldlog`, no suffix) is in `extend-include`.
- Run it: `ruff check` in the top directory; `ruff check --fix` removes unused imports.

**C++** follows KDE's clang-format style: `.clang-format` is `kde-modules/clang-format.cmake` of
extra-cmake-modules 6.30, unchanged (MIT licence). The decoration matches it in full; the settings
module (79 places: one-line enums, line wrapping, the placement of raw-string scripts) and the
navigation effect (6 places: include order, line wrapping, a trailing space) do not yet. So that
these files are not reformatted while other branches change them, the `style` job checks only the
lines a change touches: `git clang-format --diff` against the pull request's base commit (for a
push to `main`, the previous tip), for `.c`, `.cc`, `.cpp`, `.cxx`, `.h`, `.hh`, `.hpp` and `.hxx`
files only (the style file also has rules for JSON, which the JSON files do not follow). A
reformatting of the two parts in one commit can follow once their open work is merged.

- Run it before committing: `git clang-format --diff main` shows what would change in the lines the
  branch touches; `git clang-format main` changes them in the working tree.
- Checked on 2026-10-02 with clang-format 22.1.8: no finding for this branch against `main`, none
  for `wip/split-pair` merged onto it (its navigation changes follow the style), a finding for a
  badly formatted line added to the decoration or to the settings module (only that line is
  reported), and no check of a changed JSON file.

**Shell** scripts pass ShellCheck at severity `warning` (errors and warnings; the `info` and
`style` notes are not enforced): `tools/checks/shellcheck.sh` checks every tracked `*.sh` file and
every file without a suffix that starts with a `sh` or `bash` `#!` line, following sourced files
(`-x`). A file that is only sourced names its shell with `# shellcheck shell=bash`; a warning that
does not apply is disabled on its line or for the file with `# shellcheck disable=SCxxxx` and the
reason in a comment. Layout (indentation, `set -euo pipefail` in scripts that run on their own)
follows the surrounding scripts; no formatter is enforced.

- The whole tree is checked since 2026-10-02 (156 scripts). The paths with open work on other
  branches were left out until that work was merged; they then gave 9 findings, fixed: 7 sourced
  test scenarios without a shell directive and 2 unused variables, all in
  `packages/kwin/tests/vsession/`.
- Run it: `tools/checks/shellcheck.sh` in the top directory (`--list` prints the scripts).
- Checked on 2026-10-02 with ShellCheck 0.11.0 when the check was added: 115 scripts, and 117
  with `main` at `569de20` merged in, no finding.

**QML** has no enforced style yet. The QML follows the surrounding code (4-space indentation, no
tabs: on 2026-10-02, 306 of the 34136 indented lines of the tracked QML were not on a 4-space step,
most of them continuation lines). Before the parts, `tools/build.sh` runs the project's own QML
checks over `packages/`: `tools/checks/motion-lint.sh` (durations from the Motion tokens),
`tools/checks/a11y-lint.py` (a name for every control), `tools/checks/id-scope-lint.py` (no id used
outside the component that declares it) and `tools/checks/qml-compile.sh` (every QML and JavaScript
source file compiles with the machine's Qt), which are rules for motion, accessibility, name lookup
and loading, not a style guide; then, over what the packages install (shell and Python too),
`tools/checks/config-notify-lint.py` (no setting written with `kwriteconfig6 --notify`, whose change
notification can be lost; [`config-write.md`](config-write.md)), and with `--tests` over the test
code, where such a write makes a test fail at random on a busy machine and the deliberate
comparisons with the old writer are listed in `tools/checks/config-notify-allow.txt`
([`testing.md`](testing.md), "The test code's settings writes"). Qt's formatter
`qmlformat` (6.11.2) would change 138 of the 204 QML files outside the paths then excluded
(2026-10-02), so enforcing it needs one reformatting commit first.

**Documentation** is checked on every pull request and push to `main` by the merge-blocking
`plasma-fusion RPM (Fedora 44)` job in `.github/workflows/build.yml` via
`python3 tools/checks/docs-lint.py --check-readme-width` (Python 3 standard library only; exit `0`
clean, `1` on findings, `2` on usage errors):

- `private-leak`: rejects private host paths, internal hostnames, and internal session scaffolding
  across tracked Markdown files and scripts (including extensionless shebang scripts).
- `board-missing`: requires every `design/boards/<Name>.dc.html` board to be referenced in
  `design/README.md`.
- `broken-link`: validates relative Markdown links (including both targets of linked badges,
  and reference-style `[id]: ...`) and HTML `href`, `src` and `srcset` paths across tracked
  Markdown files. It rejects links that escape the
  repository root or point to missing targets.
- `unlabelled-package`: requires every top-level directory under `packages/` to match a glob in
  `.github/labeler.yml`.
- `code-width`: limits fenced code-block lines in `docs/user/*.md` and (with `--check-readme-width`,
  enabled in CI) `README.md` to at most 80 characters.
- `qml-exec-count`: verifies that the `plasma5support` `executable` QML caller count reported in
  `docs/security/AUDIT-GUIDE.md` and `docs/SECURITY-ASSURANCE.md` matches the actual number of
  production `.qml` files under `packages/` (excluding `tests/`) referencing that data engine.

Run it locally with `python3 tools/checks/docs-lint.py --check-readme-width` (`--root DIR` checks
an alternate tree). Its fixture and installed-handbook self-test suite lives in
`tools/checks/tests/docs-lint-test.sh` and runs as part of `tools/checks/tests/run.sh`.
The test stages the handbook and checks every installed Markdown file, including the
top-level README. It also checks local pictures and guides, versioned source links
and preservation of the README's fenced examples.

## Dynamic analysis

The `sanitizers` workflow runs `tools/sanitizers/run.sh` for each compiled part on pull requests
and pushes that change one, and every Wednesday. The script:

- builds the part with `CXXFLAGS="-fsanitize=address,undefined -fno-omit-frame-pointer -g -O1"`
  and `LDFLAGS=-fsanitize=address,undefined` (AddressSanitizer with LeakSanitizer, and
  UndefinedBehaviorSanitizer);
- checks with `readelf` that every plugin and program it built links the sanitizer runtime, so a
  build that dropped the flags fails instead of passing untested. `tools/sanitizers/instrumented.sh`
  collects `readelf`'s output before it searches it: a `grep -q` on the pipe stopped at the first
  match and, with a dynamic section longer than one write (the notification applet's plugin has
  36 entries), closed it while `readelf` was still writing, and `pipefail` then reported a built
  plugin as not built. `tools/tests/sanitizers/instrumented-unit.sh`, which the `build` workflow
  runs, is its unit test;
- checks that the part's tests are all registered (`tools/tests/ctest-required.sh`, which the
  `compiled` workflow runs too): CMake leaves a test out when `dbus-run-session` or the colour
  schemes are missing, and ctest would then pass with ECM's appstream test alone;
- runs the part's tests (ctest) with `ASAN_OPTIONS=halt_on_error=1:abort_on_error=1:detect_leaks=1:detect_stack_use_after_return=1:check_initialization_order=1:strict_init_order=1`
  and `UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1`: the first error of either sanitizer, or a
  leak at exit, fails the test. LeakSanitizer suppressions go in `tools/sanitizers/lsan.supp` (one:
  Mesa's Vulkan driver below FFmpeg's hardware probe, which Qt Multimedia runs for Quick Look's
  media viewer; seen on GitHub's runner only, the file says why).

The tests (also run by the `compiled` workflow, without sanitizers):

| Part | Test | What it runs |
|---|---|---|
| decoration | `pfdeco-preview-dark`, `pfdeco-preview-light` | `tests/pfdeco-preview` through `tests/run-checks.sh`: the built plugin with a mock KDecoration3 bridge, 134 checks per colour scheme (window states, hover and press, the snap-layouts trigger against a fake kglobalaccel, tablet-mode title bars against a fake KWin, short screens, the 200 % shadow) |
| decoration | `pfdeco-fuzz` | `tests/pfdeco-preview --fuzz` through `tests/run-checks.sh`: 200 random scenes. Each writes random values (valid, odd or none) for the configuration keys the decoration reads, picks random button lists, title font size, layout direction, tablet mode, window state and size, tile and screen, creates the decoration, applies up to 24 random input events and changes (hover, press, release, double click, wheel, resize, maximize, shade, palette, scale, configuration, buttons, font, tablet mode, screen), paints it and destroys it; checks that the borders stay finite and not negative |
| settings module | `kcmctl-load` | `tests/kcmctl` through `tests/run-kcmctl.sh`: the built module loaded as System Settings loads it, in a scratch HOME; every property read (53), the defaults applied in memory, every property read again; nothing is saved; and kcmctl ends at the end of its input with errno left at EINTR (`interrupted`): it read stdin through stdio, where Qt 6.11 retries `fgetc` while errno is EINTR and `fgetc` at the end of input leaves errno alone, so after the asynchronous video fit it spun there and `kcmctl-fitvideo` timed out in this job; it reads the descriptor now |
| settings module | `kcmctl-power` | `tests/run-power-tier.sh`: the module and the power service (`packages/powerfx`) with a stand-in plasmashell and KWin (`packages/powerfx/tests/mock-session.py` and `fake-shell.js`): at critical, the Glass level and magnification chosen on the page are stored for the service and leave the held widgets alone, and are what the widgets and blur get when the battery recovers. Needs node and python3-gobject (registered only with both) |
| settings module | `kcmctl-reset` | `tests/run-reset-layout.sh`: "Reset Fusion layout" against the same stand-in plasmashell, whose `loadLookAndFeelDefaultLayout` puts a prepared layout in place; with no kglobalaccel on the bus every key the module tries is reported, which shows that quick settings gets Meta+A and the pen menu a key only when the old one had it; a top bar that hid hides again after the reset (the stand-in shell's panels now have a hiding) |
| settings module | `kcmctl-settingsfile` | `tests/run-settings-file.sh`: "Export my settings…" and "Import settings…" against the same stand-in plasmashell, with stand-ins for the Global Theme's `export-layout.js` and `import-layout.js`: the export holds the applied settings and the layout the script printed; an import into a fresh HOME applies the settings, hands the file's layout to the script in its two steps (a U+2028 in it escaped: the stand-in shell refuses it unescaped, as QJSEngine does) tries the keys the file gives, widget by widget (two of one type too, and none where the file has none), and puts back a decoration other than Plasma Fusion's; twelve bad files (incomplete panels among them) change nothing, a failed add step says how to get panels back, the import finishes when the page is left or System Settings closes during it, the removed widgets' keys are released (the stand-in also answers as kglobalaccel), the file's dock and top-bar choices are kept on a desktop without panels, an export larger than an import takes is not written, a FIFO, `/dev/zero` or a file over 8 MiB is refused without being read through, a file holding settings `export-layout.js` leaves out is refused, and with "Top bar on every screen" off the file's bar of a second screen stays. Needs node and python3-gobject (registered only with both) |
| settings module | `kcmctl-gestures` | `tests/run-gestures.sh`: the touchpad gestures and "Keep desktops in one row" against the same stand-in KWin (`mock-session.py --kwin-config`: its reconfigure, its desktops' rows and `createDesktop` with `countChanged`): the defaults and the page's Defaults, kwinrc's names read, each of the nine actions written with the name the snap script's `Gestures.js` gives it, only a changed key, KWin reconfigured, values out of range refused, the notes on KWin's own gestures for one, two and four desktops in one or two rows (a change not applied yet counted, a desktop added while the page is open seen), one row on and off with the rows the user had given back. Needs node and python3-gobject (registered only with both) |
| settings module | `kcmctl-fuzz` | `tests/fuzz-kcmctl.sh`: 25 random rounds. Each writes `kdeglobals`, `kwinrc` (the touchpad gestures' names and the desktops' number and rows among its keys), `plasmafusionrc` and `baloofilerc` with valid, odd and broken values (or leaves a key, a group or a file out) and a settings file with valid, odd and wrongly typed values (or cut short, or none), then drives the module through kcmctl with random commands (set with valid and invalid values, get, dump, load, save, defaults, the module's actions, importing that file every other round and exporting); checks that kcmctl exits normally and that every integer property stays in its range. The programs the module starts are stand-ins that exit with a random status, and kcmctl runs with only them on `PATH` |
| settings module | `kcmctl-meters` | `tests/meters-switch.sh`: the system meters switch against `tests/fakeshell` (a stand-in Plasma shell on the private bus that answers `evaluateScript` from a QJSEngine model of desktop scripting); six layouts: meters placed by hand stay, new ones listed late are placed before quick settings (also on two bars whose new meters are listed at different times), an error without quick settings and when the widget cannot be made, Apply returns within a second while the shell is slow, off removes every one |
| settings module | `kcmctl-panels` | `tests/shell-panels.sh`: the module's panel changes against the same stand-in shell; a top bar on a missing screen, whose opacity the model (like plasmashell 6.8) crashes on: the state is read and the top bars' look applied without touching it; a shell answering 7 s late: the state is read, the system meters and "Top bar on every screen" are applied without an error, and the page's event loop runs while it waits; the dock's size and grouping: every dock panel on a screen gets the size's plate (the headroom frame's 16 px kept), an unplugged screen's keeps its height, tablet posture's height is kept and the one given back changed; the dock's position: every dock panel moves (an unplugged screen's too), in tablet posture the side given back changes; the top bar's hiding: every top bar on a screen hides (an unplugged screen's is left alone, the dock keeps its hiding), in tablet posture the hiding given back changes |
| settings module | `kcmctl-fitvideo` | `tests/fit-video.sh`: "Fit a video to this screen" against the same stand-in shell (now with a desktop) and a stand-in `plasma-fusion` on PATH: a fitted path with a single quote and one built to add a desktop-script statement are each set as the video exactly, the statement never running; a 2 s fit returns the call at once with the page busy and the event loop turning (kcmctl's heartbeat); leaving the page stops the tool with SIGTERM and sets nothing; a failing tool's message is the page's error |
| notification applet copy | `notifications-plugin` | `tests/plugintest.cpp`: the built plugin loaded; it provides `org.kde.plasma.notifications` under the stock plugin's file name |
| notification applet copy | `notifications-triage-rules` | `tests/triagetest.cpp`: the rules of the banner keyboard triage (`src/global/BannerTriage.js`) through a small QML holder, offscreen: choosing the banner, the window to record, the interaction's transitions, what makes a banner the same notification, the coordinates of the active window, Escape and Enter |
| notification applet copy | `notifications-triage-version` | `tests/versiontest.cpp`: the version rule, versions in and a decision out; the rows are built from the version of the build |
| notification applet copy | `notifications-triage-shortcut` | `tests/shortcuttest.cpp`: `GlobalShortcuts` itself; the focus action exists at the built-from version and at no other, and the stock actions in both cases; it runs only on the private session bus its driver makes |
| notification applet copy | `notifications-plugin-dir-guard` | `tests/guardtest.cmake`: the directory guard of `cmake/PluginDirGuard.cmake`, 53 cases: 38 on a tree of directories and symbolic links, and 15 through the wrapper's own lines, configuring a small project without a compiler and reading the destination of the generated install script; it needs no compiler and no packages |

| widget style | `style-plugin` | `tests/style_plugin_test.cpp`: loads `PlasmaFusion` style plugin via `QStyleFactory`, confirms Breeze proxy resolution and fallback when Breeze is missing |
| widget style | `controls-render` | `tests/controls_render_test.cpp`: renders QWidgets controls and Kirigami `qqc2-desktop-style` controls offscreen and verifies transition/halo geometry and colour tokens |
| widget style | `popup-blur-shadow` | `tests/popup_blur_shadow_test.cpp`: popup container styling (`14 px` radius), `KWindowShadow` and live Glass config updates |
| navigation effect | `navigation-capability` | `tests/capabilities_test.cpp`: checks the KWin capability/version gating logic under ASan/UBSan; `packages/navigation-cpp/tests/` also holds offline Python suites (`test_first_frame.py`, `test_runtime.py`, `test_scenario_outputs.py`) and private-session scenarios |

The tests run offscreen, on a private D-Bus session without service activation
(`tests/session-bus.conf` of each part) and without display variables, in a scratch configuration
(and for the settings module a scratch HOME), so they reach no desktop session.

**Random tests.** `pfdeco-fuzz` and `kcmctl-fuzz` are generation-based random tests (fuzzing
without coverage feedback): a seeded generator (Qt's `QRandomGenerator` in the preview, bash's
`RANDOM` in the script) makes the inputs, so a seed repeats its run. `PF_FUZZ_SEED` (default 1) and
`PF_FUZZ_COUNT` (scenes or rounds) in the environment of ctest change them. Pull requests and pushes
run the default seed; the weekly and manual runs of the `sanitizers` workflow take a new seed and run
1000 scenes and 100 rounds. A failure prints its seed and scene or round; to repeat it:
`PF_FUZZ_SEED=<seed> PF_FUZZ_COUNT=<n> ctest --test-dir <build> -R fuzz --output-on-failure`.

**Coverage** of each part's own sources (`src/`) by its tests, with gcov (`--coverage -O0`, Fedora
44, Plasma 6.7.5, 2026-10-02; a header counted once; branches: taken at least once):

| Part | Tests | Lines | Branches |
|---|---|---|---|
| decoration | the preview checks | 1235 of 1370 (90.1 %) | 608 of 825 (73.7 %) |
| decoration | the preview checks and `pfdeco-fuzz` (200 scenes, seed 1) | 1282 of 1370 (93.6 %) | 658 of 825 (79.8 %) |
| settings module | `kcmctl-load` | 315 of 1374 (22.9 %) | 82 of 940 (8.7 %) |
| settings module | `kcmctl-load` and `kcmctl-fuzz` (25 rounds, seed 1) | 632 of 1374 (46.0 %) | 284 of 940 (30.2 %) |
| settings module | `kcmctl-load` and `kcmctl-fuzz` (100 rounds, seed 20261002: the weekly size) | 811 of 1374 (59.0 %) | 401 of 940 (42.7 %) |

What the tests do not reach: in the settings module, `src/kcm.cpp` reaches 588 of 961 lines with
the default run (755 at the weekly size), and `src/shell.cpp` is exercised by `kcmctl-meters`,
`kcmctl-panels`, and `kcmctl-fitvideo` against `tests/fakeshell`. The navigation effect's CTest
covers its capability gating (`navigation-capability`), while its gesture motion and KWin hooks run
in its Python and private-session tests (`packages/navigation-cpp/tests/`).

Run it locally in a Fedora 44 container (the source tree can stay read-only):

```
podman run --rm --security-opt label=disable -v "$PWD:/src:ro" registry.fedoraproject.org/fedora:44 \
  bash -c 'dnf install -y -q dnf-plugins-core rpm-build binutils libasan libubsan dbus-daemon &&
           dnf builddep -y -q /src/packaging/fedora/plasma-fusion.spec &&
           /src/tools/sanitizers/run.sh /src/packages/decoration-cpp /tmp/build'
```

Results on 2026-10-02 (Fedora 44: GCC 16.2.1, Plasma 6.7.5, Qt 6.11.2, KDE Frameworks 6.30): all
three parts build instrumented; all tests pass with no sanitizer report. To make sure the setup
catches errors, a scratch copy of the decoration with planted errors (not committed) was built the
same way: a heap overflow and a use after free in `pfdeco-preview`, a signed integer overflow, a leak,
and a heap overflow in the plugin's `Decoration::init()`. Each one failed its test with the
matching report (UndefinedBehaviorSanitizer for the overflows, AddressSanitizer for the use after
free, LeakSanitizer for the leak).

The random tests, the same day: with the default seed, `pfdeco-fuzz` (200 scenes) and
`kcmctl-fuzz` (25 rounds) pass with no sanitizer report, and so does a run of the weekly size with
seed 20261002 (1000 scenes in 119 s; 100 rounds in 92 s, with 50 saves among their 993 commands).
Two errors planted
where only inputs the fixed tests never use reach them (not committed) were each found by the
random test alone, with an UndefinedBehaviorSanitizer report: a heap overflow in the decoration's
`createButtons()` for an `ExcludeFromCapture` button failed `pfdeco-fuzz` while both preview tests
passed, and a heap overflow in the settings module's `loadConfigState()` for
`[Input] TabletMode=off` failed `kcmctl-fuzz` while `kcmctl-load` passed.

## Warnings, build flags, debug information, repeatability, hardening

Checked on 2026-10-02 in Fedora 44 containers.

- **Warnings.** The CMake builds include KDE's compiler settings (`KDECompilerSettings`): `-Wall
  -Wextra -pedantic -Wcast-align -Wchar-subscripts -Wformat-security -Wpointer-arith -Wundef
  -Wnon-virtual-dtor -Woverloaded-virtual -Wvla -Wdate-time -Wsuggest-override -Wlogical-op
  -Wzero-as-null-pointer-constant -Wmissing-include-dirs`, with `-Werror=return-type
  -Werror=init-self -Werror=undef`. The three parts build with no warning at `RelWithDebInfo` with
  `-Werror`, with the sanitizers at `-O1`, and in their RPM builds; so does `wip/split-pair`'s
  navigation effect (`RelWithDebInfo` with `-Werror`). The `compiled` workflow now fails on any
  warning except deprecations.
- **Standard variables.** The parts are C++ only (`CC` and `CFLAGS` do not apply). CMake takes the
  compiler from `CXX` and starts its compiler and linker flags from `CXXFLAGS` and `LDFLAGS`;
  `KDECompilerSettings` only adds to them. A test build of the decoration with
  `CXX=/usr/bin/x86_64-redhat-linux-g++`, a marker define in `CXXFLAGS` and a marker option in
  `LDFLAGS` used that compiler and the define on all 8 compile lines and the option on the link
  line. The `sanitizers` job relies on this (its flags come only from `CXXFLAGS` and `LDFLAGS`,
  and its `readelf` check fails if they were dropped), and so do the RPM builds: Fedora's `%cmake`
  passes `%optflags` and `%build_ldflags` that way, and all 25 compile lines of the three spec
  builds carry `-fstack-protector-strong`, `-fcf-protection` and `-D_FORTIFY_SOURCE=3`.
- **Debug information.** The builds compile with `-g` (`RelWithDebInfo`, or Fedora's `%optflags`);
  nothing strips at install (`cmake --install`, no `install -s`). rpmbuild moves the debug
  information into `-debuginfo` and `-debugsource` packages (one `.debug` file per plugin, by
  build ID). The `plasma-fusion` package is noarch and has no binaries.
- **Repeatable.** Two `tools/build.sh` stages of `37a4d82`, built in two directories two minutes
  apart: 16226 entries each, identical contents, modes and link targets, and no build directory
  path in any file. The Python changes of the `style` work give the same stage. Two
  `packaging/build-rpm.sh` runs of one commit gave identical source tarballs and package payloads,
  but packages with different build times; `build-rpm.sh` now gives rpm the commit time as build
  time (`use_source_date_epoch_as_buildtime`) and a fixed build host name. Since then two runs in
  the same directory give bit-for-bit identical source and binary RPMs (at `57c8829`: the noarch
  RPM `plasma-fusion-0.1.0-155.git57c8829` had sha256 `7221579a0b38...` and the source RPM
  `5c9f220d3324...` in both runs). Run in two directories, the source RPM's header still differs:
  it keeps the expanded spec, which names rpmbuild's top directory (and the binary RPM's header
  records the source RPM's digest). The noarch RPM's payload is the same either way.
- **Repeatable, compiled parts.** The decoration's plugin at `57c8829`, built twice in one
  directory, was the same file each time (`RelWithDebInfo`: sha256 `c280f4dd...`; Fedora's
  `%optflags`: `a05c4f46...`; the same GNU build ID each time). Fedora 44's rpm takes
  `SOURCE_DATE_EPOCH` from the spec's changelog, but by default does not use it as the build time
  (`use_source_date_epoch_as_buildtime` is 0) and records the build container's host name. The
  container scripts (`packages/kcm-cpp/container-build.sh`,
  `packages/decoration-cpp/tools/container-build.sh`) now set both, and the decoration's source
  tarball has a fixed order, owner and time. Built twice from
  `35fe9e0` in `localhost/plasma-fusion-build:f44-6.7.5`, from two host directories (both mounted
  at `/work`, as `build-rpm.sh` does): every package came out identical, `plasma-fusion-settings`
  1.0.0-6 (binary `860b8c27...`, debuginfo, debugsource, source RPM `e25ff306...`) and
  `plasma-fusion-decoration` 1.0-3 (binary `3b602a36...`, debuginfo, debugsource). The navigation
  effect's scripts are not changed yet (`packages/navigation-cpp/` has open work).
- **Hardening.** The compiled parts' RPMs (built from their spec files) use Fedora 44's hardened
  flags: `-O2 -D_FORTIFY_SOURCE=3 -D_GLIBCXX_ASSERTIONS -fstack-protector-strong
  -fstack-clash-protection -fcf-protection`, linked with `-z relro -z now`. All three plugins have
  full RELRO (`GNU_RELRO`, `BIND_NOW`), a non-executable stack, the IBT and SHSTK property note,
  stack protector and fortified calls. `annocheck` (with the debug files) passes the decoration and
  the settings module; it fails the navigation effect's plugin on its run-path test only: the plugin
  carries `RUNPATH $ORIGIN/../../../../../lib64`, which Qt's `qt_add_qml_module` sets for a plugin
  installed below `<prefix>/qml`. Fedora's QML directory is `/usr/lib64/qt6/qml`, so it points to
  `/usr/lib64/qt6/lib64`, which does not exist. Configuring with `-DQT_NO_QML_PLUGIN_RPATH=ON` (Qt's
  switch for this) leaves it out, as a scratch build showed. Not changed here, because
  `packages/navigation-cpp/` has open work.
- **User services** (`packages/appicons/plasma-fusion-app-icons.service`,
  `packages/powerfx/plasma-fusion-powerfx.service`) run as the user without capabilities, with
  `NoNewPrivileges=yes`, `LockPersonality=yes`, `RestrictRealtime=yes`, `RestrictSUIDSGID=yes`,
  `RestrictNamespaces=yes`, `SystemCallArchitectures=native`, `SystemCallFilter=@system-service`,
  `RestrictAddressFamilies=AF_UNIX`, `UMask=0077`, `MemoryMax=`, `Nice=10` and
  `Slice=background.slice` (verified by `tools/build.d/85-powerfx.sh` and `89-app-icons.sh`). Not
  set yet (would need unprivileged user namespaces or live-session ctypes verification):
  `PrivateNetwork=yes`, `MemoryDenyWriteExecute=yes`, `ProtectSystem=strict` with `ReadWritePaths=`,
  `PrivateTmp=yes`, `ProtectKernelTunables=yes`, `ProtectKernelModules=yes`,
  `ProtectControlGroups=yes`, and `ProtectClock=yes`.

## When something speaks up

- **A Dependabot pull request** follows the usual checks. Keep the bot's single sign-off.
  Review the update and the squash message before merging. GitHub can append a co-author line
  for Dependabot, the maintainer or both when it squashes the PR. Leave those lines at the end
  after the sign-off. Do not add them to the proposed commits.

  On a push to `main`, `tools/checks/commits.sh` accepts each of those two exact lines once
  if GitHub confirms the commit is the merge result of a Dependabot PR into `main`. The
  workflow gives the checker read access to pull requests. If the lookup fails, verify the
  merged PR and rerun the check once GitHub can return the record. Other trailers, attribution
  in the message and missing or duplicate sign-offs still fail. The workflow runs
  `bash tools/checks/tests/commits-test.sh` against temporary Git history before the check.
- **A `plasma-update` issue**: Fedora 44 has a newer Plasma or Qt than Plasma Fusion is tested on.
  Build the compiled parts against the new version (one still in updates-testing: the build image
  with `--build-arg UPDATES_TESTING=1`, and `--build-arg QT=<its version>` as well for a Qt
  update, docs/parts/containers.md), run the depth features (docs/parts/testing.md), fix, then
  raise the lines in `packaging/tested-versions.txt` and lift each machine's hold with an approved
  install. The issue is closed by hand.
  - After a Qt update, the published packages keep the widget style on Breeze, because its check
    needs the exact Qt the style was built against (#284). The first login after the update is in
    safe mode for the version change. `plasma-fusion update` then names the style's Qt mismatch and
    brings the rest back, and later logins show a notice that the session uses Breeze. Since #290
    the notices name the Qt the style was built for and, on Fedora, a Plasma Fusion update built
    for the installed Qt as the way back (Arch: rebuilding `plasma-fusion-style`, which the pacman
    hook also names; docs/parts/gate.md); 0.9.0's notice advises `fusion-config.sh`. A KDE
    Frameworks update needs no rebuild since #300: the style takes the recorded Frameworks
    release or a later one of the same major version (binary compatible by KDE's policy), and
    only Qt must match exactly (docs/parts/style-cpp.md, "Version rule"); 0.9.0 still compares
    both exactly.
  - Rebuild the packages against the new Qt once the update is stable, not before: a build made
    while it is still in updates-testing records the old Qt again.
- **An `arch-repo` issue**: the Arch repository's watch (`watch.yml` in
  archledger/plasma-fusion-full-arch) has had no successful run on `main` for 6 hours, is not
  active without a maintainer's pause, or could not be read from GitHub; the issue's title says
  which. A failed run alone raises nothing while a recent success exists. A workflow GitHub
  disabled (`disabled_inactivity`) is enabled again with
  `gh workflow enable watch.yml -R archledger/plasma-fusion-full-arch`; for failing runs, read
  that repository's own `arch-repo` issues and the run's log. A maintainer pausing the watch
  (`gh workflow disable`, state `disabled_manually`) raises no issue. The issue closes itself at
  the next daily run that finds the watch running or paused ([full-profile.md](../full-profile.md),
  "Arch: the full profile's repository").
- **`Documentation drift, link, packaging-label, and leak guard` fails** (inside `plasma-fusion RPM
  (Fedora 44)`): reproduce locally with `python3 tools/checks/docs-lint.py --check-readme-width`
  (each line names file, line, rule, and detail) and verify the self-tests with
  `bash tools/checks/tests/docs-lint-test.sh`.
- **`QML compiles with the newest Qt (Arch)` fails**: a new Qt release rejects a shipped file that
  the older Qt of the other jobs still accepts. The log names file, line and the compiler's
  message (`tools/checks/qml-compile.sh`); change the code so that both accept it, as for #285.
- **The `compiled` beta job fails**: the next Plasma release breaks a compiled part. Not urgent
  while the hold is in place; the log names the API.
- **`style` fails**: for Python the log names file, line and rule; fix it, or, where the form is
  meant, add `# noqa: CODE` with the reason, as the code does elsewhere. For C++ the log shows the
  change clang-format wants; `git clang-format <base>` makes it in the working tree. For shell the
  log names file, line and ShellCheck code; fix it, or disable the code on that line with the
  reason (`# shellcheck disable=SCxxxx`).
- **`sanitizers` fails**: the failed test's output holds the sanitizer's report (kind of error and
  stack). Run the same build locally with the `podman` command under "Dynamic analysis"; for
  `pfdeco-fuzz` or `kcmctl-fuzz`, set the `PF_FUZZ_SEED` and `PF_FUZZ_COUNT` the log names. Fix the
  code, and add the case to the part's fixed checks when it is worth keeping. A leak inside a system
  library that Plasma Fusion cannot fix goes into `tools/sanitizers/lsan.supp`, with a comment
  saying why. A missing test (`ctest-required.sh`) means the build lacked `dbus-run-session` or the
  colour schemes.
- **`kwin-backport` fails**: if the first job fails, Fedora 44's KWin is not 6.7.5, 6.8.2, 6.8.3 or 6.8.4.
  Update the backport (packaging/patches/kwin/README.md), or retire it once Fedora's KWin has the
  property. For **native-compare**, the job summary names the function and why it counts; the
  `kwin-backport-native-*` artifacts hold every attempt's log of both builds. For
  **sessions**, the job summary names the failed run and its checks, and the artifact holds each
  session's logs. A run that also fails on stock points at the scenario or the image, not the
  backport. A core dump fails the run (`coredumps.json` lists them).
- **`compiled` fails on a warning**: fix the warning; a deprecation from a Fedora update stays a
  warning and does not fail the build.
- **KDE neon image pull fails in `packages`**: the runner's Docker manifest request received
  HTTP 403 before checkout (#393). The neon job uses Podman as in the release VM harness. It
  pulls KDE's official `plasma:user` image, logs the digest and runs the package tests by image
  ID with the checkout and source archive mounted read-only. A failed pull fails the job.
  Check for `deb (neon): ok` after the digest before counting the package test as passed.
- **A `.debs` job of `packages` fails at `from PySide6 import`** with a `libpyside6` or
  `libshiboken6` library missing: the image's PySide6 is older than its archive, and the modules
  the build requirements add accept the image's older QtCore, whose library the new transitional
  package removed (KDE neon after neon's PySide6 6.12, #228). `tools/tests/packages/deb.sh` brings
  the PySide6 and Shiboken6 packages an image has to the archive's version before the build
  requirements; the log names them. A plain `apt-get full-upgrade` of the image is no substitute:
  on neon it wants pin downgrades, which apt refuses with `-y`.
- **A code scanning or Scorecard alert**: Security tab; fix or dismiss with a reason.
- **A ClusterFuzzLite failure** (`cflite-pr` or `cflite-batch`): the run's artifacts hold the
  input; replay it with the fuzzer locally (above), fix the tool with a test
  (`packages/appicons/tests/`, `tools/device/tests/previous_theme_test.py`,
  `packages/keyboard/tests/patch_test.py`), which is the regression check, and add the input to
  `fuzz/corpus/<fuzzer>/` for local runs. A failed property that the tool does not promise is fixed
  in the fuzzer instead.
