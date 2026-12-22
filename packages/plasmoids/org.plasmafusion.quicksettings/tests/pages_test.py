#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Drive quick settings' drill-down pages in the staged real QML, with a stand-in backend.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 pages_test.py STAGE_HOME
(STAGE_HOME: the build's stage, `STAGE=... tools/build.sh quicksettings`; the pages need the shared
blocks the build copies into contents/ui/components.) The suite runs in a throw-away HOME.
"""

import atexit
import gc
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

# The backend loads Plasma's clipboard module, whose Klipper code asks the offscreen platform for
# X11 and crashes on the missing connection (clipboard_sheet_test.py does the same).
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PySide6.QtCore import (
    Q_ARG, Q_RETURN_ARG, QMetaObject, QObject, QPoint, QPointF, Qt, QUrl, Slot,
)  # noqa: E402
from PySide6.QtGui import QCursor, QFont, QGuiApplication  # noqa: E402
from PySide6.QtQuick import QQuickItem, QQuickView  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
import shiboken6  # noqa: E402

# Presentation's clipboard preference is a file of the HOME the widgets find (global/Instances.qml),
# so the suite runs in a throw-away HOME. It is made before the application below reads a path, and
# it goes when the process ends, also after a failed assertion.
HOME = tempfile.mkdtemp(prefix="pf-qs-pages-")
for key in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
    os.environ.pop(key, None)
os.environ["HOME"] = HOME
atexit.register(shutil.rmtree, HOME, ignore_errors=True)


class Context(QObject):
    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    def i18nc(self, context, text):
        return text



UI = Path(sys.argv[1]).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
if not (UI / "components/FusionMetrics.qml").exists():
    raise SystemExit("Build the quick settings package into the stage first: " + str(UI))

# The profiles the stand-in daemon offers, the active one and the inhibition, as Backend.profile
# shows them (the row logic itself is contents/code/power.js, tests/power.test.js).
PROFILES = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
import "%(ui)s/../code/power.js" as Power

Item {
    id: root
    width: 356
    height: 560
    // What the page asked the backend for, "; "-separated.
    property string calls: ""
    property var list: ["performance", "balanced", "power-saver"]
    property string active: "balanced"
    property string reason: "lap-detected"
    property bool touch: false
    FusionPalette { id: pal; touch: root.touch }
    FusionMetrics { id: metrics }
    QtObject {
        id: backend
        property QtObject profile: QtObject {
            readonly property var list: root.list
            readonly property string active: root.active
            readonly property string inhibitionReason: root.reason
            property string failedProfile: ""
            readonly property var options: Power.options(list, active, inhibitionReason)
            readonly property string inhibitionNote: inhibitionReason ? "Performance mode has been disabled" : ""
            readonly property string note: [inhibitionNote, "Steam has requested Power saver"].filter(t => t !== "").join("\\n")
            function profileName(p: string): string { return p; }
            function setProfile(p: string) { root.calls += (root.calls ? "; " : "") + "set " + p; }
            function openSettings() { root.calls += (root.calls ? "; " : "") + "settings"; }
        }
    }
    ProfilesPage {
        id: page
        objectName: "profilesPage"
        width: root.width
        backend: backend
        pal: pal
        metrics: metrics
    }
}
"""

# Keep awake for a while (F7): the stand-in records the calls; timed or not is set by the test.
KEEPAWAKE = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 356
    height: 640
    property string calls: ""
    property bool active: false
    property bool timed: false
    property bool touch: false
    function log(text: string) { root.calls += (root.calls ? "; " : "") + text; }
    FusionPalette { id: pal; touch: root.touch }
    FusionMetrics { id: metrics }
    QtObject {
        id: backend
        property QtObject keepAwake: QtObject {
            readonly property bool available: true
            readonly property bool active: root.active
            readonly property bool timed: root.timed
            readonly property string untilText: "15:30"
            readonly property string leftText: "1 h 5 min"
            readonly property var inhibitors: []
            function toggle() { root.log("toggle"); }
            function forHours(h: int) { root.log("hours " + h); }
            function untilMinuteOfDay(m: int) { root.log("until " + m); }
            function untilTurnedOff() { root.log("until turned off"); }
            function setAllowed(a: string, r: string, allowed: bool) {}
        }
        property QtObject bt: QtObject {
            readonly property bool available: true
            readonly property bool enabled: true
            readonly property var devicesModel: ListModel {
                ListElement { Device: "WH-1000XM4"; Ubi: "/org/bluez/hci0/dev_1"; Connected: true }
                ListElement { Device: "MX Keys"; Ubi: "/org/bluez/hci0/dev_2"; Connected: false }
            }
            function toggleDevice(device: string, ubi: string, connected: bool) { root.log("toggle " + device); }
            function setEnabled(on: bool) { root.log("enable " + on); }
        }
        property QtObject btAudio: QtObject {
            readonly property int revision: 0
            function infoForDevice(ubi: string, addr: string): var {
                if (ubi === "/org/bluez/hci0/dev_1") {
                    return ({ hasCard: true, address: "AA:BB:CC:DD:EE:01", codecLabel: "LDAC", isA2dp: true, isHfp: false, canLockA2dp: true, locked: false });
                }
                return ({ hasCard: false, address: "", codecLabel: "", isA2dp: false, isHfp: false, canLockA2dp: false, locked: false });
            }
            function toggleA2dpLock(ubi: string, addr: string) { root.log("a2dp " + ubi); }
        }
    }
    BluetoothPage {
        objectName: "bluetoothPage"
        x: 400
        width: root.width
        backend: backend
        pal: pal
        metrics: metrics
    }
    PowerPage {
        width: root.width
        backend: backend
        pal: pal
        metrics: metrics
    }
}
"""

# The other sub-pages with minimal service stand-ins, for the touch sweep: each page's controls
# take their touch floor from TextButton/ListRow, so the sweep fails without those.
SUBPAGES = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 2400
    height: 560
    property bool touch: false
    property bool hotspotOn: false
    property bool captivePortal: false
    property bool portalBusy: false
    property bool portalRechecking: false
    property bool portalLaunched: false
    property string portalError: ""
    property string portalNotice: ""
    property int portalOpenCalls: 0
    property int portalRecheckCalls: 0
    property bool acceptConnection: true
    property var connectionRequest: []
    property bool a11yReady: true
    property string extraCalls: ""
    function logExtra(t: string) { root.extraCalls += (root.extraCalls ? "; " : "") + t; }
    function changeNetwork(role: string, value) { backend.net.otherModel.setProperty(0, role, value); }
    readonly property real px44: metrics.px(44)
    FusionPalette { id: pal; touch: root.touch }
    FusionMetrics { id: metrics }
    QtObject {
        id: backend
        property QtObject audio: QtObject {
            readonly property var cardModel: ListModel {}
            readonly property var sinkModel: ListModel {
                ListElement { Name: "Built-in audio"; Description: "Built-in audio"; Index: 0 }
            }
            readonly property var sourceModel: ListModel {}
            readonly property var playbackModel: [{
                PulseObject: ({ volume: 0.5, muted: false, deviceIndex: 0, hasVolume: true }),
                Client: ({ name: "Test application" }),
                Name: "Test application"
            }]
            readonly property var recordingModel: []
            readonly property real normal: 1
            readonly property int maximum: 100
            function setDefault() {}
            function openSettings() {}
            function toggleStreamMute() {}
            function setStreamVolume() {}
            function routeStream() {}
        }
        property QtObject devices: QtObject {
            readonly property var list: ListModel {
                ListElement { name: "Test device"; udi: "/org/test/1"; icon: ""; openPredicate: "open";
                              mounted: false; mountable: false; optical: false; busy: false;
                              message: ""; messageIsError: false }
            }
            function open() {}
            function mount() {}
            function unmount() {}
            function openSettings() {}
            function refresh() {}
        }
        property QtObject net: QtObject {
            readonly property bool captivePortal: root.captivePortal
            readonly property bool portalBusy: root.portalBusy
            readonly property bool portalRechecking: root.portalRechecking
            readonly property bool portalLaunched: root.portalLaunched
            readonly property string portalError: root.portalError
            readonly property string portalNotice: root.portalNotice
            readonly property string connectionError: root.acceptConnection ? "" : "Network changed"
            readonly property bool wifiEnabled: true
            readonly property bool wifiHwEnabled: true
            readonly property string wifiDevice: "wlan0"
            readonly property bool airplane: false
            readonly property bool airplaneAvailable: true
            readonly property int vpnCount: 0
            readonly property var vpnModel: ListModel {}
            readonly property bool hotspotActive: root.hotspotOn
            readonly property bool hotspotStarting: false
            readonly property bool hotspotReady: true
            readonly property string hotspotError: ""
            readonly property string hotspotHint: "Share this connection with other devices"
            readonly property string hotspotName: "Fusion"
            readonly property string hotspotPassword: "12345678"
            readonly property var activeModel: ListModel {
                ListElement { Name: "Home"; Ssid: "Home"; ConnectionState: 2; SecurityType: 1;
                              Uuid: "u1"; ConnectionPath: "/c/1"; DevicePath: "/d/1"; SpecificPath: "/s/1";
                              Signal: 80; RxBytes: 1024; TxBytes: 2048; ItemUniqueName: "w0" }
            }
            readonly property var otherModel: ListModel {
                ListElement { Name: "Neighbour"; Ssid: "Neighbour"; ConnectionState: 0; SecurityType: 1;
                              Uuid: ""; ConnectionPath: "/c/2"; DevicePath: "/d/1"; SpecificPath: "/s/2";
                              Signal: 40; RxBytes: 0; TxBytes: 0; ItemUniqueName: "w1" }
            }
            function setWifiEnabled() {}
            function setAirplaneMode() {}
            function activate() {}
            function activateVpn(c, d, s) { root.logExtra("activateVpn:" + c); }
            function deactivate() {}
            function addAndActivate(device, path, password, ssid, security): bool {
                root.connectionRequest = [device, path, ssid, security, password.length];
                return root.acceptConnection;
            }
            function openCaptivePortal() { root.portalOpenCalls += 1; }
            function recheckCaptivePortal() { root.portalRecheckCalls += 1; }
            function configureHotspot() {}
            function toggleHotspot() {}
            function openSettings() {}
            function setStatistics() {}
        }
        property QtObject display: QtObject {
            readonly property var displaysModel: ListModel {
                ListElement { displayName: "eDP-1"; label: "Built-in screen"; brightness: 65; maxBrightness: 100 }
            }
            readonly property bool keyboardAvailable: true
            readonly property int keyboardValue: 2
            readonly property int keyboardMax: 3
            function setDisplayBrightness(name, value) {}
            function setKeyboardBrightness(value) {}
        }
        property QtObject tailscale: QtObject {
            readonly property bool available: true
            readonly property bool busy: false
            readonly property string activeExitNodeId: ""
            readonly property string activeExitNodeName: ""
            readonly property bool needsOperator: false
            readonly property string errorText: ""
            readonly property var exitNodes: [
                { id: "n1", name: "exit-nyc", target: "100.64.0.10", online: true, active: false, location: "New York, US" }
            ]
            function refresh() { root.logExtra("ts.refresh"); }
            function selectExitNode(t) { root.logExtra("ts.exit:" + t); }
        }
        property QtObject accessibility: QtObject {
            readonly property bool ready: root.a11yReady
            readonly property bool grayscaleSupported: true
            readonly property bool grayscaleActive: false
            readonly property bool highContrastActive: false
            readonly property bool reduceMotionActive: false
            readonly property bool largeTextActive: false
            readonly property bool busy: false
            function setGrayscale(on) { root.logExtra("a11y.gray:" + on); }
            function setHighContrast(on) { root.logExtra("a11y.hc:" + on); }
            function setReduceMotion(on) { root.logExtra("a11y.rm:" + on); }
            function setLargeText(on) { root.logExtra("a11y.lt:" + on); }
        }
        function openSettings(kcm, args) { root.logExtra("settings:" + kcm); }
    }
    AudioPage {
        objectName: "audioPage"
        width: 356
        backend: backend
        pal: pal
        metrics: metrics
    }
    DevicesPage {
        objectName: "devicesPage"
        x: 400
        width: 356
        backend: backend
        pal: pal
        metrics: metrics
    }
    WifiPage {
        objectName: "wifiPage"
        x: 800
        width: 356
        height: root.height
        backend: backend
        pal: pal
        metrics: metrics
    }
    DisplayPage {
        objectName: "displayPage"
        x: 1200
        width: 356
        backend: backend
        pal: pal
        metrics: metrics
    }
    QtObject {
        id: vpnBackend
        property QtObject net: QtObject {
            readonly property int vpnCount: 1
            readonly property var vpnModel: ListModel {
                ListElement {
                    Name: "Work WireGuard"
                    ConnectionPath: "/c/vpn1"
                    DevicePath: "/d/wg0"
                    SpecificPath: "/"
                    ConnectionState: 4
                    ConnectionIcon: "network-vpn"
                }
            }
            function activateVpn(c: string, d: string, s: string) { root.logExtra("activateVpn:" + c); }
            function activate(c: string, d: string, s: string) {}
            function deactivate(c: string, d: string) {}
            function openSettings() { root.logExtra("settings:kcm_networkmanagement"); }
        }
        property QtObject tailscale: backend.tailscale
    }
    VpnPage {
        objectName: "vpnPage"
        x: 1600
        width: 356
        pageWidth: 356
        backend: vpnBackend
        pal: pal
        metrics: metrics
    }
    AccessibilityPage {
        objectName: "accessibilityPage"
        x: 2000
        width: 356
        pageWidth: 356
        backend: backend
        pal: pal
        metrics: metrics
    }
}
"""

checks = 0


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


def items(item: QQuickItem):
    yield item
    for child in item.childItems():
        yield from items(child)


def find(root, name):
    return next((i for i in items(root) if i.objectName() == name and i.isVisible()), None)


def click(view, item):
    point = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
    QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, QPoint(round(point.x()), round(point.y())))
    QTest.qWait(50)


# The touch minimum (ADAPTIVE 5.3): every visible enabled control reaches 44 x 44 in touch mode.
CONTROLS = ("QQuickAbstractButton", "QQuickItemDelegate", "QQuickSwitch", "QQuickSlider",
            "QQuickComboBox", "QQuickTextField", "QQuickTextArea", "QQuickTextInput")


def array_value(value):
    return value.toVariant() if hasattr(value, "toVariant") else value


def evaluated(item, expression):
    """Evaluate an attached QML property in the item's own context."""
    context = qmlContext(item)
    value, undefined = QQmlExpression(context, item, expression).evaluate()
    return None if undefined else value


def classes(item):
    names, mo = [], item.metaObject()
    while mo is not None:
        names.append(mo.className())
        nxt = mo.superClass()
        # item.metaObject() attaches the QMetaObject wrapper to `item` in Shiboken; if `item`
        # outlives the QQuickView/engine, the wrapper stays valid in BindingManager at the freed
        # C++ address, so a later QQuickItem allocated there is returned from childItems() as
        # a QMetaObject. Invalidate each walked wrapper so BindingManager drops the pointer.
        shiboken6.invalidate(mo)
        mo = nxt
    return names


def touch_assert(root, page, what):
    """Every visible, enabled control under `page` is at least 44 x 44 with the harness's touch
    flag on (the pages' controls take the touch floor from TextButton and ListRow).

    The password field's built-in reveal action is skipped: it is
    PlasmaExtras.ActionTextField's internal (`InlineActionIcon`), which a page cannot size; the
    field itself is the target that reaches 44 (see docs/parts/shell-quicksettings.md)."""
    if page is None:
        check(False, "touch mode: %s not found" % what)
        return
    found = [i for i in items(page)
             if i.isVisible() and i.property("enabled") is not False
             and any(c in CONTROLS for c in classes(i)) and "InlineActionIcon" not in classes(i)]
    small = [(i.objectName() or str(i.property("text") or "")[:24], round(i.width(), 1), round(i.height(), 1))
             for i in found if i.width() + 0.5 < 44 or i.height() + 0.5 < 44]
    check(len(found) >= 3 and not small,
          "touch mode: %s reaches 44 x 44 (%d controls, small: %r)" % (what, len(found), small))


def load(text, translator=None):
    tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
    tmp.write(text % {"ui": UI.as_uri()})
    tmp.close()
    view = QQuickView()
    view.rootContext().setContextObject(translator or context)
    view.setSource(QUrl.fromLocalFile(tmp.name))
    os.unlink(tmp.name)
    if view.status() == QQuickView.Error:
        raise SystemExit("page failed to load: " + "; ".join(e.toString() for e in view.errors()))
    root = view.rootObject()
    view.resize(round(root.width()), round(root.height()))
    view.show()
    QTest.qWait(100)
    return view, root


app = QGuiApplication(sys.argv[:1])
# The pointer away from every page: where it starts, at the top left, it hovers the header's back
# button, whose tooltip opens a window of its own a moment later. The offscreen platform gives
# that window the focus, and keys meant for the page are lost (the clipboard sheet's suite does
# the same). Only there: the offscreen platform has no pointer, and a real one is never moved.
if QGuiApplication.platformName() == "offscreen":
    QCursor.setPos(5000, 5000)
# Pin the text scale to its minimum (FusionMetrics.ts clamps to 0.85): the touch floors are raw
# 44 px, so the sweeps must hold at the strictest scale, not the container's default.
app.setFont(QFont(app.font().family(), 8))
context = Context()

# A probe in a process of its own, for what the suite's process cannot give: another text size
# (Kirigami's default font, which FusionMetrics reads, is taken once per process, Qt 6.12.1 and
# Kirigami 6.33 offscreen, so it is set here before the first view), another animation speed, or
# Qt's accessibility switched on. The harness is written to a file and shown in a view; the probe's
# own code follows the preamble with `view`, `root`, `animated`, the arguments (width, points, what)
# and the helpers.
PROBE_PREAMBLE = r"""
import json, sys
from pathlib import Path
from PySide6.QtCore import Property, Q_ARG, QMetaObject, QObject, QPointF, Qt, Q_RETURN_ARG, QUrl, Slot
from PySide6.QtGui import QAccessible, QCursor, QFont, QGuiApplication, QImage
from PySide6.QtQml import QQmlExpression, qmlContext
from PySide6.QtQuick import QQuickItem, QQuickView
from PySide6.QtTest import QTest
import shiboken6


def passed(message):
    print("PASS " + message, flush=True)


class Context(QObject):
    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    def i18nc(self, context, text):
        return text


class Configuration(QObject):
    # main.qml reads Plasmoid.configuration.startPage: the quick settings.
    def __init__(self):
        super().__init__()

    def startPage(self):
        return "main"

    startPage = Property(str, startPage)


class Plasmoid(QObject):
    def __init__(self):
        super().__init__()
        self._configuration = Configuration()

    def configuration(self):
        return self._configuration

    configuration = Property(QObject, configuration)


qml, width, points, palette, mode, what, animated = sys.argv[1:8]
width, points, animated = int(width), int(points), animated == "animated"
dark, touch = palette == "dark", mode == "touch"
app = QGuiApplication(sys.argv[:1])
app.setFont(QFont(app.font().family(), points))
# The pointer aside only where there is none to move: another platform's real pointer is left alone.
if QGuiApplication.platformName() == "offscreen":
    QCursor.setPos(5000, 5000)
translations = Context()
plasmoid = Plasmoid()
view = QQuickView()
view.rootContext().setContextObject(translations)
view.rootContext().setContextProperty("Plasmoid", plasmoid)
view.setSource(QUrl.fromLocalFile(qml))
if view.status() == QQuickView.Error:
    raise SystemExit("the view failed to load: " + "; ".join(e.toString() for e in view.errors()))
root = view.rootObject()
root.setProperty("dark", dark)
root.setProperty("touch", touch)
# A harness with a Backend gets no clipboard service unless it asks for one (the history is then
# this process's clipboard): there is none on this bus.
loader = root.findChild(QObject, "clipboardLoader")
if loader is not None and root.property("keepClipboardService") is not True:
    loader.setProperty("active", False)
view.resize(round(root.width()), round(root.height()))
view.show()
QTest.qWait(120)


def items(item):
    yield item
    for child in item.childItems():
        yield from items(child)


def find(name):
    return next((i for i in items(root) if i.objectName() == name and i.isVisible()), None)


def named(name):
    return next((i for i in items(root) if i.objectName() == name), None)


def same_item(a, b):
    return a is not None and b is not None and shiboken6.getCppPointer(a)[0] == shiboken6.getCppPointer(b)[0]


def evaluated(item, expression):
    return QQmlExpression(qmlContext(item), item, expression).evaluate()[0]


def classes(item):
    names, meta = [], item.metaObject()
    while meta is not None:
        names.append(meta.className())
        meta = meta.superClass()
    return names
"""


def run_probe(harness, width, points, dark, touch, what, body, animated=True):
    """A probe in a process of its own (PROBE_PREAMBLE, then `body`) on the `harness` QML: offscreen,
    in a throw-away HOME, with Plasma's animations on or off. Its PASS lines become checks; the
    caller checks the returned result."""
    with tempfile.TemporaryDirectory(prefix="pf-qs-probe-") as probe_home:
        qml = Path(probe_home) / "view.qml"
        qml.write_text(harness % {"ui": UI.as_uri()}, encoding="utf-8")
        extra = {}
        if not animated:
            # Reduced motion: the tokens read kdeglobals [KDE] AnimationDurationFactor, through the
            # units of Plasma's controls style (luxury_motion_test.py runs its factor 0 the same way).
            Path(probe_home, ".config").mkdir()
            Path(probe_home, ".config", "kdeglobals").write_text("[KDE]\nAnimationDurationFactor=0\n", encoding="utf-8")
            extra["QT_QUICK_CONTROLS_STYLE"] = "org.kde.desktop"
        return subprocess.run(
            [sys.executable, "-B", "-c", PROBE_PREAMBLE + body, str(qml), str(width), str(points),
             "dark" if dark else "light", "touch" if touch else "pointer", what, "animated" if animated else "reduced"],
            capture_output=True,
            text=True,
            timeout=180,
            env=dict(
                os.environ,
                HOME=probe_home,
                XDG_CONFIG_HOME=str(Path(probe_home) / ".config"),
                XDG_DATA_HOME=str(Path(probe_home) / ".local/share"),
                QT_QPA_PLATFORM="offscreen",
                QT_QUICK_BACKEND="software",
                **extra,
            ),
        )


def probe_passed(result, what):
    """The probe's own checks, then whether it ended well."""
    for line in [line[5:] for line in result.stdout.splitlines() if line.startswith("PASS ")]:
        check(True, line)
    check(
        result.returncode == 0 and "PROBE_OK" in result.stdout,
        what + f" (rc={result.returncode}, stderr={result.stderr.strip()[-400:]!r})",
    )


