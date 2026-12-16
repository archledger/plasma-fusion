# Settings writer: changes the running session hears of (issue 291)

Last edited 2026-12-10.

Several parts change a setting that KWin, plasmashell or the navigation effect follow live: they
write the key and rely on KConfig's change notification, the `org.kde.kconfig.notify`
`ConfigChanged` signal a `KConfigWatcher` reacts to. They used `kwriteconfig6 --notify`, which
loses that signal when its CPU is busy: the file has the new value, but nothing running is told
until it reads the file again. `plasma-fusion-config-write` writes the same file with kwriteconfig6
and sends the same signal itself, with busctl, which writes it before it exits.

## Why kwriteconfig6 --notify loses it

KConfig 6.32 `KConfig::sync()` writes the file, then `KConfigPrivate::notifyClients()` hands the
signal to `QDBusConnection::sessionBus().send()`. Qt D-Bus (6.11.2 and 6.12.1,
`qdbusintegrator.cpp`) only queues it for its manager thread there, and kwriteconfig6
(`kwriteconfig.cpp`) returns from `main()` right after `sync()`. At exit `~QDBusConnectionManager`
stops that thread and closes the connections: a signal it has not sent yet is dropped without a
word. Under strace a lost run's D-Bus thread sends only `Hello` (recorded in issue 275's strace
evidence, archived outside the repository).

Measured on an Arch Linux test host (KConfig 6.32.0, Qt 6.12.1, systemd 262.2, glib 2.90.2), private bus,
the sender pinned to one CPU, signals counted with dbus-monitor:

| Sender | Idle CPU | CPU shared with a busy loop | Same, sender at nice 10 |
|---|---|---|---|
| `kwriteconfig6 --notify` | 120/120, 119/120 | 67/120, 66/120 | 118/120 (idle CPU, nice 10: 117/120) |
| `kwriteconfig6`, then `busctl --user emit` | | 120/120, 120/120 | 120/120 |
| `kwriteconfig6`, then `gdbus emit` | | 120/120, 120/120 | 120/120 |
| `plasma-fusion-config-write` | | 120/120, 120/120 | 120/120 |

`tests/notify_delivery_test.py` (below): the helper 720 of 720 in six runs of 120 (CPU 0 at nice 0
and CPU 5 at nice 10); `kwriteconfig6 --notify` 49/120 and 43/120 (CPU 0), 120/120 and 119/120 (CPU
5, nice 10), and 25/60 in a 60-round run. In release VMs it lost 20 of 160 and 14 of 100 (issue
275).

busctl and gdbus both finish sending in the thread that sends: `busctl emit` (systemd v262.2 and
v255.4 `verb_emit`) frees its bus with `sd_bus_flush_close_unref`, `gdbus emit` (glib 2.90.2
`handle_emit`) calls `g_dbus_connection_flush_sync`. busctl is the one used: its arguments are
positional, so a group name from a device or an app goes through without GVariant text quoting
(`gdbus emit` needs the body as GVariant text, and its `b'Key'` bytestring adds a NUL, so KConfig
would see `Key\0`), and every channel already depends on it (Packaging). It is called as `busctl
--user -- emit PATH ...`: with `POSIXLY_CORRECT` set, the busctl of systemd 255 and 259 stops
parsing options at the verb, and `emit -- PATH` then took `--` for the object path ("Failed to
create bus message: Invalid argument"; 261 and 262 accept both forms).

## plasma-fusion-config-write

```
plasma-fusion-config-write [--file FILE] [--group GROUP]... --key KEY [--type TYPE] (--delete | [--] VALUE)
```

The options are kwriteconfig6's without `--notify` (FILE defaults to `kdeglobals` and GROUP to
`KDE`, as there); they are handed to kwriteconfig6 unchanged, so the file gets exactly what
`kwriteconfig6 --notify` wrote. Then, when the write changed the file, it sends what KConfig would
have sent:

