#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Quick Settings default 356 px fit (long/German strings) and configurable popupWidth (#331).

QT_QPA_PLATFORM=offscreen dbus-run-session -- python3 popup_width_test.py STAGE_HOME
(STAGE_HOME: the build's stage, `STAGE=... tools/build.sh quicksettings`.)
"""

import gc
import math
import os
from pathlib import Path
import re
import sys
import tempfile
import xml.etree.ElementTree as ET

os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import QObject, QUrl, Slot  # noqa: E402
from PySide6.QtGui import QFont, QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtQuick import QQuickItem, QQuickView  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
import shiboken6  # noqa: E402

UI = Path(sys.argv[1]).resolve() / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
if not (UI / "components/FusionMetrics.qml").exists():
    raise SystemExit("Build the quick settings package into the stage first: " + str(UI))

# Shipped German strings from po/de/plasma_applet_org.plasmafusion.quicksettings.po.
GERMAN = {
    "Disconnect": "Trennen",
    "Connected": "Verbunden",
    "Start hotspot": "Hotspot starten",
    "Stop hotspot": "Hotspot beenden",
    "Hidden network…": "Verborgenes Netzwerk …",
    "Network settings": "Netzwerkeinstellungen",
    "Airplane mode": "Flugmodus",
    "Turns off Wi‑Fi and Bluetooth": "Schaltet WLAN und Bluetooth aus",
    "Show password": "Passwort anzeigen",
    "Hide password": "Passwort ausblenden",
    "Change name and password…": "Name und Passwort ändern …",
    "Pair a new device…": "Neues Gerät koppeln …",
    "Bluetooth settings": "Bluetooth-Einstellungen",
    "Removable storage settings": "Einstellungen für Wechselmedien",
    "Sound settings": "Audioeinstellungen",
    "Power settings": "Energieeinstellungen",
    "Reset to defaults": "Standard wiederherstellen",
    "Done": "Fertig",
    "Password: %1": "Passwort: %1",
    "%1%": "%1 %",
    "Network settings…": "Netzwerkeinstellungen …",
    "VPN connections": "VPN-Verbindungen",
    "Tailscale exit node": "Tailscale-Ausgangsknoten",
    "None (direct)": "Keiner (direkt)",
    "Accessibility": "Barrierefreiheit",
    "Bedside grayscale": "Graustufenmodus am Abend",
    "Desaturate the screen to monochrome": "Bildschirmfarben vollständig entsättigen",
    "High contrast": "Hoher Kontrast",
    "Stronger borders and surface contrast": "Stärkere Rahmen und Oberflächenkontraste",
    "Reduce motion": "Bewegungen reduzieren",
    "Disable window and panel animations": "Fenster- und Leistenanimationen deaktivieren",
    "Large text": "Große Schrift",
    "Increase interface font size by 3 pt": "Schriftgröße der Oberfläche um 3 pt vergrößern",
    "Accessibility…": "Barrierefreiheit …",
    "Fonts…": "Schriftarten …",
    "On-screen keyboard": "Bildschirmtastatur",
    "+%1 W": "+%1 W",
    "−%1 W": "−%1 W",
    "Health %1%": "Zustand %1 %",
    "%1 cycle": "%1 Ladezyklus",
    "%1 cycles": "%1 Ladezyklen",
}


class LocalizedContext(QObject):
    def __init__(self, table):
        super().__init__()
        self._table = table

    @Slot(str, result=str)
    def i18n(self, text):
        return self._table.get(text, text)

    @Slot(str, str, result=str)
    @Slot(str, str, "QVariant", result=str)
    @Slot(str, str, "QVariant", "QVariant", result=str)
    def i18nc(self, context, text, arg1=None, arg2=None):
        out = self._table.get(text, text)
        if arg1 is not None:
            out = out.replace("%1", str(arg1))
        if arg2 is not None:
            out = out.replace("%2", str(arg2))
        return out

    @Slot(str, str, str, int, result=str)
    def i18ncp(self, context, singular, plural, count):
        key = singular if count == 1 else plural
        return self._table.get(key, key).replace("%1", str(count))


FIT_PAGES = """
import QtQuick
import "%(ui)s"
import "%(ui)s/components"

Item {
    id: root
    width: 3000
    height: 1200
    property real pageWidth: metrics.windowSize(metrics.px(356)) - 32
    property bool wifiDevice: true
    property bool hotspotOn: false
    property bool editing: true
    property bool nmVpnActive: true
    property string tsExitId: "ts1"
    property string vpnActionLog: ""
    function logVpn(entry: string) { vpnActionLog += (vpnActionLog ? ";" : "") + entry; }
    FusionPalette { id: pal; touch: false }
    FusionMetrics { id: metrics }
    readonly property real textScale: metrics.ts
    QtObject {
        id: backend
        property bool popupOpen: true
        property string page: "main"
        property bool barCompact: false
        property bool showClipboard: true
        property var tileOrder: ["bluetooth", "wifi"]
        property var hiddenTiles: []
        property var addedTiles: ["accessibility", "osk"]
        property var tabletPolicy: null
        property bool tabletAvailable: false
        property bool penPresent: false
        property string audioPage: "output"
        signal closeRequested()
        signal tileLayoutRequested(var order, var hidden, var added)
        function openSettings(kcm, args) {}
        property QtObject session: QtObject {
            readonly property bool canLock: true
            function screenshot() {}
            function copyText() {}
            function openSystemSettings() {}
            function lock() {}
            function leave() {}
        }
        property QtObject battery: QtObject {
            readonly property bool present: true
            readonly property int percent: 100
            readonly property bool charging: false
            readonly property bool full: true
            readonly property bool pluggedIn: true
            readonly property int remainingMsec: 0
            readonly property string wattsText: "−14,2 W"
            readonly property string healthAndCyclesLine: "Zustand 94 %% · 142 Ladezyklen"
            readonly property string telemetryLine: "−14,2 W · Zustand 94 %% · 142 Ladezyklen"
            function openSettings() {}
        }
        property QtObject audio: QtObject {
            readonly property bool available: true
            readonly property bool muted: false
            readonly property real volume: 0.6
            readonly property real maximum: 1.0
            readonly property real normal: 1.0
            readonly property string deviceName: "Speakers"
            readonly property bool inputAvailable: false
            readonly property bool inputMuted: false
            readonly property real inputVolume: 0.5
            function toggleMute() {}
            function setVolume(v) {}
            function toggleInputMute() {}
            function setInputVolume(v) {}
        }
        property QtObject display: QtObject {
            readonly property bool brightnessAvailable: true
            readonly property real brightness: 0.7
            readonly property bool more: true
            readonly property bool keyboardAvailable: false
            readonly property int keyboardMax: 3
            readonly property int keyboardValue: 0
            function setBrightness(v) {}
            function setKeyboardBrightness(v) {}
        }
        property QtObject net: QtObject {
            readonly property bool available: true
            readonly property bool wifiDevice: root.wifiDevice
            readonly property bool wifiEnabled: true
            readonly property bool wifiHwEnabled: true
            readonly property bool checked: true
            readonly property string subtitle: "FRITZ!Box 7590 AX"
            readonly property bool airplaneAvailable: true
            readonly property bool airplane: false
            readonly property bool captivePortal: false
            readonly property bool portalBusy: false
            readonly property bool portalRechecking: false
            readonly property bool portalLaunched: false
            readonly property string portalError: ""
            readonly property string connectionError: ""
            readonly property int vpnCount: 1
            readonly property bool vpnActive: root.nmVpnActive
            readonly property string vpnName: "Firmennetzwerk WireGuard SehrLangerProfilname"
            readonly property var vpnModel: ListModel {
                ListElement {
                    Name: "Firmennetzwerk WireGuard SehrLangerProfilname"
                    ConnectionPath: "/c/vpn1"
                    DevicePath: "/d/wg0"
                    SpecificPath: "/"
                    ConnectionState: 2
                    ConnectionIcon: "network-vpn"
                }
            }
            readonly property bool hotspotActive: root.hotspotOn
            readonly property bool hotspotReady: true
            readonly property bool hotspotStarting: false
            readonly property string hotspotName: "Hotspot"
            readonly property string hotspotSubtitle: "Aus"
            readonly property string hotspotError: ""
            readonly property string hotspotHint: "Das WLAN-Gerät ist mit einem Netzwerk verbunden. Zum Teilen der Verbindung trennen oder ein Kabel verwenden."
            readonly property var activeModel: ListModel {
                ListElement {
                    ItemUniqueName: "FRITZ!Box 7590 AX SehrLangerHeimnetzwerkName"
                    Ssid: "FRITZ!Box 7590 AX SehrLangerHeimnetzwerkName"
                    Signal: 88
                    SecurityType: 6
                    ConnectionState: 2
                    ConnectionPath: "/c/1"
                    DevicePath: "/d/1"
                    RxBytes: 120000
                    TxBytes: 45000
                }
            }
            readonly property var otherModel: ListModel {
                ListElement {
                    ItemUniqueName: "NachbarWLAN_SuperLangerName_5GHz_Gastzugang"
                    Ssid: "NachbarWLAN_SuperLangerName_5GHz_Gastzugang"
                    Signal: 64
                    SecurityType: 6
                    ConnectionState: 0
                    ConnectionPath: ""
                    DevicePath: "/d/1"
                    SpecificPath: "/s/2"
                    Uuid: ""
                }
            }
            function toggle() {}
            function setWifiEnabled(on) {}
            function setStatistics(d, on) {}
            function deactivate(c, d) {}
            function activate(c, d, s) {}
            function addAndActivate(d, s, p, ssid, sec) { return true; }
            function setAirplaneMode(on) {}
            function toggleHotspot() {}
            function configureHotspot(n, p) { return true; }
            function hotspotPassword() { return "SuperGeheimesLangPasswort1234567890!"; }
            function openSettings() {}
            function openCaptivePortal() {}
            function recheckCaptivePortal() {}
            function disconnectActiveVpn(): bool {
                if (root.nmVpnActive) {
                    root.logVpn("nm.disconnect");
                    return true;
                }
                return false;
            }
            function quickToggleVpn(): bool {
                root.logVpn("nm.quickToggle");
                return true;
            }
        }
        property QtObject bt: QtObject {
            readonly property bool available: true
            readonly property bool enabled: true
            readonly property bool checked: true
            readonly property string subtitle: "An"
            readonly property var devicesModel: ListModel {
                ListElement {
                    DeviceFullName: "Sony WH-1000XM5 Kopfhörer Sehr Langer Name"
                    Name: "Sony WH-1000XM5"
                    Icon: "audio-headphones"
                    Device: "d1"
                    Ubi: "/u/1"
                    Connected: true
                    Connecting: false
                    Disconnecting: false
                }
            }
            function toggle() {}
            function toggleDevice(d, u, c) {}
            function setEnabled(on) {}
            function pairNew() {}
            function openSettings() {}
        }
        property QtObject btAudio: QtObject {
            readonly property int revision: 0
            function infoForDevice(ubi: string, addr: string): var {
                return ({
                    hasCard: true,
                    address: "BC:A2:40:6E:1B:04",
                    activeProfileName: "a2dp-sink-ldac",
                    codecLabel: "LDAC",
                    profileKind: "a2dp",
                    isA2dp: true,
                    isHfp: false,
                    bestA2dpIndex: 1,
                    canLockA2dp: true,
                    locked: true
                });
            }
            function toggleA2dpLock(ubi, addr) {}
        }
        property QtObject tailscale: QtObject {
            readonly property bool available: true
            readonly property bool busy: false
            readonly property string activeExitNodeId: root.tsExitId
            readonly property string activeExitNodeName: "frankfurt-exit-node-super-long-name"
            readonly property bool needsOperator: true
            readonly property string errorText: ""
            readonly property var exitNodes: [
                {
                    id: "ts1",
                    name: "frankfurt-exit-node-super-long-name",
                    target: "100.64.0.1",
                    online: true,
                    active: true,
                    location: "Frankfurt am Main, Germany",
                },
                {
                    id: "ts2",
                    name: "zurich-office-gateway",
                    target: "100.64.0.2",
                    online: false,
                    active: false,
                    location: "Zurich, Switzerland",
                }
            ]
            function refresh() {}
            function selectExitNode(t) { root.logVpn("ts.exit:" + t); }
        }
        property QtObject accessibility: QtObject {
            readonly property bool available: true
            readonly property bool ready: true
            readonly property bool grayscaleSupported: true
            readonly property bool grayscaleActive: true
            readonly property bool highContrastActive: false
            readonly property bool reduceMotionActive: false
            readonly property bool largeTextActive: false
            readonly property bool busy: false
            readonly property bool anyActive: true
            readonly property string subtitle: "Graustufen"
            function toggleGrayscale() {}
            function setGrayscale(on) {}
            function setHighContrast(on) {}
            function setReduceMotion(on) {}
            function setLargeText(on) {}
        }
        property QtObject osk: QtObject {
            readonly property bool available: true
            readonly property bool visible: false
            readonly property string subtitle: "Aus"
            function toggle() {}
        }
        property QtObject night: QtObject {
            readonly property bool available: true
            readonly property bool enabled: false
            readonly property bool checked: false
            readonly property string subtitle: "Aus"
            function toggle() {}
        }
        property QtObject dnd: QtObject {
            readonly property bool available: true
            readonly property bool active: false
            readonly property string subtitle: "Aus"
            readonly property string description: ""
            function toggle() {}
            function choices(d) { return []; }
            function choose(id) {}
        }
        property QtObject profile: QtObject {
            readonly property bool available: true
            readonly property bool checked: false
            readonly property string subtitle: "Ausgewogen"
            readonly property string toggleTarget: "performance"
            readonly property string note: ""
            function profileName(p) { return p; }
            function toggle() {}
        }
        property QtObject darkStyle: QtObject {
            readonly property bool checked: false
            readonly property string subtitle: "Hell"
            function toggle() {}
        }
        property QtObject keepAwake: QtObject {
            readonly property bool available: true
            readonly property bool active: false
            readonly property string subtitle: "Aus"
            function toggle() {}
        }
        property QtObject devices: QtObject {
            readonly property int count: 0
            readonly property bool anyMounted: false
            readonly property string subtitle: ""
        }
        property QtObject charge: QtObject {
            readonly property bool present: false
            readonly property bool limited: false
            readonly property bool fullOnce: false
            readonly property bool busy: false
            readonly property bool managed: false
            readonly property string subtitle: ""
            function toggle() {}
            function setLimit(v) {}
            function fullChargeOnce() {}
            function openSettings() {}
        }
        property QtObject phone: QtObject {
            readonly property bool shown: false
            readonly property string deviceName: ""
            function open() {}
        }
        property QtObject clipboard: QtObject {
            readonly property bool available: true
            readonly property var service: null
            function legacyPopup() {}
        }
        property QtObject media: QtObject {
            readonly property bool available: true
            readonly property bool playing: true
            readonly property bool canRaise: true
            readonly property bool canPrevious: true
            readonly property bool canPlayPause: true
            readonly property bool canNext: true
            readonly property bool canSeek: false
            readonly property double length: 0
            readonly property double position: 0
            readonly property int currentIndex: 0
            readonly property string title: "Sehr langer Musiktitel mit vielen Zeichen der gekürzt werden muss"
            readonly property string subtitle: "Sehr langer Künstlername und Albumname der auch gekürzt werden muss"
            readonly property string artUrl: ""
            readonly property string iconName: "emblem-music-symbolic"
            readonly property int playerCount: 1
            function raise() {}
            function previous() {}
            function playPause() {}
            function next() {}
            function seek(p) {}
            function updatePosition() {}
        }
    }
    WifiPage {
        objectName: "fitWifi"
        x: 0
        width: root.pageWidth
        height: 900
        backend: backend
        pal: pal
        metrics: metrics
    }
    BluetoothPage {
        objectName: "fitBluetooth"
        x: 600
        width: root.pageWidth
        height: 900
        backend: backend
        pal: pal
        metrics: metrics
    }
    QuickSettingsMain {
        objectName: "fitMain"
        x: 1200
        width: root.pageWidth
        backend: backend
        pal: pal
        metrics: metrics
        editing: root.editing
    }
    VpnPage {
        objectName: "fitVpn"
        x: 1800
        width: root.pageWidth
        pageWidth: root.pageWidth
        backend: backend
        pal: pal
        metrics: metrics
    }
    AccessibilityPage {
        objectName: "fitA11y"
        x: 2400
        width: root.pageWidth
        pageWidth: root.pageWidth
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


def evaluated(item, expression):
    context = qmlContext(item)
    value, undefined = QQmlExpression(context, item, expression).evaluate()
    return None if undefined else value


def classes(item):
    names, mo = [], item.metaObject()
    while mo is not None:
        names.append(mo.className())
        nxt = mo.superClass()
        shiboken6.invalidate(mo)
        mo = nxt
    return names


def is_decorative_overhang(item):
    """True for intentional 2-3 px drop shadows, hidden focus rings, and edit-mode remove-badge
    hitboxes (Tile.qml centers its 28 px touch target over a 22 px badge flush with the tile)."""
    cur = item
    while cur is not None:
        name = cur.objectName()
        if name.startswith("remove-"):
            return True
        cls = classes(cur)[0]
        if cls in ("ShadowPass", "FocusRing") or cls.startswith("FocusRing_"):
            return True
        cur = cur.parentItem()
    return False


def no_overflow(page, what):
    overflows = []
    for item in items(page):
        if not item.isVisible() or item.opacity() <= 0 or item is page or is_decorative_overhang(item):
            continue
        right = item.mapToItem(page, item.width(), 0).x()
        if right > page.width() + 0.5:
            overflows.append((item.objectName() or str(item.property("text") or "")[:30],
                              round(right - page.width(), 1)))
    check(not overflows, "%s fits within %.0f px (overflows: %r)" % (what, page.width(), overflows[:6]))


def button_fits(page, label, what):
    btn = next((i for i in items(page) if i.isVisible() and i.property("text") == label
                and "TextButton" in classes(i)[0]), None)
    if btn is None:
        check(False, "%s: button %r not found" % (what, label))
        return None
    left = btn.mapToItem(page, 0, 0).x()
    right = btn.mapToItem(page, btn.width(), 0).x()
    check(left >= -0.5 and right <= page.width() + 0.5 and btn.width() + 0.5 >= btn.implicitWidth(),
          "%s: %r fits unclipped inside %.0f px (x=%.1f..%.1f, w=%.1f, iw=%.1f)"
          % (what, label, page.width(), left, right, btn.width(), btn.implicitWidth()))
    return btn


app = QGuiApplication(sys.argv[:1])
# Plasma Fusion's default text scale (9.75 pt -> ts = 1.0 -> 356 px outer / 324 px inner column).
default_font = QFont("Sans Serif")
default_font.setPointSizeF(9.75)
app.setFont(default_font)

de_ctx = LocalizedContext(GERMAN)
tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
tmp.write(FIT_PAGES % {"ui": UI.as_uri()})
tmp.close()
view = QQuickView()
view.rootContext().setContextObject(de_ctx)
view.setSource(QUrl.fromLocalFile(tmp.name))
os.unlink(tmp.name)
if view.status() == QQuickView.Error:
    raise SystemExit("fit pages failed to load: " + "; ".join(e.toString() for e in view.errors()))
root = view.rootObject()
view.resize(round(root.width()), round(root.height()))
view.show()
QTest.qWait(150)

check(abs(root.property("textScale") - 1.0) < 0.01 and abs(root.property("pageWidth") - 324.0) < 1.0,
      "suite runs at default text scale (ts=%.2f, pageWidth=%.1f)"
      % (root.property("textScale"), root.property("pageWidth")))

fit_wifi = find(root, "fitWifi")
fit_bt = find(root, "fitBluetooth")
fit_main = find(root, "fitMain")
fit_vpn = find(root, "fitVpn")
fit_a11y = find(root, "fitA11y")

# 1. Default 356 px (324 px inner column) with shipped German strings and long names.
no_overflow(fit_wifi, "German Wi-Fi page at default 356 px width")
button_fits(fit_wifi, "Trennen", "Wi-Fi active card")
button_fits(fit_wifi, "Hotspot starten", "Wi-Fi hotspot row")
wifi_hidden = button_fits(fit_wifi, "Verborgenes Netzwerk …", "Wi-Fi footer")
wifi_settings = button_fits(fit_wifi, "Netzwerkeinstellungen", "Wi-Fi footer")
if wifi_hidden and wifi_settings:
    check(wifi_settings.mapToItem(fit_wifi, 0, 0).y() > wifi_hidden.mapToItem(fit_wifi, 0, wifi_hidden.height()).y() - 1,
          "Wi-Fi German footer stacks cleanly onto two rows at 324 px")
    check(abs(wifi_settings.mapToItem(fit_wifi, wifi_settings.width(), 0).x() - fit_wifi.width()) <= 1.5,
          "Wi-Fi stacked Network settings stays flush right at 324 px")

root.setProperty("hotspotOn", True)
QTest.qWait(100)
show_pw = button_fits(fit_wifi, "Passwort anzeigen", "Wi-Fi hotspot password row")
if show_pw:
    show_pw.clicked.emit()
    QTest.qWait(80)
no_overflow(fit_wifi, "German Wi-Fi page with active hotspot and revealed password at 324 px")
button_fits(fit_wifi, "Hotspot beenden", "Wi-Fi hotspot active row")
button_fits(fit_wifi, "Passwort ausblenden", "Wi-Fi hotspot password revealed")
root.setProperty("hotspotOn", False)
QTest.qWait(80)

no_overflow(fit_bt, "German Bluetooth page at default 356 px width")
bt_pair = button_fits(fit_bt, "Neues Gerät koppeln …", "Bluetooth footer")
bt_settings = button_fits(fit_bt, "Bluetooth-Einstellungen", "Bluetooth footer")
if bt_pair and bt_settings:
    check(bt_settings.mapToItem(fit_bt, 0, 0).y() > bt_pair.mapToItem(fit_bt, 0, bt_pair.height()).y() - 1,
          "Bluetooth German footer stacks cleanly onto two rows at 324 px")
    check(abs(bt_settings.mapToItem(fit_bt, bt_settings.width(), 0).x() - fit_bt.width()) <= 1.5,
          "Bluetooth stacked settings button stays flush right at 324 px")

no_overflow(fit_main, "QuickSettingsMain (100% battery + German edit mode) at default 356 px width")
button_fits(fit_main, "Standard wiederherstellen", "QuickSettingsMain edit footer")
button_fits(fit_main, "Fertig", "QuickSettingsMain edit footer")
power_btn = next((i for i in items(fit_main) if i.isVisible() and i.property("text") == "Shut down, restart or log out…"), None)
check(power_btn is not None and power_btn.mapToItem(fit_main, power_btn.width(), 0).x() <= fit_main.width() + 0.5,
      "QuickSettingsMain header Power button stays inside 324 px with 100% battery")
check(find(fit_main, "battery-chip-watts") is None,
      "inline battery wattage stays hidden in header chip at default 356 px width")
telemetry_caption = find(fit_main, "battery-telemetry-line")
check(telemetry_caption is not None
      and telemetry_caption.property("text") == "−14,2 W · Zustand 94 % · 142 Ladezyklen",
      "battery telemetry caption shows full German wattage, health and cycles at default 356 px width")
battery_tip = next((i for i in items(fit_main) if i.objectName() == "battery-chip-tooltip"), None)
check(battery_tip is not None
      and "−14,2 W · Zustand 94 % · 142 Ladezyklen" in str(battery_tip.property("subText")),
      "battery chip tooltip includes live wattage, health and cycle telemetry")

no_overflow(fit_vpn, "German VPN & Tailscale page at default 356 px width")
vpn_settings = button_fits(fit_vpn, "Netzwerkeinstellungen …", "VPN footer")
if vpn_settings:
    check(abs(vpn_settings.mapToItem(fit_vpn, vpn_settings.width(), 0).x() - fit_vpn.width()) <= 1.5,
          "VPN footer Network settings stays flush right at 324 px")

no_overflow(fit_a11y, "German Accessibility page at default 356 px width")
a11y_settings = button_fits(fit_a11y, "Barrierefreiheit …", "Accessibility footer")
a11y_fonts = button_fits(fit_a11y, "Schriftarten …", "Accessibility footer")

# 2. Widening the pop-up (e.g. popupWidth = 480 -> 448 px inner column) unstacks both footers.
root.setProperty("pageWidth", 448)
QTest.qWait(120)
no_overflow(fit_wifi, "German Wi-Fi page widened to 448 px")
no_overflow(fit_bt, "German Bluetooth page widened to 448 px")
no_overflow(fit_main, "QuickSettingsMain widened to 448 px")
inline_watts = find(fit_main, "battery-chip-watts")
check(inline_watts is not None and inline_watts.property("text") == "−14,2 W",
      "widening QuickSettingsMain to 448 px shows inline wattage inside batteryChip")
check(telemetry_caption is not None
      and telemetry_caption.property("text") == "Zustand 94 % · 142 Ladezyklen",
      "widening QuickSettingsMain avoids duplicating wattage in battery telemetry caption")
no_overflow(fit_vpn, "German VPN & Tailscale page widened to 448 px")
no_overflow(fit_a11y, "German Accessibility page widened to 448 px")
if wifi_hidden and wifi_settings:
    check(abs(wifi_hidden.mapToItem(fit_wifi, 0, 0).y() - wifi_settings.mapToItem(fit_wifi, 0, 0).y()) <= 2.0
          and wifi_hidden.mapToItem(fit_wifi, wifi_hidden.width(), 0).x() < wifi_settings.mapToItem(fit_wifi, 0, 0).x(),
          "widening the Wi-Fi page puts both German footer buttons back on one row")
if bt_pair and bt_settings:
    check(abs(bt_pair.mapToItem(fit_bt, 0, 0).y() - bt_settings.mapToItem(fit_bt, 0, 0).y()) <= 2.0
          and bt_pair.mapToItem(fit_bt, bt_pair.width(), 0).x() < bt_settings.mapToItem(fit_bt, 0, 0).x(),
          "widening the Bluetooth page puts both German footer buttons back on one row")

# 3. Without a Wi-Fi radio, Hidden network… hides and Network settings stays flush right.
root.setProperty("pageWidth", 324)
root.setProperty("wifiDevice", False)
QTest.qWait(80)
no_overflow(fit_wifi, "Wi-Fi page without Wi-Fi radio at 324 px")
if wifi_settings:
    check(abs(wifi_settings.mapToItem(fit_wifi, wifi_settings.width(), 0).x() - fit_wifi.width()) <= 1.5,
          "Network settings stays flush right without a Wi-Fi radio")

# 4. Extra-long edit-mode reset label wraps cleanly inside 324 px instead of overflowing.
edit_reset = find(fit_main, "editReset")
edit_done = find(fit_main, "editDone")
if edit_reset and edit_done:
    edit_reset.setProperty("text", "Alle Kacheln auf Standardwerte zurücksetzen")
    QTest.qWait(80)
    no_overflow(fit_main, "QuickSettingsMain edit mode wraps an extra-long Reset button at 324 px")
    check(edit_done.mapToItem(fit_main, 0, 0).y() > edit_reset.mapToItem(fit_main, 0, edit_reset.height()).y() - 1,
          "extra-long edit-mode Reset button stacks above Done at 324 px")

# 4b. Unstacked 3-column footers (left, spacer, right) need 2 * columnSpacing (16 px):
# a width between +1 gap and +2 gaps must stack instead of compressing or overflowing.
root.setProperty("wifiDevice", True)
if wifi_hidden and wifi_settings:
    root.setProperty("pageWidth", math.ceil(wifi_hidden.implicitWidth() + wifi_settings.implicitWidth() + 8))
    QTest.qWait(80)
    check(wifi_settings.mapToItem(fit_wifi, 0, 0).y() > wifi_hidden.mapToItem(fit_wifi, 0, wifi_hidden.height()).y() - 1,
          "Wi-Fi footer stacks when width is between 1 and 2 column gaps")
if bt_pair and bt_settings:
    root.setProperty("pageWidth", math.ceil(bt_pair.implicitWidth() + bt_settings.implicitWidth() + 8))
    QTest.qWait(80)
    check(bt_settings.mapToItem(fit_bt, 0, 0).y() > bt_pair.mapToItem(fit_bt, 0, bt_pair.height()).y() - 1,
          "Bluetooth footer stacks when width is between 1 and 2 column gaps")
if edit_reset and edit_done:
    edit_reset.setProperty("text", "Standard wiederherstellen")
    QTest.qWait(40)
    root.setProperty("pageWidth", math.ceil(edit_reset.implicitWidth() + edit_done.implicitWidth() + 8))
    QTest.qWait(80)
    check(edit_done.mapToItem(fit_main, 0, 0).y() > edit_reset.mapToItem(fit_main, 0, edit_reset.height()).y() - 1,
          "QuickSettingsMain edit footer stacks when width is between 1 and 2 column gaps")
if a11y_settings and a11y_fonts:
    root.setProperty("pageWidth", math.ceil(a11y_settings.implicitWidth() + a11y_fonts.implicitWidth() + 8))
    QTest.qWait(80)
    check(a11y_fonts.mapToItem(fit_a11y, 0, 0).y() > a11y_settings.mapToItem(fit_a11y, 0, a11y_settings.height()).y() - 1,
          "Accessibility footer stacks when width is between 1 and 2 column gaps")

# VPN tile click priority: disconnect active NM VPN first, then active Tailscale exit node
# BEFORE activating an idle NM VPN profile.
fit_main.setProperty("editing", False)
QTest.qWait(40)
vpn_tile = find(fit_main, "tile-vpn")
check(vpn_tile is not None, "QuickSettingsMain exposes tile-vpn for click-priority checks")
if vpn_tile is not None:
    root.setProperty("nmVpnActive", False)
    root.setProperty("tsExitId", "ts1")
    root.setProperty("vpnActionLog", "")
    QTest.qWait(30)
    evaluated(vpn_tile, "mainButton.clicked()")
    QTest.qWait(30)
    check(root.property("vpnActionLog") == "ts.exit:",
          f"active Tailscale exit node + idle NM VPN disconnects exit node first (got {root.property('vpnActionLog')!r})")

    root.setProperty("nmVpnActive", False)
    root.setProperty("tsExitId", "")
    root.setProperty("vpnActionLog", "")
    QTest.qWait(30)
    evaluated(vpn_tile, "mainButton.clicked()")
    QTest.qWait(30)
    check(root.property("vpnActionLog") == "nm.quickToggle",
          f"idle NM VPN with no active exit node activates NM profile (got {root.property('vpnActionLog')!r})")

    root.setProperty("nmVpnActive", True)
    root.setProperty("tsExitId", "ts1")
    root.setProperty("vpnActionLog", "")
    QTest.qWait(30)
    evaluated(vpn_tile, "mainButton.clicked()")
    QTest.qWait(30)
    check(root.property("vpnActionLog") == "nm.disconnect",
          f"active NM VPN disconnects NM before Tailscale (got {root.property('vpnActionLog')!r})")

view.close()
del view, root, fit_wifi, fit_bt, fit_main, fit_vpn, fit_a11y, wifi_hidden, wifi_settings, bt_pair, bt_settings, show_pw, power_btn
del edit_reset, edit_done, vpn_settings, a11y_settings, a11y_fonts, vpn_tile, telemetry_caption, battery_tip, inline_watts
gc.collect()

# 5. Configurable popupWidth contract: main.xml, main.qml sharedKeys, ConfigGeneral.qml.
config_xml = UI.parent / "config/main.xml"
kcfg_root = ET.parse(config_xml).getroot()
ns = {"k": "http://www.kde.org/standards/kcfg/1.0"}
width_entry = kcfg_root.find(".//k:entry[@name='popupWidth']", ns)
check(width_entry is not None
      and width_entry.get("type") == "Int"
      and (width_entry.findtext("k:default", namespaces=ns) or "").strip() == "356",
      "main.xml declares Int popupWidth with default 356")

main_qml = (UI / "main.qml").read_text(encoding="utf-8")
shared_match = re.search(r"property\s+var\s+sharedKeys\s*:\s*\[([^\]]+)\]", main_qml, re.S)
check(shared_match is not None and '"popupWidth"' in shared_match.group(1)
      and '"addedTiles"' in shared_match.group(1)
      and '"lockedA2dpDevices"' in shared_match.group(1)
      and '"lastVpnConnection"' in shared_match.group(1),
      "main.qml includes popupWidth, addedTiles, lockedA2dpDevices and lastVpnConnection in sharedKeys")

en_ctx = LocalizedContext({})
cfg_view = QQuickView()
cfg_view.rootContext().setContextObject(en_ctx)
cfg_view.setSource(QUrl.fromLocalFile(str(UI / "ConfigGeneral.qml")))
check(cfg_view.status() != QQuickView.Error,
      "ConfigGeneral.qml loads cleanly (%s)" % "; ".join(e.toString() for e in cfg_view.errors()))
cfg_root = cfg_view.rootObject()
cfg_view.resize(640, 640)
cfg_view.show()
QTest.qWait(100)
width_spin = find(cfg_root, "popupWidthSpin")
check(width_spin is not None
      and width_spin.property("from") == 356
      and width_spin.property("to") == 560
      and width_spin.property("stepSize") == 4
      and width_spin.property("editable") is True
      and evaluated(width_spin, "Accessible.name") == "Pop-up width",
      "ConfigGeneral exposes an editable accessible Pop-up width SpinBox (356..560, step 4)")
if width_spin is not None:
    cfg_root.setProperty("cfg_popupWidth", 440)
    QTest.qWait(30)
    check(width_spin.property("value") == 440 and cfg_root.property("cfg_popupWidth") == 440,
          "cfg_popupWidth binds bidirectionally to popupWidthSpin")
cfg_view.close()
del cfg_view, cfg_root, width_spin
gc.collect()

print(f"Quick settings popup width & fit: {checks} checks, 0 failures")