PRESENTATION = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Rectangle {
    id: root
    width: 324
    height: Math.ceil(page.implicitHeight)
    property bool dark: true
    property bool touch: false
    property bool panelOpen: true
    property string command: ""
    property var replies: []
    property var alerts: []
    property alias presentation: controller
    property string summary: controller.subtitle
    color: dark ? "#192030" : "#f4f6fc"
    FusionPalette { id: colors; dark: root.dark; touch: root.touch }
    FusionMetrics { id: sizes }
    QtObject {
        id: runner
        function run(command, callback) {
            root.command = command;
            root.replies.push(callback);
        }
    }
    PresentationController {
        id: controller
        execService: runner
        popupOpen: root.panelOpen
        onAttentionRequested: text => root.alerts = root.alerts.concat([text])
    }
    PresentationPage {
        id: page
        objectName: "presentation"
        backend: root
        pal: colors
        metrics: sizes
        pageWidth: root.width
    }
    function shortcut() { controller.toggle(true); }
    function refresh() { controller.refresh(); }
    function reply(code: int, output: string) { replies.shift()(code, output); }
}
"""


def test_presentation():
    view, root = load(PRESENTATION)
    page = find(root, "presentation")
    session, successor_session = "0123456789abcdef", "fedcba9876543210"
    good = dict(active=True, options={"excludeApps": True}, excludedApps="editor",
                kwinScriptActive=True, kwinScriptLoaded=True, warnings=[], session=session)
    partial = dict(good, partial=True, failedEnterSteps=["hideIcons"], canRetry=True,
                   warnings=["Icons still visible", "<b>Second warning</b>"],
                   virtualScreen={"requested": True, "supported": True, "message": "Choose a screen"})

    def reply(data, code=0):
        QMetaObject.invokeMethod(root, "reply", Q_ARG(int, code), Q_ARG(str, json.dumps(data)))
        QTest.qWait(30)

    def run(operation):
        QMetaObject.invokeMethod(root, operation)

    check(root.property("command").endswith("'status'"), "Opening Presentation only checks status")
    reply(partial)
    check(root.property("summary") == "Partial", "Presentation warns about incomplete settings")
    warnings = find(root, "presentation-warnings")
    tips = find(root, "presentation-info-banner")
    check(warnings and tips and warnings.mapToScene(QPointF()).y() < tips.mapToScene(QPointF()).y()
          and all(text in warnings.property("text") for text in partial["warnings"]),
          "All warnings precede portal tips and remain plain text")
    check(find(root, "presentation-impact").property("text").startswith("Desktop icons may still be visible."),
          "A failed step explains what might be exposed")
    page.setProperty("excludedAppsText", "unsaved.editor")
    page.setProperty("_userEditedApps", True)
    retry = find(root, "presentation-retry")
    check(retry and retry.property("text") == "Retry failed settings", "Retry targets activation")
    retry.forceActiveFocus(Qt.TabFocusReason)
    QTest.keyClick(view, Qt.Key_Return)
    check(root.property("command").endswith("'retry' '--session' '%s'" % session),
          "Keyboard retry uses saved settings and names the session it was offered for")
    # Another session replaced this one before the helper took its lock: nothing was retried and the
    # reply describes the newer session, whose own retry the page now offers.
    reply(dict(good, session=successor_session, partial=True, failedEnterSteps=["dnd"], canRetry=True,
               retrySkipped=True))
    impact = find(root, "presentation-impact").property("text")
    check(root.property("summary") == "Partial" and impact.startswith("Notifications may still appear.")
          and "Desktop icons" not in impact, "A retry for an earlier session shows the newer session instead")
    click(view, find(root, "presentation-retry"))
    check(root.property("command").endswith("'retry' '--session' '%s'" % successor_session),
          "The next retry names the newer session")
    reply(good)
    check(page.property("excludedAppsText") == "unsaved.editor", "Retry leaves pending app edits alone")
    check(root.property("summary") == "Active" and not find(root, "presentation-warnings")
          and not find(root, "presentation-retry"), "Recovery clears tile and page without toggling")
    click(view, find(root, "presentation-master-switch"))
    check(root.property("command").endswith("'exit'"), "Active switch requests restoration")
    failed = dict(good, failedSteps=["dnd_restore"], canRetryRestore=True)
    reply(dict(failed, error="restore_failed"), 1)
    check(root.property("summary") == "Restore failed", "Failed exit stays distinct from activation")
    run("refresh")
    reply(dict(active=False, error="state_read_failed", message="Could not read state file"), 1)
    retry = find(root, "presentation-retry")
    impact = find(root, "presentation-impact").property("text")
    check(root.property("summary") == "Restore failed" and retry and retry.property("text") == "Retry restore"
          and "Do Not Disturb" in impact and "Could not read state file" in impact
          and not find(root, "presentation-exclude-apps-switch")
          and not find(root, "presentation-excluded-apps-field"),
          "A failed check keeps the pending restore and says the check failed")
    run("refresh")
    reply(failed)
    check("Do Not Disturb" in find(root, "presentation-impact").property("text"),
          "Reopening identifies the setting that still needs restoring")
    check(not find(root, "presentation-exclude-apps-switch") and not find(root, "presentation-excluded-apps-field")
          and "already be off" in find(root, "presentation-impact").property("text"),
          "A partial exit cannot imply the old protection is still active")
    retry = find(root, "presentation-retry")
    check(retry and retry.property("text") == "Retry restore", "Restore action survives a status refresh")
    root.setProperty("touch", True)
    root.setProperty("dark", False)
    QTest.qWait(30)
    check(retry.height() >= 44 and retry.width() >= 44, "Retry restore has a touch-sized target")
    click(view, retry)
    check(root.property("command").endswith("'retry' '--restore' '--session' '%s'" % session),
          "Restore retry cannot toggle a new session")
    reply(dict(active=False))
    check(root.property("summary") == "Off", "Presentation turns off after restoration")
    # The helper records an exit before changing anything; one stopped part way resumes as a restore.
    run("refresh")
    reply(dict(good, failedSteps=["exit_interrupted"], canRetryRestore=True))
    retry = find(root, "presentation-retry")
    check("Some settings could not be restored." in find(root, "presentation-impact").property("text")
          and retry and retry.property("text") == "Retry restore",
          "An interrupted exit is offered as a restore, not as an activation retry")
    run("refresh")
    reply(dict(active=False))
    root.setProperty("panelOpen", False)
    run("refresh")
    run("shortcut")
    reply(partial)
    check(not array_value(root.property("alerts")), "A stale status reply cannot trigger an alert")
    reply(partial)
    check(array_value(root.property("alerts")) == ["Check Presentation settings"],
          "A failed shortcut only displays the generic message once")
    run("shortcut")
    reply(good)
    run("refresh")
    reply(dict(good, kwinScriptLoaded=False))
    check(root.property("summary") == "Unverified", "An unloaded exclusion script needs attention")
    recheck = find(root, "presentation-retry")
    check(recheck and recheck.property("text") == "Check again", "Unverified settings can be rechecked")
    click(view, recheck)
    check(root.property("command").endswith("'status'"), "Check again never changes settings")
    reply(dict(good, warnings=["W" * 160]))
    warnings = find(root, "presentation-warnings")
    check(warnings.property("paintedWidth") <= warnings.width() + 1 and warnings.property("lineCount") > 1,
          "An unbroken warning wraps within the page")
    root.setProperty("panelOpen", True)
    run("shortcut")
    reply(partial)
    check(len(array_value(root.property("alerts"))) == 1, "Success, refresh and open-panel shortcuts stay quiet")
    root.setProperty("panelOpen", False)
    run("shortcut")
    reply(dict(active=False, error="missing_helper", message="private detail"), 1)
    check(array_value(root.property("alerts")) == ["Check Presentation settings"] * 2
          and root.property("summary") == "Unverified", "A missing helper cannot leak details or imply Off")
    run("shortcut")
    run("shortcut")
    reply(dict(active=False))
    reply(partial)
    check(len(array_value(root.property("alerts"))) == 3 and root.property("summary") == "Partial",
          "A queued shortcut still reports its own failure once")
    run("refresh")
    # An older helper sends no session identifier and did not mark a failed exit, so its failed steps
    # may be settings the user was turning off: the page must not suggest turning Presentation back on.
    def manual_only():
        impact = find(root, "presentation-impact").property("text")
        return ("Turn Presentation off to restore your settings." in impact and "back on" not in impact
                and not find(root, "presentation-retry"))
    older = {key: value for key, value in good.items() if key != "session"}
    reply(dict(older, partial=True, failedEnterSteps=["hideIcons"], warnings=[]))
    check(manual_only(), "An older helper keeps manual recovery guidance")
    for unbound in (None, "0123456789ABCDEF"):
        run("refresh")
        reply(dict(good, partial=True, failedEnterSteps=["hideIcons"], canRetry=True, session=unbound))
        check(manual_only(), "Without a session identifier activation recovery stays manual")
        run("refresh")
        reply(dict(good, failedSteps=["dnd_restore"], canRetryRestore=True, session=unbound))
        check("Turn Presentation off again" in find(root, "presentation-impact").property("text")
              and not find(root, "presentation-retry"), "Without a session identifier restore recovery stays manual")
    view.close()
    view, root = load(PRESENTATION)
    reply(dict(active=False, excludedAppsKnown=False, excludedApps="", warnings=["Could not read exclusions"]))
    check(root.property("summary") == "Unverified", "Unreadable exclusions cannot imply a known list")
    click(view, find(root, "presentation-master-switch"))
    check(root.property("command").endswith("'enter'") and "--excluded-apps" not in root.property("command"),
          "Entering without an app list never writes fallback defaults over the user's list")
    reply(good)
    view.close()


test_presentation()

# Two bars of one plasmashell: each widget's controller asks the helper with its own runner, and
# both share Instances, which holds the clipboard protection every bar's clipboard view follows.
# Bar 1 sits in a Loader so that its widget can go, and bar 2 has no command runner at all.
PROTECTION = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
import "%(ui)s/global"

Rectangle {
    id: root
    width: 324
    height: Math.ceil(page.implicitHeight)
    property bool dark: true
    property bool touch: false
    property alias presentation: first
    property bool hidden: Instances.hideClipboardPreviews
    property bool covered: Instances.clipboardProtected
    property int generation: Instances.clipboardProtection
    property string command0: ""
    property string command1: ""
    property int pending0: 0
    property int pending1: 0
    property int requests: 0
    property int clipboardCalls: 0
    color: dark ? "#192030" : "#f4f6fc"
    FusionPalette { id: colors; dark: root.dark; touch: root.touch }
    FusionMetrics { id: sizes }
    readonly property var replies: [[], []]

    function send(bar: int, command, callback): void {
        root.requests += 1;
        root.replies[bar].push(callback);
        if (bar === 0) {
            root.command0 = command;
            root.pending0 = root.replies[0].length;
        } else {
            root.command1 = command;
            root.pending1 = root.replies[1].length;
        }
    }
    function ask(bar: int, operation: string): void {
        const controller = bar === 0 ? first : (bar === 2 ? bare : secondBar.item);
        if (!controller) {
            return;
        }
        if (operation === "toggle") {
            controller.toggle(true);
        } else if (operation === "refresh") {
            controller.refresh();
        } else if (operation === "enter") {
            controller.run("enter", false, false, true);
        } else {
            controller.run("exit", false, false, false);
        }
    }
    function reply(bar: int, code: int, output: string): void {
        root.replies[bar].shift()(code, output);
        if (bar === 0) {
            root.pending0 = root.replies[0].length;
        } else {
            root.pending1 = root.replies[1].length;
        }
    }
    function dropBar(): void {
        secondBar.active = false;
    }
    function restoreBar(): void { secondBar.active = true; }
    function setHidden(on: bool): bool { return Instances.setHideClipboardPreviews(on); }

    // What the clipboard service could be asked for: the protection must ask for none of it.
    property QtObject clipboard: QtObject {
        function choose(uuid: string): void { root.clipboardCalls += 1; }
        function copyText(text: string, hint: string): void { root.clipboardCalls += 1; }
        function copyPlainText(text: string, hint: string): void { root.clipboardCalls += 1; }
        function remove(uuid: string): void { root.clipboardCalls += 1; }
        function clearHistory(): void { root.clipboardCalls += 1; }
        function edit(uuid: string, text: string): string { root.clipboardCalls += 1; return ""; }
    }

    QtObject {
        id: firstRunner
        function run(command, callback): void { root.send(0, command, callback); }
    }
    PresentationController {
        id: first
        execService: firstRunner
        popupOpen: true
    }
    // The shared command runner outlives the bar that asked it to start Presentation.
    QtObject {
        id: secondRunner
        function run(command, callback): void { root.send(1, command, callback); }
    }
    Loader {
        id: secondBar
        active: true
        sourceComponent: PresentationController {
            execService: secondRunner
            popupOpen: true
        }
    }
    PresentationController {
        id: bare
        execService: null
        popupOpen: true
    }
    PresentationPage {
        id: page
        objectName: "presentation"
        backend: root
        pal: colors
        metrics: sizes
        pageWidth: root.width
    }
}
"""


def same_item(a, b):
    return a is not None and b is not None and shiboken6.getCppPointer(a)[0] == shiboken6.getCppPointer(b)[0]


def read_by_new_process(config_home):
    """What a new plasmashell reads from `config_home`: a process of its own, so the writer's
    settings cache cannot stand in for the file."""
    probe = f"""
import sys
from pathlib import Path
from PySide6.QtCore import QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
app = QGuiApplication(sys.argv[:1])
engine = QQmlEngine()
ui = Path({str(UI)!r}).resolve()
component = QQmlComponent(engine)
qml = "import QtQuick\\nimport \\u0022" + ui.as_uri() + "/global\\u0022\\n"
qml += "QtObject {{ property bool hidden: Instances.hideClipboardPreviews }}"
component.setData(qml.encode(), QUrl.fromLocalFile(str(ui / "PreferenceProbe.qml")))
root = component.create()
assert root is not None, [e.toString() for e in component.errors()]
print("HIDDEN" if root.property("hidden") else "SHOWN")
"""
    done = subprocess.run([sys.executable, "-B", "-c", probe], capture_output=True, text=True, timeout=60,
                          env=dict(os.environ, XDG_CONFIG_HOME=str(config_home)))
    assert done.returncode == 0, done.stderr[-400:]
    return done.stdout.strip()


def test_clipboard_protection():
    off = dict(active=False)
    good = dict(active=True, options={"excludeApps": True}, excludedApps="editor",
                kwinScriptActive=True, kwinScriptLoaded=True, warnings=[], session="0123456789abcdef")
    partial = dict(good, partial=True, failedEnterSteps=["hideIcons"], canRetry=True)
    later = "fedcba9876543210"
    preference_file = Path(HOME, ".config", "plasmafusion-privacy.ini")

    def state(root):
        return bool(root.property("hidden")), bool(root.property("covered")), int(root.property("generation"))

    def ask(root, bar, operation):
        QMetaObject.invokeMethod(root, "ask", Q_ARG(int, bar), Q_ARG(str, operation))
        QTest.qWait(10)

    def reply(root, bar, data, code=0):
        QMetaObject.invokeMethod(root, "reply", Q_ARG(int, bar), Q_ARG(int, code), Q_ARG(str, json.dumps(data)))
        QTest.qWait(20)

    def set_hidden(root, on):
        """The shared setter itself, as any other part of the shell would call it."""
        return QMetaObject.invokeMethod(root, "setHidden", Q_RETURN_ARG(bool), Q_ARG(bool, on))

    def keys(view, *keys_):
        for key in keys_:
            QTest.keyClick(view, key)

    def stored():
        return preference_file.read_text() if preference_file.exists() else None

    view, root = load(PROTECTION)
    hidden, covered, first_period = state(root)
    check(hidden and covered, "Clipboard views are covered until the helper says Presentation is off")
    switch = find(root, "presentation-hide-clipboard-switch")
    check(not switch.isEnabled(), "Hide clipboard previews is locked while the state of Presentation is unknown")
    before = stored()
    click(view, switch)
    keys(view, Qt.Key_Space, Qt.Key_Return)
    check(state(root)[0] and not set_hidden(root, False) and stored() == before,
          "Neither a click, keys nor the shared setter change the preference before Presentation is known off")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(state(root) == (True, False, first_period), "A reply that Presentation is off uncovers every bar's view")
    check(switch.isEnabled() and set_hidden(root, True), "With Presentation off the shared setter accepts the preference")

    ask(root, 1, "enter")
    covered_before_helper_reply = bool(root.property("covered"))
    assert covered_before_helper_reply, "activation must cover every bar before the helper answers"
    check(root.property("command1") == "enter" and int(root.property("pending1")) == 1,
          "The activation request is on its way and no reply has come")
    check(state(root) == (True, True, first_period + 1),
          "Starting Presentation covers every bar before the helper's reply")
    reply(root, 1, good)
    check(state(root)[2] == first_period + 1, "The activation reply keeps every bar covered in the same period")
    ask(root, 1, "exit")
    check(state(root)[1], "Asking to end Presentation keeps every bar covered")
    reply(root, 1, off)
    check(state(root) == (True, False, first_period + 1),
          "Ending Presentation uncovers every bar once the helper confirms it")

    ask(root, 1, "toggle")
    check(state(root)[1:] == (True, first_period + 2) and root.property("command1").endswith("'toggle'"),
          "A shortcut that may start Presentation covers at once")
    reply(root, 1, good)
    ask(root, 1, "toggle")
    reply(root, 1, off)
    check(not state(root)[1], "The shortcut's answer that Presentation ended uncovers every bar")

    # A start on bar 1 is on its way, and bar 0's check, asked after it, answers before it does:
    # which request was made first does not say which the helper carried out first.
    generation = state(root)[2]
    ask(root, 1, "enter")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(state(root)[1:] == (True, generation + 1),
          "A check that answers Off while another bar's start is pending cannot uncover")
    reply(root, 1, good)
    check(state(root)[1:] == (True, generation + 1),
          "The start's own answer keeps every bar covered, also when a newer check was made")
    # The other order: the start answers first, then the check that was made during it.
    ask(root, 1, "exit")
    reply(root, 1, off)
    check(not state(root)[1], "The exit's answer uncovers every bar")
    generation = state(root)[2]
    ask(root, 1, "enter")
    ask(root, 0, "refresh")
    reply(root, 1, good)
    check(state(root)[1:] == (True, generation + 1), "The start's answer covers every bar")
    reply(root, 0, off)
    check(state(root)[1:] == (True, generation + 1),
          "A check made during another bar's start cannot uncover after the start answered")

    # A start that fails leaves the session uncertain. The check made during it cannot show Off;
    # one made afterwards, when nothing is on its way, reconciles without anything polling.
    ask(root, 1, "exit")
    reply(root, 1, off)
    generation = state(root)[2]
    ask(root, 1, "enter")
    ask(root, 0, "refresh")
    asked = int(root.property("requests"))
    reply(root, 1, dict(active=False, error="lock_failed", message="private detail"), 1)
    check(state(root)[1:] == (True, generation + 1), "A start that fails leaves the session uncertain and covered")
    reply(root, 0, off)
    check(state(root)[1], "A check made during the failed start cannot uncover the uncertain session")
    check(int(root.property("requests")) == asked, "Nothing else is asked while the state is uncertain")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1], "A check made after the failed start shows Off and uncovers every bar")

    # The bar goes away before the start finishes. Even a check made after it left can race the start.
    ask(root, 1, "enter")
    ask(root, 0, "refresh")
    QMetaObject.invokeMethod(root, "dropBar")
    QTest.qWait(20)
    check(state(root)[1], "A bar that leaves with its start on its way leaves the session covered")
    reply(root, 0, off)
    check(state(root)[1], "A check made during the lost start cannot uncover what it may have begun")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(state(root)[1] and not switch.isEnabled() and not set_hidden(root, False),
          "An Off check after the bar left cannot uncover or allow an opt-out while the start is pending")
    ask(root, 0, "refresh")
    reply(root, 1, good)
    reply(root, 0, off)
    check(state(root)[1], "A check sent before the lost bar's start finished cannot uncover even if it answers later")
    ask(root, 0, "refresh")
    reply(root, 0, good)
    check(state(root)[1], "The surviving bar sees the session that started")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1], "A check made after the bar left shows Off and uncovers every bar")
    QMetaObject.invokeMethod(root, "restoreBar")
    QTest.qWait(20)

    # A start that cannot even be asked (no command runner) fails at once: uncertain, then reconciled.
    ask(root, 2, "enter")
    check(state(root)[1], "A start that cannot be sent leaves the session uncertain and covered")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1], "The next check uncovers every bar again")

    # Bar 0 asked before bar 1 started Presentation: its answer describes the state before that.
    ask(root, 0, "refresh")
    ask(root, 1, "toggle")
    reply(root, 0, off)
    check(state(root)[1], "A late status reply cannot uncover a session another bar is starting")
    reply(root, 1, good)
    # Bar 0 asked before bar 1 ended it: its answer describes the session that just ended.
    ask(root, 0, "refresh")
    ask(root, 1, "toggle")
    generation = state(root)[2]
    reply(root, 1, off)
    check(not state(root)[1], "The exit's answer uncovers every bar")
    reply(root, 0, good)
    check(not state(root)[1] and state(root)[2] == generation,
          "A reply older than the exit's answer cannot bring the old session back")

    # A session started without Fusion (the helper run by hand) shows when a bar next checks.
    switch = find(root, "presentation-hide-clipboard-switch")
    generation = state(root)[2]
    ask(root, 0, "refresh")
    reply(root, 0, good)
    check(state(root)[1:] == (True, generation + 1), "A session started elsewhere is covered by the first check that sees it")
    check(not switch.isEnabled() and not set_hidden(root, False),
          "While a session is on, neither the switch nor the shared setter changes the preference")
    ask(root, 0, "refresh")
    reply(root, 0, good)
    check(state(root)[2] == generation + 1, "The next check of the same session starts no new period")
    # Another session, with no Off observed in between: the helper names each one.
    ask(root, 0, "refresh")
    reply(root, 0, dict(good, session=later))
    check(state(root)[1:] == (True, generation + 2),
          "A different helper session starts a new protection period without an Off in between")
    ask(root, 0, "refresh")
    reply(root, 0, dict(good, session=later))
    check(state(root)[2] == generation + 2, "The same session seen again keeps the period")
    ask(root, 0, "refresh")
    reply(root, 0, {k: v for k, v in good.items() if k != "session"})
    check(state(root)[1:] == (True, generation + 3),
          "An active answer without a session identity cannot vouch for the same session")
    ask(root, 0, "refresh")
    reply(root, 0, dict(good, session="not-a-session"))
    check(state(root)[1:] == (True, generation + 4), "Nor can one with an invalid session identity")
    ask(root, 1, "exit")
    reply(root, 1, off)
    check(not state(root)[1] and switch.isEnabled(), "The exit's answer uncovers every bar and unlocks the switch")
    ask(root, 0, "refresh")
    reply(root, 0, dict(active=False, error="state_read_failed", message="Could not read state file"), 1)
    generation = state(root)[2]
    check(state(root)[1], "A failed check leaves the session uncertain, which is covered")
    ask(root, 0, "refresh")
    reply(root, 0, good)
    check(state(root)[1:] == (True, generation + 1),
          "A session first seen while the state was uncertain starts a new period")
    ask(root, 1, "exit")
    reply(root, 1, off)
    check(not state(root)[1] and switch.isEnabled(), "The exit's answer uncovers every bar and unlocks the switch again")

    ask(root, 1, "toggle")
    reply(root, 1, partial)
    check(state(root)[1], "A session that only partly took effect stays covered")
    ask(root, 1, "exit")
    reply(root, 1, dict(good, failedSteps=["dnd_restore"], canRetryRestore=True, error="restore_failed"), 1)
    check(state(root)[1], "An unfinished restore keeps every bar covered")
    ask(root, 0, "refresh")
    reply(root, 0, dict(active=False, failedSteps=["dnd_restore"]))
    check(state(root)[1], "A reply that says the session is off but lists a setting it could not restore keeps every bar covered")
    ask(root, 0, "refresh")
    reply(root, 0, dict(active=False, failedSteps=["dnd_restore"], error="restore_failed"), 1)
    check(state(root)[1], "A failed restore that says the session is off keeps every bar covered as well")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1], "A check that shows the restore finished uncovers every bar")

    switch = find(root, "presentation-hide-clipboard-switch")
    check(switch is not None and switch.isEnabled(), "Hide clipboard previews can be changed while Presentation is off")
    generation = state(root)[2]
    ask(root, 0, "refresh")
    reply(root, 0, dict(active=False, error="state_read_failed", message="Could not read state file"), 1)
    check(state(root)[1:] == (True, generation + 1),
          "A failed check covers again until a reply confirms Presentation is off")
    check(not switch.isEnabled(), "Hide clipboard previews waits as well while the state of Presentation is unknown")
    before = stored()
    click(view, switch)
    keys(view, Qt.Key_Space, Qt.Key_Return)
    check(state(root)[0] and not set_hidden(root, False) and stored() == before,
          "While the state is unknown, neither click, keys nor the shared setter change the preference")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1] and switch.isEnabled(), "The next good check uncovers again and unlocks the switch")
    ask(root, 1, "refresh")
    reply(root, 1, dict(active=False, error="missing_helper"), 1)
    check(state(root)[1], "A missing helper cannot imply that Presentation is off")
    ask(root, 1, "refresh")
    reply(root, 1, off)
    ask(root, 0, "refresh")
    reply(root, 0, dict(active=False, error="missing_helper", message="private detail"), 1)
    # Only a confirmed Off permits changing the preference, and a missing helper cannot establish
    # Off: the switch stays locked, and Reveal once, per view, is the way to the sheet then.
    check(state(root)[1] and not switch.isEnabled(),
          "Without the helper the views stay covered and Hide clipboard previews stays locked")
    before = stored()
    click(view, switch)
    keys(view, Qt.Key_Space, Qt.Key_Return)
    check(state(root)[0] and not set_hidden(root, False) and stored() == before,
          "Without the helper, neither click, keys nor the shared setter change the preference")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    check(not state(root)[1], "A helper that answers again uncovers every bar")

    ask(root, 1, "toggle")
    ask(root, 1, "toggle")
    check(int(root.property("pending1")) == 1, "A second shortcut waits for the first answer")
    reply(root, 1, dict(active=False, error="lock_failed", message="private detail"), 1)
    check(state(root)[1] and int(root.property("pending1")) == 0,
          "A failed activation stays covered and drops the toggles queued behind it")
    ask(root, 1, "refresh")
    reply(root, 1, off)

    switch = find(root, "presentation-hide-clipboard-switch")
    check(switch is not None and bool(switch.property("checked")) and switch.isEnabled(),
          "Presentation offers Hide clipboard previews, on by default, while Presentation is off")
    check("Hide clipboard previews" in find(root, "presentation-hide-clipboard-row").property("title"),
          "The switch is named for what it hides")
    root.setProperty("touch", True)
    QTest.qWait(30)
    check(switch.height() >= 44 and switch.width() >= 44, "Hide clipboard previews has a touch-sized target")
    root.setProperty("touch", False)
    QTest.qWait(30)
    click(view, switch)
    check(state(root)[:2] == (False, False), "Turning Hide clipboard previews off holds on every bar")
    check(preference_file.is_file() and "hideClipboardPreviews=false" in preference_file.read_text(),
          "The opt-out is kept in this computer's own settings file")
    # The writer keeps the boolean in its cache. A new plasmashell loads the file, where the opt-out
    # is text, and must read it the same way.
    check(read_by_new_process(preference_file.parent) == "SHOWN",
          "A new process reads the stored opt-out and starts with the views uncovered")
    for stored, expected in (("true", "HIDDEN"), ("false", "SHOWN"), ("False", "HIDDEN"),
                             ("maybe", "HIDDEN"), ("", "HIDDEN"), (None, "HIDDEN")):
        case = Path(HOME, "stored-" + ("absent" if stored is None else "empty" if stored == "" else stored))
        case.mkdir()
        if stored is not None:
            (case / "plasmafusion-privacy.ini").write_text("[General]\nhideClipboardPreviews=" + stored + "\n")
        check(read_by_new_process(case) == expected,
              "A new process reads a stored %s as %s" % ("absent value" if stored is None else repr(stored),
                                                          "protected" if expected == "HIDDEN" else "unprotected"))
    ask(root, 1, "toggle")
    reply(root, 1, good)
    check(state(root)[:2] == (False, False), "The opt-out holds while Presentation is on")
    # The page is on bar 0, which never heard of bar 1's session: the lock follows the shared answer.
    check(not switch.isEnabled(), "Hide clipboard previews cannot change while Presentation is on")
    click(view, switch)
    check(not state(root)[0], "A click on the disabled switch changes nothing")
    ask(root, 1, "toggle")
    reply(root, 1, off)
    click(view, switch)
    check(state(root)[:2] == (True, False), "Turning it back on waits for the next Presentation")
    ask(root, 1, "toggle")
    check(state(root)[1], "With the preference on, the next start covers every bar again")
    reply(root, 1, good)
    ask(root, 1, "toggle")
    reply(root, 1, off)
    view.close()

    # The next plasmashell (a new engine) reads the file, not the widgets that just left.
    view, root = load(PROTECTION)
    switch = find(root, "presentation-hide-clipboard-switch")
    check(state(root) == (True, True, first_period), "A new start begins covered with the preference from the file")
    click(view, switch)
    check(state(root)[0] and not switch.isEnabled(), "After a start, the switch is locked until Presentation is known off")
    reply(root, 0, off)
    click(view, switch)
    check(state(root)[:2] == (False, False), "The opt-out holds for every opening and bar")
    view.close()
    view, root = load(PROTECTION)
    check(state(root)[:2] == (False, False), "The opt-out is remembered by the next start")
    reply(root, 0, off)
    click(view, find(root, "presentation-hide-clipboard-switch"))
    check("hideClipboardPreviews=true" in preference_file.read_text(), "Turning it on is kept as well")
    check(state(root)[:2] == (True, False), "After a start with Presentation off, nothing is covered")
    ask(root, 0, "refresh")
    reply(root, 0, off)
    requests = int(root.property("requests"))
    QTest.qWait(800)
    check(int(root.property("requests")) == requests and int(root.property("pending0")) == 0
          and int(root.property("pending1")) == 0,
          "Nothing is asked of the helper while idle")
    check(int(root.property("clipboardCalls")) == 0, "The protection never touches the clipboard service")
    view.close()


