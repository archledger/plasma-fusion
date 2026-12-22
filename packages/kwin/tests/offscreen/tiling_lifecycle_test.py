#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The dynamic tiler's native lifecycle, offscreen: the real placement main.qml under the
stand-in org.kde.kwin module and a mock TransientTilingApi facade.

The harness QML drives the toggle, the untoggle, the native teardown and a refused tree, and
asserts the geometry and the facade calls; this driver additionally waits past the settling
timer so the invariant-7 check is honest (a late settle pass must not record managed windows
either) and re-checks the call counts.

    QT_QPA_PLATFORM=offscreen python3 tiling_lifecycle_test.py [PACKAGES_KWIN_DIR]

PACKAGES_KWIN_DIR defaults to this checkout's packages/kwin; the CI lane passes the staged
tree's .local/share/kwin.
"""
import importlib.machinery
import importlib.util
import json
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from tempfile import TemporaryDirectory

from PySide6.QtCore import QCoreApplication, QEvent, QMetaObject, QObject, QTimer, QUrl, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlContext, QQmlEngine

from render import I18n

_scenario_config_dir = None
_scenario_runtime_dir = None
if len(sys.argv) == 3 and sys.argv[2] in ("desktop-layout-workspace-dwindle", "desktop-layout-regressions",
                                          "workspace-set-ack", "workspace-set-review",
                                          "workspace-set-review-transient", "workspace-set-review-full",
                                          "workspace-set-retry", "workspace-set-retry-transient",
                                          "workspace-set-retry-full"):
    _scenario_config_dir = TemporaryDirectory(prefix="fusion-workspace-dwindle-")
    os.environ["XDG_CONFIG_HOME"] = _scenario_config_dir.name
    _scenario_runtime_dir = TemporaryDirectory(prefix="fusion-workspace-runtime-")
    os.environ["XDG_RUNTIME_DIR"] = _scenario_runtime_dir.name


class ScriptConfig(QObject):
    """The KWin scripting functions the module exposes to QML scripts, as a context object
    (the stand-in module carries no KWin singleton). MasterFraction is prefilled so the test
    also proves the tiler's settings reach the native tile."""

    def __init__(self):
        super().__init__()
        # MasterFraction exercises the tiler's settings path; IgnoreApps names winB's app in
        # the harness (org.fusion.files), for the ignored-member detach scenario.
        self.settings = {"MasterFraction": 0.4, "IgnoreApps": "org.fusion.files"}
        self.calls = []

    @Slot(str, "QVariant", result="QVariant")
    def readConfig(self, key, fallback):
        return self.settings.get(key, fallback)

    @Slot(str, "QVariant")
    def writeConfig(self, key, value):
        self.settings[key] = value

    @Slot(str, result="QStringList")
    def journalLines(self, prefix):
        return [line for line in messages if line.startswith(prefix)]

    @Slot(str, str, str, str)
    def callDBus(self, service, path, interface, method):
        self.calls.append([service, path, interface, method])


class KWinScript(QObject):
    """A declarative script as KWin makes and unloads one (src/scripting/scripting.cpp,
    DeclarativeScript): one object owns, in this order, the script's own context (a child of
    the engine's root context, carrying the KWin context property), the component, the KWin
    object and the script's root object. Unloading is deleteLater() on that object, and its
    children go in the order they came: the context first, so the script's
    Component.onDestruction runs while the context it was made in is being torn down."""

    def __init__(self, engine):
        super().__init__()
        self.context = QQmlContext(engine.rootContext(), self)
        self.component = QQmlComponent(engine, self)
        self.config = ScriptConfig()
        self.config.setParent(self)
        self.context.setContextProperty("KWin", self.config)

    def make(self, url):
        self.component.loadUrl(QUrl(url))
        if self.component.status() != QQmlComponent.Ready:
            print("FAIL tiling_lifecycle_test.py: the script did not load: "
                  + "; ".join(e.toString() for e in self.component.errors()))
            return None
        made = self.component.create(self.context)
        if made is not None:
            made.setParent(self)
        return made


here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.abspath(os.path.join(here, "..", "..", "..", ".."))
packages_kwin = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(repo, "packages", "kwin")

if sys.argv[2:] == ["desktop-layout"]:
    with TemporaryDirectory(prefix="fusion-desktop-layout-") as directory:
        config_dir = Path(directory)
        env = dict(os.environ, XDG_CONFIG_HOME=directory)
        command = [sys.executable, __file__, packages_kwin]
        subprocess.run([*command, "desktop-layout-write"], env=env, timeout=30, check=True)
        settings = config_dir / "plasmafusion-layouts.ini"
        assert "11=dwindle" in settings.read_text(), "Dwindle was not written to the settings file"
        settings.write_text(settings.read_text() + "12=invalid\n")
        subprocess.run([*command, "desktop-layout-read"], env=env, timeout=30, check=True)
        subprocess.run([*command, "desktop-layout-fresh"],
                       env=dict(env, XDG_CONFIG_HOME=str(config_dir / "fresh")), timeout=30, check=True)
        subprocess.run([*command, "desktop-layout-lifecycle"],
                       env=dict(env, XDG_CONFIG_HOME=str(config_dir / "lifecycle")), timeout=30, check=True)
        for outcome in ("restore", "refuse", "convert"):
            subprocess.run([*command, f"desktop-layout-motion-{outcome}"],
                           env=dict(env, XDG_CONFIG_HOME=str(config_dir / outcome)), timeout=30, check=True)
        subprocess.run([*command, "desktop-layout-workspace-dwindle"],
                       env=dict(env, XDG_CONFIG_HOME=str(config_dir / "workspace-dwindle")), timeout=30, check=True)
        reg_cfg = config_dir / "regressions"
        reg_run = config_dir / "regressions-run"
        reg_cfg.mkdir(parents=True, exist_ok=True)
        reg_run.mkdir(parents=True, exist_ok=True)
        subprocess.run([*command, "desktop-layout-regressions"],
                       env=dict(env, XDG_CONFIG_HOME=str(reg_cfg), XDG_RUNTIME_DIR=str(reg_run)),
                       timeout=30, check=True)
        # BE-12: plasmafusion-layouts.ini must never persist "=floating" or dead removed desktop UUIDs.
        reg_ini = reg_cfg / "plasmafusion-layouts.ini"
        if reg_ini.exists():
            ini_text = reg_ini.read_text(encoding="utf-8")
            assert "=floating" not in ini_text, f"BE-12: plasmafusion-layouts.ini wrote default =floating:\n{ini_text}"
            assert "desk-new-auto=dwindle" not in ini_text, f"BE-12: dead desktop UUID remained in ini:\n{ini_text}"
    sys.exit(0)

failures = []


def check(condition, message):
    if not condition:
        failures.append(message)


# The script's own journal lines (console.info), kept for the teardown count below and passed on.
messages = []


def keep_message(mode, context, message):
    messages.append(message)
    print(message, file=sys.stderr)


qInstallMessageHandler(keep_message)
app = QGuiApplication(sys.argv[:1])
engine = QQmlEngine()
engine.addImportPath(os.path.join(here, "stubs"))
# The stand-in bus module is this suite's alone: in the shared stubs/ it would hide the system
# org.kde.plasma.workspace.dbus from the other offscreen suites: the snap script and switcher they
# load use more of it (their copies of FusionTablet) than the stand-in has.
engine.addImportPath(os.path.join(here, "lifecycle-stubs"))
# Keep every context QObject referenced for the engine's lifetime: a temporary would be
# garbage-collected by Python while QML still resolves through it (a dangling pointer).
i18n = I18n()
engine.rootContext().setContextObject(i18n)
engine.rootContext().setContextProperty("packagesRoot", packages_kwin)
config = ScriptConfig()
engine.rootContext().setContextProperty("KWin", config)
component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "tiling-harness.qml")))
if component.status() != QQmlComponent.Ready:
    print("FAIL tiling_lifecycle_test.py: the harness did not load: "
          + "; ".join(e.toString() for e in component.errors()))
    sys.exit(1)
def run_harness(initial=None):
    """One harness instance run to its end, past the script's 1 s settling timer."""
    instance = component.createWithInitialProperties(initial) if initial else component.create()

    def poll():
        if instance.property("done"):
            QTimer.singleShot(1300, app.quit)
        else:
            QTimer.singleShot(50, poll)

    QTimer.singleShot(50, poll)
    app.exec()
    return instance


provider_labels = {}

# The layout provider's lines for a read and a publication that came back: what each found or
# carried, then its length from call to answer and, when its script's start lies within the call,
# its length from that start (decision 1's time limit); a call over the limit is said on a line
# of its own, with the length it was judged by - from its script's start when there is one, else
# from its call.
LENGTH = r", in (\d+) ms(?: \((\d+) ms from its script's start\))?"
READ_LINE = re.compile(r"plasmafusion-placement: layout provider: read (\d+) request\(s\), (\d+) refused" + LENGTH)
PUBLISHED_LINE = re.compile(r"plasmafusion-placement: layout provider: published (\d+) frame\(s\), (\d+) written"
                            + LENGTH)
OVER_LINE = re.compile(r"plasmafusion-placement: layout provider: a (read|publication) took (\d+) ms from its"
                       r" (script's start|call) to its answer, over the 50 ms limit")


def call_lines(journal, pattern, marker):
    """The journal's lines holding `marker`, parsed with `pattern`, as (found, carried or written,
    length, length from the script's start or None); a line that does not parse, or whose length
    from the script's start is longer than the call, is None."""
    lines = []
    for message in journal:
        if marker not in message:
            continue
        match = pattern.fullmatch(message)
        shell = None if not match or match.group(4) is None else int(match.group(4))
        if not match or (shell is not None and shell > int(match.group(3))):
            lines.append(None)
            continue
        lines.append((int(match.group(1)), int(match.group(2)), int(match.group(3)), shell))
    return lines


def check_provider(instance, name):
    """The run's layout provider (LayoutProvider.qml), as the harness recorded it: revisions
    1, 2, ... one per state, each a change of what a bar would be told, and a lifetime label
    no earlier run had."""
    states = [dict(state) for state in instance.property("providerStates").toVariant() or []]
    check(bool(states), "%s: the run followed the script's layout provider" % name)
    for index, state in enumerate(states):
        check(state.get("revision") == index + 1,
              "%s: the provider's revisions run 1, 2, ... (state %d has %s)" % (name, index, state.get("revision")))
        if index:
            check(dict(state, revision=0) != dict(states[index - 1], revision=0),
                  "%s: revision %s moved with nothing changed (%s)" % (name, state.get("revision"), state))
    label = str(instance.property("providerLabel") or "")
    check(label != "" and label not in provider_labels.values(),
          "%s: the provider's lifetime label is its own (%r, earlier runs %r)" % (name, label, provider_labels))
    provider_labels[name] = label


def retire(instance, name):
    """End a run whose results have been read. The stand-in Workspace is one object for the
    whole engine, so a script left alive answers the next run's windows as well: with its
    own session, its own mock facade and its own lines in the journal.

    The script goes with a session live or just ended (its own untoggle on destruction): a
    throw on that path shows only as the engine's message, so the lines of the retirement
    are read for one. (Until 2026-11-14 one such line was let through, a readConfig of the
    engine's teardown: it was the script's own handler answering its teardown's writes, the
    path that crashed KWin, and no teardown reads a setting now.)

    The layout provider's record is read first (check_provider), while the run is alive."""
    check_provider(instance, name)
    before_retire = len(messages)
    instance.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [message for message in messages[before_retire:] if "TypeError" in message]
    check(not thrown, "%s: the script went without a throw, got %s" % (name, thrown))


