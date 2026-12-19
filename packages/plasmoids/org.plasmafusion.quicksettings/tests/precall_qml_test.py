#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen Qt QML test for PreCallPage.qml, services/PreCallSources.qml, and services/PreCallCameraPreview.qml.

    TMPDIR=/var/tmp QT_QPA_PLATFORM=offscreen dbus-run-session \
        --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
        python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/precall_qml_test.py STAGE_HOME

Verifies:
- cameraPreviewWanted defaults to false and opening PreCallPage never auto-loads PipeWireSourceItem
- explicit Test camera / Stop preview click loads and unloads PreCallCameraPreview via Loader
- closing PreCallPage (visible = false) immediately resets cameraPreviewWanted, unloads the preview,
  and unbinds VolumeMonitor.target to null
- activating the Global Mic & Camera Kill Switch invokes plasma-fusion-camera-kill through
  Quick Settings' shared Exec.qml (zero new engine:"executable" files), mutes all mics, blocks
  camera preview, and restores only previously unmuted mics when turned off
- active mic and camera device names render as Text.PlainText and honest privacy notice is shown
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import sys
import tempfile
import time

os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import QObject, QUrl, Slot  # noqa: E402
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine, QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtQuick import QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402


checks = 0


class Context(QObject):
    @Slot(str, result=str)
    def i18n(self, text: str) -> str:
        return text

    @Slot(str, str, result=str)
    def i18nc(self, context: str, text: str) -> str:
        return text

    @Slot(str, str, str, int, result=str)
    def i18ncp(self, context: str, singular: str, plural: str, count: int) -> str:
        template = singular if count == 1 else plural
        return template.replace("%1", str(count))


def check(condition: bool, message: str) -> None:
    global checks
    assert condition, message
    checks += 1
    print("PASS", message, flush=True)


def wait_for(predicate, message: str, seconds: float = 5.0) -> None:
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(20)
        if predicate():
            return
    raise AssertionError(message)


def js_val(obj: QObject, prop: str):
    val = obj.property(prop)
    return val.toVariant() if hasattr(val, "toVariant") else val


def find_child(root: QObject, object_name: str) -> QObject:
    obj = root.findChild(QObject, object_name)
    assert obj is not None, f"missing objectName={object_name!r}"
    return obj


def write_fake_camera_helper(home_dir: Path, state_file: Path, log_file: Path) -> Path:
    helper = home_dir / ".local/libexec/plasma-fusion/plasma-fusion-camera-kill"
    helper.parent.mkdir(parents=True, exist_ok=True)
    helper.write_text(
        f"#!{sys.executable}\n"
        "import json, pathlib, sys\n"
        f"state_p = pathlib.Path({str(state_file)!r})\n"
        f"log_p = pathlib.Path({str(log_file)!r})\n"
        "args = sys.argv[1:]\n"
        "with log_p.open('a', encoding='utf-8') as f:\n"
        "    f.write(' '.join(args) + '\\n')\n"
        "st = json.loads(state_p.read_text(encoding='utf-8'))\n"
        "cmd = args[0] if args else ''\n"
        "if st.get('errorCode'):\n"
        "    out = {'status': 'error', 'code': st['errorCode'], 'message': st.get('errorMessage', ''), 'configPath': '/tmp/test.conf'}\n"
        "    sys.stdout.write(json.dumps(out) + '\\n')\n"
        "    sys.exit(1)\n"
        "if cmd == 'enable':\n"
        "    st['cameraKilled'] = True\n"
        "    st['activeCameraLinks'] = 0\n"
        "    state_p.write_text(json.dumps(st), encoding='utf-8')\n"
        "    out = {'status': 'ok', 'action': 'enable', 'cameraKilled': True, 'configPath': '/tmp/test.conf',\n"
        "           'changed': True, 'disconnectedLinks': 1, 'activeCameraLinks': 0, 'restarted': True,\n"
        "           'dryRun': False, 'note': 'WirePlumber restarted'}\n"
        "elif cmd == 'disable':\n"
        "    st['cameraKilled'] = False\n"
        "    state_p.write_text(json.dumps(st), encoding='utf-8')\n"
        "    out = {'status': 'ok', 'action': 'disable', 'cameraKilled': False, 'configPath': '/tmp/test.conf',\n"
        "           'changed': True, 'activeCameraLinks': st.get('activeCameraLinks', 0), 'restarted': True,\n"
        "           'dryRun': False, 'note': 'WirePlumber restarted'}\n"
        "else:\n"
        "    out = {'status': 'ok', 'cameraKilled': bool(st.get('cameraKilled', False)),\n"
        "           'configPath': '/tmp/test.conf', 'activeCameraLinks': int(st.get('activeCameraLinks', 0))}\n"
        "sys.stdout.write(json.dumps(out) + '\\n')\n",
        encoding="utf-8",
    )
    helper.chmod(0o755)
    return helper