test_clipboard_protection()

# The opt-out row (PresentationPage.qml's Hide clipboard previews) in the sheet's narrowest and
# largest text: it wraps, the switch stays inside the row and is reachable by Tab, and its keys
# work. A process of its own per text size, which reads back the text size the page and the row
# render at: Kirigami's default font is taken once per process (run_probe).
OPT_OUT_ROW_PROBE = r"""
QMetaObject.invokeMethod(root, "reply", Q_ARG(int, 0), Q_ARG(int, 0), Q_ARG(str, json.dumps({"active": False})))
QTest.qWait(20)
row = find("presentation-hide-clipboard-row")
switch = find("presentation-hide-clipboard-switch")
texts = ({i.property("text"): i for i in items(row)
          if any(c.startswith("QQuickText") for c in classes(i)) and i.property("text")} if row is not None else {})
labels = ([texts["Hide clipboard previews"], next(i for text, i in texts.items() if text.startswith("Cover the clipboard sheet"))]
          if "Hide clipboard previews" in texts
          and any(text.startswith("Cover the clipboard sheet") for text in texts) else [])
scale = evaluated(root, "sizes.ts")
sizes = [evaluated(i, "font.pointSize") for i in labels]
assert abs(scale - max(0.85, min(1.6, points / 9.75))) < 0.01, "the page must render at the text size asked for (ts %r)" % scale
assert len(labels) == 2 and all(abs(size - evaluated(i, "px") * scale * 0.75) < 0.01 for size, i in zip(sizes, labels)), (
    "the row's texts must render at that text scale (%r)" % sizes)
passed("Hide clipboard previews renders at the text size asked for (%s: text scale %.2f, title %.1f pt, subtitle %.1f pt)"
       % (what, scale, sizes[0], sizes[1]))
assert row is not None and switch is not None and switch.isEnabled() and len(labels) == 2
passed("Hide clipboard previews is there and unlocked (%s)" % what)
assert (labels[1].property("text").startswith("Cover the clipboard sheet")
        and all(i.property("truncated") is False and i.property("paintedWidth") <= i.width() + 1 for i in labels)
        and labels[0].height() > 0 and labels[1].y() >= labels[0].y() + labels[0].height() - 1)
passed("Title and subtitle wrap inside the row (%s)" % what)
right = switch.mapToItem(row, QPointF(switch.width(), 0)).x()
assert (0 <= switch.x() and right <= row.width() + 0.5 and switch.y() >= -0.5
        and switch.y() + switch.height() <= row.height() + 0.5
        and switch.height() >= (44 if touch else 22) and switch.width() >= (44 if touch else 40))
passed("The switch stays inside the row (%s)" % what)
assert row.width() <= root.width() + 0.5 and find("presentation").width() <= root.width() + 0.5
passed("The row and the page stay as wide as the sheet (%s)" % what)
if not touch:
    # The option before it: the cursor effects one, or the one before that if Reduce motion
    # disables it.
    for name in ("presentation-cursor-fx-switch", "presentation-virtual-screen-switch",
                 "presentation-virtual-desktop-switch"):
        previous = find(name)
        previous.forceActiveFocus(Qt.TabFocusReason)
        if same_item(view.activeFocusItem(), previous):
            break
    assert same_item(view.activeFocusItem(), previous)
    passed("An option before it takes the focus (%s)" % what)
    QTest.keyClick(view, Qt.Key_Tab)
    assert same_item(view.activeFocusItem(), switch)
    passed("Tab reaches Hide clipboard previews after the last option (%s)" % what)
    assert bool(switch.property("visualFocus"))
    passed("The focused switch shows its focus ring (%s)" % what)
    QTest.keyClick(view, Qt.Key_Space)
    assert root.property("hidden") is False
    passed("Space turns Hide clipboard previews off (%s)" % what)
    QTest.keyClick(view, Qt.Key_Return)
    assert root.property("hidden") is True
    passed("Return turns it on again (%s)" % what)
view.close()
print("PROBE_OK")
"""


def test_clipboard_opt_out_row():
    # The row in the sheet's narrowest and widest text: it wraps, the switch stays inside the row
    # and reachable by Tab, and its keys work.
    for what, width, points, dark, touch in (("narrow", 240, 8, True, False),
                                              ("large text", 324, 15, False, False),
                                              ("narrow, large text and touch", 260, 15, False, True)):
        result = run_probe(PROTECTION.replace("width: 324", "width: %d" % width), width, points, dark, touch, what,
                           OPT_OUT_ROW_PROBE)
        probe_passed(result, "the opt-out row passes at %s (%d px, %d pt%s)"
                     % (what, width, points, ", touch" if touch else ""))


test_clipboard_opt_out_row()

# ---- Power mode chooser (P7)
view, root = load(PROFILES)
rows = [find(root, "profile-" + p) for p in ("power-saver", "balanced", "performance")]
check(all(rows), "the chooser lists the three profiles the daemon offers")
check(rows[1].property("selected") and rows[1].property("trailingPath") and not rows[0].property("trailingPath"),
      "the active profile is marked")
check(not rows[2].isEnabled() and rows[2].property("status") == "Unavailable",
      "inhibited Performance is listed as unavailable and cannot be chosen")
note = find(root, "profile-note")
check(note is not None and "disabled" in note.property("text") and "Steam has requested" in note.property("text"),
      "the reason and the holders show under the list")
click(view, rows[2])
check(root.property("calls") == "", "a click on inhibited Performance switches nothing")
click(view, rows[0])
check(root.property("calls") == "set power-saver", "a click on Power saver chooses it directly")
root.setProperty("reason", "")
QTest.qWait(50)
rows = [find(root, "profile-" + p) for p in ("power-saver", "balanced", "performance")]
check(rows[2].isEnabled() and find(root, "profile-note").property("text") == "Steam has requested Power saver",
      "without the inhibition Performance can be chosen and only the holder is named")
click(view, rows[2])
check(root.property("calls").endswith("set performance"), "a click on Performance chooses it")
root.setProperty("list", ["balanced", "power-saver"])
QTest.qWait(50)
check(find(root, "profile-performance") is None, "a profile the daemon does not offer is not listed")
# ---- Touch mode: the Profiles page's controls reach 44 x 44 (ADAPTIVE 5.3).
root.setProperty("touch", True)
QTest.qWait(120)
touch_assert(root, find(root, "profilesPage"), "the Profiles page")
check(not any(isinstance(m, QMetaObject) and shiboken6.isValid(m) for m in gc.get_referents(note)),
      "classes() leaves no valid QMetaObject wrapper attached to inspected items")
root.setProperty("touch", False)
view.close()
del view, root, rows, note
gc.collect()
check(not any(isinstance(w, QQuickItem) for w in shiboken6.getAllValidWrappers()),
      "tearing down the Profiles view leaves no QQuickItem wrappers behind")

# ---- Keep awake for a while (F7)
view, root = load(KEEPAWAKE)
state = find(root, "keepawake-state")
check(all(find(root, "keepawake-" + c) for c in ("1h", "4h", "until", "off")), "the page offers 1 hour, 4 hours, until a time and until turned off")
check(find(root, "keepawake-time") is None, "the time chooser is folded away at first")
click(view, find(root, "keepawake-1h"))
click(view, find(root, "keepawake-4h"))
check(root.property("calls") == "hours 1; hours 4", "1 hour and 4 hours start a timed Keep awake (%s)" % root.property("calls"))
click(view, find(root, "keepawake-off"))
check(root.property("calls").endswith("; toggle"), "until turned off, while off, is the tile's own click: on until turned off")
click(view, find(root, "keepawake-until"))
spin = find(root, "keepawake-time")
check(spin is not None and find(root, "keepawake-start") is not None, "Until… shows the time chooser and Start")
start_value = spin.property("value")
check(start_value % 15 == 0 and spin.property("stepSize") == 15, "the time chooser offers quarter hours (%s)" % start_value)
spin.setProperty("value", 17 * 60 + 30)
click(view, find(root, "keepawake-start"))
check(root.property("calls").endswith("; until 1050"), "Start keeps it awake until the chosen time (%s)" % root.property("calls"))
check(find(root, "keepawake-time") is None, "and folds the chooser away")
root.setProperty("active", True)
root.setProperty("timed", True)
QTest.qWait(50)
check(state.property("text") == "On until %1 (%2 left)" and find(root, "keepawake-off").property("primary") is False,
      "timed: the page says when it ends and how long is left")
click(view, find(root, "keepawake-off"))
check(root.property("calls").endswith("; until turned off"), "until turned off, while timed, keeps it on without the end")
root.setProperty("timed", False)
QTest.qWait(50)
check(state.property("text") == "On until turned off" and find(root, "keepawake-off").property("primary"),
      "untimed: the page says until turned off and marks that choice")
# ---- Touch mode: every control on the Bluetooth page reaches 44 x 44 (ADAPTIVE 5.3).
root.setProperty("touch", True)
QTest.qWait(120)
touch_assert(root, find(root, "bluetoothPage"), "the Bluetooth page")
root.setProperty("touch", False)
view.close()
del view, root, state, spin
gc.collect()
check(not any(isinstance(w, QQuickItem) for w in shiboken6.getAllValidWrappers()),
      "tearing down the Keep awake view leaves no QQuickItem wrappers behind")

# ---- Touch mode: the other sub-pages' controls reach 44 x 44 (ADAPTIVE 5.3).
view, root = load(SUBPAGES)
# The text scale pinned above is what makes the sweeps strict: 44 x 0.85 snaps to 37.
check(root.property("px44") < 40, "the suite runs at the minimum text scale (px(44) = %s)" % root.property("px44"))
wifi = find(root, "wifiPage")
check(find(wifi, "wifi-portal-card") is None,
      "Wi-Fi page has no portal card without explicit cached portal evidence")
root.setProperty("captivePortal", True)
QTest.qWait(100)
card = find(wifi, "wifi-portal-card")
note = find(wifi, "wifi-portal-note")
signin = find(wifi, "wifi-portal-signin")
recheck = find(wifi, "wifi-portal-recheck")
check(card is not None and note is not None and signin is not None and recheck is not None,
      "the Wi-Fi page shows the captive-portal sign-in card with Sign in and Recheck controls")
rows_outside = [i for i in items(wifi) if i.objectName() == "wifi-row"]
check(card not in rows_outside and card.parent() == wifi
      and all(item.parent() != card for item in rows_outside),
      "the portal card is separate from every Wi-Fi row")
check(evaluated(note, "Accessible.name") == note.property("text")
      and evaluated(note, "Accessible.role === Accessible.StaticText") is True
      and note.property("activeFocusOnTab") is False,
      "the portal status note has static-text accessibility and is non-focusable")
check(card.property("width") <= wifi.width() and card.property("height") > 0
      and card.mapToItem(wifi, 0, card.property("height")).y() <= wifi.height(),
      "the portal card fits cleanly inside the Wi-Fi page width and height")
check(signin.property("primary") is True and signin.property("text") == "Sign in"
      and evaluated(signin, "Accessible.name") == "Sign in to network",
      "Sign in is a primary button with a descriptive accessible name")
check(array_value(root.property("connectionRequest")) == []
      and root.property("portalOpenCalls") == 0 and root.property("portalRecheckCalls") == 0,
      "showing the portal card dispatches no probe, browser launch or connection request")
click(view, signin)
check(root.property("portalOpenCalls") == 1 and array_value(root.property("connectionRequest")) == [],
      "clicking Sign in invokes openCaptivePortal once without touching Wi-Fi association")
click(view, recheck)
check(root.property("portalRecheckCalls") == 1,
      "clicking Recheck invokes recheckCaptivePortal once")
root.setProperty("portalBusy", True)
QTest.qWait(50)
check(not signin.isEnabled() and not recheck.isEnabled() and signin.property("text") == "Checking…"
      and "Checking sign-in page" in note.property("text"),
      "busy state disables double-clicks and explains resolution in progress")
click(view, signin)
check(root.property("portalOpenCalls") == 1,
      "clicking Sign in while busy is ignored")
root.setProperty("portalBusy", False)
root.setProperty("portalRechecking", True)
QTest.qWait(50)
check(not signin.isEnabled() and not recheck.isEnabled() and recheck.property("text") == "Rechecking…",
      "rechecking state disables both Sign in and Recheck buttons")
click(view, signin)
check(root.property("portalOpenCalls") == 1,
      "clicking Sign in while rechecking is ignored")
root.setProperty("portalRechecking", False)
root.setProperty("portalLaunched", True)
QTest.qWait(50)
check("opened in your browser" in note.property("text"),
      "launched state explains that the sign-in page opened in the browser")
root.setProperty("portalError", "Timed out looking for the sign-in page.")
QTest.qWait(50)
portal_err = find(wifi, "wifi-portal-error")
check(portal_err is not None and evaluated(portal_err, "Accessible.role === Accessible.AlertMessage") is True
      and signin.isEnabled(),
      "inline portal error uses AlertMessage role and keeps Sign in recoverable")
root.setProperty("portalError", "")
root.setProperty("portalLaunched", False)
QMetaObject.invokeMethod(signin, "forceActiveFocus")
QTest.qWait(50)
check(signin.property("activeFocus") is True, "Sign in button can hold keyboard focus")
rows_before = [i for i in items(wifi) if i.objectName() == "wifi-row"]
QMetaObject.invokeMethod(root, "changeNetwork", Q_ARG(str, "SecurityType"), Q_ARG("QVariant", -1))
network_list = evaluated(rows_before[0], "ListView.view")
network_list.setProperty("currentIndex", 0)
QMetaObject.invokeMethod(network_list, "forceActiveFocus")
QTest.qWait(50)
QTest.keyClick(view, Qt.Key_Space)
QTest.qWait(50)
request = root.property("connectionRequest")
request = request.toVariant() if hasattr(request, "toVariant") else request
check(request == ["/d/1", "/s/2", "Neighbour", -1, 0],
      "keyboard activation on an open network row is preserved with the portal card shown")
QMetaObject.invokeMethod(root, "changeNetwork", Q_ARG(str, "SecurityType"), Q_ARG("QVariant", 1))
root.setProperty("connectionRequest", [])
root.setProperty("acceptConnection", False)
QMetaObject.invokeMethod(signin, "forceActiveFocus")
QTest.qWait(40)
root.setProperty("captivePortal", False)
QTest.qWait(100)
check(find(wifi, "wifi-portal-card") is None,
      "the portal card disappears when cached portal evidence is no longer available")
back_btn = next(i for i in items(wifi) if evaluated(i, "Accessible.name") == "Back to quick settings")
check(back_btn.property("activeFocus") is True,
      "focus returns to Back when a focused portal card button disappears")
check(find(wifi, "wifi-connection-error") is not None,
      "an ordinary connection error remains visible after the portal card clears")
error_row = rows_before[0]
QMetaObject.invokeMethod(error_row, "connect")
field = next(i for i in items(error_row) if "QQuickTextField" in classes(i))
field.setProperty("text", "secret123")
connect_button = next(i for i in items(error_row) if i.property("text") == "Connect")
connect_button.clicked.emit()
QTest.qWait(50)
check(error_row.property("expanded") and field.property("text") == "secret123"
      and array_value(root.property("connectionRequest")) == ["/d/1", "/s/2", "Neighbour", 1, 9],
      "existing password-entry submission stays independent of the portal card")
root.setProperty("acceptConnection", True)
root.setProperty("captivePortal", True)
root.setProperty("touch", True)
QTest.qWait(150)
touch_assert(root, find(root, "wifiPage"), "the Wi-Fi page with the portal card")
card = find(wifi, "wifi-portal-card")
settings = next(i for i in items(wifi) if i.property("text") == "Network settings")
check(card is not None and card.isVisible() and card.property("height") > 0
      and card.mapToItem(wifi, 0, card.property("height")).y() <= wifi.height(),
      "the portal card fits inside the touch Wi-Fi page")
check(settings.isVisible() and settings.mapToItem(wifi, 0, settings.property("height")).y() <= wifi.height(),
      "the Network settings footer remains visible with the portal card shown")
root.setProperty("captivePortal", False)
root.setProperty("touch", False)
QTest.qWait(100)
root.setProperty("touch", True)
QTest.qWait(150)
touch_assert(root, find(root, "audioPage"), "the Audio page")
# The applications tab and its stream row (the routing combo) exist only when a stream plays.
audio = find(root, "audioPage")
tabs = next(i for i in items(audio) if "QQuickTabBar" in classes(i))
tabs.setProperty("currentIndex", 2)
QTest.qWait(120)
row = next((i for i in items(audio) if i.property("text") == "Test application"), None)
check(row is not None and row.isVisible(), "the applications tab shows the playing stream's row")
slider = next((i for i in items(audio) if "QQuickSlider" in classes(i)), None)
check(slider is not None and slider.isVisible() and slider.isEnabled() and slider.height() + 0.5 >= 44,
      "the stream row's volume slider is enabled and 44 px tall (%s)" % (round(slider.height(), 1) if slider else None))
touch_assert(root, find(root, "audioPage"), "the Audio page (Applications tab)")
touch_assert(root, find(root, "devicesPage"), "the Devices page")
touch_assert(root, find(root, "vpnPage"), "the VPN & Tailscale page")
touch_assert(root, find(root, "accessibilityPage"), "the Accessibility page")
a11y_switch_names = (
    "a11y-grayscale-switch",
    "a11y-highcontrast-switch",
    "a11y-reducemotion-switch",
    "a11y-largetext-switch",
)
root.setProperty("a11yReady", False)
QTest.qWait(50)
check(
    all(not find(root, sw).isEnabled() for sw in a11y_switch_names),
    "Accessibility switches stay disabled before initial state is ready",
)
root.setProperty("a11yReady", True)
QTest.qWait(50)
check(
    all(find(root, sw).isEnabled() for sw in a11y_switch_names),
    "Accessibility switches enable once initial state is ready",
)
click(view, find(root, "vpn-nm-row-0"))
click(view, find(root, "vpn-tailscale-node-0"))
click(view, find(root, "a11y-grayscale-switch"))
check("activateVpn:/c/vpn1" in root.property("extraCalls")
      and "ts.exit:100.64.0.10" in root.property("extraCalls")
      and "a11y.gray:true" in root.property("extraCalls"),
      "VPN and Accessibility page clicks dispatch backend actions (%s)" % root.property("extraCalls"))
display = find(root, "displayPage")
touch_assert(root, display, "the Display page")
pcts = [i for i in items(display) if i.property("text") and str(i.property("text")).endswith("%")]
check(len(pcts) >= 2 and all((evaluated(i, "font.features") or {}).get("tnum") == 1 for i in pcts),
      "DisplayPage percentage readouts set tabular numerals (tnum=1): %r" % [evaluated(i, "font.features") for i in pcts])
touch_assert(root, find(root, "wifiPage"), "the Wi-Fi page")
wifi = find(root, "wifiPage")
for row in [i for i in items(wifi) if i.objectName() == "wifi-row"]:
    QMetaObject.invokeMethod(row, "connect")
QTest.qWait(80)
field = next(i for i in items(wifi) if "QQuickTextField" in classes(i))
field.setProperty("text", "secret123")
edit = next(i for i in items(wifi) if i.property("text") == "Change name and password…")
edit.clicked.emit()
QTest.qWait(120)
touch_assert(root, find(root, "wifiPage"), "the Wi-Fi page (row expanded, hotspot editing)")
root.setProperty("hotspotOn", True)
QTest.qWait(120)
touch_assert(root, find(root, "wifiPage"), "the Wi-Fi page (hotspot on)")
rows = [i for i in items(wifi) if i.objectName() == "wifi-row"] if wifi else []
check(rows and all(r.height() + 0.5 >= 44 for r in rows),
       "touch mode: the Wi-Fi network rows reach 44 x 44 (%d rows)" % len(rows))
# A rejected dispatch must not discard the password; a successful handoff and cancellation do.
row = rows[0]
field = next(i for i in items(row) if "QQuickTextField" in classes(i))
button = next(i for i in items(row) if i.property("text") == "Connect")
row.setProperty("expanded", False)
QMetaObject.invokeMethod(row, "connect")
field.setProperty("text", "fixture-pass")
root.setProperty("acceptConnection", False)
button.clicked.emit()
QTest.qWait(50)
check(row.property("expanded") and field.property("text") == "fixture-pass",
      "a rejected Wi-Fi dispatch keeps the password form and its text")
check(find(wifi, "wifi-connection-error") is not None,
      "a rejected Wi-Fi dispatch exposes its error in the page")
request = root.property("connectionRequest")
request = request.toVariant() if hasattr(request, "toVariant") else request
check(request == ["/d/1", "/s/2", "Neighbour", 1, 12],
      "Wi-Fi dispatch carries the selected identity and password length")
root.setProperty("acceptConnection", True)
button.clicked.emit()
QTest.qWait(50)
check(not row.property("expanded") and field.property("text") == "",
      "a successful Wi-Fi handoff clears and closes the password form")
QMetaObject.invokeMethod(row, "connect")
field.setProperty("text", "fixture-pass")
QMetaObject.invokeMethod(row, "connect")
QTest.qWait(50)
check(not row.property("expanded") and field.property("text") == "",
      "collapsing the Wi-Fi password form clears its text")
QMetaObject.invokeMethod(row, "connect")
field.setProperty("text", "fixture-pass")
QMetaObject.invokeMethod(root, "changeNetwork", Q_ARG(str, "SecurityType"), Q_ARG("QVariant", 6))
QTest.qWait(50)
check(not row.property("expanded") and field.property("text") == "",
      "a Wi-Fi security change clears the old password attempt")
QMetaObject.invokeMethod(row, "connect")
field.setProperty("text", "fixture-pass")
QMetaObject.invokeMethod(root, "changeNetwork", Q_ARG(str, "Uuid"), Q_ARG("QVariant", "saved-elsewhere"))
QTest.qWait(50)
check(not row.property("expanded") and field.property("text") == "",
      "a profile saved elsewhere clears the old password attempt")
view.close()