if len(sys.argv) == 3 and sys.argv[2] == "desktop-layout-regressions":
    before = len(messages)
    # Verify plasmafusion-placement KConfigXT main.xml & config.ui expose all tiling config keys.
    pkg_dir = Path(packages_kwin) / "scripts" / "plasmafusion-placement" / "contents"
    xml_root = ET.parse(pkg_dir / "config" / "main.xml").getroot()
    entries = {e.attrib["name"]: e for e in xml_root.findall(".//{*}entry")}
    for required_key, expected_type, expected_default in (
        ("RememberSize", "Bool", "true"),
        ("IgnoreApps", "String", ""),
        ("MasterFraction", "Double", "0.5"),
        ("StackGap", "Int", "8"),
        ("SmartGaps", "Bool", "false"),
        ("DefaultWorkspaceLayout", "String", "floating"),
        ("AutoFloatApps", "String", ""),
        ("LayoutSwitchOsd", "Bool", "true"),
    ):
        entry = entries.get(required_key)
        check(entry is not None, f"main.xml defines {required_key}")
        if entry is not None:
            check(entry.attrib.get("type") == expected_type, f"main.xml {required_key} type is {expected_type}")
            default_el = entry.find("{*}default")
            actual_default = (default_el.text or "") if default_el is not None else ""
            check(actual_default == expected_default, f"main.xml {required_key} default is {expected_default!r}, got {actual_default!r}")
    ui_root = ET.parse(pkg_dir / "ui" / "config.ui").getroot()
    ui_widgets = {w.attrib.get("name") for w in ui_root.findall(".//widget")}
    for required_widget in (
        "kcfg_RememberSize", "kcfg_IgnoreApps", "kcfg_MasterFraction",
        "kcfg_StackGap", "kcfg_SmartGaps", "kcfg_DefaultWorkspaceLayout", "kcfg_AutoFloatApps",
        "kcfg_LayoutSwitchOsd",
    ):
        check(required_widget in ui_widgets, f"config.ui defines {required_widget}")
    combo = next((w for w in ui_root.findall(".//widget") if w.attrib.get("name") == "kcfg_DefaultWorkspaceLayout"), None)
    combo_items = [s.text for s in combo.findall(".//item/property[@name='text']/string")] if combo is not None else []
    check(combo_items == ["floating", "master-stack", "dwindle", "columns"],
          f"config.ui kcfg_DefaultWorkspaceLayout items expected ['floating', 'master-stack', 'dwindle', 'columns'], got {combo_items}")

    reg_component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "workspace-layout-regressions-harness.qml")))
    if reg_component.status() != QQmlComponent.Ready:
        sys.exit("FAIL desktop-layout-regressions: harness failed to load: "
                 + "; ".join(e.toString() for e in reg_component.errors()))
    instance = reg_component.create()
    if instance is None:
        sys.exit("FAIL desktop-layout-regressions: harness create returned None")
    if not instance.property("done"):
        QTimer.singleShot(15000, app.quit)
        instance.doneChanged.connect(app.quit)
        app.exec()
    if not instance.property("done"):
        failures.append("desktop-layout-regressions timed out")
    for problem in list(instance.property("problems").toVariant() or []):
        failures.append(str(problem))
    checks_count = int(instance.property("checks") or 0)
    check(checks_count >= 180, f"expected >= 180 regression checks, ran {checks_count}")
    instance.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"desktop-layout-regressions: the script went without a throw, got {thrown}")
    if failures:
        sys.exit("\n".join("FAIL: " + f for f in failures))
    print(f"desktop-layout-regressions: {checks_count} checks ok")
    sys.exit(0)

if len(sys.argv) == 3 and sys.argv[2] == "workspace-set-ack":
    # Workspace Set replies end to end: the real helper writes each request and reads each reply,
    # and the real script answers through QtCore.Settings as it does in KWin.
    before = len(messages)
    loader = importlib.machinery.SourceFileLoader(
        "plasma_fusion_workspace_set", os.path.join(repo, "packages", "workspacesets", "plasma-fusion-workspace-set"))
    helper = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    sys.modules[loader.name] = helper
    loader.exec_module(helper)
    config_home = os.environ["XDG_CONFIG_HOME"]
    env = {"HOME": config_home, "XDG_CONFIG_HOME": config_home, "XDG_DATA_HOME": config_home,
           "XDG_DATA_DIRS": config_home}
    ini = helper.apply_ipc_path(env)
    ack_component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "workspace-sets-ack-harness.qml")))
    ack = ack_component.create()
    if ack is None or ack.property("problem") or ack.property("script") is None:
        sys.exit("FAIL workspace-set-ack: " + (ack.property("problem") if ack is not None
                                               else "; ".join(e.toString() for e in ack_component.errors())))
    requests = []

    def apply_in_kwin(name, _env):
        # The Apply Workspace Set action, run at once rather than through kglobalaccel.
        sent = helper.read_ipc_sections(ini)["Apply"]
        requests.append(json.loads(helper.decode_qsettings_value(sent["Payload"])))
        QMetaObject.invokeMethod(ack, "apply")
        return True

    helper.invoke_kwin_shortcut = apply_in_kwin
    for spec, missing in (("editor.desktop@left:1:DP-1", True), ("editor.desktop@left:1:Virtual-1", False),
                          ("editor.desktop@left", False)):
        ws = helper.validate_workspace_set({"name": "Desk", "id": "desk", "apps": [helper.parse_app_spec(spec)]})
        result = helper.apply_plan_in_kwin(ws, False, env)
        check(result == (set(), True, missing),
              f"workspace-set-ack: {spec} expected an acknowledgement with MissingScreen {missing}, got {result}")
        check(requests[-1].get("reportMissingScreen") is True, "workspace-set-ack: the helper asks for the display report")
    check("MissingScreen" in helper.read_ipc_sections(ini)["Apply"], "workspace-set-ack: the helper's reply has MissingScreen")

    def legacy_exchange(padding):
        # A request as helpers wrote it before reportMissingScreen, naming the absent DP-1.
        nonce = "legacy%018d" % padding
        expires = int(time.time() * 1000) + 20000
        plan = {"nonce": nonce, "id": "desk", "expiresAtMs": expires, "reuse": False,
                "apps": [{"desktopId": "a" * padding + "editor.desktop", "desktop": 1, "screen": "DP-1",
                          "x": 0.0, "y": 0.0, "width": 0.5, "height": 1.0}]}
        helper.write_ipc_section(ini, "Apply", {
            "Nonce": nonce, "ExpiresAtMs": str(expires), "Reuse": "false",
            "Payload": helper.encode_qsettings_value(json.dumps(plan, separators=(",", ":"), ensure_ascii=True)),
        })
        request = ini.stat().st_size
        QMetaObject.invokeMethod(ack, "apply")
        try:
            reply = helper.read_ipc_sections(ini)["Apply"]
        except ValueError as exc:
            reply = {"error": str(exc)}
        return nonce, request, ini.stat().st_size, reply

    # Straight after a reply that carried the flag, so a cached key would show here.
    nonce, small_request, replied, reply = legacy_exchange(0)
    check(reply.get("AckNonce") == nonce and reply.get("MatchedIndices") == "[]",
          f"workspace-set-ack: an older helper's plan is acknowledged as before, got {reply}")
    check("MissingScreen" not in reply, f"workspace-set-ack: an older helper's reply has no MissingScreen, got {reply}")
    older_reply = len("MatchedIndices=[]\n") + len(f"AckNonce={nonce}\n")
    check(replied - small_request == older_reply,
          f"workspace-set-ack: the reply should add {older_reply} bytes, added {replied - small_request}")
    # Near the limit: the older reply ends one byte short of it, so the flag would not fit.
    edge = helper.MAX_IPC_BYTES - 1 - older_reply
    nonce, request, replied, reply = legacy_exchange(edge - small_request)
    check(request == edge, f"workspace-set-ack: the near-limit request should be {edge} bytes, got {request}")
    check(reply.get("AckNonce") == nonce and "MissingScreen" not in reply,
          f"workspace-set-ack: the near-limit reply should be readable without MissingScreen, got {reply.get('error', sorted(reply))}")
    check(replied == helper.MAX_IPC_BYTES - 1,
          f"workspace-set-ack: the near-limit reply should be {helper.MAX_IPC_BYTES - 1} bytes, got {replied}")
    ack.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"workspace-set-ack: the script went without a throw, got {thrown}")
    if failures:
        sys.exit("\n".join("FAIL: " + f for f in failures))
    print("workspace-set-ack: ok")
    sys.exit(0)

REVIEW_LANES = {"workspace-set-review": "stock", "workspace-set-review-transient": "transient",
                "workspace-set-review-full": "full"}
