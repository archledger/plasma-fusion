// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtCore
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCMUtils

import "../code/chips.js" as Chips

// The capsule's panel (LiveChips board, the Popups board's frame): "In use", a row for each app,
// login or paired phone, with the action the source offers (Mute, Focus/Close, Stop sharing, End,
// Disconnect), and Application permissions when that settings page is installed (flatpak-kcm).
// Rows at least 48 px, radius 12; a 30 px badge in the kind's tint with its glyph; the name in
// 800, the kind under it in 11.5 px; buttons 28 px high.
Item {
    id: panel

    // Debug output for tests: QT_LOGGING_RULES="org.plasmafusion.livechips.debug=true".
    LoggingCategory {
        id: log
        name: "org.plasmafusion.livechips"
        defaultLogLevel: LoggingCategory.Warning
    }

    required property FusionMetrics metrics
    required property bool dark
    // [{ name, muted, setMuted() }]
    required property var microphoneApps
    // apps reading a camera ([string] or [{ name, pid, appId, camera, source, canFocus, canClose }]),
    // else the cameras' names
    required property var cameraApps
    required property var cameraNames
    required property bool cameraInUse
    // the portal's sessions, [{ key, kind, app, window, input }]
    required property var portalSessions
    // remote logins, [{ id, user, host, service, tty, type, leader, uid, ssh, since }]
    required property var logins
    // paired-phone batteries, [{ name, percent, charging, source }]
    property var phoneBatteries: []
    // Session id currently awaiting a second click to confirm SSH disconnect, or "".
    property string pendingDisconnectId: ""

    // Shown as the capsule's tooltip on hover (main.qml), not as its pop-up.
    property bool hover: false

    signal endSession(string key)
    signal focusCamera(var reader)
    signal closeCamera(var reader)
    signal disconnectSession(string sessionId)
    signal cancelDisconnect()
    signal closeRequested()

    // Test hook: the rows and their buttons on the screen, once the panel's window shows and has
    // settled (a pop-up learns its place after it is first shown).
    readonly property bool shown: Window.window !== null && Window.window.visible
    onShownChanged: {
        if (shown) {
            panelReport.restart();
        } else if (panel.pendingDisconnectId !== "") {
            panel.cancelDisconnect();
        }
    }
    onRowsChanged: if (shown) panelReport.restart()
    onHeightChanged: if (shown) panelReport.restart()
    Connections {
        target: panel.Window.window
        function onXChanged() { if (panel.shown) panelReport.restart(); }
        function onYChanged() { if (panel.shown) panelReport.restart(); }
    }
    Timer {
        id: panelReport
        interval: 600
        onTriggered: {
            if (!panel.shown) {
                return;
            }
            const parts = [];
            for (let i = 0; i < rowRepeater.count; ++i) {
                const row = rowRepeater.itemAt(i);
                if (!row) {
                    continue;
                }
                const b = row.button;
                const g = b.mapToGlobal(b.width / 2, b.height / 2);
                parts.push(row.modelData.kind + " " + JSON.stringify(row.modelData.title) + (b.visible ? " " + JSON.stringify(row.modelData.action)
                           + " at " + Math.round(g.x) + "," + Math.round(g.y) : ""));
            }
            console.debug(log, "livechips: " + (panel.hover ? "hover panel " : "panel ") + parts.join("; "));
        }
    }

    readonly property color ink: Kirigami.Theme.textColor
    readonly property color dim: Kirigami.Theme.disabledTextColor
    readonly property bool permissionsInstalled: String(StandardPaths.locate(StandardPaths.ApplicationsLocation, "kcm_app-permissions.desktop")) !== ""

    // The rows in the board's order: what records or sees first, then who controls or signed in,
    // then paired phones reporting battery.
    readonly property var rows: {
        const out = [];
        for (const app of microphoneApps) {
            out.push({
                kind: "microphone", tintKind: "microphone", glyphTone: "microphone",
                title: app.name || i18nc("@info an unnamed app", "An app"),
                subtitle: app.muted ? i18nc("@info the app's microphone stream", "Microphone, muted") : i18nc("@info", "Microphone"),
                action: app.muted ? i18nc("@action:button", "Unmute") : i18nc("@action:button", "Mute"),
                run: () => app.setMuted(!app.muted),
                secondaryAction: "", secondaryRun: null
            });
        }
        if (cameraInUse) {
            if (cameraApps.length > 0) {
                for (const entry of cameraApps) {
                    if (entry && typeof entry === "object") {
                        const title = entry.name || entry.camera || i18nc("@info", "A camera");
                        const subtitle = (entry.name && entry.camera && entry.camera !== entry.name)
                            ? i18nc("@info %1 camera label", "Camera · %1", entry.camera)
                            : (entry.name ? i18nc("@info", "Camera") : i18nc("@info a camera", "In use"));
                        out.push({
                            kind: "camera", tintKind: "camera", glyphTone: "camera",
                            title: title,
                            subtitle: subtitle,
                            action: entry.canFocus ? i18nc("@action:button", "Focus") : "",
                            run: entry.canFocus ? () => panel.focusCamera(entry) : null,
                            secondaryAction: entry.canClose ? i18nc("@action:button", "Close") : "",
                            secondaryRun: entry.canClose ? () => panel.closeCamera(entry) : null
                        });
                    } else {
                        out.push({
                            kind: "camera", tintKind: "camera", glyphTone: "camera",
                            title: String(entry || i18nc("@info", "A camera")),
                            subtitle: i18nc("@info", "Camera"),
                            action: "", run: null,
                            secondaryAction: "", secondaryRun: null
                        });
                    }
                }
            } else {
                const list = cameraNames.length > 0 ? cameraNames : [i18nc("@info", "A camera")];
                for (const name of list) {
                    out.push({
                        kind: "camera", tintKind: "camera", glyphTone: "camera",
                        title: name,
                        subtitle: i18nc("@info a camera", "In use"),
                        action: "", run: null,
                        secondaryAction: "", secondaryRun: null
                    });
                }
            }
        }
        for (const s of portalSessions) {
            if (s.kind !== "screen") {
                continue;
            }
            out.push({
                kind: "screen", tintKind: "screen", glyphTone: "screen",
                title: s.app || i18nc("@info an unnamed app", "An app"),
                subtitle: s.window ? i18nc("@info", "Sharing a window") : i18nc("@info", "Sharing the screen"),
                action: i18nc("@action:button", "Stop sharing"),
                run: () => panel.endSession(s.key),
                secondaryAction: "", secondaryRun: null
            });
        }
        for (const s of portalSessions) {
            if (s.kind !== "remote") {
                continue;
            }
            out.push({
                kind: "remote", tintKind: "remote", glyphTone: "remote",
                title: s.app || i18nc("@info an unnamed app", "An app"),
                subtitle: s.input ? i18nc("@info", "Controls the pointer and keys") : i18nc("@info", "Sees the screen"),
                action: i18nc("@action:button", "End"),
                run: () => panel.endSession(s.key),
                secondaryAction: "", secondaryRun: null
            });
        }
        for (const l of logins) {
            const since = Qt.locale().toString(new Date(l.since), Qt.locale().timeFormat(Locale.ShortFormat));
            const baseSub = l.ssh ? i18nc("@info %1 a time of day", "Signed in over SSH since %1", since)
                                  : i18nc("@info %1 a time of day", "Signed in remotely since %1", since);
            const detail = Chips.remoteLoginDetail(l);
            const subtitle = detail !== "" ? i18nc("@info %1 login summary, %2 session details", "%1 · %2", baseSub, detail) : baseSub;
            const sessionId = String(l.id || "");
            const canDisconnect = Chips.isValidSessionId(sessionId);
            const confirming = canDisconnect && panel.pendingDisconnectId === sessionId;
            out.push({
                kind: "ssh", tintKind: "ssh", glyphTone: "ssh",
                title: l.host !== "" ? i18nc("@info %1 user, %2 host", "%1 from %2", l.user, l.host) : l.user,
                subtitle: subtitle,
                action: confirming ? i18nc("@action:button", "Confirm?")
                      : (canDisconnect ? i18nc("@action:button", "Disconnect") : ""),
                run: canDisconnect ? () => panel.disconnectSession(sessionId) : null,
                secondaryAction: confirming ? i18nc("@action:button", "Cancel") : "",
                secondaryRun: confirming ? () => panel.cancelDisconnect() : null
            });
        }
        for (const p of (phoneBatteries || [])) {
            const charging = p.charging === true;
            const low = !charging && p.percent <= 15;
            out.push({
                kind: "phone",
                tintKind: charging ? "phoneCharging" : (low ? "recording" : ""),
                glyphTone: charging ? "camera" : (low ? "remote" : ""),
                title: p.name || i18nc("@info a paired phone", "Phone"),
                subtitle: charging ? i18nc("@info %1 battery percent", "Charging · %1%", p.percent)
                                   : i18nc("@info %1 battery percent", "Phone battery · %1%", p.percent),
                action: "", run: null,
                secondaryAction: "", secondaryRun: null
            });
        }
        return out;
    }

    function glyphColor(kind: string): color {
        switch (kind) {
        case "microphone": return Kirigami.Theme.neutralTextColor;
        case "camera": return Kirigami.Theme.positiveTextColor;
        case "screen": return Kirigami.Theme.visitedLinkColor;
        case "remote": return Kirigami.Theme.negativeTextColor;
        case "ssh": return Kirigami.Theme.linkColor;
        }
        return ink;
    }

    // Plasma's tooltip sizes mainItem from its implicit size, not Layout attached hints.
    // Keep hover and click at the same content width instead of squeezing the app names.
    implicitWidth: metrics.px(328)
    implicitHeight: content.implicitHeight
    Layout.preferredWidth: implicitWidth
    Layout.minimumWidth: implicitWidth

    ColumnLayout {
        id: content
        anchors.fill: parent
        spacing: panel.metrics.px(10)

        Text {
            Layout.fillWidth: true
            text: i18nc("@title the live chips' panel", "In use")
            color: panel.ink
            font.family: panel.metrics.family
            font.weight: Font.ExtraBold
            font.pixelSize: panel.metrics.font(16)
            Accessible.role: Accessible.Heading
        }

        Repeater {
            id: rowRepeater
            model: panel.rows
            delegate: Rectangle {
                id: rowItem
                required property var modelData
                readonly property Item button: actionButton
                readonly property Item secondaryButton: secondaryActionButton
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(panel.metrics.px(48),
                                                details.implicitHeight + panel.metrics.px(12))
                radius: 12
                color: Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b, 0.06)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: panel.metrics.px(10)
                    anchors.rightMargin: panel.metrics.px(10)
                    spacing: panel.metrics.px(10)

                    Rectangle {
                        Layout.preferredWidth: panel.metrics.px(30)
                        Layout.preferredHeight: panel.metrics.px(30)
                        radius: width / 2
                        color: {
                            const t = rowItem.modelData.tintKind !== "" ? Chips.tint(rowItem.modelData.tintKind, panel.dark) : null;
                            return t ? Qt.rgba(t.r, t.g, t.b, t.a) : Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b, 0.10);
                        }
                        LineIcon {
                            anchors.centerIn: parent
                            path: Chips.GLYPHS[rowItem.modelData.kind]
                            color: panel.glyphColor(rowItem.modelData.glyphTone)
                            size: panel.metrics.px(16)
                        }
                    }
                    // Names come from other apps, logins and paired devices: shown as plain text,
                    // never read as markup.
                    ColumnLayout {
                        id: details
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            text: rowItem.modelData.title
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: panel.ink
                            font.family: panel.metrics.family
                            font.weight: Font.ExtraBold
                            font.pixelSize: panel.metrics.font(16)
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: rowItem.modelData.subtitle
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: panel.dim
                            font.family: panel.metrics.family
                            font.pixelSize: panel.metrics.font(11.5)
                            font.features: { "tnum": 1 }
                        }
                    }
                    RowLayout {
                        spacing: panel.metrics.px(6)
                        visible: rowItem.modelData.action !== "" || rowItem.modelData.secondaryAction !== ""

                        Rectangle {
                            id: actionButton
                            visible: rowItem.modelData.action !== ""
                            Layout.preferredHeight: panel.metrics.px(28)
                            Layout.preferredWidth: actionLabel.implicitWidth + panel.metrics.px(20)
                            radius: height / 2
                            color: Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b, actionArea.containsPress ? 0.2 : actionArea.containsMouse ? 0.16 : 0.12)
                            activeFocusOnTab: visible
                            Accessible.role: Accessible.Button
                            Accessible.name: i18nc("@action:button %1 the action, %2 the app", "%1 %2", rowItem.modelData.action, rowItem.modelData.title)
                            Accessible.onPressAction: if (rowItem.modelData.run) rowItem.modelData.run()
                            Keys.onSpacePressed: if (rowItem.modelData.run) rowItem.modelData.run()
                            Keys.onReturnPressed: if (rowItem.modelData.run) rowItem.modelData.run()
                            Keys.onEnterPressed: if (rowItem.modelData.run) rowItem.modelData.run()
                            Text {
                                id: actionLabel
                                anchors.centerIn: parent
                                text: rowItem.modelData.action
                                color: panel.ink
                                font.family: panel.metrics.family
                                font.weight: Font.Bold
                                font.pixelSize: panel.metrics.font(12)
                            }
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: -2
                                radius: height / 2
                                visible: actionButton.activeFocus
                                color: "transparent"
                                border.width: 2
                                border.color: Kirigami.Theme.focusColor
                            }
                            MouseArea {
                                id: actionArea
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: if (rowItem.modelData.run) rowItem.modelData.run()
                            }
                        }

                        Rectangle {
                            id: secondaryActionButton
                            visible: rowItem.modelData.secondaryAction !== ""
                            Layout.preferredHeight: panel.metrics.px(28)
                            Layout.preferredWidth: secondaryActionLabel.implicitWidth + panel.metrics.px(20)
                            radius: height / 2
                            color: Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b,
                                           secondaryActionArea.containsPress ? 0.2 : secondaryActionArea.containsMouse ? 0.16 : 0.12)
                            activeFocusOnTab: visible
                            Accessible.role: Accessible.Button
                            Accessible.name: i18nc("@action:button %1 the action, %2 the app", "%1 %2",
                                                   rowItem.modelData.secondaryAction, rowItem.modelData.title)
                            Accessible.onPressAction: if (rowItem.modelData.secondaryRun) rowItem.modelData.secondaryRun()
                            Keys.onSpacePressed: if (rowItem.modelData.secondaryRun) rowItem.modelData.secondaryRun()
                            Keys.onReturnPressed: if (rowItem.modelData.secondaryRun) rowItem.modelData.secondaryRun()
                            Keys.onEnterPressed: if (rowItem.modelData.secondaryRun) rowItem.modelData.secondaryRun()
                            Text {
                                id: secondaryActionLabel
                                anchors.centerIn: parent
                                text: rowItem.modelData.secondaryAction
                                color: panel.ink
                                font.family: panel.metrics.family
                                font.weight: Font.Bold
                                font.pixelSize: panel.metrics.font(12)
                            }
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: -2
                                radius: height / 2
                                visible: secondaryActionButton.activeFocus
                                color: "transparent"
                                border.width: 2
                                border.color: Kirigami.Theme.focusColor
                            }
                            MouseArea {
                                id: secondaryActionArea
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: if (rowItem.modelData.secondaryRun) rowItem.modelData.secondaryRun()
                            }
                        }
                    }
                }
            }
        }

        Text {
            id: permissions
            visible: panel.permissionsInstalled
            Layout.fillWidth: true
            Layout.leftMargin: panel.metrics.px(4)
            wrapMode: Text.Wrap
            text: i18nc("@action:button opens System Settings' Application Permissions", "Application permissions…")
            color: Kirigami.Theme.linkColor
            font.family: panel.metrics.family
            font.weight: Font.Bold
            font.pixelSize: panel.metrics.font(12)
            font.underline: permissionsArea.containsMouse
            activeFocusOnTab: visible
            Accessible.role: Accessible.Link
            Accessible.name: text
            Accessible.onPressAction: panel.openPermissions()
            Keys.onReturnPressed: panel.openPermissions()
            MouseArea {
                id: permissionsArea
                anchors.fill: parent
                anchors.margins: -2
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: panel.openPermissions()
            }
        }
    }
    function openPermissions(): void {
        console.debug(log, "livechips: open Application Permissions");
        KCMUtils.KCMLauncher.openSystemSettings("kcm_app-permissions");
        closeRequested();
    }
}
