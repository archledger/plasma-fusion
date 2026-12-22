// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "components"
import "components/Icons.js" as Icons

ColumnLayout {
    id: page
    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    signal back()
    signal showDnd()

    readonly property var session: backend.quietSession
    readonly property bool running: !!session && (session.active || session.paused)
    readonly property bool busy: !!session && session.busy
    readonly property Item firstFocusItem: header.backButton
    // The control a keyboard user activated, until its request completes.
    property Item focusOrigin: null
    spacing: metrics.px(12)

    function activated(control: Item): void {
        focusOrigin = control.visualFocus ? control : null;
    }

    // A disabled button hands its focus to an enclosing item, and a hidden one can keep it. The
    // control that made the request gets its focus back, without the ring, when it is enabled
    // again. Any other control holding focus when the reply arrives was chosen by the user (Back,
    // or the page that Back opened).
    function focusMovedFrom(origin: Item): bool {
        const current = Window.window?.activeFocusItem;
        if (!current || current === origin || !current.visible || !current.enabled) {
            return false;
        }
        for (let item = page; item; item = item.parent) {
            if (item === current) {
                return false;
            }
        }
        return true;
    }

    function restoreFocus(): void {
        const origin = focusOrigin;
        if (!origin || busy) {
            return;
        }
        focusOrigin = null;
        // A refused request leaves its control in place. Otherwise the session's next action.
        const button = origin.visible && origin.enabled ? origin : running ? pauseButton : choices.itemAt(0);
        if (button && button.visible && Window.window?.visible && !focusMovedFrom(origin)) {
            // Re-enabling the same button restores focus with a non-keyboard reason.
            button.focus = false;
            button.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    onBusyChanged: if (!busy) Qt.callLater(restoreFocus)

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Quiet Session")
        onBack: page.back()
    }

    component Note: FText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Note {
        objectName: "quiet-status"
        text: {
            if (!page.session) {
                return i18nc("@info", "Quiet Sessions are unavailable.");
            }
            if (page.busy) {
                return i18nc("@info", "Updating notification settings…");
            }
            if (!page.running) {
                return i18nc("@info", "Choose how long to silence notifications. You can pause the timer for a break.");
            }
            if (page.session.untimed) {
                return page.session.paused ? i18nc("@info", "Paused") : i18nc("@info", "Quiet until you end the session");
            }
            const minutes = Math.ceil(page.session.remainingMs / 60000);
            return page.session.paused ? i18nc("@info", "Paused · %1 min left", minutes)
                                       : i18nc("@info", "%1 min left", minutes);
        }
        font.weight: page.running ? Font.DemiBold : Font.Normal
        font.features: { "tnum": 1 }
    }
    Note {
        objectName: "quiet-error"
        visible: text.length > 0
        text: page.session ? page.session.message : ""
        Accessible.role: Accessible.AlertMessage
    }
    // A request kept from a failure, with no session to end: this only returns it.
    TextButton {
        id: releaseButton
        objectName: "quiet-release"
        Layout.fillWidth: true
        visible: !!page.session && !page.running && !!page.session.kept
        enabled: !page.busy
        pal: page.pal
        metrics: page.metrics
        text: i18nc("@action:button quiet session", "Release Earlier Request")
        onClicked: {
            page.activated(releaseButton);
            page.session.end();
            Qt.callLater(page.restoreFocus);
        }
    }
    Note {
        objectName: "quiet-other"
        visible: !!page.session && !page.session.active && !page.busy && page.backend.dnd.active
        text: page.backend.dnd.description
            ? i18nc("@info", "Do Not Disturb is on: %1", page.backend.dnd.description)
            : i18nc("@info", "Do Not Disturb is on.")
        color: page.pal.body
    }
    Repeater {
        id: choices
        model: [30, 60, 240, 0]
        delegate: ListRow {
            id: choice
            required property int modelData
            objectName: "quiet-" + modelData
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: !!page.session && !page.running
            enabled: !page.busy
            pal: page.pal
            metrics: page.metrics
            iconPath: Icons.bellOff
            text: {
                switch (modelData) {
                case 30: return i18nc("@action:button quiet session", "30 minutes");
                case 60: return i18nc("@action:button quiet session", "1 hour");
                case 240: return i18nc("@action:button quiet session", "4 hours");
                default: return i18nc("@action:button quiet session", "Until I end it");
                }
            }
            onClicked: {
                page.activated(choice);
                page.session.start(modelData);
                Qt.callLater(page.restoreFocus);
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: page.metrics.px(12)
        visible: page.running
        TextButton {
            id: pauseButton
            readonly property bool paused: !!page.session && page.session.paused
            objectName: paused ? "quiet-resume" : "quiet-pause"
            Layout.fillWidth: true
            enabled: !page.busy
            pal: page.pal
            metrics: page.metrics
            primary: true
            text: paused ? i18nc("@action:button quiet session", "Resume") : i18nc("@action:button quiet session", "Pause")
            iconPath: paused ? Icons.play : Icons.pause
            onClicked: {
                page.activated(pauseButton);
                if (paused) {
                    page.session.resume();
                } else {
                    page.session.pause();
                }
                Qt.callLater(page.restoreFocus);
            }
        }
        TextButton {
            id: endButton
            objectName: "quiet-end"
            Layout.fillWidth: true
            enabled: !page.busy
            pal: page.pal
            metrics: page.metrics
            text: i18nc("@action:button quiet session", "End")
            onClicked: {
                page.activated(endButton);
                page.session.end();
                Qt.callLater(page.restoreFocus);
            }
        }
    }
    TextButton {
        objectName: "quiet-dnd"
        visible: !page.session || page.session.message !== ""
        pal: page.pal
        metrics: page.metrics
        text: i18nc("@action:button", "Do Not Disturb")
        onClicked: page.showDnd()
    }
    Item { Layout.fillHeight: true }
}