if len(sys.argv) == 3 and sys.argv[2] in REVIEW_LANES:
    # Reviews end to end on a stock KWin, on one with the transient tiling facade alone and on a
    # simulated Full one: the real helper asks and reads, the real script answers, and no
    # window, desktop, tiling state, pending Open or file may change on the way.
    scenario = sys.argv[2]
    lane = REVIEW_LANES[scenario]
    before = len(messages)
    loader = importlib.machinery.SourceFileLoader(
        "plasma_fusion_workspace_set", os.path.join(repo, "packages", "workspacesets", "plasma-fusion-workspace-set"))
    helper = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    sys.modules[loader.name] = helper
    loader.exec_module(helper)
    config_home = Path(os.environ["XDG_CONFIG_HOME"])
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    env = {"HOME": str(config_home), "XDG_CONFIG_HOME": str(config_home), "XDG_DATA_HOME": str(config_home),
           "XDG_DATA_DIRS": str(config_home), "XDG_RUNTIME_DIR": str(runtime)}
    # Saved layouts tile only where this KWin can tile them: Dwindle with the width control,
    # Columns with per-workspace layouts as well.
    (config_home / "plasmafusion-layouts.ini").write_text("[DesktopLayouts]\ndesk-2=dwindle\ndesk-3=columns\n",
                                                          encoding="utf-8")
    review_component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "workspace-sets-review-harness.qml")))
    harness = review_component.createWithInitialProperties({"lane": lane})
    if harness is None or harness.property("problem") or harness.property("script") is None:
        sys.exit(f"FAIL {scenario}: " + (harness.property("problem") if harness is not None
                                         else "; ".join(e.toString() for e in review_component.errors())))
    script = harness.property("script")
    check(bool(script.property("nativeWriter")) == (lane != "stock"),
          f"{scenario}: the script runs {'without' if lane == 'stock' else 'with'} the native facade")

    def settle(ms):
        QTimer.singleShot(ms, app.quit)
        app.exec()

    def tiler_state():
        QMetaObject.invokeMethod(harness, "takeTiler")
        return json.loads(harness.property("lastTiler") or "{}")

    caps = tiler_state()
    check([caps.get("canResizeWidth"), caps.get("canPlaceWorkspaceLayouts")]
          == {"stock": [False, False], "transient": [True, False], "full": [True, True]}[lane]
          and caps.get("layouts") == ["floating", "dwindle", "columns"],
          f"{scenario}: the tiler's engines and saved layouts, got {caps}")

    invoked = []
    # How the stand-in kglobalaccel runs the review action: at all, how often, after how long.
    kwin = {"answering": True, "times": 1, "delay": 0.0}
    raw_replies = []

    def kwin_shortcut(name, _env):
        # The actions run at once rather than through kglobalaccel; with answering off the
        # script is one from before reviews, which has no such action to run.
        invoked.append(name)
        if name == helper.SHORTCUT_REVIEW and kwin["answering"]:
            time.sleep(kwin["delay"])
            for _ in range(kwin["times"]):
                QMetaObject.invokeMethod(harness, "review")
                ipc = runtime / helper.REVIEW_FILE
                raw_replies.append(ipc.read_bytes() if ipc.exists() else b"")
        elif name == helper.SHORTCUT_APPLY:
            QMetaObject.invokeMethod(harness, "apply")
        return True

    helper.invoke_kwin_shortcut = kwin_shortcut

    class NoLaunch:
        def __getattr__(self, name):
            raise AssertionError(f"a review reached subprocess.{name}")

    def files_of(root):
        return {p.relative_to(root).as_posix(): p.read_bytes() for p in sorted(root.rglob("*"))
                if p.is_file() and p.name != helper.REVIEW_LOCK}

    def snapshot():
        QMetaObject.invokeMethod(harness, "takeSnapshot")
        return json.loads(harness.property("lastSnapshot")), files_of(config_home), files_of(runtime)

    specs = ("org.kde.kate.desktop@left:1:DP-1", "org.kde.kate.desktop@right:1:DP-1",
             "org.kde.kate.desktop@left:1:eDP-1", "org.kde.kate.desktop@right:2:HDMI-9",
             "org.kde.kate.desktop@left:4:DP-1", "org.kde.kate.desktop@right:2:DP-1",
             "org.kde.kate.desktop@left:3:DP-1")
    ws = helper.validate_workspace_set({"name": "Desk", "id": "desk", "apps": [helper.parse_app_spec(s) for s in specs]})
    # The same slot twice, once on any display and once on DP-1.
    any_ws = helper.validate_workspace_set({"name": "Any", "id": "any", "apps": [
        helper.parse_app_spec("org.kde.kate.desktop@left:1"), helper.parse_app_spec("org.kde.kate.desktop@left:1:DP-1")]})

    def review(label, which=ws):
        state, config_files, runtime_files = snapshot()
        raw_replies.clear()
        real_subprocess, helper.subprocess = helper.subprocess, NoLaunch()
        try:
            result, reason = helper.review_in_kwin(which, env)
        finally:
            helper.subprocess = real_subprocess
        state_after, config_after, runtime_after = snapshot()
        changed = sorted(k for k in state if state[k] != state_after[k])
        check(not changed, f"{scenario} {label}: the review changed {changed}: {state} -> {state_after}")
        check(config_after == config_files, f"{scenario} {label}: the review changed no config file")
        check(runtime_after == runtime_files, f"{scenario} {label}: the review left nothing in the runtime directory")
        lock = runtime / helper.REVIEW_LOCK
        check(not lock.exists() or lock.stat().st_size == 0, f"{scenario} {label}: the lock file stays empty")
        text = json.dumps(result).encode() + b"".join(raw_replies)
        check(b"secret-notes" not in text and b"0b9d8c1e" not in text,
              f"{scenario} {label}: no window title or id leaves KWin")
        return result, reason

    def kept_reviews():
        QMetaObject.invokeMethod(harness, "takeReviews")
        return json.loads(harness.property("lastReviews") or "[]")

    def latest_review():
        kept = kept_reviews()
        return kept[-1] if kept else {}

    def where(slot):
        return [[c["display"], c["desktop"], c["x"], c["y"], c["width"], c["height"], c["state"]]
                for c in slot["candidates"]]

    def window_id(n):
        return "{0b9d8c1e-5a2f-4c3b-9e7d-00000000000%d}" % n

    def tiling(slots, indices):
        return [slots[i]["target"]["tiling"] for i in indices] if len(slots) > max(indices) else None

    settle(1300)
    result, reason = review("distinct")
    check(result is not None, f"{scenario}: the review is answered, got {reason}")
    slots = result["slots"] if result else []
    check([s["status"] for s in slots]
          == ["elsewhere", "elsewhere", "placed", "unavailable", "unavailable", "elsewhere", "elsewhere"],
          f"{scenario}: slot statuses, got {[s['status'] for s in slots]}")
    if len(slots) == 7:
        others = [["DP-1", 2, 0, 0, 100, 100, "fullscreen"], ["DP-1", None, 50, 50, 50, 50, "multi-desktop"],
                  ["DP-1", 2, 0, 50, 50, 50, "held"]]
        expected = [["eDP-1", 1, 50, 0, 50, 100, "movable"], *others, ["DP-1", 1, 0, 0, 25, 100, "tiled"],
                    ["DP-1", 1, 25, 0, 25, 50, "keep-above"]]
        for index in (0, 1, 3, 4, 5, 6):
            check(where(slots[index]) == expected, f"{scenario}: slot {index} offers {where(slots[index])}")
        handles = [c["handle"] for c in slots[0]["candidates"]]
        check(all(handles[i] for i in (0, 4)) and not any(handles[i] for i in (1, 2, 3, 5)),
              f"{scenario}: only the movable and the tiled window get handles, got {handles}")
        for index in (1, 5, 6):
            check([c["handle"] for c in slots[index]["candidates"]] == handles,
                  f"{scenario}: a window keeps its handle across slots")
        for index in (3, 4):
            check(not any(c["handle"] for c in slots[index]["candidates"]),
                  f"{scenario}: an unavailable slot hands out nothing")
        check([[s["target"]["displayAvailable"], s["target"]["desktopAvailable"]] for s in slots[2:5]]
              == [[True, True], [False, True], [True, False]], f"{scenario}: missing display and desktop are told apart")
        # Desktop 2 saves Dwindle and desktop 3 Columns; desktop 1 floats.
        check(tiling(slots, (0, 1, 2, 5, 6))
              == {"stock": [False] * 5, "transient": [False, False, False, True, False],
                  "full": [False, False, False, True, True]}[lane],
              f"{scenario}: saved layouts tile only where this KWin can, got {tiling(slots, (0, 1, 2, 5, 6))}")
        check(slots[2]["candidates"] == [], f"{scenario}: the placed slot, on the 1.5 scale display, offers nothing")
        latest = latest_review()
        check(latest.get("token") == result["token"] and latest.get("setId") == "desk",
              f"{scenario}: KWin keeps the review it answered")
        check(latest.get("handles") == {handles[0]: window_id(2), handles[4]: window_id(7)},
              f"{scenario}: the handles name the movable and the tiled window in KWin only, got {latest.get('handles')}")

    harness.setProperty("arrangement", "identical")
    settle(300)
    result, reason = review("identical")
    slots = result["slots"] if result else []
    check(len(slots) == 7 and [c["state"] for c in slots[0]["candidates"]]
          == ["indistinguishable", "fullscreen", "multi-desktop", "held", "indistinguishable", "keep-above"]
          and not any(c["handle"] for s in slots for c in s["candidates"]),
          f"{scenario}: two editors at one place are offered without handles, got {slots[:1]}")
    check(latest_review().get("handles") == {}, f"{scenario}: KWin keeps no handle for them")

    # The editor on DP-1 comes first in stacking order: the slot on any display takes the other.
    harness.setProperty("arrangement", "displays")
    settle(300)
    result, reason = review("displays", any_ws)
    slots = result["slots"] if result else []
    check([s["status"] for s in slots] == ["placed", "placed"],
          f"{scenario}: a slot naming DP-1 keeps the window on DP-1, got {[s['status'] for s in slots]}")

    # An Open of the same set, still waiting for its launches: its slots are Waiting.
    harness.setProperty("arrangement", "distinct")
    settle(300)
    _matched, acked, _missing = helper.apply_plan_in_kwin(ws, False, env)
    check(acked, f"{scenario}: the Open was acknowledged")
    result, reason = review("waiting")
    slots = result["slots"] if result else []
    check([s["status"] for s in slots]
          == ["waiting", "waiting", "placed", "unavailable", "unavailable", "waiting", "waiting"],
          f"{scenario}: slots of a pending Open wait, got {[s['status'] for s in slots]}")
    check(not any(c["handle"] for s in slots for c in s["candidates"]), f"{scenario}: nothing to choose while waiting")

    for _ in range(3):
        last, _reason = review("repeat")
    kept = kept_reviews()
    check(0 < len(kept) <= 4 and last is not None and kept[-1]["token"] == last["token"],
          f"{scenario}: KWin keeps the newest few reviews, got {len(kept)}")

    if lane != "stock":
        # Tile Workspace on DP-1, desktop 1, activity act-1.
        harness.setProperty("arrangement", "session")
        settle(300)
        QMetaObject.invokeMethod(harness, "tileWorkspace")
        settle(400)
        state = tiler_state()
        if lane == "transient":
            # A session for that view alone: it tiles there, not on eDP-1 or in another
            # activity; a slot on any display sees it.
            check(state.get("active") and [state.get("output"), state.get("desktop"), state.get("activity")]
                  == ["DP-1", "desk-1", "act-1"] and state.get("layouts") == ["floating", "dwindle", "columns"],
                  f"{scenario}: the session runs on DP-1, desk-1, act-1, got {state}")
            here, away = [True, True, False], [False, False, False]
        else:
            # Full saves the layout for the whole desktop: every display and activity tiles it.
            check(not state.get("active") and state.get("layouts") == ["master-stack", "dwindle", "columns"],
                  f"{scenario}: Tile Workspace saves desktop 1's layout, got {state}")
            here, away = [True, True, True], [True, True, True]
        result, reason = review("tiled")
        slots = result["slots"] if result else []
        check(tiling(slots, (0, 1, 2)) == here, f"{scenario}: tiling after Tile Workspace, got {tiling(slots, (0, 1, 2))}")
        result, reason = review("tiled, any display", any_ws)
        slots = result["slots"] if result else []
        check(tiling(slots, (0, 1)) == [True, True], f"{scenario}: a slot on any display sees it")
        harness.setProperty("activity", "act-2")
        settle(300)
        result, reason = review("another activity")
        slots = result["slots"] if result else []
        check(tiling(slots, (0, 1, 2)) == away, f"{scenario}: tiling in act-2, got {tiling(slots, (0, 1, 2))}")
        print(f"{scenario}: the tiler in act-2: {tiler_state()}")
        harness.setProperty("activity", "act-1")
        settle(300)

    if lane == "stock":
        ipc = runtime / helper.REVIEW_FILE

        def request(nonce, ttl_ms):
            expires = int(time.time() * 1000) + ttl_ms
            payload = helper.review_payload(ws, helper.review_apps(ws, env), nonce, expires)
            helper.write_ipc_section(ipc, "Review", {"Nonce": nonce, "Payload": payload})
            return expires

        def section():
            return helper.read_ipc_sections(ipc).get("Review", {}) if ipc.exists() else None

        # The action runs three times for one request: one review, one answer.
        kept_before = [r["token"] for r in kept_reviews()]
        kwin["times"] = 3
        result, reason = review("invoked three times")
        kwin["times"] = 1
        kept = kept_reviews()
        check(result is not None and [r["token"] for r in kept] == (kept_before + [result["token"]])[-4:],
              f"{scenario}: a repeated invocation adds one review and evicts no other, got {len(kept)} after "
              f"{len(kept_before)}")
        check(len(raw_replies) == 3 and raw_replies[0] != b"" and raw_replies.count(raw_replies[0]) == 3,
              f"{scenario}: the repeated invocations leave the first answer as it was")

        # KWin runs the action only after the request expired: no answer, no review, a timeout.
        kept_before = [r["token"] for r in kept_reviews()]
        kwin["delay"] = 1.1
        result, reason = review("invoked late")
        kwin["delay"] = 0.0
        check(result is None and reason == "timeout", f"{scenario}: an expired request is not answered, got {reason}")
        check([r["token"] for r in kept_reviews()] == kept_before, f"{scenario}: an expired request adds no review")
        # It runs once more after the helper removed the request: nothing comes back.
        QMetaObject.invokeMethod(harness, "review")
        check(not ipc.exists() and [r["token"] for r in kept_reviews()] == kept_before,
              f"{scenario}: an invocation after the helper gave up writes nothing")
        # Asked again, the review is answered once.
        result, reason = review("retried")
        check(result is not None and [r["token"] for r in kept_reviews()] == (kept_before + [result["token"]])[-4:],
              f"{scenario}: the retried review adds one review, got {reason}")

        # The request expires while KWin reads the windows: it is not answered.
        kept_before = [r["token"] for r in kept_reviews()]
        request("1" * 24, 600)
        harness.setProperty("stallMs", 900)
        started = time.monotonic()
        QMetaObject.invokeMethod(harness, "review")
        stalled = time.monotonic() - started
        check(stalled >= 0.85, f"{scenario}: the work area read stalled the review, took {stalled:.2f}s")
        check("Reply" not in (section() or {}) and [r["token"] for r in kept_reviews()] == kept_before,
              f"{scenario}: a request that expired during the review gets no answer and no review")
        ipc.unlink()

        # Whether KWin's settings reread a request file of the size and modification time of the
        # file it last wrote. Either way it may answer only the request the file holds.
        expires = request("2" * 24, 800)
        QMetaObject.invokeMethod(harness, "review")
        check((section() or {}).get("ReplyNonce") == "2" * 24, f"{scenario}: a fresh request is answered")
        reply_stat = ipc.stat()
        reply_bytes = ipc.read_bytes()

        def forge(nonce, mtime_ns):
            lines = []
            for line in reply_bytes.split(b"\n"):
                if line.startswith(b"Nonce=") or line.startswith(b"Payload="):
                    line = line.replace(b"2" * 24, nonce.encode())
                if line.startswith(b"Payload="):
                    line = line.replace(str(expires).encode(), str(int(time.time() * 1000) + 800).encode())
                lines.append(line)
            data = b"\n".join(lines)
            check(len(data) == len(reply_bytes), f"{scenario}: the forged request has the size of the answer")
            ipc.write_bytes(data)
            os.utime(ipc, ns=(reply_stat.st_atime_ns, mtime_ns))
            return data

        outcomes = {}
        for label, nonce, mtime_ns in (("same size and time", "3" * 24, reply_stat.st_mtime_ns),
                                       ("same size, a second later", "4" * 24, reply_stat.st_mtime_ns + 1_000_000_000)):
            kept_before = [r["token"] for r in kept_reviews()]
            written = forge(nonce, mtime_ns)
            QMetaObject.invokeMethod(harness, "review")
            after = section() or {}
            kept = kept_reviews()
            if after.get("ReplyNonce") == nonce:
                outcomes[label] = "reread and answered"
                check(len(kept) > 0 and kept[-1].get("nonce") == nonce and kept[-1]["token"] not in kept_before,
                      f"{scenario} {label}: the answer is the file's own request's")
            elif ipc.read_bytes() == written and [r["token"] for r in kept] == kept_before:
                outcomes[label] = "kept its old reading and wrote nothing"
            else:
                outcomes[label] = "wrote something else"
                check(False, f"{scenario} {label}: KWin answered another request: {after}")
        check(outcomes.get("same size, a second later") == "reread and answered",
              f"{scenario}: a newer request file is read, got {outcomes}")
        print(f"{scenario}: settings cache experiment: {outcomes}")

        # Answered, then removed by the helper, then invoked again while still fresh.
        kept_before = [r["token"] for r in kept_reviews()]
        ipc.unlink()
        QMetaObject.invokeMethod(harness, "review")
        check(not ipc.exists() and [r["token"] for r in kept_reviews()] == kept_before,
              f"{scenario}: an invocation after the request was removed writes nothing")

    # A script from before reviews never answers, and nothing moves.
    kwin["answering"] = False
    result, reason = review("no answer")
    check(result is None and reason == "timeout", f"{scenario}: an older script means unavailable, got {reason}")
    check(invoked.count(helper.SHORTCUT_APPLY) == 1 and helper.SHORTCUT_CAPTURE not in invoked
          and set(invoked) <= {helper.SHORTCUT_REVIEW, helper.SHORTCUT_APPLY},
          f"{scenario}: a review invokes the review action alone, got {invoked}")
    check(not harness.property("problem"), f"{scenario}: {harness.property('problem')}")

    harness.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"{scenario}: the script went without a throw, got {thrown}")
    if failures:
        sys.exit("\n".join("FAIL: " + f for f in failures))
    print(f"{scenario}: ok")
    sys.exit(0)

