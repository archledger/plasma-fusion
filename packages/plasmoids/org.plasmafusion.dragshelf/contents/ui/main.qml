// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.workspace.dbus as DBus

import "../code/shelf.js" as Shelf

// Plasma Fusion Drag Shelf (org.plasmafusion.dragshelf): compact 22 px top-bar DropArea chip
// hosting the floating ShelfPocket dialog. Runs zero helper or network calls while empty and
// closed; Dolphin service actions and KDE Connect / LocalSend targets are queried only when the
// pocket or desktop shelf is open with at least one staged item.
PlasmoidItem {
    id: root

    LoggingCategory {
        id: log
        name: "org.plasmafusion.dragshelf"
        defaultLogLevel: LoggingCategory.Warning
    }

    FusionMetrics {
        id: m
        area: Plasmoid.containment ? Plasmoid.containment.availableScreenRect : Qt.rect(0, 0, 1440, 900)
    }

    Motion {
        id: motionTokens
    }

    readonly property bool dark: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
    readonly property color ink: Kirigami.Theme.textColor
    readonly property rect availableArea: {
        if (!Plasmoid.containment) {
            return Qt.rect(0, 0, 1440, 900);
        }
        const avail = Plasmoid.containment.availableScreenRect;
        const screen = Plasmoid.containment.screenGeometry;
        const ox = (screen && screen.width > 0) ? screen.x : 0;
        const oy = (screen && screen.height > 0) ? screen.y : 0;
        return Qt.rect(ox + avail.x, oy + avail.y, avail.width, avail.height);
    }

    // Null-safe configuration access (with optional override for offscreen tests without a containment).
    property var configOverride: null
    readonly property var cfg: configOverride || Plasmoid.configuration
    readonly property int cfgMaxItems: Shelf.clampMaxItems(cfg && cfg.maxItems !== undefined ? cfg.maxItems : Shelf.DEFAULT_MAX_ITEMS)
    onCfgMaxItemsChanged: {
        if (stagedItems.length > cfgMaxItems) {
            stagedItems = Shelf.trimItems(stagedItems, cfgMaxItems);
            if (stagedItems.length === 0) {
                resetMeta();
            } else if (shelfOpen) {
                refreshPocketMeta();
            }
        }
    }
    readonly property bool cfgAutoClearOnDragOut: Boolean(cfg && cfg.autoClearOnDragOut)
    readonly property bool cfgOpenOnDrop: cfg && cfg.openOnDrop !== undefined ? Boolean(cfg.openOnDrop) : true
    readonly property string cfgPocketEdge: Shelf.normalizePocketEdge(cfg && cfg.pocketEdge !== undefined ? cfg.pocketEdge : "right")
    property int hoverActivateDelayMs: 250
    readonly property alias pocketDialog: pocket

    FusionAccent {
        id: accent
        dark: root.dark
    }

    // ---- Shelf state ----
    readonly property bool desktopMode: Plasmoid.formFactor === PlasmaCore.Types.Planar
    readonly property bool shelfOpen: desktopMode || pocket.actuallyOpen
    property var stagedItems: []
    property var serviceActions: []
    property bool actionsLoading: false
    property var sendTargets: ({
        "kdeConnectRunning": false,
        "kdeConnectDevices": [],
        "localsendAvailable": false
    })
    property bool sendTargetsLoading: false
    property bool busy: false
    property string statusMessage: ""
    property bool statusError: false

    // Generation fences discard stale async replies after Clear All or overlapping refreshes.
    // inspectGeneration advances only on Clear All so concurrent drops merge instead of
    // cancelling earlier in-flight inspect batches.
    property int inspectGeneration: 0
    property int metaGeneration: 0
    property int actionGeneration: 0

    // Top-bar chip DnD state machine (orphaned-drop guard).
    property var chipDragState: Shelf.createDragState()
    readonly property bool chipDragHover: Boolean(chipDragState.dragActive)

    Exec {
        id: exec
    }

    Timer {
        id: hoverActivateTimer
        interval: Math.max(10, root.hoverActivateDelayMs)
        repeat: false
        onTriggered: {
            if (root.chipDragState.dragActive && !root.shelfOpen) {
                console.debug(log, "dragshelf: opening pocket on top-bar drag hover");
                pocket.open(false);
            }
        }
    }

    function handleChipDragEnter(hasUrls: bool): bool {
        if (pocket.draggingOut || pocket.content.picking) {
            return false;
        }
        const res = Shelf.onDragEnter(chipDragState, "chip", hasUrls);
        chipDragState = res.state;
        if (res.accept && !shelfOpen) {
            hoverActivateTimer.restart();
        }
        return res.accept;
    }

    function handleChipDragLeave(): void {
        hoverActivateTimer.stop();
        chipDragState = Shelf.onDragLeave(chipDragState, "chip").state;
    }

    function handleChipDrop(raw: var): bool {
        hoverActivateTimer.stop();
        const res = Shelf.onDrop(chipDragState, "chip");
        chipDragState = res.state;
        if (res.orphaned || !res.accept) {
            console.debug(log, "dragshelf: ignoring orphaned drop on top-bar chip");
            return false;
        }
        const uris = Shelf.extractDropUris(raw);
        if (Shelf.filterFileUris(uris).length > 0) {
            stageUris(uris, cfgOpenOnDrop);
            return true;
        }
        return false;
    }

    Timer {
        id: statusClearTimer
        interval: 4500
        repeat: false
        onTriggered: {
            root.statusMessage = "";
            root.statusError = false;
        }
    }

    function setStatus(message: string, isError: bool): void {
        statusMessage = message;
        statusError = isError;
        if (message.length > 0) {
            statusClearTimer.restart();
        } else {
            statusClearTimer.stop();
        }
    }

    function errorText(code: string, fallbackMessage: string): string {
        if (fallbackMessage && fallbackMessage.length > 0) {
            return fallbackMessage;
        }
        switch (code) {
        case "missing_helper":
            return i18nc("@info:status", "Drag Shelf helper is not installed.");
        case "timeout":
            return i18nc("@info:status", "Operation timed out. Try again.");
        default:
            return i18nc("@info:status", "Could not complete the operation.");
        }
    }

    function resetMeta(): void {
        ++metaGeneration;
        actionsLoading = false;
        sendTargetsLoading = false;
        serviceActions = [];
        sendTargets = ({
            "kdeConnectRunning": false,
            "kdeConnectDevices": [],
            "localsendAvailable": false
        });
    }

    // Queries Dolphin service menu actions and KDE Connect / LocalSend targets ONLY when the
    // pocket (or desktop full view) is open and at least one item is staged.
    function refreshPocketMeta(): void {
        if (stagedItems.length === 0) {
            resetMeta();
            return;
        }
        const paths = Shelf.pathsOf(stagedItems);
        if (paths.length === 0) {
            resetMeta();
            return;
        }
        const gen = ++metaGeneration;
        const actionsCmd = Shelf.listActionsCommand(paths);
        if (actionsCmd.length > 0) {
            serviceActions = [];
            actionsLoading = true;
            exec.run(actionsCmd, (exitCode, stdout) => {
                if (gen !== root.metaGeneration) {
                    return;
                }
                root.actionsLoading = false;
                const parsed = Shelf.parseActionsResult(exitCode, stdout);
                root.serviceActions = parsed.ok ? parsed.actions : [];
            });
        }
        const targetsCmd = Shelf.sendTargetsCommand();
        if (targetsCmd.length > 0) {
            sendTargetsLoading = true;
            exec.run(targetsCmd, (exitCode, stdout) => {
                if (gen !== root.metaGeneration) {
                    return;
                }
                root.sendTargetsLoading = false;
                const parsed = Shelf.parseSendTargetsResult(exitCode, stdout);
                root.sendTargets = parsed.ok
                    ? {
                        "kdeConnectRunning": parsed.kdeConnectRunning,
                        "kdeConnectDevices": parsed.kdeConnectDevices,
                        "localsendAvailable": parsed.localsendAvailable
                    }
                    : {
                        "kdeConnectRunning": false,
                        "kdeConnectDevices": [],
                        "localsendAvailable": false
                    };
            });
        }
    }

    function togglePocket(withFocus: bool): void {
        if (pocket.actuallyOpen) {
            pocket.requestClose();
        } else {
            pocket.open(withFocus);
        }
    }

    function pickerFailed(): void {
        setStatus(i18nc("@info:status", "Could not open the chooser. Drag files or folders here instead."), true);
    }

    function stageUris(uris: var, openAfter: bool): void {
        const allUris = Shelf.extractDropUris(uris);
        const clean = Shelf.filterFileUris(allUris);
        const skippedNonFile = allUris.length - clean.length;
        if (clean.length === 0) {
            if (allUris.length > 0) {
                root.setStatus(i18nc("@info:status", "Only local files and folders can be staged."), true);
            }
            return;
        }
        const batch = clean.length > Shelf.MAX_BATCH_ITEMS
            ? clean.slice(0, Shelf.MAX_BATCH_ITEMS)
            : clean;
        const truncatedDrop = clean.length - batch.length;
        const cmd = Shelf.inspectCommand(batch);
        if (cmd.length === 0) {
            return;
        }
        const clearGen = inspectGeneration;
        exec.run(cmd, (exitCode, stdout) => {
            if (clearGen !== root.inspectGeneration) {
                return;
            }
            const parsed = Shelf.parseInspectResult(exitCode, stdout);
            if (!parsed.ok) {
                root.setStatus(root.errorText(parsed.code, parsed.message), true);
                return;
            }
            if (parsed.items.length === 0) {
                root.setStatus(i18nc("@info:status", "Only local files and folders can be staged."), true);
                return;
            }
            const maxItems = root.cfgMaxItems;
            const merged = Shelf.mergeItems(root.stagedItems, parsed.items, maxItems);
            root.stagedItems = merged.items;
            const totalSkipped = parsed.skipped.length + skippedNonFile;
            if (merged.cappedCount > 0 || (truncatedDrop > 0 && root.stagedItems.length >= maxItems)) {
                root.setStatus(
                    i18nc("@info:status %1 max items", "Shelf limit reached (%1 files).", maxItems),
                    false
                );
            } else if (truncatedDrop > 0) {
                root.setStatus(
                    i18ncp("@info:status", "Omitted 1 item above the drop limit.", "Omitted %1 items above the drop limit.", truncatedDrop),
                    false
                );
            } else if (totalSkipped > 0) {
                root.setStatus(
                    i18ncp("@info:status", "Skipped 1 unsupported item.", "Skipped %1 unsupported items.", totalSkipped),
                    false
                );
            }
            if (openAfter && !root.shelfOpen && root.stagedItems.length > 0) {
                pocket.open(false);
            } else if (root.shelfOpen && root.stagedItems.length > 0) {
                root.refreshPocketMeta();
            }
        });
    }

    function removeStagedPath(itemPath: string): void {
        stagedItems = Shelf.removeItem(stagedItems, itemPath);
        if (stagedItems.length === 0) {
            resetMeta();
        } else if (shelfOpen) {
            refreshPocketMeta();
        }
    }

    function removeStagedPaths(paths: var): void {
        stagedItems = Shelf.removeItems(stagedItems, paths);
        if (stagedItems.length === 0) {
            resetMeta();
        } else if (shelfOpen) {
            refreshPocketMeta();
        }
    }

    function clearAll(): void {
        ++inspectGeneration;
        stagedItems = Shelf.clearItems();
        resetMeta();
        setStatus("", false);
    }

    function revealInDolphin(urls: var): void {
        const list = Shelf.extractDropUris(urls);
        if (list.length === 0) {
            return;
        }
        DBus.SessionBus.asyncCall({
            "service": "org.freedesktop.FileManager1",
            "path": "/org/freedesktop/FileManager1",
            "iface": "org.freedesktop.FileManager1",
            "member": "ShowItems",
            "arguments": [list, new DBus.string("")],
            "signature": "(ass)"
        }, () => {}, () => {
            root.setStatus(i18nc("@info:status", "Could not open Dolphin to reveal files."), true);
        });
    }

    function copyPaths(paths: var): void {
        const list = Shelf.extractPaths(paths);
        if (list.length === 0) {
            return;
        }
        const text = list.join("\n");
        const count = list.length;
        DBus.SessionBus.asyncCall({
            "service": "org.kde.klipper",
            "path": "/klipper",
            "iface": "org.kde.klipper.klipper",
            "member": "setClipboardContents",
            "arguments": [new DBus.string(text)],
            "signature": "(s)"
        }, () => {
            root.setStatus(i18ncp("@info:status", "Copied 1 path.", "Copied %1 paths.", count), false);
        }, () => {
            root.setStatus(i18nc("@info:status", "Could not copy paths to the clipboard."), true);
        });
    }

    function createZip(paths: var): void {
        const cmd = Shelf.zipCommand(paths);
        if (busy || cmd.length === 0) {
            return;
        }
        const shelfGen = inspectGeneration;
        const gen = ++actionGeneration;
        busy = true;
        exec.run(cmd, (exitCode, stdout) => {
            if (gen === root.actionGeneration) {
                root.busy = false;
            }
            if (gen !== root.actionGeneration) {
                return;
            }
            const parsed = Shelf.parseZipResult(exitCode, stdout);
            if (!parsed.ok || !parsed.archive) {
                root.setStatus(root.errorText(parsed.code, parsed.message), true);
                return;
            }
            if (shelfGen !== root.inspectGeneration) {
                root.setStatus(i18nc("@info:status %1 archive filename", "Created %1", parsed.archive.name), false);
                return;
            }
            const archiveItem = {
                "path": parsed.archive.path,
                "url": parsed.archive.url,
                "name": parsed.archive.name,
                "mime": "application/zip",
                "icon": "application-zip",
                "size": parsed.archive.size,
                "isDir": false
            };
            const maxItems = root.cfgMaxItems;
            const merged = Shelf.mergeItems(root.stagedItems, [archiveItem], maxItems);
            root.stagedItems = merged.items;
            root.setStatus(i18nc("@info:status %1 archive filename", "Created %1", parsed.archive.name), false);
            if (root.shelfOpen) {
                root.refreshPocketMeta();
            }
        }, 60000);
    }

    function runServiceAction(menuFile: string, actionId: string, paths: var): void {
        const cmd = Shelf.runActionCommand(menuFile, actionId, paths);
        if (busy || cmd.length === 0) {
            return;
        }
        const gen = ++actionGeneration;
        busy = true;
        exec.run(cmd, (exitCode, stdout) => {
            if (gen !== root.actionGeneration) {
                return;
            }
            root.busy = false;
            const parsed = Shelf.parseSimpleResult(exitCode, stdout);
            if (!parsed.ok) {
                root.setStatus(root.errorText(parsed.code, parsed.message), true);
            }
        }, 30000);
    }

    function sendKdeConnect(deviceId: string, deviceName: string, paths: var): void {
        const cmd = Shelf.sendKdeConnectCommand(deviceId, paths);
        if (busy || cmd.length === 0) {
            return;
        }
        const gen = ++actionGeneration;
        busy = true;
        exec.run(cmd, (exitCode, stdout) => {
            if (gen !== root.actionGeneration) {
                return;
            }
            root.busy = false;
            const parsed = Shelf.parseSendKdeConnectResult(exitCode, stdout);
            if (!parsed.ok) {
                const detail = root.errorText(parsed.code, parsed.message);
                if (parsed.submitted.length > 0) {
                    const partial = i18ncp(
                        "@info:status",
                        "Share requested for 1 file before error",
                        "Share requested for %1 files before error",
                        parsed.submitted.length
                    );
                    root.setStatus(i18nc("@info:status %1 partial progress, %2 error", "%1: %2", partial, detail), true);
                } else {
                    root.setStatus(detail, true);
                }
                return;
            }
            root.setStatus(i18nc("@info:status %1 device name", "Share requested for %1", deviceName), false);
        }, 60000);
    }

    function sendLocalSend(paths: var): void {
        const cmd = Shelf.sendLocalSendCommand(paths);
        if (busy || cmd.length === 0) {
            return;
        }
        const gen = ++actionGeneration;
        busy = true;
        exec.run(cmd, (exitCode, stdout) => {
            if (gen !== root.actionGeneration) {
                return;
            }
            root.busy = false;
            const parsed = Shelf.parseSimpleResult(exitCode, stdout);
            if (!parsed.ok) {
                root.setStatus(root.errorText(parsed.code, parsed.message), true);
                return;
            }
            root.setStatus(i18nc("@info:status", "Opened in LocalSend. Choose a destination in the terminal."), false);
        }, 60000);
    }

    // ---- Floating ShelfPocket dialog ----
    ShelfPocket {
        id: pocket
        metrics: m
        dark: root.dark
        availableArea: root.availableArea
        pocketEdge: root.cfgPocketEdge
        chipDragHover: root.chipDragHover
        items: root.stagedItems
        actions: root.serviceActions
        actionsLoading: root.actionsLoading
        sendTargets: root.sendTargets
        sendTargetsLoading: root.sendTargetsLoading
        busy: root.busy
        statusMessage: root.statusMessage
        statusError: root.statusError
        autoClearOnDragOut: root.cfgAutoClearOnDragOut

        onActuallyOpenChanged: {
            if (pocket.actuallyOpen && root.stagedItems.length > 0) {
                root.refreshPocketMeta();
            } else if (!pocket.actuallyOpen) {
                // Cancel in-flight metadata refreshes when pocket closes.
                ++root.metaGeneration;
                root.actionsLoading = false;
                root.sendTargetsLoading = false;
            }
        }
        onFilesDropped: uris => root.stageUris(uris, false)
        onFilesChosen: urls => root.stageUris(urls, false)
        onPickerFailed: root.pickerFailed()
        onClearAllRequested: root.clearAll()
        onRemoveItemRequested: itemPath => root.removeStagedPath(itemPath)
        onRemoveItemsRequested: paths => root.removeStagedPaths(paths)
        onRevealRequested: urls => root.revealInDolphin(urls)
        onCopyPathsRequested: paths => root.copyPaths(paths)
        onCreateZipRequested: paths => root.createZip(paths)
        onServiceActionRequested: (menuFile, actionId, paths) => root.runServiceAction(menuFile, actionId, paths)
        onSendKdeConnectRequested: (deviceId, deviceName, paths) => root.sendKdeConnect(deviceId, deviceName, paths)
        onSendLocalSendRequested: paths => root.sendLocalSend(paths)
    }

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    Plasmoid.status: pocket.actuallyOpen ? PlasmaCore.Types.RequiresAttentionStatus : PlasmaCore.Types.ActiveStatus
    Plasmoid.icon: "folder-drag-accept"
    preferredRepresentation: desktopMode ? fullRepresentation : compactRepresentation
    activationTogglesExpanded: false
    toolTipMainText: ""
    toolTipSubText: ""

    Connections {
        target: Plasmoid
        enabled: !root.desktopMode
        function onActivated() {
            root.togglePocket(true);
        }
    }

    component ShelfDropArea: DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onEntered: drag => {
            drag.accepted = drag.hasUrls && Shelf.hasFileUrl(drag.urls) && root.handleChipDragEnter(true);
        }
        onExited: root.handleChipDragLeave()
        onDropped: drop => {
            const raw = drop.hasUrls ? Array.from(drop.urls, u => String(u)) : String(drop.text || "");
            if (root.handleChipDrop(raw)) {
                drop.accept(Qt.CopyAction);
            } else {
                drop.accepted = false;
            }
        }
    }

    // ---- Top Bar 22 px compact DropArea chip ----
    compactRepresentation: Item {
        id: compactRoot
        readonly property real chipHeight: m.px(22)
        Layout.minimumWidth: chipPill.implicitWidth
        Layout.preferredWidth: chipPill.implicitWidth
        Layout.maximumWidth: chipPill.implicitWidth
        Layout.preferredHeight: chipHeight

        Rectangle {
            id: chipPill
            objectName: "dragShelfChip"
            anchors.centerIn: parent
            implicitWidth: chipRow.implicitWidth + m.px(root.stagedItems.length > 0 ? 16 : 12)
            height: compactRoot.chipHeight
            radius: height / 2
            color: {
                if (root.chipDragHover) {
                    return accent.soft(0.32);
                }
                if (pocket.actuallyOpen) {
                    return accent.soft(0.24);
                }
                const baseAlpha = root.stagedItems.length > 0 ? 0.12 : 0.08;
                const lift = chipMouse.containsPress ? 0.08 : chipMouse.containsMouse ? 0.04 : 0;
                return Qt.rgba(root.ink.r, root.ink.g, root.ink.b, baseAlpha + lift);
            }
            border.width: (root.chipDragHover || pocket.actuallyOpen) ? m.hairline : 0
            border.color: root.chipDragHover ? accent.accent : Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.5)
            scale: chipMouse.containsPress ? 0.95 : 1.0
            Behavior on color {
                enabled: motionTokens.animate
                ColorAnimation { duration: motionTokens.hover }
            }
            Behavior on scale {
                enabled: motionTokens.animate
                NumberAnimation {
                    duration: motionTokens.pressScale
                    easing.type: motionTokens.bezierEasing
                    easing.bezierCurve: motionTokens.tactileCurve
                }
            }

            FusionSpecularRim {
                objectName: "dragShelfChipRim"
                anchors.fill: parent
                radius: parent.radius
                inset: parent.border.width
                color: Qt.rgba(1, 1, 1, root.dark ? 0.16 : 0.82)
                visible: !chipMouse.containsPress && (root.chipDragHover || pocket.actuallyOpen || chipMouse.containsMouse)
            }

            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: root.stagedItems.length > 0
                ? i18ncp("@action:button top-bar chip", "Drag Shelf, 1 staged file", "Drag Shelf, %1 staged files", root.stagedItems.length)
                : i18nc("@action:button top-bar chip", "Drag Shelf, empty")
            Accessible.onPressAction: root.togglePocket(true)
            Keys.onSpacePressed: root.togglePocket(true)
            Keys.onReturnPressed: root.togglePocket(true)
            Keys.onEnterPressed: root.togglePocket(true)

            Rectangle {
                visible: chipPill.activeFocus
                anchors.fill: parent
                anchors.margins: -2
                radius: height / 2
                color: "transparent"
                border.width: 2
                border.color: accent.focusRing
            }

            RowLayout {
                id: chipRow
                anchors.centerIn: parent
                spacing: m.px(5)

                Kirigami.Icon {
                    source: "folder-drag-accept"
                    Layout.preferredWidth: m.px(14)
                    Layout.preferredHeight: m.px(14)
                    color: root.chipDragHover ? accent.accent : root.ink
                }

                Text {
                    id: chipCount
                    visible: root.stagedItems.length > 0
                    text: String(root.stagedItems.length)
                    textFormat: Text.PlainText
                    color: root.ink
                    font.family: m.displayFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: m.font(12)
                    font.features: ({ "tnum": 1 })
                }
            }

            MouseArea {
                id: chipMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.togglePocket(true)
            }

            ShelfDropArea {
                objectName: "chipDropArea"
            }
        }
    }

    // Leave room for file rows when the initially empty desktop widget fills up.
    fullRepresentation: Rectangle {
        id: fullRoot
        // The desktop style and the application color scheme can be changed independently.
        color: fullContent.surfaceColor
        radius: 16
        border.width: root.chipDragHover ? 1.5 : m.hairline
        border.color: root.chipDragHover ? accent.accent : fullContent.subtleBorder
        implicitWidth: fullContent.preferredWidth + m.px(24)
        implicitHeight: m.px(420)
        Layout.minimumWidth: m.px(280)
        Layout.minimumHeight: m.px(320)
        Layout.preferredWidth: implicitWidth
        Layout.preferredHeight: implicitHeight

        ShelfContent {
            id: fullContent
            objectName: "desktopShelfContent"
            anchors.fill: parent
            anchors.margins: m.px(12)
            maxHeight: height
            dragHovering: root.chipDragHover
            metrics: m
            motion: motionTokens
            dark: root.dark
            items: root.stagedItems
            actions: root.serviceActions
            actionsLoading: root.actionsLoading
            sendTargets: root.sendTargets
            sendTargetsLoading: root.sendTargetsLoading
            busy: root.busy
            statusMessage: root.statusMessage
            statusError: root.statusError
            autoClearOnDragOut: root.cfgAutoClearOnDragOut
            showCloseButton: false

            onFilesChosen: urls => root.stageUris(urls, false)
            onPickerFailed: root.pickerFailed()
            onClearAllRequested: root.clearAll()
            onRemoveItemRequested: itemPath => root.removeStagedPath(itemPath)
            onRemoveItemsRequested: paths => root.removeStagedPaths(paths)
            onRevealRequested: urls => root.revealInDolphin(urls)
            onCopyPathsRequested: paths => root.copyPaths(paths)
            onCreateZipRequested: paths => root.createZip(paths)
            onServiceActionRequested: (menuFile, actionId, paths) => root.runServiceAction(menuFile, actionId, paths)
            onSendKdeConnectRequested: (deviceId, deviceName, paths) => root.sendKdeConnect(deviceId, deviceName, paths)
            onSendLocalSendRequested: paths => root.sendLocalSend(paths)
        }

        ShelfDropArea {
            enabled: !fullContent.draggingOut && !fullContent.picking
        }

        Connections {
            target: Plasmoid
            enabled: root.desktopMode
            function onActivated() {
                if (root.stagedItems.length > 0) {
                    root.refreshPocketMeta();
                }
                fullContent.focusPicker();
            }
        }
    }
}