HARNESS_TEMPLATE = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
import "%(ui)s/services" as Services

Item {
    id: root
    width: 356
    height: 760

    property bool pageVisible: true
    property var settingsCalls: []
    property int backCount: 0
    property var mockSources: [
        { name: "mic_builtin", description: "<b>Built-in Mic</b>", muted: false, isDefault: true },
        { name: "mic_headset", description: "USB Headset", muted: true, isDefault: false }
    ]
    property var mockCameras: [
        { name: "<i>Integrated Camera</i>", state: "idle", running: false, objectSerial: 101 },
        { name: "Logitech BRIO", state: "running", running: true, objectSerial: 202 }
    ]

    FusionPalette { id: pal }
    FusionMetrics { id: metrics }

    Services.Exec {
        id: sharedExec
    }

    Services.PreCallSources {
        id: precallSources
        objectName: "test-precall-sources"
        execService: sharedExec
        allowGlobalService: false
        sourcesOverride: root.mockSources
        camerasOverride: root.mockCameras
        micLevelOverride: 0.64
    }

    QtObject {
        id: fakeBackend
        readonly property var execService: sharedExec
        readonly property var precall: precallSources
        function openSettings(kcm: string, args): void {
            root.settingsCalls = root.settingsCalls.concat([kcm]);
        }
    }

    PreCallPage {
        id: page
        objectName: "test-precall-page"
        width: 324
        visible: root.pageVisible
        backend: fakeBackend
        pal: pal
        metrics: metrics
        onBack: root.backCount += 1
    }

    property int pendingQueuedToggles: 0
    Connections {
        target: precallSources
        function onCameraBusyChanged() {
            if (!precallSources.cameraBusy && root.pendingQueuedToggles > 0) {
                root.pendingQueuedToggles -= 1;
                precallSources.toggleKillSwitch();
            }
        }
    }

    function setPageVisible(v: bool): void { root.pageVisible = v; }
    function togglePreview(): void { page.toggleCameraPreview(); }
    function toggleKillSwitch(): bool { return precallSources.toggleKillSwitch(); }
    function refreshAndToggleKillSwitch(): bool { return precallSources.refreshAndToggleKillSwitch(); }
    function queueRapidDoubleToggle(): bool {
        const started = precallSources.toggleKillSwitch();
        if (started && precallSources.cameraBusy) {
            root.pendingQueuedToggles += 1;
        }
        return started;
    }
    function toggleMicMute(): void { precallSources.toggleGlobalMicMute(); }
    function setCameraKilled(on: bool): bool { return precallSources.setCameraKilled(on); }
    function micState(name: string): bool {
        for (let i = 0; i < root.mockSources.length; ++i) {
            if (root.mockSources[i].name === name) {
                return Boolean(root.mockSources[i].muted);
            }
        }
        return false;
    }
}
"""


def main() -> int:
    if len(sys.argv) < 2:
        raise SystemExit("Usage: precall_qml_test.py STAGE_HOME")
    stage_home = Path(sys.argv[1]).resolve()
    ui_dir = stage_home / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
    if not (ui_dir / "components/FusionMetrics.qml").exists():
        raise SystemExit("Build quicksettings into stage first: " + str(ui_dir))

    # Regression check: zero new engine:"executable" QML files in Pre-Call components.
    for rel in ("PreCallPage.qml", "services/PreCallSources.qml", "services/PreCallCameraPreview.qml"):
        src_text = (ui_dir / rel).read_text(encoding="utf-8")
        check('engine: "executable"' not in src_text and "engine: 'executable'" not in src_text,
              f"{rel} has zero engine:executable DataSource")

    with tempfile.TemporaryDirectory(prefix="v012-3b-qml-") as home_str:
        home_dir = Path(home_str)
        runtime_dir = home_dir / "runtime"
        runtime_dir.mkdir(mode=0o700)
        os.environ["HOME"] = str(home_dir)
        os.environ["XDG_RUNTIME_DIR"] = str(runtime_dir)
        os.environ["PULSE_SERVER"] = str(runtime_dir / "nonexistent-pulse")
        os.environ["PIPEWIRE_RUNTIME_DIR"] = str(runtime_dir)
        state_file = home_dir / "state.json"
        log_file = home_dir / "invocations.log"
        state_file.write_text(json.dumps({"cameraKilled": False, "activeCameraLinks": 1}), encoding="utf-8")
        write_fake_camera_helper(home_dir, state_file, log_file)

        def invocations() -> list[str]:
            if not log_file.exists():
                return []
            return [line for line in log_file.read_text(encoding="utf-8").splitlines() if line]

        app = QGuiApplication(sys.argv[:1])
        context = Context()

        # 1. Verify services/PreCallCameraPreview.qml loads cleanly on its own.
        standalone_engine = QQmlEngine()
        standalone_engine.rootContext().setContextObject(context)
        preview_comp = QQmlComponent(standalone_engine, QUrl.fromLocalFile(str(ui_dir / "services/PreCallCameraPreview.qml")))
        preview_obj = preview_comp.create()
        check(
            preview_obj is not None,
            "services/PreCallCameraPreview.qml loads cleanly (%s)" % "; ".join(e.toString() for e in preview_comp.errors()),
        )
        check(preview_obj.property("mirror") is True, "PreCallCameraPreview defaults to mirrored self-view")
        check(isinstance(preview_obj.property("streamState"), str), "PreCallCameraPreview exposes plain-string streamState")
        preview_obj.deleteLater()
        QTest.qWait(20)

        # 2. Load PreCallPage + PreCallSources + shared Exec inside QQuickView.
        harness_path = home_dir / "PreCallHarness.qml"
        harness_path.write_text(HARNESS_TEMPLATE % {"ui": ui_dir.as_uri()}, encoding="utf-8")

        view = QQuickView()
        view.engine().rootContext().setContextObject(context)
        view.setResizeMode(QQuickView.SizeViewToRootObject)
        view.setSource(QUrl.fromLocalFile(str(harness_path)))
        errors = [e.toString() for e in view.errors()]
        check(view.status() == QQuickView.Ready, "PreCallPage harness ready (%s)" % "; ".join(errors))
        view.show()
        QTest.qWait(50)

        root = view.rootObject()
        assert root is not None
        page = find_child(root, "test-precall-page")
        sources = find_child(root, "test-precall-sources")
        preview_loader = find_child(page, "precall-camera-preview-loader")
        volume_monitor = find_child(sources, "precall-volume-monitor")
        mic_name_item = find_child(page, "precall-mic-name")
        mic_fill = find_child(page, "precall-mic-level-fill")
        privacy_notice = find_child(page, "precall-privacy-notice")

        # Initial status probe completes via real Exec.qml + 5-path HELPER_DIRS lookup.
        wait_for(lambda: "status" in invocations(), "initial camera status probe invoked helper")
        wait_for(lambda: sources.property("activeCameraLinks") == 1, "activeCameraLinks populated from helper JSON")
        check(page.property("cameraKilled") is False, "initial cameraKilled is false")

        # CRITICAL PRIVACY INVARIANT: cameraPreviewWanted defaults false and preview does NOT auto-load on open.
        check(page.property("cameraPreviewWanted") is False, "cameraPreviewWanted defaults to false")
        check(preview_loader.property("active") is False, "camera preview Loader is inactive on open")
        check(preview_loader.property("item") is None, "PipeWireSourceItem is NOT instantiated on open")
        check(page.property("selectedCameraSerial") == 101, "first camera auto-selected for display only")
        check(page.property("firstFocusItem") is not None, "firstFocusItem exposed for keyboard navigation")

        # PlainText device name & honest privacy notice checks.
        is_plain = QQmlExpression(qmlContext(mic_name_item), mic_name_item, "textFormat === Text.PlainText").evaluate()[0]
        check(is_plain is True, "active mic name uses Text.PlainText")
        check(mic_name_item.property("text") == "<b>Built-in Mic</b>", "active mic name preserves literal text")
        notice_text = str(privacy_notice.property("text") or "")
        check("PipeWire" in notice_text and "/dev/video*" in notice_text and "shutter" in notice_text,
              "honest privacy notice explains PipeWire scope and physical shutter requirement")

        def volume_target_is_null() -> bool:
            return bool(QQmlExpression(qmlContext(volume_monitor), volume_monitor, "target === null").evaluate()[0])

        # Live mic monitor active while open.
        check(sources.property("monitorActive") is True, "PreCallSources.monitorActive is true while page is visible")
        check(abs(float(page.property("micLevel")) - 0.64) < 0.01, "live micLevel exposed while open and unmuted")
        wait_for(lambda: float(mic_fill.property("width")) > 10, "mic level bar width reacts to live micLevel")
        # If PipeWire-Pulse has a real preferred source on this host, verify live VolumeMonitor target binding too.
        has_live_source = bool(QQmlExpression(qmlContext(sources), sources, "livePreferredSource !== null").evaluate()[0])
        if has_live_source:
            check(sources.property("volumeMonitorBound") is True and not volume_target_is_null(),
                  "VolumeMonitor.target binds to live PreferredDevice.source when visible")

        # 3. Explicit opt-in "Test camera" activates Loader; "Stop preview" tears it down.
        root.togglePreview()
        QTest.qWait(50)
        check(page.property("cameraPreviewWanted") is True, "explicit Test camera sets cameraPreviewWanted=true")
        check(preview_loader.property("active") is True, "camera preview Loader activates after explicit opt-in")
        wait_for(lambda: preview_loader.property("item") is not None, "PreCallCameraPreview loads on opt-in")
        preview_item = preview_loader.property("item")
        check(int(preview_item.property("objectSerial")) == 101, "PreCallCameraPreview receives selectedCameraSerial")

        root.togglePreview()
        QTest.qWait(50)
        check(page.property("cameraPreviewWanted") is False, "Stop preview resets cameraPreviewWanted=false")
        check(preview_loader.property("active") is False, "camera preview Loader deactivates on Stop preview")
        wait_for(lambda: preview_loader.property("item") is None, "PipeWireSourceItem destroyed on Stop preview")

        # 4. Closing PreCallPage (visible=false) resets preview AND unbinds VolumeMonitor immediately!
        root.togglePreview()
        wait_for(lambda: preview_loader.property("item") is not None, "preview active before close")
        root.setPageVisible(False)
        QTest.qWait(50)
        check(page.property("cameraPreviewWanted") is False, "closing page resets cameraPreviewWanted=false")
        check(preview_loader.property("active") is False, "closing page deactivates camera preview Loader")
        check(preview_loader.property("item") is None, "closing page destroys PipeWireSourceItem")
        check(sources.property("monitorActive") is False, "closing page sets monitorActive=false")
        check(sources.property("volumeMonitorBound") is False and volume_target_is_null(),
              "closing page immediately unbinds VolumeMonitor.target to null")
        check(float(page.property("micLevel")) == 0.0, "closing page drops micLevel to 0")

        # 5. Global Mic & Camera Kill Switch: mutes all mics, enables camera kill, shuts down active preview!
        root.setPageVisible(True)
        QTest.qWait(50)
        root.togglePreview()
        wait_for(lambda: preview_loader.property("item") is not None, "preview active before kill switch")

        check(root.toggleKillSwitch() is True, "toggleKillSwitch starts enable command")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is True,
                 "kill switch enabled camera block via helper")
        check("enable" in invocations(), "plasma-fusion-camera-kill enable invoked via Exec.qml")
        check(sources.property("micMuted") is True, "kill switch muted all real microphones")
        check(root.micState("mic_builtin") is True and root.micState("mic_headset") is True,
              "both built-in and headset mics muted")
        check(js_val(sources, "rememberedUnmutedSources") == ["mic_builtin"],
              "remembered only previously unmuted mic_builtin")
        check(page.property("killSwitchActive") is True, "killSwitchActive is true when both blocked")
        check(page.property("statusSummary") == "Mic muted · Camera blocked", "combined status text accurate")
        check(page.property("cameraPreviewWanted") is False, "enabling camera kill switch resets cameraPreviewWanted")
        check(preview_loader.property("active") is False, "camera kill switch tears down preview Loader")
        check(sources.property("volumeMonitorBound") is False and volume_target_is_null(),
              "VolumeMonitor.target unbinds when mic is muted")
        check(float(page.property("micLevel")) == 0.0, "micLevel forced to 0 when muted")

        # Toggle kill switch OFF: disables camera block and restores ONLY mic_builtin!
        check(root.toggleKillSwitch() is True, "toggleKillSwitch starts disable command")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is False,
                 "kill switch disabled camera block via helper")
        check("disable" in invocations(), "plasma-fusion-camera-kill disable invoked via Exec.qml")
        check(sources.property("micMuted") is False, "kill switch off unmuted remembered mic")
        check(root.micState("mic_builtin") is False, "previously unmuted mic_builtin restored")
        check(root.micState("mic_headset") is True, "previously muted mic_headset kept muted")
        check(page.property("killSwitchActive") is False, "killSwitchActive is false after release")

        # 5b. Rapid double kill-switch press (queued toggle drained synchronously on onCameraBusyChanged)
        # must see the updated cameraKilled state and run enable -> disable rather than enable -> enable!
        before_double = len(invocations())
        check(root.queueRapidDoubleToggle() is True, "rapid double kill-switch starts first toggle and queues second")
        wait_for(
            lambda: int(root.property("pendingQueuedToggles")) == 0
            and sources.property("cameraBusy") is False
            and len(invocations()) >= before_double + 2,
            "queued second kill-switch toggle drained and completed",
        )
        double_cmds = invocations()[before_double:]
        check(double_cmds == ["enable", "disable"], f"rapid double toggle ran enable then disable (got {double_cmds})")
        check(sources.property("cameraKilled") is False, "cameraKilled is false after rapid enable+disable")
        check(sources.property("micMuted") is False, "micMuted is false after rapid enable+disable")
        check(page.property("killSwitchActive") is False, "killSwitchActive is false after rapid enable+disable")

        # 6. Partial state (mic muted independently) -> status reflects partial, toggleKillSwitch engages BOTH.
        root.toggleMicMute()
        QTest.qWait(30)
        check(sources.property("micMuted") is True and sources.property("cameraKilled") is False,
              "independent mic mute sets partial state")
        check(page.property("killSwitchMode") == "mic_only" and page.property("killSwitchPartial") is True,
              "killSwitchMode reports mic_only partial state")
        check(root.toggleKillSwitch() is True, "toggleKillSwitch from partial state engages full kill switch")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is True,
                 "full kill switch engaged from partial state")
        check(page.property("killSwitchActive") is True, "both mic and camera now blocked")

        # Attempting to start preview while cameraKilled=true stays blocked.
        preview_btn = find_child(page, "precall-camera-preview-button")
        check(preview_btn.property("enabled") is False, "Test camera button disabled while cameraKilled=true")
        root.togglePreview()
        QTest.qWait(30)
        check(page.property("cameraPreviewWanted") is False and preview_loader.property("active") is False,
              "togglePreview refuses to load preview while cameraKilled=true")

        # 6b. Authoritative refreshAndToggleKillSwitch reconciles external CLI camera changes
        # (e.g. another monitor or terminal enabling camera kill while mic is already muted).
        check(root.toggleKillSwitch() is True, "disengage kill switch before external CLI change test")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is False,
                 "kill switch disengaged cleanly")
        root.toggleMicMute()
        QTest.qWait(30)
        state_file.write_text(json.dumps({"cameraKilled": True, "activeCameraLinks": 0}), encoding="utf-8")
        before_ext = len(invocations())
        check(root.refreshAndToggleKillSwitch() is True, "refreshAndToggleKillSwitch starts authoritative probe")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is False,
                 "refreshAndToggleKillSwitch detected external cameraKilled=true and disabled both")
        ext_cmds = invocations()[before_ext:]
        check(ext_cmds == ["status", "disable"], f"authoritative toggle probed status then disabled (got {ext_cmds})")
        check(sources.property("micMuted") is False, "authoritative toggle unmuted mic after detecting both blocked")

        # 6c. Absent microphone (micControllable=false): combined switch reflects cameraKilled and toggles off cleanly.
        saved_sources = js_val(sources, "sourcesOverride")
        sources.setProperty("sourcesOverride", [])
        QTest.qWait(30)
        check(sources.property("micControllable") is False, "micControllable is false when no mic exists")
        check(root.toggleKillSwitch() is True, "no-mic first toggle engages camera kill switch")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is True,
                 "no-mic toggle blocked camera")
        check(page.property("killSwitchActive") is True, "no-mic killSwitchActive reflects active camera block")
        check(root.toggleKillSwitch() is True, "no-mic second toggle disengages camera kill switch")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is False,
                 "no-mic second toggle released camera block")
        check(page.property("killSwitchActive") is False, "no-mic killSwitchActive returns false after release")
        sources.setProperty("sourcesOverride", saved_sources)
        QTest.qWait(30)

        # Re-engage for section 7 helper-error test.
        check(root.toggleKillSwitch() is True, "re-engage kill switch before error test")
        wait_for(lambda: sources.property("cameraBusy") is False and sources.property("cameraKilled") is True,
                 "kill switch re-engaged")

        # 7. Helper error (symlink_refused) surfaces cleanly without leaving cameraBusy stuck.
        state_file.write_text(json.dumps({
            "cameraKilled": True,
            "activeCameraLinks": 0,
            "errorCode": "symlink_refused",
            "errorMessage": "Refusing symlink config file",
        }), encoding="utf-8")
        check(root.setCameraKilled(False) is True, "setCameraKilled dispatches helper request")
        wait_for(lambda: sources.property("cameraBusy") is False and bool(sources.property("cameraError")),
                 "helper error cleared busy state and surfaced cameraError")
        feedback = find_child(page, "precall-camera-feedback")
        check(feedback.property("visible") is True and "symlink" in str(feedback.property("text") or "").lower(),
              "symlink_refused error shown in camera feedback banner")

        # 8. Sound settings footer button invokes backend.openSettings("kcm_pulseaudio", []).
        sound_btn = find_child(page, "precall-sound-settings-button")
        sound_btn.clicked.emit()
        QTest.qWait(20)
        check(js_val(root, "settingsCalls") == ["kcm_pulseaudio"], "Sound settings opens kcm_pulseaudio")

        # Clean up view cleanly.
        view.close()
        QTest.qWait(30)
        app.processEvents()

    print(f"precall_qml_test.py: {checks} checks passed", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