RETRY_LANES = {"workspace-set-retry": "stock", "workspace-set-retry-transient": "transient",
               "workspace-set-retry-full": "full"}
if len(sys.argv) == 3 and sys.argv[2] in RETRY_LANES:
    # Retries end to end: the real helper sends the moves and launches chosen from a review,
    # the real script checks each against the live state and carries out only those that still
    # hold. A declined choice, a timeout or an older script changes nothing; a move changes the
    # chosen window alone; a launch is approved for the helper to start and held, and nothing
    # is armed to move the window that later arrives.
    scenario = sys.argv[2]
    lane = RETRY_LANES[scenario]
    before = len(messages)
    loader = importlib.machinery.SourceFileLoader(
        "plasma_fusion_workspace_set", os.path.join(repo, "packages", "workspacesets", "plasma-fusion-workspace-set"))
    helper = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    sys.modules[loader.name] = helper
    loader.exec_module(helper)
    config_home = Path(os.environ["XDG_CONFIG_HOME"])
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    env = {"HOME": str(config_home), "XDG_CONFIG_HOME": str(config_home), "XDG_DATA_HOME": str(config_home),
           "XDG_DATA_DIRS": str(config_home), "XDG_RUNTIME_DIR": str(runtime)}
    (config_home / "plasmafusion-layouts.ini").write_text("[DesktopLayouts]\ndesk-2=dwindle\ndesk-3=columns\n",
                                                          encoding="utf-8")
    retry_component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(here, "workspace-sets-review-harness.qml")))
    harness = retry_component.createWithInitialProperties({"lane": lane})
    if harness is None or harness.property("problem") or harness.property("script") is None:
        sys.exit(f"FAIL {scenario}: " + (harness.property("problem") if harness is not None
                                         else "; ".join(e.toString() for e in retry_component.errors())))

    def settle(ms):
        QTimer.singleShot(ms, app.quit)
        app.exec()

    def call(name):
        QMetaObject.invokeMethod(harness, name)

    edits = [0]

    def edit(**change):
        edits[0] += 1
        harness.setProperty("edit", json.dumps(dict(change, seq=edits[0])))
        settle(300)

    def restore():
        call("arrange")
        settle(300)

    invoked = []
    kwin = {"answering": True, "delay": 0.0}
    raw_replies = []

    def kwin_shortcut(name, _env):
        invoked.append(name)
        if name in (helper.SHORTCUT_REVIEW, helper.SHORTCUT_RETRY) and kwin["answering"]:
            time.sleep(kwin["delay"])
            review_action = name == helper.SHORTCUT_REVIEW
            call("review" if review_action else "retry")
            ipc = runtime / (helper.REVIEW_FILE if review_action else helper.RETRY_FILE)
            raw_replies.append(ipc.read_bytes() if ipc.exists() else b"")
        elif name == helper.SHORTCUT_APPLY:
            call("apply")
        return True

    helper.invoke_kwin_shortcut = kwin_shortcut

    class NoLaunch:
        def __getattr__(self, name):
            raise AssertionError(f"a retry exchange reached subprocess.{name}")

    def files_of(root):
        return {p.relative_to(root).as_posix(): p.read_bytes() for p in sorted(root.rglob("*"))
                if p.is_file() and p.name not in (helper.REVIEW_LOCK, helper.RETRY_LOCK)}

    def snapshot():
        call("takeSnapshot")
        return json.loads(harness.property("lastSnapshot")), files_of(config_home), files_of(runtime)

    def tiler_state():
        call("takeTiler")
        return json.loads(harness.property("lastTiler") or "{}")

    def window_id(n):
        return "{0b9d8c1e-5a2f-4c3b-9e7d-00000000000%d}" % n

    def frame_of(n):
        state, _config, _runtime = snapshot()
        found = [w for w in state["windows"] if w["id"] == window_id(n)]
        return [found[0]["frame"], found[0]["output"], found[0]["desktops"]] if found else None

    specs = ("org.kde.kate.desktop@left:1:DP-1", "org.kde.kate.desktop@right:1:DP-1",
             "org.kde.dolphin.desktop@left:1:eDP-1", "org.kde.kate.desktop@left:2:DP-1")
    rws = helper.validate_workspace_set({"name": "Desk", "id": "desk", "apps": [helper.parse_app_spec(s) for s in specs]})

    def review(which=rws):
        result, reason = helper.review_in_kwin(which, env)
        check(result is not None, f"{scenario}: the review is answered, got {reason}")
        check("act-1" not in json.dumps(result) and "act-2" not in json.dumps(result),
              f"{scenario}: no activity leaves KWin")
        return result or {"token": "", "slots": []}

    def switch_activity(name):
        harness.setProperty("activity", name)
        settle(200)

    def handles():
        call("takeReviews")
        kept = json.loads(harness.property("lastReviews") or "[]")
        latest = kept[-1]["handles"] if kept else {}
        return {int(window[len(window_id(0)) - 2:-1]): handle for handle, window in latest.items()}

    def outcome(index, action, result, reason=None):
        return {"index": index, "action": action, "outcome": result, "reason": reason}

    def retry(label, token, moves=(), launches=(), which=rws, changes=()):
        """One retry through the helper. Only the windows numbered in `changes` may change, and
        only where they are; nothing else may, and nothing is left in the runtime directory."""
        state, config_files, runtime_files = snapshot()
        raw_replies.clear()
        real_subprocess, helper.subprocess = helper.subprocess, NoLaunch()
        try:
            results, reason = helper.retry_in_kwin(which, token, list(moves), list(launches), env)
        finally:
            helper.subprocess = real_subprocess
        state_after, config_after, runtime_after = snapshot()
        rest = {k: v for k, v in state.items() if k not in ("windows", "sentTo")}
        rest_after = {k: v for k, v in state_after.items() if k not in ("windows", "sentTo")}
        changed = sorted(k for k in rest if rest[k] != rest_after.get(k))
        check(not changed, f"{scenario} {label}: the retry changed {changed}: {rest} -> {rest_after}")
        check(changes or state["sentTo"] == state_after["sentTo"], f"{scenario} {label}: no window went to another display")
        moved = {window_id(n) for n in changes}
        where = ("frame", "requested", "output", "desktops")
        check(len(state["windows"]) == len(state_after["windows"]), f"{scenario} {label}: the same windows")
        for w0, w1 in zip(state["windows"], state_after["windows"]):
            keep = [k for k in w0 if w0["id"] not in moved or k not in where]
            check({k: w0[k] for k in keep} == {k: w1[k] for k in keep},
                  f"{scenario} {label}: window {w0['id'][-3:]} changed: {w0} -> {w1}")
        check(config_after == config_files, f"{scenario} {label}: the retry changed no config file")
        check(runtime_after == runtime_files, f"{scenario} {label}: the retry left nothing in the runtime directory")
        text = json.dumps(results).encode() + b"".join(raw_replies)
        check(b"secret-notes" not in text and b"0b9d8c1e" not in text and b"act-1" not in text and b"act-2" not in text,
              f"{scenario} {label}: no window title, window id or activity leaves KWin")
        return results, reason

    settle(1300)
    first = review()
    token = first["token"]
    check([s["status"] for s in first["slots"]] == ["elsewhere", "elsewhere", "missing", "elsewhere"],
          f"{scenario}: slot statuses, got {[s['status'] for s in first['slots']]}")
    check([s["target"]["tiling"] for s in first["slots"]]
          == {"stock": [False] * 4, "transient": [False, False, False, True], "full": [False, False, False, True]}[lane],
          f"{scenario}: only desktop 2's saved Dwindle tiles, where this KWin can")
    h = handles()
    check(set(h) == {1, 2, 7}, f"{scenario}: the two plain editors and the tiled one have handles, got {sorted(h)}")
    first_move = (0, h.get(1, ""))

    # Each change between the review and the retry declines the move and changes nothing.
    for label, change, reason in (
        ("moved by hand", {"frame": [1950, 10, 600, 700]}, "window-changed"),
        ("full screen", {"fullScreen": True}, "fullscreen"),
        ("minimized", {"minimized": True}, "minimized"),
        ("kept above", {"keepAbove": True}, "keep-above"),
        ("held by a rule", {"moveable": False}, "held"),
        ("on every desktop", {"onAllDesktops": True}, "window-changed"),
        ("taken by tiling", {"tile": {"transient": True}}, "tiling"),
        # It is on eDP-1 and its slot on DP-1: KWin must say it may leave its display.
        ("cannot leave its display", {"moveableAcrossScreens": False}, "held"),
        ("may or may not leave its display", {"moveableAcrossScreens": None}, "held"),
        ("maximized, cannot leave its display", {"maximizeMode": 3, "moveableAcrossScreens": False}, "held"),
        ("joined another activity", {"activities": ["act-1", "act-2"]}, "window-changed"),
    ):
        edit(window=0, set=change)
        results, why = retry(label, token, [first_move])
        check(results == [outcome(0, "move", "declined", reason)], f"{scenario} {label}: got {results or why}")
        restore()

    # In another activity the choices made in this one apply to nothing: windows on every
    # activity stay, and the missing app does not start.
    switch_activity("act-2")
    results, why = retry("another activity", token, [first_move], [2])
    check(results == [outcome(0, "move", "declined", "activity-changed"), outcome(2, "launch", "declined", "activity-changed")],
          f"{scenario}: a review from another activity, got {results or why}")
    switch_activity("act-1")

    results, why = retry("a tiled window", token, [(0, h.get(7, ""))])
    check(results == [outcome(0, "move", "declined", "tiling")], f"{scenario}: a tiled window stays, got {results or why}")
    results, why = retry("a handle for another slot", token, [(2, h.get(1, ""))])
    check(results == [outcome(2, "move", "declined", "not-offered")], f"{scenario}: got {results or why}")

    # The saved display is gone: no other display stands in for it.
    edit(screens=["eDP-1"])
    results, why = retry("display gone", token, [(1, h.get(2, ""))])
    check(results == [outcome(1, "move", "declined", "unavailable")], f"{scenario}: display gone, got {results or why}")
    edit(screens=["DP-1", "eDP-1"])

    if lane != "stock":
        results, why = retry("a slot that tiles", token, [(3, h.get(1, ""))])
        check(results == [outcome(3, "move", "declined", "tiling")], f"{scenario}: no move into tiling, got {results or why}")
        check(tiler_state().get("layouts") == ["floating", "dwindle", "columns"], f"{scenario}: no layout changed")

    resaved = helper.validate_workspace_set({"name": "Desk", "id": "desk", "apps": [
        helper.parse_app_spec(s) for s in (*specs[:3], "org.kde.kate.desktop@right:2:DP-1")]})
    results, why = retry("set saved again", token, [first_move], [2], which=resaved)
    check(results == [outcome(0, "move", "declined", "set-changed"), outcome(2, "launch", "declined", "set-changed")],
          f"{scenario}: a set saved again since the review, got {results or why}")
    results, why = retry("unknown review", "f" * 24, [first_move], [2])
    check(results == [outcome(0, "move", "declined", "expired"), outcome(2, "launch", "declined", "expired")],
          f"{scenario}: an unknown review, got {results or why}")

    # An Open of the set waits for its apps: neither a move nor a launch for its slots.
    _matched, acked, _missing = helper.apply_plan_in_kwin(rws, False, env)
    check(acked, f"{scenario}: the Open was acknowledged")
    results, why = retry("pending open", token, [first_move], [2])
    check(results == [outcome(0, "move", "declined", "waiting"), outcome(2, "launch", "declined", "waiting")],
          f"{scenario}: a pending Open, got {results or why}")
    call("clearPending")

    # KWin runs the action only after the request expired: no answer, no change, no hold.
    kwin["delay"] = 1.1
    results, why = retry("too late", token, [first_move], [2])
    kwin["delay"] = 0.0
    check(results is None and why == "timeout", f"{scenario}: an expired request is not carried out, got {results or why}")

    # A slow read during an active retry must leave no reply or phantom hold.
    harness.setProperty("retryStallMs", 1100)
    results, why = retry("expiry during launch assessment", token, [], [2])
    harness.setProperty("retryStallMs", 0)
    call("takeRetries")
    check(results is None and why == "timeout" and not json.loads(harness.property("lastRetries"))["launches"],
          f"{scenario}: no late approval or hold after a slow window read")
    # Both decisions need a fresh view. Approval must not read it again after the expiry check.
    results, why = retry("single view", token, [], [0])
    one_view = harness.property("retryAreaReads")
    check(results == [outcome(0, "launch", "declined", "not-offered")] and one_view > 0,
          f"{scenario}: measured the live window read for a launch, got {results or why}, {one_view} area reads")

    # A launch is approved once and then held; nothing waits to move the app's window.
    results, why = retry("launch", token, [], [2])
    check(results == [outcome(2, "launch", "approved")], f"{scenario}: the missing app may start, got {results or why}")
    check(harness.property("retryAreaReads") == one_view,
          f"{scenario}: approval reused the checked view ({one_view} reads, got {harness.property('retryAreaReads')})")
    approved = [results]
    results, why = retry("launch again", token, [], [2])
    check(results == [outcome(2, "launch", "declined", "waiting")], f"{scenario}: no second launch, got {results or why}")
    approved.append(results)
    launch_count_for_pending = sum(r == [outcome(2, "launch", "approved")] for r in approved[1:])
    check(launch_count_for_pending == 0, f"{scenario}: launch_count_for_pending == 0")
    check([s["status"] for s in review()["slots"]][2] == "waiting", f"{scenario}: the slot waits for its app")
    switch_activity("act-2")
    check([s["status"] for s in review()["slots"]][2] == "missing", f"{scenario}: the launch is held in its own activity only")
    switch_activity("act-1")
    edit(add=["org.kde.dolphin", 9, "eDP-1", 1, 2000, 100, 500, 400])
    settle(300)
    check(frame_of(9) == [[2000, 100, 500, 400], "eDP-1", ["desk-1"]], f"{scenario}: the app's window stays where it opened")
    results, why = retry("the app arrived", token, [], [2])
    check(results == [outcome(2, "launch", "declined", "not-missing")], f"{scenario}: got {results or why}")
    arrived = review()["slots"]
    check(arrived[2]["status"] == "elsewhere" and arrived[2]["candidates"][0]["handle"],
          f"{scenario}: the arrived window is offered for a move, not moved, got {arrived[2]}")

    # Two editors, one slot each: those two windows move, nothing else.
    results, why = retry("two editors", token, [(0, h.get(1, "")), (1, h.get(2, ""))], changes=(1, 2))
    check(results == [outcome(0, "move", "moved"), outcome(1, "move", "moved")], f"{scenario}: got {results or why}")
    check([frame_of(1), frame_of(2)] == [[[0, 0, 960, 1044], "DP-1", ["desk-1"]], [[960, 0, 960, 1044], "DP-1", ["desk-1"]]],
          f"{scenario}: each editor in its slot, got {[frame_of(1), frame_of(2)]}")
    results, why = retry("the same again", token, [(0, h.get(1, "")), (1, h.get(2, ""))])
    check(results == [outcome(0, "move", "declined", "placed"), outcome(1, "move", "declined", "placed")],
          f"{scenario}: a repeated request moves nothing more, got {results or why}")
    check([s["status"] for s in review()["slots"]][:2] == ["placed", "placed"], f"{scenario}: both slots placed")

    # Minimized in its slot, a window neither places it nor can be chosen.
    edit(window=0, set={"minimized": True})
    hidden = review()["slots"][0]
    check(hidden["status"] == "elsewhere" and 1 not in handles()
          and any(c["state"] == "minimized" and c["handle"] is None for c in hidden["candidates"]),
          f"{scenario}: a minimized window is listed without a handle, got {hidden}")
    edit(window=0, set={"minimized": False})
    check([s["status"] for s in review()["slots"]][:2] == ["placed", "placed"], f"{scenario}: placed again once restored")

    # A closed window's handle passes to no other window, not even one in the same place.
    edit(add=["org.kde.kate", 11, "DP-1", 1, 100, 100, 500, 500])
    fresh = review()
    late = handles().get(11, "")
    check(late != "", f"{scenario}: the new editor is offered for desktop 2's slot")
    if lane == "stock":
        # A window that may not leave its display still moves on it, here to desktop 2.
        edit(window=9, set={"moveableAcrossScreens": False})
        fresh = review()
        late = handles().get(11, "")
        results, why = retry("stays on its display", fresh["token"], [(3, late)], changes=(11,))
        check(results == [outcome(3, "move", "moved")], f"{scenario}: a move on the window's own display, got {results or why}")
        check(frame_of(11) == [[0, 0, 960, 1044], "DP-1", ["desk-2"]], f"{scenario}: in its slot, got {frame_of(11)}")
    # The harness's ninth and tenth windows are the dolphin and this editor.
    edit(close=9)
    edit(add=["org.kde.kate", 12, "DP-1", 1, 100, 100, 500, 500])
    results, why = retry("closed window", fresh["token"], [(3, late)])
    check(results == [outcome(3, "move", "declined", "window-gone")], f"{scenario}: got {results or why}")

    if lane == "transient":
        # A tiling session on DP-1, desktop 1: its slots tile, so nothing moves into them.
        harness.setProperty("arrangement", "session")
        settle(300)
        call("tileWorkspace")
        settle(400)
        session_review = review()
        check([s["target"]["tiling"] for s in session_review["slots"]][:2] == [True, True],
              f"{scenario}: the session's view tiles")
        # The session's master fills the left slot; the plain editor is offered for the right one.
        check([s["status"] for s in session_review["slots"]][:2] == ["placed", "elsewhere"],
              f"{scenario}: the session's slots, got {[s['status'] for s in session_review['slots']]}")
        results, why = retry("tiling session", session_review["token"], [(1, handles().get(1, ""))])
        check(results == [outcome(1, "move", "declined", "tiling")], f"{scenario}: got {results or why}")

    call("takeRetries")
    kept = json.loads(harness.property("lastRetries") or "{}")
    check(0 < len(kept.get("answered", [])) <= 4 and len(kept.get("launches", [])) == 1,
          f"{scenario}: KWin keeps a few answered requests and the one launch it held, got {kept}")

    # Two slots of one app, both launched: the first window to arrive ends one wait, and once
    # it is moved into the left slot the right one still waits, so no third launch is approved.
    edit(close=8)  # the dolphin that arrived earlier
    pair = helper.validate_workspace_set({"name": "Pair", "id": "pair", "apps": [helper.parse_app_spec(s) for s in (
        "org.kde.dolphin.desktop@left:1:eDP-1", "org.kde.dolphin.desktop@right:1:eDP-1")]})

    def pair_statuses():
        return [s["status"] for s in review(pair)["slots"]]

    # KWin keeps the newest 4 reviews: this one stays among them until the third launch.
    first_pair = review(pair)
    pair_token = first_pair["token"]
    check([s["status"] for s in first_pair["slots"]] == ["missing", "missing"], f"{scenario}: both of the pair's slots are missing")
    results, why = retry("the pair launched", pair_token, [], [0, 1], which=pair)
    check(results == [outcome(0, "launch", "approved"), outcome(1, "launch", "approved")], f"{scenario}: got {results or why}")
    now_pair = pair_statuses()
    check(now_pair == ["waiting", "waiting"], f"{scenario}: both wait, got {now_pair}")
    edit(add=["org.kde.dolphin", 13, "eDP-1", 1, 2600, 100, 400, 300])
    arrived = review(pair)
    check([s["status"] for s in arrived["slots"]] == ["elsewhere", "waiting"],
          f"{scenario}: one arrival ends one wait, got {[s['status'] for s in arrived['slots']]}")
    results, why = retry("the arrival moved", arrived["token"], [(0, handles().get(13, ""))], which=pair, changes=(13,))
    check(results == [outcome(0, "move", "moved")], f"{scenario}: got {results or why}")
    now_pair = pair_statuses()
    check(now_pair == ["placed", "waiting"], f"{scenario}: placed on the left, the right still waits, got {now_pair}")
    results, why = retry("a third launch", pair_token, [], [0, 1], which=pair)
    check(results == [outcome(0, "launch", "declined", "placed"), outcome(1, "launch", "declined", "waiting")],
          f"{scenario}: no third launch, got {results or why}")
    edit(add=["org.kde.dolphin", 14, "eDP-1", 1, 2600, 100, 400, 300])
    now_pair = pair_statuses()
    check(now_pair == ["placed", "elsewhere"], f"{scenario}: the second arrival ends the other wait, got {now_pair}")
    edit(close=12)  # the second arrival (window 14)
    now_pair = pair_statuses()
    check(now_pair == ["placed", "missing"], f"{scenario}: closing an arrival cannot revive its wait, got {now_pair}")
    call("takeRetries")
    check(len(json.loads(harness.property("lastRetries") or "{}").get("launches", [])) == 3,
          f"{scenario}: three launches held in all")

    # Three earlier approvals still count. The second batch has room for nine of ten apps.
    # Reaching the limit must not remove a hold from a different set.
    earlier = json.loads(harness.property("lastRetries"))["launches"]
    for size, available in ((12, 12), (10, 9)):
        batch = helper.validate_workspace_set({
            "name": f"Batch {size}", "id": f"batch-{size}",
            "apps": [helper.parse_app_spec(f"batch-{size}-{i}.desktop@left:1:eDP-1") for i in range(size)],
        })
        batch_token = review(batch)["token"]
        results, why = retry("fill launch holds", batch_token, [], range(size), which=batch)
        expected = [outcome(i, "launch", "approved") for i in range(available)]
        if size > available:
            expected.append(outcome(available, "launch", "declined", "launch-limit"))
        check(results == expected, f"{scenario}: launch capacity, got {results or why}")
    call("takeRetries")
    holds = json.loads(harness.property("lastRetries"))["launches"]
    check(len(holds) == 24 and holds[:len(earlier)] == earlier, f"{scenario}: earlier holds survive a full batch")

    # A script from before retries never answers, and nothing changes.
    kwin["answering"] = False
    results, why = retry("no answer", token, [first_move], [2])
    check(results is None and why == "timeout", f"{scenario}: an older script means unavailable, got {why}")
    check(helper.SHORTCUT_CAPTURE not in invoked
          and set(invoked) <= {helper.SHORTCUT_REVIEW, helper.SHORTCUT_RETRY, helper.SHORTCUT_APPLY},
          f"{scenario}: only the review, retry and one Open action, got {sorted(set(invoked))}")
    check(not harness.property("problem"), f"{scenario}: {harness.property('problem')}")

    harness.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"{scenario}: the script went without a throw, got {thrown}")
    if failures:
        sys.exit("\n".join("FAIL: " + f for f in failures))
    print(f"{scenario}: ok")
    sys.exit(0)

