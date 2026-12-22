// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.taskmanager as TaskManager

import "sources"
import "../code/chips.js" as Chips

// Live chips (LiveChips board, docs/parts/shell-livechips.md): at the start of the top bar's right
// cluster, what uses the microphone, the camera or the screen, who controls this computer or has
// signed in over SSH, paired-phone battery, and what runs on its own (a screen recording, a timed
// Keep awake). Nothing active: the widget is hidden and the bar is as without it. While the top
// bar of this screen is hidden (barHidden) or the user enabled alwaysShowIsland, the floating Live
// Activity pill shows at the top centre of the screen (offset below the top bar when visible).
PlasmoidItem {
    id: root

    // Debug output for tests: QT_LOGGING_RULES="org.plasmafusion.livechips.debug=true".
    LoggingCategory {
        id: log
        name: "org.plasmafusion.livechips"
        defaultLogLevel: LoggingCategory.Warning
    }

    FusionMetrics {
        id: m
        area: Plasmoid.containment ? Plasmoid.containment.availableScreenRect : Qt.rect(0, 0, 1440, 900)
    }

    // ---- the sources (optional QML modules load through Loaders)
    Loader {
        id: microphoneSource
        asynchronous: true
        source: "sources/Microphone.qml"
    }
    Loader {
        id: cameraSource
        asynchronous: true
        source: "sources/Camera.qml"
    }
    Loader {
        id: phoneBatterySource
        asynchronous: true
        source: "sources/PhoneBattery.qml"
    }
    StatusItems {
        id: statusItems
    }
    RemoteLogins {
        id: remoteLogins
    }
    KeepAwake {
        id: keepAwake
        appletRoot: root
    }

    // Opt-in always-available Live Activity pill, or auto-hidden top bar.
    readonly property bool islandEnabled: Plasmoid.configuration.barHidden || Plasmoid.configuration.alwaysShowIsland

    // The island's media and full-screen sources run whenever the island is enabled.
    Loader {
        id: mediaSource
        active: root.islandEnabled
        asynchronous: true
        source: "sources/Media.qml"
    }
    // Plasma's own OSD notices stay gated on barHidden ONLY so visible top bars never show
    // duplicate volume/brightness OSDs alongside Plasma's own pop-up.
    Loader {
        id: osdSource
        active: Plasmoid.configuration.barHidden
        source: "sources/Osd.qml"
    }
    Loader {
        id: fullScreenSource
        active: root.islandEnabled
        sourceComponent: FullScreen {
            screenGeometry: root.screenGeometry
        }
    }

    // Open windows for interactive Camera Focus (requestActivate) and Close (requestClose when
    // IsClosable; never kill by PID). Only inspected while a camera is active.
    property int tasksRevision: 0
    TaskManager.TasksModel {
        id: cameraTasks
        filterByScreen: false
        filterByVirtualDesktop: false
        filterByActivity: false
        groupMode: TaskManager.TasksModel.GroupDisabled
        onRowsInserted: if (root.cameraInUse) root.tasksRevision++
        onRowsRemoved: if (root.cameraInUse) root.tasksRevision++
        onDataChanged: if (root.cameraInUse) root.tasksRevision++
        onModelReset: if (root.cameraInUse) root.tasksRevision++
    }
    function snapshotCameraWindows(): var {
        const atm = TaskManager.AbstractTasksModel;
        const out = [];
        const count = cameraTasks.rowCount();
        for (let row = 0; row < count; ++row) {
            const idx = cameraTasks.index(row, 0);
            const isWin = cameraTasks.data(idx, atm.IsWindow) === true;
            if (!isWin) {
                continue;
            }
            out.push({
                row: row,
                appId: String(cameraTasks.data(idx, atm.AppId) || ""),
                appName: String(cameraTasks.data(idx, atm.AppName) || ""),
                pid: Number(cameraTasks.data(idx, atm.AppPid) || 0),
                closable: cameraTasks.data(idx, atm.IsClosable) === true,
                isWindow: true
            });
        }
        return out;
    }
    function focusCameraReader(reader: var): void {
        const match = Chips.matchCameraWindow(reader, snapshotCameraWindows());
        if (!match) {
            return;
        }
        const idx = cameraTasks.index(match.row, 0);
        if (idx.valid) {
            console.debug(log, "livechips: focus camera window row " + match.row + " (" + match.appName + ")");
            cameraTasks.requestActivate(idx);
            expanded = false;
        }
    }
    function closeCameraReader(reader: var): void {
        const match = Chips.matchCameraWindow(reader, snapshotCameraWindows(), true);
        if (!match) {
            return;
        }
        const idx = cameraTasks.index(match.row, 0);
        if (idx.valid && cameraTasks.data(idx, TaskManager.AbstractTasksModel.IsClosable) === true) {
            console.debug(log, "livechips: requestClose camera window row " + match.row + " (" + match.appName + ")");
            cameraTasks.requestClose(idx);
        }
    }

    readonly property var microphoneApps: microphoneSource.item ? microphoneSource.item.apps : []
    readonly property bool cameraInUse: cameraSource.item ? cameraSource.item.inUse : false
    readonly property var cameraNames: cameraSource.item ? cameraSource.item.cameras : []
    readonly property var cameraReaders: {
        void tasksRevision;
        if (!cameraInUse || !cameraSource.item) {
            return [];
        }
        const raw = cameraSource.item.readers || [];
        if (raw.length === 0) {
            return [];
        }
        const windows = snapshotCameraWindows();
        return raw.map(r => {
            const focusMatch = Chips.matchCameraWindow(r, windows, false);
            const closeMatch = Chips.matchCameraWindow(r, windows, true);
            return {
                name: r.name,
                pid: r.pid,
                appId: r.appId,
                camera: r.camera,
                device: r.device,
                source: r.source,
                canFocus: focusMatch !== null,
                canClose: closeMatch !== null && closeMatch.closable === true
            };
        });
    }
    readonly property var phoneBatteries: phoneBatterySource.item ? phoneBatterySource.item.devices : []
    readonly property var screenSessions: statusItems.portal.filter(s => s.kind === "screen")
    readonly property var remoteSessions: statusItems.portal.filter(s => s.kind === "remote")
    readonly property var capsule: Chips.capsule({
        "microphone": microphoneApps.length > 0,
        "camera": cameraInUse,
        "screen": screenSessions.length > 0,
        "remote": remoteSessions.length > 0,
        "ssh": remoteLogins.inUse
    })
    readonly property bool hasPanelContent: capsule.kinds.length > 0 || phoneBatteries.length > 0
    readonly property bool quietShown: keepAwake.quietText !== ""
    readonly property bool anything: hasPanelContent || statusItems.recording !== null || keepAwake.inUse || quietShown
    readonly property bool dark: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
    readonly property rect screenGeometry: Plasmoid.containment ? Plasmoid.containment.screenGeometry : Qt.rect(0, 0, 0, 0)
    readonly property real screenTopInset: Chips.screenTopInset(
        Plasmoid.containment ? Plasmoid.containment.availableScreenRect : null,
        root.screenGeometry
    )

    // ---- the island (board Island.dc.html)
    readonly property var media: mediaSource.item
    readonly property var islandContent: Chips.island({
        "privacy": capsule.kinds,
        "recording": statusItems.recording !== null,
        "keepAwake": keepAwake.inUse,
        "quiet": root.quietShown,
        "music": media !== null && media.playing,
        "musicOpened": island.opened === "music",
        "musicPlayer": media !== null && !!media.player,
        "phoneBattery": phoneBatteries.length > 0,
        "fullScreen": fullScreenSource.item ? fullScreenSource.item.active : false,
        // An island opened by a click stays as it is (a notice would close it), and notices only
        // show in the island while the top bar is hidden.
        "notice": Plasmoid.configuration.barHidden && osdSource.item && island.opened === "" ? osdSource.item.notice : null
    })
    readonly property var islandRows: Chips.islandRows(microphoneApps.map(a => ({ name: a.name, muted: a.muted })),
                                                       root.cameraReaders, cameraInUse,
                                                       root.cameraNames, statusItems.portal, remoteLogins.sessions)
    Island {
        id: island
        metrics: m
        dark: root.dark
        barHidden: Plasmoid.configuration.barHidden
        alwaysShow: Plasmoid.configuration.alwaysShowIsland
        screenTopInset: root.screenTopInset
        screenGeometry: root.screenGeometry
        content: root.islandContent
        rows: root.islandRows
        recording: statusItems.recording
        keepAwakeLeft: keepAwake.inUse ? keepAwake.remaining : null
        quietText: keepAwake.quietText
        media: root.media
        phoneBatteries: root.phoneBatteries
        pendingDisconnectId: remoteLogins.pendingDisconnectId
        onStopRecording: statusItems.stopRecording()
        onOpenKeepAwake: keepAwake.open("keepawake")
        onOpenQuiet: keepAwake.open("quiet-session")
        onFocusCamera: row => root.focusCameraReader({ name: row.app, pid: row.pid, appId: row.appId })
        onCloseCamera: row => root.closeCameraReader({ name: row.app, pid: row.pid, appId: row.appId })
        onCancelDisconnect: remoteLogins.cancelDisconnect()
        onRowAction: row => {
            if (row.action === "mute" || row.action === "unmute") {
                // the app's streams together: Mute while any of them records, Unmute them all
                for (const i of row.microphones) {
                    if (i >= 0 && i < root.microphoneApps.length && root.microphoneApps[i].muted !== (row.action === "mute")) {
                        root.microphoneApps[i].setMuted(row.action === "mute");
                    }
                }
            } else if (row.action === "stop" || row.action === "end") {
                statusItems.endSession(row.session);
            } else if (row.action === "disconnect") {
                remoteLogins.requestDisconnect(row.login);
            }
        }
    }
    // The tablet KWin script made Plasma's pop-up on this screen transparent: show its notice.
    Connections {
        target: Plasmoid.configuration
        function onNoticeRequestChanged() {
            if (osdSource.item && String(Plasmoid.configuration.noticeRequest) !== "") {
                osdSource.item.request();
            }
        }
    }

    // Test hook: [General] islandRequest "open:NONCE" or "close:NONCE" opens or closes the island.
    Connections {
        target: Plasmoid.configuration
        function onIslandRequestChanged() {
            const request = String(Plasmoid.configuration.islandRequest);
            console.debug(log, "livechips: islandRequest " + request);
            if (request.startsWith("open:")) {
                island.open(island.items[0] || "");
            } else if (request.startsWith("close:")) {
                island.close();
            }
        }
    }

    // What the chips show, for the session tests ("livechips: state ...", debug output).
    readonly property string summary: JSON.stringify({
        capsule: capsule.kinds,
        tint: capsule.tintKind,
        recording: statusItems.recording ? statusItems.recording.time : null,
        keepAwake: keepAwake.inUse ? keepAwake.remaining.total : 0,
        phone: phoneBatteries.length > 0 ? phoneBatteries[0].percent : null
    })
    onSummaryChanged: console.debug(log, "livechips: state " + summary)
    // Test hook: the chips' places once the panel has laid the widget out again, when a chip comes
    // or goes (not when only the recording's time or Keep awake's moves on).
    readonly property string layoutKey: Chips.layoutKey(capsule.kinds, statusItems.recording, keepAwake.inUse,
                                                      phoneBatteries.length > 0, quietShown)
    onLayoutKeyChanged: chipsReport.restart()
    Timer {
        id: chipsReport
        interval: 400
        onTriggered: {
            const row = root.compactRepresentationItem ? root.compactRepresentationItem.chipRow : null;
            if (row) {
                console.debug(log, "livechips: chips at " + row.report());
            }
        }
    }
    // The panel closes when nothing is left in it.
    onHasPanelContentChanged: if (!hasPanelContent && expanded) expanded = false

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    Plasmoid.status: expanded ? PlasmaCore.Types.RequiresAttentionStatus
                              : anything ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
    Plasmoid.icon: "security-medium"
    preferredRepresentation: compactRepresentation
    activationTogglesExpanded: false
    toolTipMainText: ""
    toolTipSubText: ""

    Connections {
        target: Plasmoid
        function onActivated() {
            if (root.hasPanelContent) {
                root.expanded = !root.expanded;
            }
        }
    }

    compactRepresentation: Item {
        readonly property alias chipRow: chips
        Layout.minimumWidth: root.anything ? chips.implicitWidth : 0
        Layout.preferredWidth: root.anything ? chips.implicitWidth : 0
        Layout.maximumWidth: root.anything ? chips.implicitWidth : 0
        Layout.preferredHeight: chips.implicitHeight

        ChipRow {
            id: chips
            anchors.centerIn: parent
            metrics: m
            dark: root.dark
            capsule: root.capsule
            recording: statusItems.recording
            keepAwakeOn: keepAwake.inUse
            keepAwakeLeft: keepAwake.remaining
            quietText: keepAwake.quietText
            phoneBatteries: root.phoneBatteries
            panelOpen: root.expanded
            onCapsuleClicked: root.expanded = !root.expanded
            onPhoneClicked: root.expanded = !root.expanded
            onStopRecording: statusItems.stopRecording()
            onKeepAwakeClicked: keepAwake.open("keepawake")
            onQuietClicked: keepAwake.open("quiet-session")
        }
        // On hover the panel shows as the capsule's tooltip (the board's "click or hover"), not
        // while the pop-up is open.
        PlasmaCore.ToolTipArea {
            x: chips.x + chips.capsuleItem.x
            y: chips.y + chips.capsuleItem.y
            width: chips.capsuleItem.width
            height: chips.capsuleItem.height
            visible: chips.capsuleItem.visible
            active: !root.expanded
            interactive: true
            location: Plasmoid.location
            mainItem: InUsePanel {
                hover: true
                metrics: m
                dark: root.dark
                microphoneApps: root.microphoneApps
                cameraApps: root.cameraReaders
                cameraNames: root.cameraNames
                cameraInUse: root.cameraInUse
                portalSessions: statusItems.portal
                logins: remoteLogins.sessions
                phoneBatteries: root.phoneBatteries
                pendingDisconnectId: remoteLogins.pendingDisconnectId
                onEndSession: key => statusItems.endSession(key)
                onFocusCamera: reader => root.focusCameraReader(reader)
                onCloseCamera: reader => root.closeCameraReader(reader)
                onDisconnectSession: id => remoteLogins.requestDisconnect(id)
                onCancelDisconnect: remoteLogins.cancelDisconnect()
            }
        }
        // Paired-phone chip hover tooltip showing plain-text device name and battery details.
        PlasmaCore.ToolTipArea {
            x: chips.x + chips.phoneItem.x
            y: chips.y + chips.phoneItem.y
            width: chips.phoneItem.width
            height: chips.phoneItem.height
            visible: chips.phoneItem.visible
            active: !root.expanded
            interactive: true
            location: Plasmoid.location
            mainItem: InUsePanel {
                hover: true
                metrics: m
                dark: root.dark
                microphoneApps: root.microphoneApps
                cameraApps: root.cameraReaders
                cameraNames: root.cameraNames
                cameraInUse: root.cameraInUse
                portalSessions: statusItems.portal
                logins: remoteLogins.sessions
                phoneBatteries: root.phoneBatteries
                pendingDisconnectId: remoteLogins.pendingDisconnectId
                onEndSession: key => statusItems.endSession(key)
                onFocusCamera: reader => root.focusCameraReader(reader)
                onCloseCamera: reader => root.closeCameraReader(reader)
                onDisconnectSession: id => remoteLogins.requestDisconnect(id)
                onCancelDisconnect: remoteLogins.cancelDisconnect()
            }
        }
    }

    fullRepresentation: InUsePanel {
        metrics: m
        dark: root.dark
        microphoneApps: root.microphoneApps
        cameraApps: root.cameraReaders
        cameraNames: root.cameraNames
        cameraInUse: root.cameraInUse
        portalSessions: statusItems.portal
        logins: remoteLogins.sessions
        phoneBatteries: root.phoneBatteries
        pendingDisconnectId: remoteLogins.pendingDisconnectId
        onEndSession: key => statusItems.endSession(key)
        onFocusCamera: reader => root.focusCameraReader(reader)
        onCloseCamera: reader => root.closeCameraReader(reader)
        onDisconnectSession: id => remoteLogins.requestDisconnect(id)
        onCancelDisconnect: remoteLogins.cancelDisconnect()
        onCloseRequested: root.expanded = false
    }
}
