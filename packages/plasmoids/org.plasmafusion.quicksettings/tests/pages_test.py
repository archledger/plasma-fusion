#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Drive quick settings' drill-down pages in the staged real QML, with a stand-in backend.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 pages_test.py STAGE_HOME
(STAGE_HOME: the build's stage, `STAGE=... tools/build.sh quicksettings`; the pages need the shared
blocks the build copies into contents/ui/components.)
"""

import gc
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

# The backend loads Plasma's clipboard module, whose Klipper code asks the offscreen platform for
# X11 and crashes on the missing connection (clipboard_sheet_test.py does the same).
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")
from PySide6.QtCore import (
    Q_ARG, QMetaObject, QObject, QPoint, QPointF, Qt, QUrl, Slot,
)  # noqa: E402
from PySide6.QtGui import QFont, QGuiApplication  # noqa: E402
from PySide6.QtQuick import QQuickItem, QQuickView  # noqa: E402
from PySide6.QtQml import QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
import shiboken6  # noqa: E402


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
                ListElement { Name: "Work WireGuard"; ConnectionPath: "/c/vpn1"; DevicePath: "/d/wg0"; SpecificPath: "/"; ConnectionState: 4; ConnectionIcon: "network-vpn" }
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


def load(text):
    tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
    tmp.write(text % {"ui": UI.as_uri()})
    tmp.close()
    view = QQuickView()
    view.rootContext().setContextObject(context)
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
# Pin the text scale to its minimum (FusionMetrics.ts clamps to 0.85): the touch floors are raw
# 44 px, so the sweeps must hold at the strictest scale, not the container's default.
app.setFont(QFont(app.font().family(), 8))
context = Context()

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
for page_mode in ("vpn", "accessibility"):
    QMetaObject.invokeMethod(root, "resetState")
    QMetaObject.invokeMethod(root, "sendRequest", Q_ARG(str, f"{page_mode}:{nonce}:eDP-1"))
    nonce += 1
    QTest.qWait(20)
    check(
        root.property("popupOpen") is True and root.property("requestedPage") == page_mode,
        f"openRequest {page_mode} opens the popup on {page_mode}",
    )
view.close()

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
    def i18nc(self, c, t): return t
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
    b"import QtQuick\\nQtObject {{ property int count: 0; property bool grayscaleSupported: true; "
    b"property bool grayscaleActive: false; property bool highContrastActive: false; "
    b"property bool reduceMotionActive: false; property bool largeTextActive: false; "
    b"property bool busy: false; property bool anyActive: false; "
    b"function toggleGrayscale() {{ count += 1; }} }}",
    QUrl(),
)
osk_stub = QQmlComponent(engine)
osk_stub.setData(
    b"import QtQuick\\nQtObject {{ property int count: 0; property bool oskCanToggle: true; "
    b"property bool oskVisible: false; property bool oskPendingActivate: false; "
    b"function toggleOsk() {{ count += 1; }} }}",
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
assert dnd_p == 1 and ka_p == 1 and a11y_p == 1 and osk_p == 1, f"expected pendingToggles==1 while loading, got dnd={{dnd_p}} ka={{ka_p}} a11y={{a11y_p}} osk={{osk_p}}"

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
assert a11y_loader.property("item").property("count") == 1, "queued Grayscale toggle must run once on load"
assert tablet_loader.property("item").property("count") == 1, "queued OSK toggle must run once on load"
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
assert a11y_loader.property("item").property("count") == 2, "ready Grayscale toggle runs immediately"
assert tablet_loader.property("item").property("count") == 2, "ready OSK toggle runs immediately"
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

print(f"Quick settings pages: {checks} checks, 0 failures")