if len(sys.argv) == 3 and sys.argv[2].startswith("desktop-layout-"):
    scenario = sys.argv[2]
    before = len(messages)
    if scenario == "desktop-layout-workspace-dwindle":
        config_dir = Path(os.environ["XDG_CONFIG_HOME"])
        config_dir.mkdir(parents=True, exist_ok=True)
        (config_dir / "plasmafusion-layouts.ini").write_text("[DesktopLayouts]\n12=dwindle\n")
    instance = run_harness({"scenario": scenario})
    for problem in list(instance.property("problems").toVariant() or []):
        failures.append(str(problem))
    instance.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    app.processEvents()
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, f"{scenario}: the script went without a throw, got {thrown}")
    if failures:
        sys.exit("\n".join(failures))
    print(f"{scenario}: ok")
    sys.exit(0)


harness = run_harness()
teardowns = sum("tiling: off (native teardown)" in message for message in messages)

problems = list(harness.property("problems").toVariant() or [])
facade_calls = list(harness.property("facadeCalls").toVariant() or [])
for problem in problems:
    failures.append(str(problem))

counts = {}
snapshot = harness.property("snapshot")
snapshot = snapshot.toVariant() if hasattr(snapshot, "toVariant") else snapshot
for key in ("createTile", "admitTile", "releaseTile", "registerProvider", "trackWindow"):
    counts[key] = (snapshot or {}).get(key)