FAVORITE_OUTPUTS = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
import "%(ui)s/global"
Rectangle {
    id: root
    width: 324
    height: 430
    color: colors.dark ? "#192030" : "#f4f6fc"
    property bool dark: true
    property bool touch: false
    property int selections: 0
    property alias favoriteOutputs: favorites
    FusionPalette { id: colors; dark: root.dark; touch: root.touch }
    FusionMetrics { id: sizes }
    property QtObject audio: QtObject {
        readonly property ListModel sinkModel: ListModel {}
        readonly property ListModel sourceModel: ListModel {}
        readonly property ListModel cardModel: ListModel {}
        readonly property var playbackModel: []
        readonly property var recordingModel: []
        function setDefault(device) { root.selections++; }
        function openSettings() {}
    }
    Component.onCompleted: {
        for (const output of outputs) {
            audio.sinkModel.append({Name: output.name, Description: output.description, PulseObject: output, Muted: false});
        }
        audio.sourceModel.append({Name: "mic", Description: "Microphone", Muted: false});
    }
    AudioPage {
        objectName: "sound"
        width: root.width
        backend: root
        pal: colors
        metrics: sizes
    }
    component Output: QtObject {
        property string name
        property string description
        property var ports: []
        property int activePortIndex: 0
        property var properties
        property var cardIndex
    }
    property Output speakers: Output { name: "alsa_output.analog"; description: "Speakers" }
    property Output headset: Output { name: "bluez_output.12_34_56_78_9A_BC.1"; description: "Headset" }
    property Output hdmi: Output { name: "alsa_output.hdmi"; description: "HDMI" }
    property var outputs: [hdmi, headset, speakers]
    property var current: speakers
    property var calls: []
    property var callbacks: []
    property var results: []
    property int fallbacks: 0
    QtObject {
        id: runner
        function run(command, callback) {
            root.calls = root.calls.concat([command]);
            root.callbacks.push(callback);
        }
    }
    ListModel { id: cards }
    FavoriteOutputs {
        id: favorites
        unavailablePort: 2
        cardModel: cards
        current: root.current
        outputs: root.outputs
        execService: runner
        onConfirmed: label => root.results = root.results.concat([label])
        onShowSound: root.fallbacks++
    }
    function cycle() { favorites.cycle(); }
    function complete() { callbacks.shift()(0, ""); }
    function refuse() { callbacks.shift()(1, ""); }
    function switched() { current = headset; }
    function unplug() { speakers.ports = [{ availability: 2 }, { availability: 1 }]; }
    function plug() { speakers.ports = []; }
    function disconnect() { outputs = [hdmi, headset]; }
    function reconnect() { outputs = [headset, speakers]; }
    // Fills the 32 slots: disconnected outputs only, or after the live speakers and HDMI.
    function fill(live: bool) {
        const saved = live ? [favorites.keyFor(speakers), favorites.keyFor(hdmi)] : [];
        for (let i = 0; saved.length < 32; ++i) {
            saved.push("sink:gone_" + i);
        }
        Instances.saveFavoriteOutputs(JSON.stringify(saved));
    }
    function saved(): string { return Instances.favoriteOutputs; }
    property Output dock: Output { name: "gone_0"; description: "Dock" }
    // One offered output returns and the live HDMI output disappears before the confirmation.
    function swapOutputs() { outputs = [headset, speakers, dock]; }
    // Saves units 0 to 31 of a USB dock model; the listed unit waits for its card details.
    property Output usbDock: Output {
        name: "alsa_output.usb-dock.stereo"
        description: "USB dock"
        cardIndex: 9
        properties: ({ "device.bus": "usb" })
    }
    function fillDocks() {
        const saved = [];
        for (let n = 0; n < 32; ++n) {
            saved.push("sink:" + usbDock.name + "/unit" + n);
        }
        Instances.saveFavoriteOutputs(JSON.stringify(saved));
        outputs = [usbDock];
    }
    QtObject {
        id: dockCard
        property int index: 9
        property var properties: ({ "device.serial": "unit5" })
    }
    function cardArrives() { cards.append({ PulseObject: dockCard }); }
    function clearFavorites() { Instances.saveFavoriteOutputs("[]"); }
    // HDMI waits for its card; the headset's card and the cardless speakers never hold a star back.
    function awaitCards() { hdmi.cardIndex = 7; headset.cardIndex = 3; speakers.cardIndex = 4294967295; }
    QtObject {
        id: hdmiCard
        property int index: 7
        property var properties: ({ "device.serial": "hdmi-unit" })
    }
    function hdmiCardArrives() { cards.append({ PulseObject: hdmiCard }); }
    function hdmiCardLeaves() { cards.clear(); }
    function toggleHdmi() { favorites.toggle(hdmi); }
    function redactHeadset() { headset.description = "Headset 12:34:56:78:9A:BC"; }
    // Plasma's default can be a virtual sink that Sound does not list, or during a reconnect an
    // old object beside the listed one.
    property Output effects: Output { name: "easyeffects_sink"; description: "Easy Effects Sink" }
    property Output oldSpeakers: Output { name: "alsa_output.analog"; description: "Speakers" }
    function useVirtualDefault() { current = effects; }
    function useOldDefault() { current = oldSpeakers; }
    function becomeSpeakers() { current = speakers; }
    function listBothSpeakers() { outputs = [hdmi, headset, speakers, oldSpeakers]; }
    // The dock reconnects: its old object lost the card and has no key; the new one has its card.
    property Output oldDock: Output {
        name: "alsa_output.usb-dock.stereo"
        description: "USB dock"
        cardIndex: 8
        properties: ({ "device.bus": "usb" })
    }
    function useOldDock() {
        cardArrives();
        const saved = [favorites.keyFor(speakers), favorites.keyFor(usbDock), favorites.keyFor(headset)];
        Instances.saveFavoriteOutputs(JSON.stringify(saved));
        outputs = [hdmi, headset, speakers, usbDock, oldDock];
        current = oldDock;
    }
    function listOldDockOnly() { outputs = [hdmi, headset, speakers, oldDock]; }
    // Lists the speakers and the first n outputs that fill(false) saved.
    function connectGone(n: int) {
        const listed = [speakers];
        for (let i = 0; i < n; ++i) {
            listed.push({ name: "gone_" + i, description: "Gone" });
        }
        outputs = listed;
    }
}
"""


class FormattedContext(QObject):
    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    @Slot(str, str, "QVariant", result=str)
    def i18nc(self, context, text, value=""):
        return text.replace("%1", str(value))

    @Slot(str, str, str, int, result=str)
    def i18ncp(self, context, singular, plural, count):
        return (singular if count == 1 else plural).replace("%1", str(count))


def test_favorite_outputs():
    translator = FormattedContext()
    view, root = load(FAVORITE_OUTPUTS, translator)

    def act(name):
        assert QMetaObject.invokeMethod(root, name)
        QTest.qWait(20)

    act("cycle")
    check(root.property("fallbacks") == 1 and not array_value(root.property("calls")),
          "With no favorites the cycle opens Sound without a write")
    sound = find(root, "sound")
    tabs = next(i for i in items(sound) if "QQuickTabBar" in classes(i))
    stars = [find(root, "favorite-output-" + str(i)) for i in range(3)]
    check(all(stars) and all(not star.property("toggleOn") for star in stars),
          "Sound offers an independent star on each output")
    check("Speakers" in evaluated(stars[2], "Accessible.name"), "Favorite control names the device")
    hint = find(root, "favorite-output-hint")
    check(hint and "Star" in hint.property("text"), "Sound explains how to add favorites")
    click(view, stars[2])
    stars[1].forceActiveFocus(Qt.TabFocusReason)
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(80)
    check(stars[1].property("toggleOn") and stars[2].property("toggleOn")
          and not stars[0].property("toggleOn") and root.property("selections") == 0,
          "Mouse and keyboard star devices without switching")
    root.setProperty("touch", True)
    root.setProperty("dark", False)
    QTest.qWait(80)
    check(all(star.width() >= 44 and star.height() >= 44 for star in stars), "Stars reach 44 px in touch mode")
    bounds = find(root, "sound-device-list")
    for star in (stars[0], stars[-1]):
        star.forceActiveFocus(Qt.TabFocusReason)
        QTest.qWait(30)
        corner = star.mapToItem(bounds, QPointF(0, 0))
        check(corner.x() + star.width() + 4 <= bounds.width() + 0.5 and corner.y() >= 3.5
              and corner.y() + star.height() + 4 <= bounds.height() + 0.5,
              "The list leaves room for the star's keyboard focus ring")
    tabs.setProperty("currentIndex", 1)
    QTest.qWait(60)
    check(find(root, "favorite-output-0") is None, "Input devices cannot join the output cycle")
    act("cycle")
    act("cycle")
    calls = array_value(root.property("calls"))
    check(len(calls) == 1 and calls[0].endswith("pactl set-default-sink bluez_output.12_34_56_78_9A_BC.1"),
          "Rapid requests issue one named output switch")
    act("complete")
    check(not array_value(root.property("results")), "Command success alone never announces a switch")
    act("switched")
    check(array_value(root.property("results")) == ["Headset"], "Plasma confirms the current output")
    act("cycle")
    act("refuse")
    check(root.property("fallbacks") == 2, "A refused switch opens Sound")
    check(tabs.property("currentIndex") == 0 and find(root, "favorite-output-hint"),
          "A refusal returns an open Sound page to Output and shows guidance")
    act("cycle")
    act("disconnect")
    check(root.property("fallbacks") == 3, "A target that disappears opens Sound")
    act("reconnect")
    act("cycle")
    check(len(array_value(root.property("calls"))) == 3, "A lost target keeps the pending command reserved")
    act("complete")
    check(array_value(root.property("results")) == ["Headset"] and root.property("fallbacks") == 3,
          "A stale completion cannot announce or retry a lost device")
    act("cycle")
    act("complete")
    act("unplug")
    check(root.property("fallbacks") == 4 and array_value(root.property("results")) == ["Headset"],
          "Losing the active port while waiting for the default invalidates confirmation")
    act("plug")
    act("cycle")
    act("complete")
    QTest.qWait(3200)
    check(root.property("fallbacks") == 5 and array_value(root.property("results")) == ["Headset"],
          "An unconfirmed switch times out and opens Sound without announcing success")
    view.close()
    view, root = load(FAVORITE_OUTPUTS, translator)
    check(find(root, "favorite-output-1").property("toggleOn") and find(root, "favorite-output-2").property("toggleOn"),
          "A fresh engine reloads the saved favorites")
    click(view, find(root, "favorite-output-1"))
    check(not find(root, "favorite-output-1").property("toggleOn") and root.property("selections") == 0,
          "Unstarring a favorite leaves playback alone")
    # Keyboard only from here. A pointer left over the star opens its tooltip, a separate window
    # that takes window focus in the offscreen platform.
    QTest.mouseMove(view, QPoint(round(view.width()) + 20, round(view.height()) + 20))
    find(root, "sound").setProperty("listMaxHeight", 86)
    QTest.qWait(80)
    bounds = find(root, "sound-device-list")
    find(root, "favorite-output-0").forceActiveFocus(Qt.TabFocusReason)
    assert QGuiApplication.focusWindow() == view, "another window took focus from the page"
    for _ in range(6):
        QTest.keyClick(view, Qt.Key_Tab)
        QTest.qWait(40)
        if view.activeFocusItem() == find(root, "favorite-output-2"):
            break
    last = find(root, "favorite-output-2")
    check(last and last.hasActiveFocus() and last.mapToItem(bounds, QPointF(0, last.height() + 4)).y() <= bounds.height() + .5,
          "Tab scrolls the focused star and ring into view")
    view.close()
    test_unavailable_favorites(translator)
    test_card_pending_star(translator)
    test_redacted_label(translator)
    test_unlisted_default(translator)
    test_cleanup_focus(translator)


def test_card_pending_star(translator):
    view, root = load(FAVORITE_OUTPUTS, translator)

    def act(name):
        assert QMetaObject.invokeMethod(root, name)
        QTest.qWait(40)

    def saved():
        return json.loads(QMetaObject.invokeMethod(root, "saved", Qt.DirectConnection, Q_RETURN_ARG(str)))

    def star(index):
        item = find(root, "favorite-output-" + str(index))
        return item if item is not None and item.isVisible() else None

    act("clearFavorites")
    act("awaitCards")
    check(star(0) is None and star(1) is not None and star(2) is not None,
          "Only the output whose card is loading waits for a star; Bluetooth and cardless outputs keep theirs")
    act("toggleHdmi")
    hint = find(root, "favorite-output-hint")
    check(saved() == [] and (hint is None or "Remove a favorite" not in hint.property("text")),
          "Starring an output whose card is loading saves nothing")
    row = next(i for i in items(find(root, "sound")) if any("ListRow" in c for c in classes(i))
               and i.property("text") == "HDMI")
    click(view, row)
    check(root.property("selections") == 1, "An output whose card is loading can still be selected")
    act("hdmiCardArrives")
    check(star(0) is not None and not star(0).property("toggleOn"), "The star appears once the card arrives")
    click(view, star(0))
    check(saved() == ["sink:alsa_output.hdmi/hdmi-unit"] and star(0).property("toggleOn"),
          "The star saves the key with the card's serial")
    act("hdmiCardLeaves")
    act("toggleHdmi")
    check(star(0) is None and saved() == ["sink:alsa_output.hdmi/hdmi-unit"],
          "When the card leaves, the star hides and the favorite stays")
    act("hdmiCardArrives")
    check(star(0) is not None and star(0).property("toggleOn"), "The favorite returns with its card")
    check(not array_value(root.property("calls")), "Stars never switch the output")
    view.close()


def test_redacted_label(translator):
    view, root = load(FAVORITE_OUTPUTS, translator)

    def act(name):
        assert QMetaObject.invokeMethod(root, name)
        QTest.qWait(40)

    act("clearFavorites")
    click(view, find(root, "favorite-output-2"))
    click(view, find(root, "favorite-output-1"))
    act("redactHeadset")
    act("cycle")
    act("complete")
    act("switched")
    check(array_value(root.property("results")) == [""] and root.property("fallbacks") == 0,
          "A confirmed switch counts once even when its label is withheld")
    view.close()


def test_unlisted_default(translator):
    view, root = load(FAVORITE_OUTPUTS, translator)

    def act(name):
        assert QMetaObject.invokeMethod(root, name)
        QTest.qWait(40)

    def calls():
        return array_value(root.property("calls"))

    act("clearFavorites")
    click(view, find(root, "favorite-output-2"))
    click(view, find(root, "favorite-output-1"))
    act("useVirtualDefault")
    act("cycle")
    check(len(calls()) == 1 and calls()[0].endswith("pactl set-default-sink alsa_output.analog")
          and root.property("fallbacks") == 0,
          "A virtual default that Sound does not list switches to the first favorite")
    act("complete")
    act("becomeSpeakers")
    check(array_value(root.property("results")) == ["Speakers"], "Plasma confirms the switch from a virtual default")
    act("useOldDefault")
    act("cycle")
    check(len(calls()) == 1 and root.property("fallbacks") == 1,
          "An old default object beside a listed output with its name opens Sound")
    act("becomeSpeakers")
    act("listBothSpeakers")
    act("cycle")
    check(len(calls()) == 1 and root.property("fallbacks") == 2,
          "A listed default that shares its name with another listed output opens Sound")
    act("useOldDock")
    check(json.loads(QMetaObject.invokeMethod(root, "saved", Qt.DirectConnection, Q_RETURN_ARG(str)))[1]
          == "sink:alsa_output.usb-dock.stereo/unit5", "The dock's new object has a key")
    act("cycle")
    check(len(calls()) == 1 and root.property("fallbacks") == 3,
          "An old default without a key beside the listed new object with its name opens Sound")
    act("listOldDockOnly")
    act("cycle")
    check(len(calls()) == 2 and calls()[1].endswith("pactl set-default-sink alsa_output.analog") and root.property("fallbacks") == 3,
          "A listed default without a key and with its own name switches to the first favorite")
    view.close()


def test_cleanup_focus(translator):
    view, root = load(FAVORITE_OUTPUTS, translator)
    sound = find(root, "sound")
    tabs = next(i for i in items(sound) if "QQuickTabBar" in classes(i))
    # Keyboard only. A pointer left over the header's back button opens its tooltip, a separate
    # window that takes window focus in the offscreen platform.
    QTest.mouseMove(view, QPoint(round(view.width()) + 20, round(view.height()) + 20))

    def act(name, *args):
        assert QMetaObject.invokeMethod(root, name, *args)
        QTest.qWait(60)

    def press_return():
        assert QGuiApplication.focusWindow() == view, "another window took focus from the page"
        QTest.keyClick(view, Qt.Key_Return)
        QTest.qWait(80)

    def named(name):
        return next(i for i in items(root) if i.objectName() == name)

    def on_output_tab():
        focused = view.activeFocusItem()
        return (focused is not None and focused.isVisible() and focused.property("text") == "Output"
                and any("TabButton" in c for c in classes(focused)))

    def nothing_offered():
        return (evaluated(sound, "cleanupOffer === null") is True
                and len(json.loads(QMetaObject.invokeMethod(root, "saved", Qt.DirectConnection, Q_RETURN_ARG(str)))) == 32)

    def focus_offer():
        act("connectGone", Q_ARG(int, 31))
        offer = find(root, "favorite-output-cleanup")
        assert offer is not None and offer.property("text") == "Remove 1 unavailable favorite"
        offer.forceActiveFocus(Qt.TabFocusReason)

    act("fill", Q_ARG(bool, False))
    focus_offer()
    press_return()
    act("connectGone", Q_ARG(int, 32))
    press_return()
    check(on_output_tab(), "When the last unavailable output returns during confirmation, Cancel focuses the Output tab")
    press_return()
    check(nothing_offered(), "Return there opens no empty confirmation")
    focus_offer()
    act("connectGone", Q_ARG(int, 32))
    check(on_output_tab(), "When the focused offer disappears, focus moves to the Output tab")
    press_return()
    check(nothing_offered(), "Return on the vanished offer removes and asks nothing")
    focus_offer()
    # Emitting the click runs no queued calls, so moving focus to Cancel is still pending.
    QMetaObject.invokeMethod(find(root, "favorite-output-cleanup"), "clicked")
    assert not named("favorite-output-cleanup-cancel").hasActiveFocus()
    tabs.setProperty("currentIndex", 1)
    QTest.qWait(80)
    check(not named("favorite-output-cleanup-cancel").hasActiveFocus() and not on_output_tab(),
          "A tab change before the deferred focus neither focuses hidden Cancel nor returns to Output")
    press_return()
    check(nothing_offered() and tabs.property("currentIndex") == 1, "Return on another tab opens no cleanup")
    tabs.setProperty("currentIndex", 0)
    focus_offer()
    press_return()
    named("favorite-output-cleanup-remove").forceActiveFocus(Qt.TabFocusReason)
    tabs.setProperty("currentIndex", 1)
    act("connectGone", Q_ARG(int, 32))
    press_return()
    check(nothing_offered() and evaluated(root, "favorites.message") == "",
          "Return on Remove after its confirmation closed does nothing")
    view.close()


def test_unavailable_favorites(translator):
    view, root = load(FAVORITE_OUTPUTS, translator)

    def act(name, *args):
        assert QMetaObject.invokeMethod(root, name, *args)
        QTest.qWait(40)

    def saved():
        return json.loads(QMetaObject.invokeMethod(root, "saved", Qt.DirectConnection, Q_RETURN_ARG(str)))

    act("fill", Q_ARG(bool, False))
    offer = find(root, "favorite-output-cleanup")
    check(offer is not None and "32" in offer.property("text"),
          "Sound offers to remove 32 favorites when none of them is connected")
    click(view, find(root, "favorite-output-1"))
    check(not find(root, "favorite-output-1").property("toggleOn")
          and "Remove a favorite" in find(root, "favorite-output-hint").property("text"),
          "A full list still refuses a new star")
    act("fill", Q_ARG(bool, True))
    act("unplug")
    offer = find(root, "favorite-output-cleanup")
    check(offer is not None and "30" in offer.property("text"),
          "Live favorites, also one whose active port is unavailable, are not offered for removal")
    offer.forceActiveFocus(Qt.TabFocusReason)
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(60)
    question = find(root, "favorite-output-cleanup-question")
    cancel = find(root, "favorite-output-cleanup-cancel")
    check(question is not None and "30" in question.property("text") and cancel is not None and cancel.hasActiveFocus()
          and find(root, "favorite-output-cleanup") is None,
          "The keyboard opens a confirmation that names the count and starts on Cancel")
    shown = " ".join(str(i.property("text") or "") for i in items(find(root, "sound")) if i.isVisible())
    check("gone_" not in shown and "sink:" not in shown, "Removal shows a count, never saved device keys")
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(60)
    offer = find(root, "favorite-output-cleanup")
    check(find(root, "favorite-output-cleanup-question") is None and len(saved()) == 32 and offer is not None
          and offer.hasActiveFocus(), "Cancel keeps every favorite and returns to the offer")
    QTest.keyClick(view, Qt.Key_Space)
    QTest.qWait(60)
    root.setProperty("touch", True)
    QTest.qWait(80)
    buttons = [find(root, "favorite-output-cleanup-" + name) for name in ("cancel", "remove")]
    check(all(b is not None and b.width() >= 44 and b.height() >= 44 for b in buttons),
          "Both confirmation buttons reach 44 px in touch mode")
    act("swapOutputs")
    remove = find(root, "favorite-output-cleanup-remove")
    remove.forceActiveFocus(Qt.TabFocusReason)
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(80)
    check(saved() == ["sink:alsa_output.analog", "sink:alsa_output.hdmi", "sink:gone_0"],
          "Removing rechecks the outputs: it keeps live and returning favorites and only removes what it offered")
    check(root.property("selections") == 0 and not array_value(root.property("calls")),
          "Removing favorites leaves playback alone")
    hint = find(root, "favorite-output-hint")
    check(find(root, "favorite-output-cleanup") is None and hint is not None and "29" in hint.property("text"),
          "Sound reports the removal and the offer goes away")
    focused = view.activeFocusItem()
    check(focused is not None and focused.isVisible() and focused in list(items(find(root, "sound"))),
          "Keyboard focus stays on the Sound page after removal")
    click(view, find(root, "favorite-output-1"))
    check(find(root, "favorite-output-1").property("toggleOn"), "The freed slot takes a new favorite")
    act("fillDocks")
    check(find(root, "favorite-output-cleanup") is None,
          "A listed USB output without card details keeps every saved unit with its name")
    act("cardArrives")
    offer = find(root, "favorite-output-cleanup")
    check(offer is not None and "31" in offer.property("text"),
          "When the card names another unit, saved units with that name are offered, the listed one is not")
    view.close()


with tempfile.TemporaryDirectory(prefix="pf-output-settings-") as settings_home:
    original_config = os.environ.get("XDG_CONFIG_HOME")
    os.environ["XDG_CONFIG_HOME"] = settings_home
    try:
        test_favorite_outputs()
    finally:
        if original_config is None:
            os.environ.pop("XDG_CONFIG_HOME")
        else:
            os.environ["XDG_CONFIG_HOME"] = original_config

# ---- openRequest OS toggle hooks: main.qml performRequest + real Backend.qml facade contract
main_qml_text = (UI / "main.qml").read_text(encoding="utf-8")
open_req_block = main_qml_text.split("    // ---- openRequest:", 1)[1].split("    // ---- Testing hook", 1)[0]
open_req_logic = (
    ("    // ---- openRequest:" + open_req_block)
    .replace("Plasmoid.configuration", "root.config")
    .replace("DBus.SessionBus", "bus")
    .replace("%", "%%")
)

OPEN_REQUESTS = """
import QtQuick
import "%(ui)s/global"
import "%(ui)s/../code/requests.js" as Requests

