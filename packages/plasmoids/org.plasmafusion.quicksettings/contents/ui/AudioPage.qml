// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

import "components"
import "components/Icons.js" as Icons

// Audio output chooser opened from the chevron next to the volume slider.
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property real listMaxHeight: metrics.px(230)
    property int initialTab: 0

    signal back()

    readonly property Item firstFocusItem: header.backButton
    readonly property var favorites: backend.favoriteOutputs ?? null
    // The unavailable favorites a pending confirmation would remove. Only their count is shown.
    property var cleanupOffer: null

    // Moves keyboard focus after the cleanup controls change, unless another tab or page is shown.
    // A hidden control keeps its focus, and Return would still press it.
    function focusCleanup(target: Item): void {
        if (page.visible && tabs.currentIndex === 0) {
            const shown = target.visible && target.enabled;
            (shown ? target : outputTab).forceActiveFocus(Qt.TabFocusReason);
        }
    }

    Connections {
        target: page.favorites
        function onShowSound() { tabs.currentIndex = 0; }
    }

    function portIcon(pulseObject) {
        if (!pulseObject || !pulseObject.ports || pulseObject.activePortIndex === undefined) {
            return Icons.speaker + Icons.wave1 + Icons.wave2;
        }
        const port = pulseObject.ports[pulseObject.activePortIndex];
        const name = port ? String(port.name || "") + String(port.description || "") : "";
        return /head(phone|set)/i.test(name) ? Icons.headphones : Icons.speaker + Icons.wave1 + Icons.wave2;
    }

    spacing: metrics.px(12)

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Sound")
        onBack: page.back()
    }
    QQC2.TabBar {
        id: tabs
        Layout.fillWidth: true
        currentIndex: page.initialTab
        onCurrentIndexChanged: page.cleanupOffer = null
        // The bar gives its buttons its content height: 44 px tabs in touch mode (as the
        // clipboard sheet's tabs).
        contentHeight: page.pal.touch ? 44 : Math.max(outputTab.implicitHeight, inputTab.implicitHeight, appsTab.implicitHeight)
        QQC2.TabButton { id: outputTab; text: i18nc("@title:tab", "Output") }
        QQC2.TabButton { id: inputTab; text: i18nc("@title:tab", "Input") }
        QQC2.TabButton { id: appsTab; text: i18nc("@title:tab", "Applications") }
    }

    FText {
        objectName: "favorite-output-hint"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        color: pal.body
        px: 12
        visible: tabs.currentIndex === 0 && text.length > 0
        text: page.favorites ? page.favorites.message : ""
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }
    // A full list may hold only outputs that are gone, which have no row with a star to clear.
    TextButton {
        id: cleanupButton
        objectName: "favorite-output-cleanup"
        Layout.maximumWidth: page.width
        visible: tabs.currentIndex === 0 && !!page.favorites && page.favorites.full
                 && page.favorites.unavailable.length > 0 && !page.cleanupOffer
        pal: page.pal
        metrics: page.metrics
        targetHeight: page.metrics.px(32)
        radius: height / 2
        sidePadding: page.metrics.px(14)
        fill: page.pal.overlay(0.08)
        fontSize: 12.5
        text: i18ncp("@action:button", "Remove %1 unavailable favorite", "Remove %1 unavailable favorites",
                     page.favorites ? page.favorites.unavailable.length : 0)
        onClicked: {
            // Return still reaches a hidden button that kept its focus.
            if (!visible) {
                return;
            }
            page.cleanupOffer = page.favorites.unavailable.slice();
            Qt.callLater(() => page.focusCleanup(cleanupCancel));
        }
        // The last unavailable output came back while the offer had focus.
        onVisibleChanged: {
            if (!visible && activeFocus && !page.cleanupOffer) {
                Qt.callLater(() => {
                    if (cleanupButton.activeFocus && !cleanupButton.visible) {
                        page.focusCleanup(outputTab);
                    }
                });
            }
        }
    }
    FText {
        objectName: "favorite-output-cleanup-question"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        color: pal.body
        px: 12
        visible: tabs.currentIndex === 0 && !!page.cleanupOffer
        text: page.cleanupOffer
            ? i18ncp("@info", "Remove %1 favorite that is not connected? You can star it again later.",
                     "Remove %1 favorites that are not connected? You can star them again later.",
                     page.cleanupOffer.length)
            : ""
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }
    RowLayout {
        objectName: "favorite-output-cleanup-actions"
        Layout.fillWidth: true
        visible: tabs.currentIndex === 0 && !!page.cleanupOffer
        spacing: page.metrics.px(8)
        Item {
            Layout.fillWidth: true
        }
        TextButton {
            id: cleanupCancel
            objectName: "favorite-output-cleanup-cancel"
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            sidePadding: page.metrics.px(14)
            text: i18nc("@action:button", "Cancel")
            onClicked: {
                page.cleanupOffer = null;
                Qt.callLater(() => page.focusCleanup(cleanupButton));
            }
        }
        TextButton {
            objectName: "favorite-output-cleanup-remove"
            pal: page.pal
            metrics: page.metrics
            destructive: true
            targetHeight: page.metrics.px(32)
            sidePadding: page.metrics.px(14)
            text: i18nc("@action:button remove the unavailable favorite outputs", "Remove")
            onClicked: {
                const offered = page.cleanupOffer;
                if (!offered) {
                    return;
                }
                page.cleanupOffer = null;
                page.favorites.removeUnavailable(offered);
                Qt.callLater(() => page.focusCleanup(outputTab));
            }
        }
    }
    ListView {
        id: list
        objectName: "sound-device-list"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.min(contentHeight, page.listMaxHeight)
        Layout.maximumHeight: contentHeight
        visible: tabs.currentIndex !== 2 && count > 0
        clip: true
        spacing: page.metrics.px(2)
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        model: tabs.currentIndex === 1 ? page.backend.audio.sourceModel : page.backend.audio.sinkModel

        delegate: RowLayout {
            id: deviceRow
            required property var model
            required property int index
            readonly property var device: model.PulseObject
            readonly property string key: tabs.currentIndex === 0 && page.favorites
                                          ? page.favorites.starKeyFor(device) : ""
            width: ListView.view.width
            spacing: page.metrics.px(4)
            readonly property bool focused: selection.activeFocus || star.activeFocus
            onFocusedChanged: {
                if (focused) {
                    list.positionViewAtIndex(index, ListView.Contain);
                }
            }

            ListRow {
                id: selection
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                pal: page.pal
                metrics: page.metrics
                text: deviceRow.model.Description || deviceRow.model.Name || ""
                iconPath: tabs.currentIndex === 1 ? Icons.microphone : page.portIcon(deviceRow.device)
                selected: !!(deviceRow.device && deviceRow.device.default)
                status: deviceRow.model.Muted ? i18nc("@info:status", "Muted") : ""
                trailingPath: selected ? Icons.check : ""
                onClicked: {
                    if (page.favorites && tabs.currentIndex === 0) {
                        page.favorites.message = "";
                    }
                    page.backend.audio.setDefault(deviceRow.device);
                }
                // Keep the ports and profiles menu optional when plasma-pa is unavailable.
                hasMenu: deviceMenu.item ? deviceMenu.item.hasContent : false
                menuText: i18nc("@action:button", "Ports and profiles")
                onMenuRequested: from => {
                    if (deviceMenu.item) {
                        deviceMenu.item.visualParent = from;
                        deviceMenu.item.openRelative();
                    }
                }
                Loader {
                    id: deviceMenu
                    source: "AudioDeviceMenu.qml"
                    onLoaded: {
                        item.pulseObject = Qt.binding(() => deviceRow.device);
                        item.cardModel = Qt.binding(() => page.backend.audio.cardModel);
                        item.input = Qt.binding(() => tabs.currentIndex === 1);
                        item.sourceModel = Qt.binding(() => list.model);
                    }
                }
            }
            IconButton {
                id: star
                objectName: "favorite-output-" + deviceRow.index
                // The keyboard ring extends four pixels past the touch target.
                Layout.rightMargin: 4
                Layout.topMargin: 4
                Layout.bottomMargin: 4
                visible: !!page.favorites && deviceRow.key !== ""
                pal: page.pal
                size: page.metrics.px(30)
                iconPath: Icons.star
                iconFillPath: toggleOn ? Icons.star : ""
                toggleOn: !!page.favorites && page.favorites.keys.includes(deviceRow.key)
                text: toggleOn ? i18nc("@action:button", "Remove %1 from favorite outputs", selection.text)
                               : i18nc("@action:button", "Add %1 to favorite outputs", selection.text)
                Accessible.checkable: true
                Accessible.checked: toggleOn
                onClicked: page.favorites.toggle(deviceRow.device)
            }
        }
    }

    FText {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: page.metrics.px(44)
        pal: page.pal
        metrics: page.metrics
        visible: tabs.currentIndex !== 2 && list.count === 0
        horizontalAlignment: Text.AlignHCenter
        color: page.pal.secondary
        text: tabs.currentIndex === 1 ? i18nc("@info", "No input devices found") : i18nc("@info", "No output devices found")
    }
    AudioStreams {
        Layout.fillWidth: true
        visible: tabs.currentIndex === 2
        backend: page.backend
        pal: page.pal
        metrics: page.metrics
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
    RowLayout {
        Layout.fillWidth: true
        Item {
            Layout.fillWidth: true
        }
        TextButton {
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
            text: i18nc("@action:button", "Sound settings")
            onClicked: page.backend.audio.openSettings()
        }
    }
}