# Seven accepted sessions (toggle, post-teardown toggle, teardown-proof toggle, the session whose
# admission lands the master, the first-desktop session, the invoked-view toggle, the
# ignored-member toggle) plus one refused create and one tree whose admission was refused; eight
# admissions, one of them refused; six releases (the run's own un-toggles, the invocation's
# teardown included, and the refused admission's tree - the native teardown releases nothing,
# the last session is left standing for the settle pass, and the destruction-time untoggle is
# outside the snapshot). Seven windows tracked: the three open at the start and the four the
# script saw open (the second desktop's master appears only as the tiler's target).
check(counts.get("registerProvider") == 1, "registerProvider once")
check(counts.get("createTile") == 9, "createTile nine times (7 sessions + 1 refused + 1 refused admission), got %s" % counts.get("createTile"))
check(counts.get("admitTile") == 8, "admitTile eight times, got %s" % counts.get("admitTile"))
check(counts.get("releaseTile") == 6, "releaseTile six times, got %s" % counts.get("releaseTile"))
check(counts.get("trackWindow") == 7, "trackWindow for the seven windows, got %s" % counts.get("trackWindow"))
# The mock's releaseTile reports the tree's end before it returns, as the compositor's does. The
# untoggle has ended its session by then: the run has one native teardown (the scenario that
# ends the tree behind the script's back), not one more for every release the script asked for.
check(teardowns == 1, "one native teardown in the run, got %s" % teardowns)

# Invariant 7, the ignore policy and the float record, after the settling pass fired: the only
# records are the live-joined windows' saved floats (c, d and g at their open geometries) and
# the master's own floating frame, recorded by its first toggle (the native layer admits a
# window from the place the memory has for its app) - never a cell or the tile's rectangle,
# nothing for the adopted stack windows, and nothing at all for the ignored app's second
# window (e) or the reflow-starved member's late cell commit (a).
recorded = [c for c in facade_calls if c["op"] == "record"]
expected_floats = {("c", 300, 500, 260, 260), ("d", 200, 300, 240, 200), ("g", 430, 150, 260, 300),
                   ("master", 40, 80, 620, 420)}
got_floats = {(c["window"], c["x"], c["y"], c["width"], c["height"]) for c in recorded}
check(got_floats == expected_floats,
      "only the joined windows' floats and the master's own were recorded (a cell, the tile, an ignored app and a late commit"
      " never were): got %s" % sorted(got_floats))

retire(harness, "first run")

# A second run against the facade of a fork build from before restoreWindow: the tiler stays off
# (it could start a session and never end it) and says so, and the placement memory keeps its
# native transport.
older = run_harness({"legacyFacade": True})
for problem in list(older.property("problems").toVariant() or []):
    failures.append("older facade: " + str(problem))
older_counts = older.property("snapshot")
older_counts = older_counts.toVariant() if hasattr(older_counts, "toVariant") else older_counts
check((older_counts or {}).get("createTile") == 0, "older facade: no tree was created")
check((older_counts or {}).get("trackWindow") == 3, "older facade: the three open windows were tracked natively")
check(any("the native facade has no restoreWindow" in message for message in messages),
      "older facade: the tiler said why it stays off")

retire(older, "older facade")

# A run against the facade of a fork build that restores but has neither floatingFrame nor
# settleWindow: the toggle records nothing of the window (the harness checks it), and a session
# starts and ends where the memory has the window's own place.
interim = run_harness({"interimFacade": True})
for problem in list(interim.property("problems").toVariant() or []):
    failures.append("interim facade: " + str(problem))
interim_counts = interim.property("snapshot")
interim_counts = interim_counts.toVariant() if hasattr(interim_counts, "toVariant") else interim_counts
check((interim_counts or {}).get("createTile") == 2 and (interim_counts or {}).get("admitTile") == 2
      and (interim_counts or {}).get("restoreWindow") == 1,
      "interim facade: one refused admission, one session started and restored, got %s" % interim_counts)
retire(interim, "interim facade")

for width_lane in ("master-stack", "dwindle", "older", "wide start"):
    before = len(messages)
    config.settings["MasterFraction"] = 0.7 if width_lane == "wide start" else 0.4
    width_run = run_harness({"scenario": "master-width", "widthLane": width_lane})
    for problem in list(width_run.property("problems").toVariant() or []):
        failures.append("master width (%s): %s" % (width_lane, problem))
    thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, "master width (%s): nothing threw, got %s" % (width_lane, thrown))
    retire(width_run, "master width (%s)" % width_lane)
