/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Loads the real placement main.qml for tiling_lifecycle_test.py's workspace-set-review and
    workspace-set-retry scenarios: the real helper asks for a review or a retry and the real
    script answers it. Two displays at different scales (DP-1 at 1, eDP-1 at 1.5) and three
    desktops. The lane decides what KWin offers: "stock" no native facade, "transient" a facade
    with the width control but without per-workspace layouts, "full" both. The mock facades
    record every call made to them, so the driver can show a review makes none.
*/

import QtQuick
import org.kde.kwin as KWinStubs

Item {
    id: harness

    property string lane: "stock"
    property QtObject script: null
    property string problem: ""
    // Set by the driver; every window takes its place for that arrangement (arrange()).
    property string arrangement: "distinct"
    property string activity: "act-1"
    property string lastSnapshot: ""
    property string lastReviews: ""
    property string lastRetries: ""
    property string lastTiler: ""
    // Set by the driver: one change to the windows or displays as JSON (applyEdit()), with a
    // sequence number so the same change can be made twice.
    property string edit: ""
    property var facadeCalls: []
    // When set, the next read of a display's work area takes this long, as a busy KWin would.
    property int stallMs: 0
    property int retryStallMs: 0
    property int retryAreaReads: 0
    property bool readingRetry: false
    property var areaRects: ({})
    property var outputs: ({})
    property var desks: []
    property var wins: []
    readonly property var leaf: ({ transient: true })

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
            property rect geometry: Qt.rect(0, 0, 1920, 1080)
            property real devicePixelRatio: 1
        }
    }

    Component {
        id: fakeWindow
        QtObject {
            property string internalId: ""
            property rect frameGeometry: Qt.rect(0, 0, 400, 300)
            property var requestedGeometry: null
            onFrameGeometryChanged: requestedGeometry = frameGeometry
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
            property string resourceName: ""
            property string desktopFileName: ""
            property string caption: ""
            property string captionNormal: caption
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
            // KWin's Window.moveableAcrossScreens; a var, so the driver can make it unknown.
            property var moveableAcrossScreens: true
            signal interactiveMoveResizeStarted()
            signal interactiveMoveResizeFinished()
            signal transientRestorationCompleted(rect restoredFrame)
            signal maximizedAboutToChange(int mode)
            signal maximizedChanged()
            function setMaximize(vertically, horizontally) {
                maximizeMode = (vertically ? 1 : 0) | (horizontally ? 2 : 0);
            }
        }
    }

    // The transient tiling facade as the regressions harness models it: a master tile and stack
    // cells, recording each call.
    component TransientFacade: QtObject {
        readonly property string grantedToken: "{c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f}"
        property var entries: ({})
        property var tracked: ({})
        property var floatings: ({})
        property var owned: null
        property bool treeAlive: false
        property int nextGeneration: 0
        property rect masterRect: Qt.rect(0, 0, 960, 1044)

        signal treeChanged()

        function note(name) {
            harness.facadeCalls = harness.facadeCalls.concat([name]);
        }
        function plain(r) {
            return { x: r.x, y: r.y, width: r.width, height: r.height };
        }
        function registerProvider(item) { note("registerProvider"); return grantedToken; }
        function trackWindow(w, key) {
            note("trackWindow");
            if (tracked[String(w.internalId)] !== undefined) {
                return false;
            }
            tracked[String(w.internalId)] = key;
            return true;
        }
        function windowBinding(w) { note("windowBinding"); return tracked[String(w.internalId)] || ""; }
        function record(token, rev, w, rect, seq, origin) { note("record"); return 0; }
        function snapshot() { note("snapshot"); return { entries: entries }; }
        function hasTree() { note("hasTree"); return treeAlive; }
        function masterWindowRect() { note("masterWindowRect"); return masterRect; }
        function floatingFrame(w) {
            note("floatingFrame");
            const f = floatings[String(w.internalId)];
            return f ? Qt.rect(f.x, f.y, f.width, f.height) : Qt.rect(0, 0, 0, 0);
        }
        function settleWindow(w, token) { note("settleWindow"); return 1; }
        function createTile(output, desktop, rect) {
            note("createTile");
            nextGeneration += 1;
            treeAlive = true;
            return { result: 0, generation: nextGeneration };
        }
        function admitTile(gen, w, key, token) {
            note("admitTile");
            floatings[String(w.internalId)] = plain(w.frameGeometry);
            owned = w;
            w.tile = harness.leaf;
            w.frameGeometry = masterRect;
            return 0;
        }
        function releaseTile(gen) {
            note("releaseTile");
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
            note("restoreWindow");
            const back = floatings[String(w.internalId)];
            delete floatings[String(w.internalId)];
            if (owned === w) {
                owned = null;
                w.tile = null;
            }
            if (back) {
                w.frameGeometry = Qt.rect(back.x, back.y, back.width, back.height);
            }
        }
        function resizeMasterWidth(gen, w, fraction, token) {
            note("resizeMasterWidth");
            return { result: 0, target: masterRect };
        }
        function placeStackWindow(gen, w, cell, token) {
            note("placeStackWindow");
            w.frameGeometry = cell;
            return 0;
        }
        function enableLayoutTransitions(gen, token) { note("enableLayoutTransitions"); return true; }
        function restoreLayoutMasterWindow(gen, w, token) { note("restoreLayoutMasterWindow"); restoreWindow(w); return true; }
        function restoreLayoutStackWindow(gen, w, frame, token) {
            note("restoreLayoutStackWindow");
            w.frameGeometry = frame;
            return true;
        }
    }

    TransientFacade {
        id: transientFacade
    }

    // Plasma Fusion's full facade: the transient one plus per-workspace layouts.
    TransientFacade {
        id: fullFacade
        property int nextRevision: 0

        signal workspaceLayoutMismatch(var revision, var frame)
        signal workspaceLayoutSettled(var revision)

        function workspaceLayoutMinimum(w) {
            note("workspaceLayoutMinimum");
            return { width: w.minSize.width, height: w.minSize.height };
        }
        function announceWorkspaceOverflow(w, output, desktop, token) { note("announceWorkspaceOverflow"); return true; }
        function applyWorkspaceLayout(output, desktop, cells, restoring, token) {
            note("applyWorkspaceLayout");
            return token === grantedToken ? 0 : 8;
        }
        function applyWorkspaceLayoutDetailed(output, desktop, cells, restoring, token) {
            note("applyWorkspaceLayoutDetailed");
            if (token !== grantedToken) {
                return { result: 8, revision: 0 };
            }
            nextRevision += 1;
            return { result: 0, revision: nextRevision };
        }
        function workspaceLayoutStatus(revision) { note("workspaceLayoutStatus"); return 1; }
    }

    // Every window's place per arrangement: [display, desktops (1-based; "all" for every
    // desktop), x, y, width, height, extra properties]. The sets the driver reviews are Kate's.
    function layoutFor(name) {
        const edpLeft = [1920, 0, 639.333, 764];
        const places = [
            // Already where the eDP-1 slot puts it, as a 1.5 scale rounds it.
            ["eDP-1", [1], ...edpLeft, {}],
            ["eDP-1", [1], 2560, 0, 640, 764, {}],
            // Another app at the DP-1 left slot: never a candidate.
            ["DP-1", [1], 0, 0, 960, 1044, {}],
            ["DP-1", [2], 0, 0, 1920, 1080, { fullScreen: true }],
            ["DP-1", "all", 960, 522, 960, 522, { onAllDesktops: true }],
            ["DP-1", [2], 0, 522, 960, 522, { moveable: false }],
            ["DP-1", [1], 0, 0, 480, 1044, { tile: leaf }],
            ["DP-1", [1], 480, 0, 480, 522, { keepAbove: true }],
        ];
        if (name === "identical") {
            places[1] = ["DP-1", [1], 960, 0, 960, 522, {}];
            places[6] = ["DP-1", [1], 960, 0, 960, 522, {}];
        } else if (name === "displays") {
            // The DP-1 window first in stacking order: a slot without a display must not take it
            // from the slot that names DP-1.
            places[0] = ["DP-1", [1], 0, 0, 960, 1044, {}];
            places[1] = ["eDP-1", [1], ...edpLeft, {}];
        } else if (name === "session") {
            // A plain editor beside the other app, for a tiling session to take as master.
            places[1] = ["DP-1", [1], 960, 0, 960, 1044, {}];
            places[6] = ["DP-1", [1], 0, 0, 480, 1044, {}];
        }
        return places;
    }

    function arrange() {
        if (wins.length === 0) {
            return;
        }
        const places = layoutFor(arrangement);
        // Windows the driver added later keep their own place.
        for (let i = 0; i < Math.min(wins.length, places.length); ++i) {
            const [display, onDesktops, x, y, width, height, extra] = places[i];
            const w = wins[i];
            w.output = outputs[display];
            w.onAllDesktops = onDesktops === "all";
            w.desktops = onDesktops === "all" ? [] : onDesktops.map(n => desks[n - 1]);
            w.fullScreen = !!extra.fullScreen;
            w.moveable = extra.moveable !== false;
            w.keepAbove = !!extra.keepAbove;
            w.minimized = !!extra.minimized;
            w.maximizeMode = 0;
            w.moveableAcrossScreens = true;
            w.activities = [];
            w.tile = extra.tile === undefined ? null : extra.tile;
            w.frameGeometry = Qt.rect(x, y, width, height);
        }
    }

    function appWindow(cls, n) {
        return fakeWindow.createObject(harness, {
            internalId: "{0b9d8c1e-5a2f-4c3b-9e7d-00000000000" + n + "}",
            resourceClass: cls,
            resourceName: cls,
            desktopFileName: cls,
            caption: "secret-notes-" + n + ".txt - " + cls,
        });
    }

    // {window: index, set: {property: value}} changes a window (frame as [x, y, w, h], output by
    // name); {add: [class, n, display, desktop, x, y, w, h]} maps a new window as KWin
    // announces one; {close: index} closes a window; {screens: [names]} leaves those displays.
    function applyEdit(e) {
        const ws = KWinStubs.Workspace;
        if (e.window !== undefined) {
            const w = wins[e.window];
            for (const key in e.set) {
                if (key === "frame") {
                    w.frameGeometry = Qt.rect(e.set.frame[0], e.set.frame[1], e.set.frame[2], e.set.frame[3]);
                } else if (key === "output") {
                    w.output = outputs[e.set.output];
                } else {
                    w[key] = e.set[key];
                }
            }
        }
        if (e.add) {
            const [cls, n, display, desktop, x, y, width, height] = e.add;
            const w = appWindow(cls, n);
            w.output = outputs[display];
            w.desktops = [desks[desktop - 1]];
            w.frameGeometry = Qt.rect(x, y, width, height);
            wins = wins.concat([w]);
            ws.windows = ws.windows.concat([w]);
            ws.windowAdded(w);
        }
        if (e.close !== undefined) {
            const w = wins[e.close];
            ws.windows = ws.windows.filter(o => o !== w);
            w.deleted = true;
            ws.windowRemoved(w);
        }
        if (e.screens) {
            ws.screens = e.screens.map(name => outputs[name]);
        }
    }

    onEditChanged: {
        if (edit !== "") {
            applyEdit(JSON.parse(edit));
        }
    }

    function areaOf(name) {
        if (readingRetry) {
            ++retryAreaReads;
        }
        if (stallMs > 0) {
            const until = Date.now() + stallMs;
            stallMs = 0;
            while (Date.now() < until) {
            }
        }
        return areaRects[name];
    }

    onArrangementChanged: arrange()
    onActivityChanged: KWinStubs.Workspace.currentActivity = activity

    function tiler() {
        for (let i = 0; i < script.data.length; ++i) {
            if (script.data[i] && script.data[i].objectName === "tiler") {
                return script.data[i];
            }
        }
        return null;
    }

    function tilerState() {
        const t = tiler();
        const s = t ? t.session : null;
        return {
            canResizeWidth: !!t && t.canResizeWidth,
            canPlaceWorkspaceLayouts: !!t && t.canPlaceWorkspaceDwindle,
            active: !!s && s.active,
            master: s && s.master ? s.master.internalId : null,
            stack: s && s.stack ? s.stack.map(w => w.internalId) : [],
            desktop: s && s.desktop ? String(s.desktop.id) : null,
            activity: s ? String(s.activity || "") : null,
            output: s && s.output ? String(s.output.name) : null,
            layouts: desks.map(d => script.desktopLayout(String(d.id))),
        };
    }

    function takeTiler() {
        lastTiler = JSON.stringify(tilerState());
    }

    // Everything a review could change, as text the driver compares before and after.
    function takeSnapshot() {
        const ws = KWinStubs.Workspace;
        const r = g => [g.x, g.y, g.width, g.height];
        lastSnapshot = JSON.stringify({
            windows: ws.windows.map(w => ({
                id: w.internalId,
                frame: r(w.frameGeometry),
                requested: w.requestedGeometry ? r(w.requestedGeometry) : null,
                output: w.output ? w.output.name : null,
                desktops: (w.desktops || []).map(d => d.id),
                onAllDesktops: w.onAllDesktops,
                activities: Array.from(w.activities || []),
                fullScreen: w.fullScreen,
                minimized: w.minimized,
                maximizeMode: w.maximizeMode,
                keepAbove: w.keepAbove,
                tiled: w.tile !== null,
            })),
            desktops: ws.desktops.map(d => d.id),
            currentDesktop: ws.currentDesktop ? ws.currentDesktop.id : null,
            currentActivity: ws.currentActivity,
            screens: ws.screens.map(s => s.name),
            sentTo: ws.sentTo ? ws.sentTo.name : null,
            activeWindow: ws.activeWindow ? ws.activeWindow.internalId : null,
            pending: JSON.stringify(script.pendingWorkspaceSets),
            tiler: tilerState(),
            facadeCalls: facadeCalls,
        });
    }

    // The reviews the script keeps: handles to window ids, which stay in KWin.
    function takeReviews() {
        lastReviews = JSON.stringify(script.workspaceSetReviews);
    }

    function shortcut(name) {
        for (let i = 0; i < script.data.length; ++i) {
            const child = script.data[i];
            if (child && child.name === name) {
                return child;
            }
        }
        return null;
    }

    // Through the action the script registers, as kglobalaccel runs it: unbound by default.
    function review() {
        const action = shortcut("Plasma Fusion: Review Workspace Set");
        if (!action) {
            problem = "the script registers no review action";
            return;
        }
        if (action.sequence !== "") {
            problem = "the review action has a default key: " + action.sequence;
        }
        action.activated();
    }

    function retry() {
        const action = shortcut("Plasma Fusion: Retry Workspace Set");
        if (!action) {
            problem = "the script registers no retry action";
            return;
        }
        if (action.sequence !== "") {
            problem = "the retry action has a default key: " + action.sequence;
        }
        retryAreaReads = 0;
        readingRetry = true;
        stallMs = retryStallMs;
        action.activated();
        readingRetry = false;
        stallMs = 0;
    }

    // The retries the script answered and the launches it holds, which stay in KWin.
    function takeRetries() {
        lastRetries = JSON.stringify({ answered: script.workspaceSetRetries, launches: script.workspaceSetLaunches });
    }

    // Ends a pending Open before its plan expires.
    function clearPending() {
        script.pendingWorkspaceSets = [];
    }

    function apply() {
        script.applyWorkspaceSetFromIpc();
    }

    // A tiling session with the second editor as master, as the Tile Workspace key starts one.
    function tileWorkspace() {
        KWinStubs.Workspace.activeWindow = wins[1];
        shortcut("Plasma Fusion: Tile Workspace").activated();
    }

    Component.onCompleted: {
        const ws = KWinStubs.Workspace;
        const dp = fakeOutput.createObject(harness, { name: "DP-1", geometry: Qt.rect(0, 0, 1920, 1080) });
        const edp = fakeOutput.createObject(harness, {
            name: "eDP-1", geometry: Qt.rect(1920, 0, 1280, 800), devicePixelRatio: 1.5,
        });
        outputs = { "DP-1": dp, "eDP-1": edp };
        desks = [fakeDesktop.createObject(harness, { id: "desk-1", name: "Work" }),
                 fakeDesktop.createObject(harness, { id: "desk-2", name: "Chat" }),
                 fakeDesktop.createObject(harness, { id: "desk-3", name: "Notes" })];
        ws.screens = [dp, edp];
        ws.activeScreen = dp;
        ws.desktops = desks;
        ws.currentDesktop = desks[0];
        areaRects = { "DP-1": Qt.rect(0, 0, 1920, 1044), "eDP-1": Qt.rect(1920, 0, 1280, 764) };
        ws.outputAreas = {
            get "DP-1"() { return harness.areaOf("DP-1"); },
            get "eDP-1"() { return harness.areaOf("eDP-1"); },
        };
        ws.desktopAreas = ({});
        ws.outputDesktops = ({});
        ws.activeWindow = null;
        ws.currentActivity = activity;
        ws.activities = ["act-1", "act-2"];
        ws.transientTilingImpl = lane === "full" ? (() => fullFacade)
                               : lane === "transient" ? (() => transientFacade) : null;
        const made = [];
        const classes = ["org.kde.kate", "org.kde.kate", "org.kde.konsole", "org.kde.kate", "org.kde.kate",
                         "org.kde.kate", "org.kde.kate", "org.kde.kate"];
        for (let i = 0; i < classes.length; ++i) {
            made.push(appWindow(classes[i], i + 1));
        }
        wins = made;
        arrange();
        ws.windows = made;
        const comp = Qt.createComponent("file://" + packagesRoot
            + "/scripts/plasmafusion-placement/contents/ui/main.qml");
        if (comp.status !== Component.Ready) {
            problem = "placement main.qml failed to load: " + comp.errorString();
            return;
        }
        script = comp.createObject(harness);
        if (!script) {
            problem = "placement main.qml createObject returned null";
        }
    }
}