| Part of the signal | What KConfig 6.32 sends | Source |
|---|---|---|
| object path | `/FILE`, every character outside `[A-Za-z0-9_/]` as `_` (`plasma-fusion.test-rc` is `/plasma_fusion_test_rc`, `sub/dir/rc` is `/sub/dir/rc`) | `kconfigDBusSanitizePath` (`dbussanitizer_p.h`) |
| interface, member | `org.kde.kconfig.notify`, `ConfigChanged` | `notifyClients` |
| body, `a{saay}` | `{GROUP: [KEY]}`; nested groups joined by U+001D (`Libinput\x1d1386\x1d21325\x1dWacom HID 534D Pen`); `<default>` as given; the key as UTF-8 bytes without a NUL | `KConfigGroup` full name, `KConfigWatcher` splits on `\x1d` |
| nothing | an absolute FILE; a write that leaves the file as it was (the same value again, deleting a key that is not there, an empty key) | `sync()` notifies only dirty entries, never an absolute path |

One kwriteconfig6 call writes one key, so the map has one group with one key. "Changed the file" is
the file's inode, size, change time or contents differing before and after: KConfig replaces the
file (QSaveFile), rewrites one the user does not own in place, or removes it when its last key goes.
Without a session bus (outside a session) nothing is sent, as with kwriteconfig6 there; a send that
fails on a bus that is there is reported on standard error. Exit status: 2 for a usage error the
helper finds itself, before anything is written: an option it does not take, no `--key`
(kwriteconfig6: nothing written, 0), no value (kwriteconfig6: 1) or more than one (kwriteconfig6
writes the first), a value with `--delete`, a relative FILE outside ASCII, with `//` or a trailing
`/` (KConfig would derive a path the helper cannot match, or none). An absolute FILE is not checked:
it goes to kwriteconfig6 as given, before those checks, and nothing is sent. Otherwise it is
kwriteconfig6's: 0 written, 2 not writable or an empty group. A helper that is there but fails is
not followed by the fallback below.

Two writers changing the same file at the same moment can make one of them send a notification for
its unchanged key as well; a reader then reads the file again for nothing.

## Callers

| Part | Writes | How it finds the helper |
|---|---|---|
| Quick settings (`TabletPolicy.qml`, `Backend.qml`, `NotificationCentreContent.qml`) | kwinrc `[Wayland] InputMethod`, `[ScreenEdges] TouchTarget` (set and delete), `[Input] TabletMode`, `[Script-plasmafusion-tablet] WindowMode`, `[NightColor] Active`; plasmafusionrc `[Tablet] GestureLock`; plasmanotifyrc `[Applications][<app>] ShowPopups` / `ShowInHistory` | `FusionConfigWrite.command()` |
| Pen menu (`PenSettings.qml`) | kcminputrc `[ButtonRebinds][TabletTool][<pen>] 331`, `[Tablet] SyncWithMouse`, `[Libinput][<vendor>][<product>][<pen>] OutputUuid` (delete); plasmafusionrc `[Pen] TabletPen`, `TabletPenHold` | `FusionConfigWrite.command()` |
| Dock (`main.qml`) | kwinrc `[Script-plasmafusion-tablet] TentPosture` | `FusionConfigWrite.command()` |
| Power tiers (`plasma-fusion-powerfx`) | kdeglobals `[KDE] AnimationDurationFactor` (set, give back, delete), plasmafusionrc `[Power] Tier` | next to the script, then the helper directories |
| `fusion-config.sh` | every `set_key` (with `--` before the value), the cursor theme when `plasma-apply-cursortheme` fails | `helper_path`, else the source tree's |
| `fusion-restore.sh` | kwinrc `[Wayland] InputMethod` from the backup | `helper_path`, else the source tree's |
| `tools/pen/pen-defaults.sh` | kcminputrc button rebind and `SyncWithMouse`, and their restore | the helper directories, else the source tree's |