Item {
    id: root
    width: 320
    height: 120
    property string calls: ""
    property string screenName: "eDP-1"
    property bool screenSettled: true
    property bool leader: true
    property bool popupOpen: false
    property bool clipboardShown: false
    property string requestedPage: ""
    property int popupOpenCalls: 0
    property bool noFavorites: false
    property int notificationCentreCalls: 0
    property QtObject config: QtObject {
        property string openRequest: ""
    }
    QtObject {
        id: bus
        property string nextOutput: "eDP-1"
        property bool failNext: false
        property int calls: 0
        function asyncCall(msg, ok, err) {
            calls += 1;
            if (failNext) {
                err();
            } else {
                ok({ value: nextOutput });
            }
        }
    }
    QtObject {
        id: backend
        property bool showEmptyNotifications: false
        property string audioPage: "input"
        property QtObject night: QtObject {
            function toggle() { root.log("night.toggle"); }
        }
        property QtObject dnd: QtObject {
            function toggle() { root.log("dnd.toggle"); }
        }
        property QtObject darkStyle: QtObject {
            function toggle() { root.log("darkStyle.toggle"); }
        }
        property QtObject keepAwake: QtObject {
            function toggle() { root.log("keepAwake.toggle"); }
        }
        property QtObject accessibility: QtObject {
            function toggle() { root.log("accessibility.toggle"); }
        }
        property QtObject osk: QtObject {
            function toggle() { root.log("osk.toggle"); }
        }
        property QtObject clipboard: QtObject {
            function stripFormatting() { root.log("clipboard.stripFormatting"); }
        }
        function togglePresentation() { root.log("togglePresentation"); }
        property QtObject favoriteOutputs: QtObject {
            signal showSound()
            function cycle() {
                root.log("favoriteOutputs.cycle");
                if (root.noFavorites) showSound();
            }
        }
        function toggleKillSwitch() { root.log("toggleKillSwitch"); }
    }
    function log(text: string) {
        calls += (calls ? "; " : "") + text;
    }
    function setPopupOpen(open: bool) {
        if (open) {
            popupOpenCalls += 1;
        }
        popupOpen = open;
        log("setPopupOpen:" + open);
    }
    function togglePopup() {
        setPopupOpen(!popupOpen);
    }
    function showClipboard(open: bool) {
        clipboardShown = open;
        if (open) {
            popupOpenCalls += 1;
        }
        log("showClipboard:" + open);
    }
    function openNotificationCentre(): bool {
        notificationCentreCalls += 1;
        log("openNotificationCentre");
        return true;
    }
    function sendRequest(value: string) {
        config.openRequest = value;
    }
    function failedSwitch(): string {
        backend.favoriteOutputs.showSound();
        return backend.audioPage;
    }
    function resetState() {
        calls = "";
        popupOpen = false;
        clipboardShown = false;
        requestedPage = "";
        popupOpenCalls = 0;
        notificationCentreCalls = 0;
        bus.calls = 0;
    }
    // PRODUCTION_OPEN_REQUEST
}
""".replace("    // PRODUCTION_OPEN_REQUEST", open_req_logic)

view, root = load(OPEN_REQUESTS)
toggle_cases = [
    ("toggle-nightlight", "night.toggle"),
    ("toggle-dnd", "dnd.toggle"),
    ("toggle-darkstyle", "darkStyle.toggle"),
    ("toggle-keepawake", "keepAwake.toggle"),
    ("toggle-grayscale", "accessibility.toggle"),
    ("toggle-osk", "osk.toggle"),
    ("toggle-presentation", "togglePresentation"),
    ("next-favorite-output", "favoriteOutputs.cycle"),
    ("toggle-killswitch", "toggleKillSwitch"),
]
nonce = 1
for mode, expected_call in toggle_cases:
    QMetaObject.invokeMethod(root, "resetState")
    QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"{mode}:{nonce}:eDP-1"))
    nonce += 1
    QTest.qWait(20)
    check(
        root.property("calls") == expected_call
        and root.property("popupOpen") is False
        and root.property("popupOpenCalls") == 0
        and root.property("notificationCentreCalls") == 0
        and root.property("requestedPage") == "",
        f"openRequest {mode} with matching output calls {expected_call} without opening popup "
        f"(got calls={root.property('calls')!r}, popupOpen={root.property('popupOpen')})",
    )

# Without output: queries activeOutputName and runs only on the active screen (or leader fallback).
for mode, expected_call in toggle_cases:
    QMetaObject.invokeMethod(root, "resetState")
    QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"{mode}:{nonce}"))
    nonce += 1
    QTest.qWait(20)
    check(
        root.property("calls") == expected_call
        and root.property("popupOpen") is False
        and root.property("popupOpenCalls") == 0,
        f"openRequest {mode} without output calls {expected_call} on active output without opening popup",
    )

QMetaObject.invokeMethod(root, "resetState")
tab = QMetaObject.invokeMethod(root, "failedSwitch", Qt.DirectConnection, Q_RETURN_ARG(str))
check(root.property("requestedPage") == "audio" and root.property("popupOpenCalls") == 1 and tab == "output",
      "An unavailable favorite opens Sound on Output, even after an input visit")

# The second bar guesses the same output until its geometry arrives, after the first switch.
second_bar = QQmlComponent(view.engine())
second_bar.setData((OPEN_REQUESTS % {"ui": UI.as_uri()}).encode(), QUrl.fromLocalFile(str(UI / "Second.qml")))
late = second_bar.create()
assert late is not None, second_bar.errors()
late.setProperty("leader", False)
late.setProperty("screenSettled", False)
for missing in (False, True):
    for bar in (late, root):
        QMetaObject.invokeMethod(bar, "resetState")
        bar.setProperty("noFavorites", missing)
        QMetaObject.invokeMethod(bar, "sendRequest", Q_ARG(str, f"next-favorite-output:{nonce}"))
    nonce += 1
    QMetaObject.invokeMethod(late, "runWaitingRequest", Q_ARG(bool, True))
    check(root.property("calls").count("favoriteOutputs.cycle") == 1 and root.property("popupOpenCalls") == int(missing)
          and late.property("calls") == "", "A delayed second bar cannot repeat a switch or open a second Sound page")
late.deleteLater()
del late, second_bar

# Mismatched output skips toggle and keeps popup closed.
QMetaObject.invokeMethod(root, "resetState")
QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"toggle-nightlight:{nonce}:DP-1"))
nonce += 1
QTest.qWait(20)
check(
    root.property("calls") == "" and root.property("popupOpen") is False and root.property("popupOpenCalls") == 0,
    "openRequest toggle-nightlight for another output is skipped without side effects",
)

# Existing modes remain intact (plain does not open popup; sheet and keepawake open popup).
QMetaObject.invokeMethod(root, "resetState")
QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"plain:{nonce}:eDP-1"))
nonce += 1
QTest.qWait(20)
check(
    root.property("calls") == "clipboard.stripFormatting" and root.property("popupOpenCalls") == 0,
    "openRequest plain continues to strip formatting without opening popup",
)
QMetaObject.invokeMethod(root, "resetState")
QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"sheet:{nonce}:eDP-1"))
nonce += 1
QTest.qWait(20)
check(
    root.property("popupOpen") is True and root.property("popupOpenCalls") == 1,
    "openRequest sheet continues to open the popup",
)
for page_mode in ("vpn", "accessibility", "presentation", "precall", "quiet-session"):
    QMetaObject.invokeMethod(root, "resetState")
    QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"{page_mode}:{nonce}:eDP-1"))
    nonce += 1
    QTest.qWait(20)
    check(
        root.property("popupOpen") is True and root.property("requestedPage") == page_mode,
        f"openRequest {page_mode} opens the popup on {page_mode}",
    )
view.close()

# The chip and the Do Not Disturb details open the same page, regardless of tile visibility.
QUIET = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
Rectangle {
    id: root
    width: 324
    height: 420
    color: colors.dark ? "#192030" : "#f4f6fc"
    property bool dark: true
    property bool touch: true
    property bool openedDnd: false
    property bool leaveOnBack: false
    readonly property Item quietBack: quietPage.firstFocusItem
    property QtObject quietSession: controller
    property QtObject dnd: QtObject {
        property bool active: true
        property string description: "Screens are mirrored"
    }
    QtObject {
        id: controller
        property bool active: false
        property bool paused: false
        property bool busy: false
        property bool untimed: false
        property double remainingMs: 0
        property string message: ""
        // A request kept from a failure, which End returns.
        property bool kept: false
        // A held reply stands for a slow notification server: the action stays busy until
        // finish() applies it.
        property bool hold: false
        property var pending: null
        function settle(change, later) {
            if (hold) {
                busy = true;
                pending = change;
            } else if (later) {
                busy = true;
                Qt.callLater(change);
            } else {
                change();
            }
        }
        function finish() {
            const change = pending;
            pending = null;
            change();
        }
        // The server refused the held request: the state stays as it was.
        function fail() {
            pending = null;
            busy = false;
            message = "Could not change quiet mode.";
        }
        function start(minutes) {
            settle(() => { active = true; untimed = minutes === 0; remainingMs = minutes * 60000; busy = false; }, false);
        }
        function pause() {
            settle(() => { active = false; busy = false; paused = true; }, true);
        }
        function resume() {
            settle(() => { active = true; paused = false; busy = false; }, true);
        }
        function end() {
            settle(() => { active = false; busy = false; paused = false; kept = false; }, false);
        }
    }
    FusionPalette { id: colors; dark: root.dark; touch: root.touch }
    FusionMetrics { id: sizes }
    // Stands for the control that PopupContent.closePage() focuses after Back. The page stays
    // visible meanwhile, as during its exit transition.
    TextButton {
        id: opener
        objectName: "quiet-opener"
        anchors.bottom: parent.bottom
        visible: root.leaveOnBack
        pal: colors
        metrics: sizes
        text: "Opener"
    }
    QuietSessionPage {
        id: quietPage
        objectName: "quiet"
        width: root.width
        backend: root
        metrics: sizes
        pal: colors
        onShowDnd: root.openedDnd = true
        onBack: if (root.leaveOnBack) Qt.callLater(() => opener.forceActiveFocus(Qt.TabFocusReason))
    }
}
"""

quiet_context = FormattedContext()
view, root = load(QUIET, quiet_context)
controller = root.property("quietSession")
for minutes in (30, 60, 240, 0):
    choice = find(root, f"quiet-{minutes}")
    check(choice and choice.width() <= 324 and choice.height() >= 44, f"Quiet Session offers {minutes} minutes")
    choice.forceActiveFocus(Qt.TabFocusReason)
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(60)
    check(controller.property("active") and controller.property("remainingMs") == minutes * 60000
          and controller.property("untimed") == (minutes == 0), "The selected duration starts")
    text = find(root, "quiet-status").property("text")
    check(str(minutes) in text if minutes else "until" in text, "The session shows the remaining time or untimed state")
    check(find(root, "quiet-pause").hasActiveFocus(), "Keyboard focus follows the session to Pause")
    QTest.keyClick(view, Qt.Key_Space)
    QTest.qWait(60)
    check(controller.property("paused") and "mirrored" in find(root, "quiet-other").property("text"),
          "Pause shows the rule still keeping alerts quiet")
    check(find(root, "quiet-resume").property("visualFocus"), "Resume retains a visible keyboard focus ring after Pause")
    click(view, find(root, "quiet-resume"))
    check(controller.property("active") and not controller.property("paused"), "Resume continues the session")
    click(view, find(root, "quiet-end"))
    check(not controller.property("active") and find(root, "quiet-30"), "End returns to duration choices")
    root.setProperty("dark", not root.property("dark"))
controller.setProperty("message", "Could not start a quiet session.")
QTest.qWait(50)
check(find(root, "quiet-error") is not None, "A failed session request has a visible explanation")
click(view, find(root, "quiet-dnd"))
check(root.property("openedDnd"), "The fallback opens existing Do Not Disturb controls")
# A request kept from a failure with no session left: Release returns it, beside the usual choices.
controller.setProperty("message", "Could not release the earlier quiet mode request. Try again.")
controller.setProperty("kept", True)
QTest.qWait(50)
release = find(root, "quiet-release")
check(release is not None and release.isEnabled() and release.width() <= 324 and release.height() >= 44
      and release.property("text") == "Release Earlier Request" and find(root, "quiet-pause") is None
      and find(root, "quiet-end") is None and all(find(root, f"quiet-{m}") is not None for m in (30, 60, 240, 0))
      and find(root, "quiet-error") is not None, "A request kept with no session offers Release beside the choices")
click(view, release)
check(not controller.property("kept") and find(root, "quiet-release") is None and find(root, "quiet-30") is not None,
      "Release returns the kept request and leaves the choices")
controller.setProperty("kept", True)
controller.setProperty("paused", True)
QTest.qWait(50)
check(find(root, "quiet-release") is None and find(root, "quiet-resume") is not None and find(root, "quiet-end") is not None,
      "A paused session returns a kept request with Resume or End, so it shows no Release")
controller.setProperty("paused", False)
controller.setProperty("kept", False)
controller.setProperty("message", "")
view.close()
del controller, choice


def test_quiet_focus():
    """Keyboard focus after a Quiet Session action, with an immediate, a held and a refused reply:
    it returns with its ring unless the user moved it while the reply was pending, never into a
    hidden view, and never after a pointer press."""
    view, root = load(QUIET, quiet_context)

    # Keyboard only. A pointer left over the header's back button opens its tooltip, a separate
    # window that takes window focus in the offscreen platform. A window shown again takes its
    # hover from the platform cursor, so that moves too.
    def pointer_away():
        away = QPoint(round(view.width()) + 20, round(view.height()) + 20)
        QCursor.setPos(view.mapToGlobal(away))
        QTest.mouseMove(view, away)

    pointer_away()
    controller = root.property("quietSession")
    page = find(root, "quiet")
    back = root.property("quietBack")
    states = {"idle": (False, False, False), "running": (True, False, False), "paused": (False, True, False),
              "kept": (False, False, True)}
    # The action, the state it starts from, the control pressed, and where focus returns after it.
    actions = (("Start", "idle", "quiet-30", "quiet-pause"),
               ("Start for 1 hour", "idle", "quiet-60", "quiet-pause"),
               ("Start for 4 hours", "idle", "quiet-240", "quiet-pause"),
               ("Start until ended", "idle", "quiet-0", "quiet-pause"),
               ("Pause", "running", "quiet-pause", "quiet-resume"),
               ("Resume", "paused", "quiet-resume", "quiet-pause"),
               ("End", "running", "quiet-end", "quiet-30"),
               ("Release", "kept", "quiet-release", "quiet-30"))

    def prepare(state, hold):
        active, paused, kept = states[state]
        root.setProperty("leaveOnBack", False)
        controller.setProperty("hold", hold)
        controller.setProperty("active", active)
        controller.setProperty("paused", paused)
        controller.setProperty("kept", kept)
        controller.setProperty("remainingMs", 1800000.0)
        controller.setProperty("message", "")
        QTest.qWait(40)

    # As Tab arrives: Qt keeps an earlier non-keyboard focus reason, and with it no ring.
    def press(name):
        item = find(root, name)
        item.setFocus(False)
        item.forceActiveFocus(Qt.TabFocusReason)
        QTest.qWait(20)
        assert QGuiApplication.focusWindow() == view, "another window took focus from the page"
        QTest.keyClick(view, Qt.Key_Return)
        QTest.qWait(40)

    # The controls take no focus from a pointer, so nothing has a ring before the press.
    def tap(name):
        focused = view.activeFocusItem()
        if focused is not None:
            focused.setFocus(False)
        click(view, find(root, name))
        pointer_away()
        QTest.qWait(20)

    def reply(name):
        assert QMetaObject.invokeMethod(controller, name)
        QTest.qWait(60)

    def ring(name):
        item = find(root, name)
        return item is not None and item.hasActiveFocus() and item.property("visualFocus")

    def no_ring():
        focused = view.activeFocusItem()
        return focused is None or not focused.property("visualFocus")

    for action, state, pressed, target in actions:
        prepare(state, False)
        press(pressed)
        check(ring(target), f"An immediate {action} restores the keyboard focus ring")

        prepare(state, True)
        press(pressed)
        held = controller.property("busy")
        reply("finish")
        check(held and ring(target), f"A delayed {action} restores the keyboard focus ring")

        prepare(state, True)
        press(pressed)
        QTest.keyClick(view, Qt.Key_Backtab)
        QTest.qWait(40)
        moved = back.hasActiveFocus()
        reply("finish")
        check(moved and back.hasActiveFocus() and not find(root, target).hasActiveFocus(),
              f"Shift+Tab to Back during {action} keeps the focus on Back")

        prepare(state, True)
        root.setProperty("leaveOnBack", True)
        press(pressed)
        back.forceActiveFocus(Qt.TabFocusReason)
        QTest.keyClick(view, Qt.Key_Return)
        QTest.qWait(40)
        opener = find(root, "quiet-opener")
        left = opener.hasActiveFocus()
        reply("finish")
        check(left and opener.hasActiveFocus(), f"Leaving the page during {action} keeps the focus where Back put it")

        prepare(state, True)
        press(pressed)
        page.setVisible(False)
        reply("finish")
        page.setVisible(True)
        QTest.qWait(40)
        check(not find(root, target).property("visualFocus"), f"A hidden page gets no focus ring after {action}")

        prepare(state, True)
        press(pressed)
        view.hide()
        QTest.qWait(40)
        reply("finish")
        view.show()
        view.requestActivate()
        pointer_away()
        QTest.qWait(80)
        check(QGuiApplication.focusWindow() == view and not find(root, target).property("visualFocus"),
              f"A hidden popup gets no focus ring after {action}")

        prepare(state, True)
        tap(pressed)
        held = controller.property("busy")
        reply("finish")
        check(held and no_ring(), f"A pointer {action} gets no keyboard focus ring")

    # A refused request leaves the page as it was, so focus stays on the control that was used.
    for action, state, pressed, _ in actions:
        prepare(state, True)
        press(pressed)
        held = controller.property("busy")
        reply("fail")
        check(held and controller.property("message") and ring(pressed),
              f"A refused {action} keeps the keyboard focus ring on {pressed}")

        prepare(state, True)
        press(pressed)
        QTest.keyClick(view, Qt.Key_Backtab)
        QTest.qWait(40)
        moved = back.hasActiveFocus()
        reply("fail")
        check(moved and back.hasActiveFocus() and back.property("visualFocus") and not find(root, pressed).hasActiveFocus(),
              f"Shift+Tab to Back during a refused {action} keeps the focus ring on Back")

        prepare(state, True)
        tap(pressed)
        reply("fail")
        check(controller.property("message") and no_ring(), f"A refused pointer {action} gets no keyboard focus ring")
    view.close()


test_quiet_focus()

# ---- The clipboard sheet's cover on a page of its own, over a stub service that holds a marker
# entry (docs/parts/shell-quicksettings.md, "Presentation Privacy Curtain"): what is drawn, named
# and reachable while the properties Backend.qml gives the page say covered. Each variant runs in
# a process of its own, which also reads the accessible tree with Qt's accessibility switched on.
COVER_VIEW = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Rectangle {
    id: root
    width: 240
    height: 640
    property bool dark: true
    property bool touch: false
    // What Backend.qml gives the page (global/Instances.qml through Backend.qml).
    property bool sheetProtected: true
    property int protection: 1
    // What the page asked of the clipboard and of the sheet, "; "-separated.
    property string calls: ""
    function log(text: string) { root.calls += (root.calls ? "; " : "") + text; }
    color: dark ? "#192030" : "#f4f6fc"
    FusionPalette { id: colors; dark: root.dark; touch: root.touch }
    FusionMetrics { id: sizes }
    QtObject {
        id: stubBackend
        property bool clipboardProtected: root.sheetProtected
        property int clipboardProtection: root.protection
        signal closeRequested()
        onCloseRequested: root.log("close")
        property QtObject clipboard: QtObject {
            readonly property QtObject service: QtObject {
                readonly property var model: ListModel {
                    ListElement { display: "SYNTHETIC marker 0c4be2 in the history"; type: 2; starred: false; uuid: "u1" }
                    ListElement { display: "Second entry, starred"; type: 2; starred: true; uuid: "u2" }
                }
                readonly property int count: model.count
                readonly property int sourceCount: model.count
                readonly property int starredCount: 1
                property bool starredOnly: false
                property string query: ""
                property string imageWords: ""
                property string fileWords: ""
                function uuidAt(row: int): string { return row === 0 ? "u1" : "u2"; }
                function choose(uuid: string): void { root.log("choose " + uuid); }
                function setStarred(uuid: string, on: bool): void { root.log("star " + uuid); }
                function remove(uuid: string): void { root.log("remove " + uuid); }
                function edit(uuid: string, text: string): string { root.log("edit " + uuid); return uuid; }
                function invokeAction(uuid: string): void { root.log("invoke " + uuid); }
                function clearHistory(): void { root.log("clear"); }
                function configure(): void { root.log("configure"); }
            }
            function choose(uuid: string): void { root.log("choose " + uuid); stubBackend.closeRequested(); }
            function copyPlainText(text: string, hint: string): void { root.log("copy " + text); stubBackend.closeRequested(); }
            function copySnippet(text: string): void { root.log("snippet " + text); stubBackend.closeRequested(); }
            function openEmoji(): void { root.log("emoji"); stubBackend.closeRequested(); }
        }
        property QtObject session: QtObject { function copyText(): void { root.log("copy text"); stubBackend.closeRequested(); } }
    }
    Loader {
        anchors.fill: parent
        focus: true
        sourceComponent: ClipboardPage {
            objectName: "clipboardPage"
            backend: stubBackend
            pal: colors
            metrics: sizes
        }
    }
}
"""

# The cover's layout, keyboard and accessible states at the sheet's narrowest and with the largest
# text, in both palettes and in touch mode, each in a process of its own at the text size it names.
COVER_VIEW_PROBE = r"""
marker = "SYNTHETIC marker 0c4be2 in the history"
QAccessible.setActive(True)
def accessible_text():
    '''All the text the view shows or names for assistive technology: the accessible tree Qt
    builds for it (names, descriptions, values and text), and the text and tooltips of its items.'''
    out = []

    def read(interface):
        if interface is None:
            return
        for kind in (QAccessible.Text.Name, QAccessible.Text.Description, QAccessible.Text.Value):
            if interface.text(kind):
                out.append(interface.text(kind))
        texts = interface.textInterface()
        if texts is not None and texts.characterCount() > 0:
            out.append(texts.text(0, texts.characterCount()))
        value = interface.valueInterface()
        if value is not None and value.currentValue() not in (None, ""):
            out.append(str(value.currentValue()))
        for i in range(interface.childCount()):
            read(interface.child(i))

    read(QAccessible.queryAccessibleInterface(view))
    for item in items(root):
        for name in ("text", "toolTip", "placeholderText", "displayText"):
            value = item.property(name)
            if isinstance(value, str) and value:
                out.append(value)
    return "\n".join(out)


def a11y_nodes():
    '''(role, name, invisible, focused) of every node of the window's accessible tree.'''
    nodes = []

    def read(interface):
        if interface is None:
            return
        for i in range(interface.childCount()):
            child = interface.child(i)
            if child is not None:
                state = child.state()
                nodes.append((child.role().name, child.text(QAccessible.Text.Name), state.invisible, state.focused))
                read(child)

    read(QAccessible.queryAccessibleInterface(view))
    return nodes


def pixels(img, x0, y0, x1, y1, card):
    '''Pixels of the frame inside the rectangle that differ from the card's colour.'''
    x0, y0, x1, y1 = max(0, int(x0)), max(0, int(y0)), min(img.width(), int(x1)), min(img.height(), int(y1))
    data = img.constBits().tobytes()
    stride = img.width() * 4

    def near(r, g, b):
        return abs(r - card[0]) + abs(g - card[1]) + abs(b - card[2]) <= 60

    return sum(1 for y in range(y0, y1) for x in range(x0, x1)
               if not near(data[y * stride + 4 * x + 2], data[y * stride + 4 * x + 1], data[y * stride + 4 * x]))


def drawn(img, item, card):
    origin = item.mapToScene(QPointF(0, 0))
    return pixels(img, origin.x(), origin.y(), origin.x() + item.width(), origin.y() + item.height(), card)


card = (25, 32, 48) if dark else (244, 246, 252)
page = find("clipboardPage")
reveal, cover = find("clipboardReveal"), find("clipboardCover")
title, note = find("clipboardCoverTitle"), find("clipboardCoverNote")
scale = evaluated(root, "sizes.ts")
assert abs(scale - max(0.85, min(1.6, points / 9.75))) < 0.01, "the view must run at the text size asked for (%r)" % scale
what = "%s, text scale %.2f" % (what, scale)
text = accessible_text()
assert marker not in text, "(%s) the marker is in the text assistive technology reads" % what
assert page is not None and page.property("covered") is True and cover is not None and reveal is not None
assert title is not None and note is not None and "Presentation" in title.property("text")
passed("(%s) covered from its first frame, with the marker in none of the text assistive technology reads" % what)
assert title.property("truncated") is False and note.property("truncated") is False
assert title.property("paintedWidth") <= title.width() + 1 and note.property("paintedWidth") <= note.width() + 1
assert cover.width() <= page.width() + 0.5 and page.width() <= width + 0.5
passed("(%s) the explanation wraps inside the sheet" % what)
start, end = reveal.mapToItem(page, QPointF(0, 0)), reveal.mapToItem(page, QPointF(reveal.width(), reveal.height()))
assert start.x() >= 0 and end.x() <= page.width() + 0.5 and end.y() <= page.height() + 0.5
assert reveal.height() >= (44 if touch else 26) and (not touch or reveal.width() >= 44)
passed("(%s) Reveal once stays inside the sheet%s" % (what, ", with a touch-sized target" if touch else ""))
img = view.grabWindow().convertToFormat(QImage.Format_RGB32)
assert drawn(img, title, card) > 20 and drawn(img, note, card) > 20 and drawn(img, reveal, card) > 100
assert pixels(img, 0, cover.mapToScene(QPointF(0, cover.height())).y() + 2, img.width(), img.height(), card) == 0
passed("(%s) the explanation and Reveal once are drawn, and nothing below the cover" % what)
buttons = [i for i in items(page) if i.isVisible() and "QQuickAbstractButton" in classes(i)]
assert len(buttons) == 2 and any(same_item(i, reveal) for i in buttons) and page.property("mode") == "list"
passed("(%s) Back and Reveal once are the sheet's only controls (%d)" % (what, len(buttons)))
names = {name for role, name, invisible, focused in a11y_nodes() if name and not invisible}
expected = {title.property("text"), note.property("text"), "Reveal once", "Back to quick settings"}
assert expected <= names and names <= expected | {"Clipboard"}, repr(sorted(names))
passed("(%s) assistive technology sees the explanation, Reveal once and Back, and nothing else (%d names)"
       % (what, len(names)))
