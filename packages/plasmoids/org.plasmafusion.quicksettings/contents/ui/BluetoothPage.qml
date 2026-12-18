// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import org.kde.kirigami as Kirigami

import "components"
import "components/Icons.js" as Icons

// Bluetooth drill-down: switch, paired devices (click to connect or
// disconnect), pairing and settings links. Same layout as the Wi-Fi panel.
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property real listMaxHeight: metrics.px(230)

    signal back()

    readonly property Item firstFocusItem: header.backButton

    spacing: metrics.px(12)

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Bluetooth")
        hasSwitch: true
        switchChecked: page.backend.bt.enabled
        switchEnabled: page.backend.bt.available
        onBack: page.back()
        onSwitchToggled: on => page.backend.bt.setEnabled(on)
    }

    FText {
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        leftPadding: page.metrics.px(4)
        visible: list.visible
        text: i18nc("@title:group", "Devices").toUpperCase()
        color: page.pal.tertiary
        px: 11
        font.weight: Font.ExtraBold
        font.letterSpacing: page.metrics.font(0.88)
    }

    ListView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.min(contentHeight, page.listMaxHeight)
        Layout.maximumHeight: contentHeight
        visible: page.backend.bt.enabled && count > 0
        clip: true
        spacing: page.metrics.px(2)
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        model: page.backend.bt.enabled ? page.backend.bt.devicesModel : null

        delegate: RowLayout {
            id: deviceItem
            objectName: "bt-device-row"
            required property var model
            required property int index

            readonly property string deviceLabel: String(model.DeviceFullName || model.Name || "")
            readonly property string devUbi: String(model.Ubi || "")
            readonly property string devAddress: String(model.Address
                || (model.Device && typeof model.Device === "object" && model.Device.address) || "")
            readonly property bool connected: !!model.Connected
            readonly property bool busy: !!model.Connecting || !!model.Disconnecting
            readonly property var btAudioInfo: {
                if (!connected || !page.backend || !page.backend.btAudio) {
                    return null;
                }
                if (typeof page.backend.btAudio.infoForDevice !== "function") {
                    return null;
                }
                return page.backend.btAudio.infoForDevice(devUbi, devAddress);
            }
            readonly property string codecLabel: (btAudioInfo && btAudioInfo.hasCard && btAudioInfo.codecLabel)
                ? String(btAudioInfo.codecLabel)
                : ""
            readonly property bool showCodecBadge: codecLabel.length > 0
            readonly property bool showLockButton: !!(btAudioInfo && btAudioInfo.hasCard && btAudioInfo.canLockA2dp)
            readonly property bool a2dpLocked: !!(btAudioInfo && btAudioInfo.locked)
            readonly property bool isHfp: !!(btAudioInfo && btAudioInfo.isHfp)
            readonly property string statusText: {
                if (model.Connecting) {
                    return i18nc("@info:status", "Connecting…");
                }
                if (model.Disconnecting) {
                    return i18nc("@info:status", "Disconnecting…");
                }
                if (model.Connected) {
                    return model.Battery
                        ? i18nc("@info:status %1 battery percent", "Connected · %1%", model.Battery.percentage)
                        : i18nc("@info:status", "Connected");
                }
                return "";
            }
            readonly property bool hasSubline: statusText.length > 0 || showCodecBadge

            width: ListView.view ? ListView.view.width : implicitWidth
            spacing: showLockButton ? page.metrics.px(4) : 0

            T.AbstractButton {
                id: deviceButton
                objectName: "bt-device-button"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                implicitHeight: Math.max(page.metrics.px(deviceItem.hasSubline ? 48 : 44),
                                         rowContent.implicitHeight + page.metrics.px(10),
                                         page.pal.touch ? 44 : 0)
                focusPolicy: Qt.TabFocus
                hoverEnabled: true
                text: deviceItem.deviceLabel
                Accessible.name: deviceItem.deviceLabel
                Accessible.description: deviceItem.showCodecBadge
                    ? (deviceItem.statusText.length > 0
                        ? deviceItem.statusText + " · " + deviceItem.codecLabel
                        : deviceItem.codecLabel)
                    : deviceItem.statusText
                Accessible.role: Accessible.Button
                Keys.onReturnPressed: deviceButton.clicked()
                Keys.onEnterPressed: deviceButton.clicked()
                onClicked: page.backend.bt.toggleDevice(deviceItem.model.Device, deviceItem.devUbi, deviceItem.connected)

                background: Rectangle {
                    radius: 10
                    color: deviceButton.down ? page.pal.overlay(0.1)
                         : (deviceButton.hovered || deviceItem.connected ? page.pal.overlay(0.06) : "transparent")
                    FocusRing {
                        anchors.margins: -2
                        baseRadius: 10
                        ringColor: page.pal.focus
                        shown: deviceButton.visualFocus
                    }
                }

                contentItem: RowLayout {
                    id: rowContent
                    spacing: page.metrics.px(10)

                    Kirigami.Icon {
                        Layout.leftMargin: page.metrics.px(10)
                        Layout.preferredWidth: page.metrics.px(20)
                        Layout.preferredHeight: page.metrics.px(20)
                        source: deviceItem.model.Icon || "preferences-system-bluetooth"
                        color: page.pal.text
                        isMask: true
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: page.metrics.px(2)

                        FText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            pal: page.pal
                            metrics: page.metrics
                            text: deviceItem.deviceLabel
                            font.weight: Font.Bold
                        }

                        RowLayout {
                            visible: deviceItem.hasSubline
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: page.metrics.px(6)

                            FText {
                                visible: deviceItem.statusText.length > 0
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.maximumWidth: implicitWidth
                                pal: page.pal
                                metrics: page.metrics
                                text: deviceItem.statusText
                                color: page.pal.secondary
                                px: 11.5
                                font.features: ({ "tnum": 1 })
                                opacity: deviceItem.busy ? 0.7 : 1
                            }

                            Rectangle {
                                id: codecBadge
                                objectName: "bt-codec-badge"
                                visible: deviceItem.showCodecBadge
                                Accessible.ignored: true
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: Math.min(badgeLabel.implicitWidth + page.metrics.px(10), page.metrics.px(88))
                                Layout.minimumWidth: 0
                                Layout.preferredHeight: badgeLabel.implicitHeight + page.metrics.px(3)
                                radius: height / 2
                                border.width: page.metrics.hairline
                                color: deviceItem.isHfp
                                    ? page.pal.alpha(page.pal.warning, page.pal.dark ? 0.18 : 0.14)
                                    : (deviceItem.a2dpLocked
                                        ? page.pal.alpha(page.pal.accentSoft, page.pal.dark ? 0.20 : 0.14)
                                        : page.pal.overlay(page.pal.dark ? 0.10 : 0.07))
                                border.color: deviceItem.isHfp
                                    ? page.pal.alpha(page.pal.warning, page.pal.dark ? 0.42 : 0.32)
                                    : (deviceItem.a2dpLocked
                                        ? page.pal.alpha(page.pal.accentSoft, page.pal.dark ? 0.45 : 0.35)
                                        : page.pal.borderSubtle)

                                FText {
                                    id: badgeLabel
                                    objectName: "bt-codec-label"
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, Math.max(0, codecBadge.width - page.metrics.px(10)))
                                    pal: page.pal
                                    metrics: page.metrics
                                    px: 10
                                    font.weight: Font.Bold
                                    horizontalAlignment: Text.AlignHCenter
                                    color: deviceItem.isHfp
                                        ? page.pal.warning
                                        : (deviceItem.a2dpLocked ? page.pal.activeCardText : page.pal.body)
                                    text: deviceItem.codecLabel
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                            }
                        }
                    }

                    LineIcon {
                        Layout.rightMargin: page.metrics.px(10)
                        visible: deviceItem.connected
                        size: page.metrics.px(16)
                        path: Icons.check
                        color: page.pal.accentSoft
                    }

                    Item {
                        Layout.preferredWidth: 0
                        Layout.rightMargin: deviceItem.connected ? 0 : page.metrics.px(10)
                    }
                }
            }

            IconButton {
                id: lockButton
                objectName: "bt-a2dp-lock"
                visible: deviceItem.showLockButton
                Layout.alignment: Qt.AlignVCenter
                pal: page.pal
                size: page.metrics.px(30)
                iconSize: page.metrics.px(15)
                iconPath: Icons.lock
                toggleOn: deviceItem.a2dpLocked
                text: deviceItem.a2dpLocked
                    ? i18nc("@action:button", "Unlock high-quality audio (A2DP)")
                    : i18nc("@action:button", "Lock high-quality audio (A2DP)")
                Accessible.name: deviceItem.showLockButton && deviceItem.deviceLabel.length > 0
                    ? (deviceItem.a2dpLocked
                        ? i18nc("@action:button %1 device name", "Unlock high-quality audio (A2DP) for %1", deviceItem.deviceLabel)
                        : i18nc("@action:button %1 device name", "Lock high-quality audio (A2DP) for %1", deviceItem.deviceLabel))
                    : text
                Accessible.role: Accessible.CheckBox
                Accessible.checkable: true
                Accessible.checked: toggleOn
                toolTip: deviceItem.a2dpLocked
                    ? i18nc("@info:tooltip", "A2DP locked — click to allow headset mic")
                    : i18nc("@info:tooltip", "Lock high-quality audio (A2DP)")
                onClicked: {
                    if (page.backend && page.backend.btAudio && typeof page.backend.btAudio.toggleA2dpLock === "function") {
                        page.backend.btAudio.toggleA2dpLock(deviceItem.devUbi, deviceItem.devAddress);
                    }
                }
            }
        }
    }

    FText {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: page.metrics.px(44)
        pal: page.pal
        metrics: page.metrics
        visible: !list.visible
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: page.pal.secondary
        text: {
            if (!page.backend.bt.available) {
                return i18nc("@info", "No Bluetooth adapter found");
            }
            if (!page.backend.bt.enabled) {
                return i18nc("@info", "Bluetooth is off");
            }
            return i18nc("@info", "No paired devices");
        }
    }

    Item {
        Layout.fillHeight: true
        visible: list.visible
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        color: page.pal.overlay(0.08)
    }
    GridLayout {
        id: footer
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        readonly property bool stacked: pairButton.implicitWidth + settingsButton.implicitWidth + 2 * columnSpacing > page.width
        columns: stacked ? 2 : 3
        columnSpacing: page.metrics.px(8)
        rowSpacing: page.metrics.px(6)

        TextButton {
            id: pairButton
            Layout.row: 0
            Layout.column: 0
            Layout.columnSpan: footer.stacked ? 2 : 1
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            sidePadding: 0
            fill: "transparent"
            textColor: page.pal.link
            fontSize: 12.5
            enabled: page.backend.bt.enabled
            text: i18nc("@action:button", "Pair a new device…")
            onClicked: page.backend.bt.pairNew()
        }
        Item {
            Layout.row: footer.stacked ? 1 : 0
            Layout.column: footer.stacked ? 0 : 1
            Layout.fillWidth: true
        }
        TextButton {
            id: settingsButton
            Layout.row: footer.stacked ? 1 : 0
            Layout.column: footer.stacked ? 1 : 2
            Layout.alignment: Qt.AlignRight
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            radius: height / 2
            sidePadding: page.metrics.px(14)
            fill: page.pal.overlay(0.08)
            fontSize: 12.5
            iconPath: Icons.settingsSmall
            text: i18nc("@action:button", "Bluetooth settings")
            onClicked: page.backend.bt.openSettings()
        }
    }
}
