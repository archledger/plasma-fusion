#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Quick Settings VPN indicator with real plasma-nm, python-dbusmock, Backend.qml and TopBar.qml.

Needs PySide6 and python-dbusmock. No real network device, profile or tunnel is touched.
QT_QPA_PLATFORM=offscreen python3 vpn_indicator_test.py STAGE_HOME
"""

import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest

# Backend.qml imports Plasma's clipboard plugin even with its loader disabled. On the offscreen
# platform its GLX probe must stay off, as in pages_test.py and network_ap_test.py.
os.environ["QT_QPA_OFFSCREEN_NO_GLX"] = "1"
os.environ.setdefault("QT_QUICK_BACKEND", "software")

SHIELD_PATH = "M12 3l7 3v5.5c0 4.5-3 8-7 9.5-4-1.5-7-5-7-9.5V6z"
CASES = (
    "plugin-vpn-lifecycle",
    "wireguard-over-wifi",
    "wireguard-over-wired",
    "wireguard-startup-wifi",
    "wireguard-startup-wired",
    "dummy-killswitch-over-wifi",
    "dummy-killswitch-disconnected",
    "multiple-vpns",
    "solo-vpn",
)

NM_SERVICE = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
NM_IFACE = "org.freedesktop.NetworkManager"
SETTINGS_PATH = "/org/freedesktop/NetworkManager/Settings"
SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings"
DEVICE_IFACE = "org.freedesktop.NetworkManager.Device"
WIRELESS_IFACE = "org.freedesktop.NetworkManager.Device.Wireless"
WIRED_IFACE = "org.freedesktop.NetworkManager.Device.Wired"
DUMMY_IFACE = "org.freedesktop.NetworkManager.Device.Dummy"
WG_IFACE = "org.freedesktop.NetworkManager.Device.WireGuard"
ACTIVE_IFACE = "org.freedesktop.NetworkManager.Connection.Active"
VPN_IFACE = "org.freedesktop.NetworkManager.VPN.Connection"
PROPS_IFACE = "org.freedesktop.DBus.Properties"


def fill(text, args):
    for i, a in enumerate(args):
        text = text.replace("%" + str(i + 1), str(a))
    return text


def run_case(case, stage):
    import dbus
    import dbusmock
    from PySide6.QtCore import QCoreApplication, QEvent, QObject, QUrl, Slot
    from PySide6.QtGui import QColor, QGuiApplication
    from PySide6.QtQml import QQmlExpression, qmlContext
    from PySide6.QtQuick import QQuickItem, QQuickView
    from PySide6.QtTest import QTest

    class Buses(dbusmock.DBusTestCase):
        pass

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

    def items(item: QQuickItem):
        yield item
        for child in item.childItems():
            yield from items(child)

    def find_visible(root_item, name):
        return next((i for i in items(root_item) if i.objectName() == name and i.isVisible()), None)

    def find_by_path(root_item, path_text):
        return next((i for i in items(root_item) if i.isVisible() and i.property("path") == path_text), None)

    def evaluated(item, expression):
        qml_ctx = qmlContext(item)
        value, undefined = QQmlExpression(qml_ctx, item, expression).evaluate()
        return None if undefined else value

    def wait_until(predicate, timeout_ms=4000, step_ms=50):
        elapsed = 0
        while elapsed <= timeout_ms:
            if predicate():
                return True
            QTest.qWait(step_ms)
            elapsed += step_ms
        return False

    ui = stage / ".local/share/plasma/plasmoids/org.plasmafusion.quicksettings/contents/ui"
    if not (ui / "components/FusionMetrics.qml").exists():
        raise SystemExit("Build the quick settings package into the stage first: " + str(ui))
    gear_glyph = (ui / "components/Icons.js").read_text().split('var settingsSmall = "', 1)[1].split('"', 1)[0]

    with tempfile.TemporaryDirectory(prefix="pf-vpn-") as home:
        for key in ("XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"):
            os.environ.pop(key, None)
        os.environ.update(HOME=home, XDG_CONFIG_HOME=home)
        Buses.setUpClass()
        Buses.start_system_bus()
        Buses.start_session_bus()
        process, obj = Buses.spawn_server_template("networkmanager", {"Version": "1.56.1"}, stdout=subprocess.DEVNULL)
        view = app = None
        try:
            bus = Buses.get_dbus(True)
            mock = dbus.Interface(obj, dbusmock.MOCK_IFACE)
            nm_obj = bus.get_object(NM_SERVICE, NM_PATH)
            nm_mock = dbus.Interface(nm_obj, dbusmock.MOCK_IFACE)
            nm_mock.AddProperty(NM_IFACE, "PrimaryConnection", dbus.ObjectPath("/"))
            nm_mock.AddProperty(NM_IFACE, "PrimaryConnectionType", dbus.String(""))
            settings = dbus.Interface(bus.get_object(NM_SERVICE, SETTINGS_PATH), SETTINGS_IFACE)

            def set_prop(path, iface, name, value):
                mock.SetProperty(path, iface, name, value)
                target = dbus.Interface(bus.get_object(NM_SERVICE, path), dbusmock.MOCK_IFACE)
                target.EmitSignal(
                    PROPS_IFACE,
                    "PropertiesChanged",
                    "sa{sv}as",
                    [iface, dbus.Dictionary({name: value}, signature="sv"), dbus.Array([], signature="s")],
                )

            def set_primary(ac_path, conn_type):
                set_prop(NM_PATH, NM_IFACE, "PrimaryConnection", dbus.ObjectPath(ac_path))
                set_prop(NM_PATH, NM_IFACE, "PrimaryConnectionType", dbus.String(conn_type))

            def add_wifi(ssid="HomeWiFi", strength=82):
                dev = mock.AddWiFiDevice("wifi0", "wlan0", 100)
                ap = mock.AddAccessPoint(dev, "ap0", ssid, "02:00:00:00:00:01", 2, 5180, 54000, strength, 0x188)
                dev_mock = dbus.Interface(bus.get_object(NM_SERVICE, dev), dbusmock.MOCK_IFACE)
                dev_mock.AddProperty(WIRELESS_IFACE, "ActiveAccessPoint", dbus.ObjectPath(ap))
                conn = settings.AddConnection({
                    "connection": {"id": ssid, "type": "802-11-wireless", "autoconnect": False},
                    "802-11-wireless": {"ssid": dbus.ByteArray(ssid.encode("utf-8")), "mode": "infrastructure"},
                })
                set_prop(dev, DEVICE_IFACE, "AvailableConnections", dbus.Array([dbus.ObjectPath(conn)], signature="o"))
                ac = mock.AddActiveConnection([dev], conn, ap, "ac_wifi", 2)
                return dev, ap, conn, ac

            def add_wired(name="Wired 1"):
                dev = mock.AddEthernetDevice("eth0", "eth0", 100)
                set_prop(dev, WIRED_IFACE, "Carrier", dbus.Boolean(True))
                conn = settings.AddConnection({
                    "connection": {"id": name, "type": "802-3-ethernet", "autoconnect": False},
                    "802-3-ethernet": {},
                })
                set_prop(dev, DEVICE_IFACE, "AvailableConnections", dbus.Array([dbus.ObjectPath(conn)], signature="o"))
                ac = mock.AddActiveConnection([dev], conn, "/", "ac_eth", 2)
                return dev, conn, ac

            def add_wireguard(name="Work WG", dev_name="wg0", ac_name="ac_wg"):
                dev = f"/org/freedesktop/NetworkManager/Devices/{dev_name}"
                mock.AddObject(
                    dev,
                    WG_IFACE,
                    {
                        "PublicKey": dbus.ByteArray(b"\x01" * 32),
                        "ListenPort": dbus.UInt16(51820),
                        "FwMark": dbus.UInt32(0),
                    },
                    [],
                )
                dev_mock = dbus.Interface(bus.get_object(NM_SERVICE, dev), dbusmock.MOCK_IFACE)
                dev_mock.AddProperties(
                    DEVICE_IFACE,
                    {
                        "DeviceType": dbus.UInt32(29),
                        "State": dbus.UInt32(100),
                        "StateReason": (dbus.UInt32(100), dbus.UInt32(0)),
                        "Interface": dev_name,
                        "ActiveConnection": dbus.ObjectPath("/"),
                        "AvailableConnections": dbus.Array([], signature="o"),
                        "AutoConnect": False,
                        "Managed": True,
                        "Driver": "wireguard",
                        "IpInterface": dev_name,
                    },
                )
                devs = list(nm_obj.Get(NM_IFACE, "Devices", dbus_interface=PROPS_IFACE))
                devs.append(dbus.ObjectPath(dev))
                set_prop(NM_PATH, NM_IFACE, "Devices", dbus.Array(devs, signature="o"))
                nm_mock.EmitSignal(NM_IFACE, "DeviceAdded", "o", [dbus.ObjectPath(dev)])
                conn = settings.AddConnection({
                    "connection": {"id": name, "type": "wireguard", "autoconnect": False},
                    "wireguard": {},
                })
                ac = mock.AddActiveConnection([dev], conn, "/", ac_name, 2)
                return dev, conn, ac

            def add_dummy(name="pvpn-killswitch", dev_name="dummy0", ac_name="ac_dummy"):
                dev = f"/org/freedesktop/NetworkManager/Devices/{dev_name}"
                mock.AddObject(dev, DUMMY_IFACE, {}, [])
                conn = settings.AddConnection({
                    "connection": {"id": name, "type": "dummy", "autoconnect": False},
                    "dummy": {},
                })
                dev_mock = dbus.Interface(bus.get_object(NM_SERVICE, dev), dbusmock.MOCK_IFACE)
                dev_mock.AddProperties(
                    DEVICE_IFACE,
                    {
                        "DeviceType": dbus.UInt32(22),
                        "State": dbus.UInt32(100),
                        "StateReason": (dbus.UInt32(100), dbus.UInt32(0)),
                        "Interface": name,
                        "ActiveConnection": dbus.ObjectPath("/"),
                        "AvailableConnections": dbus.Array([dbus.ObjectPath(conn)], signature="o"),
                        "AutoConnect": False,
                        "Managed": True,
                        "Driver": "dummy",
                        "IpInterface": name,
                    },
                )
                devs = list(nm_obj.Get(NM_IFACE, "Devices", dbus_interface=PROPS_IFACE))
                devs.append(dbus.ObjectPath(dev))
                set_prop(NM_PATH, NM_IFACE, "Devices", dbus.Array(devs, signature="o"))
                nm_mock.EmitSignal(NM_IFACE, "DeviceAdded", "o", [dbus.ObjectPath(dev)])
                ac = mock.AddActiveConnection([dev], conn, "/", ac_name, 2)
                return dev, conn, ac

            def add_plugin_vpn(name, specific_ac, state=1, vpn_state=3, ac_name="ac_vpn"):
                conn = settings.AddConnection({
                    "connection": {"id": name, "type": "vpn", "autoconnect": False},
                    "vpn": {"service-type": "org.freedesktop.NetworkManager.openvpn"},
                })
                ac = mock.AddActiveConnection(dbus.Array([], signature="s"), conn, specific_ac, ac_name, state)
                ac_mock = dbus.Interface(bus.get_object(NM_SERVICE, ac), dbusmock.MOCK_IFACE)
                ac_mock.AddProperties(VPN_IFACE, {"VpnState": dbus.UInt32(vpn_state), "Banner": ""})
                return conn, ac, ac_mock

            def remove_active_only(ac_path):
                conns = [p for p in nm_obj.Get(NM_IFACE, "ActiveConnections", dbus_interface=PROPS_IFACE)
                         if str(p) != str(ac_path)]
                set_prop(NM_PATH, NM_IFACE, "ActiveConnections", dbus.Array(conns, signature="o"))
                mock.RemoveObject(ac_path)

            wifi_ac = wired_ac = None
            if case in ("plugin-vpn-lifecycle", "wireguard-over-wifi", "multiple-vpns"):
                _, _, _, wifi_ac = add_wifi("HomeWiFi", 82)
                set_primary(wifi_ac, "802-11-wireless")
            elif case == "wireguard-over-wired":
                _, _, wired_ac = add_wired("Wired 1")
                set_primary(wired_ac, "802-3-ethernet")
            elif case == "wireguard-startup-wifi":
                _, _, _, wifi_ac = add_wifi("HomeWiFi", 65)
                _, _, wg_ac = add_wireguard("Boot WG")
                set_primary(wg_ac, "wireguard")
            elif case == "wireguard-startup-wired":
                _, _, wired_ac = add_wired("Wired 1")
                _, _, wg_ac = add_wireguard("Boot Wired WG")
                set_primary(wg_ac, "wireguard")
            elif case == "dummy-killswitch-over-wifi":
                # Keep an unplugged Ethernet device present too so availableDevices.wiredDeviceAvailable
                # is true, proving recovery checks the candidate's own DeviceType (not just global availability).
                mock.AddEthernetDevice("eth0", "eth0", 20)
                _, _, _, wifi_ac = add_wifi("HomeWiFi", 65)
                add_dummy("pvpn-killswitch")
                _, _, wg_ac = add_wireguard("Proton WG")
                set_primary(wg_ac, "wireguard")
            elif case == "dummy-killswitch-disconnected":
                mock.AddEthernetDevice("eth0", "eth0", 20)
                mock.AddWiFiDevice("wifi0", "wlan0", 30)
                add_dummy("pvpn-killswitch")
            elif case == "solo-vpn":
                _, _, wg_ac = add_wireguard("Solo WG")
                set_primary(wg_ac, "wireguard")

            if case == "multiple-vpns":
                add_plugin_vpn("Office VPN", wifi_ac, state=2, vpn_state=5, ac_name="ac_vpn")
                add_wireguard("Home WG", dev_name="wg0", ac_name="ac_wg")

            app = QGuiApplication(sys.argv[:1])
            context = Context()
            harness = f"""