back = next(i for i in buttons if not same_item(i, reveal))
assert same_item(page.property("firstFocusItem"), reveal)
passed("(%s) Reveal once is the sheet's first focus item" % what)
back.forceActiveFocus(Qt.TabFocusReason)
QTest.keyClick(view, Qt.Key_Tab)
assert same_item(view.activeFocusItem(), reveal) and bool(reveal.property("visualFocus"))
assert any(name == "Reveal once" and focused and not invisible for role, name, invisible, focused in a11y_nodes())
passed("(%s) Tab from Back reaches Reveal once, with its ring and the focused state for assistive technology" % what)
QTest.keyClick(view, Qt.Key_Space)
assert page.property("covered") is False and page.property("revealPeriod") == 1 and root.property("calls") == ""
assert any(i.objectName() == "clipboardTab-starred" for i in items(page)) and marker in accessible_text()
passed("(%s) Space on Reveal once shows the content, the Starred tab with it" % what)
root.setProperty("protection", 2)
assert page.property("covered") is True and reveal.property("activeFocus") is True
assert not any(i.objectName() == "clipboardTab-starred" for i in items(page))
passed("(%s) a new protection period covers the sheet again, the focus on Reveal once and nothing saying "
       "that entries are starred" % what)
QTest.keyClick(view, Qt.Key_Tab)
assert same_item(view.activeFocusItem(), back)
passed("(%s) covered, Tab from Reveal once reaches Back and no covered control" % what)
view.close()
print("PROBE_OK")
"""


def test_clipboard_cover_view():
    for what, width, points, dark, touch in (("narrow", 240, 8, True, False),
                                              ("large text", 324, 15, False, False),
                                              ("narrow, large text and touch", 260, 15, False, True)):
        result = run_probe(COVER_VIEW.replace("width: 240", "width: %d" % width), width, points, dark, touch, what,
                           COVER_VIEW_PROBE)
        probe_passed(result, "the clipboard cover's view passes at %s (%d px, %d pt%s)"
                     % (what, width, points, ", touch" if touch else ""))


test_clipboard_cover_view()

# The cover on the real Backend.qml and PopupContent.qml, the helper's answers in place of the
# command runner: the sheet follows the properties the backend gives it; a reveal ends with the
# opening (close, navigation, also while the page fades out) and with a protection period (a start
# asked for, another session); and with a missing helper the sheet stays covered, explained and
# revealable. Once with Plasma's animations on and once with them off.
SHEET = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 420
    height: 780
    property bool popupOpen: true
    readonly property var replies: []
    property int requests: 0
    function reply(code: int, output: string): void { root.replies.shift()(code, output); }
    // The status check the Presentation page's Check again makes.
    function checkAgain(): void { backend.presentation.refresh(); }
    QtObject {
        id: runner
        function run(command, callback): void { root.requests += 1; root.replies.push(callback); }
    }
    Backend {
        id: backend
        objectName: "backend"
        leader: false
        barCompact: true
        // The probe scripts the helper's answers, so the command runner is never asked.
        Component.onCompleted: presentation.execService = runner
    }
    PopupContent {
        id: popup
        objectName: "popupContent"
        anchors.fill: parent
        backend: backend
        outerWidth: 356
        maxOuterHeight: 760
        open: root.popupOpen
    }
}
"""

SHEET_PROBE = r"""
# The sheet's content is its search field and tabs (the preamble gave the backend no clipboard
# service); its services settle.
QTest.qWait(200)
backend = root.findChild(QObject, "backend")


def reply(data, code=0):
    QMetaObject.invokeMethod(root, "reply", Q_ARG(int, code), Q_ARG(str, json.dumps(data)))
    QTest.qWait(30)


def reveal():
    QMetaObject.invokeMethod(page, "revealOnce")
    QTest.qWait(80)


off = dict(active=False)
good = dict(active=True, options={"excludeApps": True}, excludedApps="editor", kwinScriptActive=True,
            kwinScriptLoaded=True, warnings=[], session="0123456789abcdef")
assert backend.property("clipboardProtected") is True, "Backend.qml must start covered"

# The sheet opens before the helper answered: covered, explained, Reveal once first.
backend.setProperty("page", "clipboard")
QTest.qWait(120)
popup = find("popupContent")
page = popup.property("pageItem")
assert page.property("covered") is True and page.property("revealPeriod") == -1, "the sheet must open covered"
assert find("clipboardReveal") is not None and find("clipboardSearch") is None, "the sheet must show the cover"
passed("the real sheet opens covered before the helper answered")
assert page.property("firstFocusItem").objectName() == "clipboardReveal", "Reveal once must be the first focus item"
assert "Presentation" in find("clipboardCoverTitle").property("text"), "the cover must explain itself"
passed("the real sheet explains the cover and takes Reveal once as its first focus item")

# The pop-up gives the focus as main.qml does when it opens (the content's focusFirst()): it lands
# on Reveal once.
QMetaObject.invokeMethod(popup, "focusFirst")
assert find("clipboardReveal").property("activeFocus") is True, "the opening's focus pass must land on Reveal once"

# The opening check: the helper says Off, and the content shows without a reveal. The cover's
# button went with the cover: the focus is in the search field, and keys reach it.
backend.setProperty("popupOpen", True)
QTest.qWait(50)
assert int(root.property("requests")) == 1, "the opening must ask the helper once (%r)" % root.property("requests")
assert page.property("covered") is True, "a check on its way must not uncover"
reply(off)
assert backend.property("clipboardProtected") is False and page.property("covered") is False
field = find("clipboardSearch")
assert field is not None
reveal_once = root.findChild(QQuickItem, "clipboardReveal")
assert not reveal_once.property("activeFocus") and same_item(view.activeFocusItem(), field), (
    "once the opening check says Off, the focus must be in the search field, not on the button that went with the cover")
QTest.keyClick(view, Qt.Key_Q)
QTest.qWait(30)
assert field.property("text") == "q", "a key must reach the search field once the opening check said Off"
field.setProperty("text", "")
passed("the sheet's opening check asks the helper, and an Off answer shows the content with the focus in it")
QMetaObject.invokeMethod(root, "checkAgain")
reply(good)
assert page.property("covered") is True and page.property("revealPeriod") == -1, "a session seen by a check must cover"
reveal()
assert page.property("covered") is False and page.property("revealPeriod") == backend.property("clipboardProtection")
passed("Reveal once shows the real sheet's content for the protection period")

# Closing the sheet ends the reveal at once. Reopened the way main.qml does it (setPopupOpen: the
# page stays, the content is told of the opening, then popupOpen), the sheet starts covered, is
# shown again and takes a reveal again.
root.setProperty("popupOpen", False)
assert page.property("revealPeriod") == -1 and page.property("covered") is True, "closing must end the reveal at once"
QMetaObject.invokeMethod(popup, "opening")
root.setProperty("popupOpen", True)
QTest.qWait(60)
assert page.property("covered") is True and page.property("shown") is True, "a reopened sheet is shown and covered"
assert page.property("firstFocusItem").objectName() == "clipboardReveal"
passed("closing the sheet ends the reveal at once, and reopening starts covered")
reveal()
assert page.property("covered") is False and find("clipboardSearch") is not None, "Reveal once must work after the reopening"
passed("after the reopening the sheet takes a reveal again by name")

# Leaving the page ends the reveal in the turn of the change, before the page fades: nothing of
# the content is drawn, named or reachable on the way out, the fading page takes no reveal and no
# focus, and coming straight back starts covered. With the animations on, and with them off.
QAccessible.setActive(True)
kind = "animations on" if animated else "animations off"
assert evaluated(popup, "pal.motion.animate") is animated, "the sheet must run with the %s" % kind
field = find("clipboardSearch")
field.setProperty("text", "TEST_FUSION_SYNTHETIC_051")
field.forceActiveFocus()
QTest.qWait(60)
layer = page.parentItem()
assert field.hasActiveFocus() and layer.opacity() > 0.99, "the sheet must be shown and its search field focused"


def focus_in_sheet():
    item = view.activeFocusItem()
    while item is not None and not same_item(item, layer):
        item = item.parentItem()
    return item is not None


def still_covered():
    return (page.property("covered") is True and page.property("revealPeriod") == -1
            and not field.isVisible() and not field.property("enabled"))


def accessible_marker():
    interface = QAccessible.queryAccessibleInterface(field)
    return bool(interface and not interface.state().invisible
                and "SYNTHETIC" in interface.text(QAccessible.Text.Value))


# The sheet's own way back: the quick settings page takes the focus.
QMetaObject.invokeMethod(popup, "closePage", Q_ARG(bool, True))
assert (page.property("revealPeriod") == -1 and page.property("shown") is False and page.property("covered") is True), (
    "leaving must end the reveal in the turn of the change")
assert field.property("text") == "" and field.property("enabled") is False and not field.isVisible(), (
    "the covered controls must be cleared and disabled in the turn of the change")
assert not accessible_marker() and not field.hasActiveFocus(), (
    "the field must not be named or focused in the turn of the change")
assert layer.isVisible() is animated, "with the animations on the page is still fading; off, it is gone at once"
passed("leaving the clipboard page ends the reveal in the turn of the change, before the page fades (%s)" % kind)
for wait in (22, 48, 650):
    QTest.qWait(wait)
    assert still_covered(), "the sheet must stay covered %d ms after leaving" % wait
    assert not focus_in_sheet(), "the fading sheet must not take the focus %d ms after leaving" % wait
    QMetaObject.invokeMethod(page, "revealOnce")
    button = named("clipboardReveal")
    if button is not None:
        QMetaObject.invokeMethod(button, "clicked")
    assert still_covered(), "a reveal asked for on the way out is not one (%d ms after leaving)" % wait
QTest.qWait(60)
assert not layer.isVisible() and backend.property("page") == "main" and not focus_in_sheet()
# The page that follows has the focus: positively, on its first focus item.
main_first = evaluated(layer, "mainPage.firstFocusItem")  # the id lives where the loader does
assert main_first is not None and same_item(view.activeFocusItem(), main_first) and main_first.property("visualFocus"), (
    "after the sheet's own back from the keyboard, the quick settings page has the focus, with its ring")
passed("on the way out the sheet stays covered, takes no reveal and no focus, and is gone after the fade; "
       "then the quick settings page has the focus, with its ring (%s)" % kind)

# Straight back, in one turn with the departure: the new opening is covered, and nothing of the
# old reveal is left.
backend.setProperty("page", "clipboard")
QTest.qWait(120)
assert page.property("covered") is True and find("clipboardReveal") is not None, "coming back must start covered"
reveal()
backend.setProperty("page", "main")
backend.setProperty("page", "clipboard")
assert (page.property("covered") is True and page.property("revealPeriod") == -1 and page.property("shown") is True
        and page.property("firstFocusItem").objectName() == "clipboardReveal"), "coming straight back must start covered"
QTest.qWait(120)
assert still_covered() and find("clipboardReveal") is not None
passed("coming straight back to the clipboard page starts covered, with Reveal once first")

# A reveal and the departure in one turn: the focus the reveal queued is not given to the fading sheet.
QMetaObject.invokeMethod(page, "revealOnce")
backend.setProperty("page", "main")
QTest.qWait(30)
assert page.property("covered") is True and page.property("revealPeriod") == -1, "leaving must end the reveal"
assert not focus_in_sheet(), "the focus the reveal queued must not reach the fading sheet"
main_first = evaluated(layer, "mainPage.firstFocusItem")  # the id lives where the loader does
assert main_first is not None and same_item(view.activeFocusItem(), main_first), (
    "after a direct page change, the quick settings page has the focus")
passed("a reveal and the departure in one turn leave the focus to the quick settings page")
backend.setProperty("page", "clipboard")
QTest.qWait(120)
assert page.property("covered") is True

# Use the compact bar's Clipboard row as the opener. A Wi-Fi details button can be
# hidden on a machine without network devices. Back must restore the opener's focus ring.
QMetaObject.invokeMethod(popup, "closePage", Q_ARG(bool, True))
QTest.qWait(650)
opener = find("sheet-clipboard")
assert opener is not None and opener.isVisible() and not same_item(opener, evaluated(layer, "mainPage.firstFocusItem"))
QMetaObject.invokeMethod(popup, "openPage", Q_ARG(str, "clipboard"), Q_ARG(QQuickItem, opener))
QTest.qWait(120)
assert backend.property("page") == "clipboard" and page.property("covered") is True, "the sheet must open from the opener"
QMetaObject.invokeMethod(popup, "closePage", Q_ARG(bool, True))
QTest.qWait(60)
assert (backend.property("page") == "main" and same_item(view.activeFocusItem(), opener)
        and bool(opener.property("visualFocus"))), "after the sheet's own back, the opener must have the focus, with its ring"
passed("a sheet opened from an item of the quick settings page gives it the focus back when it closes (%s)" % kind)
backend.setProperty("page", "clipboard")
QTest.qWait(120)
assert page.property("covered") is True

# Another period: a start asked for covers before the helper answers.
reveal()
requests_before = int(root.property("requests"))
QMetaObject.invokeMethod(backend, "togglePresentation")
covered_before_helper_reply = bool(page.property("covered"))
assert covered_before_helper_reply, "a start asked for must cover the revealed sheet before the helper answers"
assert int(root.property("requests")) == requests_before + 1, "the start must be asked once"
assert page.property("revealPeriod") != backend.property("clipboardProtection"), "the reveal must belong to an earlier period"
reply(off)
assert page.property("covered") is False and find("clipboardSearch") is not None, "an Off answer must show the content again"
assert same_item(view.activeFocusItem(), find("clipboardSearch")), "... and the Off answer puts the focus back in the search field"
passed("a start asked for covers the revealed sheet before the helper answers; its Off answer shows the content again, "
       "the focus in it")
QMetaObject.invokeMethod(backend, "togglePresentation")
reply(good)
assert page.property("covered") is True, "the activation's answer must keep the sheet covered"
reveal()
QMetaObject.invokeMethod(root, "checkAgain")
reply(good)
assert page.property("covered") is False, "a check that sees the same session must keep the reveal"
passed("the activation's answer keeps the sheet covered, and a check that sees the same session keeps a new reveal")
QMetaObject.invokeMethod(root, "checkAgain")
reply(dict(good, session="fedcba9876543210"))
assert page.property("covered") is True and page.property("revealPeriod") != backend.property("clipboardProtection"), (
    "another session must cover the sheet")
reveal()
QMetaObject.invokeMethod(root, "checkAgain")
reply(dict(active=False, error="state_read_failed", message="private detail"), 1)
assert page.property("covered") is False, "a failed check in the same period must not revoke the reveal"
QMetaObject.invokeMethod(root, "checkAgain")
reply(off)
assert page.property("covered") is False
# Off was known, then a check fails: the state is uncertain, which is a new period, so covered.
QMetaObject.invokeMethod(root, "checkAgain")
reply(dict(active=False, error="state_read_failed", message="private detail"), 1)
assert (backend.property("clipboardProtected") is True and page.property("covered") is True
        and find("clipboardReveal") is not None), "a failed check after Off must cover the sheet"
QMetaObject.invokeMethod(root, "checkAgain")
reply(off)
assert page.property("covered") is False
passed("a check that sees another session covers a revealed sheet, and a failed check after Off covers it until a reply shows Off")

# A missing helper: its answer cannot show Off, so the sheet stays covered and explained, Reveal
# once is the way to the content, and the opt-out stays locked.
QMetaObject.invokeMethod(backend, "togglePresentation")
reply(dict(active=False, error="missing_helper"), 1)
assert (page.property("covered") is True and find("clipboardReveal") is not None
        and find("clipboardCoverNote") is not None), "a missing helper must leave the sheet covered and explained"
reveal()
assert page.property("covered") is False and find("clipboardSearch") is not None, "Reveal once must work without the helper"
backend.setProperty("page", "presentation")
QTest.qWait(120)
switch = find("presentation-hide-clipboard-switch")
assert switch is not None and not switch.property("enabled"), "the opt-out must stay locked"
passed("with a missing helper the sheet stays covered and explained, Reveal once still works, and Hide clipboard previews stays locked")
view.close()
print("PROBE_OK")
"""


def test_clipboard_cover_sheet():
    for animated in (True, False):
        result = run_probe(SHEET, 420, 8, True, False, "the real sheet", SHEET_PROBE, animated)
        probe_passed(result, "the clipboard cover on the real Backend.qml and PopupContent.qml passes (%s)"
                     % ("animations on" if animated else "animations off"))


test_clipboard_cover_sheet()

# The quick reopen, through main.qml's own code. What main.qml does around the pop-up's content
# is taken from main.qml at run time, verbatim (main_block): setPopupOpen, showClipboard,
# clipboardLoaded and its Connections, onPopupOpenChanged, the resetPage and closeSync timers and
# the pop-up's onVisibleChanged. PlasmaCore.AppletPopup is an Item here with only its visibility,
# and the content loader stands after it as the pop-up's main item does in main.qml. So the pop-up's
# visibility and the content's `open` follow popupOpen the way they do there, and `order` records
# which of the two ran first. With `followPopupOpen` off, `opened` drives the content instead, the
# other way round. The backend keeps its clipboard service: the history is this process's clipboard.


def main_block(marker, after=None):
    """The text of main.qml from `marker` (or after `after`) to where its braces balance."""
    text = (UI / "main.qml").read_text(encoding="utf-8")
    start = text.index(marker, text.index(after) if after else 0)
    depth, opened = 0, text.index("{", start)
    for at in range(opened, len(text)):
        if text[at] == "{":
            depth += 1
        elif text[at] == "}":
            depth -= 1
            if depth == 0:
                return text[start:at + 1].rstrip()
    raise AssertionError("main.qml: unbalanced block at " + marker)


SHEET_POPUP = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"
import "%(ui)s/../code/clipboard.js" as Clip

