/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Offscreen QML regression harness for per-workspace layout stabilization (BE-1..BE-16) and
    P1 backend tiling ergonomics (SmartGaps, DefaultWorkspaceLayout, AutoFloatApps/PiP,
    Toggle Window Floating, Spatial Directional Focus/Swap, Focus-on-Close sibling preference).
*/

import QtQuick
import QtCore
import org.kde.kwin as KWinStubs
import org.kde.plasma.workspace.dbus as DBusStubs

Item {
    id: harness

    property string scenario: "desktop-layout-regressions"
    property bool done: false
    property var problems: []
    property int checks: 0
    property var script: null
    property var provider: null
    property var steps: []
    property int stepIndex: 0
    property double stepSince: 0

    function fail(message) {
        problems = problems.concat([message]);
    }

    function expect(condition, message) {
        checks += 1;
        if (!condition) {
            fail(message);
        }
    }

    function sameRect(a, b, tol) {
        const eps = tol === undefined ? 1e-3 : tol;
        return !!a && !!b
            && Math.abs(a.x - b.x) <= eps
            && Math.abs(a.y - b.y) <= eps
            && Math.abs(a.width - b.width) <= eps
            && Math.abs(a.height - b.height) <= eps;
    }

    function shortcutNamed(targetScript, name) {
        const s = targetScript || script;
        if (!s) {
            return null;
        }
        for (let i = 0; i < s.data.length; ++i) {
            const child = s.data[i]?.item || s.data[i];
            if (child && child.name === name) {
                return child;
            }
        }
        return null;
    }

    Component {
        id: fakeDesktop
        QtObject {
            property string id: ""
            property string name: ""
            property bool _destroyed: false
        }
    }

    Component {
        id: fakeOutput
        QtObject {
            property string name: ""
            property rect geometry: Qt.rect(0, 0, 1440, 900)
            property real devicePixelRatio: 1
        }
    }

    Component {
        id: fakeWindow
        QtObject {
            property string internalId: ""
            property rect frameGeometry: Qt.rect(80, 100, 500, 400)
            property var requestedGeometry: null
            property bool _holdRequested: false
            onFrameGeometryChanged: {
                if (!_holdRequested) {
                    requestedGeometry = frameGeometry;
                }
            }
            property bool deleted: false
            property bool normalWindow: true
            property bool hidden: false
            property bool modal: false
            property bool specialWindow: false
            property bool moveable: true
            property bool resizeable: true
            property bool minimized: false
            property bool fullScreen: false
            property var tile: null
            property int maximizeMode: 0
            property bool keepAbove: false
            property bool onAllDesktops: false
            property var desktops: []
            property var activities: []
            property var output: null
            property string resourceClass: ""
            property string desktopFileName: ""
            property string caption: ""
            property string captionNormal: ""
            property string windowRole: ""
            property bool x11Client: false
            property var minSize: ({ width: 1, height: 1 })
            property var maxSize: ({ width: 2147483647, height: 2147483647 })
            property var clientGeometry: null
            property bool move: false
            property bool resize: false
            property int pid: 0
            property bool appletPopup: false
            property bool dock: false
            property bool desktopWindow: false
            property bool skipTaskbar: false
            property bool skipSwitcher: false
            signal interactiveMoveResizeStarted()
            signal interactiveMoveResizeFinished()
            signal transientRestorationCompleted(rect restoredFrame)
            signal maximizedAboutToChange(int mode)
            signal maximizedChanged()
        }
    }

    component X11Window: QtObject {
        property string internalId: ""
        property rect frameGeometry: Qt.rect(620, 100, 500, 400)
        property var requestedGeometry: null
        property bool _holdRequested: false
        onFrameGeometryChanged: {
            if (!_holdRequested) {
                requestedGeometry = frameGeometry;
            }
        }
        property bool deleted: false
        property bool normalWindow: true
        property bool hidden: false
        property bool modal: false
        property bool specialWindow: false
        property bool moveable: true
        property bool resizeable: true
        property bool minimized: false
        property bool fullScreen: false
        property var tile: null
        property int maximizeMode: 0
        property bool keepAbove: false
        property bool onAllDesktops: false
        property var desktops: []
        property var activities: []
        property var output: null
        property string resourceClass: "steam"
        property string desktopFileName: "steam"
        property string caption: "Steam"
        property string captionNormal: "Steam"
        property string windowRole: ""
        property var minSize: ({ width: 1, height: 1 })
        property var maxSize: ({ width: 2147483647, height: 2147483647 })
        property var clientGeometry: null
        property bool move: false
        property bool resize: false
        property int pid: 0
        property bool appletPopup: false
        property bool dock: false
        property bool desktopWindow: false
        property bool skipTaskbar: false
        property bool skipSwitcher: false
        signal interactiveMoveResizeStarted()
        signal interactiveMoveResizeFinished()
        signal transientRestorationCompleted(rect restoredFrame)
        signal maximizedAboutToChange(int mode)
        signal maximizedChanged()
    }

    Component {
        id: fakeX11Window
        X11Window {}
    }

    QtObject {
        id: facade
        readonly property string grantedToken: "{a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d}"
        property var entries: ({})
        property var tracked: ({})
        property bool treeAlive: false
        property int nextGeneration: 0
        property var owned: null
        property rect masterRect: Qt.rect(0, 34, 720, 866)
        property var floatings: ({})
        property int nextWorkspaceRevision: 0
        property var workspaceLayoutStatuses: ({})
        property var workspaceBatchLog: []
        property bool forceNextWorkspaceBusy: false
        property bool simulateFractionalScaleSnap: false
        property bool forceNextSuperseded: false
        property bool deferNextWorkspaceCommit: false
        property bool deferNextZoomCommit: false
        property bool deferNextWorkspaceRestore: false
        property int deferredWorkspaceRevision: 0
        readonly property var leaf: ({ transient: true })

        signal treeChanged()
        signal workspaceLayoutMismatch(var revision, var frame)
        signal workspaceLayoutSettled(var revision)

        function plain(r) {
            return { x: r.x, y: r.y, width: r.width, height: r.height };
        }
        function registerProvider(item) {
            return grantedToken;
        }
        function trackWindow(w, key) {
            if (tracked[String(w.internalId)] !== undefined) {
                return false;
            }
            tracked[String(w.internalId)] = key;
            return true;
        }
        function windowBinding(w) {
            return tracked[String(w.internalId)] || "";
        }
        function record(token, rev, w, rect, seq, origin) {
            const key = tracked[String(w.internalId)];
            if (key !== undefined) {
                entries[key] = plain(rect);
            }
            return 0;
        }
        function snapshot() {
            return { entries: entries };
        }
        function hasTree() {
            return treeAlive;
        }
        function masterWindowRect() {
            return masterRect;
        }
        function floatingFrame(w) {
            const f = floatings[String(w.internalId)];
            return f ? Qt.rect(f.x, f.y, f.width, f.height) : Qt.rect(0, 0, 0, 0);
        }
        function settleWindow(w, token) {
            return 1;
        }
        function createTile(output, desktop, rect) {
            nextGeneration += 1;
            treeAlive = true;
            return { result: 0, generation: nextGeneration };
        }
        function admitTile(gen, w, key, token) {
            floatings[String(w.internalId)] = plain(w.frameGeometry);
            owned = w;
            w.tile = leaf;
            w.requestedGeometry = masterRect;
            w.frameGeometry = masterRect;
            return 0;
        }
        function releaseTile(gen) {
            const prev = owned;
            owned = null;
            if (prev) {
                prev.tile = null;
            }
            treeAlive = false;
            treeChanged();
            return 0;
        }
        function restoreWindow(w) {
            const back = floatings[String(w.internalId)];
            delete floatings[String(w.internalId)];
            if (owned === w) {
                owned = null;
                w.tile = null;
            }
            if (back) {
                const frame = Qt.rect(back.x, back.y, back.width, back.height);
                w.requestedGeometry = frame;
                w.frameGeometry = frame;
            }
            KWinStubs.Workspace.activeWindow = w;
        }
        function resizeMasterWidth(gen, w, fraction, token) {
            return { result: 0, target: masterRect };
        }
        function placeStackWindow(gen, w, cell, token) {
            w.requestedGeometry = cell;
            w.frameGeometry = cell;
            return 0;
        }
        function enableLayoutTransitions(gen, token) {
            return true;
        }
        function restoreLayoutMasterWindow(gen, w, token) {
            restoreWindow(w);
            return true;
        }
        function restoreLayoutStackWindow(gen, w, frame, token) {
            w.requestedGeometry = frame;
            w.frameGeometry = frame;
            return true;
        }
        function workspaceLayoutMinimum(w) {
            return { width: w.minSize.width, height: w.minSize.height };
        }
        function announceWorkspaceOverflow(w, output, desktop, token) {
            return true;
        }
        function applyWorkspaceLayout(output, desktop, cells, restoring, token) {
            const ids = cells.map(c => c.id);
            workspaceBatchLog = workspaceBatchLog.concat([{ output: output.name, desktop: String(desktop.id), ids: ids, restoring: restoring }]);
            if (token !== grantedToken) {
                return 8;
            }
            if (!restoring && forceNextWorkspaceBusy) {
                forceNextWorkspaceBusy = false;
                return 3; // Busy
            }
            const ws = KWinStubs.Workspace;
            // The native controller rejects the entire batch if one target has a tile.
            if (cells.some(cell => ws.windows.find(w => w.internalId === cell.id)?.tile)) {
                return 7;
            }
            if (!restoring) {
                for (let i = 0; i < cells.length; ++i) {
                    const cell = cells[i];
                    const w = ws.windows.find(item => String(item.internalId) === cell.id);
                    // KWin rejects overlapping non-restore targets in a single batch.
                    const r = cell.frame;
                    if (cells.slice(0, i).some(({ frame: t }) => r.x < t.x + t.width
                            && t.x < r.x + r.width && r.y < t.y + t.height && t.y < r.y + r.height)) {
                        return 2;
                    }
                    // Real KWin rejects minimized, X11, and unfit (minSize / maxSize) windows in workspace batches.
                    if (!w || w.deleted || w.minimized || w.x11Client === true
                            || String(w).indexOf("X11Window") >= 0
                            || w.output !== output
                            || !(w.desktops || []).some(d => String(d.id) === String(desktop.id))
                            || cell.frame.width < w.minSize.width || cell.frame.height < w.minSize.height
                            || (w.maxSize && (cell.frame.width > w.maxSize.width || cell.frame.height > w.maxSize.height))) {
                        return 2;
                    }
                }
            }
            const scale = output.devicePixelRatio || 1;
            for (let i = 0; i < cells.length; ++i) {
                const cell = cells[i];
                const w = ws.windows.find(item => String(item.internalId) === cell.id);
                if (!w) {
                    continue;
                }
                let frame = cell.frame;
                if (!restoring && simulateFractionalScaleSnap && scale !== 1) {
                    const snap = v => Math.floor(v * scale) / scale;
                    frame = Qt.rect(cell.frame.x, cell.frame.y, snap(cell.frame.width - 0.1), snap(cell.frame.height - 0.1));
                }
                w._holdRequested = true;
                w.requestedGeometry = cell.frame;
                w.frameGeometry = frame;
                w._holdRequested = false;
            }
            return 0;
        }
        function applyWorkspaceLayoutDetailed(output, desktop, cells, restoring, token) {
            const result = applyWorkspaceLayout(output, desktop, cells, restoring, token);
            if (result !== 0) {
                return { result: result, revision: 0 };
            }
            const revision = ++nextWorkspaceRevision;
            if (!restoring && deferNextZoomCommit && cells.length === 1) {
                deferNextZoomCommit = false;
                deferNextWorkspaceCommit = true;
            }
            if (forceNextSuperseded) {
                forceNextSuperseded = false;
                workspaceLayoutStatuses[String(revision)] = 3;
            } else if (restoring ? deferNextWorkspaceRestore : deferNextWorkspaceCommit) {
                if (restoring) {
                    deferNextWorkspaceRestore = false;
                } else {
                    deferNextWorkspaceCommit = false;
                }
                deferredWorkspaceRevision = revision;
                workspaceLayoutStatuses[String(revision)] = 0;
            } else {
                workspaceLayoutStatuses[String(revision)] = 1;
            }
            return { result: 0, revision: revision };
        }
        function workspaceLayoutStatus(revision) {
            return workspaceLayoutStatuses[String(revision)] || 0;
        }
    }

    // Transient-only facade (has resizeMasterWidth/createTile/admitTile/restoreWindow, NO applyWorkspaceLayout).
    QtObject {
        id: transientOnlyFacade
        readonly property string grantedToken: "{b2c3d4e5-f6a7-4b8c-9d0e-1f2a3b4c5d6e}"
        property var entries: ({})
        property var tracked: ({})
        property bool treeAlive: false
        property int nextGeneration: 0
        property var owned: null
        property rect masterRect: Qt.rect(0, 34, 720, 866)
        property var floatings: ({})
        property int admitBusyCount: 0
        readonly property var leaf: ({ transient: true })

        signal treeChanged()

        function plain(r) {
            return { x: r.x, y: r.y, width: r.width, height: r.height };
        }
        function registerProvider(item) {
            return grantedToken;
        }
        function trackWindow(w, key) {
            if (tracked[String(w.internalId)] !== undefined) {
                return false;
            }
            tracked[String(w.internalId)] = key;
            return true;
        }
        function windowBinding(w) {
            return tracked[String(w.internalId)] || "";
        }
        function record(token, rev, w, rect, seq, origin) {
            const key = tracked[String(w.internalId)];
            if (key !== undefined) {
                entries[key] = plain(rect);
            }
            return 0;
        }
        function snapshot() {
            return { entries: entries };
        }
        function hasTree() {
            return treeAlive;
        }
        function masterWindowRect() {
            return masterRect;
        }
        function floatingFrame(w) {
            const f = floatings[String(w.internalId)];
            return f ? Qt.rect(f.x, f.y, f.width, f.height) : Qt.rect(0, 0, 0, 0);
        }
        function settleWindow(w, token) {
            return 1;
        }
        function createTile(output, desktop, rect) {
            nextGeneration += 1;
            treeAlive = true;
            return { result: 0, generation: nextGeneration };
        }
        function admitTile(gen, w, key, token) {
            if (admitBusyCount > 0) {
                admitBusyCount -= 1;
                return 3; // Busy (admitAgain retries)
            }
            floatings[String(w.internalId)] = plain(w.frameGeometry);
            owned = w;
            w.tile = leaf;
            w.requestedGeometry = masterRect;
            w.frameGeometry = masterRect;
            return 0;
        }
        function releaseTile(gen) {
            const prev = owned;
            owned = null;
            if (prev) {
                prev.tile = null;
            }
            treeAlive = false;
            treeChanged();
            return 0;
        }
        function restoreWindow(w) {
            const back = floatings[String(w.internalId)];
            delete floatings[String(w.internalId)];
            if (owned === w) {
                owned = null;
                w.tile = null;
            }
            if (back) {
                const frame = Qt.rect(back.x, back.y, back.width, back.height);
                w.requestedGeometry = frame;
                w.frameGeometry = frame;
            }
            KWinStubs.Workspace.activeWindow = w;
        }
        function resizeMasterWidth(gen, w, fraction, token) {
            return { result: 0, target: masterRect };
        }
        function placeStackWindow(gen, w, cell, token) {
            w.requestedGeometry = cell;
            w.frameGeometry = cell;
            return 0;
        }
        function enableLayoutTransitions(gen, token) {
            return true;
        }
        function restoreLayoutMasterWindow(gen, w, token) {
            restoreWindow(w);
            return true;
        }
        function restoreLayoutStackWindow(gen, w, frame, token) {
            w.requestedGeometry = frame;
            w.frameGeometry = frame;
            return true;
        }
    }

    function addWin(id, appId, rect, desktop, output, extra) {
        const ws = KWinStubs.Workspace;
        const props = Object.assign({
            internalId: id,
            desktopFileName: appId,
            resourceClass: appId,
            caption: appId,
            frameGeometry: rect,
            requestedGeometry: rect
        }, extra || {});
        delete props._useX11Type;
        const w = (extra && extra._useX11Type ? fakeX11Window : fakeWindow).createObject(harness, props);
        w.desktops = [desktop];
        w.output = output;
        ws.windows = ws.windows.concat([w]);
        ws.windowAdded(w);
        return w;
    }

    function closeWin(w) {
        const ws = KWinStubs.Workspace;
        w.deleted = true;
        ws.windows = ws.windows.filter(item => item !== w);
        ws.windowRemoved(w);
    }

    function focusWin(w) {
        const ws = KWinStubs.Workspace;
        ws.activeWindow = w;
        ws.windowActivated(w);
    }

    function notifyCalls() {
        return DBusStubs.SessionBus.calls.filter(
            call => call.message.service === "org.freedesktop.Notifications"
                && call.message.member === "Notify");
    }

    function osdCalls() {
        return DBusStubs.SessionBus.calls.filter(
            call => call.message.service === "org.kde.plasmashell"
                && call.message.path === "/org/kde/osdService"
                && call.message.iface === "org.kde.osdService"
                && call.message.member === "showText");
    }

    function loadPlacementScript() {
        const url = "file://" + packagesRoot + "/scripts/plasmafusion-placement/contents/ui/main.qml";
        const comp = Qt.createComponent(url);
        if (comp.status !== Component.Ready) {
            fail("placement main.qml failed to load: " + comp.errorString());
            return null;
        }
        const obj = comp.createObject(harness);
        if (!obj) {
            fail("placement main.qml createObject returned null");
        }
        return obj;
    }

    function findChildByName(parentObj, name) {
        if (!parentObj) {
            return null;
        }
        for (let i = 0; i < parentObj.data.length; ++i) {
            const c = parentObj.data[i];
            if (c && c.objectName === name) {
                return c;
            }
        }
        return null;
    }

    function runProviderQuery(p, outputName, reqNum) {
        const rows = [{ id: 101, consumer: "test-bar", request: reqNum, version: 1, intent: "query", outputName: outputName }];
        p.replyOwner = ":1.99";
        p.reader.service = ":1.99";
        p.reading = true;
        p.readFinished(JSON.stringify({ start: Date.now(), rows: rows, widgets: [101], empty: [], truncated: false }));
        const row = p.requests.find(r => r.id === 101);
        return row ? p.frameFor(row) : null;
    }

    Timer {
        id: stepper
        interval: 20
        repeat: true
        onTriggered: harness.advanceStep()
    }

    function startSteps(list) {
        steps = list;
        stepIndex = 0;
        stepSince = Date.now();
        stepper.start();
    }

    function advanceStep() {
        if (stepIndex >= steps.length) {
            stepper.stop();
            done = true;
            return;
        }
        const step = steps[stepIndex];
        let ready = false;
        try {
            ready = step.until();
        } catch (e) {
            fail("step '" + step.name + "' condition threw: " + e);
            stepper.stop();
            done = true;
            return;
        }
        if (ready) {
            stepIndex += 1;
            stepSince = Date.now();
            try {
                step.run();
            } catch (e) {
                fail("step '" + step.name + "' threw: " + e);
                stepper.stop();
                done = true;
            }
            if (stepIndex >= steps.length) {
                stepper.stop();
                done = true;
            }
            return;
        }
        if (Date.now() - stepSince > 4000) {
            fail("step timed out: " + step.name);
            stepper.stop();
            done = true;
        }
    }

    Component.onCompleted: {
        try {
            runAll();
        } catch (e) {
            fail("harness threw: " + e);
            done = true;
        }
    }

    function runAll() {
        const ws = KWinStubs.Workspace;
        const out1 = fakeOutput.createObject(harness, { name: "Virtual-1", geometry: Qt.rect(0, 0, 1440, 900), devicePixelRatio: 1 });
        const out2 = fakeOutput.createObject(harness, { name: "Virtual-2", geometry: Qt.rect(1440, 0, 1440, 900), devicePixelRatio: 1 });
        const d1 = fakeDesktop.createObject(harness, { id: "desk-1", name: "Work" });
        const d2 = fakeDesktop.createObject(harness, { id: "desk-2", name: "Design" });

        ws.screens = [out1];
        ws.activeScreen = out1;
        ws.desktops = [d1, d2];
        ws.currentDesktop = d1;
        ws.maximizeArea = Qt.rect(0, 34, 1440, 866);
        ws.outputAreas = ({});
        ws.outputDesktops = ({});
        ws.windows = [];
        ws.activeWindow = null;
        ws.currentActivity = "act-1";
        ws.activities = ["act-1", "act-2"];
        ws.transientTilingImpl = () => facade;

        KWin.writeConfig("MasterFraction", 0.5);
        KWin.writeConfig("StackGap", 8);
        KWin.writeConfig("SmartGaps", false);
        KWin.writeConfig("DefaultWorkspaceLayout", "floating");
        KWin.writeConfig("AutoFloatApps", "");
        KWin.writeConfig("IgnoreApps", "");
        KWin.writeConfig("LayoutSwitchOsd", true);

        script = loadPlacementScript();
        if (!script) {
            done = true;
            return;
        }
        provider = findChildByName(script, "layoutProvider");
        expect(provider !== null, "layoutProvider child found");

        const scTileWs = shortcutNamed(script, "Plasma Fusion: Tile Workspace");
        const scUseMs = shortcutNamed(script, "Plasma Fusion: Use Master/Stack Layout");
        const scUseDw = shortcutNamed(script, "Plasma Fusion: Use Dwindle Layout");
        const scUseCol = shortcutNamed(script, "Plasma Fusion: Use Columns Layout");
        const scTileZoom = shortcutNamed(script, "Plasma Fusion: Toggle Tile Zoom");
        const scFocusMaster = shortcutNamed(script, "Plasma Fusion: Tile Focus Master");
        const scFocusNext = shortcutNamed(script, "Plasma Fusion: Tile Focus Next");
        const scFocusPrev = shortcutNamed(script, "Plasma Fusion: Tile Focus Previous");
        const scPromote = shortcutNamed(script, "Plasma Fusion: Promote Window to Master");
        const scWidth = shortcutNamed(script, "Plasma Fusion: Toggle Master Column Width");
        const scToggleFloat = shortcutNamed(script, "Plasma Fusion: Toggle Window Floating");
        const scFocusLeft = shortcutNamed(script, "Plasma Fusion: Tile Focus Left");
        const scFocusRight = shortcutNamed(script, "Plasma Fusion: Tile Focus Right");
        const scFocusUp = shortcutNamed(script, "Plasma Fusion: Tile Focus Up");
        const scFocusDown = shortcutNamed(script, "Plasma Fusion: Tile Focus Down");
        const scSwapLeft = shortcutNamed(script, "Plasma Fusion: Tile Swap Left");
        const scSwapRight = shortcutNamed(script, "Plasma Fusion: Tile Swap Right");
        const scSwapUp = shortcutNamed(script, "Plasma Fusion: Tile Swap Up");
        const scSwapDown = shortcutNamed(script, "Plasma Fusion: Tile Swap Down");

        expect(scToggleFloat !== null && scToggleFloat.sequence === "", "P1: Toggle Window Floating shortcut registered unbound");
        expect(scUseCol !== null && scUseCol.sequence === "" && scUseCol.text === "Switch workspace layout to Columns",
            "P2/P3: Use Columns Layout shortcut registered unbound with exact text");
        expect(scTileZoom !== null && scTileZoom.sequence === "" && scTileZoom.text === "Toggle zoom for the active tiled window",
            "P2/P3: Toggle Tile Zoom shortcut registered unbound with exact text");
        expect(scFocusLeft !== null && scFocusRight !== null && scFocusUp !== null && scFocusDown !== null,
            "P1: Spatial focus shortcuts registered");
        expect(scSwapLeft !== null && scSwapRight !== null && scSwapUp !== null && scSwapDown !== null,
            "P1: Spatial swap shortcuts registered");

        // The full-profile VM lanes read these events from KWin's journal.
        const tileOn = "plasmafusion-placement: tiling: on (";
        const tileOff = "plasmafusion-placement: tiling: off";
        scTileWs.activated();
        scTileWs.activated();
        expect(KWin.journalLines(tileOn).length === 0 && KWin.journalLines(tileOff).length === 0,
            "An empty workspace does not report tiling or restoring windows");

        // =====================================================================
        // BE-1 + BE-4: Per-workspace shortcuts (selectPolicy, focus*, toggle) & icon
        // =====================================================================
        const w1 = addWin("be1-a", "org.kde.konsole", Qt.rect(80, 100, 500, 400), d1, out1);
        const w2 = addWin("be1-b", "org.kde.dolphin", Qt.rect(180, 140, 500, 400), d1, out1);
        const w3 = addWin("be1-c", "org.kde.kwrite", Qt.rect(280, 180, 500, 400), d1, out1);
        focusWin(w1);

        // Use Master/Stack shortcut switches per-workspace desktop layout (persisted + provider updated).
        scUseMs.activated();
        expect(script.desktopLayout("desk-1") === "master-stack", "BE-1: Use Master/Stack sets per-workspace layout");
        expect(!facade.treeAlive, "BE-1: Use Master/Stack does not spawn legacy transient tree");
        expect(sameRect(w1.frameGeometry, Qt.rect(0, 34, 716, 866)), "BE-1: w1 placed in master cell");

        // Focus Next / Previous / Master follow KWin stacking order (top-most first: w1 -> w3 -> w2).
        scFocusNext.activated();
        expect(ws.activeWindow === w3, "BE-1: Tile Focus Next moves from master w1 to top stack w3");
        scFocusNext.activated();
        expect(ws.activeWindow === w2, "BE-1: Tile Focus Next moves from w3 to second stack w2");
        scFocusPrev.activated();
        expect(ws.activeWindow === w3, "BE-1: Tile Focus Previous moves from w2 to w3");
        scFocusMaster.activated();
        expect(ws.activeWindow === w1, "BE-1: Tile Focus Master returns to w1");

        // Use Dwindle shortcut switches per-workspace desktop to Dwindle.
        scUseDw.activated();
        expect(script.desktopLayout("desk-1") === "dwindle", "BE-1: Use Dwindle switches per-workspace layout");
        expect(!facade.treeAlive, "BE-1: Use Dwindle creates no transient tree");

        // Tile Workspace restores the floats, then remembers Dwindle on the next toggle.
        const beforeOn = KWin.journalLines(tileOn).length;
        const beforeOff = KWin.journalLines(tileOff).length;
        scTileWs.activated();
        expect(script.desktopLayout("desk-1") === "floating", "BE-1/BE-4: Tile Workspace toggles tiled desktop to Floating");
        expect(!facade.treeAlive, "BE-1/BE-4: Tile Workspace never creates conflicting transient tree");
        expect(sameRect(w1.frameGeometry, Qt.rect(80, 100, 500, 400)), "BE-1: Floating toggle restores w1 baseline");
        const offLines = KWin.journalLines(tileOff);
        expect(offLines.length === beforeOff + 1 && offLines[beforeOff] === tileOff,
            "Tile Workspace reports the restored floats");

        w1.minSize = { width: 1500, height: 100 };
        scTileWs.activated();
        expect(script.desktopLayout("desk-1") === "floating" && KWin.journalLines(tileOn).length === beforeOn,
            "A refused workspace layout does not report success");
        w1.minSize = { width: 1, height: 1 };

        facade.deferNextWorkspaceCommit = true;
        scTileWs.activated();
        expect(script.desktopLayout("desk-1") === "dwindle", "BE-1: Tile Workspace re-toggle restores remembered Dwindle mode");
        expect(!facade.treeAlive, "BE-1/BE-4: Tile Workspace re-toggle uses workspace layout, not transient tree");
        expect(KWin.journalLines(tileOn).length === beforeOn, "An unsettled toggle does not report success");
        const toggleRevision = facade.deferredWorkspaceRevision;
        facade.workspaceLayoutStatuses[String(toggleRevision)] = 1;
        facade.workspaceLayoutSettled(toggleRevision);
        const onLines = KWin.journalLines(tileOn);
        expect(onLines.length === beforeOn + 1 && onLines[beforeOn] === tileOn + "dwindle)",
            "Tile Workspace reports the settled layout once");

        // BE-4 defense-in-depth: if a legacy transient session IS active when selectPolicy/setDesktopLayout runs,
        // it tears down cleanly instead of deadlocking with layout-busy.
        scTileWs.activated(); // back to floating
        expect(script.desktopLayout("desk-1") === "floating", "BE-4 setup: desktop floating");
        const tilerObj = findChildByName(script, "tiler");
        expect(!!tilerObj, "tiler child accessible for legacy transient setup");
        if (tilerObj) {
            tilerObj.start({ window: w1, desktop: d1, activity: "act-1", output: out1 });
            expect(facade.treeAlive && tilerObj.session.active, "BE-4 setup: legacy transient session active");
            scUseDw.activated();
            expect(!tilerObj.session.active && !facade.treeAlive && script.desktopLayout("desk-1") === "dwindle",
                "BE-4: switching desktop layout tears down active transient session cleanly instead of layout-busy");
        }

        // BE-1 notification icon check: trigger a refusal notification and check icon != preferences-system-windows.
        DBusStubs.SessionBus.calls = [];
        w3.minSize = { width: 1500, height: 100 };
        scUseMs.activated();
        const notices = notifyCalls();
        expect(notices.length >= 1, "BE-1: refusal emits workspace layout notification");
        if (notices.length >= 1) {
            const iconArg = String(notices[0].message.arguments[2] || "");
            expect(iconArg === "view-grid" || iconArg === "window-duplicate",
                "BE-1: refusal notification uses symbolic icon name, got: " + iconArg);
        }
        w3.minSize = { width: 1, height: 1 };

        // =====================================================================
        // BE-2: Minimize Dead Hole + Batch Poison + Baseline Preservation
        // =====================================================================
        scUseMs.activated();
        expect(script.desktopLayout("desk-1") === "master-stack", "BE-2 setup: Master/Stack with 3 windows");
        // Minimize master w1: peers w3 (top stack -> promoted master) and w2 immediately reflow to 100% coverage!
        w1.minimized = true;
        expect(w3.frameGeometry.x === 0 && w3.frameGeometry.width === 716
            && w2.frameGeometry.x === 724 && w2.frameGeometry.width === 716 && w2.frameGeometry.height === 866,
            "BE-2: minimizing master immediately reflows w3/w2 to fill screen (w3=" + w3.frameGeometry + ", w2=" + w2.frameGeometry + ")");
        // Open 4th window w4 while w1 is minimized: batch must NOT include minimized w1!
        facade.workspaceBatchLog = [];
        const w4 = addWin("be2-d", "org.kde.kate", Qt.rect(300, 220, 480, 360), d1, out1);
        const batchHadMinimized = facade.workspaceBatchLog.some(b => b.ids.includes("be1-a"));
        expect(!batchHadMinimized, "BE-2: minimized window must not be passed in subsequent admission batches");
        expect(w4.frameGeometry.x === 724 && w4.frameGeometry.width === 716,
            "BE-2: newcomer w4 tiles cleanly while w1 is minimized, got " + w4.frameGeometry);
        closeWin(w4);
        // Unminimize w1: must re-insert cleanly AND preserve original float [80, 100, 500, 400] on Floating!
        w1.minimized = false;
        expect(w1.frameGeometry.x === 724 && w1.frameGeometry.width === 716,
            "BE-2: unminimizing w1 re-inserts it into active layout, got " + w1.frameGeometry);
        scTileWs.activated(); // to floating
        expect(sameRect(w1.frameGeometry, Qt.rect(80, 100, 500, 400)),
            "BE-2: unminimized window preserves its original floating baseline, got " + w1.frameGeometry);
        closeWin(w1);
        closeWin(w2);
        closeWin(w3);

        // =====================================================================
        // BE-3: Fractional-Scale Zero-Displacement Click False Detach
        // =====================================================================
        out1.devicePixelRatio = 1.25;
        facade.simulateFractionalScaleSnap = true;
        const wf1 = addWin("be3-a", "org.kde.konsole", Qt.rect(50, 80, 500, 400), d1, out1);
        const wf2 = addWin("be3-b", "org.kde.dolphin", Qt.rect(600, 80, 500, 400), d1, out1);
        focusWin(wf1);
        scUseDw.activated();
        const wf2WidthBeforeClick = wf2.frameGeometry.width;
        wf1.interactiveMoveResizeStarted();
        wf1.interactiveMoveResizeFinished();
        expect(Math.abs(wf2.frameGeometry.width - wf2WidthBeforeClick) <= 1,
            "BE-3: zero-displacement titlebar click at 1.25x scale must not detach wf1 (wf2 width " + wf2WidthBeforeClick + " -> " + wf2.frameGeometry.width + ")");
        // Tiny 1px wiggle within <=2px threshold also treated as no-op click.
        wf1.interactiveMoveResizeStarted();
        wf1.frameGeometry = Qt.rect(wf1.frameGeometry.x + 1, wf1.frameGeometry.y + 1, wf1.frameGeometry.width, wf1.frameGeometry.height);
        wf1.interactiveMoveResizeFinished();
        expect(Math.abs(wf2.frameGeometry.width - wf2WidthBeforeClick) <= 1,
            "BE-3: <=2px click wiggle must not detach wf1");
        // Genuine drag still detaches cleanly!
        wf1.interactiveMoveResizeStarted();
        wf1.frameGeometry = Qt.rect(220, 180, 500, 400);
        wf1.requestedGeometry = wf1.frameGeometry;
        wf1.interactiveMoveResizeFinished();
        expect(wf2.frameGeometry.width >= 1438,
            "BE-3: real user drag still detaches wf1 and expands wf2, got wf2=" + wf2.frameGeometry);
        facade.simulateFractionalScaleSnap = false;
        out1.devicePixelRatio = 1;
        scTileWs.activated(); // floating
        closeWin(wf1);
        closeWin(wf2);

        // =====================================================================
        // BE-5: Live QML Dwindle 4->3 removal proportional scaling
        // =====================================================================
        const wd1 = addWin("be5-a", "org.kde.konsole", Qt.rect(40, 60, 400, 300), d1, out1);
        const wd2 = addWin("be5-b", "org.kde.dolphin", Qt.rect(60, 80, 400, 300), d1, out1);
        const wd3 = addWin("be5-c", "org.kde.kwrite", Qt.rect(80, 100, 400, 300), d1, out1);
        const wd4 = addWin("be5-d", "org.kde.kate", Qt.rect(100, 120, 400, 300), d1, out1);
        focusWin(wd1);
        scUseDw.activated();
        closeWin(wd1);
        // Stacking order top-first puts wd4 top-right (expands to full top 1440px), wd3 and wd2 in
        // the bottom inner split (must stay balanced ~716px each, not 1.82x-8.03x skewed!).
        expect(Math.abs(wd3.frameGeometry.width - wd2.frameGeometry.width) <= 2 && wd3.frameGeometry.width >= 714,
            "BE-5: closing outer Dwindle tile keeps inner split balanced, got wd3=" + wd3.frameGeometry.width + " wd2=" + wd2.frameGeometry.width);
        scTileWs.activated(); // floating
        closeWin(wd2);
        closeWin(wd3);
        closeWin(wd4);

        // =====================================================================
        // BE-6: XWayland / X11 window does not poison desktop tiling
        // =====================================================================
        const wx1 = addWin("be6-wl1", "org.kde.konsole", Qt.rect(40, 80, 480, 360), d1, out1);
        const wx2 = addWin("be6-wl2", "org.kde.dolphin", Qt.rect(560, 80, 480, 360), d1, out1);
        const wxX11Flag = addWin("be6-x11-flag", "org.kde.kcalc", Qt.rect(200, 200, 360, 300), d1, out1, { x11Client: true });
        const wxX11Class = addWin("be6-x11-cls", "steam", Qt.rect(620, 200, 420, 320), d1, out1, { _useX11Type: true });
        focusWin(wx1);
        scUseDw.activated();
        expect(script.desktopLayout("desk-1") === "dwindle", "BE-6: desktop enters Dwindle despite X11 windows present");
        expect(sameRect(wx1.frameGeometry, Qt.rect(0, 34, 716, 866)) && sameRect(wx2.frameGeometry, Qt.rect(724, 34, 716, 866)),
            "BE-6: Wayland windows tile 50/50 while X11 windows stay floating");
        expect(sameRect(wxX11Flag.frameGeometry, Qt.rect(200, 200, 360, 300))
            && sameRect(wxX11Class.frameGeometry, Qt.rect(620, 200, 420, 320)),
            "BE-6: X11 windows remain untouched at their floating rects");
        // Opening a new X11 window on an active tiled desktop must not emit 'does not fit'.
        const noticesBeforeX11 = notifyCalls().length;
        const wxX11Late = addWin("be6-x11-late", "legacy-x11", Qt.rect(300, 300, 360, 280), d1, out1, { _useX11Type: true });
        expect(notifyCalls().length === noticesBeforeX11 && sameRect(wxX11Late.frameGeometry, Qt.rect(300, 300, 360, 280)),
            "BE-6: late X11 window floats silently without poisoning view or notifying");
        scTileWs.activated(); // floating
        closeWin(wx1);
        closeWin(wx2);
        closeWin(wxX11Flag);
        closeWin(wxX11Class);
        closeWin(wxX11Late);

        // =====================================================================
        // BE-7: WorkspaceSets on tiled desktop transitions desktop to Floating
        // =====================================================================
        const ws1 = addWin("be7-a", "org.kde.konsole", Qt.rect(80, 100, 500, 400), d1, out1);
        const ws2 = addWin("be7-b", "org.kde.dolphin", Qt.rect(620, 100, 500, 400), d1, out1);
        focusWin(ws1);
        scUseMs.activated();
        expect(script.desktopLayout("desk-1") === "master-stack", "BE-7 setup: Master/Stack active");
        script.wsApplyRuleToWindow(ws1, { desktopId: "org.kde.konsole", desktop: 1, screen: "Virtual-1", x: 0, y: 0, width: 0.5, height: 1 }, null, null);
        expect(script.desktopLayout("desk-1") === "floating",
            "BE-7: applying Workspace Set custom geometry transitions tiled desktop to Floating");
        const ws3 = addWin("be7-c", "org.kde.elisa", Qt.rect(300, 240, 400, 320), d1, out1);
        expect(sameRect(ws3.frameGeometry, Qt.rect(300, 240, 400, 320)),
            "BE-7: next launched app after Workspace Set does not tile full-screen over set, got " + ws3.frameGeometry);
        // Transient master case: wsApplyRuleToWindow ends transient session cleanly if w === session.master.
        if (tilerObj) {
            tilerObj.start({ window: ws1, desktop: d1, activity: "act-1", output: out1 });
            expect(tilerObj.session.active && tilerObj.session.master === ws1, "BE-7b setup: transient master active");
            script.wsApplyRuleToWindow(ws1, { desktopId: "org.kde.konsole", desktop: 1, screen: "Virtual-1", x: 0.1, y: 0.1, width: 0.4, height: 0.5 }, null, null);
            expect(!tilerObj.session.active && !facade.treeAlive, "BE-7b: wsApplyRuleToWindow ends transient session for master");
        }
        closeWin(ws1);
        closeWin(ws2);
        closeWin(ws3);

        // =====================================================================
        // BE-10: Master/Stack flexes MasterFraction for System Settings (907x634) on 1440x866
        // =====================================================================
        KWin.writeConfig("MasterFraction", 0.55);
        KWinStubs.Options.configChanged();
        const ss = addWin("be10-ss", "systemsettings", Qt.rect(100, 80, 920, 650), d1, out1, { minSize: { width: 907, height: 634 } });
        const ssPeer = addWin("be10-kw", "org.kde.kwrite", Qt.rect(200, 120, 520, 400), d1, out1, { minSize: { width: 508, height: 200 } });
        focusWin(ss);
        scUseMs.activated();
        expect(script.desktopLayout("desk-1") === "master-stack", "BE-10: Master/Stack accepts System Settings 907px on 1440x866");
        expect(ss.frameGeometry.width >= 907 && ssPeer.frameGeometry.width >= 508
            && ss.frameGeometry.width + 8 + ssPeer.frameGeometry.width === 1440,
            "BE-10: Master/Stack flexed column widths cleanly: ss=" + ss.frameGeometry + " peer=" + ssPeer.frameGeometry);
        scTileWs.activated(); // floating
        closeWin(ss);
        closeWin(ssPeer);
        KWin.writeConfig("MasterFraction", 0.5);
        KWinStubs.Options.configChanged();

        // =====================================================================
        // BE-11: Live Options.configChanged refits StackGap, MasterFraction, SmartGaps
        // =====================================================================
        const wc1 = addWin("be11-a", "org.kde.konsole", Qt.rect(60, 80, 480, 360), d1, out1);
        const wc2 = addWin("be11-b", "org.kde.dolphin", Qt.rect(580, 80, 480, 360), d1, out1);
        focusWin(wc1);
        scUseMs.activated();
        expect(wc2.frameGeometry.x - (wc1.frameGeometry.x + wc1.frameGeometry.width) === 8, "BE-11 setup: initial gap 8px");
        KWin.writeConfig("StackGap", 24);
        KWin.writeConfig("MasterFraction", 0.6);
        KWinStubs.Options.configChanged();
        const gapAfterCfg = wc2.frameGeometry.x - (wc1.frameGeometry.x + wc1.frameGeometry.width);
        expect(gapAfterCfg === 24 && wc1.frameGeometry.width === 852,
            "BE-11: Options.configChanged live-refits gap=24 and fraction=0.6 (gap=" + gapAfterCfg + ", w1=" + wc1.frameGeometry.width + ")");
        KWin.writeConfig("StackGap", 8);
        KWin.writeConfig("MasterFraction", 0.5);
        KWinStubs.Options.configChanged();

        // =====================================================================
        // BE-13: promoteWorkspaceMaster & toggleWorkspaceMasterWidth refresh view.area & view.gap
        // =====================================================================
        ws.maximizeArea = Qt.rect(0, 34, 1400, 866);
        focusWin(wc2);
        scPromote.activated();
        const viewAfterPromote = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(viewAfterPromote && viewAfterPromote.area.width === 1400 && viewAfterPromote.gap === 8,
            "BE-13: promoteWorkspaceMaster refreshes view.area and view.gap");
        ws.maximizeArea = Qt.rect(0, 34, 1440, 866);
        scWidth.activated();
        const viewAfterWidth = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(viewAfterWidth && viewAfterWidth.area.width === 1440 && viewAfterWidth.gap === 8,
            "BE-13: toggleWorkspaceMasterWidth refreshes view.area and view.gap");
        scTileWs.activated(); // floating

        // =====================================================================
        // BE-15: Explicit isSettled flag (superseded batch st=3 does not snapshot) & multi-monitor tiled
        // =====================================================================
        scUseDw.activated(); // settled dwindle on d1/out1
        const viewBeforeSup = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(viewBeforeSup && viewBeforeSup.isSettled === true, "BE-15: confirmed st=1 view marks isSettled=true");
        facade.forceNextSuperseded = true;
        scUseMs.activated(); // superseded st=3 during switch
        // After superseded switch, settled snapshot must not be overwritten with an unsettled layout.
        if (tilerObj) {
            const viewNow = tilerObj.activeWorkspaceView();
            if (viewNow) {
                expect(viewNow.settled === null || viewNow.settled.mode === "dwindle",
                    "BE-15: superseded batch does not pollute settled snapshot");
            }
        }
        // Multi-monitor: secondary output tiled reports tiled=true for its own bar even when focus is on out1!
        ws.screens = [out1, out2];
        ws.outputAreas = { "Virtual-1": Qt.rect(0, 34, 1440, 866), "Virtual-2": Qt.rect(1440, 34, 1440, 866) };
        ws.outputDesktops = { "Virtual-1": d1, "Virtual-2": d2 };
        ws.screensChanged();
        const wOut2 = addWin("be15-out2", "org.kde.kate", Qt.rect(1500, 100, 480, 360), d2, out2);
        focusWin(wOut2);
        scUseDw.activated(); // tiles d2 on out2
        focusWin(wc1); // focus back on out1 (which is floating or d1)
        const frameOut2 = runProviderQuery(provider, "Virtual-2", 1);
        expect(frameOut2 && frameOut2.tiled === true && frameOut2.desktopLayout === "dwindle",
            "BE-15: multi-monitor LayoutProvider reports tiled=true for secondary output even when primary holds focus, got " + JSON.stringify(frameOut2));
        focusWin(wOut2);
        scTileWs.activated(); // d2 back to floating
        closeWin(wOut2);
        ws.screens = [out1];
        ws.outputAreas = ({});
        ws.outputDesktops = ({});
        ws.screensChanged();
        focusWin(wc1);
        if (script.desktopLayout("desk-1") !== "floating") {
            scTileWs.activated();
        }
        closeWin(wc1);
        closeWin(wc2);

        // #394 / #395: the ordering observed on Full with three Wayland clients.
        const floats = [Qt.rect(100, 90, 425, 331), Qt.rect(360, 220, 425, 331),
                        Qt.rect(620, 350, 425, 331)];
        const cells = [Qt.rect(0, 34, 716, 866), Qt.rect(724, 471, 716, 429),
                       Qt.rect(724, 34, 716, 429)];
        const rightColumn = Qt.rect(724, 34, 716, 866);
        const maximizeCases = ["maximizeMaster", "maximizeBottom", "maximizeTop"];
        for (const scenario of [...maximizeCases, "closeMaximized",
                                "fullscreen", "moved", "firstOut", "lastOut",
                                "settled", "delayed", "paused", "zoom", "sameSize"]) {
            const restore = floats.slice();
            if (scenario === "sameSize") {
                restore[1] = Qt.rect(360, 220, cells[1].width, cells[1].height);
            }
            const clients = restore.map((rect, i) =>
                addWin(scenario + i, "org.example." + scenario + i, rect, d1, out1));
            const [a, b, c] = clients;
            const checkFrames = (frames, step) => clients.forEach((w, i) =>
                expect(sameRect(w.frameGeometry, frames[i]),
                    scenario + " " + step + " client " + i + " got " + w.frameGeometry));
            ws.screens = [out1, out2];
            focusWin(a);
            facade.deferNextWorkspaceCommit = scenario === "delayed" || scenario === "paused";
            scUseMs.activated();
            checkFrames(cells, "initial");
            const overlapping = scenario === "firstOut" || scenario === "lastOut";
            const maximized = scenario === "closeMaximized" ? 0 : maximizeCases.indexOf(scenario);
            if (maximized >= 0) {
                const w = clients[maximized];
                focusWin(w);
                // Wayland commits the new frame before announcing the mode change.
                w.maximizedAboutToChange(3);
                w.frameGeometry = ws.maximizeArea;
                w.maximizeMode = 3;
                w.maximizedChanged();
                expect(sameRect((w === a ? c : a).frameGeometry, cells[0])
                    && sameRect((w === b ? c : b).frameGeometry, rightColumn),
                    scenario + " survivors reflow");
                if (scenario === "closeMaximized") {
                    // C is next in line when A closes, even if C is still fullscreen.
                    c.moveable = c.resizeable = false;
                    c.frameGeometry = out1.geometry;
                    c.fullScreen = true;
                    expect(sameRect(b.frameGeometry, ws.maximizeArea), "B fills the workspace");
                    closeWin(a);
                    clients.shift();
                    restore.shift();
                    c.frameGeometry = cells[0];
                    c.moveable = c.resizeable = true;
                    c.fullScreen = false;
                    tilerObj.reconcilePreferred();
                    checkFrames([rightColumn, cells[0]], "restore after close");
                } else {
                    w.maximizedAboutToChange(0);
                    w.frameGeometry = cells[maximized];
                    w.maximizeMode = 0;
                    w.maximizedChanged();
                    tilerObj.reconcilePreferred();
                    checkFrames(cells, "restore");
                }
                focusWin(b);
                scFocusMaster.activated();
                expect(ws.activeWindow === (scenario === "closeMaximized" ? c : a),
                    scenario + " focus master");
            } else if (scenario === "fullscreen" || scenario === "moved" || overlapping) {
                if (scenario === "fullscreen") {
                    // An all-activities master also belongs to a second, later-created view.
                    ws.currentActivity = "act-2";
                    focusWin(b);
                    tilerObj.reconcilePreferred();
                    ws.currentActivity = "act-1";
                    focusWin(a);
                    tilerObj.reconcilePreferred();
                }
                // XdgToplevel commits the frame before announcing the new fullscreen state.
                a.moveable = a.resizeable = false;
                a.frameGeometry = out1.geometry;
                a.fullScreen = true;
                expect(sameRect(c.frameGeometry, cells[0]), "fullscreen: survivors reflow");
                if (overlapping) {
                    // C temporarily occupies A's slot. Exclude C as well, leaving only B.
                    c.moveable = c.resizeable = false;
                    c.frameGeometry = out1.geometry;
                    c.fullScreen = true;
                    expect(sameRect(b.frameGeometry, ws.maximizeArea), "B fills the empty workspace");
                }
                const returns = !overlapping ? [a] : scenario === "firstOut" ? [a, c] : [c, a];
                for (const w of returns) {
                    w.frameGeometry = cells[0];
                    w.moveable = w.resizeable = true;
                    w.fullScreen = false;
                    tilerObj.reconcilePreferred();
                }
                checkFrames(cells, "exit");
                focusWin(b);
                scFocusMaster.activated();
                expect(ws.activeWindow === a, "fullscreen: A is master again");
                if (overlapping) {
                    // KWin tracked C's ordinary fullscreen exit to the temporary master
                    // cell. Its later automatic return to the stack did not replace that.
                    ws.screens = [out1];
                    b.requestedGeometry = floats[1];
                    c.requestedGeometry = cells[0];
                    ws.screens = [out1, out2];
                    clients.forEach(w => { w.frameGeometry = w.requestedGeometry; });
                    checkFrames(cells, "reconnect after fullscreen");
                }
                if (scenario === "moved") {
                    restore[0] = Qt.rect(120, 110, 500, 380);
                    a.interactiveMoveResizeStarted();
                    a.frameGeometry = restore[0];
                    a.interactiveMoveResizeFinished();
                    ws.screens = [out1];
                    expect(sameRect(a.frameGeometry, restore[0]), "keep an intervening user move");
                }
            } else {
                const expected = cells.slice();
                if (scenario === "zoom") {
                    scTileZoom.activated();
                    expected[0] = ws.maximizeArea;
                }
                for (let cycle = 0; cycle < 2; ++cycle) {
                    const paused = scenario === "paused" && cycle === 0;
                    if ((scenario === "delayed" || paused) && cycle === 0) {
                        b.frameGeometry = floats[1];
                        b.requestedGeometry = cells[1];
                        if (!paused) {
                            facade.workspaceLayoutStatuses[String(facade.deferredWorkspaceRevision)] = 3;
                        }
                    }
                    ws.screens = [out1];
                    if (!paused) {
                        b.frameGeometry = cells[1];
                    }
                    // PlacementTracker requests the old positions before screensChanged.
                    clients.forEach((w, i) => { w.requestedGeometry = restore[i]; });
                    if (scenario === "sameSize") {
                        b.frameGeometry = restore[1]; // a move without resize commits synchronously
                    }
                    const waitForZoom = scenario === "zoom" && cycle === 0;
                    const waitForPeers = scenario === "zoom" && cycle === 1;
                    facade.deferNextZoomCommit = waitForZoom;
                    facade.deferNextWorkspaceCommit = waitForPeers;
                    ws.screens = [out1, out2];
                    if (waitForPeers || waitForZoom) {
                        const revision = facade.deferredWorkspaceRevision;
                        const zoomView = tilerObj.activeWorkspaceView();
                        expect(sameRect(a.requestedGeometry, expected[0]),
                            "replace the zoom replay before the client gets its old configure");
                        expect(!zoomView.isSettled, "zoom confirmation waits for both native batches");
                        facade.workspaceLayoutStatuses[String(revision)] = 1;
                        facade.workspaceLayoutSettled(revision);
                        expect(zoomView.isSettled, "zoom confirmed after both batches settle");
                    }
                    if (paused) {
                        facade.workspaceLayoutStatuses[String(facade.deferredWorkspaceRevision)] = 3;
                    }
                    clients.forEach(w => { w.frameGeometry = w.requestedGeometry; });
                    checkFrames(expected, "reconnect " + cycle);
                }
                if (scenario === "zoom") {
                    // A new size limit can make only the enlarged window infeasible.
                    a.maxSize = { width: 800, height: 900 };
                    ws.screens = [out1];
                    checkFrames(cells, "zoom refused");
                }
            }
            focusWin(clients[0]);
            scTileWs.activated();
            checkFrames(restore, "return to Floating");
            clients.forEach(closeWin);
            ws.screens = [out1];
        }

        // A native quick tile stays under KWin's control across workspace layout changes.
        const originals = [...floats, Qt.rect(520, 370, 420, 350)];
        const snappedGroup = originals.map((rect, i) =>
            addWin("snap-" + i, "org.example.snap" + i, rect, d1, out1));
        const snapped = snappedGroup[2];
        focusWin(snappedGroup[0]);
        scUseDw.activated();
        focusWin(snapped);
        snapped.tile = { quick: true };
        const half = Qt.rect(0, 34, 720, 866);
        snapped.frameGeometry = half;
        scUseMs.activated();
        expect(script.desktopLayout("desk-1") === "master-stack", "Switch layout beside a native tile");
        scTileWs.activated();
        expect(script.desktopLayout("desk-1") === "floating", "A quick tile cannot block Floating");
        snappedGroup.forEach((w, i) => {
            expect(sameRect(w.frameGeometry, w === snapped ? half : originals[i]),
                "Floating beside a quick tile: client " + i + " got " + w.frameGeometry);
        });
        snapped.tile = null;
        const moved = Qt.rect(210, 80, 470, 420);
        snapped.frameGeometry = moved;
        scUseMs.activated();
        scTileWs.activated();
        expect(sameRect(snapped.frameGeometry, moved), "Retiling honors the new manual position");
        snappedGroup.forEach(closeWin);

        // =====================================================================
        // BE-16: Third-snap external frameGeometry write detaches from workspaceDwindleViews cleanly
        // =====================================================================
        const wSnap1 = addWin("be16-a", "org.kde.konsole", Qt.rect(40, 80, 480, 360), d1, out1);
        const wSnap2 = addWin("be16-b", "org.kde.dolphin", Qt.rect(560, 80, 480, 360), d1, out1);
        focusWin(wSnap1);
        scUseMs.activated();
        expect(wSnap1.frameGeometry.width === 716 && wSnap2.frameGeometry.width === 716, "BE-16 setup: 50/50 Master/Stack");
        // Simulate plasmafusion-snap placeByGeometry snapping wSnap1 to left 1/3 [0, 34, 475, 866].
        const third = Qt.rect(0, 34, 475, 866);
        wSnap1.requestedGeometry = third;
        wSnap1.frameGeometry = third;
        expect(sameRect(wSnap2.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "BE-16: third-snap on tiled window detaches it and reflows surviving peer, got wSnap2=" + wSnap2.frameGeometry);
        expect(sameRect(wSnap1.frameGeometry, third),
            "BE-16: third-snapped window keeps its snapped third geometry, got " + wSnap1.frameGeometry);
        scTileWs.activated(); // floating
        closeWin(wSnap1);
        closeWin(wSnap2);

        // =====================================================================
        // P1: SmartGaps, DefaultWorkspaceLayout, AutoFloatApps + PiP
        // =====================================================================
        KWin.writeConfig("SmartGaps", true);
        KWin.writeConfig("StackGap", 16);
        KWinStubs.Options.configChanged();
        const wsg1 = addWin("p1-sg1", "org.kde.konsole", Qt.rect(60, 80, 480, 360), d1, out1);
        focusWin(wsg1);
        scUseDw.activated();
        const sgView1 = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(sgView1 && sgView1.gap === 0 && sameRect(wsg1.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P1 SmartGaps: single tiled window has effective gap 0");
        const wsg2 = addWin("p1-sg2", "org.kde.dolphin", Qt.rect(580, 80, 480, 360), d1, out1);
        const sgGap2 = wsg2.frameGeometry.x - (wsg1.frameGeometry.x + wsg1.frameGeometry.width);
        expect(sgGap2 === 16, "P1 SmartGaps: second tiled window restores configured 16px gap, got " + sgGap2);
        closeWin(wsg2);
        const sgViewBack = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(sgViewBack && sgViewBack.gap === 0, "P1 SmartGaps: returning to 1 window drops effective gap back to 0");
        scTileWs.activated(); // floating
        closeWin(wsg1);
        KWin.writeConfig("SmartGaps", false);
        KWin.writeConfig("StackGap", 8);

        // P1: AutoFloatApps + Picture-in-Picture
        KWin.writeConfig("AutoFloatApps", "kcalc, org.kde.spectacle");
        KWinStubs.Options.configChanged();
        const wafNormal = addWin("p1-af-norm", "org.mozilla.firefox", Qt.rect(40, 80, 500, 400), d1, out1,
            { caption: "CSS Picture-in-Picture Guide — Mozilla Firefox" });
        const wafPeer = addWin("p1-af-peer", "org.kde.konsole", Qt.rect(580, 80, 500, 400), d1, out1);
        const wafCalc = addWin("p1-af-calc", "org.kde.spectacle", Qt.rect(200, 200, 320, 300), d1, out1);
        const wafPip = addWin("p1-af-pip", "org.mozilla.firefox", Qt.rect(900, 500, 400, 225), d1, out1,
            { caption: "Picture-in-Picture", captionNormal: "Picture-in-Picture" });
        focusWin(wafNormal);
        scUseDw.activated();
        expect(sameRect(wafNormal.frameGeometry, Qt.rect(0, 34, 716, 866))
            && sameRect(wafPeer.frameGeometry, Qt.rect(724, 34, 716, 866)),
            "P1 AutoFloat: normal browser mentioning PiP and peer tile 50/50");
        expect(sameRect(wafCalc.frameGeometry, Qt.rect(200, 200, 320, 300)),
            "P1 AutoFloat: AutoFloatApps entry (org.kde.spectacle) stays floating");
        expect(sameRect(wafPip.frameGeometry, Qt.rect(900, 500, 400, 225)),
            "P1 AutoFloat: Picture-in-Picture overlay stays floating");

        // P1: Toggle Window Floating (float tiled window -> reflows peer & restores baseline -> rejoin tile tree!)
        focusWin(wafNormal);
        scToggleFloat.activated();
        expect(sameRect(wafNormal.frameGeometry, Qt.rect(40, 80, 500, 400)),
            "P1 ToggleFloat: floating active tile restores its saved floating baseline, got " + wafNormal.frameGeometry);
        expect(sameRect(wafPeer.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P1 ToggleFloat: remaining tiled peer immediately expands to 100%");
        scToggleFloat.activated();
        expect(wafNormal.frameGeometry.width === 716 && wafPeer.frameGeometry.width === 716,
            "P1 ToggleFloat: re-toggling floating window cleanly rejoins tile tree");
        // Explicitly toggling float on an AutoFloatApps window lets user opt it into tiling!
        focusWin(wafCalc);
        scToggleFloat.activated();
        expect(wafCalc.frameGeometry.width !== 320 || wafCalc.frameGeometry.height !== 300,
            "P1 ToggleFloat: user can explicitly tile an AutoFloatApps window via Toggle Floating");
        scTileWs.activated(); // floating
        closeWin(wafNormal);
        closeWin(wafPeer);
        closeWin(wafCalc);
        closeWin(wafPip);

        // After restoring the manually tiled window, only the second screen tiles again.
        ws.screens = [out1, out2];
        ws.outputAreas = { "Virtual-2": Qt.rect(1440, 34, 1440, 866) };
        ws.screensChanged();
        const manual = addWin("manual-a", "kcalc", Qt.rect(100, 80, 320, 300), d1, out1);
        const peer = addWin("peer-b", "org.kde.kate", Qt.rect(1500, 80, 480, 360), d1, out2);
        focusWin(manual);
        scUseMs.activated();
        scToggleFloat.activated();
        expect(manual.frameGeometry.width === 1440 && peer.frameGeometry.width === 1440,
            "Both screens tile before the deferred restore");
        const priorOff = KWin.journalLines(tileOff).length;
        const priorOn = KWin.journalLines(tileOn).length;
        facade.deferNextWorkspaceRestore = true;
        scTileWs.activated();
        const restoreRevision = facade.deferredWorkspaceRevision;
        expect(facade.workspaceLayoutStatus(restoreRevision) === 0 && !facade.deferNextWorkspaceRestore
            && KWin.journalLines(tileOff).length === priorOff, "The first screen is still restoring");
        scTileWs.activated();
        expect(manual.frameGeometry.width === 320 && peer.frameGeometry.width === 1440
            && KWin.journalLines(tileOn).length === priorOn + 1, "Only the second screen tiles again");
        facade.workspaceLayoutStatuses[String(restoreRevision)] = 1;
        facade.workspaceLayoutSettled(restoreRevision);
        expect(KWin.journalLines(tileOff).length === priorOff, "A late restore cannot announce a stale toggle");
        scTileWs.activated();
        closeWin(manual);
        closeWin(peer);
        ws.screens = [out1];
        ws.outputAreas = ({});
        ws.screensChanged();
        KWin.writeConfig("AutoFloatApps", "");
        KWinStubs.Options.configChanged();

        // =====================================================================
        // P1: Spatial Directional Focus & Swap + Focus-on-Close sibling preference
        // =====================================================================
        const wspA = addWin("p1-sp-a", "org.kde.konsole", Qt.rect(40, 60, 400, 300), d1, out1);
        const wspB = addWin("p1-sp-b", "org.kde.dolphin", Qt.rect(60, 80, 400, 300), d1, out1);
        const wspC = addWin("p1-sp-c", "org.kde.kwrite", Qt.rect(80, 100, 400, 300), d1, out1);
        focusWin(wspA);
        scUseDw.activated();
        // Top-first stacking order: wspA left [0,34,716,866], wspC top-right [724,34,716,429],
        // wspB bottom-right [724,471,716,429].
        scFocusRight.activated();
        expect(ws.activeWindow === wspC, "P1 Spatial Focus: Right from left pane focuses top-right wspC");
        scFocusDown.activated();
        expect(ws.activeWindow === wspB, "P1 Spatial Focus: Down from wspC focuses bottom-right wspB");
        scFocusLeft.activated();
        expect(ws.activeWindow === wspA, "P1 Spatial Focus: Left from wspB focuses left wspA");
        scFocusRight.activated();
        scFocusDown.activated(); // active is wspB (bottom-right)
        // Swap wspB up with wspC!
        const rectCBeforeSwap = Qt.rect(wspC.frameGeometry.x, wspC.frameGeometry.y, wspC.frameGeometry.width, wspC.frameGeometry.height);
        const rectBBeforeSwap = Qt.rect(wspB.frameGeometry.x, wspB.frameGeometry.y, wspB.frameGeometry.width, wspB.frameGeometry.height);
        scSwapUp.activated();
        expect(sameRect(wspB.frameGeometry, rectCBeforeSwap) && sameRect(wspC.frameGeometry, rectBBeforeSwap),
            "P1 Spatial Swap: Swap Up exchanges wspB and wspC slots in Dwindle");
        expect(ws.activeWindow === wspB, "P1 Spatial Swap: keeps active focus on moved window");
        // Focus-on-close sibling preference: wspB (top-right) and wspC (bottom-right) are direct siblings!
        // Closing active wspB must activate its immediate sibling wspC (not jump to wspA or null).
        closeWin(wspB);
        expect(ws.activeWindow === wspC,
            "P1 Focus-on-Close: closing active Dwindle leaf activates its immediate sibling wspC");
        scTileWs.activated(); // floating
        closeWin(wspA);
        closeWin(wspC);

        // =====================================================================
        // P2 Feature 1: Monocle / Tile Zoom + complete auto-exit matrix
        // =====================================================================
        const wz1 = addWin("p2-zm-1", "org.fusion.zoom1", Qt.rect(40, 70, 440, 320), d1, out1);
        focusWin(wz1);
        scUseDw.activated();
        // Single-window view: Tile Zoom is a no-op (no OSD, zoomedId stays empty).
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        const zmView1 = tilerObj ? tilerObj.activeWorkspaceView() : null;
        expect(zmView1 && !zmView1.zoomedId && osdCalls().length === 0,
            "P2 Zoom: single-window view is a no-op with zero OSD calls");

        const wz2 = addWin("p2-zm-2", "org.fusion.zoom2", Qt.rect(520, 70, 440, 320), d1, out1);
        const wz3 = addWin("p2-zm-3", "org.fusion.zoom3", Qt.rect(240, 420, 440, 320), d1, out1);
        focusWin(wz1);
        const zmView = tilerObj.activeWorkspaceView();
        const treeBeforeZoom = JSON.stringify(zmView.tree);
        const cellsBeforeZoom = JSON.stringify(zmView.cells);
        const wz1CellBefore = Qt.rect(wz1.frameGeometry.x, wz1.frameGeometry.y, wz1.frameGeometry.width, wz1.frameGeometry.height);
        const wz2CellBefore = Qt.rect(wz2.frameGeometry.x, wz2.frameGeometry.y, wz2.frameGeometry.width, wz2.frameGeometry.height);

        // Zoom ON: 1-window batch to MaximizeArea, raised, active, peers untouched, tree/cells preserved.
        facade.workspaceBatchLog = [];
        ws.lastRaised = null;
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1" && sameRect(zmView.zoomedRect, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: zoomedId and zoomedRect set to MaximizeArea");
        expect(sameRect(wz1.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: zoomed window fills MaximizeArea (Top Bar stays visible at y=34), got " + wz1.frameGeometry);
        expect(facade.workspaceBatchLog.length === 1
                && facade.workspaceBatchLog[0].ids.length === 1
                && facade.workspaceBatchLog[0].ids[0] === "p2-zm-1"
                && facade.workspaceBatchLog[0].restoring === false,
            "P2 Zoom: submits 1-window non-restore batch");
        expect(ws.lastRaised === wz1 && ws.activeWindow === wz1, "P2 Zoom: raises and keeps active window");
        expect(!wz1.keepAbove && !wz2.minimized && !wz3.minimized, "P2 Zoom: does not set keepAbove or minimize peers");
        expect(JSON.stringify(zmView.tree) === treeBeforeZoom && JSON.stringify(zmView.cells) === cellsBeforeZoom,
            "P2 Zoom: underlying view.tree and view.cells remain unmodified");

        // expectedCellRect false-detach guard: geometry commit & <=2px titlebar click on zoomed window must NOT detach!
        wz1.frameGeometryChanged();
        expect(zmView.zoomedId === "p2-zm-1" && !!zmView.windows["p2-zm-1"],
            "P2 Zoom: expectedCellRect prevents maybeDetachExternalWorkspaceMove on zoomed window");
        wz1.interactiveMoveResizeStarted();
        wz1.frameGeometry = Qt.rect(1, 35, 1440, 866);
        wz1.interactiveMoveResizeFinished();
        expect(zmView.zoomedId === "p2-zm-1" && !!zmView.windows["p2-zm-1"],
            "P2 Zoom: expectedCellRect + <=2px wiggle prevents detachManualWorkspaceWindow on zoomed window");
        wz1.frameGeometry = Qt.rect(0, 34, 1440, 866);

        // Non-member overlays (Launcher/Clock Pill, Scratchpad, floating KCalc) must NOT cancel zoom!
        const wzOverlay = fakeWindow.createObject(harness, {
            internalId: "p2-zm-launcher", normalWindow: false, appletPopup: true,
            desktops: [d1], output: out1, frameGeometry: Qt.rect(500, 34, 400, 300)
        });
        focusWin(wzOverlay);
        expect(zmView.zoomedId === "p2-zm-1", "P2 Zoom: non-normal overlay (Launcher/Clock Pill) does not cancel zoom");
        const wzScratch = addWin("p2-zm-scratch", "org.kde.yakuake", Qt.rect(200, 34, 800, 400), d1, out1,
            { skipTaskbar: true, skipSwitcher: true, keepAbove: true });
        focusWin(wzScratch);
        expect(zmView.zoomedId === "p2-zm-1", "P2 Zoom: scratchpad overlay does not cancel zoom");
        KWin.writeConfig("AutoFloatApps", "kcalc");
        KWinStubs.Options.configChanged();
        const wzCalc = addWin("p2-zm-kcalc", "org.kde.kcalc", Qt.rect(300, 200, 320, 300), d1, out1);
        focusWin(wzCalc);
        expect(zmView.zoomedId === "p2-zm-1", "P2 Zoom: auto-floated KCalc does not cancel zoom");
        closeWin(wzCalc);
        closeWin(wzScratch);
        wzOverlay.destroy();
        KWin.writeConfig("AutoFloatApps", "");
        KWinStubs.Options.configChanged();

        // Activating a tiled peer auto-exits zoom cleanly (without OSD).
        DBusStubs.SessionBus.calls = [];
        focusWin(wz2);
        expect(zmView.zoomedId === "" && zmView.zoomedRect === null
                && sameRect(wz1.frameGeometry, wz1CellBefore) && ws.activeWindow === wz2
                && osdCalls().length === 0,
            "P2 Zoom: activating tiled peer auto-exits zoom, returns wz1 to its cell, keeps wz2 focused, no OSD");

        // Re-toggle zoom on/off cleanly.
        focusWin(wz1);
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1" && sameRect(wz1.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: re-zooms wz1");
        scTileZoom.activated();
        expect(zmView.zoomedId === "" && sameRect(wz1.frameGeometry, wz1CellBefore),
            "P2 Zoom: re-toggle unzooms wz1 back to its cell");

        // maxSize refusal aborts zoom cleanly without setting zoomedId or emitting OSD.
        wz2.maxSize = { width: 800, height: 600 };
        focusWin(wz2);
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        expect(zmView.zoomedId === "" && zmView.zoomedRect === null && osdCalls().length === 0
                && sameRect(wz2.frameGeometry, wz2CellBefore),
            "P2 Zoom: KWin maxSize refusal aborts zoom cleanly");
        wz2.maxSize = { width: 2147483647, height: 2147483647 };

        // refitWorkspaceLayouts while zoomed: recomputes underlying cells AND re-submits zoomed window for new area!
        focusWin(wz1);
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1", "P2 Zoom refit setup");
        ws.maximizeArea = Qt.rect(0, 40, 1360, 860);
        ws.virtualScreenGeometryChanged();
        expect(zmView.zoomedId === "p2-zm-1"
                && sameRect(zmView.zoomedRect, Qt.rect(0, 40, 1360, 860))
                && sameRect(wz1.frameGeometry, Qt.rect(0, 40, 1360, 860))
                && zmView.area.width === 1360,
            "P2 Zoom: refitWorkspaceLayouts updates underlying cells and re-submits zoomed window for new area");
        // Unzooming now lands on the new 1360x860 cells!
        scTileZoom.activated();
        expect(zmView.zoomedId === "" && wz1.frameGeometry.width + 8 + wz2.frameGeometry.width === 1360,
            "P2 Zoom: unzooming after work-area refit lands on refitted 1360px cells");
        ws.maximizeArea = Qt.rect(0, 34, 1440, 866);
        ws.virtualScreenGeometryChanged();

        // Peer closes while another is zoomed (3 -> 2): updates view.tree/view.cells in place WITHOUT submitting over zoomed window!
        focusWin(wz1);
        scTileZoom.activated();
        facade.workspaceBatchLog = [];
        closeWin(wz3);
        expect(zmView.zoomedId === "p2-zm-1"
                && sameRect(wz1.frameGeometry, Qt.rect(0, 34, 1440, 866))
                && facade.workspaceBatchLog.length === 0
                && zmView.cells.length === 2,
            "P2 Zoom: closing peer while 2+ windows remain updates underlying cells in place without submitting over zoomed window");
        // Unzooming then applies the 2-window layout [wz1, wz2] 50/50!
        scTileZoom.activated();
        expect(zmView.zoomedId === "" && wz1.frameGeometry.width === 716 && wz2.frameGeometry.width === 716,
            "P2 Zoom: unzooming after in-place peer close lays out surviving 2 windows 50/50");

        // Review Finding 4: If a peer closes while zoomed leaving needsRefit=true and unzoom refit
        // fails (surviving tiles do not fit, or KWin returns Busy), zoom state stays preserved and
        // no unzoom OSD is emitted until refit actually succeeds!
        const wz3f4 = addWin("p2-zm-3f4", "org.fusion.zm3f4", Qt.rect(320, 420, 420, 300), d1, out1);
        focusWin(wz1);
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1", "Finding 4 setup: wz1 zoomed in 3-window view");
        wz1.minSize = { width: 1000, height: 500 };
        wz2.minSize = { width: 1000, height: 500 };
        closeWin(wz3f4);
        expect(zmView.zoomedId === "p2-zm-1" && zmView.needsRefit === true,
            "Finding 4: unfit peer close while zoomed keeps zoom active with needsRefit=true");
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1"
                && sameRect(zmView.zoomedRect, Qt.rect(0, 34, 1440, 866))
                && zmView.needsRefit === true
                && osdCalls().length === 0,
            "Finding 4: unzoom preserves zoom state and emits 0 OSD when refit cannot fit surviving tiles");
        wz1.minSize = { width: 1, height: 1 };
        wz2.minSize = { width: 1, height: 1 };
        facade.forceNextWorkspaceBusy = true;
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1"
                && sameRect(zmView.zoomedRect, Qt.rect(0, 34, 1440, 866))
                && zmView.needsRefit === true
                && osdCalls().length === 0,
            "Finding 4: unzoom preserves zoom state and emits 0 OSD when refit submission returns Busy");
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        expect(zmView.zoomedId === "" && !zmView.needsRefit
                && wz1.frameGeometry.width === 716 && wz2.frameGeometry.width === 716
                && osdCalls().length === 1 && osdCalls()[0].message.arguments[0] === "view-restore"
                && osdCalls()[0].message.arguments[1] === "Dwindle",
            "Finding 4: subsequent unzoom refits surviving tiles cleanly and emits unzoom OSD");

        // Review Finding 5: Background peers track their last submitted rect separately from the
        // in-place plan: benign geometry notifications at the last submitted rect do NOT detach,
        // while a genuine external snap on a settled background peer DOES detach cleanly!
        const wz3f5 = addWin("p2-zm-3f5", "org.fusion.zm3f5", Qt.rect(340, 440, 420, 300), d1, out1);
        const wz2SubmittedBeforeZoom = Qt.rect(wz2.frameGeometry.x, wz2.frameGeometry.y,
            wz2.frameGeometry.width, wz2.frameGeometry.height);
        focusWin(wz1);
        scTileZoom.activated();
        closeWin(wz3f5); // in-place plan updates wz2 to full height, without re-submitting wz2
        expect(zmView.zoomedId === "p2-zm-1" && sameRect(wz2.frameGeometry, wz2SubmittedBeforeZoom),
            "Finding 5 setup: wz2 still sits at its last submitted 3-window rect behind zoomed wz1");
        wz2.frameGeometryChanged();
        expect(!!zmView.windows["p2-zm-2"] && zmView.zoomedId === "p2-zm-1",
            "Finding 5: benign frameGeometryChanged at background peer's last submitted rect does not detach");
        const bgThird = Qt.rect(0, 34, 475, 866);
        wz2.requestedGeometry = bgThird;
        wz2.frameGeometry = bgThird;
        expect(!zmView.windows["p2-zm-2"] && tilerObj.manualFloats["p2-zm-2"] === "desk-1"
                && zmView.zoomedId === "" && sameRect(wz1.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "Finding 5: external snap on settled background peer detaches it and auto-exits zoom when 1 window remains");
        focusWin(wz2);
        scToggleFloat.activated(); // rejoin wz2
        const wz3f5b = addWin("p2-zm-3f5b", "org.fusion.zm3f5b", Qt.rect(360, 460, 420, 300), d1, out1);
        focusWin(wz1);
        scTileZoom.activated();
        wz3f5b.requestedGeometry = bgThird;
        wz3f5b.frameGeometry = bgThird;
        expect(!zmView.windows["p2-zm-3f5b"] && tilerObj.manualFloats["p2-zm-3f5b"] === "desk-1"
                && zmView.zoomedId === "p2-zm-1" && zmView.cells.length === 2,
            "Finding 5: external snap on settled background peer with 2+ remaining detaches peer while keeping wz1 zoomed");
        closeWin(wz3f5b);
        focusWin(wz1);
        scTileZoom.activated(); // restore 2-window unzoomed state [wz1, wz2]

        // Peer closes shrinking to 1 window (2 -> 1): zoom auto-exits cleanly!
        focusWin(wz1);
        scTileZoom.activated();
        closeWin(wz2);
        expect(zmView.zoomedId === "" && zmView.cells.length === 1
                && sameRect(wz1.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: shrinking to 1 window auto-exits zoom cleanly");

        // Re-populate 2 windows to verify newcomer open, closing zoomed window, layout switch, context exclusions,
        // drag, float toggle, and layout mutations all auto-exit zoom cleanly.
        const wz2b = addWin("p2-zm-2b", "org.kde.dolphin", Qt.rect(520, 70, 440, 320), d1, out1);
        focusWin(wz1);
        scTileZoom.activated();
        expect(zmView.zoomedId === "p2-zm-1", "P2 Zoom newcomer setup");
        const wzNew = addWin("p2-zm-new", "org.kde.kate", Qt.rect(200, 200, 440, 320), d1, out1);
        expect(zmView.zoomedId === "" && zmView.cells.length === 3 && wz1.frameGeometry.width === 716,
            "P2 Zoom: newcomer opening auto-exits zoom and tiles all 3 windows");
        closeWin(wzNew);

        // Layout switch auto-exits zoom.
        focusWin(wz1);
        scTileZoom.activated();
        scUseMs.activated();
        const zmMsView = tilerObj.activeWorkspaceView();
        expect(zmMsView && zmMsView.mode === "master-stack" && !zmMsView.zoomedId && wz1.frameGeometry.width === 716,
            "P2 Zoom: layout switch auto-exits zoom");

        // Layout mutations (promote, width-toggle, swapDirection) auto-exit zoom.
        focusWin(wz2b);
        scTileZoom.activated();
        expect(zmMsView.zoomedId === "p2-zm-2b", "P2 Zoom promote setup");
        scPromote.activated();
        expect(zmMsView.zoomedId === "" && wz2b.frameGeometry.x === 0 && wz2b.frameGeometry.width === 716,
            "P2 Zoom: promote auto-exits zoom and promotes wz2b to master");
        scTileZoom.activated();
        scWidth.activated();
        expect(zmMsView.zoomedId === "" && wz2b.frameGeometry.width === 860,
            "P2 Zoom: width-toggle auto-exits zoom and widens master to 60%");
        scWidth.activated(); // back to 50%
        scTileZoom.activated();
        scSwapRight.activated();
        expect(zmMsView.zoomedId === "" && wz1.frameGeometry.x === 0 && wz2b.frameGeometry.x === 724,
            "P2 Zoom: swapDirection auto-exits zoom and swaps slots");

        // Toggle Window Floating on zoomed window exits zoom and restores original pre-tiling baseline.
        focusWin(wz1);
        scTileZoom.activated();
        scToggleFloat.activated();
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866))
                && sameRect(wz1.frameGeometry, Qt.rect(40, 70, 440, 320)),
            "P2 Zoom: Toggle Window Floating on zoomed window exits zoom, restores baseline, and expands peer (got " + wz1.frameGeometry + ")");
        scToggleFloat.activated(); // rejoin

        // Context exclusions (minimize, maximize, fullscreen, keepAbove, desktop move) on zoomed window auto-exit zoom.
        focusWin(wz1);
        scTileZoom.activated();
        wz1.minimized = true;
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: minimizing zoomed window auto-exits zoom and expands peer");
        wz1.minimized = false;
        focusWin(wz1);
        scTileZoom.activated();
        wz1.fullScreen = true;
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: fullscreen on zoomed window auto-exits zoom and expands peer");
        wz1.fullScreen = false;
        focusWin(wz1);
        scTileZoom.activated();
        wz1.keepAbove = true;
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: keepAbove on zoomed window auto-exits zoom and expands peer");
        wz1.keepAbove = false;
        if (!zmMsView.windows["p2-zm-1"]) {
            focusWin(wz1);
            scToggleFloat.activated();
        }
        focusWin(wz1);
        scTileZoom.activated();
        wz1.maximizedAboutToChange(3);
        wz1.maximizeMode = 3;
        wz1.maximizedChanged();
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: maximize on zoomed window auto-exits zoom and expands peer");
        wz1.maximizedAboutToChange(0);
        wz1.maximizeMode = 0;
        wz1.maximizedChanged();
        if (!zmMsView.windows["p2-zm-1"]) {
            focusWin(wz1);
            scToggleFloat.activated();
        }
        focusWin(wz1);
        scTileZoom.activated();
        wz1.desktops = [d2];
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: moving zoomed window to another desktop auto-exits zoom and expands peer");
        wz1.desktops = [d1];
        if (!zmMsView.windows["p2-zm-1"]) {
            focusWin(wz1);
            scToggleFloat.activated();
        }

        // Dragging a zoomed window does NOT drag-swap (zoomed view bails) and detaches to float.
        focusWin(wz1);
        scTileZoom.activated();
        wz1.interactiveMoveResizeStarted();
        wz1.frameGeometry = Qt.rect(120, 140, 1440, 866);
        ws.cursorPos = Qt.point(1080, 450);
        wz1.interactiveMoveResizeFinished();
        expect(zmMsView.zoomedId === "" && !zmMsView.windows["p2-zm-1"]
                && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: dragging zoomed window bails drag-swap, exits zoom, detaches to float, and expands peer");

        // External third-snap on a zoomed window still detaches cleanly and reflows peer.
        focusWin(wz1);
        scToggleFloat.activated(); // rejoin
        focusWin(wz1);
        scTileZoom.activated();
        expect(zmMsView.zoomedId === "p2-zm-1", "P2 Zoom external-snap setup");
        const zmThird = Qt.rect(0, 34, 475, 866);
        wz1.requestedGeometry = zmThird;
        wz1.frameGeometry = zmThird;
        expect(zmMsView.zoomedId === "" && !zmMsView.windows["p2-zm-1"]
                && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: external third-snap on zoomed window detaches it, exits zoom, and expands peer");

        // Tile Focus Next shortcut while zoomed auto-exits zoom and moves focus to peer.
        focusWin(wz1);
        scToggleFloat.activated(); // rejoin
        focusWin(wz1);
        scTileZoom.activated();
        scFocusNext.activated();
        expect(zmMsView.zoomedId === "" && ws.activeWindow === wz2b && wz1.frameGeometry.width === 716,
            "P2 Zoom: Tile Focus Next shortcut auto-exits zoom and activates peer");

        // Closing zoomed window itself auto-exits zoom and reflows peer.
        focusWin(wz1);
        scTileZoom.activated();
        closeWin(wz1);
        expect(zmMsView.zoomedId === "" && sameRect(wz2b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P2 Zoom: closing zoomed window auto-exits zoom and reflows peer");
        scTileWs.activated(); // floating
        closeWin(wz2b);

        // =====================================================================
        // P2 Feature 2: Drag-to-Swap Tiled Windows + edge-snap & bail-out safety
        // =====================================================================
        const wds1 = addWin("p2-ds-1", "org.fusion.ds1", Qt.rect(50, 80, 420, 300), d1, out1);
        const wds2 = addWin("p2-ds-2", "org.fusion.ds2", Qt.rect(520, 80, 420, 300), d1, out1);
        const wds3 = addWin("p2-ds-3", "org.fusion.ds3", Qt.rect(250, 420, 420, 300), d1, out1);
        focusWin(wds1);
        scUseMs.activated();
        // Master/Stack: wds1 left [0,34,716,866], wds3 top-right [724,34,716,429], wds2 bot-right [724,471,716,429].
        const ds1Rect = Qt.rect(wds1.frameGeometry.x, wds1.frameGeometry.y, wds1.frameGeometry.width, wds1.frameGeometry.height);
        const ds3Rect = Qt.rect(wds3.frameGeometry.x, wds3.frameGeometry.y, wds3.frameGeometry.width, wds3.frameGeometry.height);
        const ds2Rect = Qt.rect(wds2.frameGeometry.x, wds2.frameGeometry.y, wds2.frameGeometry.width, wds2.frameGeometry.height);

        // Cursor-inside-frame beats frame center: wds1 dragged so frame center is in bot-right (y=650),
        // while cursorPos (1080, 250) is inside curFrame AND inside top-right wds3's center 60%!
        wds1.interactiveMoveResizeStarted();
        wds1.frameGeometry = Qt.rect(720, 210, 716, 866);
        ws.cursorPos = Qt.point(1080, 250);
        wds1.interactiveMoveResizeFinished();
        expect(sameRect(wds1.frameGeometry, ds3Rect) && sameRect(wds3.frameGeometry, ds1Rect),
            "P2 DragSwap: cursorPos inside curFrame swaps Master wds1 with top-right stack wds3");
        expect(!tilerObj.manualFloats["p2-ds-1"], "P2 DragSwap: successful swap does not mark window as manualFloat");

        // Cursor outside curFrame falls back to curFrame center: drag wds3 back onto wds1 (center at 1082, 248).
        wds3.interactiveMoveResizeStarted();
        wds3.frameGeometry = Qt.rect(724, 34, 716, 866); // center (1082, 467) -> wait, use y so center is in bot-right wds2!
        wds3.frameGeometry = Qt.rect(724, 250, 716, 866); // center (1082, 683) inside bot-right wds2 [724,471,716,429]
        ws.cursorPos = Qt.point(10, 10); // outside curFrame -> fallback to curFrame center (1082, 683)!
        wds3.interactiveMoveResizeFinished();
        expect(sameRect(wds3.frameGeometry, ds2Rect) && sameRect(wds2.frameGeometry, ds1Rect),
            "P2 DragSwap: cursorPos outside curFrame falls back to curFrame center and swaps with wds2");

        // Floating baselines preserved across drag-swaps!
        scTileWs.activated(); // floating
        expect(sameRect(wds1.frameGeometry, Qt.rect(50, 80, 420, 300))
                && sameRect(wds2.frameGeometry, Qt.rect(520, 80, 420, 300))
                && sameRect(wds3.frameGeometry, Qt.rect(250, 420, 420, 300)),
            "P2 DragSwap: floating baselines preserved intact after drag-swaps");

        // Dwindle Drag-to-Swap + bail-outs (edge-snap 24px, outer 20% border, resize drag, already tiled).
        focusWin(wds1);
        scUseDw.activated();
        const dw1Before = Qt.rect(wds1.frameGeometry.x, wds1.frameGeometry.y, wds1.frameGeometry.width, wds1.frameGeometry.height);
        const dw3Before = Qt.rect(wds3.frameGeometry.x, wds3.frameGeometry.y, wds3.frameGeometry.width, wds3.frameGeometry.height);
        wds1.interactiveMoveResizeStarted();
        wds1.frameGeometry = Qt.rect(724, 34, 716, 866);
        ws.cursorPos = Qt.point(1082, 248);
        wds1.interactiveMoveResizeFinished();
        expect(sameRect(wds1.frameGeometry, dw3Before) && sameRect(wds3.frameGeometry, dw1Before),
            "P2 DragSwap: Dwindle drag-to-swap exchanges leaf slots");

        // Edge-snap safety: dropping within 24px of outer right edge (cursor at x=1430) must NOT swap (falls through to float).
        wds3.interactiveMoveResizeStarted();
        wds3.frameGeometry = Qt.rect(724, 34, 716, 866);
        ws.cursorPos = Qt.point(1430, 248);
        wds3.interactiveMoveResizeFinished();
        expect(tilerObj.manualFloats["p2-ds-3"] === "desk-1",
            "P2 DragSwap: drop within 24px outer edge falls through to detach so KWin edge-snap wins");
        focusWin(wds3);
        scToggleFloat.activated(); // rejoin

        // Resize drag (|dw| > 2 || |dh| > 2) over peer center must NOT swap (falls through to float).
        const dwViewNow = tilerObj.activeWorkspaceView();
        const wds3Cell = dwViewNow.cells.find(c => c.id === "p2-ds-3").rect;
        wds3.interactiveMoveResizeStarted();
        wds3.frameGeometry = Qt.rect(724, 34, wds3Cell.width + 40, wds3Cell.height);
        ws.cursorPos = Qt.point(1082, 248);
        wds3.interactiveMoveResizeFinished();
        expect(tilerObj.manualFloats["p2-ds-3"] === "desk-1",
            "P2 DragSwap: resize drag (|dw| > 2) bails out of drag-swap and detaches");
        focusWin(wds3);
        scToggleFloat.activated(); // rejoin

        // Outer 20% border drop falls through to drag-to-float: drag wds3 onto the outer 20% border of a peer cell.
        const peerForBorder = tilerObj.activeWorkspaceView().cells.find(c => c.id !== "p2-ds-3");
        wds3.interactiveMoveResizeStarted();
        wds3.frameGeometry = Qt.rect(peerForBorder.rect.x + 25, peerForBorder.rect.y + 40,
            wds3.frameGeometry.width, wds3.frameGeometry.height);
        ws.cursorPos = Qt.point(peerForBorder.rect.x + 30, peerForBorder.rect.y + 45);
        wds3.interactiveMoveResizeFinished();
        expect(tilerObj.manualFloats["p2-ds-3"] === "desk-1",
            "P2 DragSwap: drop in outer 20% border falls through to float");
        focusWin(wds3);
        scToggleFloat.activated(); // rejoin

        // Already snapped (w.tile != null) bails out of drag-swap cleanly.
        const peerForTile = tilerObj.activeWorkspaceView().cells.find(c => c.id !== "p2-ds-3");
        wds3.interactiveMoveResizeStarted();
        wds3.tile = { quick: true };
        wds3.frameGeometry = Qt.rect(peerForTile.rect.x, peerForTile.rect.y,
            wds3.frameGeometry.width, wds3.frameGeometry.height);
        ws.cursorPos = Qt.point(peerForTile.rect.x + peerForTile.rect.width / 2,
            peerForTile.rect.y + peerForTile.rect.height / 2);
        wds3.interactiveMoveResizeFinished();
        expect(!tilerObj.activeWorkspaceView().windows["p2-ds-3"],
            "P2 DragSwap: already quick-tiled window bails out of drag-swap cleanly");
        wds3.tile = null;
        focusWin(wds3);
        scToggleFloat.activated(); // rejoin

        // Cross-desktop drag bails out of drag-swap cleanly.
        const peerForDesk = tilerObj.activeWorkspaceView().cells.find(c => c.id !== "p2-ds-3");
        wds3.interactiveMoveResizeStarted();
        wds3.desktops = [d2];
        wds3.frameGeometry = Qt.rect(peerForDesk.rect.x, peerForDesk.rect.y,
            wds3.frameGeometry.width, wds3.frameGeometry.height);
        ws.cursorPos = Qt.point(peerForDesk.rect.x + peerForDesk.rect.width / 2,
            peerForDesk.rect.y + peerForDesk.rect.height / 2);
        wds3.interactiveMoveResizeFinished();
        expect(!tilerObj.activeWorkspaceView().windows["p2-ds-3"],
            "P2 DragSwap: cross-desktop drag bails out of drag-swap cleanly");
        wds3.desktops = [d1];
        scTileWs.activated(); // floating
        closeWin(wds1);
        closeWin(wds2);
        closeWin(wds3);

        // =====================================================================
        // P3 Feature 4: Columns 4th Layout Mode + Feature 3: Layout Switch OSD
        // =====================================================================
        const wcA = addWin("p3-col-a", "org.fusion.colA", Qt.rect(40, 80, 400, 300), d1, out1);
        const wcB = addWin("p3-col-b", "org.fusion.colB", Qt.rect(480, 80, 400, 300), d1, out1);
        focusWin(wcA);

        // Switch to Columns via shortcut -> checks layout, provider, and OSD!
        DBusStubs.SessionBus.calls = [];
        scUseCol.activated();
        expect(script.desktopLayout("desk-1") === "columns", "P3 Columns: Use Columns Layout sets desktop layout to columns");
        expect(provider.policy === "columns", "P3 Columns: LayoutProvider preserves policy === 'columns'");
        const colFrame = runProviderQuery(provider, "Virtual-1", 50);
        expect(colFrame && colFrame.tiled === true && colFrame.desktopLayout === "columns",
            "P3 Columns: LayoutProvider frame reports tiled=true and desktopLayout='columns'");
        expect(sameRect(wcA.frameGeometry, Qt.rect(0, 34, 716, 866))
                && sameRect(wcB.frameGeometry, Qt.rect(724, 34, 716, 866)),
            "P3 Columns: 2 equal full-height columns with 8px gap");
        let osds = osdCalls();
        expect(osds.length === 1
                && osds[0].message.signature === "(ss)"
                && osds[0].message.arguments[0] === "view-split-left-right"
                && osds[0].message.arguments[1] === "Columns",
            "P2 OSD: Use Columns shortcut emits exact showText OSD, got " + JSON.stringify(osds.map(c => c.message)));

        // Re-pressing same layout (unchanged) emits ZERO OSD calls!
        DBusStubs.SessionBus.calls = [];
        scUseCol.activated();
        expect(osdCalls().length === 0, "P2 OSD: unchanged layout shortcut emits 0 OSD calls");

        // Newcomer in Columns inserts RIGHT of active column (wcA is col 0 -> [wcA, wcC, wcB]) with 0 OSD calls!
        focusWin(wcA);
        DBusStubs.SessionBus.calls = [];
        const wcC = addWin("p3-col-c", "org.kde.kwrite", Qt.rect(200, 200, 400, 300), d1, out1);
        expect(osdCalls().length === 0, "P2 OSD: window open does not emit OSD");
        expect(wcA.frameGeometry.x === 0
                && wcC.frameGeometry.x === wcA.frameGeometry.width + 8
                && wcB.frameGeometry.x === wcC.frameGeometry.x + wcC.frameGeometry.width + 8
                && wcB.frameGeometry.x + wcB.frameGeometry.width === 1440
                && wcC.frameGeometry.height === 866,
            "P3 Columns: newcomer inserts right of active column [wcA, wcC, wcB] flush to 1440px");

        // Focused-Wide toggle via scWidth (MasterFraction=0.5 -> 0.60 anchored on wcA -> 854, 285, 285).
        focusWin(wcA);
        scWidth.activated();
        expect(wcA.frameGeometry.width === 854 && wcC.frameGeometry.width === 285 && wcB.frameGeometry.width === 285,
            "P3 Columns: Toggle Master Column Width enters Focused-Wide (0.60) on active column wcA, got "
            + [wcA.frameGeometry.width, wcC.frameGeometry.width, wcB.frameGeometry.width]);
        // Focusing another column does NOT cause dizzying reflow!
        focusWin(wcB);
        expect(wcA.frameGeometry.width === 854 && wcB.frameGeometry.width === 285,
            "P3 Columns: moving focus/hover to peer does not reflow anchored Focused-Wide column");
        // Pressing Toggle Width while focused on wcA returns to Equal mode!
        focusWin(wcA);
        scWidth.activated();
        expect(Math.max(wcA.frameGeometry.width, wcC.frameGeometry.width, wcB.frameGeometry.width)
                - Math.min(wcA.frameGeometry.width, wcC.frameGeometry.width, wcB.frameGeometry.width) <= 1,
            "P3 Columns: second Toggle Master Column Width on anchored column returns to Equal mode");

        // MasterFraction > 0.5 (e.g. 0.65) uses MasterFraction for Focused-Wide!
        KWin.writeConfig("MasterFraction", 0.65);
        KWinStubs.Options.configChanged();
        focusWin(wcC);
        scWidth.activated();
        expect(wcC.frameGeometry.width === 926 && wcA.frameGeometry.width === 249 && wcB.frameGeometry.width === 249,
            "P3 Columns: MasterFraction=0.65 gives emphasized column 65% (926px), got "
            + [wcA.frameGeometry.width, wcC.frameGeometry.width, wcB.frameGeometry.width]);
        scWidth.activated(); // back to equal
        KWin.writeConfig("MasterFraction", 0.5);
        KWinStubs.Options.configChanged();

        // Spatial focus & spatial swap & promote & Drag-to-Swap & Tile Zoom in Columns!
        focusWin(wcA);
        scFocusRight.activated();
        expect(ws.activeWindow === wcC, "P3 Columns: Tile Focus Right moves wcA -> wcC");
        scFocusRight.activated();
        expect(ws.activeWindow === wcB, "P3 Columns: Tile Focus Right moves wcC -> wcB");
        scFocusLeft.activated();
        expect(ws.activeWindow === wcC, "P3 Columns: Tile Focus Left moves wcB -> wcC");
        scSwapRight.activated();
        expect(wcB.frameGeometry.x < wcC.frameGeometry.x, "P3 Columns: Tile Swap Right exchanges wcC and wcB -> [wcA, wcB, wcC]");
        // Promote rightmost wcC moves it to slot 0 -> [wcC, wcA, wcB]!
        focusWin(wcC);
        scPromote.activated();
        expect(wcC.frameGeometry.x === 0 && wcA.frameGeometry.x > 0 && wcB.frameGeometry.x > wcA.frameGeometry.x,
            "P3 Columns: Promote moves focused column wcC to slot 0 -> [wcC, wcA, wcB]");
        // Drag-to-Swap in Columns: drag wcC onto center of wcB (rightmost)!
        const colBStart = Qt.rect(wcB.frameGeometry.x, wcB.frameGeometry.y, wcB.frameGeometry.width, wcB.frameGeometry.height);
        wcC.interactiveMoveResizeStarted();
        wcC.frameGeometry = Qt.rect(colBStart.x, colBStart.y, wcC.frameGeometry.width, wcC.frameGeometry.height);
        ws.cursorPos = Qt.point(colBStart.x + colBStart.width / 2, colBStart.y + colBStart.height / 2);
        wcC.interactiveMoveResizeFinished();
        expect(wcB.frameGeometry.x === 0 && wcC.frameGeometry.x > wcA.frameGeometry.x,
            "P3 Columns: Drag-to-Swap exchanges slot 0 and slot 2 -> [wcB, wcA, wcC]");

        // Tile Zoom + OSD in Columns!
        DBusStubs.SessionBus.calls = [];
        focusWin(wcA);
        scTileZoom.activated();
        osds = osdCalls();
        expect(sameRect(wcA.frameGeometry, Qt.rect(0, 34, 1440, 866))
                && osds.length === 1
                && osds[0].message.arguments[0] === "window-maximize"
                && osds[0].message.arguments[1] === "Tile Zoom",
            "P2 OSD + P3 Columns: Tile Zoom ON emits window-maximize / Tile Zoom");
        DBusStubs.SessionBus.calls = [];
        scTileZoom.activated();
        osds = osdCalls();
        expect(wcA.frameGeometry.width < 500
                && osds.length === 1
                && osds[0].message.arguments[0] === "view-restore"
                && osds[0].message.arguments[1] === "Columns",
            "P2 OSD + P3 Columns: Tile Zoom OFF emits view-restore / Columns");

        // Columns minSize refusal (windows-do-not-fit) when adding a window whose minW overflows area.width!
        wcA.minSize = { width: 300, height: 200 };
        const wcHuge = addWin("p3-col-huge", "org.fusion.colHuge", Qt.rect(100, 100, 900, 400), d1, out1,
            { minSize: { width: 1200, height: 200 } });
        expect(sameRect(wcHuge.frameGeometry, Qt.rect(100, 100, 900, 400)),
            "P3 Columns: window whose minW exceeds remaining column width is declined cleanly");
        closeWin(wcHuge);
        wcA.minSize = { width: 1, height: 1 };

        // Tile Workspace toggle remembers "columns" AND emits OSD for Floating & Columns!
        DBusStubs.SessionBus.calls = [];
        scTileWs.activated(); // Columns -> Floating
        osds = osdCalls();
        expect(script.desktopLayout("desk-1") === "floating"
                && osds.length === 1
                && osds[0].message.arguments[0] === "window-restore"
                && osds[0].message.arguments[1] === "Floating",
            "P2 OSD + P3 Columns: Tile Workspace to Floating emits window-restore / Floating");
        DBusStubs.SessionBus.calls = [];
        scTileWs.activated(); // Floating -> remembered Columns!
        osds = osdCalls();
        expect(script.desktopLayout("desk-1") === "columns"
                && osds.length === 1
                && osds[0].message.arguments[0] === "view-split-left-right"
                && osds[0].message.arguments[1] === "Columns",
            "P2 OSD + P3 Columns: Tile Workspace re-toggle restores remembered Columns with OSD");

        // OSD exact icons/labels for Master/Stack and Dwindle shortcuts.
        DBusStubs.SessionBus.calls = [];
        scUseMs.activated();
        osds = osdCalls();
        expect(osds.length === 1 && osds[0].message.arguments[0] === "view-split-left-right"
                && osds[0].message.arguments[1] === "Master/Stack",
            "P2 OSD: Use Master/Stack emits view-split-left-right / Master/Stack");
        DBusStubs.SessionBus.calls = [];
        scUseDw.activated();
        osds = osdCalls();
        expect(osds.length === 1 && osds[0].message.arguments[0] === "view-grid"
                && osds[0].message.arguments[1] === "Dwindle",
            "P2 OSD: Use Dwindle emits view-grid / Dwindle");

        // Negative OSD gating: Clock Pill menu click (applyMode), refused switch, desktop switch,
        // WorkspaceSet apply, and mismatch recovery must emit ZERO OSD calls!
        DBusStubs.SessionBus.calls = [];
        let cpDone = false;
        tilerObj.applyMode({ desktop: d1, activity: "act-1", output: out1, mode: "columns",
                             window: wcA, scope: "desktop" }, r => { cpDone = r === "done"; });
        expect(cpDone && script.desktopLayout("desk-1") === "columns" && osdCalls().length === 0,
            "P2 OSD: Clock Pill menu click (applyMode) emits 0 OSD calls");
        // Refused layout switch emits 0 OSD calls.
        wcC.minSize = { width: 1500, height: 100 };
        DBusStubs.SessionBus.calls = [];
        scUseMs.activated();
        expect(osdCalls().length === 0, "P2 OSD: refused layout switch emits 0 OSD calls");
        wcC.minSize = { width: 1, height: 1 };
        // Desktop switch emits 0 OSD calls.
        DBusStubs.SessionBus.calls = [];
        ws.currentDesktop = d2;
        ws.currentDesktop = d1;
        expect(osdCalls().length === 0, "P2 OSD: desktop switch emits 0 OSD calls");
        // Mismatch recovery preserves Columns settled state AND emits 0 OSD calls (Finding 6:
        // shortcut OSD waits for settlement, so deferred mismatch emits 0 OSD before AND after)!
        const colViewPreMismatch = tilerObj.activeWorkspaceView();
        expect(colViewPreMismatch && colViewPreMismatch.mode === "columns", "P3 Columns mismatch setup");
        DBusStubs.SessionBus.calls = [];
        facade.deferNextWorkspaceCommit = true;
        scUseDw.activated(); // deferred commit on switch to dwindle
        expect(osdCalls().length === 0,
            "Finding 6: deferred layout switch stays silent before KWin settlement");
        facade.workspaceLayoutStatuses[String(facade.deferredWorkspaceRevision)] = 2;
        facade.workspaceLayoutMismatch(facade.deferredWorkspaceRevision, Qt.rect(0, 0, 100, 100));
        expect(script.desktopLayout("desk-1") === "columns" && osdCalls().length === 0,
            "P3 Columns + Finding 6: deferred mismatch recovery restores settled Columns layout with 0 OSD");

        // Finding 6: Deferred layout switch emits OSD once settled, and superseded pending batch stays silent!
        DBusStubs.SessionBus.calls = [];
        facade.deferNextWorkspaceCommit = true;
        scUseDw.activated();
        const revSettleDw = facade.deferredWorkspaceRevision;
        expect(osdCalls().length === 0, "Finding 6: deferred Dwindle switch silent while unsettled");
        facade.workspaceLayoutStatuses[String(revSettleDw)] = 1;
        facade.workspaceLayoutSettled(revSettleDw);
        osds = osdCalls();
        expect(osds.length === 1 && osds[0].message.arguments[0] === "view-grid"
                && osds[0].message.arguments[1] === "Dwindle",
            "Finding 6: deferred Dwindle switch emits OSD after settlement");

        DBusStubs.SessionBus.calls = [];
        facade.deferNextWorkspaceCommit = true;
        scUseMs.activated(); // pending Master/Stack
        const revSupersededMs = facade.deferredWorkspaceRevision;
        expect(osdCalls().length === 0, "Finding 6: pending Master/Stack silent before supersession");
        scUseCol.activated(); // synchronous Columns supersedes pending Master/Stack
        facade.workspaceLayoutStatuses[String(revSupersededMs)] = 3;
        facade.workspaceLayoutSettled(revSupersededMs); // stale late settled must remain silent
        osds = osdCalls();
        expect(osds.length === 1 && osds[0].message.arguments[0] === "view-split-left-right"
                && osds[0].message.arguments[1] === "Columns",
            "Finding 6: superseded pending Master/Stack stays silent while winning Columns emits once");

        // Finding 6: Deferred Tile Zoom waits for settlement (silent on mismatch, OSD on settle),
        // and superseded result 6 on unzoomWorkspaceView is NOT treated as success or announced!
        focusWin(wcA);
        DBusStubs.SessionBus.calls = [];
        facade.deferNextWorkspaceCommit = true;
        scTileZoom.activated();
        const revZoomMismatch = facade.deferredWorkspaceRevision;
        expect(osdCalls().length === 0, "Finding 6: deferred Tile Zoom ON silent before settlement");
        facade.workspaceLayoutStatuses[String(revZoomMismatch)] = 2;
        facade.workspaceLayoutMismatch(revZoomMismatch, Qt.rect(0, 0, 100, 100));
        expect(osdCalls().length === 0 && !tilerObj.activeWorkspaceView().zoomedId,
            "Finding 6: deferred Tile Zoom mismatch stays silent and clears zoom");

        DBusStubs.SessionBus.calls = [];
        facade.deferNextWorkspaceCommit = true;
        scTileZoom.activated();
        const revZoomSettle = facade.deferredWorkspaceRevision;
        expect(osdCalls().length === 0, "Finding 6: deferred Tile Zoom ON silent until settled");
        facade.workspaceLayoutStatuses[String(revZoomSettle)] = 1;
        facade.workspaceLayoutSettled(revZoomSettle);
        osds = osdCalls();
        expect(osds.length === 1 && osds[0].message.arguments[0] === "window-maximize"
                && osds[0].message.arguments[1] === "Tile Zoom",
            "Finding 6: deferred Tile Zoom ON emits OSD once settled");

        DBusStubs.SessionBus.calls = [];
        facade.forceNextSuperseded = true;
        const unzoomSupersededOk = tilerObj.toggleTileZoom();
        expect(unzoomSupersededOk === false && osdCalls().length === 0,
            "Finding 6: superseded result 6 in unzoomWorkspaceView returns false and emits 0 OSD");
        // Restore settled Columns layout before WorkspaceSet test below.
        scUseDw.activated();
        scUseCol.activated();

        // WorkspaceSet apply transitions desktop to floating with 0 OSD calls!
        DBusStubs.SessionBus.calls = [];
        script.wsApplyRuleToWindow(wcA, { desktopId: "org.fusion.colA", desktop: 1, screen: "Virtual-1", x: 0, y: 0, width: 0.5, height: 1 }, null, null);
        expect(script.desktopLayout("desk-1") === "floating" && osdCalls().length === 0,
            "P2 OSD: WorkspaceSet apply emits 0 OSD calls");

        // LayoutSwitchOsd=false live reload suppresses all shortcut OSDs; true re-enables immediately!
        KWin.writeConfig("LayoutSwitchOsd", false);
        KWinStubs.Options.configChanged();
        DBusStubs.SessionBus.calls = [];
        scUseCol.activated();
        scTileZoom.activated();
        scTileZoom.activated();
        const silentOff = KWin.journalLines(tileOff).length;
        scTileWs.activated();
        const silentLines = KWin.journalLines(tileOff);
        expect(silentLines.length === silentOff + 1 && silentLines[silentOff] === tileOff,
            "Hiding the OSD does not hide or duplicate the restore event");
        expect(osdCalls().length === 0, "P2 OSD: LayoutSwitchOsd=false suppresses all shortcut OSD calls");
        KWin.writeConfig("LayoutSwitchOsd", true);
        KWinStubs.Options.configChanged();
        DBusStubs.SessionBus.calls = [];
        scUseCol.activated();
        expect(osdCalls().length === 1 && osdCalls()[0].message.arguments[1] === "Columns",
            "P2 OSD: live re-enabling LayoutSwitchOsd=true restores shortcut OSD immediately");

        // DefaultWorkspaceLayout="columns" applies to newly created desktops!
        KWin.writeConfig("DefaultWorkspaceLayout", "columns");
        KWinStubs.Options.configChanged();
        const dColAuto = fakeDesktop.createObject(harness, { id: "desk-col-auto", name: "ColAuto" });
        ws.desktops = [d1, d2, dColAuto];
        expect(script.desktopLayout("desk-col-auto") === "columns",
            "P3 Columns: DefaultWorkspaceLayout=columns applies to newly created virtual desktops");
        ws.desktops = [d1, d2];
        dColAuto._destroyed = true;
        KWin.writeConfig("DefaultWorkspaceLayout", "floating");
        KWinStubs.Options.configChanged();

        // LayoutProvider.checkedRow accepts scope="desktop", mode="columns" without malformed refusal.
        const checkedCol = provider.checkedRow({
            id: 101, consumer: "test-bar", request: 77, version: 1,
            intent: "set", outputName: "Virtual-1", scope: "desktop", mode: "columns", handle: "h:1:1"
        });
        expect(checkedCol !== null && checkedCol.reason === undefined && checkedCol.mode === "columns",
            "P3 Columns: LayoutProvider.checkedRow accepts desktop-scoped columns set request");

        // Closing the emphasized Focused-Wide column in Columns cleanly resets remaining columns to Equal mode!
        // Also verify SmartGaps drops gap to 0 at 1 window in Columns.
        KWin.writeConfig("SmartGaps", true);
        KWin.writeConfig("StackGap", 16);
        KWinStubs.Options.configChanged();
        focusWin(wcC);
        scWidth.activated(); // wcC emphasized wide
        const colViewFocused = tilerObj.activeWorkspaceView();
        expect(colViewFocused && colViewFocused.columnFocusId === "p3-col-c" && colViewFocused.columnFocusFraction > 0,
            "P3 Columns: wcC anchored as Focused-Wide column");
        closeWin(wcC);
        expect(!colViewFocused.columnFocusId && colViewFocused.columnFocusFraction === 0
                && Math.abs(wcA.frameGeometry.width - wcB.frameGeometry.width) <= 1,
            "P3 Columns: closing emphasized column cleanly resets remaining columns to Equal widths");
        closeWin(wcB);
        expect(colViewFocused.gap === 0 && sameRect(wcA.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "P3 Columns + SmartGaps: 1 remaining column fills area with gap 0");
        KWin.writeConfig("SmartGaps", false);
        KWin.writeConfig("StackGap", 8);
        KWinStubs.Options.configChanged();

        scTileWs.activated(); // floating
        closeWin(wcA);

        // =====================================================================
        // Review Regression 1: Async layout cleanup must not clobber rapid Tiled -> Floating -> Tiled
        // =====================================================================
        const wPrune = addWin("rev1-a", "org.kde.gwenview", Qt.rect(60, 80, 480, 360), d1, out1);
        focusWin(wPrune);
        scUseDw.activated();
        expect(script.desktopLayout("desk-1") === "dwindle", "Rev1 setup: desk-1 in dwindle");
        const pruneCall = script.data.find(c => c && c.method === "evaluateScript"
            && c.callLog && c.callLog.length > 0
            && String(c.callLog[0][0]).indexOf("plasmafusion-layouts.ini") >= 0);
        expect(!!pruneCall, "Rev1 setup: layoutPruneCall accessible");
        scTileWs.activated(); // Tiled -> Floating (queues async cleanup for desk-1)
        const queuedCleanupScript = pruneCall ? String(pruneCall.callLog[pruneCall.callLog.length - 1][0]) : "";
        scTileWs.activated(); // Floating -> Tiled immediately before cleanup runs!
        expect(script.desktopLayout("desk-1") === "dwindle", "Rev1: desk-1 restored to dwindle before async cleanup");
        if (queuedCleanupScript !== "") {
            const mockStore = { "desk-1": "dwindle", "desk-stale": "" };
            const ConfigFile = () => ({
                readEntry: k => Object.prototype.hasOwnProperty.call(mockStore, k) ? mockStore[k] : "",
                deleteEntry: k => { delete mockStore[k]; },
                keyList: () => Object.keys(mockStore)
            });
            const runCleanup = new Function("ConfigFile", queuedCleanupScript);
            runCleanup(ConfigFile);
            expect(mockStore["desk-1"] === "dwindle",
                "Rev1: stale async cleanup script must not delete newer tiled desk-1 entry (got " + JSON.stringify(mockStore) + ")");
        }
        if (pruneCall) {
            // Even if disk raced and dropped desk-1 before onFinished, superseded onFinished must
            // re-assert the authoritative newer tiled layout instead of syncing it back to floating.
            pruneCall.finished([]);
            expect(script.desktopLayout("desk-1") === "dwindle",
                "Rev1: superseded cleanup onFinished preserves newer tiled layout");
        }
        scTileWs.activated(); // back to floating
        closeWin(wPrune);

        // =====================================================================
        // P1 DefaultWorkspaceLayout + BE-12 Prune & Async steps
        // =====================================================================
        KWin.writeConfig("DefaultWorkspaceLayout", "dwindle");
        KWinStubs.Options.configChanged();
        const dNew = fakeDesktop.createObject(harness, { id: "desk-new-auto", name: "AutoTiled" });
        ws.desktops = [d1, d2, dNew];
        expect(script.desktopLayout("desk-new-auto") === "dwindle",
            "P1 DefaultWorkspaceLayout: newly created desktop inherits DefaultWorkspaceLayout=dwindle");
        expect(script.desktopLayout("desk-2") === "floating",
            "P1 DefaultWorkspaceLayout: existing desktop keeps its own layout");
        KWin.writeConfig("DefaultWorkspaceLayout", "floating");
        KWinStubs.Options.configChanged();

        // Remove dNew to trigger BE-12 debounced prune!
        ws.desktops = [d1, d2];
        dNew._destroyed = true;

        // Setup BE-8 (skipTaskbarChanged), BE-9 (Busy(3) retry), Review Regressions 2/3/4, and BE-14.
        const w8a = addWin("be8-a", "org.kde.gwenview", Qt.rect(50, 80, 480, 360), d1, out1);
        const w8b = addWin("be8-b", "org.kde.okular", Qt.rect(580, 80, 480, 360), d1, out1);
        focusWin(w8a);
        scUseDw.activated();
        // Simulate scratchpad assign (skipTaskbar + keepAbove) -> w8a expands to full screen.
        w8b.skipTaskbar = true;
        w8b.skipSwitcher = true;
        w8b.keepAbove = true;
        expect(sameRect(w8a.frameGeometry, Qt.rect(0, 34, 1440, 866)),
            "BE-8: setting skipTaskbar+keepAbove detaches w8b and expands w8a");
        // Simulate old buggy unassign order (keepAbove=false while skipTaskbar STILL true, then skipTaskbar=false!)
        // Even in that order, watching skipTaskbarChanged must re-enroll w8b!
        w8b.keepAbove = false;
        w8b.skipTaskbar = false;
        w8b.skipSwitcher = false;

        // Setup BE-9: Busy(3) during addWorkspaceDwindleWindow must NOT permanently decline or notify!
        const noticesBeforeBusy = notifyCalls().length;
        let wBusy = null;
        let wRev2Auto = null;
        let wRev3a = null;
        let wRev3b = null;
        let panelClients = [];
        let nextTurn = false;
        let panelRevision = 0;
        let wRev4a = null;
        let wRev4b = null;
        let rev4Checked = false;
        let be8AsyncTick = 0;
        let destroyedOldScript = false;
        let destroyedReloadScript = false;
        let tScript = null;
        let tTiler = null;
        let scTrToggle = null;
        let wt1 = null;
        let wt2 = null;
        let dTrCol = null;
        let dTrDw = null;
        let trCancelTick = 0;
        startSteps([
            {
                name: "BE-8: skipTaskbarChanged re-enrolls unassigned scratchpad window",
                until: () => w8b.frameGeometry.width === 716 && w8a.frameGeometry.width === 716
                    && script.settling.length === 0,
                run: () => {
                    // BE-8b: Real async kwin_wayland scratchpad unassign race (past the 1s settle
                    // timer, as in a real session!): restoreScratchpadWindow writes w8b.frameGeometry
                    // (updating requestedGeometry while frameGeometry stays at the scratchpad overlay
                    // until the client commits), then clears skipTaskbar/skipSwitcher/keepAbove.
                    // reconcilePreferred() first runs while !Placement.settled; once frameGeometryChanged
                    // commits later, w8b must cleanly rejoin the tile tree immediately instead of
                    // staying stranded overlapping w8a!
                    w8b.skipTaskbar = true;
                    w8b.skipSwitcher = true;
                    w8b.keepAbove = true;
                    w8b.frameGeometry = Qt.rect(200, 34, 1036, 536);
                    expect(sameRect(w8a.frameGeometry, Qt.rect(0, 34, 1440, 866)),
                        "BE-8b setup: scratchpad overlay detaches w8b and expands w8a");
                    // Async Wayland configure in flight: requestedGeometry updated to saved rect,
                    // frameGeometry still at scratchpad overlay!
                    w8b._holdRequested = true;
                    w8b.requestedGeometry = Qt.rect(580, 80, 480, 360);
                    w8b.skipTaskbar = false;
                    w8b.skipSwitcher = false;
                    w8b.keepAbove = false;
                    be8AsyncTick = Date.now();
                }
            },
            {
                name: "BE-8b: Wayland configure commits after initial unsettled reconcilePreferred",
                until: () => Date.now() - be8AsyncTick >= 40,
                run: () => {
                    // Initial Qt.callLater(reconcilePreferred) ran while unsettled; now client commits!
                    w8b._holdRequested = false;
                    w8b.frameGeometry = Qt.rect(580, 80, 480, 360);
                }
            },
            {
                name: "BE-8b: committed scratchpad unassign cleanly rejoins active tile tree",
                until: () => w8b.frameGeometry.width === 716 && w8a.frameGeometry.width === 716,
                run: () => {
                    // BE-8c: Size-hint-rounded Wayland client (e.g. KCalc committing 4px taller
                    // than requestedGeometry after scratchpad unassign): baseline-backed fallback
                    // timer must still cleanly re-enroll w8b without stranding it!
                    w8b.skipTaskbar = true;
                    w8b.skipSwitcher = true;
                    w8b.keepAbove = true;
                    w8b.frameGeometry = Qt.rect(200, 34, 1036, 536);
                    w8b._holdRequested = true;
                    w8b.requestedGeometry = Qt.rect(580, 80, 480, 360);
                    w8b.frameGeometry = Qt.rect(580, 80, 480, 364);
                    w8b.skipTaskbar = false;
                    w8b.skipSwitcher = false;
                    w8b.keepAbove = false;
                }
            },
            {
                name: "BE-8c: size-hint-rounded scratchpad unassign rejoins via baseline fallback",
                until: () => w8b.frameGeometry.width === 716 && w8a.frameGeometry.width === 716,
                run: () => {
                    w8b._holdRequested = false;
                    facade.forceNextWorkspaceBusy = true;
                    wBusy = addWin("be9-busy", "org.kde.kate", Qt.rect(240, 200, 420, 320), d1, out1);
                    expect(notifyCalls().length === noticesBeforeBusy,
                        "BE-9: Busy(3) refusal must not emit misleading 'does not fit' notification");
                }
            },
            {
                name: "BE-9: bounded retry admits window after transient Busy(3) clears",
                until: () => !!wBusy && !sameRect(wBusy.frameGeometry, Qt.rect(240, 200, 420, 320)),
                run: () => {
                    expect(notifyCalls().length === noticesBeforeBusy,
                        "BE-9: retried admission succeeds without any false refusal notice");
                    closeWin(wBusy);

                    // Review Regression 2: AutoFloatApps opt-in via Toggle Window Floating must survive Busy(3) retry.
                    KWin.writeConfig("AutoFloatApps", "org.kde.spectacle");
                    KWinStubs.Options.configChanged();
                    wRev2Auto = addWin("rev2-auto", "org.kde.spectacle", Qt.rect(220, 180, 360, 280), d1, out1);
                    expect(sameRect(wRev2Auto.frameGeometry, Qt.rect(220, 180, 360, 280)),
                        "Rev2 setup: AutoFloatApps window starts floating on tiled desktop");
                    facade.forceNextWorkspaceBusy = true;
                    focusWin(wRev2Auto);
                    scToggleFloat.activated();
                }
            },
            {
                name: "Rev2: AutoFloatApps Toggle Window Floating succeeds on Busy(3) retry",
                until: () => !!wRev2Auto && !sameRect(wRev2Auto.frameGeometry, Qt.rect(220, 180, 360, 280)),
                run: () => {
                    // Terminal refusal clears manualTiles override so later reconcile does not pull it back in.
                    scToggleFloat.activated(); // back to floating
                    wRev2Auto.minSize = { width: 1500, height: 100 };
                    focusWin(wRev2Auto);
                    scToggleFloat.activated(); // terminal refusal (too wide)
                    expect(sameRect(wRev2Auto.frameGeometry, Qt.rect(220, 180, 360, 280)),
                        "Rev2: terminal refusal keeps AutoFloatApps window floating");
                    wRev2Auto.minSize = { width: 1, height: 1 };
                    expect(!tilerObj || !tilerObj.manualTiles["rev2-auto"],
                        "Rev2: terminal refusal clears manualTiles override");
                    closeWin(wRev2Auto);
                    KWin.writeConfig("AutoFloatApps", "");
                    KWinStubs.Options.configChanged();

                    // Review Regression 3: Wayland maximize (frameGeometryChanged BEFORE maximizeMode/maximizedChanged)
                    // must NOT trigger external-move detach, must preserve floating baseline, and unmaximize must rejoin tiling.
                    scTileWs.activated(); // floating
                    wRev3a = addWin("rev3-a", "org.kde.ark", Qt.rect(70, 90, 460, 340), d1, out1);
                    wRev3b = addWin("rev3-b", "org.kde.filelight", Qt.rect(600, 110, 460, 340), d1, out1);
                    // Keep w8a/w8b on d2 temporarily so rev3 tests a clean 2-window layout on d1.
                    w8a.desktops = [d2];
                    w8b.desktops = [d2];
                    focusWin(wRev3a);
                    scUseDw.activated();
                    expect(wRev3a.frameGeometry.width === 716 && wRev3b.frameGeometry.width === 716,
                        "Rev3 setup: 2-window settled Dwindle on d1");
                    // Wayland maximize commit order: maximizedAboutToChange(3) -> frameGeometryChanged -> maximizeMode=3 + maximizedChanged
                    wRev3a.maximizedAboutToChange(3);
                    wRev3a.frameGeometry = Qt.rect(0, 34, 1440, 866);
                    wRev3a.maximizeMode = 3;
                    wRev3a.maximizedChanged();
                    expect(sameRect(wRev3b.frameGeometry, Qt.rect(0, 34, 1440, 866)),
                        "Rev3: maximizing settled tiled window expands surviving peer");
                    expect(!tilerObj || !tilerObj.manualFloats["rev3-a"],
                        "Rev3: maximizing must not mark window in manualFloats");
                    // Unmaximize: must rejoin tiling!
                    wRev3a.maximizedAboutToChange(0);
                    wRev3a.frameGeometry = Qt.rect(70, 90, 460, 340);
                    wRev3a.maximizeMode = 0;
                    wRev3a.maximizedChanged();
                }
            },
            {
                name: "Rev3: unmaximizing settled tiled window rejoins tiling and preserves floating baseline",
                until: () => !!wRev3a && wRev3a.frameGeometry.width === 716 && wRev3b.frameGeometry.width === 716,
                run: () => {
                    scTileWs.activated(); // floating -> must restore original [70, 90, 460, 340], NOT maximized frame!
                    expect(sameRect(wRev3a.frameGeometry, Qt.rect(70, 90, 460, 340)),
                        "Rev3: Floating after maximize/unmaximize preserves original baseline (got " + wRev3a.frameGeometry + ")");
                    closeWin(wRev3a);
                    closeWin(wRev3b);

                    // #395: the panel comes back after screensChanged. KWin rearranges
                    // even unchanged cells and their restore needs a fresh provider request.
                    ws.screens = [out1, out2];
                    panelClients = floats.map((rect, i) =>
                        addWin("panel" + i, "org.example.panel" + i, rect, d1, out1));
                    focusWin(panelClients[0]);
                    scUseMs.activated();
                    facade.workspaceBatchLog = [];
                    ws.windowAdded({ dock: true, normalWindow: false, output: out2 });
                    Qt.callLater(() => { nextTurn = true; });
                }
            },
            {
                name: "#395: secondary panel returns after reconnect",
                until: () => nextTurn,
                run: () => {
                    const batch = facade.workspaceBatchLog[0];
                    expect(batch && !batch.restoring && batch.ids.join() === "panel0,panel2,panel1",
                        "refresh all unchanged cells in the original order");
                    ws.screens = [out1];
                    scTileZoom.activated();
                    panelClients.forEach((w, i) => { w.requestedGeometry = floats[i]; });
                    facade.deferNextWorkspaceCommit = true;
                    ws.screens = [out1, out2];
                    panelRevision = facade.deferredWorkspaceRevision;
                    ws.windowAdded({ dock: true, normalWindow: false, output: out2 });
                    nextTurn = false;
                    Qt.callLater(() => { nextTurn = true; });
                }
            },
            {
                name: "#395: returning panel supersedes the pending peers of a zoomed window",
                until: () => nextTurn,
                run: () => {
                    facade.workspaceLayoutStatuses[String(panelRevision)] = 3;
                    panelClients.forEach(w => { w.frameGeometry = w.requestedGeometry; });
                    expect(sameRect(panelClients[0].frameGeometry, ws.maximizeArea),
                        "restore zoom even if the panel supersedes the first peer batch");
                    scTileZoom.activated();
                    // The same move outside an output change belongs to the user.
                    panelClients[1].frameGeometry = floats[1];
                    nextTurn = false;
                    Qt.callLater(() => { nextTurn = true; });
                }
            },
            {
                name: "#395: deliberate move back to the saved position",
                until: () => nextTurn,
                run: () => {
                    expect(sameRect(panelClients[2].frameGeometry, Qt.rect(724, 34, 716, 866)),
                        "moving B to its floating frame reflows the remaining two clients");
                    scTileWs.activated();
                    panelClients.forEach((w, i) => {
                        expect(sameRect(w.frameGeometry, floats[i]), "panel restore client " + i);
                        closeWin(w);
                    });
                    ws.screens = [out1];

                    // Review Regression 4: MasterFraction config change while another activity is active
                    // must apply when switching back to that activity, while preserving toggled width when unchanged.
                    KWin.writeConfig("MasterFraction", 0.5);
                    KWinStubs.Options.configChanged();
                    wRev4a = addWin("rev4-a", "org.kde.ark", Qt.rect(60, 80, 440, 320), d1, out1, { activities: ["act-1"] });
                    wRev4b = addWin("rev4-b", "org.kde.filelight", Qt.rect(560, 80, 440, 320), d1, out1, { activities: ["act-1"] });
                    focusWin(wRev4a);
                    scUseMs.activated();
                    expect(wRev4a.frameGeometry.width === 716, "Rev4 setup: act-1 Master/Stack at 0.5 (width 716)");
                    // Switch to act-2, change MasterFraction to 0.6, then switch back to act-1!
                    ws.currentActivity = "act-2";
                    KWin.writeConfig("MasterFraction", 0.6);
                    KWinStubs.Options.configChanged();
                    ws.currentActivity = "act-1";
                }
            },
            {
                name: "Rev4: deferred MasterFraction change applies when inactive activity reactivates",
                until: () => !!wRev4a && wRev4a.frameGeometry.width === 860,
                run: () => {
                    // Verify toggled width STILL survives an activity round-trip when config did not change!
                    focusWin(wRev4a);
                    scWidth.activated(); // 0.6 -> alternate 0.4 -> width 572
                    expect(wRev4a.frameGeometry.width === 572,
                        "Rev4: toggling width on act-1 switches to alternate 0.4 (572px), got " + wRev4a.frameGeometry.width);
                    ws.currentActivity = "act-2";
                    ws.currentActivity = "act-1";
                    rev4Checked = true;
                }
            },
            {
                name: "Rev4b: toggled width preserved across activity switch when config unchanged",
                until: () => rev4Checked && wRev4a.frameGeometry.width === 572,
                run: () => {
                    scTileWs.activated(); // floating
                    closeWin(wRev4a);
                    closeWin(wRev4b);
                    KWin.writeConfig("MasterFraction", 0.5);
                    KWinStubs.Options.configChanged();
                    // Restore w8a/w8b onto d1 in dwindle for BE-14 reload test.
                    w8a.desktops = [d1];
                    w8b.desktops = [d1];
                    w8a.frameGeometry = Qt.rect(50, 80, 480, 360);
                    w8b.frameGeometry = Qt.rect(580, 80, 480, 360);
                    focusWin(w8a);
                    scUseDw.activated();
                }
            },
            {
                name: "BE-12: removed desktop UUID pruned from layoutSettings",
                until: () => script.desktopLayout("desk-new-auto") === "floating",
                run: () => {
                    // BE-14: destroy active script (deferred Component.onDestruction saves baselines).
                    script.Component.destruction.connect(() => {
                        destroyedOldScript = true;
                    });
                    script.destroy();
                    script = null;
                }
            },
            {
                name: "BE-14: fresh reload after destruction preserves pre-reload floating baselines",
                until: () => destroyedOldScript,
                run: () => {
                    const origA = Qt.rect(50, 80, 480, 360);
                    const origB = Qt.rect(580, 80, 480, 360);
                    script = loadPlacementScript();
                    expect(script !== null, "BE-14: reloaded placement script loaded cleanly");
                    const scReloadToggle = shortcutNamed(script, "Plasma Fusion: Tile Workspace");
                    focusWin(w8a);
                    scReloadToggle.activated(); // switch d1 to floating after reload!
                    expect(sameRect(w8a.frameGeometry, origA) && sameRect(w8b.frameGeometry, origB),
                        "BE-14: reloaded script preserved floating baselines (w8a=" + w8a.frameGeometry + ", w8b=" + w8b.frameGeometry + ")");
                    closeWin(w8a);
                    closeWin(w8b);
                    script.Component.destruction.connect(() => {
                        destroyedReloadScript = true;
                    });
                    script.destroy();
                    script = null;
                }
            },
            {
                name: "Findings 3 & 7: transient-only backend gates Columns and emits OSD on retried start",
                until: () => destroyedReloadScript,
                run: () => {
                    ws.transientTilingImpl = () => transientOnlyFacade;
                    KWin.writeConfig("DefaultWorkspaceLayout", "floating");
                    KWin.writeConfig("LayoutSwitchOsd", true);
                    tScript = loadPlacementScript();
                    expect(tScript !== null, "Findings 3 & 7: transient-only placement script loaded");
                    tTiler = findChildByName(tScript, "tiler");
                    scTrToggle = shortcutNamed(tScript, "Plasma Fusion: Tile Workspace");
                    expect(!!tTiler && !tTiler.canPlaceWorkspaceDwindle && tTiler.canResizeWidth,
                        "Findings 3 & 7 setup: transient-only backend has resizeMasterWidth without applyWorkspaceLayout");

                    // Finding 3a: DefaultWorkspaceLayout="columns" must NOT be inherited on transient-only backend,
                    // while "dwindle" still works.
                    KWin.writeConfig("DefaultWorkspaceLayout", "columns");
                    KWinStubs.Options.configChanged();
                    dTrCol = fakeDesktop.createObject(harness, { id: "desk-tr-col", name: "TrCol" });
                    ws.desktops = [d1, d2, dTrCol];
                    expect(tScript.desktopLayout("desk-tr-col") === "floating",
                        "Finding 3: transient-only backend does not inherit DefaultWorkspaceLayout=columns");

                    KWin.writeConfig("DefaultWorkspaceLayout", "dwindle");
                    KWinStubs.Options.configChanged();
                    dTrDw = fakeDesktop.createObject(harness, { id: "desk-tr-dw", name: "TrDw" });
                    ws.desktops = [d1, d2, dTrCol, dTrDw];
                    expect(tScript.desktopLayout("desk-tr-dw") === "dwindle",
                        "Finding 3: transient-only backend still inherits DefaultWorkspaceLayout=dwindle");
                    tScript.setDesktopLayout("desk-tr-dw", "floating");
                    ws.desktops = [d1, d2];
                    dTrCol._destroyed = true;
                    dTrDw._destroyed = true;
                    KWin.writeConfig("DefaultWorkspaceLayout", "floating");
                    KWinStubs.Options.configChanged();

                    // Finding 3b: desktop-scoped applyMode("columns") is refused with "unavailable" and does NOT
                    // persist "columns" or fall back to transient Master/Stack, while "master-stack" still succeeds.
                    ws.currentDesktop = d1;
                    wt1 = addWin("tr-w1", "org.fusion.tr1", Qt.rect(60, 80, 440, 320), d1, out1);
                    wt2 = addWin("tr-w2", "org.fusion.tr2", Qt.rect(540, 80, 440, 320), d2, out1);
                    focusWin(wt1);
                    let colResult = "";
                    let colReason = "";
                    tTiler.applyMode({ desktop: d1, activity: "act-1", output: out1, mode: "columns",
                                       window: wt1, scope: "desktop" }, (r, why) => {
                        colResult = r;
                        colReason = why || "";
                    });
                    expect(colResult === "refused" && colReason === "unavailable"
                            && tScript.desktopLayout("desk-1") === "floating" && !transientOnlyFacade.treeAlive,
                        "Finding 3: desktop-scoped columns request refused on transient-only backend without fallback");

                    let msResult = "";
                    tTiler.applyMode({ desktop: d1, activity: "act-1", output: out1, mode: "master-stack",
                                       window: wt1, scope: "desktop" }, r => { msResult = r; });
                    expect(msResult === "done" && tScript.desktopLayout("desk-1") === "master-stack",
                        "Finding 3: desktop-scoped master-stack still works on transient-only backend");
                    tTiler.applyMode({ desktop: d1, activity: "act-1", output: out1, mode: "floating",
                                       window: wt1, scope: "desktop" }, () => {});
                    expect(!transientOnlyFacade.treeAlive && tScript.desktopLayout("desk-1") === "floating",
                        "Finding 7 setup: returned d1 to floating on transient-only backend");

                    // Finding 7a: transient toggle() hits Busy(3) once -> stays silent -> emits OSD once retry succeeds!
                    DBusStubs.SessionBus.calls = [];
                    transientOnlyFacade.admitBusyCount = 1;
                    focusWin(wt1);
                    scTrToggle.activated();
                    expect(!transientOnlyFacade.treeAlive && osdCalls().length === 0,
                        "Finding 7a: transient toggle stays silent while Busy admission retry is pending");
                }
            },
            {
                name: "Finding 7a: retried transient start emits OSD on done, then test transfer retry (7b)",
                until: () => transientOnlyFacade.treeAlive && transientOnlyFacade.owned === wt1,
                run: () => {
                    const osds = osdCalls();
                    expect(osds.length === 1
                            && osds[0].message.arguments[0] === "view-split-left-right"
                            && osds[0].message.arguments[1] === "Master/Stack",
                        "Finding 7a: retried transient toggle emits Master/Stack OSD on done");

                    // Finding 7b: session.active && !same transfer hits Busy(3) once -> stays silent -> emits OSD on retry!
                    DBusStubs.SessionBus.calls = [];
                    transientOnlyFacade.admitBusyCount = 1;
                    ws.currentDesktop = d2;
                    focusWin(wt2);
                    scTrToggle.activated();
                    expect(!transientOnlyFacade.treeAlive && osdCalls().length === 0,
                        "Finding 7b: transient transfer retry stays silent while Busy retry is pending");
                }
            },
            {
                name: "Finding 7b: retried transient transfer emits OSD on done, then test cancelled retry (7c)",
                until: () => transientOnlyFacade.treeAlive && transientOnlyFacade.owned === wt2,
                run: () => {
                    const osds = osdCalls();
                    expect(osds.length === 1
                            && osds[0].message.arguments[0] === "view-split-left-right"
                            && osds[0].message.arguments[1] === "Master/Stack",
                        "Finding 7b: retried transient transfer toggle emits Master/Stack OSD on done");

                    // Untoggle d2, then trigger a retry and cancel it -> must stay silent!
                    scTrToggle.activated();
                    expect(!transientOnlyFacade.treeAlive, "Finding 7c setup: untoggled d2 cleanly");
                    DBusStubs.SessionBus.calls = [];
                    transientOnlyFacade.admitBusyCount = 10;
                    scTrToggle.activated();
                    expect(!!tTiler.pendingStart && osdCalls().length === 0,
                        "Finding 7c: retry scheduled without premature OSD");
                    tTiler.cancelPendingStart();
                    trCancelTick = Date.now();
                }
            },
            {
                name: "Finding 7c: cancelled retry stays silent, then test exhausted retries (7d)",
                until: () => Date.now() - trCancelTick >= 150,
                run: () => {
                    expect(!transientOnlyFacade.treeAlive && osdCalls().length === 0,
                        "Finding 7c: cancelled transient retry stays silent");
                    // Finding 7d: exhausted retries stay silent!
                    DBusStubs.SessionBus.calls = [];
                    transientOnlyFacade.admitBusyCount = 20;
                    scTrToggle.activated();
                    expect(!!tTiler.pendingStart && osdCalls().length === 0,
                        "Finding 7d: exhausted-retry test scheduled without premature OSD");
                }
            },
            {
                name: "Finding 7d: exhausted transient retries emit 0 OSD and clean up",
                until: () => !tTiler.pendingStart,
                run: () => {
                    expect(!transientOnlyFacade.treeAlive && osdCalls().length === 0,
                        "Finding 7d: exhausted transient retries emit 0 OSD");
                    transientOnlyFacade.admitBusyCount = 0;
                    closeWin(wt1);
                    closeWin(wt2);
                    tScript.destroy();
                    tScript = null;
                }
            }
        ]);
    }
}
