/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Offscreen QML harness for plasmafusion-scratchpad (test use only): loads the real
    packages/kwin/scripts/plasmafusion-scratchpad/contents/ui/main.qml against the stand-in
    org.kde.kwin module and drives every shortcut, multi-screen pull, live config reload,
    auto-hide on blur, stale VirtualDesktop recovery, sticky floating toggle, window-close cleanup,
    and KWin-accurate DeclarativeScript teardown.
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kwin as KWinStubs

Item {
    id: harness

    property string scenario: "main"
    property string scriptWanted: ""
    property var kwinScript: null
    property bool unloadWanted: false
    property bool unloaded: false
    property bool done: false
    property var problems: []
    property int checks: 0

    property var script: null
    property var zombieWin: null
    property var stickyWin: null
    property var liveDesktop1: null

    function fail(message) {
        problems = problems.concat([message]);
    }

    function expect(condition, message) {
        checks += 1;
        if (!condition) {
            fail(message);
        }
    }

    function rectEquals(r, x, y, w, h) {
        return !!r && r.x === x && r.y === y && r.width === w && r.height === h;
    }

    function shortcutNamed(targetScript, name) {
        if (!targetScript) {
            return null;
        }
        for (let i = 0; i < targetScript.data.length; ++i) {
            const child = targetScript.data[i];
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
        id: fakeWindow
        QtObject {
            property string internalId: ""
            property rect frameGeometry: Qt.rect(120, 140, 800, 500)
            property bool deleted: false
            property bool normalWindow: true
            property bool specialWindow: false
            property bool popupWindow: false
            property bool modal: false
            property bool moveable: true
            property bool resizeable: true
            property bool minimized: false
            property bool keepAbove: false
            property bool onAllDesktops: false
            property bool skipTaskbar: false
            property bool skipSwitcher: false
            property bool skipPager: false
            property var tile: null
            property int maximizeMode: 0
            property var desktops: []
            property var output: null
            property var transientFor: null
            property var mutationLog: []
            signal closed()

            onFrameGeometryChanged: {
                mutationLog = mutationLog.concat([{
                    kind: "geometry",
                    skipTaskbar: skipTaskbar,
                    skipSwitcher: skipSwitcher,
                    skipPager: skipPager
                }]);
            }
            onTileChanged: {
                mutationLog = mutationLog.concat([{
                    kind: "tile",
                    skipTaskbar: skipTaskbar,
                    skipSwitcher: skipSwitcher,
                    skipPager: skipPager
                }]);
            }

            function setMaximize(vertical, horizontal) {
                mutationLog = mutationLog.concat([{
                    kind: "maximize",
                    skipTaskbar: skipTaskbar,
                    skipSwitcher: skipSwitcher,
                    skipPager: skipPager
                }]);
                maximizeMode = (vertical ? 1 : 0) | (horizontal ? 2 : 0);
            }
        }
    }

    function mkDesktop(id, name) {
        return fakeDesktop.createObject(harness, { id: id, name: name });
    }

    function mkWin(props) {
        return fakeWindow.createObject(harness, props);
    }

    function setupWorkspace() {
        const d1 = mkDesktop("uuid-work", "Work");
        const d2 = mkDesktop("uuid-design", "Design");
        const d3 = mkDesktop("uuid-media", "Media");
        const out1 = { name: "eDP-1", geometry: Qt.rect(0, 0, 1440, 900) };
        const out2 = { name: "DP-1", geometry: Qt.rect(1440, 0, 1920, 1080) };

        KWinStubs.Workspace.desktops = [d1, d2, d3];
        KWinStubs.Workspace.currentDesktop = d1;
        KWinStubs.Workspace.screens = [out1, out2];
        KWinStubs.Workspace.activeScreen = out1;
        KWinStubs.Workspace.maximizeArea = Qt.rect(0, 34, 1440, 866);
        KWinStubs.Workspace.outputAreas = {
            "eDP-1": Qt.rect(0, 34, 1440, 866),
            "DP-1": Qt.rect(1440, 0, 1920, 1080)
        };
        KWinStubs.Workspace.outputDesktops = { "eDP-1": d1, "DP-1": d2 };
        KWinStubs.Workspace.sentTo = null;
        KWinStubs.Workspace.windows = [];
        KWinStubs.Workspace.activeWindow = null;

        return { d1: d1, d2: d2, d3: d3, out1: out1, out2: out2 };
    }

    function loadScriptDirect() {
        const url = "file://" + packagesRoot + "/scripts/plasmafusion-scratchpad/contents/ui/main.qml";
        const comp = Qt.createComponent(url);
        if (comp.status !== Component.Ready) {
            fail("script component failed to load: " + comp.errorString());
            return null;
        }
        return comp.createObject(harness);
    }

    function runMainScenario() {
        const env = setupWorkspace();
        KWin.resetConfig();

        script = loadScriptDirect();
        expect(script !== null, "main.qml loaded");
        if (!script) {
            done = true;
            return;
        }

        // 1. Verify all 3 ShortcutHandlers exist with empty default sequence.
        const toggleSc = shortcutNamed(script, "Plasma Fusion: Toggle Scratchpad");
        const assignSc = shortcutNamed(script, "Plasma Fusion: Assign Window to Scratchpad");
        const stickySc = shortcutNamed(script, "Plasma Fusion: Toggle Sticky Floating Window");
        expect(toggleSc !== null && toggleSc.sequence === "", "Toggle Scratchpad shortcut unbound");
        expect(assignSc !== null && assignSc.sequence === "", "Assign Window to Scratchpad shortcut unbound");
        expect(stickySc !== null && stickySc.sequence === "", "Toggle Sticky Floating Window shortcut unbound");

        const term = mkWin({
            internalId: "win-term",
            frameGeometry: Qt.rect(120, 140, 800, 500),
            tile: { transient: true },
            maximizeMode: 3,
            desktops: [env.d1],
            output: env.out1
        });
        const browser = mkWin({
            internalId: "win-browser",
            frameGeometry: Qt.rect(80, 90, 1100, 700),
            desktops: [env.d1],
            output: env.out1
        });
        const notes = mkWin({
            internalId: "win-notes",
            frameGeometry: Qt.rect(100, 100, 600, 420),
            desktops: [env.d2],
            output: env.out1
        });
        const editor = mkWin({
            internalId: "win-editor",
            frameGeometry: Qt.rect(200, 120, 900, 600),
            tile: { transient: true },
            maximizeMode: 3,
            desktops: [env.d1],
            output: env.out1
        });
        const modal = mkWin({
            internalId: "win-modal",
            modal: true,
            desktops: [env.d1],
            output: env.out1
        });
        const special = mkWin({
            internalId: "win-panel",
            specialWindow: true,
            desktops: [env.d1],
            output: env.out1
        });
        const fixedWin = mkWin({
            internalId: "win-fixed",
            resizeable: false,
            desktops: [env.d1],
            output: env.out1
        });

        KWinStubs.Workspace.windows = [term, browser, notes, editor, modal, special, fixedWin];
        KWinStubs.Workspace.activeWindow = browser;

        // 2. Toggle with no assigned scratchpad is a clean no-op.
        toggleSc.activated();
        expect(script.scratchpadId === "", "toggle with empty slot stays empty");
        expect(KWinStubs.Workspace.activeWindow === browser, "toggle with empty slot leaves focus alone");

        // 3. Ineligible windows are rejected by Assign.
        for (const bad of [modal, special, fixedWin]) {
            KWinStubs.Workspace.activeWindow = bad;
            assignSc.activated();
            expect(script.scratchpadId === "", "ineligible window rejected: " + bad.internalId);
        }

        // 4. Assign eligible tiled + maximized window as scratchpad.
        term.mutationLog = [];
        KWinStubs.Workspace.activeWindow = term;
        assignSc.activated();
        expect(script.scratchpadId === "win-term", "term assigned as scratchpad");
        expect(term.mutationLog.length >= 3
            && term.mutationLog.every(e => e.skipTaskbar && e.skipSwitcher && e.skipPager),
            "exclusion flags set before untile/unmaximize/geometry writes: " + JSON.stringify(term.mutationLog));
        expect(term.tile === null, "assigned scratchpad untiled");
        expect(term.maximizeMode === 0, "assigned scratchpad unmaximized");
        expect(term.minimized === false, "assigned scratchpad visible");
        expect(term.keepAbove === true, "assigned scratchpad keepAbove");
        expect(term.onAllDesktops === true, "assigned scratchpad onAllDesktops");
        expect(term.skipTaskbar === true && term.skipSwitcher === true && term.skipPager === true,
            "assigned scratchpad hidden from taskbar/switcher/pager");
        expect(rectEquals(term.frameGeometry, 202, 46, 1037, 537),
            "default drop-down rect 202,46 1037x537, got " + JSON.stringify(term.frameGeometry));
        expect(KWinStubs.Workspace.activeWindow === term, "assigned scratchpad activated");

        // 5. Visible on current screen but unfocused -> focus without hiding, remember browser.
        KWinStubs.Workspace.activeWindow = browser;
        KWinStubs.Workspace.windowActivated(browser);
        expect(term.minimized === false, "AutoHideOnBlur false leaves scratchpad visible");
        toggleSc.activated();
        expect(term.minimized === false, "toggle on unfocused visible scratchpad does not hide");
        expect(KWinStubs.Workspace.activeWindow === term, "toggle focuses visible unfocused scratchpad");
        expect(script.previousActiveId === "win-browser", "previous active window remembered");

        // 6. Visible and active on current screen -> hide and restore focus to browser.
        toggleSc.activated();
        expect(term.minimized === true, "toggle hides active scratchpad");
        expect(KWinStubs.Workspace.activeWindow === browser, "hiding restores focus to browser");

        // 7. Hidden -> toggle shows again and remembers browser.
        toggleSc.activated();
        expect(term.minimized === false, "toggle shows hidden scratchpad");
        expect(KWinStubs.Workspace.activeWindow === term, "shown scratchpad gains focus");

        // 8. Multi-monitor pull + live config reload (Options.configChanged).
        KWin.setConfig("Position", "center");
        KWin.setConfig("WidthPercent", 50);
        KWin.setConfig("HeightPercent", 50);
        KWinStubs.Options.configChanged();
        KWinStubs.Workspace.activeScreen = env.out2;
        KWinStubs.Workspace.sentTo = null;
        toggleSc.activated();
        expect(KWinStubs.Workspace.sentTo === env.out2 && term.output === env.out2,
            "scratchpad pulled to active secondary output");
        expect(rectEquals(term.frameGeometry, 1920, 270, 960, 540),
            "centered rect on DP-1 1920,270 960x540, got " + JSON.stringify(term.frameGeometry));
        expect(term.minimized === false && KWinStubs.Workspace.activeWindow === term,
            "pulled scratchpad stays visible and active");

        // Pull back to primary screen with default config.
        KWin.resetConfig();
        KWinStubs.Options.configChanged();
        KWinStubs.Workspace.activeScreen = env.out1;
        toggleSc.activated();
        expect(term.output === env.out1, "scratchpad returned to eDP-1");
        expect(rectEquals(term.frameGeometry, 202, 46, 1037, 537),
            "default rect restored on eDP-1");

        // 9. AutoHideOnBlur live reload & blur handling.
        KWin.setConfig("AutoHideOnBlur", true);
        KWinStubs.Options.configChanged();
        KWinStubs.Workspace.windowActivated(null);
        expect(term.minimized === false, "AutoHideOnBlur ignores null activation");
        const spDialog = mkWin({
            internalId: "win-sp-dialog",
            modal: true,
            transientFor: term,
            desktops: [env.d1],
            output: env.out1
        });
        const spNestedDialog = mkWin({
            internalId: "win-sp-nested",
            modal: true,
            transientFor: spDialog,
            desktops: [env.d1],
            output: env.out1
        });
        KWinStubs.Workspace.activeWindow = spDialog;
        KWinStubs.Workspace.windowActivated(spDialog);
        expect(term.minimized === false, "AutoHideOnBlur keeps scratchpad visible when its own dialog activates");
        KWinStubs.Workspace.activeWindow = spNestedDialog;
        KWinStubs.Workspace.windowActivated(spNestedDialog);
        expect(term.minimized === false, "AutoHideOnBlur keeps scratchpad visible when a nested dialog activates");
        KWinStubs.Workspace.activeWindow = browser;
        KWinStubs.Workspace.windowActivated(browser);
        expect(term.minimized === true, "AutoHideOnBlur minimizes scratchpad on focus loss");
        expect(KWinStubs.Workspace.activeWindow === browser, "focus remains on newly activated window");

        KWin.setConfig("AutoHideOnBlur", false);
        KWinStubs.Options.configChanged();

        // 9b. Hiding when remembered previous window is minimized does not focus that minimized window.
        toggleSc.activated();
        expect(term.minimized === false && KWinStubs.Workspace.activeWindow === term,
            "term shown again before minimized-previous test");
        browser.minimized = true;
        toggleSc.activated();
        expect(term.minimized === true, "term hidden when active");
        expect(KWinStubs.Workspace.activeWindow !== browser,
            "hiding does not restore focus to a minimized previous window");
        browser.minimized = false;

        // 10. Sticky toggle ignores the currently assigned scratchpad.
        KWinStubs.Workspace.activeWindow = term;
        stickySc.activated();
        expect(script.scratchpadId === "win-term" && term.skipTaskbar === true,
            "sticky toggle ignores assigned scratchpad");

        // 11. Replace existing (minimized) scratchpad with notes -> old term cleanly restored.
        KWinStubs.Workspace.activeWindow = notes;
        assignSc.activated();
        expect(script.scratchpadId === "win-notes", "notes replaced term as scratchpad");
        expect(term.keepAbove === false && term.onAllDesktops === false
            && term.skipTaskbar === false && term.skipSwitcher === false && term.skipPager === false,
            "replaced scratchpad flags restored");
        expect(term.minimized === false, "replaced minimized scratchpad unminimized");
        expect(term.desktops.length === 1 && term.desktops[0] === env.d1,
            "replaced scratchpad returned to live desktop d1");
        expect(rectEquals(term.frameGeometry, 120, 140, 800, 500),
            "replaced scratchpad frameGeometry restored");
        expect(notes.keepAbove === true && notes.onAllDesktops === true && notes.skipTaskbar === true,
            "new scratchpad notes got overlay flags");

        // 12. Stale VirtualDesktop protection on unassign: destroy d2 before unassigning notes.
        // BE-8: Verify skipTaskbar, skipSwitcher, onAllDesktops and live desktops are restored BEFORE
        // keepAbove clears so plasmafusion-placement sees an eligible window on keepAboveChanged.
        let unassignStateAtKeepAboveClear = null;
        const onNotesKeepAbove = function () {
            if (!notes.keepAbove && unassignStateAtKeepAboveClear === null) {
                unassignStateAtKeepAboveClear = {
                    skipTaskbar: notes.skipTaskbar,
                    skipSwitcher: notes.skipSwitcher,
                    onAllDesktops: notes.onAllDesktops,
                    desktopCount: notes.desktops ? notes.desktops.length : 0
                };
            }
        };
        notes.keepAboveChanged.connect(onNotesKeepAbove);
        env.d2._destroyed = true;
        KWinStubs.Workspace.desktops = [env.d1, env.d3];
        KWinStubs.Workspace.currentDesktop = env.d1;
        KWinStubs.Workspace.outputDesktops = { "eDP-1": env.d1, "DP-1": env.d3 };
        KWinStubs.Workspace.activeWindow = notes;
        assignSc.activated();
        notes.keepAboveChanged.disconnect(onNotesKeepAbove);
        expect(unassignStateAtKeepAboveClear !== null
            && unassignStateAtKeepAboveClear.skipTaskbar === false
            && unassignStateAtKeepAboveClear.skipSwitcher === false
            && unassignStateAtKeepAboveClear.onAllDesktops === false
            && unassignStateAtKeepAboveClear.desktopCount === 1,
            "BE-8: unassign clears skipTaskbar/skipSwitcher/onAllDesktops and restores desktop BEFORE clearing keepAbove, got "
            + JSON.stringify(unassignStateAtKeepAboveClear));
        expect(script.scratchpadId === "", "notes unassigned cleanly");
        expect(notes.keepAbove === false && notes.onAllDesktops === false
            && notes.skipTaskbar === false && notes.skipSwitcher === false && notes.skipPager === false,
            "unassigned notes flags restored");
        expect(notes.desktops.length === 1 && notes.desktops[0] === env.d1 && !notes.desktops[0]._destroyed,
            "destroyed saved desktop UUID fell back to live currentDesktop");
        expect(rectEquals(notes.frameGeometry, 100, 100, 600, 420),
            "unassigned notes frameGeometry restored");

        // 13. Saved geometry that no longer fits current output is NOT forced off-screen.
        const bigWin = mkWin({
            internalId: "win-big",
            frameGeometry: Qt.rect(1600, 200, 1200, 800),
            desktops: [env.d3],
            output: env.out2
        });
        KWinStubs.Workspace.windows = KWinStubs.Workspace.windows.concat([bigWin]);
        KWinStubs.Workspace.activeScreen = env.out2;
        KWinStubs.Workspace.activeWindow = bigWin;
        assignSc.activated();
        KWinStubs.Workspace.activeScreen = env.out1;
        toggleSc.activated();
        expect(bigWin.output === env.out1 && rectEquals(bigWin.frameGeometry, 202, 46, 1037, 537),
            "bigWin moved to eDP-1 as scratchpad");
        KWinStubs.Workspace.activeWindow = bigWin;
        assignSc.activated();
        expect(script.scratchpadId === "", "bigWin unassigned");
        expect(rectEquals(bigWin.frameGeometry, 202, 46, 1037, 537),
            "out-of-area saved geometry skipped on unassign so window stays on-screen");

        // 14. Sticky-across-desktops floating toggle ON -> OFF (untiles, unmaximizes, restores live desktop).
        KWinStubs.Workspace.activeWindow = editor;
        stickySc.activated();
        expect(editor.tile === null && editor.maximizeMode === 0,
            "sticky toggle ON untiles and unmaximizes");
        expect(editor.keepAbove === true && editor.onAllDesktops === true,
            "sticky toggle ON sets keepAbove and onAllDesktops");
        expect(script.stickyStates["win-editor"] !== undefined, "sticky state recorded");

        // Switch current desktop to d3 and toggle sticky OFF.
        KWinStubs.Workspace.currentDesktop = env.d3;
        KWinStubs.Workspace.outputDesktops = { "eDP-1": env.d3, "DP-1": env.d3 };
        stickySc.activated();
        expect(editor.keepAbove === false && editor.onAllDesktops === false,
            "sticky toggle OFF clears keepAbove and onAllDesktops");
        expect(editor.desktops.length === 1 && editor.desktops[0] === env.d3,
            "sticky toggle OFF moves window onto live current desktop");
        expect(script.stickyStates["win-editor"] === undefined, "sticky state removed on toggle OFF");

        // Ineligible windows ignored by sticky toggle.
        KWinStubs.Workspace.activeWindow = modal;
        stickySc.activated();
        expect(modal.keepAbove === false && modal.onAllDesktops === false,
            "sticky toggle ignores modal window");

        // 15. Window close cleanup via both w.closed signal and Workspace.windowRemoved.
        KWinStubs.Workspace.activeWindow = editor;
        stickySc.activated();
        expect(script.stickyStates["win-editor"] !== undefined, "editor re-pinned sticky");
        editor.deleted = true;
        editor.closed();
        expect(script.stickyStates["win-editor"] === undefined, "w.closed removes sticky state");
        expect(script.watchedClosed["win-editor"] === undefined, "w.closed disconnects tracker");

        KWinStubs.Workspace.activeWindow = term;
        assignSc.activated();
        expect(script.scratchpadId === "win-term", "term re-assigned for close test");
        term.deleted = true;
        KWinStubs.Workspace.windows = [browser, notes, modal, special, fixedWin, bigWin];
        KWinStubs.Workspace.windowRemoved(term);
        expect(script.scratchpadId === "" && script.scratchpadSaved === null,
            "Workspace.windowRemoved clears closed scratchpad slot");
        expect(script.watchedClosed["win-term"] === undefined,
            "Workspace.windowRemoved disconnects closed tracker");
        toggleSc.activated();
        expect(script.scratchpadId === "", "toggle after scratchpad close is a safe no-op");

        script.destroy();
        done = true;
    }

    function runUnloadScenario() {
        const env = setupWorkspace();
        liveDesktop1 = env.d1;
        zombieWin = mkWin({
            internalId: "win-zombie",
            frameGeometry: Qt.rect(140, 160, 760, 480),
            desktops: [env.d1],
            output: env.out1
        });
        stickyWin = mkWin({
            internalId: "win-sticky",
            frameGeometry: Qt.rect(300, 180, 640, 420),
            desktops: [env.d1],
            output: env.out1
        });
        KWinStubs.Workspace.windows = [zombieWin, stickyWin];
        KWinStubs.Workspace.activeWindow = zombieWin;

        scriptWanted = "file://" + packagesRoot + "/scripts/plasmafusion-scratchpad/contents/ui/main.qml";
    }

    onKwinScriptChanged: {
        if (scenario !== "unload" || !kwinScript) {
            return;
        }
        const assignSc = shortcutNamed(kwinScript, "Plasma Fusion: Assign Window to Scratchpad");
        const toggleSc = shortcutNamed(kwinScript, "Plasma Fusion: Toggle Scratchpad");
        const stickySc = shortcutNamed(kwinScript, "Plasma Fusion: Toggle Sticky Floating Window");
        expect(assignSc !== null && toggleSc !== null && stickySc !== null, "unload: shortcuts found");

        // Assign and hide zombieWin (skipTaskbar + minimized!), and pin stickyWin.
        KWinStubs.Workspace.activeWindow = zombieWin;
        assignSc.activated();
        toggleSc.activated();
        expect(zombieWin.minimized === true && zombieWin.skipTaskbar === true,
            "unload: scratchpad hidden and skipTaskbar before unload");

        KWinStubs.Workspace.activeWindow = stickyWin;
        stickySc.activated();
        expect(stickyWin.keepAbove === true && stickyWin.onAllDesktops === true,
            "unload: stickyWin active before unload");

        // Synchronous signal storm during Component.onDestruction: when teardown unminimizes
        // zombieWin, immediately fire Options.configChanged() and Workspace.windowActivated().
        // going === true and disconnected handlers must prevent any KWin.readConfig or re-hide.
        let stormFired = false;
        zombieWin.minimizedChanged.connect(function () {
            if (!stormFired && !zombieWin.minimized) {
                stormFired = true;
                KWinStubs.Options.configChanged();
                KWinStubs.Workspace.windowActivated(stickyWin);
            }
        });

        // Ask driver to tear down KWinScript context and object just like KWin DeclarativeScript.
        unloadWanted = true;
    }

    onUnloadedChanged: {
        if (scenario !== "unload" || !unloaded) {
            return;
        }
        // Verify zombieWin was cleanly restored (not stranded minimized + skipTaskbar!).
        expect(zombieWin.minimized === false, "unload: hidden scratchpad unminimized");
        expect(zombieWin.skipTaskbar === false && zombieWin.skipSwitcher === false
            && zombieWin.skipPager === false, "unload: scratchpad skip flags cleared");
        expect(zombieWin.keepAbove === false && zombieWin.onAllDesktops === false,
            "unload: scratchpad keepAbove/onAllDesktops restored");
        expect(zombieWin.desktops.length === 1 && zombieWin.desktops[0] === liveDesktop1,
            "unload: scratchpad desktop restored to live desktop");
        expect(rectEquals(zombieWin.frameGeometry, 140, 160, 760, 480),
            "unload: scratchpad frameGeometry restored");

        // Fire signals after unload: no handler from the destroyed script may still be connected.
        KWinStubs.Options.configChanged();
        KWinStubs.Workspace.windowActivated(stickyWin);
        zombieWin.closed();
        stickyWin.closed();
        KWinStubs.Workspace.windowRemoved(zombieWin);
        KWinStubs.Workspace.windowRemoved(stickyWin);

        done = true;
    }

    Component.onCompleted: {
        try {
            if (scenario === "unload") {
                runUnloadScenario();
            } else {
                runMainScenario();
            }
        } catch (e) {
            fail("harness threw: " + e);
            done = true;
        }
    }
}