config.settings["MasterFraction"] = 0.4

native_stack = run_harness({"nativeStackProbe": True})
for problem in list(native_stack.property("problems").toVariant() or []):
    failures.append("native stack: " + str(problem))
retire(native_stack, "native stack")

before = len(messages)
stack_open = run_harness({"scenario": "stack-open-settlement"})
for problem in list(stack_open.property("problems").toVariant() or []):
    failures.append("stack open settlement: " + str(problem))
journal = messages[before:]
check(not any("TypeError" in m or "ReferenceError" in m for m in journal),
      "stack open settlement: nothing threw")
check(not any("a member was moved by hand" in m for m in journal),
      "stack open settlement: the open timer and snapped commits did not detach a member")
retire(stack_open, "stack open settlement")

# Explicit policy selection through the real script: the view it acts on, launch and reflow,
# focus independence, manual detachment, the switch back, untoggle, closing and manually
# releasing the native anchor, and the provider's policy revisions.
before = len(messages)
dwindle = run_harness({"scenario": "dwindle"})
thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
check(not thrown, "dwindle: nothing threw, got %s" % thrown)
for problem in list(dwindle.property("problems").toVariant() or []):
    failures.append("dwindle: " + str(problem))
retire(dwindle, "dwindle")

# The native placement and refusal matrix with dwindle selected after every enable. Its one-shot
# reentry hooks fire in the enable pass, which lays out master/stack; reentry inside the
# selection's own pass is the next run's.
before = len(messages)
native_stack_dwindle = run_harness({"nativeStackProbe": True, "nativeStackPolicy": "dwindle"})
thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
check(not thrown, "native stack dwindle: nothing threw, got %s" % thrown)
for problem in list(native_stack_dwindle.property("problems").toVariant() or []):
    failures.append("native stack dwindle: " + str(problem))
retire(native_stack_dwindle, "native stack dwindle")

# Reentry inside the selection's own pass: a member minimized, then the anchor released, by the
# pass's first write. The outer pass stops, nothing stale lands, the provider moves once.
before = len(messages)
dwindle_reentry = run_harness({"scenario": "dwindle-reentry"})
thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
check(not thrown, "dwindle reentry: nothing threw, got %s" % thrown)
for problem in list(dwindle_reentry.property("problems").toVariant() or []):
    failures.append("dwindle reentry: " + str(problem))
retire(dwindle_reentry, "dwindle reentry")

# The frame-minimum rule through the real script: a member whose title bar makes its smallest
# frame taller than its cell gets no cell under either layout.
before = len(messages)
frame_minimum = run_harness({"scenario": "frame-minimum"})
thrown = [m for m in messages[before:] if "TypeError" in m or "ReferenceError" in m]
check(not thrown, "frame minimum: nothing threw, got %s" % thrown)
for problem in list(frame_minimum.property("problems").toVariant() or []):
    failures.append("frame minimum: " + str(problem))
retire(frame_minimum, "frame minimum")

# A run against a writer that refuses the provider registration as the fork does while another
# provider holds its slot or the writer is busy (a null QUuid's text): the memory stays disabled
# for the session and takes no other transport, and a toggle starts no tree. The harness checks
# the calls past the script's longest delayed call; the journal says the refusal once and never
# claims the registration.
before = len(messages)
refused_provider = run_harness({"scenario": "refused-provider"})
for problem in list(refused_provider.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
check(sum("the writer refused the provider registration" in message for message in journal) == 1,
      "refused-provider: the refusal was said once")
check(not any("registered as the placement provider" in message for message in journal),
      "refused-provider: a null UUID is not a registration")
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "refused-provider: a refused provider throws nothing, got %s" % thrown)
# Read again run_harness's 1.3 s after the run, which ends 2.5 s after its toggle: the
# registration is the only thing a refused provider asks of the writer, read-only calls included.
refused_calls = refused_provider.property("facadeCalls").toVariant() or []
refused_ops = [call.get("op") for call in refused_calls]
check(refused_ops == ["registerProvider"],
      "refused-provider: registerProvider is the only recorded facade call, got %s" % refused_ops)
refused_reads = [call.get("op") for call in refused_provider.property("readCalls").toVariant() or []]
check(not refused_reads, "refused-provider: a refused provider reads nothing of the writer, got %s"
      % refused_reads)
retire(refused_provider, "refused-provider")

# A writer with no answer for the memory's first read, as at load time before its snapshot is
# ready: the layout provider starts incapable and turns capable when the read retry finds the
# memory, one revision later; a toggle before that starts nothing (the harness checks).
late_memory = run_harness({"scenario": "late-memory"})
for problem in list(late_memory.property("problems").toVariant() or []):
    failures.append(str(problem))
retire(late_memory, "late-memory")

# The read side of the layout provider's pipeline on the real script: the wake shortcut, one read
# once the identity is ready, the wakes during a read coalesced, the shell side's bounds and the
# provider's own checks of every row, each failure, and the limit on an answer's length (the
# harness checks). A failed read and each of the eight malformed answers - one of them a
# well-formed answer one character over the limit - are said once each; the three reads that came
# back - one of them exactly the limit long - say what they found and how long they took; nothing
# throws.
before = len(messages)
read_pipeline = run_harness({"scenario": "read-pipeline"})
for problem in list(read_pipeline.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
check(sum("the bars' requests could not be read" in message for message in journal) == 1,
      "read-pipeline: a failed read is said once")
check(sum("the bars' requests came back malformed" in message for message in journal) == 8,
      "read-pipeline: each malformed answer is said once")
reads = call_lines(journal, READ_LINE, "layout provider: read ")
check(None not in reads and [read[:2] for read in reads] == [(2, 5)] * 3,
      "read-pipeline: each of the three reads that came back says what it found and how long it took, got %s" % reads)
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "read-pipeline: nothing threw, got %s" % thrown)
retire(read_pipeline, "read-pipeline")

# The publication side of the pipeline on the real script: the frames, each bar's own view and its
# changes, where and when they go, what is not written again, a short count and a failure (each
# confirming none of its frames), a new shell, the changes coalesced, and the retirement's offline
# frame before the name's release (the harness checks).
# Each publication that came back says once how many frames it carried, how many the shell wrote
# and how long it took; the failed one is said once, and so are the offline frames; the thirteen
# reads say what they found and how long they took; nothing throws.
before = len(messages)
publication = run_harness({"scenario": "publication"})
for problem in list(publication.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
published = call_lines(journal, PUBLISHED_LINE, "layout provider: published ")
counts = [line[:2] for line in published if line]
check(None not in published and counts == [(5, 4), (5, 5), (2, 2), (1, 1), (1, 1), (5, 5), (2, 2), (2, 2), (1, 1), (1, 1), (2, 2), (3, 3),
                  (3, 3), (1, 1), (1, 1), (1, 1), (1, 1)],
      "publication: each publication that came back before the retirement says its frames and what the shell wrote"
      " once, got %s" % counts)
check(sum("the bars' layout state could not be published" in message for message in journal) == 1,
      "publication: the failed publication is said once")
check(sum(message == "plasmafusion-placement: layout provider: sent 5 offline frame(s)" for message in journal) == 1,
      "publication: the offline frames are said once")
reads = call_lines(journal, READ_LINE, "layout provider: read ")
five, four = (4, 1), (3, 1)
check(None not in reads and [read[:2] for read in reads] == [five] * 3 + [four] + [five] * 6 + [four] + [five] * 2,
      "publication: each of the thirteen reads that came back says what it found and how long it took, got %s" % reads)
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "publication: nothing threw, got %s" % thrown)
check(not [message for message in journal if OVER_LINE.fullmatch(message)],
      "publication: no call there is over the limit")
retire(publication, "publication")

# Two bars on the session's view, whose session's start went out in a publication that failed:
# the session's end, which brings each bar's frame back to what the shell confirmed last, goes
# out to both (the harness checks). The two publications that came back say their two frames
# each, the failed one is said once, and nothing throws.
before = len(messages)
unconfirmed_run = run_harness({"scenario": "unconfirmed"})
for problem in list(unconfirmed_run.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
published = call_lines(journal, PUBLISHED_LINE, "layout provider: published ")
check(None not in published and [line[:2] for line in published] == [(2, 2), (2, 2)],
      "unconfirmed: each publication that came back says its frames and what the shell wrote, got %s" % published)
check(sum("the bars' layout state could not be published" in message for message in journal) == 1,
      "unconfirmed: the failed publication is said once")
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "unconfirmed: nothing threw, got %s" % thrown)
retire(unconfirmed_run, "unconfirmed")

# Decision 1's time limit on the real script, the harness setting each call's timing: a read and a
# publication answered at once, and a read whose owner lookup took 70 ms, measured from its own
# call; two whose script ran from the call's start for 70 ms - over the 50 ms limit by their
# length from that start, said right after their lines - two that waited 70 ms but whose script
# started 1 ms before the answer, not over - and two whose start lies outside the call, so their
# 70 ms from call to answer puts them over; a short one of those is not over; then a malformed
# read and five malformed publications - the first with a wake during it - each said once and
# each followed by the read that sends the frame again, one the shell wrote none of, which the
# next read sends again too, and the frame told at last; then a session's start whose publication
# failed, and one answered malformed, each followed by the session's end, which goes out though
# its frame says what the shell confirmed last (answered a step after it went out, not at once);
# then a publication whose answer is longer than the limit, malformed, and the read that sends
# its frame again. Nothing throws.
before = len(messages)
time_limit = run_harness({"scenario": "time-limit"})
for problem in list(time_limit.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
events = []
failed_round_trips = []
diagnostic = re.compile(r"plasmafusion-placement: layout provider: the bars' (requests|layout state)"
                        r" (could not be read|came back malformed|could not be published), in 70 ms"
                        r" \(round trip\)")
for index, message in enumerate(journal):
    for kind, pattern, marker in (("read", READ_LINE, "layout provider: read "),
                                  ("published", PUBLISHED_LINE, "layout provider: published ")):
        if marker in message:
            # A line that does not parse is an event of its own kind, as an over line is below:
            # the order check then fails with it, and the length checks never read its text.
            line = call_lines([message], pattern, marker)[0]
            events.append(((kind,) + line[2:]) if line else ("unparsed " + kind, message))
    over = OVER_LINE.fullmatch(message)
    if over:
        failed = diagnostic.fullmatch(journal[index - 1]) if index else None
        if failed:
            failed_round_trips.append((failed.group(1), failed.group(2), over.group(1),
                                       over.group(3), int(over.group(2))))
        else:
            events.append(("over " + over.group(1), over.group(3), int(over.group(2))))
    if "layout provider: a " in message and "over the 50 ms limit" in message and not over:
        events.append(("unparsed over", message))
    if "the bars' requests came back malformed" in message:
        events.append(("malformed read",))
    if "the bars' layout state came back malformed" in message:
        events.append(("malformed state",))
check(failed_round_trips == [
    ("requests", "could not be read", "read", "call", 70),
    ("requests", "came back malformed", "read", "call", 70),
    ("layout state", "came back malformed", "publication", "call", 70),
    ("layout state", "could not be published", "publication", "call", 70),
], "time-limit: failed and malformed calls are judged by their round trips (%s)" % failed_round_trips)
kinds = [event[0] for event in events]
wanted = (["read", "published", "read"]
          + ["read", "over read", "published", "over publication"]
          + ["read", "published"]
          + ["read", "over read", "published", "over publication"]
          + ["read", "malformed read"]
          + ["malformed state", "read"] * 5
          + ["published", "read", "published", "read"]
          + ["published", "malformed state", "published"]
          + ["malformed state", "read", "published"])
check(kinds == wanted, "time-limit: the calls' lines and the limit's, in order, got %s" % events)
if kinds == wanted:
    def at_once(event):
        return event[1:] == (0, 0)

    def held(event, over):
        return event[1:] == (70, 70) and over[1:] == ("script's start", 70)

    def waited(event):
        return event[1:] == (70, 1)

    def outside(event, over):
        return event[1:] == (70, None) and over[1:] == ("call", 70)

    for index in (0, 1, 2, 16, 18, 20, 22, 24, 25, 26, 27, 28, 33, 34):
        check(at_once(events[index]), "time-limit: a call answered at once, from its own call, has its length from"
              " the script's start, under 50 ms (%s)" % (events[index],))
    check(held(events[3], events[4]) and held(events[5], events[6]),
          "time-limit: a call whose script ran 70 ms is over the limit by its length from that start (%s)"
          % (events[3:7],))
    check(waited(events[7]) and waited(events[8]),
          "time-limit: a call with 70 ms elapsed but only 1 ms from script start stays under the limit (%s)"
          % (events[7:9],))
    check(outside(events[9], events[10]) and outside(events[11], events[12]),
          "time-limit: a start outside the call leaves the length from call to answer to decide (%s)"
          % (events[9:13],))
    check(events[13][1:] == (0, None),
          "time-limit: a short call whose start lies outside it is not over the limit (%s)" % (events[13],))
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "time-limit: nothing threw, got %s" % thrown)
retire(time_limit, "time-limit")

