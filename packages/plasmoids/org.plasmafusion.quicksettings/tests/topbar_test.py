#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Quick settings' top bar (TopBar.qml) in the staged real QML on the real Backend, offscreen, in a
throw-away HOME.

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 topbar_test.py STAGE_HOME
(STAGE_HOME: the build's stage, `STAGE=... tools/build.sh quicksettings`.)

The copy-text button (Main board: before the clipboard button, its size, quick settings' copy-text
glyph and name): shown by default, a click asks for copy text from the screen (the bar's
copyTextClicked, which main.qml hands to Backend.session.copyText()), hidden with its option off and
while the bar is compact (tablet posture, the width budget's step 2), whose saving counts it.
"""

import os
from pathlib import Path
import sys
import tempfile

# The backend loads Plasma's clipboard module, whose Klipper code asks the offscreen platform for
# X11 and crashes on the missing connection (pages_test.py does the same); the services' files go
# to a throw-away HOME.
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")
HOME = tempfile.mkdtemp(prefix="pf-topbar-")
for key in ("XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
    os.environ.pop(key, None)
os.environ["HOME"] = HOME

from PySide6.QtCore import QMetaObject, QObject, QPoint, QPointF, Q_ARG, Q_RETURN_ARG, Qt, QUrl, Slot  # noqa: E402
from PySide6.QtGui import QColor, QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtQuick import QQuickItem, QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402


def fill(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text


class Context(QObject):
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


UI = Path(sys.argv[1]).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
if not (UI / "components/FusionMetrics.qml").exists():
    raise SystemExit("Build the quick settings package into the stage first: " + str(UI))

HARNESS = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 900
    height: 34
    // How often the bar asked for copy text from the screen.
    property int copyTexts: 0
    Backend {
        id: backend
        objectName: "backend"
        leader: false
    }
    FusionMetrics { id: metrics }
    TopBar {
        id: bar
        objectName: "bar"
        anchors.right: parent.right
        width: implicitWidth
        height: 34
        backend: backend
        metrics: metrics
        onCopyTextClicked: root.copyTexts++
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


def find(name):
    return next((i for i in items(root) if i.objectName() == name and i.isVisible()), None)


def button(text):
    """The visible bar button named `text`."""
    return next((i for i in items(root) if i.property("iconPath") is not None and i.property("text") == text
                 and i.isVisible()), None)


def left(item):
    return item.mapToScene(QPointF(0, 0)).x()


def centre(item):
    p = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
    return QPoint(round(p.x()), round(p.y()))


def saving(level):
    return QMetaObject.invokeMethod(bar, "budgetSaving", Qt.DirectConnection, Q_RETURN_ARG(float), Q_ARG(int, level))


app = QGuiApplication(sys.argv[:1])
context = Context()
tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
tmp.write(HARNESS % {"ui": UI.as_uri()})
tmp.close()
view = QQuickView()
view.rootContext().setContextObject(context)
view.setSource(QUrl.fromLocalFile(tmp.name))
os.unlink(tmp.name)
if view.status() == QQuickView.Error:
    raise SystemExit("top bar failed to load: " + "; ".join(e.toString() for e in view.errors()))
root = view.rootObject()
backend = root.findChild(QObject, "backend")
bar = root.findChild(QObject, "bar")
view.resize(900, 34)
view.show()
QTest.qWaitForWindowExposed(view)
QTest.qWait(400)

# ---- The copy-text button, as the Main board draws it
glyph = (UI / "components/Icons.js").read_text().split('var copyText = "', 1)[1].split('"', 1)[0]
copy_text = find("copyTextBarButton")
clipboard = button("Clipboard")
check(copy_text is not None and copy_text.property("text") == "Copy text from the screen"
      and copy_text.property("iconPath") == glyph,
      "the bar's copy-text button: shown by default, named, with quick settings' copy-text glyph")
check(clipboard is not None and copy_text.width() == clipboard.width() and copy_text.height() == clipboard.height(),
      "... the clipboard button's size (%gx%g)" % (copy_text.width(), copy_text.height()))
gap = left(clipboard) - (left(copy_text) + copy_text.width())
check(0 < gap <= 8, "... right before the clipboard button, the bar's gap apart (%g px)" % gap)

# A click asks for copy text from the screen.
QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, centre(copy_text))
QTest.qWait(60)
check(root.property("copyTexts") == 1, "a click asks for copy text from the screen")
QMetaObject.invokeMethod(copy_text, "forceActiveFocus", Qt.DirectConnection)
QTest.keyClick(view, Qt.Key_Return)
QTest.qWait(60)
check(root.property("copyTexts") == 2, "... and Return on it")

# ---- Its option, the compact bar and the width budget
with_button = saving(2)
backend.setProperty("showCopyText", False)
QTest.qWait(100)
check(find("copyTextBarButton") is None and button("Clipboard") is not None,
      "its option off: no copy-text button, the clipboard button stays")
check(abs(with_button - saving(2) - (copy_text.width() + gap)) <= 1,
      "the width budget's step 2 gives up its width and gap (%g vs %g)" % (with_button, saving(2)))
backend.setProperty("showCopyText", True)
backend.setProperty("barCompact", True)
QTest.qWait(100)
check(find("copyTextBarButton") is None and button("Clipboard") is None,
      "a compact bar (tablet posture, budget step 2): copy text leaves the bar with the clipboard")
backend.setProperty("barCompact", False)
QTest.qWait(100)
check(find("copyTextBarButton") is not None, "and comes back with it")

view.close()

# ---- VPN indicator in the status pill (stand-in backend for deterministic UI states)
PILL_HARNESS = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 600
    height: 44
    property bool dark: true
    property bool popupOpen: false
    property bool tablet: false
    property bool portrait: false
    property bool netAvailable: true
    property string netKind: "wifi"
    property int netLevel: 4
    property bool wifiDevice: true
    property string netSubtitle: "HomeWiFi"
    property bool vpnActive: false
    property string vpnName: ""
    property bool audioAvailable: true
    property bool batteryPresent: true
    readonly property real px16: metrics.px(16)
    readonly property real px18: metrics.px(18)
    readonly property color palFocus: pal.focus
    readonly property color palText: pal.text
    readonly property string pillDescription: pillBar.pill.Accessible.description
    readonly property int plainTextFormat: Text.PlainText
    function pillToolTipFormat(): int {
        for (let i = 0; i < pillBar.pill.children.length; ++i) {
            const c = pillBar.pill.children[i];
            if (c && c.mainText === "Quick settings" && c.textFormat !== undefined) {
                return c.textFormat;
            }
        }
        return -1;
    }

    FusionPalette {
        id: pal
        dark: root.dark
        tablet: root.tablet
        touch: root.tablet
    }
    FusionMetrics {
        id: metrics
        tablet: root.tablet
        area: root.portrait ? Qt.rect(0, 0, 800, 1280) : Qt.rect(0, 0, 1440, 900)
    }
    QtObject {
        id: backend
        readonly property FusionPalette pal: pal
        readonly property bool barCompact: root.tablet
        readonly property bool showClipboard: false
        readonly property bool showCopyText: false
        readonly property bool showBatteryPercent: true
        readonly property var tabletPolicy: null
        readonly property QtObject phone: QtObject {
            readonly property bool shown: false
            readonly property string deviceName: ""
            function open() {}
        }
        readonly property QtObject kbd: QtObject {
            readonly property bool shown: false
            readonly property string label: "EN"
            readonly property string longName: "English"
            readonly property int count: 1
            readonly property int index: 0
            readonly property var layouts: []
            function next() {}
            function previous() {}
            function select() {}
        }
        readonly property QtObject net: QtObject {
            readonly property bool available: root.netAvailable
            readonly property string kind: root.netKind
            readonly property int level: root.netLevel
            readonly property bool wifiDevice: root.wifiDevice
            readonly property string subtitle: root.netSubtitle
            readonly property bool vpnActive: root.vpnActive
            readonly property string vpnName: root.vpnName
        }
        readonly property QtObject audio: QtObject {
            readonly property bool available: root.audioAvailable
            readonly property real volume: 0.65
            readonly property bool muted: false
            function setVolume() {}
            function toggleMute() {}
        }
        readonly property QtObject battery: QtObject {
            readonly property bool present: root.batteryPresent
            readonly property int percent: 82
            readonly property bool charging: false
            readonly property bool pluggedIn: false
            readonly property real remainingMsec: 0
        }
        readonly property QtObject devices: QtObject {
            readonly property int count: 0
            readonly property string subtitle: ""
        }
        readonly property QtObject keepAwake: QtObject {
            readonly property bool active: false
            readonly property bool timed: false
            readonly property string subtitle: ""
            readonly property string toolTipLine: ""
        }
        readonly property QtObject notif: QtObject {
            readonly property bool available: true
            readonly property int unread: 0
        }
        readonly property QtObject dnd: QtObject {
            readonly property bool active: false
        }
    }
    TopBar {
        id: pillBar
        objectName: "pillBar"
        anchors.right: parent.right
        width: implicitWidth
        height: root.tablet ? 44 : 34
        backend: backend
        metrics: metrics
        popupOpen: root.popupOpen
        tablet: root.tablet
    }
}
"""


def evaluated(item, expression):
    qml_ctx = qmlContext(item)
    value, undefined = QQmlExpression(qml_ctx, item, expression).evaluate()
    return None if undefined else value


def find_in(parent, name):
    return next((i for i in items(parent) if i.objectName() == name and i.isVisible()), None)


def find_icon_by_path(parent, path_text):
    return next((i for i in items(parent) if i.isVisible() and i.property("path") == path_text), None)


def color_eq(actual, expected):
    return QColor(actual).rgba() == QColor(expected).rgba()


icons_src = (UI / "components/Icons.js").read_text()
expected_shield = "M12 3l7 3v5.5c0 4.5-3 8-7 9.5-4-1.5-7-5-7-9.5V6z"
check('var shield = "' + expected_shield + '";' in icons_src,
      "Icons.js defines the shield path matching art_symbolic.py")
gear_glyph = icons_src.split('var settingsSmall = "', 1)[1].split('"', 1)[0]

pill_tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
pill_tmp.write(PILL_HARNESS % {"ui": UI.as_uri()})
pill_tmp.close()
pill_view = QQuickView()
pill_view.rootContext().setContextObject(context)
pill_view.setSource(QUrl.fromLocalFile(pill_tmp.name))
os.unlink(pill_tmp.name)
if pill_view.status() == QQuickView.Error:
    raise SystemExit("pill harness failed to load: " + "; ".join(e.toString() for e in pill_view.errors()))
pill_root = pill_view.rootObject()
pill_view.resize(600, 44)
pill_view.show()
QTest.qWaitForWindowExposed(pill_view)
QTest.qWait(100)

check(find_in(pill_root, "vpn-indicator") is None,
      "VPN shield is hidden while vpnActive is false")
desc_off = str(pill_root.property("pillDescription") or "")
check("VPN:" not in desc_off, "pill tooltip/description omits VPN while inactive")

pill_root.setProperty("vpnActive", True)
pill_root.setProperty("vpnName", "Office VPN")
QTest.qWait(80)
vpn_icon = find_in(pill_root, "vpn-indicator")
net_glyph = next((i for i in items(pill_root) if i.isVisible() and i.property("kind") == "wifi"), None)
vol_glyph = next((i for i in items(pill_root) if i.isVisible() and i.property("volume") is not None), None)
check(vpn_icon is not None and vpn_icon.property("path") == expected_shield,
      "VPN shield appears with Icons.shield when vpnActive is true")
check(net_glyph is not None and vol_glyph is not None
      and left(net_glyph) < left(vpn_icon) < left(vol_glyph),
      "VPN shield sits right after NetworkGlyph and before VolumeGlyph")
check(abs(float(vpn_icon.property("size")) - float(pill_root.property("px16"))) < 0.5,
      "VPN shield uses 16 px desktop size")
check(color_eq(vpn_icon.property("color"), pill_root.property("palFocus")),
      "VPN shield uses accent pal.focus while pill rests in dark mode")
check(evaluated(vpn_icon, "Accessible.role === Accessible.StaticText") is True
      and evaluated(vpn_icon, "Accessible.name") == "VPN connected: Office VPN",
      "VPN shield exposes StaticText role and named accessible status")
desc_named = str(pill_root.property("pillDescription") or "")
check("VPN: Office VPN" in desc_named, "pill tooltip/description includes named VPN line")

# Open popup switches shield color from pal.focus to pal.text (dark and light).
pill_root.setProperty("popupOpen", True)
QTest.qWait(60)
check(color_eq(vpn_icon.property("color"), pill_root.property("palText")),
      "VPN shield switches to pal.text while popup is open (dark)")
pill_root.setProperty("dark", False)
QTest.qWait(60)
check(color_eq(vpn_icon.property("color"), pill_root.property("palText")),
      "VPN shield uses pal.text while popup is open (light)")
pill_root.setProperty("popupOpen", False)
QTest.qWait(60)
check(color_eq(vpn_icon.property("color"), pill_root.property("palFocus")),
      "VPN shield uses pal.focus while resting in light mode")

# Unnamed VPN falls back to generic status and tooltip text.
pill_root.setProperty("vpnName", "")
QTest.qWait(60)
check(evaluated(vpn_icon, "Accessible.name") == "VPN connected",
      "unnamed VPN shield uses generic accessible status")
desc_unnamed = str(pill_root.property("pillDescription") or "")
check("VPN: Connected" in desc_unnamed, "unnamed VPN tooltip/description says VPN: Connected")

# Markup-like VPN names stay literal plain text in both tooltip rendering and Accessible.description.
tip_fmt = QMetaObject.invokeMethod(pill_root, "pillToolTipFormat", Qt.DirectConnection, Q_RETURN_ARG(int))
check(tip_fmt == int(pill_root.property("plainTextFormat")),
      "pillToolTip renders subText as Text.PlainText (%d vs %d)" % (tip_fmt, int(pill_root.property("plainTextFormat"))))
pill_root.setProperty("vpnName", "<b>Work</b>")
QTest.qWait(60)
check("VPN: <b>Work</b>" in str(pill_root.property("pillDescription") or ""),
      "markup-like VPN name stays unescaped in Accessible.description")
pill_root.setProperty("vpnName", "")

# Tablet posture (including portrait) uses 18 px and keeps the shield visible.
pill_root.setProperty("tablet", True)
pill_root.setProperty("portrait", True)
QTest.qWait(80)
vpn_tablet = find_in(pill_root, "vpn-indicator")
check(vpn_tablet is not None
      and abs(float(vpn_tablet.property("size")) - float(pill_root.property("px18"))) < 0.5,
      "tablet portrait posture keeps VPN shield visible at 18 px")
pill_root.setProperty("tablet", False)
pill_root.setProperty("portrait", False)
QTest.qWait(60)

# Defensive net.available guard hides shield when network service is unavailable.
pill_root.setProperty("netAvailable", False)
QTest.qWait(60)
check(find_in(pill_root, "vpn-indicator") is None,
      "VPN shield hides when net.available is false")
pill_root.setProperty("netAvailable", True)

# Fallback gear stays hidden when only a VPN is active (no base network, audio, battery).
pill_root.setProperty("netKind", "none")
pill_root.setProperty("wifiDevice", False)
pill_root.setProperty("audioAvailable", False)
pill_root.setProperty("batteryPresent", False)
pill_root.setProperty("vpnActive", True)
pill_root.setProperty("vpnName", "Solo WG")
QTest.qWait(60)
check(find_in(pill_root, "vpn-indicator") is not None
      and find_icon_by_path(pill_root, gear_glyph) is None,
      "fallback gear stays hidden when only VPN is active")
pill_root.setProperty("vpnActive", False)
QTest.qWait(60)
check(find_in(pill_root, "vpn-indicator") is None
      and find_icon_by_path(pill_root, gear_glyph) is not None,
      "fallback gear appears once VPN deactivates and no other service is visible")

pill_view.close()
print(f"Quick settings top bar: {checks} checks, 0 failures")