Every caller falls back to `kwriteconfig6 --notify` with the same arguments where it finds no
helper, and says so on standard error. From the power tiers and QML that reaches the journal: the
power tiers' own (their calls drop only standard output), and from QML through `console.warn`, since
quick settings' and the pen menu's `services/Exec.qml` and the dock pass on the standard error of a
command that names the helper (other commands' stays out). The setup tools are run by hand
(`fusion-config.sh`, `fusion-restore.sh`, and `pen-defaults.sh`, which `fusion-config.sh --pen`
runs) and print it to their terminal. So the setting is always written, and only its notification
can be lost, as before the helper. A helper that is there but fails is not followed by the fallback:
its exit status is the write's. No helper can mean:

- a partial build: `tools/build.sh quicksettings`, as CI and the part pages run it, stages the
  widget without the helper;
- a widget installed per user over a package older than the helper, such as 0.9.0.

Before the fallback such a write exited 127 and changed nothing. A partial build does not stage the
helper as a dependency, as it does not stage the copy-text helper quick settings runs either: the
writes land through the fallback, a full build and every package have the helper, and the tests
that run a caller from the source tree put the helper where they want it.

`packages/common/FusionConfigWrite.js` (a shared library; the build copies it into each package that
imports it, tools/build-lib/shared-qml.sh) builds the command: `sh -c` running the first
`plasma-fusion-config-write` in the setup's helper directories, in fusion-config.sh's order
(`~/.local/libexec/plasma-fusion`, `/usr/local/libexec`, `/usr/libexec`, `/usr/lib`,
`/run/current-system/sw/libexec`, each `/plasma-fusion`), as quick settings already runs the
copy-text helper; every argument is one single-quoted word, so a pen's or an app's name reaches the
helper as it is. Plasma's executable engine runs a command with shell syntax through `/bin/sh -c`
(KCoreAddons 6.32 `KProcess::setShellCommand`; `#` and `\` are metacharacters there, so the `" #N"`
comment quick settings' and the pen menu's `Exec.qml` add keeps it a shell command). With no helper
installed it runs `kwriteconfig6 --notify` with the same arguments; the exit status is the writer's.
The build steps of the three packages check that the library was installed (a missing import fails
only when the QML engine loads it).

The helper is staged by `tools/build.d/69-config-write.sh` into
`$STAGE/.local/libexec/plasma-fusion/` and installed with the other helpers
(`/usr/libexec/plasma-fusion`, Arch `/usr/lib/plasma-fusion`, NixOS the package's `libexec`, the
per-user `--install` `~/.local/libexec/plasma-fusion`).

## Packaging

No new dependency: kwriteconfig6 was already required, busctl too (Fedora `Requires:
/usr/bin/busctl`, Arch `systemd`, Debian, Ubuntu and KDE neon `systemd` in
`packaging/debian/control`, NixOS's system profile always has systemd), and `stat`, `cksum` and `od`
are coreutils (Ubuntu 26.10's uutils 0.12 included: the identity test passes there). On NixOS the
helper is wrapped with systemd, KConfig and coreutils on its PATH, as the power tiers are.

Checked in containers (2026-12-10): busctl from `systemd` (Fedora 44 259.10, Arch 262.2, Debian
testing 262.2, Ubuntu 26.10 261.3, KDE neon 255.4), gdbus from `glib2` (Fedora, Arch) or
`libglib2.0-bin` (Debian, Ubuntu, neon; not a dependency of `plasma-workspace` there),
kwriteconfig6 from `kf6-kconfig` (Fedora, neon), `kconfig` (Arch), `libkf6config-bin` (Debian,
Ubuntu). NixOS from nixpkgs (`systemd` in the system path, `glib.bin` for gdbus), not run.

## Tests

```
python3 packages/config-write/tests/notify_identity_test.py
python3 packages/config-write/tests/notify_delivery_test.py [--rounds 60] [--cpu 0] [--nice 0]
python3 packages/config-write/tests/notify_delivery_test.py --writer kwriteconfig6   # the old writer: fails
node packages/common/tests/configwrite.test.js
packages/config-write/tests/lookup-unit.sh WORKDIR
python3 tools/checks/config-notify-lint.py
tools/checks/tests/run.sh
```

- `notify_identity_test.py` (about 11 s; its own private bus, throw-away HOME; needs dbus-daemon,
  dbus-monitor, busctl, kwriteconfig6): 33 cases. Every kind of write the callers make, the kinds
  KConfig sends nothing for, an absolute file kwriteconfig6 cannot write (its exit status must not
  be 0), a key that a configuration directory below the user's has (`XDG_CONFIG_DIRS`, as
  `~/.config/kdedefaults` in a Plasma session: its own value written, nothing written and nothing
  sent; deleted, written as `KEY[$d]` and sent; changed, sent) and the write with `POSIXLY_CORRECT`
  set, each from the same starting files once with `kwriteconfig6 --notify` and once with the
  helper; the object path, interface, member, signature and body bytes (dbus-monitor `--pcap`), the
  files written and the exit status must be the same. A reference write that lost its own signal is
  run again (up to five times). dbus-daemon orders no messages between connections, so a mark
  (`dbus_capture.py`) sent after a writer exits is not a sound end: an expected signal is waited for
  (2 s), and every case's window ends with a mark, 0.2 s and a second mark (most of the 11 s), which
  narrows the chance that a late signal of a write that should send nothing goes unseen but cannot
  rule it out. The monitor counts as started once one of the marks it is sent until then is
  recorded. 32/32 on an Arch Linux test host (KConfig 6.32, systemd 262) and in containers of Fedora 44 (systemd
  259), Debian testing (262), Ubuntu 26.10 (KConfig 6.29, systemd 261) and KDE neon (255); with the
  earlier `busctl --user emit -- PATH` the `POSIXLY_CORRECT` case fails on Fedora 44 and neon. With
  the unwritable absolute file, 33/33 on that Arch Linux test host; a helper that ends that write with `exit 0` fails
  it.
- `notify_delivery_test.py` (2 to 5 s): 60 writes of the animation factor, each on a CPU shared with
  a busy loop, must all reach the bus. Fails with `--writer kwriteconfig6` (numbers above).
  Timing-based like the release VMs' failures it reproduces; it does not need a quiet machine. Run
  by hand: it measures a machine under load, and only the old writer's side varies.
- `configwrite.test.js`: the command through `sh -c` (and dash where installed) against a stand-in
  helper: quotes, `$`, backquotes, a newline, a leading dash, text outside ASCII and the `" #N"`
  comment arrive unchanged; the user's copy before the system's; a copy that fails gives its exit
  status and nothing writes after it; without one a stand-in
  kwriteconfig6 gets `--notify` and the same arguments, and its exit status is the command's (the
  no-helper case runs where the system has no helper of its own). Run by
  `tools/build.d/69-config-write.sh` when node is installed, so not by a partial build that leaves
  that step out.
- `lookup-unit.sh`: the shell callers' `config_write()` (fusion-config.sh, fusion-restore.sh,
  pen-defaults.sh, the power tiers), cut from the scripts and run at their place in a scratch tree:
  the user's copy gets the arguments as given, and when it fails its exit status is the write's
  and nothing writes after it; the power tiers take their own copy first, the setup tools the
  source tree's when none is installed, and without any `kwriteconfig6 --notify` gets the same
  arguments and gives its exit status. 20 cases; on 7599bdd8, before the fallback, the 11 no-helper
  checks fail, and with scripts that retry after a failing helper the 4 failure checks do.
- `tools/checks/config-notify-lint.py`: no `--notify` in the code of what the packages install
  (comments skipped; also across lines, as a QML string built over several lines; backslash escapes
  in quotes and `#` read as bash or Python reads them: in Python any `#` outside quotes starts a
  comment and triple quotes may span lines; in shell a `#` only where bash certainly reads a
  comment, after a blank or an unquoted `;` `&` `<` `>`, never inside `${…}`; where a `#` may be
  code the line is scanned, since a false finding fails the build where it is seen and a missed
  writer would not: `(cmd)#`, `$(#` and `|#` comments are reported, and `@(a)#b`, a case pattern's
  `)#`, `${x// #/}` and `[[ $x =~ a|#b ]]` keep a writer after them reported), except the callers'
  fallback, `kwriteconfig6 --notify "$@"` and nothing after it in that command, once, inside the
  function that names the helper (`config_write()` in a script, `command()` in
  FusionConfigWrite.js). The lint checks where the fallback stands, not that the function runs the
  helper first: that is for review and for `lookup-unit.sh` and `configwrite.test.js`, which run
  each lookup with and without a helper. On origin/main (ebe3b3ff) it finds the 27 calls this change
  replaced, 0 after it. With `--tests` it reads the test code instead, where the deliberate
  comparisons with the old writer are listed in `tools/checks/config-notify-allow.txt` (issue 295,
  docs/parts/testing.md, "The test code's settings writes"). `tools/build.sh` runs it both ways
  with its other checks (`PF_LINTS`);
  `tools/checks/tests/run.sh` compares it with its fixtures in `tools/checks/tests/config-notify/`:
  four forms close to the fallback (`Writes.qml`), the fallback in a QML function and in a file
  without the helper (`NoHelper.qml`), a second fallback in `config_write()` and a pass-through
  wrapper beside it (`lookup.sh`), the allowed one in `command()` and another function
  (`Command.js`), escaped quotes, and each language's comments that hide `--notify` (not reported,
  or reported by design and marked so) and `#`s that are code before a real `--notify` (reported)
  (`writes.sh`, `writes.py`, and `writes-shebang`, Python known by its `#!` line).