# The layout provider's own rules, without the script: what start(), setSession() and retire()
# move and what they leave alone, and its identity name refused, denied, unread and dropped by
# an early retirement (the harness checks). Each name that is no identity is said once.
before = len(messages)
provider_rules = run_harness({"scenario": "provider-rules"})
for problem in list(provider_rules.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
check(sum("the identity name was not granted" in message for message in journal) == 2,
      "provider-rules: a refused name and a bus error are each said once")
check(sum("the identity name's owner could not be read" in message for message in journal) == 1,
      "provider-rules: an owner that cannot be read is said once")
# The answers arrive in signal handlers, where a throw shows only in the journal.
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "provider-rules: nothing threw, got %s" % thrown)
retire(provider_rules, "provider-rules")

# P5's prepared target on a provider of its own (the harness checks each decision, frame and end):
# its revisions each a change of what a bar is told, each fresh decision said once - 38 ready and
# 21 refused, the later lifetimes' refusals and prepares among them - and each end of a
# preparation said with its reason, a holder's widget gone among them; a read again or a
# conflicting payload decides nothing new and says nothing, and a malformed prepare is a refusal
# of the read's, not a decision.
before = len(messages)
prepare_run = run_harness({"scenario": "prepare"})
for problem in list(prepare_run.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
ready_lines = sum("layout provider: a prepare is ready" in message for message in journal)
refused_lines = sum("layout provider: a prepare was refused" in message for message in journal)
check(ready_lines == 38 and refused_lines == 21,
      "prepare: each fresh decision is said once, 38 ready and 21 refused, got %s and %s" % (ready_lines, refused_lines))
ends = {}
for message in journal:
    if "layout provider: a preparation ended, " in message:
        reason = message.split("a preparation ended, ", 1)[1].strip().strip('"')
        ends[reason] = ends.get(reason, 0) + 1
check(ends == {"focus-changed": 11, "target-departed": 11, "view-changed": 3, "shell-replaced": 1,
              "consumer-retired": 1},
      "prepare: each preparation's end is said with its reason, got %s" % ends)
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "prepare: nothing threw, got %s" % thrown)
retire(prepare_run, "prepare")

# P5's desired mode on the real script (the harness checks each set, its completion and what the
# tiler did). Each set whose start is retried is said under way once and decided once later -
# five done (three of them beside another payload or a query under their identity), and one each
# cancelled by the shortcut, refused for a target gone, for an admission refused for good, for its
# desktop removed, for its activity removed, for its output unplugged, under a new shell, and
# for a throwing admission. No exception escapes the retry handler.
before = len(messages)
set_run = run_harness({"scenario": "set"})
for problem in list(set_run.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
under_way = sum("layout provider: a set (" in message and ") is under way" in message for message in journal)
later = sorted(message.split("layout provider: a set ", 1)[1] for message in journal
               if "layout provider: a set is done" in message or "layout provider: a set was refused, " in message)
check(under_way == 13 and later == ["is done"] * 5 + ["was refused, admission-refused", "was refused, cancelled",
                                                       "was refused, shell-replaced", "was refused, target-departed",
                                                       "was refused, unavailable",
                                                       "was refused, view-changed", "was refused, view-changed",
                                                       "was refused, view-changed"],
      "set: each retried set is under way once and decided once later, got %s under way and %s" % (under_way, later))
thrown = [message for message in journal if "TypeError" in message or "ReferenceError" in message]
check(not thrown, "set: nothing threw, got %s" % thrown)
retire(set_run, "set")

# A third run: the master a native teardown released without restoring it (a removed desktop, a
# second window of its app, a move of the master). The harness asserts the geometry, the settle
# answers and the records step by step; the journal lines are checked here.
before = len(messages)
released = run_harness({"scenario": "released"})
for problem in list(released.property("problems").toVariant() or []):
    failures.append(str(problem))
journal = messages[before:]
settled = sum("a released master's record is settled" in message for message in journal)
held = sum("a released master has not settled; its record is held" in message for message in journal)
refused = sum("the admission was refused (7)" in message for message in journal)
check(settled == 13, "released: thirteen records were settled (returned, moved, re-checked, unresized, unmaximized, at the toggle, left alone,"
      " after its app's second window, in its quiet second, released in the gap, transferred, the display back, after a closed one),"
      " got %s" % settled)
check(held == 4, "released: four records were held (a drag held still, maximized, unanswered, no float to return to), got %s" % held)
check(refused == 1, "released: one admission stayed refused, after its retries, got %s" % refused)
check(sum("the tree was refused" in message for message in journal) == 1,
      "released: the newer press was refused once and the dropped retry asked for nothing")
# No TypeError in the run. The script was destroyed with a master's record held, then the
# master's drag ended and a tree ended: a callback left connected to the window or to the facade
# runs in a context that is gone and says so. And a reference to a destroyed window handed to
# the facade does not convert: the mock throws as the compositor does, from inside a signal
# handler, where only the engine's message shows it.
errors = [message for message in journal if "TypeError" in message]
check(not errors, "released: no call into a destroyed script and no destroyed window handed to the facade, got %s" % errors)
retire(released, "released")

# A fourth run: the script unloaded mid-session as KWin unloads a declarative script
# (KWinScript): its own context goes first, and the script's Component.onDestruction runs while
# that context is being torn down. In KWin a handler of the dying script that ran then and read
# a setting through the KWin context property crashed the compositor (2026-11-14); here the same
# read throws (KWin is gone), or the process crashes. Nothing of the script may run there but
# its own teardown: no TypeError and no ReferenceError at all, a readConfig one included. The
# harness checks that the session ended all the same and that nothing answers afterwards.
# The same with the master released by the native layer in between (unloadVacated): the
# teardown goes through the released master's settle, which records once it is settled.


def run_unload(name, initial):
    before = len(messages)
    holder = KWinScript(engine)
    unload = component.createWithInitialProperties(initial)
    state = {"made": False, "gone": False}

    def drive():
        if not state["made"] and unload.property("scriptWanted"):
            state["made"] = True
            unload.setProperty("kwinScript", holder.make(unload.property("scriptWanted")))
        if state["made"] and not state["gone"] and unload.property("unloadWanted"):
            state["gone"] = True
            holder.deleteLater()
            QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
            app.processEvents()
            unload.setProperty("unloaded", True)
        if unload.property("done"):
            QTimer.singleShot(300, app.quit)
        else:
            QTimer.singleShot(20, drive)

    QTimer.singleShot(20, drive)
    app.exec()
    for problem in list(unload.property("problems").toVariant() or []):
        failures.append(str(problem))
    check(state["gone"], "%s: the harness asked for the unload and the driver unloaded the script" % name)
    thrown = [message for message in messages[before:] if "TypeError" in message or "ReferenceError" in message]
    check(not thrown, "%s: nothing of the script ran in its dying context but its own teardown, got %s" % (name, thrown))
    retire(unload, name)


run_unload("unload", {"scenario": "unload"})
run_unload("unload (vacated)", {"scenario": "unload", "unloadVacated": True})
# The same unload with dwindle selected: the native teardown is unchanged and the offline
# provider names no layout (the dwindle scenario checks that a later enable starts on
# master/stack).
run_unload("unload dwindle", {"scenario": "unload", "initialPolicy": "dwindle"})

# Windows an earlier instance left with a native record (plasma-fusion#175), found when the
# script starts: where the fork lets the current provider end the record, it does - back to
# the floating frame unless the user put the window where it stands - and the window is
# tileable again; where it does not, the window is left alone and stays out of the tiling.
for name, initial, settled in (
        ("stranded", {"strandedSuccessor": True, "strandedPlaced": False}, True),
        ("stranded (placed by the user)", {"strandedSuccessor": True, "strandedPlaced": True}, True),
        ("stranded (old fork)", {"strandedSuccessor": False, "strandedPlaced": False}, False)):
    before = len(messages)
    initial = dict(initial, scenario="stranded")
    instance = run_harness(initial)
    for problem in list(instance.property("problems").toVariant() or []):
        failures.append("%s: %s" % (name, problem))
    journal = messages[before:]
    check(sum("still held by an earlier instance" in m for m in journal) == 1
          and any("tiling: 1 window(s) still held by an earlier instance" in m for m in journal),
          "%s: the start says it found the one window, once" % name)
    if settled:
        check(sum("a released master's record is settled" in m for m in journal) == 1,
              "%s: the record is settled once" % name)
    else:
        check(sum("a released master's record was not settled (2)" in m for m in journal) == 1,
              "%s: the old fork's refusal is said once" % name)
    thrown = [m for m in journal if "TypeError" in m or "ReferenceError" in m]
    check(not thrown, "%s: nothing threw, got %s" % (name, thrown))
    retire(instance, name)

if failures:
    for failure in failures:
        print("FAIL tiling_lifecycle_test.py: " + failure)
    sys.exit(1)
subprocess.run([sys.executable, __file__, packages_kwin, "desktop-layout"], timeout=130, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-ack"], timeout=60, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-review"], timeout=60, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-review-transient"], timeout=60, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-review-full"], timeout=60, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-retry"], timeout=90, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-retry-transient"], timeout=90, check=True)
subprocess.run([sys.executable, __file__, packages_kwin, "workspace-set-retry-full"], timeout=90, check=True)
print("tiling_lifecycle_test.py: ok")