import QtQuick
import "{ui.as_uri()}"
import "{ui.as_uri()}/components"

Item {{
    id: root
    width: 600
    height: 34
    property bool popupOpen: false
    readonly property color palFocus: backend.pal.focus
    readonly property color palText: backend.pal.text
    readonly property string pillDescription: bar.pill.Accessible.description
    Backend {{
        id: backend
        objectName: "backend"
        leader: false
        showClipboard: false
        showCopyText: false
        showKdeConnect: false
        showNotifications: false
        showKeyboardLayout: false
    }}
    FusionMetrics {{ id: metrics }}
    TopBar {{
        id: bar
        objectName: "bar"
        anchors.right: parent.right
        width: implicitWidth
        height: 34
        backend: backend
        metrics: metrics
        popupOpen: root.popupOpen
    }}
}}
"""
            tmp = tempfile.NamedTemporaryFile("w", suffix=".qml", delete=False)
            tmp.write(harness)
            tmp.close()
            view = QQuickView()
            view.rootContext().setContextObject(context)
            view.setSource(QUrl.fromLocalFile(tmp.name))
            os.unlink(tmp.name)
            if view.status() == QQuickView.Error:
                raise AssertionError("QML failed to load: " + "; ".join(e.toString() for e in view.errors()))
            root = view.rootObject()
            backend = root.findChild(QObject, "backend")
            bar = root.findChild(QObject, "bar")
            view.resize(600, 34)
            view.show()
            QTest.qWaitForWindowExposed(view)

            assert wait_until(lambda: bool(backend.property("net").property("available"))), "Network service did not load"
            net = backend.property("net")

            def pill_desc():
                return str(root.property("pillDescription") or "")

            def visible_net_glyph():
                return next((i for i in items(bar) if i.isVisible() and i.property("kind") is not None), None)

            if case == "plugin-vpn-lifecycle":
                assert wait_until(lambda: net.property("kind") == "wifi" and net.property("level") == 4), \
                    f"expected wifi level 4, got kind={net.property('kind')} level={net.property('level')}"
                assert net.property("vpnActive") is False and net.property("vpnName") == ""
                assert find_visible(bar, "vpn-indicator") is None
                assert "VPN:" not in pill_desc()

                _, vpn_ac, vpn_mock = add_plugin_vpn("Office VPN", wifi_ac, state=1, vpn_state=3)
                QTest.qWait(300)
                assert net.property("vpnActive") is False, "activating plugin VPN must not mark vpnActive"
                assert find_visible(bar, "vpn-indicator") is None, "activating plugin VPN must not show shield"

                set_prop(vpn_ac, ACTIVE_IFACE, "State", dbus.UInt32(2))
                set_prop(vpn_ac, VPN_IFACE, "VpnState", dbus.UInt32(5))
                vpn_mock.EmitSignal(VPN_IFACE, "VpnStateChanged", "uu", [dbus.UInt32(5), dbus.UInt32(0)])
                vpn_mock.EmitSignal(ACTIVE_IFACE, "StateChanged", "uu", [dbus.UInt32(2), dbus.UInt32(0)])
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Office VPN"), \
                    f"plugin VPN did not activate: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert net.property("kind") == "wifi" and net.property("level") == 4
                vpn_icon = find_visible(bar, "vpn-indicator")
                assert vpn_icon is not None and vpn_icon.property("path") == SHIELD_PATH
                assert QColor(vpn_icon.property("color")).rgba() == QColor(root.property("palFocus")).rgba()
                assert evaluated(vpn_icon, "Accessible.name") == "VPN connected: Office VPN"
                assert "VPN: Office VPN" in pill_desc()

                root.setProperty("popupOpen", True)
                QTest.qWait(60)
                assert QColor(vpn_icon.property("color")).rgba() == QColor(root.property("palText")).rgba()
                root.setProperty("popupOpen", False)
                QTest.qWait(60)

                remove_active_only(vpn_ac)
                assert wait_until(lambda: net.property("vpnActive") is False and net.property("vpnName") == ""), \
                    f"plugin VPN did not clear: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert find_visible(bar, "vpn-indicator") is None
                assert "VPN:" not in pill_desc()

            elif case == "wireguard-over-wifi":
                assert wait_until(lambda: net.property("kind") == "wifi" and net.property("level") == 4)
                wg_dev, _, wg_ac = add_wireguard("Work WG")
                set_primary(wg_ac, "wireguard")
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Work WG"), \
                    f"WireGuard over Wi-Fi not active: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert net.property("kind") == "wifi" and net.property("level") == 4, \
                    f"underlying Wi-Fi lost under WireGuard: kind={net.property('kind')} level={net.property('level')}"
                assert find_visible(bar, "vpn-indicator") is not None
                desc = pill_desc()
                assert "VPN: Work WG" in desc and "HomeWiFi" in desc, f"unexpected tooltip: {desc!r}"

                # Opening/closing the Wi-Fi page swaps NetworkModel via refreshNetworkModel().
                backend.setProperty("popupOpen", True)
                backend.setProperty("page", "wifi")
                QTest.qWait(150)
                backend.setProperty("popupOpen", False)
                backend.setProperty("page", "main")
                QTest.qWait(150)
                assert net.property("vpnActive") is True and net.property("vpnName") == "Work WG", \
                    "VPN state lost after refreshNetworkModel()"
                assert net.property("kind") == "wifi" and net.property("level") == 4

                mock.RemoveActiveConnection(wg_dev, wg_ac)
                set_primary(wifi_ac, "802-11-wireless")
                assert wait_until(lambda: net.property("vpnActive") is False and net.property("vpnName") == "")
                assert find_visible(bar, "vpn-indicator") is None

            elif case == "wireguard-over-wired":
                assert wait_until(lambda: net.property("kind") == "wired")
                _, _, wg_ac = add_wireguard("Corp WG")
                set_primary(wg_ac, "wireguard")
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Corp WG")
                assert net.property("kind") == "wired", f"underlying wired lost: kind={net.property('kind')}"
                assert find_visible(bar, "vpn-indicator") is not None
                desc = pill_desc()
                assert "Wired connection" in desc and "VPN: Corp WG" in desc, f"unexpected tooltip: {desc!r}"

            elif case == "wireguard-startup-wifi":
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Boot WG"), \
                    f"startup WireGuard not detected: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert wait_until(lambda: net.property("kind") == "wifi" and net.property("level") == 3), \
                    f"startup Wi-Fi not recovered: kind={net.property('kind')} level={net.property('level')}"
                assert find_visible(bar, "vpn-indicator") is not None
                net_glyph = visible_net_glyph()
                assert net_glyph is not None and net_glyph.property("kind") == "wifi" and net_glyph.property("level") == 3
                assert "VPN: Boot WG" in pill_desc()

            elif case == "wireguard-startup-wired":
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Boot Wired WG"), \
                    f"startup wired WireGuard not detected: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert wait_until(lambda: net.property("kind") == "wired"), \
                    f"startup wired not recovered: kind={net.property('kind')}"
                assert find_visible(bar, "vpn-indicator") is not None
                net_glyph = visible_net_glyph()
                assert net_glyph is not None and net_glyph.property("kind") == "wired"

            elif case == "dummy-killswitch-over-wifi":
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Proton WG"), \
                    f"WireGuard with dummy kill-switch not detected: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert wait_until(lambda: net.property("kind") == "wifi" and net.property("level") == 3), \
                    f"dummy kill-switch overrode Wi-Fi recovery: kind={net.property('kind')} level={net.property('level')}"
                QTest.qWait(300)
                assert net.property("kind") == "wifi" and net.property("level") == 3, \
                    f"dummy kill-switch later overrode Wi-Fi: kind={net.property('kind')} level={net.property('level')}"
                assert find_visible(bar, "vpn-indicator") is not None
                assert "Wired connection" not in pill_desc()

            elif case == "dummy-killswitch-disconnected":
                QTest.qWait(400)
                assert net.property("vpnActive") is False, f"unexpected vpnActive={net.property('vpnActive')}"
                assert net.property("kind") == "wifi-idle", \
                    f"dummy kill-switch falsely reported connected transport: kind={net.property('kind')!r}"
                assert find_visible(bar, "vpn-indicator") is None
                assert "Wired connection" not in pill_desc()

            elif case == "multiple-vpns":
                assert wait_until(
                    lambda: net.property("vpnActive") is True
                    and set(n.strip() for n in str(net.property("vpnName")).split(",") if n.strip())
                    == {"Office VPN", "Home WG"}
                ), f"expected both VPNs joined, got active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                vpn_name = str(net.property("vpnName"))
                assert ", " in vpn_name
                assert find_visible(bar, "vpn-indicator") is not None
                assert f"VPN: {vpn_name}" in pill_desc()

            elif case == "solo-vpn":
                assert wait_until(lambda: net.property("vpnActive") is True and net.property("vpnName") == "Solo WG"), \
                    f"solo WireGuard not detected: active={net.property('vpnActive')} name={net.property('vpnName')!r}"
                assert net.property("kind") == "none", f"expected kind=none, got {net.property('kind')!r}"
                assert visible_net_glyph() is None, "NetworkGlyph should stay hidden when kind is none"
                assert find_visible(bar, "vpn-indicator") is not None, "VPN shield should show for solo VPN"
                assert find_by_path(bar, gear_glyph) is None, "fallback gear must stay hidden while solo VPN is active"
                assert "VPN: Solo WG" in pill_desc()
        finally:
            if view is not None:
                view.close()
                view.deleteLater()
                QCoreApplication.sendPostedEvents(None, QEvent.DeferredDelete)
            if app is not None:
                app.processEvents()
            process.terminate()
            process.wait(timeout=10)
            Buses.tearDownClass()


class VpnIndicatorTest(unittest.TestCase):
    def test_cases(self):
        for case in CASES:
            with self.subTest(case=case):
                with subprocess.Popen(
                    [sys.executable, __file__, "--case", case, str(STAGE)],
                    env={**os.environ, "QT_QPA_PLATFORM": "offscreen"},
                    text=True,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    start_new_session=True,
                ) as process:
                    try:
                        out, err = process.communicate(timeout=30)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        out, err = process.communicate()
                        self.fail("private-bus VPN test timed out: " + out + err)
                    self.assertEqual(process.returncode, 0, out + err)


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--case":
        run_case(sys.argv[2], Path(sys.argv[3]).resolve())
    else:
        if len(sys.argv) != 2:
            raise SystemExit("usage: vpn_indicator_test.py STAGE_HOME")
        STAGE = Path(sys.argv[1]).resolve()
        unittest.main(argv=[sys.argv[0]])
