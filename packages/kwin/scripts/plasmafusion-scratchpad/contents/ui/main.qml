/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kwin
import "Scratchpad.js" as Scratchpad

// Plasma Fusion drop-down scratchpad and sticky-across-desktops floating toggle (stock KWin
// declarative script, opt-in via EnabledByDefault: false).
//
// - Scratchpad: assigns any eligible normal window to a single scratchpad slot, presenting it as a
//   keep-above, all-desktops overlay hidden from taskbar/switcher/pager and sized from the active
//   output's MaximizeArea. Toggling shows, focuses (if unfocused), or minimizes the scratchpad and
//   restores focus to the previous window. Unassigning or unloading restores the original flags,
//   live desktop(s) and geometry (if still valid and fitting) so no zombie hidden window remains.
// - Sticky floating toggle: pairs keepAbove + onAllDesktops on any other ordinary window, untiling
//   and unmaximizing it so dynamic tiling and dynamic workspaces leave it floating above all
//   desktops; toggling off clears both flags and places it on the current live desktop.
//
// KWin 6.8/6.9 lifecycle rules:
// - Never store raw VirtualDesktop or LogicalOutput handles across events; retain only UUID /
//   output-name strings and resolve freshly against Workspace.desktops / Workspace.screens.
// - Never read a window's .deleted directly; every liveness check goes through Scratchpad.alive().
// - Set going = true first in Component.onDestruction and never call KWin.readConfig after that.
Item {
    id: root

    // Set to true on line 1 of Component.onDestruction: KWin tears down the script's own QML
    // context (carrying KWin.readConfig) before child destruction finishes, so nothing may touch
    // KWin.readConfig or answer signals once teardown begins.
    property bool going: false
    // Re-entrancy guard while applying multi-property window updates so synchronous focus signals
    // do not trigger auto-hide mid-transition.
    property bool busy: false

    // Assigned scratchpad slot: internalId string + plain pre-scratchpad snapshot (no KWin object
    // handles retained across events).
    property string scratchpadId: ""
    property var scratchpadSaved: null
    // internalId of the window that held focus before showing/focusing the scratchpad.
    property string previousActiveId: ""
    // internalId -> { keepAbove, onAllDesktops, desktopIds } for active sticky floating windows.
    property var stickyStates: ({})
    // internalId -> { w, fn } for per-window closed signals so every connection is torn down.
    property var watchedClosed: ({})

    // Cached configuration, reloaded at startup, on Options.configChanged, and before shortcut
    // geometry computations (never while going === true).
    property int cfgWidthPercent: Scratchpad.DEFAULT_WIDTH_PERCENT
    property int cfgHeightPercent: Scratchpad.DEFAULT_HEIGHT_PERCENT
    property string cfgPosition: "top"
    property bool cfgAutoHideOnBlur: false

    function log(message) {
        console.info("plasmafusion-scratchpad: " + message);
    }

    // ---------------------------------------------------------------- configuration

    function readSetting(key, fallback) {
        if (going) {
            return fallback;
        }
        return KWin.readConfig(key, fallback);
    }

    function reloadConfig() {
        if (going) {
            return;
        }
        const cfg = Scratchpad.normalizeConfig({
            widthPercent: readSetting("WidthPercent", Scratchpad.DEFAULT_WIDTH_PERCENT),
            heightPercent: readSetting("HeightPercent", Scratchpad.DEFAULT_HEIGHT_PERCENT),
            position: readSetting("Position", "top"),
            autoHideOnBlur: readSetting("AutoHideOnBlur", false)
        });
        cfgWidthPercent = cfg.widthPercent;
        cfgHeightPercent = cfg.heightPercent;
        cfgPosition = cfg.position;
        cfgAutoHideOnBlur = cfg.autoHideOnBlur;
    }

    function currentConfig() {
        return {
            widthPercent: cfgWidthPercent,
            heightPercent: cfgHeightPercent,
            position: cfgPosition,
            autoHideOnBlur: cfgAutoHideOnBlur
        };
    }

    // ---------------------------------------------------------------- live KWin lookups

    function findWindowById(id) {
        if (!id) {
            return null;
        }
        const list = Workspace.windows || [];
        for (let i = 0; i < list.length; ++i) {
            const w = list[i];
            if (Scratchpad.alive(w) && String(w.internalId) === id) {
                return w;
            }
        }
        return null;
    }

    function liveActiveOutput() {
        const activeName = Workspace.activeScreen && Workspace.activeScreen.name !== undefined
            ? String(Workspace.activeScreen.name)
            : "";
        return Scratchpad.resolveLiveOutput(Workspace.screens, activeName, Workspace.activeScreen);
    }

    function liveOutputFor(w) {
        const outName = w && w.output && w.output.name !== undefined ? String(w.output.name) : "";
        return Scratchpad.resolveLiveOutput(Workspace.screens, outName, Workspace.activeScreen);
    }

    function liveDesktopForOutput(output) {
        let candidate = null;
        if (output && typeof Workspace.currentDesktopForScreen === "function") {
            try {
                candidate = Workspace.currentDesktopForScreen(output);
            } catch (_) {
                candidate = null;
            }
        }
        const candidateId = candidate && candidate.id !== undefined && candidate.id !== null
            ? String(candidate.id)
            : "";
        return Scratchpad.resolveLiveDesktop(Workspace.desktops, candidateId, Workspace.currentDesktop);
    }

    function maximizeAreaFor(output, desktop) {
        if (!output || !desktop) {
            return null;
        }
        try {
            return Workspace.clientArea(Workspace.MaximizeArea, output, desktop);
        } catch (_) {
            return null;
        }
    }

    // ---------------------------------------------------------------- window close tracking

    function watchClosed(w) {
        if (going || !Scratchpad.alive(w)) {
            return;
        }
        const id = String(w.internalId);
        if (watchedClosed[id]) {
            return;
        }
        if (!w.closed || typeof w.closed.connect !== "function") {
            return;
        }
        const fn = function () {
            root.handleWindowClosedById(id);
        };
        try {
            w.closed.connect(fn);
            watchedClosed[id] = { w: w, fn: fn };
        } catch (_) {}
    }

    function unwatchClosed(id) {
        if (!id || !watchedClosed[id]) {
            return;
        }
        const entry = watchedClosed[id];
        delete watchedClosed[id];
        if (entry && entry.w && entry.w.closed && typeof entry.w.closed.disconnect === "function") {
            try {
                entry.w.closed.disconnect(entry.fn);
            } catch (_) {}
        }
    }

    function handleWindowClosedById(id) {
        if (!id) {
            return;
        }
        unwatchClosed(id);
        if (id === scratchpadId) {
            scratchpadId = "";
            scratchpadSaved = null;
            previousActiveId = "";
        }
        if (id === previousActiveId) {
            previousActiveId = "";
        }
        if (stickyStates[id] !== undefined) {
            delete stickyStates[id];
        }
    }

    function handleWindowRemoved(w) {
        let id = "";
        try {
            if (w && w.internalId !== undefined && w.internalId !== null) {
                id = String(w.internalId);
            }
        } catch (_) {
            id = "";
        }
        if (id) {
            handleWindowClosedById(id);
        }
    }

    // ---------------------------------------------------------------- scratchpad actions

    function applyScratchpadPresentation(w, targetOutput) {
        if (!Scratchpad.alive(w) || !targetOutput) {
            return;
        }
        // Set exclusion flags before any untile, unmaximize, output move, or geometry write
        // so placement memory never records the scratchpad's overlay geometry.
        w.skipTaskbar = true;
        w.skipSwitcher = true;
        w.skipPager = true;
        w.keepAbove = true;
        w.onAllDesktops = true;
        if (w.tile !== null && w.tile !== undefined) {
            w.tile = null;
        }
        if (w.maximizeMode !== 0 && typeof w.setMaximize === "function") {
            w.setMaximize(false, false);
        }
        if (w.minimized) {
            w.minimized = false;
        }
        const currentOutName = w.output && w.output.name !== undefined ? String(w.output.name) : "";
        if (currentOutName !== String(targetOutput.name) || w.output !== targetOutput) {
            Workspace.sendClientToScreen(w, targetOutput);
        }
        const liveDesktop = liveDesktopForOutput(targetOutput);
        const area = maximizeAreaFor(targetOutput, liveDesktop);
        const rect = Scratchpad.computeScratchpadRect(area, currentConfig());
        if (rect && w.moveable && w.resizeable) {
            w.frameGeometry = Qt.rect(rect.x, rect.y, rect.width, rect.height);
        }
        Workspace.raiseWindow(w);
        Workspace.activeWindow = w;
    }

    function restoreScratchpadWindow(w, saved) {
        if (!Scratchpad.alive(w) || !saved) {
            return;
        }
        if (w.minimized) {
            w.minimized = false;
        }
        if (saved.frameGeometry && w.moveable && w.resizeable) {
            const outForRect = liveOutputFor(w);
            const deskForRect = liveDesktopForOutput(outForRect);
            const area = maximizeAreaFor(outForRect, deskForRect);
            if (Scratchpad.fitsInArea(saved.frameGeometry, area)) {
                w.frameGeometry = Qt.rect(
                    saved.frameGeometry.x,
                    saved.frameGeometry.y,
                    saved.frameGeometry.width,
                    saved.frameGeometry.height
                );
            }
        }
        // Restore geometry while exclusion flags still suppress placement-memory writes, then
        // restore desktop membership and clear skipTaskbar/skipSwitcher BEFORE clearing keepAbove
        // so plasmafusion-placement sees an eligible window on keepAboveChanged and re-tiles it
        // cleanly without overlapping peers.
        w.onAllDesktops = saved.onAllDesktops;
        if (!saved.onAllDesktops) {
            const out = liveOutputFor(w);
            const fallbackDesktop = liveDesktopForOutput(out);
            const liveDesktops = Scratchpad.resolveLiveDesktops(
                Workspace.desktops, saved.desktopIds, fallbackDesktop);
            if (liveDesktops.length > 0) {
                w.desktops = liveDesktops;
            }
        }
        w.skipTaskbar = saved.skipTaskbar;
        w.skipSwitcher = saved.skipSwitcher;
        w.skipPager = saved.skipPager;
        w.keepAbove = saved.keepAbove;
    }

    function toggleScratchpad() {
        if (going) {
            return;
        }
        reloadConfig();
        const sp = findWindowById(scratchpadId);
        if (!Scratchpad.alive(sp)) {
            if (scratchpadId) {
                handleWindowClosedById(scratchpadId);
            }
            return;
        }
        const targetOutput = liveActiveOutput();
        if (!targetOutput) {
            return;
        }
        const decision = Scratchpad.toggleScratchpadAction(
            sp, Workspace.activeWindow, String(targetOutput.name));
        if (decision.action === "noop") {
            return;
        }
        busy = true;
        try {
            if (decision.action === "show") {
                if (decision.rememberPreviousId) {
                    previousActiveId = decision.rememberPreviousId;
                }
                applyScratchpadPresentation(sp, targetOutput);
            } else if (decision.action === "focus") {
                if (decision.rememberPreviousId) {
                    previousActiveId = decision.rememberPreviousId;
                }
                Workspace.raiseWindow(sp);
                Workspace.activeWindow = sp;
            } else if (decision.action === "hide") {
                sp.minimized = true;
                const prev = findWindowById(previousActiveId);
                if (Scratchpad.alive(prev) && !prev.minimized && String(prev.internalId) !== scratchpadId) {
                    Workspace.activeWindow = prev;
                }
            }
        } finally {
            busy = false;
        }
    }

    function assignScratchpad() {
        if (going) {
            return;
        }
        reloadConfig();
        const active = Workspace.activeWindow;
        const decision = Scratchpad.assignScratchpadAction(active, scratchpadId);
        if (decision.action === "noop") {
            return;
        }
        busy = true;
        try {
            if (decision.action === "unassign") {
                const oldId = scratchpadId;
                const saved = scratchpadSaved;
                scratchpadId = "";
                scratchpadSaved = null;
                previousActiveId = "";
                if (stickyStates[oldId] === undefined) {
                    unwatchClosed(oldId);
                }
                restoreScratchpadWindow(active, saved);
                return;
            }
            const targetOutput = liveActiveOutput();
            if (!targetOutput) {
                return;
            }
            if (decision.action === "replace") {
                const oldId = decision.releaseId;
                const oldWin = findWindowById(oldId);
                const oldSaved = scratchpadSaved;
                scratchpadId = "";
                scratchpadSaved = null;
                previousActiveId = "";
                if (stickyStates[oldId] === undefined) {
                    unwatchClosed(oldId);
                }
                restoreScratchpadWindow(oldWin, oldSaved);
            }
            const snap = Scratchpad.captureWindowState(active);
            if (!snap) {
                return;
            }
            if (stickyStates[snap.id] !== undefined) {
                delete stickyStates[snap.id];
            }
            scratchpadId = snap.id;
            scratchpadSaved = snap;
            previousActiveId = "";
            watchClosed(active);
            applyScratchpadPresentation(active, targetOutput);
        } finally {
            busy = false;
        }
    }

    // ---------------------------------------------------------------- sticky floating toggle

    function toggleStickyFloating() {
        if (going) {
            return;
        }
        const active = Workspace.activeWindow;
        const decision = Scratchpad.stickyToggleAction(active, scratchpadId);
        if (decision.action === "noop") {
            return;
        }
        const id = String(active.internalId);
        if (decision.action === "on") {
            const snap = Scratchpad.captureStickyState(active);
            if (snap) {
                stickyStates[id] = snap;
            }
            watchClosed(active);
            if (active.tile !== null && active.tile !== undefined) {
                active.tile = null;
            }
            if (active.maximizeMode !== 0 && typeof active.setMaximize === "function") {
                active.setMaximize(false, false);
            }
            active.keepAbove = true;
            active.onAllDesktops = true;
            return;
        }
        if (decision.action === "off") {
            active.onAllDesktops = false;
            const liveDesktop = liveDesktopForOutput(liveOutputFor(active));
            if (liveDesktop) {
                active.desktops = [liveDesktop];
            }
            active.keepAbove = false;
            delete stickyStates[id];
            if (id !== scratchpadId) {
                unwatchClosed(id);
            }
        }
    }

    // ---------------------------------------------------------------- shortcuts

    // All shortcuts ship unbound (sequence: ""); the user or KCM/managedShortcuts assigns keys so
    // existing user bindings are never clobbered.
    ShortcutHandler {
        name: "Plasma Fusion: Toggle Scratchpad"
        text: i18nd("plasmafusion", "Toggle the drop-down scratchpad window")
        sequence: ""
        onActivated: root.toggleScratchpad()
    }

    ShortcutHandler {
        name: "Plasma Fusion: Assign Window to Scratchpad"
        text: i18nd("plasmafusion", "Assign or unassign the active window as the scratchpad")
        sequence: ""
        onActivated: root.assignScratchpad()
    }

    ShortcutHandler {
        name: "Plasma Fusion: Toggle Sticky Floating Window"
        text: i18nd("plasmafusion", "Toggle always-on-top sticky floating mode on the active window")
        sequence: ""
        onActivated: root.toggleStickyFloating()
    }

    // ---------------------------------------------------------------- KWin signals

    Connections {
        id: workspaceConnections
        target: Workspace
        enabled: !root.going

        function onWindowActivated(w) {
            if (root.going || root.busy || !root.cfgAutoHideOnBlur) {
                return;
            }
            const sp = root.findWindowById(root.scratchpadId);
            if (Scratchpad.shouldAutoHideOnBlur(root.cfgAutoHideOnBlur, sp, w)) {
                root.busy = true;
                try {
                    sp.minimized = true;
                } finally {
                    root.busy = false;
                }
            }
        }

        function onWindowRemoved(w) {
            if (root.going) {
                return;
            }
            root.handleWindowRemoved(w);
        }
    }

    Connections {
        id: optionsConnections
        target: Options
        enabled: !root.going

        function onConfigChanged() {
            if (root.going) {
                return;
            }
            root.reloadConfig();
        }
    }

    // ---------------------------------------------------------------- start and stop

    Component.onCompleted: {
        reloadConfig();
        log("started (position=" + cfgPosition + ", size=" + cfgWidthPercent + "x" + cfgHeightPercent + "%)");
    }

    Component.onDestruction: {
        going = true;
        try {
            workspaceConnections.enabled = false;
            workspaceConnections.target = null;
        } catch (_) {}
        try {
            optionsConnections.enabled = false;
            optionsConnections.target = null;
        } catch (_) {}
        for (const key in watchedClosed) {
            const entry = watchedClosed[key];
            if (entry && entry.w && entry.w.closed && typeof entry.w.closed.disconnect === "function") {
                try {
                    entry.w.closed.disconnect(entry.fn);
                } catch (_) {}
            }
        }
        watchedClosed = ({});
        const sp = findWindowById(scratchpadId);
        const saved = scratchpadSaved;
        scratchpadId = "";
        scratchpadSaved = null;
        previousActiveId = "";
        stickyStates = ({});
        try {
            restoreScratchpadWindow(sp, saved);
        } catch (_) {}
    }
}
