// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.kitemmodels as KItemModels
import org.kde.plasma.networkmanagement as PlasmaNM
import org.kde.plasma.workspace.dbus as DBus

import "../global"
import "../../code/network.js" as NetLogic

// NetworkManager state through plasma-nm's QML module (same objects the
// stock Networks applet uses).
Item {
    id: net

    // Set by the owner: scan and keep models live only while the list is shown.
    property bool listVisible: false
    onListVisibleChanged: {
        if (listVisible) {
            refreshNetworkModel();
        } else {
            connectionError = "";
        }
    }
    property var refreshedNetworkModel: null
    readonly property var networkModel: refreshedNetworkModel || initialNetworkModel
    function refreshNetworkModel(): void {
        // A new scan does not repair plasma-nm's stale unsaved rows. Replace the model instead.
        const replacement = connectionSnapshot.createObject(net);
        if (replacement) {
            const previous = refreshedNetworkModel;
            refreshedNetworkModel = replacement;
            if (previous) {
                previous.destroy();
            }
            clearDeviceTypeCache();
            syncActiveConnections();
        }
    }

    readonly property bool available: true
    readonly property bool wifiDevice: availableDevices.wirelessDeviceAvailable
    readonly property bool wifiEnabled: enabledConnections.wirelessEnabled
    readonly property bool wifiHwEnabled: enabledConnections.wirelessHwEnabled
    readonly property bool wwanEnabled: enabledConnections.wwanEnabled
    readonly property bool airplane: PlasmaNM.Configuration.airplaneModeEnabled
    // Airplane mode is offered with a Wi-Fi radio or a modem, as in the stock Networks widget.
    readonly property bool airplaneAvailable: availableDevices.wirelessDeviceAvailable || availableDevices.modemDeviceAvailable
    readonly property string ssid: wirelessStatus.wifiSSID
    readonly property bool connecting: connectionIcon.connecting
    readonly property string iconName: connectionIcon.connectionIcon

    property bool activeVpnRow: false
    property string vpnName: ""
    property var activeNonVpnRows: []
    readonly property bool vpnActive: activeVpnRow || NetLogic.isLocked(iconName)

    readonly property var status: NetLogic.classify(
        iconName, airplane, wifiDevice, wifiEnabled,
        activeNonVpnRows, hotspotActive, hotspotName
    )
    // "wifi", "wired", "mobile", "airplane", "wifi-off", "wifi-idle" or "none"
    readonly property string kind: status.kind
    // Signal bars 1..4 for the connected Wi-Fi network.
    readonly property int level: status.level
    readonly property bool limited: status.limited

    // One network-wide explanation, not a claim about an activation. The reader never requests a
    // connectivity check and invalidates its snapshot whenever this page closes.
    readonly property bool captivePortal: portalStatus.captivePortal
    readonly property string primaryConnection: portalStatus.primaryConnection
    readonly property string portalNotice: portalStatus.portalNotice
    function recheckPortal(done): bool {
        return portalStatus.requestConnectivityCheck(done);
    }
    PortalStatus {
        id: portalStatus
        listVisible: net.listVisible
    }

    readonly property var activeModel: activeWifiModel
    readonly property var otherModel: otherWifiModel
    property string connectionError: ""
    readonly property bool scanning: handler.scanning
    readonly property bool hotspotSupported: handler.hotspotSupported
    // The widgets' shared state (Instances), not this widget's handler: a handler made while the
    // hotspot ran does not learn of its end.
    readonly property bool hotspotActive: Instances.hotspotActive
    onHotspotActiveChanged: {
        refreshHotspotSettings();
        activeWifiModel.invalidateFilter();
        otherWifiModel.invalidateFilter();
    }
    // From a start request until the hotspot has stayed up for 20 s: plasma-nm reports it active once
    // NetworkManager accepts it, and inactive again when the activation fails. Shared by the
    // screens' widgets (Instances), so a press on another screen meanwhile sends no second request.
    readonly property bool hotspotStarting: Instances.hotspotStarting
    property string hotspotName: ""
    readonly property bool hotspotFailedToStart: Instances.hotspotFailedToStart

    function toggleHotspot(): void {
        if (hotspotActive || Boolean(PlasmaNM.Configuration.hotspotConnectionPath)) {
            Instances.hotspotFailedToStart = false;
            Instances.hotspotStarting = false;
            Instances.hotspotStartTimer.stop();
            handler.stopHotspot();
            // Off either way: stopped here, or no longer running (a hotspot found running when
            // the widgets were made has no handler that sees it end).
            Instances.hotspotActive = false;
        } else if (!hotspotStarting && wifiEnabled && wifiHwEnabled && !airplane && hotspotSupported) {
            Instances.hotspotFailedToStart = false;
            Instances.hotspotStarting = true;
            Instances.hotspotStartTimer.restart();
            handler.createHotspot();
        }
    }
    function hotspotFailed(): void {
        Instances.hotspotStarting = false;
        Instances.hotspotStartTimer.stop();
        Instances.hotspotFailedToStart = true;
    }
    function refreshHotspotSettings(): void {
        hotspotName = PlasmaNM.Configuration.hotspotName;
    }
    // Read on request only: plasma-nm generates and saves a password the first time it is read.
    function hotspotPassword(): string {
        return PlasmaNM.Configuration.hotspotPassword;
    }
    // The same settings as the stock Networks applet; an empty password keeps the saved one.
    function configureHotspot(name: string, password: string): bool {
        const trimmed = name.trim();
        if (trimmed === "" || (password !== "" && (password.length < 8 || password.length > 63))) {
            return false;
        }
        PlasmaNM.Configuration.hotspotName = trimmed;
        if (password !== "") {
            PlasmaNM.Configuration.hotspotPassword = password;
        }
        refreshHotspotSettings();
        return true;
    }
    readonly property var life: QtObject { property bool alive: true }
    Component.onCompleted: {
        refreshHotspotSettings();
        syncActiveConnections();
    }
    Component.onDestruction: life.alive = false

    // As the stock Networks widget: plasma-nm's setting, and its handler switches Wi-Fi and mobile
    // data off. Bluetooth is Backend.qml's, over BlueZ itself (the handler's own airplane step
    // powers the adapters off late, after its asynchronous calls, which a quick exit could
    // cross). Ending it brings back the radios given (Backend.qml keeps which were on), not the
    // handler's own record, which only the widget that started airplane mode has.
    function enterAirplaneMode(): void {
        handler.enableWireless(false);
        handler.enableWwan(false);
        PlasmaNM.Configuration.airplaneModeEnabled = true;
    }
    function leaveAirplaneMode(wifi: bool, wwan: bool): void {
        PlasmaNM.Configuration.airplaneModeEnabled = false;
        handler.enableWireless(wifi);
        handler.enableWwan(wwan);
    }
    function setWifiEnabled(on: bool) {
        handler.enableWireless(on);
    }
    function scan() {
        handler.requestScan();
    }
    signal vpnActivated(string connectionUuid)

    function activate(connectionPath: string, devicePath: string, specificPath: string) {
        connectionError = "";
        handler.activateConnection(connectionPath, devicePath, specificPath);
    }
    function vpnUuidForConnectionPath(connectionPath: string): string {
        if (connectionPath === "") {
            return "";
        }
        const count = appletModel.rowCount();
        for (let row = 0; row < count; ++row) {
            const index = appletModel.index(row, 0);
            if (!isVpnIndex(appletModel, index)) {
                continue;
            }
            if (String(appletModel.data(index, connectionPathRole) || "") === connectionPath) {
                return String(appletModel.data(index, uuidRole) || "");
            }
        }
        return "";
    }
    function activateVpn(connectionPath: string, devicePath: string, specificPath: string): void {
        const uuid = vpnUuidForConnectionPath(connectionPath);
        if (uuid !== "") {
            vpnActivated(uuid);
        }
        activate(connectionPath, devicePath, specificPath);
    }
    function disconnectActiveVpn(): bool {
        const count = appletModel.rowCount();
        for (let row = 0; row < count; ++row) {
            const index = appletModel.index(row, 0);
            if (!isVpnIndex(appletModel, index)) {
                continue;
            }
            const state = appletModel.data(index, stateRole);
            if (state === PlasmaNM.Enums.Activated || state === PlasmaNM.Enums.Activating) {
                const connPath = String(appletModel.data(index, connectionPathRole) || "");
                const devPath = String(appletModel.data(index, devicePathRole) || "");
                deactivate(connPath, devPath);
                return true;
            }
        }
        return false;
    }
    function quickToggleVpn(preferredUuid: string): bool {
        if (disconnectActiveVpn()) {
            return true;
        }
        let preferred = null;
        let fallback = null;
        const count = appletModel.rowCount();
        for (let row = 0; row < count; ++row) {
            const index = appletModel.index(row, 0);
            if (!isVpnIndex(appletModel, index)) {
                continue;
            }
            const state = appletModel.data(index, stateRole);
            const connPath = String(appletModel.data(index, connectionPathRole) || "");
            const devPath = String(appletModel.data(index, devicePathRole) || "");
            const specPath = String(appletModel.data(index, specificPathRole) || "");
            const uuid = String(appletModel.data(index, uuidRole) || "");
            const entry = { connectionPath: connPath, devicePath: devPath, specificPath: specPath };
            if (state !== PlasmaNM.Enums.Deactivating) {
                if (preferredUuid !== "" && uuid !== "" && uuid === preferredUuid && !preferred) {
                    preferred = entry;
                }
                if (!fallback) {
                    fallback = entry;
                }
            }
        }
        const target = preferred || fallback;
        if (target) {
            activateVpn(target.connectionPath, target.devicePath, target.specificPath);
            return true;
        }
        return false;
    }
    function connectionChanged(): bool {
        connectionError = i18nc("@info:status Wi-Fi", "The network changed or is no longer available. Select it again.");
        return false;
    }
    // plasma-nm 6.7/6.8 leaves an unsaved row's SpecificPath unchanged when the network's
    // reference AP changes. Resolve the selected identity in a fresh native model just before
    // handing it to the handler. Never substitute a different device or security type.
    // True means handed to the native handler, not connected: it or NetworkManager can still
    // reject the request if the AP disappears after this lookup.
    function addAndActivate(devicePath: string, specificPath: string, password: string, ssid: string, security: int): bool {
        connectionError = "";
        if (!wifiEnabled || !wifiHwEnabled || airplane || !devicePath || !specificPath || !ssid
            || security < -1 || (security === -1 && password && password.length > 0)) {
            return connectionChanged();
        }
        const roles = networkModel.KItemModels.KRoleNames;
        const deviceRole = roles.role("DevicePath");
        const pathRole = roles.role("SpecificPath");
        const uuidRole = roles.role("Uuid");
        const securityRole = roles.role("SecurityType");
        function value(model, row, role) { return model.data(model.index(row, 0), role); }
        let original = 0;
        for (let row = 0; row < networkModel.rowCount(); ++row) {
            if (value(networkModel, row, deviceRole) === devicePath && value(networkModel, row, pathRole) === specificPath
                && value(networkModel, row, ssidRole) === ssid && value(networkModel, row, securityRole) === security
                && value(networkModel, row, typeRole) === PlasmaNM.Enums.Wireless && !value(networkModel, row, uuidRole)) {
                ++original;
            }
        }
        if (original !== 1) {
            return connectionChanged();
        }
        const snapshot = connectionSnapshot.createObject(net);
        if (!snapshot) {
            return connectionChanged();
        }
        try {
            let path = "";
            let matches = 0;
            for (let row = 0; row < snapshot.rowCount(); ++row) {
                if (value(snapshot, row, deviceRole) !== devicePath || value(snapshot, row, ssidRole) !== ssid
                    || value(snapshot, row, typeRole) !== PlasmaNM.Enums.Wireless
                    || value(snapshot, row, securityRole) !== security) {
                    continue;
                }
                // A profile saved elsewhere while the password was entered is not a new network.
                if (value(snapshot, row, uuidRole)) {
                    if (security === -1) {
                        Qt.callLater(net.refreshNetworkModel);
                    }
                    return connectionChanged();
                }
                path = String(value(snapshot, row, pathRole) || "");
                ++matches;
            }
            // UnknownSecurity includes open and unsupported encrypted networks. Keep native
            // detection at the exact selected AP; a changed AP needs an explicit new selection.
            if (matches !== 1 || !path || (security === -1 && path !== specificPath)) {
                if (security === -1) {
                    Qt.callLater(net.refreshNetworkModel);
                }
                return connectionChanged();
            }
            if (password && password.length > 0) {
                handler.addAndActivateConnection(devicePath, path, password);
            } else {
                handler.addAndActivateConnection(devicePath, path);
            }
            return true;
        } finally {
            snapshot.destroy();
        }
    }
    function deactivate(connectionPath: string, devicePath: string) {
        handler.deactivateConnection(connectionPath, devicePath);
    }
    function setStatistics(devicePath: string, on: bool) {
        networkModel.setDeviceStatisticsRefreshRateMs(devicePath, on ? 2000 : 0);
    }

    PlasmaNM.EnabledConnections {
        id: enabledConnections
    }
    PlasmaNM.AvailableDevices {
        id: availableDevices
        onWiredDeviceAvailableChanged: {
            net.clearDeviceTypeCache();
            net.syncActiveConnections();
        }
    }
    PlasmaNM.WirelessStatus {
        id: wirelessStatus
    }
    PlasmaNM.NetworkStatus {
        id: networkStatus
    }
    PlasmaNM.ConnectionIcon {
        id: connectionIcon
        connectivity: networkStatus.connectivity
    }
    PlasmaNM.Handler {
        id: handler
        // A new handler looks the hotspot's connection up (running or not): the shared state follows.
        Component.onCompleted: Instances.hotspotActive = handler.hotspotActive
        onHotspotActiveChanged: {
            Instances.hotspotActive = handler.hotspotActive;
            if (!handler.hotspotActive && net.hotspotStarting) {
                net.hotspotFailed();
            }
        }
    }
    PlasmaNM.NetworkModel {
        id: initialNetworkModel
    }
    Component {
        id: connectionSnapshot
        PlasmaNM.NetworkModel {}
    }
    PlasmaNM.AppletProxyModel {
        id: appletModel
        sourceModel: networkModel
    }

    readonly property int typeRole: appletModel.KItemModels.KRoleNames.role("Type")
    readonly property int stateRole: appletModel.KItemModels.KRoleNames.role("ConnectionState")
    readonly property int nameRole: appletModel.KItemModels.KRoleNames.role("Name")
    readonly property int ssidRole: appletModel.KItemModels.KRoleNames.role("Ssid")
    readonly property int iconRole: appletModel.KItemModels.KRoleNames.role("ConnectionIcon")
    readonly property int signalRole: appletModel.KItemModels.KRoleNames.role("Signal")
    readonly property int connectionPathRole: appletModel.KItemModels.KRoleNames.role("ConnectionPath")
    readonly property int devicePathRole: appletModel.KItemModels.KRoleNames.role("DevicePath")
    readonly property int specificPathRole: appletModel.KItemModels.KRoleNames.role("SpecificPath")
    readonly property int uuidRole: appletModel.KItemModels.KRoleNames.role("Uuid")

    // Verified NetworkManager DeviceType per active Wired-typed DevicePath (1 = Ethernet).
    property var deviceTypeCache: ({})
    property var deviceTypePending: ({})
    property int deviceTypeGeneration: 0

    function clearDeviceTypeCache(): void {
        deviceTypeGeneration += 1;
        deviceTypeCache = ({});
        deviceTypePending = ({});
    }
    function unwrapDeviceType(value): int {
        let v = value;
        for (let depth = 0; depth < 3 && v !== null && v !== undefined && typeof v === "object" && v.value !== undefined; ++depth) {
            v = v.value;
        }
        return typeof v === "number" ? v : -1;
    }
    function probeWiredDeviceType(devicePath: string): void {
        if (!devicePath.startsWith("/") || devicePath === "/" || deviceTypePending[devicePath] || !life.alive) {
            return;
        }
        const gen = deviceTypeGeneration;
        const current = life;
        deviceTypePending[devicePath] = gen;
        DBus.SystemBus.asyncCall({
            service: "org.freedesktop.NetworkManager",
            path: devicePath,
            iface: "org.freedesktop.DBus.Properties",
            member: "Get",
            arguments: [
                new DBus.string("org.freedesktop.NetworkManager.Device"),
                new DBus.string("DeviceType")
            ],
            signature: "(ss)"
        }, reply => {
            if (!current.alive || deviceTypeGeneration !== gen || deviceTypePending[devicePath] !== gen) {
                return;
            }
            delete deviceTypePending[devicePath];
            deviceTypeCache[devicePath] = unwrapDeviceType(reply ? reply.value : null);
            syncActiveConnections();
        }, _error => {
            if (!current.alive || deviceTypeGeneration !== gen || deviceTypePending[devicePath] !== gen) {
                return;
            }
            delete deviceTypePending[devicePath];
        });
    }

    // VPN connections (plugin VPNs and WireGuard, which plasma-nm draws with the network-vpn icon
    // but whose type its Enums leave out), as the stock Networks widget lists them.
    function isVpnIndex(model, index): bool {
        return model.data(index, typeRole) === PlasmaNM.Enums.Vpn
            || String(model.data(index, iconRole) || "").startsWith("network-vpn");
    }
    function vpnRow(model, row, parent): bool {
        return isVpnIndex(model, model.index(row, 0, parent));
    }
    function syncActiveConnections(): void {
        const names = [];
        let hasActiveVpn = false;
        const nonVpn = [];
        const seenWiredPaths = ({});
        const count = appletModel.rowCount();
        for (let row = 0; row < count; ++row) {
            const index = appletModel.index(row, 0);
            if (appletModel.data(index, stateRole) !== PlasmaNM.Enums.Activated) {
                continue;
            }
            if (isVpnIndex(appletModel, index)) {
                hasActiveVpn = true;
                names.push(appletModel.data(index, nameRole));
                continue;
            }
            const type = appletModel.data(index, typeRole);
            if (type === PlasmaNM.Enums.Wired) {
                // NetworkManagerQt falls back to ConnectionSettings::Wired for unrecognized
                // connection types such as "dummy" kill-switch profiles; require
                // NM_DEVICE_TYPE_ETHERNET (1) on the device before treating it as a wired uplink.
                const devicePath = String(appletModel.data(index, devicePathRole) || "");
                if (availableDevices.wiredDeviceAvailable && devicePath.startsWith("/") && devicePath !== "/") {
                    seenWiredPaths[devicePath] = true;
                    const deviceType = deviceTypeCache[devicePath];
                    if (deviceType === 1) {
                        nonVpn.push({ kind: "wired", signal: 0 });
                    } else if (deviceType === undefined) {
                        probeWiredDeviceType(devicePath);
                    }
                }
            } else if (type === PlasmaNM.Enums.Wireless) {
                nonVpn.push({
                    kind: "wifi",
                    signal: Number(appletModel.data(index, signalRole) || 0),
                    name: String(appletModel.data(index, nameRole) || ""),
                    ssid: String(appletModel.data(index, ssidRole) || "")
                });
            } else if (type === PlasmaNM.Enums.Gsm || type === PlasmaNM.Enums.Cdma) {
                nonVpn.push({ kind: "mobile", signal: 0 });
            }
        }
        for (const cachedPath in deviceTypeCache) {
            if (!seenWiredPaths[cachedPath]) {
                delete deviceTypeCache[cachedPath];
            }
        }
        for (const pendingPath in deviceTypePending) {
            if (!seenWiredPaths[pendingPath]) {
                delete deviceTypePending[pendingPath];
            }
        }
        activeVpnRow = hasActiveVpn;
        vpnName = NetLogic.vpnNames(names);
        activeNonVpnRows = nonVpn;
    }
    Connections {
        target: appletModel
        function onRowsInserted() { net.syncActiveConnections(); }
        function onRowsRemoved() { net.syncActiveConnections(); }
        function onDataChanged() { net.syncActiveConnections(); }
        function onModelReset() { net.syncActiveConnections(); }
        function onLayoutChanged() { net.syncActiveConnections(); }
    }
    readonly property var vpnModel: vpnConnections
    readonly property int vpnCount: vpnConnections.count
    KItemModels.KSortFilterProxyModel {
        id: vpnConnections
        sourceModel: appletModel
        filterRowCallback: (row, parent) => net.vpnRow(appletModel, row, parent)
    }

    function wirelessRow(model, row, parent, wantActive) {
        const index = model.index(row, 0, parent);
        if (model.data(index, typeRole) !== PlasmaNM.Enums.Wireless) {
            return false;
        }
        const active = model.data(index, stateRole) === PlasmaNM.Enums.Activated
            || model.data(index, stateRole) === PlasmaNM.Enums.Activating;
        // The running hotspot is this computer's own network, not one it is connected to.
        if (active && hotspotActive && (model.data(index, nameRole) === hotspotName || model.data(index, ssidRole) === hotspotName)) {
            return false;
        }
        return active === wantActive;
    }

    KItemModels.KSortFilterProxyModel {
        id: activeWifiModel
        sourceModel: appletModel
        filterRowCallback: (row, parent) => net.wirelessRow(appletModel, row, parent, true)
    }
    KItemModels.KSortFilterProxyModel {
        id: otherWifiModel
        sourceModel: appletModel
        filterRowCallback: (row, parent) => net.wirelessRow(appletModel, row, parent, false)
    }

    Timer {
        interval: 10200
        repeat: true
        triggeredOnStart: true
        running: net.listVisible && net.wifiEnabled && !net.airplane
        onTriggered: handler.requestScan()
    }
}
