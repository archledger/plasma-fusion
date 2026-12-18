// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import "components"
import "components/Icons.js" as Icons

// VPN & Tailscale exit-node drill-down: NetworkManager VPN / WireGuard profiles on top,
// optional Tailscale exit-node selector below when the local Tailscale daemon is running,
// and a responsive 2-gap footer linking to Network settings.
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool tablet: false
    property real pageWidth: 324

    signal back()
    signal backRequested()

    readonly property Item firstFocusItem: header.backButton
    readonly property real effectiveWidth: width > 0 ? width : pageWidth
    readonly property bool touchTarget: pal.touch || tablet

    readonly property var net: page.backend && page.backend.net ? page.backend.net : null
    readonly property var ts: page.backend && page.backend.tailscale ? page.backend.tailscale : null
    readonly property bool tailscaleAvailable: Boolean(ts && ts.available)
    readonly property var vpnModel: net && net.vpnModel ? net.vpnModel : null
    readonly property var exitNodes: tailscaleAvailable && ts && Array.isArray(ts.exitNodes) ? ts.exitNodes : []

    // plasma-nm enums (org.kde.plasma.networkmanagement Enums)
    readonly property int stateActivating: 1
    readonly property int stateActivated: 2
    readonly property int stateDeactivating: 3
    readonly property int stateDeactivated: 4

    implicitWidth: pageWidth
    spacing: metrics.px(12)

    function formatNodeStatus(online: bool, location: string): string {
        if (!online) {
            return i18nc("@info:status Tailscale exit node", "Offline");
        }
        if (!location) {
            return "";
        }
        // Cap long peer location strings so ListRow's unconstrained status label stays inside
        // 324 px pop-ups without squeezing or overflowing the row.
        return location.length > 26 ? location.slice(0, 25).trim() + "…" : location;
    }

    // ---------------------------------------------------------------- header
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: page.metrics.px(8)

        PageHeader {
            id: header
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title", "VPN")
            onBack: {
                page.back();
                page.backRequested();
            }
        }

        IconButton {
            id: refreshButton
            objectName: "vpn-tailscale-refresh"
            visible: page.tailscaleAvailable
            enabled: page.ts !== null && !Boolean(page.ts.busy)
            pal: page.pal
            size: 32
            iconSize: 15
            hitSize: page.touchTarget ? 44 : 0
            fill: page.pal.overlay(0.08)
            iconPath: Icons.rotate
            text: i18nc("@action:button", "Refresh Tailscale exit nodes")
            onClicked: {
                if (page.ts && typeof page.ts.refresh === "function") {
                    page.ts.refresh();
                }
            }
        }
    }

    // ---------------------------------------------------------------- NetworkManager VPN & WireGuard
    ColumnLayout {
        id: nmSection
        objectName: "vpn-nm-section"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: vpnRepeater.count > 0
        spacing: page.metrics.px(4)

        FText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            leftPadding: page.metrics.px(4)
            text: i18nc("@title:group", "VPN connections")
            color: page.pal.tertiary
            px: 11
            font.weight: Font.ExtraBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: page.metrics.font(0.88)
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: page.metrics.px(2)

            Repeater {
                id: vpnRepeater
                model: page.vpnModel

                delegate: ListRow {
                    id: vpnRow
                    required property var model
                    required property int index

                    readonly property int state: Number(vpnRow.model.ConnectionState || 0)
                    readonly property bool connected: vpnRow.state === page.stateActivated
                    readonly property bool connecting: vpnRow.state === page.stateActivating
                    // A slow shutdown waits so a click does not start a competing activation.
                    readonly property bool disconnecting: vpnRow.state === page.stateDeactivating

                    objectName: "vpn-nm-row-" + vpnRow.index
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: page.effectiveWidth
                    Layout.minimumHeight: page.touchTarget ? 44 : 0
                    enabled: !vpnRow.disconnecting
                    pal: page.pal
                    metrics: page.metrics
                    text: String(vpnRow.model.Name || "")
                    iconPath: Icons.shield
                    selected: vpnRow.connected
                    busy: vpnRow.connecting || vpnRow.disconnecting
                    status: vpnRow.connected ? i18nc("@info:status VPN", "Connected")
                          : vpnRow.connecting ? i18nc("@info:status VPN", "Connecting…")
                          : vpnRow.disconnecting ? i18nc("@info:status VPN", "Disconnecting…") : ""
                    trailingPath: vpnRow.connected ? Icons.check : ""
                    Accessible.description: vpnRow.connected || vpnRow.connecting
                        ? i18nc("@info:tooltip", "Click to disconnect")
                        : i18nc("@info:tooltip", "Click to connect")
                    onClicked: {
                        if (!page.net) {
                            return;
                        }
                        const connPath = String(vpnRow.model.ConnectionPath || "");
                        const devPath = String(vpnRow.model.DevicePath || "");
                        const specPath = String(vpnRow.model.SpecificPath || "");
                        if (vpnRow.connected || vpnRow.connecting) {
                            if (typeof page.net.deactivate === "function") {
                                page.net.deactivate(connPath, devPath);
                            }
                        } else if (typeof page.net.activateVpn === "function") {
                            page.net.activateVpn(connPath, devPath, specPath);
                        } else if (typeof page.net.activate === "function") {
                            page.net.activate(connPath, devPath, specPath);
                        }
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------------- Tailscale exit nodes
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        visible: nmSection.visible && tailscaleSection.visible
        color: page.pal.overlay(0.08)
    }

    ColumnLayout {
        id: tailscaleSection
        objectName: "vpn-tailscale-section"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: page.tailscaleAvailable
        spacing: page.metrics.px(4)

        FText {
            objectName: "vpn-tailscale-heading"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            leftPadding: page.metrics.px(4)
            text: i18nc("@title:group", "Tailscale exit node")
            color: page.pal.tertiary
            px: 11
            font.weight: Font.ExtraBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: page.metrics.font(0.88)
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: page.metrics.px(2)

            ListRow {
                id: directRow
                objectName: "vpn-tailscale-none"
                readonly property bool isDirect: page.ts !== null && String(page.ts.activeExitNodeId || "") === ""

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.maximumWidth: page.effectiveWidth
                Layout.minimumHeight: page.touchTarget ? 44 : 0
                pal: page.pal
                metrics: page.metrics
                text: i18nc("@option:radio Tailscale exit node", "None (direct)")
                iconPath: Icons.shield
                selected: directRow.isDirect
                busy: page.ts !== null && Boolean(page.ts.busy)
                enabled: page.ts !== null && !Boolean(page.ts.busy)
                trailingPath: directRow.isDirect ? Icons.check : ""
                Accessible.role: Accessible.RadioButton
                Accessible.checkable: true
                Accessible.checked: directRow.isDirect
                onClicked: {
                    if (page.ts && typeof page.ts.selectExitNode === "function") {
                        page.ts.selectExitNode("");
                    }
                }
            }

            Repeater {
                id: tailscaleRepeater
                model: page.exitNodes

                delegate: ListRow {
                    id: exitRow
                    required property var modelData
                    required property int index

                    readonly property bool nodeActive: Boolean(exitRow.modelData && exitRow.modelData.active)
                    readonly property bool nodeOnline: Boolean(exitRow.modelData && exitRow.modelData.online)
                    readonly property string nodeName: exitRow.modelData && exitRow.modelData.name
                        ? String(exitRow.modelData.name) : ""
                    readonly property string nodeTarget: exitRow.modelData && exitRow.modelData.target
                        ? String(exitRow.modelData.target) : ""
                    readonly property string nodeLocation: exitRow.modelData && exitRow.modelData.location
                        ? String(exitRow.modelData.location) : ""

                    objectName: "vpn-tailscale-node-" + exitRow.index
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: page.effectiveWidth
                    Layout.minimumHeight: page.touchTarget ? 44 : 0
                    pal: page.pal
                    metrics: page.metrics
                    text: exitRow.nodeName
                    iconPath: Icons.shield
                    selected: exitRow.nodeActive
                    busy: page.ts !== null && Boolean(page.ts.busy)
                    enabled: (exitRow.nodeOnline || exitRow.nodeActive) && page.ts !== null && !Boolean(page.ts.busy)
                    opacity: enabled ? 1 : 0.55
                    status: page.formatNodeStatus(exitRow.nodeOnline, exitRow.nodeLocation)
                    trailingPath: exitRow.nodeActive ? Icons.check : ""
                    Accessible.role: Accessible.RadioButton
                    Accessible.checkable: true
                    Accessible.checked: exitRow.nodeActive
                    Accessible.description: exitRow.nodeOnline
                        ? exitRow.nodeLocation
                        : i18nc("@info:status Tailscale exit node", "Offline")
                    onClicked: {
                        if (page.ts && typeof page.ts.selectExitNode === "function" && exitRow.nodeTarget.length > 0) {
                            page.ts.selectExitNode(exitRow.nodeTarget);
                        }
                    }
                }
            }

            FText {
                objectName: "vpn-tailscale-empty"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: page.metrics.px(10)
                Layout.rightMargin: page.metrics.px(10)
                Layout.topMargin: page.metrics.px(4)
                visible: page.exitNodes.length === 0
                pal: page.pal
                metrics: page.metrics
                px: 11.5
                color: page.pal.secondary
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                text: i18nc("@info", "No exit nodes advertised on this tailnet.")
            }
        }

        Rectangle {
            id: tailscaleHintCard
            objectName: "vpn-tailscale-hint"
            readonly property bool isOperatorHint: page.ts !== null && Boolean(page.ts.needsOperator)
            readonly property string rawError: page.ts !== null ? String(page.ts.errorText || "") : ""

            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.topMargin: page.metrics.px(4)
            visible: tailscaleHintCard.isOperatorHint || tailscaleHintCard.rawError.length > 0
            implicitHeight: hintText.implicitHeight + page.metrics.px(16)
            radius: 12
            color: tailscaleHintCard.isOperatorHint
                ? page.pal.alpha(page.pal.warning, page.pal.dark ? 0.14 : 0.12)
                : page.pal.alpha(page.pal.danger, page.pal.dark ? 0.14 : 0.12)
            border.width: page.metrics.hairline
            border.color: tailscaleHintCard.isOperatorHint
                ? page.pal.alpha(page.pal.warning, page.pal.dark ? 0.30 : 0.28)
                : page.pal.alpha(page.pal.danger, page.pal.dark ? 0.30 : 0.28)

            FText {
                id: hintText
                objectName: "vpn-tailscale-hint-text"
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: page.metrics.px(10)
                    rightMargin: page.metrics.px(10)
                }
                pal: page.pal
                metrics: page.metrics
                px: 11.5
                color: tailscaleHintCard.isOperatorHint ? page.pal.body : page.pal.danger
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                Accessible.role: Accessible.AlertMessage
                Accessible.name: text
                text: tailscaleHintCard.isOperatorHint
                    ? i18nc("@info", "Run “sudo tailscale set --operator=$USER” once in a terminal to switch exit nodes without root.")
                    : tailscaleHintCard.rawError
            }
        }
    }

    // ---------------------------------------------------------------- empty state
    FText {
        objectName: "vpn-empty-state"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: page.metrics.px(44)
        visible: !nmSection.visible && !tailscaleSection.visible
        pal: page.pal
        metrics: page.metrics
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        color: page.pal.secondary
        text: i18nc("@info", "No VPN connections configured")
    }

    Item {
        Layout.fillHeight: true
        visible: nmSection.visible || tailscaleSection.visible
    }

    // ---------------------------------------------------------------- footer
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        color: page.pal.overlay(0.08)
    }

    GridLayout {
        id: footer
        objectName: "vpn-footer"
        readonly property bool stacked: settingsButton.implicitWidth + 2 * columnSpacing > page.effectiveWidth
        Layout.fillWidth: !stacked
        Layout.alignment: stacked ? Qt.AlignRight : Qt.AlignLeft
        Layout.minimumWidth: 0
        Layout.maximumWidth: page.effectiveWidth
        columns: stacked ? 1 : 2
        columnSpacing: page.metrics.px(8)
        rowSpacing: page.metrics.px(6)

        Item {
            visible: !footer.stacked
            Layout.row: 0
            Layout.column: 0
            Layout.fillWidth: true
        }

        TextButton {
            id: settingsButton
            objectName: "vpn-network-settings"
            Layout.row: 0
            Layout.column: footer.stacked ? 0 : 1
            Layout.alignment: Qt.AlignRight
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.effectiveWidth
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.touchTarget ? Math.max(44, page.metrics.px(32)) : page.metrics.px(32)
            sidePadding: page.metrics.px(14)
            fill: page.pal.overlay(0.08)
            fontSize: 12.5
            iconPath: Icons.settingsSmall
            text: i18nc("@action:button", "Network settings…")
            onClicked: {
                if (page.net && typeof page.net.openSettings === "function") {
                    page.net.openSettings();
                }
            }
        }
    }
}
