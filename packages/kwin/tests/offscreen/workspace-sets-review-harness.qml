/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Loads the real placement main.qml for tiling_lifecycle_test.py's workspace-set-review
    scenarios: the real helper asks for a review and the real script answers it. Two displays at
    different scales (DP-1 at 1, eDP-1 at 1.5) and two desktops. With full set, a mock native
    facade stands in for Plasma Fusion's KWin and records every call made to it, so the driver
    can show a review makes none.
*/

import QtQuick
import org.kde.kwin as KWinStubs

Item {
    id: harness

    property bool full: false
    property QtObject script: null
    property string problem: ""
    // Set by the driver; every window takes its place for that arrangement (arrange()).
    property string arrangement: "distinct"
    property string lastSnapshot: ""
    property string lastReviews: ""
    property var facadeCalls: []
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
            signal interactiveMoveResizeStarted()
            signal interactiveMoveResizeFinished()
            signal transientRestorationCompleted(rect restoredFrame)
            signal maximizedAboutToChange(int mode)
            signal maximizedChanged()
        }
    }

    // Answers like the native facade the regressions harness models, and records each call.
    QtObject {
        id: facade
        readonly property string grantedToken: "{c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f}"
        property var entries: ({})
        property var tracked: ({})
        property int nextGeneration: 0
        property int nextRevision: 0

        signal treeChanged()
        signal workspaceLayoutMismatch(var revision, var frame)
        signal workspaceLayoutSettled(var revision)

        function note(name) {
            harness.facadeCalls = harness.facadeCalls.concat([name]);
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
        function hasTree() { note("hasTree"); return false; }
        function masterWindowRect() { note("masterWindowRect"); return Qt.rect(0, 0, 960, 1044); }
        function floatingFrame(w) { note("floatingFrame"); return Qt.rect(0, 0, 0, 0); }
        function settleWindow(w, token) { note("settleWindow"); return 1; }
        function createTile(output, desktop, rect) {
            note("createTile");
            nextGeneration += 1;
            return { result: 0, generation: nextGeneration };
        }
        function admitTile(gen, w, key, token) { note("admitTile"); return 0; }
        function releaseTile(gen) { note("releaseTile"); return 0; }
        function restoreWindow(w) { note("restoreWindow"); }
        function resizeMasterWidth(gen, w, fraction, token) {
            note("resizeMasterWidth");
            return { result: 0, target: Qt.rect(0, 0, 960, 1044) };
        }
        function placeStackWindow(gen, w, cell, token) { note("placeStackWindow"); return 0; }
        function enableLayoutTransitions(gen, token) { note("enableLayoutTransitions"); return true; }
        function restoreLayoutMasterWindow(gen, w, token) { note("restoreLayoutMasterWindow"); return true; }
        function restoreLayoutStackWindow(gen, w, frame, token) { note("restoreLayoutStackWindow"); return true; }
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
    // desktop), x, y, width, height, extra properties]. The set the driver reviews is Kate's.
    function layoutFor(name) {
        const left = [1920, 0, 639.333, 764];
        const tiledAt = name === "identical" ? ["DP-1", [2], 0, 0, 960, 522, { tile: null }]
                                             : ["DP-1", [1], 0, 0, 480, 1044, { tile: leaf }];
        const second = name === "identical" ? ["DP-1", [2], 0, 0, 960, 522, {}]
                                            : ["eDP-1", [1], 2560, 0, 640, 764, {}];
        return [
            // Already where the eDP-1 slot puts it, as a 1.5 scale rounds it.
            ["eDP-1", [1], ...left, {}],
            second,
            // Another app at the DP-1 left slot: never a candidate.
            ["DP-1", [1], 0, 0, 960, 1044, {}],
            ["DP-1", [2], 0, 0, 1920, 1080, { fullScreen: true }],
            ["DP-1", "all", 960, 522, 960, 522, { onAllDesktops: true }],
            ["DP-1", [2], 0, 522, 960, 522, { moveable: false }],
            tiledAt,
        ];
    }

    function arrange() {
        if (wins.length === 0) {
            return;
        }
        const places = layoutFor(arrangement);
        for (let i = 0; i < wins.length; ++i) {
            const [display, onDesktops, x, y, width, height, extra] = places[i];
            const w = wins[i];
            w.output = outputs[display];
            w.onAllDesktops = onDesktops === "all";
            w.desktops = onDesktops === "all" ? [] : onDesktops.map(n => desks[n - 1]);
            w.fullScreen = !!extra.fullScreen;
            w.moveable = extra.moveable !== false;
            w.tile = extra.tile === undefined ? null : extra.tile;
            w.frameGeometry = Qt.rect(x, y, width, height);
        }
    }

    onArrangementChanged: arrange()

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
                fullScreen: w.fullScreen,
                minimized: w.minimized,
                maximizeMode: w.maximizeMode,
                keepAbove: w.keepAbove,
                tiled: w.tile !== null,
            })),
            desktops: ws.desktops.map(d => d.id),
            currentDesktop: ws.currentDesktop ? ws.currentDesktop.id : null,
            screens: ws.screens.map(s => s.name),
            sentTo: ws.sentTo ? ws.sentTo.name : null,
            activeWindow: ws.activeWindow ? ws.activeWindow.internalId : null,
            pending: JSON.stringify(script.pendingWorkspaceSets),
            facadeCalls: facadeCalls,
        });
    }

    // The reviews the script keeps: handles to window ids, which stay in KWin.
    function takeReviews() {
        lastReviews = JSON.stringify(script.workspaceSetReviews);
    }

    // Through the action the script registers, as kglobalaccel runs it: unbound by default.
    function review() {
        for (let i = 0; i < script.data.length; ++i) {
            const child = script.data[i];
            if (child && child.name === "Plasma Fusion: Review Workspace Set") {
                if (child.sequence !== "") {
                    problem = "the review action has a default key: " + child.sequence;
                }
                child.activated();
                return;
            }
        }
        problem = "the script registers no review action";
    }

    function apply() {
        script.applyWorkspaceSetFromIpc();
    }

    Component.onCompleted: {
        const ws = KWinStubs.Workspace;
        const dp = fakeOutput.createObject(harness, { name: "DP-1", geometry: Qt.rect(0, 0, 1920, 1080) });
        const edp = fakeOutput.createObject(harness, {
            name: "eDP-1", geometry: Qt.rect(1920, 0, 1280, 800), devicePixelRatio: 1.5,
        });
        outputs = { "DP-1": dp, "eDP-1": edp };
        desks = [fakeDesktop.createObject(harness, { id: "desk-1", name: "Work" }),
                 fakeDesktop.createObject(harness, { id: "desk-2", name: "Chat" })];
        ws.screens = [dp, edp];
        ws.activeScreen = dp;
        ws.desktops = desks;
        ws.currentDesktop = desks[0];
        ws.outputAreas = { "DP-1": Qt.rect(0, 0, 1920, 1044), "eDP-1": Qt.rect(1920, 0, 1280, 764) };
        ws.desktopAreas = ({});
        ws.outputDesktops = ({});
        ws.activeWindow = null;
        ws.currentActivity = "act-1";
        ws.activities = ["act-1"];
        ws.transientTilingImpl = full ? (() => facade) : null;
        const app = (cls, n) => ({
            internalId: "{0b9d8c1e-5a2f-4c3b-9e7d-00000000000" + n + "}",
            resourceClass: cls,
            resourceName: cls,
            desktopFileName: cls,
            caption: "secret-notes-" + n + ".txt - " + cls,
        });
        const made = [];
        const classes = ["org.kde.kate", "org.kde.kate", "org.kde.konsole", "org.kde.kate", "org.kde.kate",
                         "org.kde.kate", "org.kde.kate"];
        for (let i = 0; i < classes.length; ++i) {
            made.push(fakeWindow.createObject(harness, app(classes[i], i + 1)));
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
