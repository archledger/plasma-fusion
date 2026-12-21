// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore

import "../code/shelf.js" as Shelf

// Floating Drag Shelf pocket following Island.qml's exact Wayland PlasmaCore.Dialog pattern:
// CriticalNotification, Floating, NoBackground, no visualParent (no transientParent), no
// WindowStaysOnTopHint, and dynamic flags rebinding geometry via fit() on focusWanted changes.
//
// Stock KWin 6.8.4 SeatInterface DnD survival (KWin audit #62):
// - Never sets visible = false or flips window flags while containsDrag / dragActive is true.
// - Hide requests during an active drag are deferred until exited/dropped + settleHideTimer.
// - Orphaned drops arriving without an active dragEnter are ignored without mutating state.
PlasmaCore.Dialog {
    id: pocket

    required property FusionMetrics metrics
    required property bool dark
    required property rect availableArea
    required property string pocketEdge
    // [{ path, url, name, mime, icon, size, isDir }]
    required property var items

    property var actions: []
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
    property bool autoClearOnDragOut: false

    // Configurable timings for deterministic offscreen tests.
    property int settleDelayMs: 180
    property int focusDelayMs: 120

    // Logical open state (respects deferred hide during drag).
    property bool actuallyOpen: false
    onActuallyOpenChanged: if (!actuallyOpen) shelfContent.pickerButton = null
    property bool chipDragHover: false
    readonly property bool dragHovering: containsDrag || chipDragHover
    onChipDragHoverChanged: {
        if (chipDragHover) {
            settleHideTimer.stop();
        } else if (dragState.hideDeferred && !containsDrag) {
            settleHideTimer.restart();
        }
    }
    // Explicit DnD state machine from shelf.js (survives KWin pre-#62 orphaned drops).
    property var dragState: Shelf.createDragState()
    readonly property bool containsDrag: pocketDrop.containsDrag || Boolean(dragState.dragActive)
    readonly property bool hideDeferred: Boolean(dragState.hideDeferred)
    readonly property bool draggingOut: shelfContent.draggingOut

    signal filesDropped(var uris)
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

    readonly property real edgeMargin: metrics.px(12)
    readonly property real pad: metrics.px(12)
    readonly property real maxContentHeight: Math.max(metrics.px(220), availableArea.height - 2 * edgeMargin - 2 * pad)
    readonly property real maxFrameWidth: availableArea.width > 0
        ? Math.max(metrics.px(200), availableArea.width - 2 * edgeMargin)
        : shelfContent.preferredWidth + 2 * pad
    readonly property real targetWidth: Math.min(shelfContent.preferredWidth + 2 * pad, maxFrameWidth)
    readonly property real targetHeight: Math.max(metrics.px(160), shelfContent.implicitHeight + 2 * pad)

    property real shown: actuallyOpen ? 1 : 0
    Behavior on shown {
        enabled: motionTokens.animate
        NumberAnimation {
            duration: pocket.actuallyOpen ? motionTokens.popupIn : motionTokens.popupOut
            easing.type: motionTokens.bezierEasing
            easing.bezierCurve: pocket.actuallyOpen ? motionTokens.emphasizedCurve : motionTokens.exitCurve
        }
    }

    type: PlasmaCore.Dialog.CriticalNotification
    // No visualParent: floating shelf is independent of the top bar window so it never pins an
    // auto-hide panel open or creates a transient parent chain.
    location: PlasmaCore.Types.Floating
    backgroundHints: PlasmaCore.Dialog.NoBackground
    // Never flip flags while a drag is hovering (flag changes can recreate the wl_surface).
    property bool focusWanted: false
    flags: focusWanted ? 0 : Qt.WindowDoesNotAcceptFocus
    // Belt-and-suspenders survival invariant: never hide while containsDrag is true.
    visible: actuallyOpen || shown > 0 || containsDrag

    readonly property var placement: Shelf.pocketPosition(availableArea, frame.width, frame.height, pocketEdge, edgeMargin)
    x: placement.x
    y: placement.y

    // Rebind frame size and window coordinates after focus flag changes (same as Island.qml:
    // Dialog sizes mainItem to the window on external resize, breaking size bindings in Qt 6).
    function fit(): void {
        frame.width = Qt.binding(() => pocket.targetWidth);
        frame.height = Qt.binding(() => pocket.targetHeight);
        x = Qt.binding(() => pocket.placement.x);
        y = Qt.binding(() => pocket.placement.y);
    }

    function open(withFocus: bool): void {
        settleHideTimer.stop();
        dragState = Shelf.cancelDeferredHide(dragState);
        actuallyOpen = true;
        fit();
        Qt.callLater(pocket.fit);
        if (withFocus && !dragHovering) {
            takeFocusTimer.restart();
        }
    }

    function requestClose(): void {
        const res = Shelf.requestHide(dragState, dragHovering);
        dragState = res.state;
        if (!res.hideNow) {
            console.debug(log, "dragshelf: deferring pocket hide while drag is active");
            return;
        }
        takeFocusTimer.stop();
        focusWanted = false;
        actuallyOpen = false;
    }

    function handleDragEnter(hasUrls: bool): bool {
        if (draggingOut || shelfContent.picking) {
            return false;
        }
        const res = Shelf.onDragEnter(dragState, "pocket", hasUrls);
        dragState = res.state;
        if (res.accept) {
            settleHideTimer.stop();
            if (!actuallyOpen) {
                actuallyOpen = true;
            }
        }
        return res.accept;
    }

    function handleDragLeave(): void {
        const res = Shelf.onDragLeave(dragState, "pocket");
        dragState = res.state;
        if (res.scheduleSettle) {
            settleHideTimer.restart();
        }
    }

    function handleDrop(urlsOrText: var): bool {
        const res = Shelf.onDrop(dragState, "pocket");
        dragState = res.state;
        if (res.orphaned || !res.accept) {
            console.debug(log, "dragshelf: ignoring orphaned drop on pocket");
            return false;
        }
        const uris = Shelf.extractDropUris(urlsOrText);
        if (uris.length > 0) {
            filesDropped(uris);
        }
        if (res.scheduleSettle) {
            settleHideTimer.restart();
        }
        return uris.length > 0;
    }

    onFocusWantedChanged: {
        fit();
        Qt.callLater(pocket.fit);
        if (focusWanted) {
            Qt.callLater(() => {
                if (pocket.actuallyOpen && pocket.focusWanted && !pocket.dragHovering && !shelfContent.picking) {
                    pocket.requestActivate();
                    shelfContent.forceActiveFocus();
                }
            });
        }
    }

    onAvailableAreaChanged: Qt.callLater(pocket.fit)
    onPocketEdgeChanged: Qt.callLater(pocket.fit)

    mainItem: Item {
        id: frame
        width: pocket.targetWidth
        height: pocket.targetHeight
        opacity: pocket.shown

        LoggingCategory {
            id: log
            name: "org.plasmafusion.dragshelf"
            defaultLogLevel: LoggingCategory.Warning
        }

        Motion {
            id: motionTokens
        }

        FusionAccent {
            id: pocketAccent
            dark: pocket.dark
        }

        Timer {
            id: takeFocusTimer
            interval: Math.max(10, pocket.focusDelayMs)
            repeat: false
            onTriggered: {
                if (pocket.actuallyOpen && !pocket.dragHovering) {
                    pocket.focusWanted = true;
                }
            }
        }

        Timer {
            id: settleHideTimer
            interval: Math.max(10, pocket.settleDelayMs)
            repeat: false
            onTriggered: {
                const res = Shelf.onSettleTimer(pocket.dragState, pocketDrop.containsDrag);
                pocket.dragState = res.state;
                if (res.hideNow) {
                    takeFocusTimer.stop();
                    pocket.focusWanted = false;
                    pocket.actuallyOpen = false;
                }
            }
        }

        Rectangle {
            id: surface
            objectName: "shelfPocketSurface"
            anchors.fill: parent
            radius: 16
            color: shelfContent.surfaceColor
            border.width: pocket.containsDrag ? 1.5 : pocket.metrics.hairline
            border.color: pocket.containsDrag
                ? pocketAccent.accent
                : (pocket.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(20 / 255, 24 / 255, 39 / 255, 0.12))
            clip: true
            Behavior on border.color {
                enabled: motionTokens.animate
                ColorAnimation { duration: motionTokens.hover }
            }

            FusionSpecularRim {
                objectName: "shelfPocketRim"
                anchors.fill: parent
                radius: parent.radius
                inset: parent.border.width
                color: Qt.rgba(1, 1, 1, pocket.dark ? 0.16 : 0.88)
                z: 2
            }

            // Clicking the pocket frame when it opened focusless (drag hover) grants keyboard
            // focus so Escape and Tab navigation work cleanly.
            MouseArea {
                anchors.fill: parent
                Accessible.ignored: true
                onPressed: mouse => {
                    if (!pocket.focusWanted && !pocket.dragHovering) {
                        pocket.focusWanted = true;
                    }
                    mouse.accepted = false;
                }
            }

            ShelfContent {
                id: shelfContent
                objectName: "pocketShelfContent"
                x: pocket.pad
                y: pocket.pad
                width: Math.max(0, frame.width - 2 * pocket.pad)
                metrics: pocket.metrics
                motion: motionTokens
                dark: pocket.dark
                items: pocket.items
                actions: pocket.actions
                actionsLoading: pocket.actionsLoading
                sendTargets: pocket.sendTargets
                sendTargetsLoading: pocket.sendTargetsLoading
                busy: pocket.busy
                statusMessage: pocket.statusMessage
                statusError: pocket.statusError
                dragHovering: pocket.dragHovering
                autoClearOnDragOut: pocket.autoClearOnDragOut
                maxHeight: pocket.maxContentHeight
                showCloseButton: true

                onCloseRequested: pocket.requestClose()
                onPickingChanged: {
                    if (picking && !pocket.dragHovering) {
                        takeFocusTimer.stop();
                        pocket.focusWanted = true;
                    }
                }
                onFilesChosen: urls => pocket.filesChosen(urls)
                onPickerFailed: pocket.pickerFailed()
                onClearAllRequested: pocket.clearAllRequested()
                onRemoveItemRequested: path => pocket.removeItemRequested(path)
                onRemoveItemsRequested: paths => pocket.removeItemsRequested(paths)
                onDragOutCompleted: (paths, dropAction) => pocket.dragOutCompleted(paths, dropAction)
                onRevealRequested: urls => pocket.revealRequested(urls)
                onCopyPathsRequested: paths => pocket.copyPathsRequested(paths)
                onCreateZipRequested: paths => pocket.createZipRequested(paths)
                onServiceActionRequested: (menuFile, actionId, paths) => pocket.serviceActionRequested(menuFile, actionId, paths)
                onSendKdeConnectRequested: (deviceId, deviceName, paths) => pocket.sendKdeConnectRequested(deviceId, deviceName, paths)
                onSendLocalSendRequested: paths => pocket.sendLocalSendRequested(paths)
            }

            DropArea {
                id: pocketDrop
                objectName: "pocketDropArea"
                anchors.fill: parent
                keys: ["text/uri-list"]
                onEntered: drag => {
                    if (!drag.hasUrls || !Shelf.hasFileUrl(drag.urls)) {
                        drag.accepted = false;
                        return;
                    }
                    drag.accepted = pocket.handleDragEnter(true);
                }
                onExited: pocket.handleDragLeave()
                onDropped: drop => {
                    const raw = drop.hasUrls ? Array.from(drop.urls).map(u => String(u)) : String(drop.text || "");
                    if (pocket.handleDrop(raw)) {
                        drop.accept(Qt.CopyAction);
                    } else {
                        drop.accepted = false;
                    }
                }
            }
        }
    }

    readonly property alias motion: motionTokens
    readonly property alias content: shelfContent
}