- CI: the `build` workflow's Arch job runs `notify_identity_test.py` against Arch's KConfig, the
  newest release, so a KConfig that changes its notification fails there first, and
  `lookup-unit.sh`; the Fedora job runs the identity test too, with systemd 259's busctl, the one
  the `POSIXLY_CORRECT` case fails on with the earlier call (the Arch job's accepts both); the lint
  self-tests run in the Fedora and the Arch jobs, and `tablet_policy_test.py` and `exec_test.py` (a
  settings write's standard error is logged, another command's is not) in the Fedora job.
  `tools/build.sh` runs the lint with its checks before any part, partial builds included (unless
  `PF_LINTS=off`); `configwrite.test.js` runs only where the config-write step runs (a full build,
  or one that names `config-write`, not `tools/build.sh quicksettings`) and node is installed, as in
  the RPM job's full build.
- Callers: quick settings' `tests/tablet_policy_test.py` runs the policy's six writes through
  Plasma's executable engine and the helper (value and notification); the power tiers'
  `tests/offline.sh` checks the animation factor's notification both ways; the device tests that
  run `set_key` (`config-keys-unit.sh`, `launcher-keys-unit.sh`, `shortcut-keys-unit.sh`) use the
  source tree's helper. Tests that run the power tiers from the source tree (`offline.sh`, the
  settings module's `tests/run-power-tier.sh`, ctest `kcmctl-power`) put the helper where the
  per-user setup puts it (`~/.local/libexec/plasma-fusion` of their HOME): the script looks next to
  itself first, then there. `tablet_policy_test.py` also writes once with no helper installed: the
  value lands all the same. These check the wiring (each caller writes through the helper, and the
  notification arrives), not the loss: they do not load the CPU, and the loss needs a writer
  sharing a busy one (above). What guards against it is the lint, which keeps `--notify` out
  deterministically, and the delivery test, which measures it.
- Tests that write a setting a settings page or a running session must see (issue 295): the
  settings module's kcmctl drivers put the source tree's helper first on PATH (`run-power-tier.sh`
  into the scratch HOME's helper directory, above); `scenario-controls.sh`'s kcmctl `sh` writes run
  the copy `fusion-config.sh --install` put in the session's `~/.local/libexec/plasma-fusion`; the
  shell-vm scenarios take the installed one, else the checkout's; `full-guest.sh` takes only the
  package's `/usr/libexec/plasma-fusion` copy; and a private session's scenarios send the
  notification with `pfv_notify` (docs/parts/testing.md, "The test code's settings writes").

## Not covered

- An upstream fix would belong in kwriteconfig6 (or in KConfig for short-lived processes): make
  sure the queued signal is written before `main()` returns, for example by a blocking D-Bus round
  trip after `sync()` (Qt D-Bus has no public flush), or in Qt D-Bus itself, by draining queued
  sends in `~QDBusConnectionManager`. Not tried. Long-running writers (the settings module, System
  Settings) are probably not affected: their D-Bus thread keeps running after the write and can
  send the queued signal. That is inferred from the mechanism above, not measured.
- Instructions for a person at a terminal (`device.md`, "Reverting a line"; `foundation.md`, the
  fonts) still name `kwriteconfig6 --notify`: on an idle machine it nearly always arrives, and the
  helper is not on PATH.
