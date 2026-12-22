// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

import "../code/shelf.js" as Shelf

// Staged files view inside the floating Drag Shelf pocket (and desktop full representation).
// Supports outgoing Wayland Drag.Automatic (single file + Drag All N), thumbnails/icons,
// Reveal in Dolphin (FileManager1.ShowItems), Copy Paths, Create ZIP, Dolphin Service Menu
// actions, 1-click KDE Connect / LocalSend sharing, Remove and Clear All.
FocusScope {
    id: content

    LoggingCategory {
        id: log
        name: "org.plasmafusion.dragshelf"
        defaultLogLevel: LoggingCategory.Warning
    }

    required property FusionMetrics metrics
    required property Motion motion
    required property bool dark
    // [{ path, url, name, mime, icon, size, isDir }]
    required property var items

    // [{ menuFile, actionId, name, icon, submenu }]
    property var actions: []
    property bool actionsLoading: false
    // { kdeConnectRunning, kdeConnectDevices: [{ id, name }], localsendAvailable }
    property var sendTargets: ({
        "kdeConnectRunning": false,
        "kdeConnectDevices": [],
        "localsendAvailable": false
    })
    property bool sendTargetsLoading: false
    property bool busy: false
    property string statusMessage: ""
    property bool statusError: false
    property bool dragHovering: false
    property bool autoClearOnDragOut: false

    // Persistent outgoing Drag.Automatic source kept outside filesRepeater so mid-drag shelf
    // updates (e.g. an in-flight inspect or ZIP finishing) can never destroy the active QQuickDrag
    // owner when Qt replaces Repeater delegates.
    Item {
        id: outgoingDragSource
        objectName: "outgoingDragSource"
        width: 0
        height: 0

        property var pendingPaths: []
        property var pendingUrls: []

        function prepareBatch(paths, urls): void {
            pendingPaths = Array.isArray(paths) ? paths.slice() : [];
            pendingUrls = Array.isArray(urls) ? urls.slice() : [];
        }

        function startBatch(paths, urls): void {
            prepareBatch(paths, urls);
            if (pendingUrls.length === 0) {
                return;
            }
            content.draggingOut = true;
            outgoingDragSource.Drag.active = true;
        }

        Drag.dragType: Drag.Automatic
        Drag.active: false
        Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
        Drag.proposedAction: Qt.CopyAction
        Drag.mimeData: ({
            "text/uri-list": Shelf.formatUriList(
                outgoingDragSource.pendingUrls.length > 0
                    ? outgoingDragSource.pendingUrls
                    : Shelf.urlsOf(content.items)
            )
        })
        Drag.onDragFinished: dropAction => {
            const dragged = outgoingDragSource.pendingPaths.length > 0
                ? outgoingDragSource.pendingPaths.slice()
                : Shelf.pathsOf(content.items);
            outgoingDragSource.pendingPaths = [];
            outgoingDragSource.pendingUrls = [];
            outgoingDragSource.Drag.active = false;
            content.finishDragOut(dragged, dropAction);
        }
    }
    property real maxHeight: 540
    property bool showCloseButton: true

    // True while an outgoing Drag.Automatic session started from this shelf is active.
    // DropAreas on the pocket and top-bar chip reject self-drops while this is true.
    property bool draggingOut: false
    property Item pickerButton: null
    readonly property bool picking: pickerButton !== null
    readonly property bool canPick: !busy && !draggingOut && !dragHovering && !picking

    signal closeRequested()
    signal filesChosen(var urls)
    signal pickerFailed()
    signal clearAllRequested()
    signal removeItemRequested(string path)
    signal removeItemsRequested(var paths)
    signal dragOutCompleted(var paths, int dropAction)
    signal revealRequested(var urls)
    signal copyPathsRequested(var paths)
    signal createZipRequested(var paths)
    signal serviceActionRequested(string menuFile, string actionId, var paths)
    signal sendKdeConnectRequested(string deviceId, string deviceName, var paths)
    signal sendLocalSendRequested(var paths)

    FusionAccent {
        id: accent
        dark: content.dark
    }

    readonly property color surfaceColor: dark ? Qt.rgba(22 / 255, 27 / 255, 44 / 255, 0.94)
                                               : Qt.rgba(246 / 255, 248 / 255, 253 / 255, 0.96)
    readonly property color ink: dark ? "#e8ebf4" : "#141827"
    readonly property color secondaryInk: dark ? "#a3abc2" : "#454d63"
    readonly property color dangerInk: dark ? "#ff8a8f" : "#b3262e"
    readonly property color rowFill: Qt.rgba(ink.r, ink.g, ink.b, dark ? 0.06 : 0.05)
    readonly property color rowHover: Qt.rgba(ink.r, ink.g, ink.b, dark ? 0.11 : 0.09)
    readonly property color subtleBorder: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.10)

    readonly property int itemCount: Array.isArray(items) ? items.length : 0
    readonly property bool hasItems: itemCount > 0
    readonly property var groupedActions: Shelf.groupActions(actions)
    readonly property var kdeDevices: (sendTargets && sendTargets.kdeConnectRunning && Array.isArray(sendTargets.kdeConnectDevices))
        ? sendTargets.kdeConnectDevices : []
    readonly property bool hasLocalSend: Boolean(sendTargets && sendTargets.localsendAvailable)
    readonly property bool hasSendSection: hasItems && (sendTargetsLoading || kdeDevices.length > 0 || hasLocalSend)
    readonly property bool hasActionsSection: hasItems && (actionsLoading || groupedActions.length > 0)

    readonly property real preferredWidth: metrics.px(344)
    implicitWidth: preferredWidth
    implicitHeight: Math.min(maxHeight, mainColumn.implicitHeight)
    width: implicitWidth
    height: implicitHeight

    Accessible.role: Accessible.Pane
    Accessible.name: i18nc("@title", "Drag Shelf")

    Keys.onEscapePressed: content.closeRequested()

    function focusPicker(): void {
        if (canPick) {
            addFiles.forceActiveFocus(Qt.ShortcutFocusReason);
        }
    }

    function revealFocus(button: Item): void {
        if (!bodyScroller.interactive) {
            return;
        }
        for (let p = button.parent; p && p !== content; p = p.parent) {
            if (p === bodyCol) {
                const y = button.mapToItem(bodyCol, 0, 0).y;
                // Leave room for the two-pixel focus ring.
                if (y - 2 < bodyScroller.contentY) {
                    bodyScroller.contentY = Math.max(0, y - 2);
                } else if (y + button.height + 2 > bodyScroller.contentY + bodyScroller.height) {
                    bodyScroller.contentY = y + button.height + 2 - bodyScroller.height;
                }
                return;
            }
        }
    }

    function finishPicking(urls: var): void {
        const button = pickerButton;
        if (!button) {
            return;
        }
        pickerButton = null;
        if (urls.length) {
            filesChosen(urls);
        }
        Qt.callLater(() => {
            if (button && button.visible && button.enabled && content.Window.window?.visible) {
                content.Window.window.requestActivate();
                button.forceActiveFocus(Qt.TabFocusReason);
            }
        });
    }

    Loader {
        id: pickerLoader
        active: content.picking
        source: "ShelfPicker.qml"
        function failed(): void {
            // A synchronous load can fail while the picking binding is still evaluating.
            Qt.callLater(() => {
                if (content.picking) {
                    content.pickerFailed();
                    content.finishPicking([]);
                }
            });
        }
        onLoaded: {
            if (!item.open(content.pickerButton === addFolder)) {
                failed();
            }
        }
        onStatusChanged: {
            if (status === Loader.Error) {
                failed();
            }
        }
    }
    Connections {
        target: pickerLoader.item
        function onFinished(urls) { content.finishPicking(urls); }
    }

    // Shared drag-out completion path for both Drag All and per-item drag handles.
    function finishDragOut(paths: var, dropAction: int): void {
        draggingOut = false;
        const clean = Shelf.toArray(paths);
        if (dropAction !== Qt.IgnoreAction && clean && clean.length > 0) {
            console.debug(log, "dragshelf: outgoing drag finished with action " + dropAction + " for " + clean.length + " item(s)");
            dragOutCompleted(clean, dropAction);
            if (autoClearOnDragOut) {
                removeItemsRequested(clean);
            }
        }
    }

    function itemSubtitle(item: var): string {
        if (!item) {
            return "";
        }
        if (item.isDir) {
            return i18nc("@info staged folder type", "Folder");
        }
        const sz = Shelf.formatSize(item.size, false);
        const mime = String(item.mime || "");
        if (sz.length > 0 && mime.length > 0) {
            return sz + " · " + mime;
        }
        return sz.length > 0 ? sz : mime;
    }

    component ShelfPillButton: Rectangle {
        id: btn
        property string label: ""
        property string iconName: ""
        property string accessibleName: ""
        property bool accentStyle: false
        property bool destructive: false
        property bool compact: false
        property bool buttonEnabled: true
        signal clicked()

        enabled: buttonEnabled
        opacity: enabled ? 1.0 : 0.48
        implicitHeight: btn.compact ? content.metrics.px(26) : content.metrics.px(30)
        implicitWidth: btnRow.implicitWidth + content.metrics.px(btn.compact ? 14 : 20)
        radius: height / 2
        color: {
            if (btn.accentStyle) {
                return btnMouse.pressed ? accent.soft(0.42)
                     : btnMouse.containsMouse ? accent.soft(0.32) : accent.soft(0.22);
            }
            if (btn.destructive) {
                return btnMouse.pressed ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.28)
                     : btnMouse.containsMouse ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.20)
                     : Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.12);
            }
            return btnMouse.pressed ? Qt.rgba(content.ink.r, content.ink.g, content.ink.b, content.dark ? 0.20 : 0.16)
                 : btnMouse.containsMouse ? Qt.rgba(content.ink.r, content.ink.g, content.ink.b, content.dark ? 0.14 : 0.11)
                 : Qt.rgba(content.ink.r, content.ink.g, content.ink.b, content.dark ? 0.09 : 0.07);
        }
        border.width: btn.accentStyle ? content.metrics.hairline : 0
        border.color: btn.accentStyle ? Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.45) : "transparent"
        scale: btnMouse.pressed ? 0.96 : 1.0
        Behavior on color {
            enabled: content.motion.animate
            ColorAnimation { duration: content.motion.hover }
        }
        Behavior on scale {
            enabled: content.motion.animate
            NumberAnimation {
                duration: content.motion.pressScale
                easing.type: content.motion.bezierEasing
                easing.bezierCurve: content.motion.tactileCurve
            }
        }

        FusionSpecularRim {
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: Qt.rgba(1, 1, 1, content.dark ? 0.14 : 0.72)
            visible: !btnMouse.pressed
        }

        activeFocusOnTab: visible && enabled
        onActiveFocusChanged: if (activeFocus) content.revealFocus(btn)
        Accessible.role: Accessible.Button
        Accessible.name: btn.accessibleName.length > 0 ? btn.accessibleName : btn.label
        Accessible.onPressAction: if (btn.enabled) btn.clicked()
        Keys.onSpacePressed: if (btn.enabled) btn.clicked()
        Keys.onReturnPressed: if (btn.enabled) btn.clicked()
        Keys.onEnterPressed: if (btn.enabled) btn.clicked()

        Rectangle {
            visible: btn.activeFocus
            anchors.fill: parent
            anchors.margins: -2
            radius: height / 2
            color: "transparent"
            border.width: 2
            border.color: accent.focusRing
        }

        RowLayout {
            id: btnRow
            anchors.centerIn: parent
            spacing: content.metrics.px(6)
            Kirigami.Icon {
                visible: btn.iconName.length > 0
                source: btn.iconName
                Layout.preferredWidth: content.metrics.px(btn.compact ? 14 : 15)
                Layout.preferredHeight: content.metrics.px(btn.compact ? 14 : 15)
                color: btn.destructive ? content.dangerInk : content.ink
            }
            Text {
                visible: btn.label.length > 0
                text: btn.label
                textFormat: Text.PlainText
                elide: Text.ElideRight
                Layout.maximumWidth: content.metrics.px(220)
                color: btn.destructive ? content.dangerInk : content.ink
                font.family: content.metrics.family
                font.weight: Font.Bold
                font.pixelSize: content.metrics.font(btn.compact ? 11.5 : 12)
                font.features: ({ "tnum": 1 })
            }
        }

        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (btn.enabled) btn.clicked()
        }
    }

    component ShelfIconButton: Rectangle {
        id: iconBtn
        property string iconName: ""
        property string accessibleName: ""
        property bool destructive: false
        signal clicked()

        implicitWidth: content.metrics.px(26)
        implicitHeight: content.metrics.px(26)
        radius: height / 2
        color: {
            if (iconBtn.destructive) {
                return iconMouse.pressed ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.25)
                     : iconMouse.containsMouse ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.16)
                     : "transparent";
            }
            return iconMouse.pressed ? Qt.rgba(content.ink.r, content.ink.g, content.ink.b, 0.18)
                 : iconMouse.containsMouse ? Qt.rgba(content.ink.r, content.ink.g, content.ink.b, 0.10)
                 : "transparent";
        }
        Behavior on color {
            enabled: content.motion.animate
            ColorAnimation { duration: content.motion.hover }
        }

        activeFocusOnTab: visible && enabled
        onActiveFocusChanged: if (activeFocus) content.revealFocus(iconBtn)
        Accessible.role: Accessible.Button
        Accessible.name: iconBtn.accessibleName
        Accessible.onPressAction: iconBtn.clicked()
        Keys.onSpacePressed: iconBtn.clicked()
        Keys.onReturnPressed: iconBtn.clicked()
        Keys.onEnterPressed: iconBtn.clicked()

        Rectangle {
            visible: iconBtn.activeFocus
            anchors.fill: parent
            anchors.margins: -2
            radius: height / 2
            color: "transparent"
            border.width: 2
            border.color: accent.focusRing
        }

        Kirigami.Icon {
            anchors.centerIn: parent
            width: content.metrics.px(14)
            height: content.metrics.px(14)
            source: iconBtn.iconName
            color: iconBtn.destructive && iconMouse.containsMouse ? content.dangerInk : content.ink
        }

        MouseArea {
            id: iconMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: iconBtn.clicked()
        }
    }

    ColumnLayout {
        id: mainColumn
        width: content.width
        height: content.height
        spacing: content.metrics.px(10)

        // Exact height of non-scrolling siblings + ColumnLayout gaps when items are staged.
        readonly property real fixedSectionsHeight: headerRow.implicitHeight
            + pickerRow.implicitHeight + mainColumn.spacing
            + (statusBanner.visible ? statusBanner.implicitHeight + mainColumn.spacing : 0)
            + dragAllHandle.implicitHeight
            + quickActionsRow.implicitHeight
            + 3 * mainColumn.spacing

        // ---- Header ----
        RowLayout {
            id: headerRow
            Layout.fillWidth: true
            spacing: content.metrics.px(8)

            Kirigami.Icon {
                source: "folder-drag-accept"
                Layout.preferredWidth: content.metrics.px(18)
                Layout.preferredHeight: content.metrics.px(18)
            }

            Text {
                text: i18nc("@title", "Drag Shelf")
                color: content.ink
                font.family: content.metrics.family
                font.weight: Font.ExtraBold
                font.pixelSize: content.metrics.font(15)
                Accessible.role: Accessible.Heading
            }

            Rectangle {
                id: countBadge
                objectName: "shelfCountBadge"
                visible: content.hasItems
                Layout.preferredHeight: content.metrics.px(20)
                Layout.preferredWidth: Math.max(content.metrics.px(22), countText.implicitWidth + content.metrics.px(12))
                radius: height / 2
                color: accent.soft(0.22)
                Text {
                    id: countText
                    anchors.centerIn: parent
                    text: String(content.itemCount)
                    textFormat: Text.PlainText
                    color: content.ink
                    font.family: content.metrics.displayFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: content.metrics.font(11.5)
                    font.features: ({ "tnum": 1 })
                }
            }

            Item {
                Layout.fillWidth: true
            }

            ShelfPillButton {
                objectName: "clearAllButton"
                visible: content.hasItems
                compact: true
                destructive: true
                label: i18nc("@action:button", "Clear All")
                accessibleName: i18nc("@action:button", "Clear all staged files")
                onClicked: content.clearAllRequested()
            }

            ShelfIconButton {
                objectName: "closePocketButton"
                visible: content.showCloseButton
                iconName: "window-close-symbolic"
                accessibleName: i18nc("@action:button", "Close Drag Shelf")
                onClicked: content.closeRequested()
            }
        }

        GridLayout {
            id: pickerRow
            Layout.fillWidth: true
            columns: addFiles.implicitWidth + addFolder.implicitWidth + columnSpacing <= width ? 2 : 1
            columnSpacing: content.metrics.px(8)
            rowSpacing: columnSpacing

            ShelfPillButton {
                id: addFiles
                objectName: "addFilesButton"
                Layout.fillWidth: true
                Layout.minimumHeight: 44
                accentStyle: true
                iconName: "document-open-symbolic"
                label: i18nc("@action:button", "Add files…")
                accessibleName: i18nc("@action:button", "Add files to Drag Shelf")
                buttonEnabled: content.canPick
                onClicked: if (content.canPick) content.pickerButton = addFiles
            }
            ShelfPillButton {
                id: addFolder
                objectName: "addFolderButton"
                Layout.fillWidth: true
                Layout.minimumHeight: 44
                iconName: "folder-open-symbolic"
                label: i18nc("@action:button", "Add folder…")
                accessibleName: i18nc("@action:button", "Add folder to Drag Shelf")
                buttonEnabled: content.canPick
                onClicked: if (content.canPick) content.pickerButton = addFolder
            }
        }

        // ---- Inline status / error feedback ----
        Rectangle {
            id: statusBanner
            objectName: "shelfStatusBanner"
            visible: content.statusMessage.length > 0
            implicitHeight: statusText.implicitHeight + content.metrics.px(12)
            Layout.fillWidth: true
            Layout.preferredHeight: implicitHeight
            radius: 10
            color: content.statusError
                ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.16)
                : accent.soft(0.16)
            border.width: content.metrics.hairline
            border.color: content.statusError
                ? Qt.rgba(content.dangerInk.r, content.dangerInk.g, content.dangerInk.b, 0.35)
                : Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.35)

            Text {
                id: statusText
                anchors.fill: parent
                anchors.margins: content.metrics.px(6)
                text: content.statusMessage
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: content.statusError ? content.dangerInk : content.ink
                font.family: content.metrics.family
                font.weight: Font.DemiBold
                font.pixelSize: content.metrics.font(11.5)
                font.features: ({ "tnum": 1 })
            }
        }

        // ---- Empty drop zone ----
        Rectangle {
            id: emptyZone
            objectName: "emptyDropZone"
            visible: !content.hasItems
            implicitHeight: Math.max(content.metrics.px(116), emptyCol.implicitHeight + content.metrics.px(24))
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: implicitHeight
            radius: 12
            color: content.dragHovering ? accent.soft(0.18) : content.rowFill
            border.width: content.dragHovering ? 1.5 : content.metrics.hairline
            border.color: content.dragHovering ? accent.accent : content.subtleBorder
            Behavior on color {
                enabled: content.motion.animate
                ColorAnimation { duration: content.motion.hover }
            }
            Behavior on border.color {
                enabled: content.motion.animate
                ColorAnimation { duration: content.motion.hover }
            }

            ColumnLayout {
                id: emptyCol
                anchors.centerIn: parent
                width: parent.width - content.metrics.px(24)
                spacing: content.metrics.px(6)

                Kirigami.Icon {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: content.metrics.px(28)
                    Layout.preferredHeight: content.metrics.px(28)
                    source: "folder-drag-accept"
                    opacity: content.dragHovering ? 1.0 : 0.72
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: content.dragHovering
                        ? i18nc("@info:placeholder", "Release to stage files")
                        : i18nc("@info:placeholder", "Or drop files and folders here")
                    color: content.ink
                    font.family: content.metrics.family
                    font.weight: Font.Bold
                    font.pixelSize: content.metrics.font(13)
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: i18nc("@info:placeholder", "Collect items from different folders, then copy their paths or create a ZIP.")
                    color: content.secondaryInk
                    font.family: content.metrics.family
                    font.pixelSize: content.metrics.font(11.5)
                }
            }
        }

        // ---- Drag All (N) outgoing handle ----
        Rectangle {
            id: dragAllHandle
            objectName: "dragAllHandle"
            visible: content.hasItems
            implicitHeight: content.metrics.px(34)
            Layout.fillWidth: true
            Layout.preferredHeight: implicitHeight
            radius: height / 2
            color: dragAllArea.containsPress ? accent.soft(0.36)
                 : dragAllArea.containsMouse ? accent.soft(0.28) : accent.soft(0.20)
            border.width: content.metrics.hairline
            border.color: Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.45)
            Behavior on color {
                enabled: content.motion.animate
                ColorAnimation { duration: content.motion.hover }
            }

            FusionSpecularRim {
                anchors.fill: parent
                radius: parent.radius
                inset: parent.border.width
                color: Qt.rgba(1, 1, 1, content.dark ? 0.16 : 0.78)
            }

            Accessible.role: Accessible.Button
            Accessible.name: i18ncp("@action:button drag all staged files", "Drag 1 staged file", "Drag all %1 staged files", content.itemCount)

            RowLayout {
                anchors.centerIn: parent
                spacing: content.metrics.px(8)
                Kirigami.Icon {
                    source: "transform-move"
                    Layout.preferredWidth: content.metrics.px(15)
                    Layout.preferredHeight: content.metrics.px(15)
                }
                Text {
                    text: i18ncp("@label drag handle", "Drag 1 file", "Drag all (%1)", content.itemCount)
                    textFormat: Text.PlainText
                    color: content.ink
                    font.family: content.metrics.displayFamily
                    font.weight: Font.Bold
                    font.pixelSize: content.metrics.font(12.5)
                    font.features: ({ "tnum": 1 })
                }
            }

            MouseArea {
                id: dragAllArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: containsPress ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property point pressPoint: Qt.point(0, 0)
                property bool dragTriggered: false
                onPressed: mouse => {
                    pressPoint = Qt.point(mouse.x, mouse.y);
                    dragTriggered = false;
                }
                onPositionChanged: mouse => {
                    if (!dragTriggered && (mouse.buttons & Qt.LeftButton)
                            && Math.hypot(mouse.x - pressPoint.x, mouse.y - pressPoint.y) >= Qt.styleHints.startDragDistance) {
                        dragTriggered = true;
                        outgoingDragSource.startBatch(Shelf.pathsOf(content.items), Shelf.urlsOf(content.items));
                    }
                }
                onReleased: dragTriggered = false
                onCanceled: dragTriggered = false
            }
        }

        // ---- Scrollable body: staged files + service actions + send targets ----
        Flickable {
            id: bodyScroller
            visible: content.hasItems
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.min(
                bodyCol.implicitHeight,
                Math.max(0, content.maxHeight - mainColumn.fixedSectionsHeight)
            )
            contentWidth: width
            contentHeight: bodyCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            ColumnLayout {
                id: bodyCol
                width: bodyScroller.width
                spacing: content.metrics.px(8)

                // ---- Staged items list ----
                Repeater {
                    id: filesRepeater
                    model: content.items
                    delegate: Rectangle {
                        id: fileRow
                        objectName: "stagedFileRow"
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(content.metrics.px(48), fileTextCol.implicitHeight + content.metrics.px(12))
                        radius: 11
                        color: fileDragArea.containsMouse ? content.rowHover : content.rowFill
                        border.width: content.metrics.hairline
                        border.color: content.subtleBorder
                        Behavior on color {
                            enabled: content.motion.animate
                            ColorAnimation { duration: content.motion.hover }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: content.metrics.px(8)
                            anchors.rightMargin: content.metrics.px(6)
                            spacing: content.metrics.px(8)

                            // Draggable left region: thumbnail/icon + filename + subtitle.
                            Item {
                                id: fileDragRegion
                                objectName: "fileDragHandle"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Accessible.role: Accessible.ListItem
                                Accessible.name: i18nc("@action:button %1 filename", "Drag %1", fileRow.modelData.name)

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: content.metrics.px(9)

                                    Rectangle {
                                        Layout.preferredWidth: content.metrics.px(34)
                                        Layout.preferredHeight: content.metrics.px(34)
                                        radius: 8
                                        clip: true
                                        color: Qt.rgba(content.ink.r, content.ink.g, content.ink.b, content.dark ? 0.08 : 0.06)

                                        Kirigami.Icon {
                                            anchors.centerIn: parent
                                            width: content.metrics.px(22)
                                            height: content.metrics.px(22)
                                            source: fileRow.modelData.isDir ? "folder" : fileRow.modelData.icon
                                            fallback: fileRow.modelData.isDir ? "folder" : "unknown"
                                            visible: !thumbImage.visible || thumbImage.status !== Image.Ready
                                        }
                                        Image {
                                            id: thumbImage
                                            anchors.fill: parent
                                            visible: !fileRow.modelData.isDir && Shelf.isImageMime(fileRow.modelData.mime)
                                            source: visible ? fileRow.modelData.url : ""
                                            asynchronous: true
                                            cache: false
                                            fillMode: Image.PreserveAspectCrop
                                            sourceSize.width: Math.max(1, Math.ceil((width > 0 ? width : content.metrics.px(34)) * content.metrics.dpr))
                                            sourceSize.height: Math.max(1, Math.ceil((height > 0 ? height : content.metrics.px(34)) * content.metrics.dpr))
                                        }
                                    }

                                    ColumnLayout {
                                        id: fileTextCol
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Text {
                                            Layout.fillWidth: true
                                            text: fileRow.modelData.name
                                            textFormat: Text.PlainText
                                            elide: Text.ElideMiddle
                                            color: content.ink
                                            font.family: content.metrics.family
                                            font.weight: Font.Bold
                                            font.pixelSize: content.metrics.font(12.5)
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: content.itemSubtitle(fileRow.modelData)
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            color: content.secondaryInk
                                            font.family: content.metrics.family
                                            font.pixelSize: content.metrics.font(11)
                                            font.features: ({ "tnum": 1 })
                                        }
                                    }
                                }

                                MouseArea {
                                    id: fileDragArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: containsPress ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                    property point pressPoint: Qt.point(0, 0)
                                    property bool dragTriggered: false
                                    onPressed: mouse => {
                                        pressPoint = Qt.point(mouse.x, mouse.y);
                                        dragTriggered = false;
                                    }
                                    onPositionChanged: mouse => {
                                        if (!dragTriggered && (mouse.buttons & Qt.LeftButton)
                                                && Math.hypot(mouse.x - pressPoint.x, mouse.y - pressPoint.y) >= Qt.styleHints.startDragDistance) {
                                            dragTriggered = true;
                                            outgoingDragSource.startBatch([fileRow.modelData.path], [fileRow.modelData.url]);
                                        }
                                    }
                                    onReleased: dragTriggered = false
                                    onCanceled: dragTriggered = false
                                }
                            }

                            ShelfIconButton {
                                objectName: "revealItemButton"
                                iconName: "folder-open-symbolic"
                                accessibleName: i18nc("@action:button %1 filename", "Reveal %1 in Dolphin", fileRow.modelData.name)
                                onClicked: content.revealRequested([fileRow.modelData.url])
                            }

                            ShelfIconButton {
                                objectName: "removeItemButton"
                                iconName: "list-remove-symbolic"
                                destructive: true
                                accessibleName: i18nc("@action:button %1 filename", "Remove %1 from shelf", fileRow.modelData.name)
                                onClicked: content.removeItemRequested(fileRow.modelData.path)
                            }
                        }
                    }
                }

                // ---- Dolphin Service Menu Actions Section ----
                ColumnLayout {
                    id: serviceActionsSection
                    objectName: "serviceActionsSection"
                    visible: content.hasActionsSection
                    Layout.fillWidth: true
                    Layout.topMargin: content.metrics.px(4)
                    spacing: content.metrics.px(6)

                    Text {
                        text: i18nc("@title:group", "Service Actions")
                        color: content.secondaryInk
                        font.family: content.metrics.family
                        font.weight: Font.Bold
                        font.pixelSize: content.metrics.font(11)
                    }

                    Text {
                        visible: content.actionsLoading && content.groupedActions.length === 0
                        text: i18nc("@info:status", "Loading service actions…")
                        color: content.secondaryInk
                        font.family: content.metrics.family
                        font.pixelSize: content.metrics.font(11.5)
                    }

                    Repeater {
                        model: content.groupedActions
                        delegate: ColumnLayout {
                            id: groupCol
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: content.metrics.px(5)

                            Text {
                                visible: groupCol.modelData.submenu.length > 0
                                text: groupCol.modelData.submenu
                                textFormat: Text.PlainText
                                color: content.secondaryInk
                                font.family: content.metrics.family
                                font.weight: Font.DemiBold
                                font.pixelSize: content.metrics.font(11)
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: content.metrics.px(6)
                                Repeater {
                                    model: groupCol.modelData.actions
                                    delegate: ShelfPillButton {
                                        id: serviceBtn
                                        objectName: "serviceActionButton"
                                        required property var modelData
                                        compact: true
                                        buttonEnabled: !content.busy && !content.actionsLoading
                                        iconName: serviceBtn.modelData.icon
                                        label: serviceBtn.modelData.name
                                        accessibleName: groupCol.modelData.submenu.length > 0
                                            ? i18nc("@action:button %1 submenu, %2 action", "%1: %2",
                                                    groupCol.modelData.submenu, serviceBtn.modelData.name)
                                            : serviceBtn.modelData.name
                                        onClicked: content.serviceActionRequested(
                                            serviceBtn.modelData.menuFile,
                                            serviceBtn.modelData.actionId,
                                            Shelf.pathsOf(content.items)
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // ---- 1-Click Send Section (KDE Connect devices & LocalSend) ----
                ColumnLayout {
                    id: sendTargetsSection
                    objectName: "sendTargetsSection"
                    visible: content.hasSendSection
                    Layout.fillWidth: true
                    Layout.topMargin: content.metrics.px(4)
                    spacing: content.metrics.px(6)

                    Text {
                        text: i18nc("@title:group", "Send To")
                        color: content.secondaryInk
                        font.family: content.metrics.family
                        font.weight: Font.Bold
                        font.pixelSize: content.metrics.font(11)
                    }

                    Text {
                        visible: content.sendTargetsLoading && content.kdeDevices.length === 0 && !content.hasLocalSend
                        text: i18nc("@info:status", "Checking devices…")
                        color: content.secondaryInk
                        font.family: content.metrics.family
                        font.pixelSize: content.metrics.font(11.5)
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: content.metrics.px(6)

                        Repeater {
                            model: content.kdeDevices
                            delegate: ShelfPillButton {
                                id: deviceBtn
                                objectName: "kdeConnectDeviceButton"
                                required property var modelData
                                compact: true
                                buttonEnabled: !content.busy
                                iconName: "kdeconnect"
                                label: deviceBtn.modelData.name
                                accessibleName: i18nc("@action:button %1 device name", "Send to %1 via KDE Connect", deviceBtn.modelData.name)
                                onClicked: content.sendKdeConnectRequested(
                                    deviceBtn.modelData.id,
                                    deviceBtn.modelData.name,
                                    Shelf.pathsOf(content.items)
                                )
                            }
                        }

                        ShelfPillButton {
                            objectName: "localSendButton"
                            visible: content.hasLocalSend
                            compact: true
                            buttonEnabled: !content.busy
                            iconName: "document-send-symbolic"
                            label: i18nc("@action:button", "LocalSend")
                            accessibleName: i18nc("@action:button", "Send via LocalSend")
                            onClicked: content.sendLocalSendRequested(Shelf.pathsOf(content.items))
                        }
                    }
                }
            }
        }

        // ---- Built-in Quick Actions Footer ----
        Flow {
            id: quickActionsRow
            visible: content.hasItems
            Layout.fillWidth: true
            spacing: content.metrics.px(6)

            ShelfPillButton {
                objectName: "revealAllButton"
                compact: true
                iconName: "folder-open-symbolic"
                label: i18nc("@action:button", "Reveal in Dolphin")
                accessibleName: i18nc("@action:button", "Reveal staged files in Dolphin")
                onClicked: content.revealRequested(Shelf.urlsOf(content.items))
            }

            ShelfPillButton {
                objectName: "copyPathsButton"
                compact: true
                iconName: "edit-copy-symbolic"
                label: i18nc("@action:button", "Copy Paths")
                accessibleName: i18nc("@action:button", "Copy staged file paths to clipboard")
                onClicked: content.copyPathsRequested(Shelf.pathsOf(content.items))
            }

            ShelfPillButton {
                objectName: "createZipButton"
                compact: true
                accentStyle: true
                buttonEnabled: !content.busy
                iconName: "archive-insert-symbolic"
                label: i18nc("@action:button", "Create ZIP")
                accessibleName: i18nc("@action:button", "Create ZIP archive from staged files")
                onClicked: content.createZipRequested(Shelf.pathsOf(content.items))
            }
        }
    }
}