Item {
    id: root
    width: 420
    height: 780
    property bool keepClipboardService: true
    property bool popupOpen: false
    property bool contentWanted: false
    property string requestedPage: ""
    property bool clipboardWaiting: false
    property bool notificationsSeen: false
    property bool centreOpen: false
    property double openStarted: 0
    // Which ran first when popupOpen last flipped: "visible" (the pop-up's visibility moved the
    // focus) or "open" (the content's open changed).
    property var order: []
    // main.qml binds the content's open to popupOpen. The other order: `opened` drives it.
    property bool followPopupOpen: true
    property bool opened: false
    readonly property PopupContent popupContent: contentLoader.item as PopupContent
    readonly property Backend qsBackend: backend
    readonly property var replies: []
    property int requests: 0
    function reply(code: int, output: string): void { root.replies.shift()(code, output); }
    function checkAgain(): void { backend.presentation.refresh(); }
    function closeNotificationCentre(): void {}
    function placeAnchor(): void {}
    function fitWindow(): void {}
    QtObject {
        id: runner
        function run(command, callback): void { root.requests += 1; root.replies.push(callback); }
    }
    Backend {
        id: backend
        objectName: "backend"
        leader: false
        popupOpen: root.popupOpen
        // The probe scripts the helper's answers, so the command runner is never asked.
        Component.onCompleted: presentation.execService = runner
        onCloseRequested: root.setPopupOpen(false)
    }
    Timer { id: policyRefresh }

%(on_popup_open_changed)s
%(reset_page)s
%(close_sync)s
%(set_popup_open)s
%(show_clipboard)s
%(clipboard_loaded)s
%(clipboard_connections)s

    // The pop-up comes first, as in main.qml: its visibility is bound to popupOpen before the
    // content's open is.
    Item {
        id: popup
        objectName: "popup"
        visible: root.popupOpen && contentLoader.status === Loader.Ready
        function requestActivate(): void {}
%(popup_visible_changed)s
    }
    Loader {
        id: contentLoader
        active: root.contentWanted
        asynchronous: true
        focus: true
        sourceComponent: PopupContent {
            id: sheet
            objectName: "popupContent"
            backend: root.qsBackend
            open: root.followPopupOpen ? root.popupOpen : root.opened
            outerWidth: 356
            maxOuterHeight: 760
            Connections {
                target: popup
                function onVisibleChanged() { root.order.push("visible") }
            }
            Connections {
                target: sheet
                function onOpenChanged() { root.order.push("open") }
            }
        }
    }
}
"""

QUICK_REOPEN_PROBE = r"""
import atexit
import os
import subprocess
import time
QTest.qWait(200)
backend = root.findChild(QObject, "backend")
clipboard = backend.property("clipboard")
# A plain-text copy from the sheet (a snippet, a row's Plain text) goes to Klipper over D-Bus: a
# stand-in on the private bus writes down what it is asked to put on the clipboard.
copies = Path(os.environ["HOME"], "klipper-copies.txt")
klipper = subprocess.Popen([sys.executable, "-c", '''
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
name = dbus.service.BusName("org.kde.klipper", bus)
class Klipper(dbus.service.Object):
    @dbus.service.method("org.kde.klipper.klipper", in_signature="s")
    def setClipboardContents(self, text):
        open(%r, "a").write(text + "\\n")
Klipper(bus, "/klipper")
print("ready", flush=True)
GLib.MainLoop().run()
''' % str(copies)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
assert klipper.stdout.readline().strip() == "ready"


def stop_klipper():
    klipper.terminate()
    klipper.wait(timeout=5)


atexit.register(stop_klipper)
import dbus
session = dbus.SessionBus()


def wait_until(predicate, message, seconds=5.0):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        QTest.qWait(20)
        if predicate():
            return
    raise AssertionError(message)


def reply(data, code=0):
    QMetaObject.invokeMethod(root, "reply", Q_ARG(int, code), Q_ARG(str, json.dumps(data)))
    QTest.qWait(30)


def order_steps():
    # What ran when popupOpen last flipped, as text.
    value = root.property("order")
    return [str(step) for step in (value.toVariant() if hasattr(value, "toVariant") else value)]


def focus_within(item):
    # The focus is in `item` or below it (a list gives it to its current row).
    at = view.activeFocusItem()
    while at is not None and not same_item(at, item):
        at = at.parentItem()
    return at is not None


def open_sheet():
    before = int(root.property("requests"))
    QMetaObject.invokeMethod(root, "showClipboard", Q_ARG(bool, True))
    wait_until(lambda: bool(root.property("popupOpen")) and root.findChild(QQuickItem, "popupContent") is not None
               and root.findChild(QQuickItem, "popupContent").property("pageItem") is not None,
               "the sheet did not open")
    # Presentation is off for all of this: each opening asks, and each answer says Off.
    wait_until(lambda: int(root.property("requests")) > before, "the opening check was not asked")
    reply({"active": False})


wait_until(lambda: clipboard.property("available") is True, "the backend's clipboard service did not load")
wait_until(lambda: session.name_has_owner("org.kde.klipper"), "the Klipper stand-in did not take its name")
newest, older = "SYNTHETIC newest entry 4f2c", "SYNTHETIC older entry"
for text in (older, newest):
    app.clipboard().setText(text)
    QTest.qWait(150)
service = clipboard.property("service")
wait_until(lambda: service.property("sourceCount") >= 2, "the history did not take the entries")
backend.setProperty("clipboardSnippets", json.dumps([{"id": "s1", "title": "Synthetic snippet", "tags": [],
                                                      "body": "snippet body 9a"}]))
open_sheet()
# Looked up through the object tree, not by walking the items: inside the sheet's search field
# (Plasma's SearchField) there is an item whose wrapper aborts the process here (PySide 6.12.1).
page = root.findChild(QQuickItem, "popupContent").property("pageItem")
find = lambda name: next((i for i in page.findChildren(QQuickItem, name) if i.isVisible()), None)
assert backend.property("clipboardProtected") is False and page.property("covered") is False
history = find("clipboardList")
assert history is not None and history.property("count") >= 2
passed("with Presentation off, the sheet opened through main.qml's code shows the history")


def quick_reopen(arrange, reset_first, what):
    # Closes the sheet on what `arrange` left it, and opens it again at once: before resetPage
    # (300 ms) puts the page back, so backend.page stays "clipboard" and no page change resets it.
    if not bool(root.property("popupOpen")):
        open_sheet()
    arrange()
    if reset_first:
        root.setProperty("followPopupOpen", False)
        root.setProperty("opened", False)
    QMetaObject.invokeMethod(root, "showClipboard", Q_ARG(bool, False))
    QTest.qWait(30)
    assert not bool(root.property("popupOpen")) and backend.property("page") == "clipboard", "the sheet closed on its page"
    root.setProperty("order", [])
    if reset_first:
        root.setProperty("opened", True)
    asked = int(root.property("requests"))
    QMetaObject.invokeMethod(root, "showClipboard", Q_ARG(bool, True))
    QTest.qWait(40)
    # The opening check, as every opening asks it, answered Off at once: the state was Off already.
    if int(root.property("requests")) > asked:
        reply({"active": False})
    assert backend.property("page") == "clipboard", "the quick reopen found the page put back (resetPage ran)"
    order = order_steps()
    expected = ["open", "visible"] if reset_first else ["visible", "open"]
    assert order == expected, "the stand-in must give the %s order first (%r)" % (expected[0], order)
    # The sheet's first focus item is the history list, visible, and the focus is in it.
    first = page.property("firstFocusItem")
    same = focus_within(first)
    focused_visible = first is not None and first.isVisible() and same_item(first, find("clipboardList"))
    copies.write_text("")
    QTest.keyClick(view, Qt.Key_Return)
    QTest.qWait(150)
    copied_plain = copies.read_text()
    assert same and focused_visible and page.property("activeTab") == "all" and page.property("mode") == "list", (
        "after the quick reopen the focus must be on the visible history of the reset sheet (%s: "
        "activeTab %r, mode %r, focus in the first focus item %r, that item is the visible history %r)"
        % (what, page.property("activeTab"), page.property("mode"), same, focused_visible))
    # Choosing from the history moves the entry in Klipper's own model; a hidden snippet would
    # go out as a plain-text copy instead.
    assert app.clipboard().text() == newest and copied_plain == "", (
        "after the quick reopen Enter must choose what was copied last from the history, not copy "
        "something hidden as plain text (%s: clipboard %r, plain-text copy %r)"
        % (what, app.clipboard().text(), copied_plain))
    assert not bool(root.property("popupOpen")), "... and close the sheet (%s)" % what


def on_snippets():
    QMetaObject.invokeMethod(find("clipboardTab-snippets"), "clicked")
    QTest.qWait(60)
    find("snippetsList").forceActiveFocus()
    QTest.qWait(30)
    assert page.property("activeTab") == "snippets" and find("snippetsList").property("activeFocus")


def in_editor():
    QMetaObject.invokeMethod(page, "openMode", Q_ARG(str, "edit"), Q_ARG(int, 0))
    QTest.qWait(80)
    assert find("clipboardEditor") is not None and find("clipboardEditor").property("activeFocus")


# main.qml's order, as the stand-in gives it: the pop-up's visibility moves the focus, then the
# content's open is set.
quick_reopen(on_snippets, False, "Snippets tab active, main.qml's order")
passed("in main.qml's order (the pop-up's visibility moves the focus, then the content's open is set), "
       "a quick reopen from the Snippets tab puts the focus on the visible history, and Enter chooses the newest entry")
quick_reopen(in_editor, False, "editor open, main.qml's order")
passed("in main.qml's order, a quick reopen from the editor puts the focus on the visible history, "
       "and Enter chooses the newest entry")
# The other order: the content's open is set, then the pop-up's visibility moves the focus.
quick_reopen(on_snippets, True, "Snippets tab active, the other order")
quick_reopen(in_editor, True, "editor open, the other order")
passed("with the content's open set before the pop-up's visibility, the same holds")
assert klipper.poll() is None, "the Klipper stand-in left before the probe ended"
view.close()
stop_klipper()
print("PROBE_OK")
"""


def test_clipboard_quick_reopen():
    """The sheet reopened by Meta+V within the 300 ms before resetPage puts its page back: the page
    does not change, so the content's own page sync does not run; the sheet still starts reset,
    with the focus on what it shows, in main.qml's order and in the other one."""
    blocks = {
        name: main_block(marker, after)
        for name, marker, after in (
            ("set_popup_open", "function setPopupOpen(open: bool)", None),
            ("show_clipboard", "function showClipboard(open: bool)", None),
            ("clipboard_loaded", "function clipboardLoaded(): void", None),
            ("clipboard_connections", "Connections {\n        target: backend.clipboard", None),
            ("on_popup_open_changed", "onPopupOpenChanged: {", None),
            ("reset_page", "Timer {\n        id: resetPage", None),
            ("close_sync", "Timer {\n        id: closeSync", None),
            ("popup_visible_changed", "onVisibleChanged: {", "id: popup\n"),
        )
    }
    result = run_probe(SHEET_POPUP % dict(blocks, ui=UI.as_uri()), 420, 8, True, False, "the real sheet",
                       QUICK_REOPEN_PROBE)
    probe_passed(result, "the quick reopen through main.qml's own code passes")


test_clipboard_quick_reopen()

# Verify the real staged Backend.qml exposes callable toggle() on every toggle target called by
# performRequest(), immediately with popupOpen === false (before any popup is ever created).
perform_body = main_qml_text.split("function performRequest(", 1)[1].split("    // ---- Testing hook", 1)[0]
toggle_targets = sorted(set(re.findall(r"backend\.([A-Za-z0-9_]+)\.toggle\(\)", perform_body)))
check(
    toggle_targets == ["accessibility", "darkStyle", "dnd", "keepAwake", "night", "osk"],
    f"main.qml performRequest targets Backend.qml toggle facades {toggle_targets!r}",
)
with tempfile.TemporaryDirectory(prefix="pf-qs-backend-probe-") as probe_home:
    probe_env = dict(
        os.environ,
        HOME=probe_home,
        XDG_CONFIG_HOME=str(Path(probe_home) / ".config"),
        XDG_DATA_HOME=str(Path(probe_home) / ".local/share"),
        QT_QPA_PLATFORM="offscreen",
        QT_QPA_OFFSCREEN_NO_GLX="1",
        QT_QUICK_BACKEND="software",
    )
    backend_probe = subprocess.run(
        [
            sys.executable,
            "-c",
            f"""
import sys
from PySide6.QtCore import QObject, QUrl, Slot
from PySide6.QtQml import QQmlComponent, QQmlEngine, QQmlExpression, qmlContext
from PySide6.QtWidgets import QApplication

class Ctx(QObject):
    @Slot(str, result=str)
    def i18n(self, t): return t
    @Slot(str, str, result=str)
    @Slot(str, str, str, result=str)
    def i18nc(self, c, t, value=""): return t.replace("%1", value)
    @Slot(str, str, str, int, result=str)
    def i18ncp(self, c, s, p, n): return s if n == 1 else p

app = QApplication(sys.argv[:1])
engine = QQmlEngine()
ctx = Ctx()
engine.rootContext().setContextObject(ctx)
comp = QQmlComponent(engine, QUrl.fromLocalFile({str(UI / "Backend.qml")!r}))
backend = comp.create()
assert backend is not None, [e.toString() for e in comp.errors()]
loader = backend.findChild(QObject, "clipboardLoader")
if loader is not None:
    loader.setProperty("active", False)
assert backend.property("popupOpen") is False
bctx = qmlContext(backend)
for prop in {toggle_targets!r}:
    val, undef = QQmlExpression(
        bctx, backend, f"typeof backend.{{prop}} === 'object' && typeof backend.{{prop}}.toggle === 'function'"
    ).evaluate()
    assert not undef and val is True, f"Backend.qml missing callable {{prop}}.toggle() before popup open"
for fn in ("togglePresentation", "toggleKillSwitch"):
    val, undef = QQmlExpression(bctx, backend, f"typeof backend.{{fn}} === 'function'").evaluate()
    assert not undef and val is True, f"Backend.qml missing callable {{fn}}() before popup open"
assert backend.findChild(QObject, "precallLoader") is not None, "Backend.qml missing precallLoader"

# Each bar's clipboard view follows the shared protection (global/Instances.qml): covered until the
# helper says Presentation is off, with the period a reveal belongs to.
assert backend.property("clipboardProtected") is True, "Backend.qml must cover its clipboard view until Presentation is known off"
assert isinstance(backend.property("clipboardProtection"), int), "Backend.qml must expose the protection period"

# Verify direct toggles queued while notifLoader / keepAwakeLoader / a11yLoader / tabletLoader
# are still loading execute once when the service loads, and execute immediately once ready.
from PySide6.QtTest import QTest
notif_loader = backend.findChild(QObject, "notifLoader")
ka_loader = backend.findChild(QObject, "keepAwakeLoader")
a11y_loader = backend.findChild(QObject, "a11yLoader")
tablet_loader = backend.findChild(QObject, "tabletLoader")
assert notif_loader is not None and ka_loader is not None and a11y_loader is not None and tablet_loader is not None
notif_loader.setProperty("source", "")
ka_loader.setProperty("source", "")
a11y_loader.setProperty("source", "")
tablet_loader.setProperty("source", "")
QTest.qWait(20)
assert (notif_loader.property("item") is None and ka_loader.property("item") is None
        and a11y_loader.property("item") is None and tablet_loader.property("item") is None)

dnd_stub = QQmlComponent(engine)
dnd_stub.setData(
    b"import QtQuick\\nQtObject {{ property int count: 0; function toggleDnd() {{ count += 1; }} }}",
    QUrl(),
)
ka_stub = QQmlComponent(engine)
ka_stub.setData(
    b"import QtQuick\\nQtObject {{ property int count: 0; property string lastReason: ''; "
    b"function toggle(r) {{ count += 1; lastReason = r; }} }}",
    QUrl(),
)
a11y_stub = QQmlComponent(engine)
a11y_stub.setData(
    b"import QtQuick\\nQtObject {{ property int count: 0; property bool ready: false; "
    b"property bool initialized: false; property bool grayscaleSupported: false; "
    b"property bool grayscaleActive: false; property bool highContrastActive: false; "
    b"property bool reduceMotionActive: false; property bool largeTextActive: false; "
    b"property bool busy: false; property bool anyActive: false; "
    b"function toggleGrayscale() {{ if (grayscaleSupported) {{ count += 1; }} }} }}",
    QUrl(),
)
osk_stub = QQmlComponent(engine)
osk_stub.setData(
    b"import QtQuick\\nQtObject {{ property int count: 0; property bool oskReady: false; "
    b"property bool oskCanToggle: false; property bool oskVisible: false; "
    b"property bool oskPendingActivate: false; "
    b"function toggleOsk() {{ if (oskCanToggle) {{ count += 1; }} }} }}",
    QUrl(),
)

# Queue toggles before async loader items exist.
QQmlExpression(bctx, backend, "backend.dnd.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.keepAwake.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.accessibility.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.osk.toggle()").evaluate()
dnd_p, _ = QQmlExpression(bctx, backend, "backend.dnd.pendingToggles").evaluate()
ka_p, _ = QQmlExpression(bctx, backend, "backend.keepAwake.pendingToggles").evaluate()
a11y_p, _ = QQmlExpression(bctx, backend, "backend.accessibility.pendingToggles").evaluate()
osk_p, _ = QQmlExpression(bctx, backend, "backend.osk.pendingToggles").evaluate()
assert (dnd_p == 1 and ka_p == 1 and a11y_p == 1 and osk_p == 1), (
    f"expected pendingToggles==1 while loading, got dnd={{dnd_p}} ka={{ka_p}} a11y={{a11y_p}} osk={{osk_p}}"
)

notif_loader.setProperty("sourceComponent", dnd_stub)
ka_loader.setProperty("sourceComponent", ka_stub)
a11y_loader.setProperty("sourceComponent", a11y_stub)
tablet_loader.setProperty("sourceComponent", osk_stub)
for _ in range(40):
    QTest.qWait(25)
    if (notif_loader.property("item") is not None and ka_loader.property("item") is not None
            and a11y_loader.property("item") is not None and tablet_loader.property("item") is not None):
        break
assert (notif_loader.property("item") is not None and ka_loader.property("item") is not None
        and a11y_loader.property("item") is not None and tablet_loader.property("item") is not None)
assert notif_loader.property("item").property("count") == 1, "queued DND toggle must run once on load"
assert ka_loader.property("item").property("count") == 1, "queued KeepAwake toggle must run once on load"
assert ka_loader.property("item").property("lastReason") != "", "queued KeepAwake toggle passes reason"

# Accessibility and OSK must retain pendingToggles until initial probes complete.
assert a11y_loader.property("item").property("count") == 0, "grayscale toggle must wait for initialized"
assert tablet_loader.property("item").property("count") == 0, "OSK toggle must wait for oskReady"
a11y_p_wait, _ = QQmlExpression(bctx, backend, "backend.accessibility.pendingToggles").evaluate()
osk_p_wait, _ = QQmlExpression(bctx, backend, "backend.osk.pendingToggles").evaluate()
assert a11y_p_wait == 1 and osk_p_wait == 1, (
    f"pendingToggles lost before probes finished: a11y={{a11y_p_wait}} osk={{osk_p_wait}}"
)

# Complete async capability probes; queued toggles must now drain once.
a11y_item = a11y_loader.property("item")
a11y_item.setProperty("grayscaleSupported", True)
a11y_item.setProperty("ready", True)
a11y_item.setProperty("initialized", True)
osk_item = tablet_loader.property("item")
osk_item.setProperty("oskCanToggle", True)
osk_item.setProperty("oskReady", True)
QTest.qWait(25)
assert a11y_item.property("count") == 1, "queued Grayscale toggle must run once after initialized"
assert osk_item.property("count") == 1, "queued OSK toggle must run once after oskReady"
dnd_p2, _ = QQmlExpression(bctx, backend, "backend.dnd.pendingToggles").evaluate()
ka_p2, _ = QQmlExpression(bctx, backend, "backend.keepAwake.pendingToggles").evaluate()
a11y_p2, _ = QQmlExpression(bctx, backend, "backend.accessibility.pendingToggles").evaluate()
osk_p2, _ = QQmlExpression(bctx, backend, "backend.osk.pendingToggles").evaluate()
assert dnd_p2 == 0 and ka_p2 == 0 and a11y_p2 == 0 and osk_p2 == 0, "pendingToggles cleared after flush"

# Subsequent toggle while loaded runs immediately.
QQmlExpression(bctx, backend, "backend.dnd.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.keepAwake.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.accessibility.toggle()").evaluate()
QQmlExpression(bctx, backend, "backend.osk.toggle()").evaluate()
assert notif_loader.property("item").property("count") == 2, "ready DND toggle runs immediately"
assert ka_loader.property("item").property("count") == 2, "ready KeepAwake toggle runs immediately"
assert a11y_item.property("count") == 2, "ready Grayscale toggle runs immediately"
assert osk_item.property("count") == 2, "ready OSK toggle runs immediately"

# The scripted two-bar test relies on the actual runner surviving the widget too.
shared_runner = QQmlExpression(bctx, backend, '''
    !!backend.presentation.execService && backend.presentation.execService === Instances.presentationExec.item
''')
for _ in range(100):
    if shared_runner.evaluate()[0] is True:
        break
    QTest.qWait(20)
else:
    raise AssertionError("Presentation must use the shared runner even before the popup opens")

# Dark style toggle must reset any stale GTK portal high-contrast key in both the paired
# DarkModeControl branch and the unpaired plasma-apply-lookandfeel fallback branch.
disp_loader = backend.findChild(QObject, "displayLoader")
exec_loader = backend.findChild(QObject, "execLoader")
assert disp_loader is not None and exec_loader is not None
disp_loader.setProperty("source", "")
exec_loader.setProperty("source", "")
QTest.qWait(20)
exec_stub = QQmlComponent(engine)
exec_stub.setData(
    b"import QtQuick\\nQtObject {{ property var commands: []; property int nextExitCode: 0; "
    b"function run(cmd, cb) {{ var a = commands.slice(); a.push(cmd); commands = a; "
    b"if (typeof cb === 'function') cb(nextExitCode, ''); }} }}",
    QUrl(),
)
disp_stub = QQmlComponent(engine)
disp_stub.setData(
    b"import QtQuick\\nQtObject {{ property string currentTheme: 'Plasma Fusion Dark'; "
    b"property string otherTheme: 'Plasma Fusion Light'; "
    b"property bool darkModeFromPairing: true; property var calls: []; "
    b"function setDarkMode(on) {{ var a = calls.slice(); a.push(on); calls = a; }} }}",
    QUrl(),
)
exec_loader.setProperty("sourceComponent", exec_stub)
disp_loader.setProperty("sourceComponent", disp_stub)
for _ in range(40):
    QTest.qWait(25)
    if exec_loader.property("item") is not None and disp_loader.property("item") is not None:
        break
exec_item = exec_loader.property("item")
disp_item = disp_loader.property("item")
assert exec_item is not None and disp_item is not None
pal_dark, _ = QQmlExpression(bctx, backend, "backend.pal.dark").evaluate()
disp_item.setProperty("darkModeFromPairing", bool(pal_dark))
exec_item.setProperty("nextExitCode", 0)
a11y_item.setProperty("highContrastActive", True)
QQmlExpression(bctx, backend, "backend.darkStyle.toggle()").evaluate()
cmds1 = exec_item.property("commands")
cmds1 = list(cmds1.toVariant() if hasattr(cmds1, "toVariant") else cmds1)
assert len(cmds1) == 1 and "org.gnome.desktop.a11y.interface high-contrast false" in cmds1[0], (
    f"paired darkStyle.toggle must clear portal high-contrast, got {{cmds1!r}}"
)
assert a11y_item.property("highContrastActive") is False, "paired darkStyle.toggle must clear highContrastActive"

disp_item.setProperty("otherTheme", "Breeze")
exec_item.setProperty("nextExitCode", 1)
a11y_item.setProperty("highContrastActive", True)
QQmlExpression(bctx, backend, "backend.darkStyle.toggle()").evaluate()
assert a11y_item.property("highContrastActive") is True, (
    "failed fallback darkStyle.toggle must preserve highContrastActive"
)

exec_item.setProperty("nextExitCode", 0)
QQmlExpression(bctx, backend, "backend.darkStyle.toggle()").evaluate()
cmds2 = exec_item.property("commands")
cmds2 = list(cmds2.toVariant() if hasattr(cmds2, "toVariant") else cmds2)
assert len(cmds2) == 3 and "plasma-apply-lookandfeel" in cmds2[2] and "org.gnome.desktop.a11y.interface high-contrast false" in cmds2[2], (
    f"fallback darkStyle.toggle must clear portal high-contrast, got {{cmds2!r}}"
)
assert a11y_item.property("highContrastActive") is False, "fallback darkStyle.toggle must clear highContrastActive on success"

# Plasma's audio service already shows default changes, including mute and battery information.
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
daemon = dbus.service.BusName("org.kde.kded6", bus, do_not_queue=True)
shell = dbus.service.BusName("org.kde.plasmashell", bus, do_not_queue=True)
modules = ["audioshortcutsservice"]
notices = []
held = None
class Daemon(dbus.service.Object):
    @dbus.service.method("org.kde.kded6", out_signature="as", async_callbacks=("reply", "error"))
    def loadedModules(self, reply, error):
        if held is None:
            reply(modules)
        else:
            held.append(reply)
class Osd(dbus.service.Object):
    @dbus.service.method("org.kde.osdService", in_signature="ss")
    def showText(self, icon, text):
        notices.append(str(text))
service = Daemon(bus, "/kded")
osd = Osd(bus, "/org/kde/osdService")
def confirm(extra=""):
    expression = QQmlExpression(bctx, backend, '''
        backend.favoriteOutputs.current = {{ name: "test_sink" }};
        backend.favoriteOutputs.confirmed("Headset");
    ''' + extra)
    expression.evaluate()
    assert not expression.hasError(), expression.error().toString()
    QTest.qWait(150)
confirm()
assert not notices, f"duplicate output notification: {{notices}}"
modules.clear()
confirm("backend.favoriteOutputs.current = null")
assert not notices, "a delayed reply should not announce a vanished output"
confirm()
assert len(notices) == 1 and "Headset" in notices[0], f"missing fallback notice without the audio service: {{notices}}"
expression = QQmlExpression(bctx, backend, '''
    backend.favoriteOutputs.current = {{ name: "usb_device", description: "DAC Unit 4819",
        properties: {{ "device.serial": "Unit_4819" }} }};
    backend.favoriteOutputs.target = {{ device: backend.favoriteOutputs.current }};
    backend.favoriteOutputs.finish(true, false);
''')
expression.evaluate()
assert not expression.hasError(), expression.error().toString()
QTest.qWait(150)
assert len(notices) == 2 and notices[-1] and "4819" not in notices[-1], "serial in fallback OSD"
print("OUTPUT_FEEDBACK_OK")

# Each top bar has its own backend. Bar A confirms B, then bar B switches to C and back to B
# before the audio service's reply reaches bar A.
other = comp.create()
assert other is not None, [e.toString() for e in comp.errors()]
other_loader = other.findChild(QObject, "clipboardLoader")
if other_loader is not None:
    other_loader.setProperty("active", False)
engine.rootContext().setContextProperty("otherBar", other)
latest = []
for loaded in ([], ["audioshortcutsservice"]):
    modules[:] = loaded
    held = []
    del notices[:]
    expression = QQmlExpression(bctx, backend, '''
        const b = {{ name: "sink_b", description: "B" }};
        const c = {{ name: "sink_c", description: "C" }};
        const bars = [backend.favoriteOutputs, otherBar.favoriteOutputs];
        const confirm = (bar, device) => {{
            for (const each of bars) {{
                each.current = device;
            }}
            bar.target = {{ device: device }};
            bar.finish(true, false);
        }};
        confirm(bars[0], b);
        confirm(bars[1], c);
        confirm(bars[1], b);
    ''')
    expression.evaluate()
    assert not expression.hasError(), expression.error().toString()
    QTest.qWait(150)
    waiting, held = held, None
    for reply in waiting:
        reply(modules)
    QTest.qWait(150)
    latest.append((len(waiting), list(notices)))
expected = [(3, ["Audio output: B"]), (3, [])]
print("OUTPUT_LATEST_OK" if latest == expected else f"OUTPUT_LATEST_FAILED {{latest!r}}")
print("BACKEND_TOGGLES_OK")
""",
        ],
        capture_output=True,
        text=True,
        timeout=60,
        env=probe_env,
    )
check(
    backend_probe.returncode == 0 and "BACKEND_TOGGLES_OK" in backend_probe.stdout,
    f"real Backend.qml exposes callable toggle() for all four toggle hooks before popup open "
    f"(rc={backend_probe.returncode}, stderr={backend_probe.stderr.strip()[-240:]!r})",
)
check("OUTPUT_FEEDBACK_OK" in backend_probe.stdout, "Only announce confirmed switches without native output feedback")
latest_line = next((line for line in backend_probe.stdout.splitlines() if line.startswith("OUTPUT_LATEST")), "")
check(latest_line == "OUTPUT_LATEST_OK",
      f"Across bars only the latest confirmed switch announces its output, never beside Plasma's ({latest_line!r})")

# Verify main.xml documents the four openRequest toggle modes.
main_xml_root = ET.parse(UI.parent / "config/main.xml").getroot()
open_req_label = ""
for entry in main_xml_root.iter():
    if entry.tag.endswith("entry") and entry.attrib.get("name") == "openRequest":
        for child in entry:
            if child.tag.endswith("label") and child.text:
                open_req_label = child.text
for mode, _ in toggle_cases:
    check(mode in open_req_label, f"main.xml openRequest label documents {mode}")

# Verify real staged Accessibility.qml against a private-bus KWin /Effects stand-in and scripted Exec:
# readiness, probe failure propagation, live grayscale toggle & verification, deferred snapshot delete,
# stale refresh rejection, High contrast save-before-apply, and Large text inherited delete + refreshFonts.
A11Y_SERVICE_PROBE = r"""
import os, stat, subprocess, sys, tempfile, time
from pathlib import Path
import dbus
from PySide6.QtCore import QMetaObject, QUrl, Q_ARG
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest

KWIN_EFFECTS = '''
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
class Effects(dbus.service.Object):
    def __init__(self, bus, path):
        super().__init__(bus, path)
        self.supported = True
        self.loaded = False
        self.fail_loaded = False
        self.allow_load = True
        self.allow_unload = True
        self.calls = []
    @dbus.service.method("org.plasmafusion.EffectsControl", in_signature="bbbbb")
    def setState(self, supported, loaded, fail_loaded, allow_load, allow_unload):
        self.supported = bool(supported)
        self.loaded = bool(loaded)
        self.fail_loaded = bool(fail_loaded)
        self.allow_load = bool(allow_load)
        self.allow_unload = bool(allow_unload)
    @dbus.service.method("org.plasmafusion.EffectsControl", out_signature="as")
    def takeCalls(self):
        out = list(self.calls)
        self.calls.clear()
        return out
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b")
    def isEffectSupported(self, name):
        return self.supported
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b")
    def isEffectLoaded(self, name):
        if self.fail_loaded:
            raise dbus.DBusException("isEffectLoaded failed")
        return self.loaded
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b")
    def loadEffect(self, name):
        self.calls.append("loadEffect")
        if self.allow_load:
            self.loaded = True
            return True
        return False
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s")
    def reconfigureEffect(self, name):
        self.calls.append("reconfigureEffect")
    @dbus.service.method("org.kde.kwin.Effects", in_signature="s", out_signature="b")
    def unloadEffect(self, name):
        self.calls.append("unloadEffect")
        if self.allow_unload:
            self.loaded = False
            return True
        return False
name = dbus.service.BusName("org.kde.KWin", bus)
Effects(bus, "/Effects")
print("ready", flush=True)
GLib.MainLoop().run()
'''

a11y_qml = Path(sys.argv[1])
kwin = subprocess.Popen([sys.executable, "-c", KWIN_EFFECTS], stdout=subprocess.PIPE, text=True)
try:
    assert kwin.stdout.readline().strip() == "ready"
    bus = dbus.SessionBus()
    ctrl = dbus.Interface(bus.get_object("org.kde.KWin", "/Effects"), "org.plasmafusion.EffectsControl")

    app = QGuiApplication(sys.argv[:1])
    engine = QQmlEngine()
    exec_comp = QQmlComponent(engine)
    exec_comp.setData(b'''
import QtQuick
QtObject {
    property string probeOut: ""
    property int probeCode: 0
    property int writeCode: 0
    property bool holdNextProbe: false
    property var heldProbeCb: null
    property var writeCmds: []
    function clearWrites() { writeCmds = []; }
    function releaseHeldProbe(code, out) {
        var cb = heldProbeCb;
        heldProbeCb = null;
        if (cb) { cb(code, out); }
    }
    function run(cmd, cb) {
        var isProbe = cmd.indexOf("r() { k=$1;") >= 0;
        if (isProbe) {
            if (holdNextProbe) {
                holdNextProbe = false;
                heldProbeCb = cb;
                return;
            }
            var c = probeCode, o = probeOut;
            Qt.callLater(function() { if (cb) cb(c, o); });
            return;
        }
        var next = writeCmds.slice();
        next.push(cmd);
        writeCmds = next;
        var wc = writeCode;
        Qt.callLater(function() { if (cb) cb(wc, ""); });
    }
}
''', QUrl())
    mock_exec = exec_comp.create()
    assert mock_exec is not None, [e.toString() for e in exec_comp.errors()]

    svc_comp = QQmlComponent(engine, QUrl.fromLocalFile(str(a11y_qml)))
    svc = svc_comp.create()
    assert svc is not None, [e.toString() for e in svc_comp.errors()]

    def wait_until(pred, msg, secs=4.0):
        end = time.monotonic() + secs
        while time.monotonic() < end:
            QTest.qWait(20)
            if pred():
                return
        raise AssertionError(msg)

    def writes():
        val = svc.property("exec").property("writeCmds")
        val = val.toVariant() if hasattr(val, "toVariant") else val
        return [str(x) for x in (val or [])]

    # 1. Before exec attaches, ready is False; once exec attaches and probes finish, ready is True.
    assert svc.property("ready") is False
    mock_exec.setProperty("probeOut", "mode=0\nintensity=1.0\ncolorScheme=PlasmaFusionDark\nanimFactor=1\n")
    svc.setProperty("exec", mock_exec)
    wait_until(lambda: svc.property("ready") is True and svc.property("initialized") is True, "service did not become ready")
    assert svc.property("grayscaleSupported") is True and svc.property("grayscaleActive") is False

    # 2. probeCommand propagates non-zero kreadconfig6 exit status (never silently returns 0).
    probe_cmd = str(svc.property("probeCommand"))
    with tempfile.TemporaryDirectory(prefix="pf-a11y-kread-") as shim_dir:
        shim = Path(shim_dir) / "kreadconfig6"
        shim.write_text("#!/bin/sh\nexit 2\n", encoding="utf-8")
        shim.chmod(shim.stat().st_mode | stat.S_IXUSR)
        res = subprocess.run(
            ["sh", "-c", probe_cmd],
            env=dict(os.environ, PATH=f"{shim_dir}:{os.environ.get('PATH', '')}"),
            capture_output=True,
            text=True,
        )
        assert res.returncode == 2, f"probeCommand masked kreadconfig6 failure: rc={res.returncode}"

    # 3. Multi-monitor toggleGrayscale() derives target from LIVE KWin state (cached false, live loaded + mode=3 -> turns OFF).
    ctrl.setState(True, True, False, True, True)
    ctrl.takeCalls()
    mock_exec.setProperty("probeOut", "mode=3\nintensity=1.0\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    assert svc.property("grayscaleActive") is False
    QMetaObject.invokeMethod(svc, "toggleGrayscale")
    wait_until(lambda: not svc.property("busy") and len(writes()) >= 2, "live toggleGrayscale did not finish")
    assert "unloadEffect" in [str(c) for c in ctrl.takeCalls()], "stale cached false must still disable live grayscale"
    assert svc.property("grayscaleActive") is False

    # 4. D-Bus isEffectLoaded error aborts toggle without writing kwinrc or clobbering saved filter.
    ctrl.setState(True, True, True, True, True)
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setGrayscale", Q_ARG(bool, True))
    wait_until(lambda: not svc.property("busy"), "failed isEffectLoaded did not clear busy")
    assert writes() == [], f"D-Bus error must not perform any writes, got {writes()!r}"

    # 5. Enable fails live verification if loadEffect returns false & effect stays unloaded.
    ctrl.setState(True, False, False, False, True)
    ctrl.takeCalls()
    mock_exec.setProperty("probeOut", "mode=0\nintensity=1.0\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setGrayscale", Q_ARG(bool, True))
    wait_until(lambda: not svc.property("busy"), "failed loadEffect verify did not settle")
    assert svc.property("grayscaleActive") is False, "unloaded effect must never report grayscaleActive=true"

    # 6. Disable keeps PreviousColorBlindness* intact when live unload fails, and deletes only after verified unload.
    ctrl.setState(True, True, False, True, False)
    mock_exec.setProperty("probeOut", "mode=3\nintensity=1.0\nprevLoaded=false\nprevMode=1\nprevIntensity=0.8\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setGrayscale", Q_ARG(bool, False))
    wait_until(lambda: not svc.property("busy") and len(writes()) >= 1, "failed unload did not finish")
    assert not any("PreviousColorBlindness" in w and "--delete" in w for w in writes()), (
        f"saved filter must not be deleted when unload fails: {writes()!r}"
    )
    ctrl.setState(True, True, False, True, True)
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setGrayscale", Q_ARG(bool, False))
    wait_until(lambda: not svc.property("busy") and len(writes()) >= 2, "verified unload did not clear saved keys")
    assert any("PreviousColorBlindnessMode" in w and "--delete" in w for w in writes()[1:]), (
        f"saved filter must be deleted in post-verify phase: {writes()!r}"
    )

    # 7. Stale refresh completing after a successful write must not overwrite reduceMotionActive.
    ctrl.setState(True, False, False, True, True)
    mock_exec.setProperty("probeOut", "animFactor=1\n")
    mock_exec.setProperty("holdNextProbe", True)
    QMetaObject.invokeMethod(svc, "refresh")
    QTest.qWait(30)
    QMetaObject.invokeMethod(svc, "setReduceMotion", Q_ARG(bool, True))
    wait_until(lambda: not svc.property("busy") and svc.property("reduceMotionActive") is True, "setReduceMotion(true) failed")
    QMetaObject.invokeMethod(mock_exec, "releaseHeldProbe", Q_ARG("QVariant", 0), Q_ARG("QVariant", "animFactor=1\n"))
    QTest.qWait(40)
    assert svc.property("reduceMotionActive") is True, "stale refresh overwrote successful reduceMotion write"

    # 8. High contrast writes PreviousColorScheme BEFORE plasma-apply-colorscheme on enable, and deletes AFTER on disable.
    mock_exec.setProperty("probeOut", "colorScheme=PlasmaFusionDark\nlookAndFeel=org.plasmafusion.dark.desktop\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setHighContrast", Q_ARG(bool, True))
    wait_until(lambda: not svc.property("busy") and len(writes()) == 1, "setHighContrast(true) failed")
    hc_en = writes()[0]
    assert hc_en.index("PreviousColorScheme") < hc_en.index("plasma-apply-colorscheme"), f"wrong enable order: {hc_en}"
    mock_exec.setProperty("probeOut", "colorScheme=PlasmaFusionHighContrast\nprevColorScheme=PlasmaFusionDark\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setHighContrast", Q_ARG(bool, False))
    wait_until(lambda: not svc.property("busy") and len(writes()) == 1, "setHighContrast(false) failed")
    hc_dis = writes()[0]
    assert hc_dis.index("plasma-apply-colorscheme") < hc_dis.index("PreviousColorScheme"), f"wrong disable order: {hc_dis}"

    # 9. Large text with inherited (absent) General/font saves __inherited__, emits refreshFonts on enable AND disable,
    # and deletes General/font on disable instead of writing an explicit font.
    mock_exec.setProperty("probeOut", "font=\nprevFont=\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setLargeText", Q_ARG(bool, True))
    wait_until(lambda: not svc.property("busy") and len(writes()) == 1, "setLargeText(true) failed")
    lt_en = writes()[0]
    assert "__inherited__" in lt_en and "Manrope,12.75" in lt_en and "refreshFonts" in lt_en, f"bad enable cmd: {lt_en}"
    mock_exec.setProperty("probeOut", "font=Manrope,12.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,,0,0\nprevFont=__inherited__\n")
    QMetaObject.invokeMethod(mock_exec, "clearWrites")
    QMetaObject.invokeMethod(svc, "setLargeText", Q_ARG(bool, False))
    wait_until(lambda: not svc.property("busy") and len(writes()) == 1, "setLargeText(false) failed")
    lt_dis = writes()[0]
    assert "--key" in lt_dis and "'font'" in lt_dis and "'--delete'" in lt_dis, f"must delete inherited font: {lt_dis}"
    assert "Manrope" not in lt_dis, f"must not pin explicit Manrope when restoring inherited font: {lt_dis}"
    assert "refreshFonts" in lt_dis, f"disable must emit refreshFonts: {lt_dis}"
    print("A11Y_SERVICE_OK")
finally:
    kwin.terminate()
    kwin.wait(5)
"""

a11y_probe = subprocess.run(
    ["dbus-run-session", "--", sys.executable, "-c", A11Y_SERVICE_PROBE, str(UI / "services/Accessibility.qml")],
    capture_output=True,
    text=True,
    timeout=60,
    env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QPA_OFFSCREEN_NO_GLX="1", QT_QUICK_BACKEND="software"),
)
check(
    a11y_probe.returncode == 0 and "A11Y_SERVICE_OK" in a11y_probe.stdout,
    f"real Accessibility.qml service lifecycle, live KWin checks, probe failure, and refreshFonts pass "
    f"(rc={a11y_probe.returncode}, stderr={a11y_probe.stderr.strip()[-320:]!r})",
)

# Real Backend.qml + services/Battery.qml UPower telemetry probe over a private system bus:
# verifies zero background polling while popupOpen=false, live EnumerateDevices+GetAll on
# popupOpen=true, peripheral filtering, design-weighted health & max cycles, localized formatting,
# and TopBar tooltip integration.
BATTERY_TELEMETRY_PROBE = r"""
import os, shutil, subprocess, sys, tempfile, time
from pathlib import Path
import dbus
from dbus.mainloop.glib import DBusGMainLoop
from PySide6.QtCore import QObject, QUrl, Slot
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest

UPOWER_MOCK = '''
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
bus = dbus.SystemBus()
DEVICES = {
    "/org/freedesktop/UPower/devices/DisplayDevice": {
        "Type": dbus.UInt32(2), "PowerSupply": dbus.Boolean(True), "IsPresent": dbus.Boolean(True),
        "State": dbus.UInt32(2), "Percentage": dbus.Double(78.0), "EnergyRate": dbus.Double(14.24),
        "Capacity": dbus.Double(0.0), "EnergyFull": dbus.Double(0.0),
        "EnergyFullDesign": dbus.Double(0.0), "ChargeCycles": dbus.Int32(-1),
    },
    "/org/freedesktop/UPower/devices/battery_BAT0": {
        "Type": dbus.UInt32(2), "PowerSupply": dbus.Boolean(True), "IsPresent": dbus.Boolean(True),
        "State": dbus.UInt32(2), "Percentage": dbus.Double(80.0), "EnergyRate": dbus.Double(10.04),
        "Capacity": dbus.Double(94.0), "EnergyFull": dbus.Double(47.0),
        "EnergyFullDesign": dbus.Double(50.0), "ChargeCycles": dbus.Int32(142),
    },
    "/org/freedesktop/UPower/devices/battery_BAT1": {
        "Type": dbus.UInt32(2), "PowerSupply": dbus.Boolean(True), "IsPresent": dbus.Boolean(True),
        "State": dbus.UInt32(2), "Percentage": dbus.Double(70.0), "EnergyRate": dbus.Double(4.2),
        "Capacity": dbus.Double(80.0), "EnergyFull": dbus.Double(20.0),
        "EnergyFullDesign": dbus.Double(25.0), "ChargeCycles": dbus.Int32(95),
    },
    "/org/freedesktop/UPower/devices/mouse_hidpp": {
        "Type": dbus.UInt32(5), "PowerSupply": dbus.Boolean(False), "IsPresent": dbus.Boolean(True),
        "State": dbus.UInt32(2), "Percentage": dbus.Double(55.0), "EnergyRate": dbus.Double(99.0),
        "Capacity": dbus.Double(10.0), "EnergyFull": dbus.Double(1.0),
        "EnergyFullDesign": dbus.Double(10.0), "ChargeCycles": dbus.Int32(999),
    },
}
STATE = {"fail_bat1": False, "delay_ms": 0}
class UPower(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, "/org/freedesktop/UPower")
        self.enum_calls = 0
    @dbus.service.method("org.freedesktop.UPower", out_signature="ao")
    def EnumerateDevices(self):
        self.enum_calls += 1
        return dbus.Array([dbus.ObjectPath(p) for p in DEVICES], signature="o")
    @dbus.service.method("org.freedesktop.UPower", out_signature="o")
    def GetDisplayDevice(self):
        return dbus.ObjectPath("/org/freedesktop/UPower/devices/DisplayDevice")
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, iface, prop):
        return self.GetAll(iface)[prop]
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        return dbus.Dictionary({
            "DaemonVersion": dbus.String("1.90.4"),
            "OnBattery": dbus.Boolean(True),
            "LidIsPresent": dbus.Boolean(True),
            "LidIsClosed": dbus.Boolean(False),
        }, signature="sv")
    @dbus.service.method("org.plasmafusion.UPowerControl", out_signature="i")
    def enumCalls(self):
        return self.enum_calls
    @dbus.service.method("org.plasmafusion.UPowerControl")
    def setCharging(self):
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT0"]["State"] = dbus.UInt32(1)
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT0"]["EnergyRate"] = dbus.Double(28.6)
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT1"]["State"] = dbus.UInt32(1)
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT1"]["EnergyRate"] = dbus.Double(0.0)
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT0"]["ChargeCycles"] = dbus.Int32(1)
        DEVICES["/org/freedesktop/UPower/devices/battery_BAT1"]["ChargeCycles"] = dbus.Int32(1)
    @dbus.service.method("org.plasmafusion.UPowerControl", in_signature="b")
    def setBat1Fail(self, fail):
        STATE["fail_bat1"] = bool(fail)
    @dbus.service.method("org.plasmafusion.UPowerControl", in_signature="i")
    def setDelayMs(self, ms):
        STATE["delay_ms"] = max(0, int(ms))
class Device(dbus.service.Object):
    def __init__(self, bus, path):
        super().__init__(bus, path)
        self.path = path
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, iface, prop):
        return DEVICES[self.path][prop]
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}",
                         async_callbacks=("ok", "err"))
    def GetAll(self, iface, ok, err):
        def reply():
            if STATE["fail_bat1"] and self.path.endswith("battery_BAT1"):
                err(dbus.DBusException("simulated GetAll failure"))
            else:
                ok(dbus.Dictionary(DEVICES[self.path], signature="sv"))
            return False
        if STATE["delay_ms"] > 0:
            GLib.timeout_add(STATE["delay_ms"], reply)
        else:
            reply()
name = dbus.service.BusName("org.freedesktop.UPower", bus)
UPower(bus)
for p in DEVICES:
    Device(bus, p)
print("ready", flush=True)
GLib.MainLoop().run()
'''

def fill(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text

class I18nCtx(QObject):
    @Slot(str, result=str)
    @Slot(str, "QVariant", result=str)
    def i18n(self, text, *args):
        return fill(text, args)
    @Slot(str, str, result=str)
    @Slot(str, str, "QVariant", result=str)
    @Slot(str, str, "QVariant", "QVariant", result=str)
    def i18nc(self, context, text, *args):
        return fill(text, args)
    @Slot(str, str, str, "QVariant", result=str)
    @Slot(str, str, str, "QVariant", "QVariant", result=str)
    def i18ncp(self, context, singular, plural, count, *args):
        return fill(singular if count == 1 else plural, (count,) + args)

def stop_helper(proc):
    if proc is None:
        return
    try:
        proc.terminate()
        try:
            proc.wait(5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(5)
    except Exception:
        pass

ui_dir = Path(sys.argv[1])
home_dir = tempfile.mkdtemp(prefix="pf-bat-probe-")
os.environ["HOME"] = home_dir
for k in ("XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
    os.environ.pop(k, None)

bus_conf = Path(home_dir) / "bus.conf"
bus_conf.write_text(
    '<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" '
    '"http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">\n'
    '<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen>'
    '<policy context="default"><allow send_destination="*" eavesdrop="true"/>'
    '<allow eavesdrop="true"/><allow own="*"/></policy></busconfig>\n',
    encoding="utf-8",
)
sys_bus = subprocess.Popen(
    ["dbus-daemon", f"--config-file={bus_conf}", "--print-address=1", "--nofork"],
    stdout=subprocess.PIPE,
    stderr=subprocess.DEVNULL,
    text=True,
)
upower = None
try:
    sys_addr = sys_bus.stdout.readline().strip()
    sys_bus.stdout.close()
    assert sys_addr, "failed to start private system dbus-daemon"
    os.environ["DBUS_SYSTEM_BUS_ADDRESS"] = sys_addr
    upower = subprocess.Popen(
        [sys.executable, "-c", UPOWER_MOCK],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        env=dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=sys_addr),
    )
    assert upower.stdout.readline().strip() == "ready"
    upower.stdout.close()

    DBusGMainLoop(set_as_default=True)
    ctrl = dbus.Interface(
        dbus.SystemBus().get_object("org.freedesktop.UPower", "/org/freedesktop/UPower"),
        "org.plasmafusion.UPowerControl",
    )

    app = QGuiApplication(sys.argv[:1])
    engine = QQmlEngine()
    ctx = I18nCtx()
    engine.rootContext().setContextObject(ctx)
    comp = QQmlComponent(engine, QUrl.fromLocalFile(str(ui_dir / "Backend.qml")))
    backend = comp.create()
    assert backend is not None, [e.toString() for e in comp.errors()]
    backend.setProperty("leader", False)

    def wait_until(pred, msg, secs=4.0):
        end = time.monotonic() + secs
        while time.monotonic() < end:
            QTest.qWait(20)
            if pred():
                return
        raise AssertionError(msg)

    loader = backend.findChild(QObject, "batteryLoader")
    assert loader is not None, "Backend.qml must expose objectName batteryLoader"
    wait_until(lambda: loader.property("item") is not None, "batteryLoader did not load Battery.qml")
    bat_svc = loader.property("item")
    bat = backend.property("battery")
    wait_until(lambda: bool(bat.property("present")), "BatteryControlModel did not see mock system batteries")

    # 1. With popupOpen=false, zero UPower telemetry calls run across more than 2x pollIntervalMs.
    bat_svc.setProperty("pollIntervalMs", 200)
    QTest.qWait(60)
    calls_closed_start = int(ctrl.enumCalls())
    QTest.qWait(550)
    assert bat_svc.property("active") is False, "Battery.qml active must stay false while popupOpen is false"
    assert int(ctrl.enumCalls()) == calls_closed_start, (
        f"polling ran while closed: before={calls_closed_start} after={int(ctrl.enumCalls())}"
    )
    assert bat.property("telemetryAvailable") is False
    assert str(bat.property("telemetryLine")) == ""

    # 2. Partial GetAll failure (BAT1 fails) must withhold incomplete total rather than publishing BAT0 alone.
    ctrl.setBat1Fail(True)
    backend.setProperty("popupOpen", True)
    wait_until(lambda: int(ctrl.enumCalls()) > calls_closed_start and not bat_svc.property("_refreshing"),
               "partial-error refresh did not finish")
    assert bat.property("telemetryAvailable") is False, "partial GetAll failure must not publish partial total"
    assert str(bat.property("wattsText")) == ""

    # 3. Clear BAT1 fault: slow reply exceeding pollIntervalMs must finish without being cancelled by timer tick.
    ctrl.setBat1Fail(False)
    ctrl.setDelayMs(320)
    bat.refreshTelemetry()
    wait_until(lambda: bool(bat.property("telemetryAvailable")) and not bat_svc.property("_refreshing"),
               "slow in-flight refresh was discarded by timer tick", secs=3.0)
    ctrl.setDelayMs(0)
    assert bat_svc.property("active") is True
    assert abs(float(bat.property("watts")) - 14.2) < 0.05, f"unexpected watts: {bat.property('watts')}"
    assert str(bat.property("wattsDirection")) == "discharging"
    assert int(bat.property("healthPercent")) == 89, f"unexpected health: {bat.property('healthPercent')}"
    assert int(bat.property("chargeCycles")) == 142, f"unexpected cycles: {bat.property('chargeCycles')}"
    assert str(bat.property("wattsText")) == "−14.2 W", f"bad wattsText: {bat.property('wattsText')!r}"
    assert str(bat.property("healthText")) == "Health 89%", f"bad healthText: {bat.property('healthText')!r}"
    assert str(bat.property("cyclesText")) == "142 cycles", f"bad cyclesText: {bat.property('cyclesText')!r}"
    assert str(bat.property("healthAndCyclesLine")) == "Health 89% · 142 cycles"
    assert str(bat.property("telemetryLine")) == "−14.2 W · Health 89% · 142 cycles"

    # 4. Open polling interval triggers subsequent EnumerateDevices refreshes automatically.
    open_calls_before = int(ctrl.enumCalls())
    wait_until(lambda: int(ctrl.enumCalls()) > open_calls_before, "open popup did not poll on timer", secs=2.0)

    # 5. Charging + singular 1 cycle formatting via refreshTelemetry().
    ctrl.setCharging()
    bat.refreshTelemetry()
    wait_until(lambda: str(bat.property("wattsDirection")) == "charging", "refreshTelemetry did not pick up charging")
    assert str(bat.property("wattsText")) == "+28.6 W", f"bad charging wattsText: {bat.property('wattsText')!r}"
    assert str(bat.property("cyclesText")) == "1 cycle", f"bad singular cyclesText: {bat.property('cyclesText')!r}"
    assert str(bat.property("telemetryLine")) == "+28.6 W · Health 89% · 1 cycle"

    # 6. Closing popup stops polling across >2x pollIntervalMs AND hides stale live wattage while
    # preserving health and cycle count for TopBar tooltip.
    backend.setProperty("popupOpen", False)
    QTest.qWait(60)
    assert bat_svc.property("active") is False
    assert str(bat.property("wattsText")) == "", f"stale watts leaked when closed: {bat.property('wattsText')!r}"
    assert str(bat.property("telemetryLine")) == "Health 89% · 1 cycle", (
        f"closed telemetryLine must keep health/cycles without stale watts: {bat.property('telemetryLine')!r}"
    )
    reclosed_calls = int(ctrl.enumCalls())
    QTest.qWait(550)
    assert int(ctrl.enumCalls()) == reclosed_calls, (
        f"polling continued after closing popup: before={reclosed_calls} after={int(ctrl.enumCalls())}"
    )
    print("BATTERY_TELEMETRY_OK")
finally:
    stop_helper(upower)
    stop_helper(sys_bus)
    shutil.rmtree(home_dir, ignore_errors=True)
"""

bat_proc = subprocess.Popen(
    [sys.executable, "-c", BATTERY_TELEMETRY_PROBE, str(UI)],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
    start_new_session=True,
    env=dict(
        os.environ,
        LC_ALL="C.UTF-8",
        LANG="C.UTF-8",
        QT_QPA_PLATFORM="offscreen",
        QT_QPA_OFFSCREEN_NO_GLX="1",
        QT_QUICK_BACKEND="software",
    ),
)
try:
    bat_out, bat_err = bat_proc.communicate(timeout=60)
    bat_rc = bat_proc.returncode
except subprocess.TimeoutExpired:
    try:
        os.killpg(bat_proc.pid, signal.SIGTERM)
        bat_out, bat_err = bat_proc.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        os.killpg(bat_proc.pid, signal.SIGKILL)
        bat_out, bat_err = bat_proc.communicate()
    bat_rc = -1
check(
    bat_rc == 0 and "BATTERY_TELEMETRY_OK" in bat_out,
    f"real Backend.qml + Battery.qml UPower telemetry probe passes "
    f"(rc={bat_rc}, stderr={bat_err.strip()[-320:]!r})",
)

print(f"Quick settings pages: {checks} checks, 0 failures")
