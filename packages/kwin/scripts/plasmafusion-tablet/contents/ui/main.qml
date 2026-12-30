/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtCore
import org.kde.kwin
import "Panels.js" as Panels
import "Requests.js" as Requests
import "Rules.js" as Rules
import "Snap.js" as Snap
import "TopBar.js" as TopBar

// Plasma Fusion tablet mode (TABLET.md 3 and 4.2): the single owner of window policy and panel
// geometry while the device is folded.
//
// - Posture comes from KWin's own TabletModeManager (FusionTablet: one D-Bus read, then its
//   signals). Nothing happens until KWin has answered, so a stale start value never moves windows.
// - At once on every change: the panel script in plasmashell (top bar round(44 x text scale),
//   dock 80 and its tablet hiding; the laptop values are kept in plasmashell's own config).
// - After 300 ms of a stable posture: window policy. Apps open maximized and without title bars
//   (placement "Maximizing", borderless maximized windows), eligible open windows are maximized,
//   tiled windows lose their title bar. Only while a built-in screen is the only screen, and only
//   with WindowMode = fullscreen.
// - Leaving: windows this script maximized are restored (KWin gives back their laptop geometry);
//   windows first opened in tablet mode get 70 % of the work area, centred; the options come back.
//   A window the user un-maximizes in tablet mode (the window card's Full screen switch) keeps its
//   size but not its title bar: in tablet posture the appname pill is the window's title bar and
//   menu (owner decision 2026-10-13), and leave() gives the title bar back with the rest.
// - A KWin reconfigure reloads the options from kwinrc; they are set again at once (synchronously,
//   so KWin does not give every maximized window its frame back).
// - Disabling the script (the kill switch) leaves tablet mode for the windows first.
//
// Settings: kwinrc [Script-plasmafusion-tablet] (contents/config/main.xml). Other parts write
// them (plasma-fusion-config-write, the settings module) and then invoke the shortcut "Plasma
// Fusion: Tablet Window Mode", which re-reads them. No timers run while idle.
//
// The top bar for the island (board Island.dc.html, TopBar.js): a top bar that hides is hidden by
// KWin, and only KWin's scripts see it; its state goes to the live chips of its screen.
//
// Split view (TABLET2 M1, SplitDivider.qml): while the policy is applied and the active window is
// quick-tiled left or right with another window on the other side, a handle on the split resizes
// both (snaps to 1/3, 1/2, 2/3; portrait 1/2; into the outer 12 % it ends the split).
Item {
    id: root

    FusionTablet {
        id: tabletState
    }

    // Two apps side by side: the handle on the split (TABLET2 M1).
    SplitDivider {
        script: root
    }

    // ---------------------------------------------------------------- settings

    function setting(key, fallback) {
        const value = KWin.readConfig(key, fallback);
        if (typeof fallback === "boolean") {
            return value === true || value === "true";
        }
        return value === undefined || value === null || String(value) === "" ? fallback : String(value);
    }
    function windowMode() {
        return setting("WindowMode", "fullscreen") === "windowed" ? "windowed" : "fullscreen";
    }
    function dockHiding() {
        // Tent posture (TABLET2 N2/N9, the dock writes TentPosture): the bottom edge rests on the
        // table, so the bottom swipe cannot bring the dock; it stays visible.
        if (setting("TentPosture", false)) {
            return "none";
        }
        return setting("DockHiding", "dodgewindows") === "none" ? "none" : "dodgewindows";
    }

    // ---------------------------------------------------------------- posture

    // Tablet posture as KWin reports it; false until KWin has answered.
    readonly property bool known: tabletState.fromKWin
    readonly property bool tablet: known && tabletState.tablet

    // Deferred: when KWin's first answer arrives, `known` and `tablet` change in the same turn;
    // Qt.callLater runs once, after both are settled (a direct handler saw a stale `tablet` first).
    onTabletChanged: Qt.callLater(postureChanged)
    onKnownChanged: Qt.callLater(postureChanged)

    function postureChanged() {
        if (!known) {
            return;
        }
        log("posture " + (tablet ? "tablet" : "laptop"));
        applyPanels();
        debounce.retried = false;
        debounce.restart();
    }

    Timer {
        id: debounce
        property bool retried: false
        interval: 300
        onTriggered: root.sync()
    }

    function log(message) {
        console.info("plasmafusion-tablet: " + message);
    }
    // For what happens on every key press (Plasma's pop-up): off unless the qml debug category is
    // on (QT_LOGGING_RULES), as in the session tests.
    function debug(message) {
        console.debug("plasmafusion-tablet: " + message);
    }

    // ---------------------------------------------------------------- window policy

    readonly property int placementMaximizing: 9 // KWin::PlacementPolicy::Maximizing

    // State while window policy is applied.
    property bool applied: false
    property bool busy: false
    property int laptopPlacement: -1
    property bool laptopBorderless: false
    property bool laptopMoveEnabled: true
    property bool moveChanged: false
    property var maximizedByUs: ({}) // internalId -> true: maximized by enter()
    property var openedInTablet: ({}) // internalId -> true: opened (maximized) while applied
    property var borderlessTiles: ({}) // internalId -> true: title bar removed from a tiled window
    property var borderlessFloating: ({}) // internalId -> true: floating window without a title bar
    property var laptopNoBorder: ({}) // internalId -> true: no title bar before the policy took over
    property var appearedInTablet: ({}) // internalId -> true: appeared while the policy was applied
    property var tileHandlers: ({}) // internalId -> [window, onTile, onMaximize, onDecoration]
    property var fullScreenHandlers: ({}) // internalId -> [window, onFullScreen]

    function key(w) {
        return String(w.internalId);
    }

    function internalOutput(output) {
        if (!output) {
            return false;
        }
        const name = String(output.name);
        const prefixes = setting("InternalOutputs", "eDP,LVDS,DSI").split(",");
        for (let i = 0; i < prefixes.length; ++i) {
            const p = prefixes[i].trim();
            if (p !== "" && name.startsWith(p)) {
                return true;
            }
        }
        return false;
    }

    // Window policy only while a built-in screen is the only screen (TABLET 3.5): with an external
    // monitor, tablet mode changes only the shell's sizes and touch behaviour.
    function policyAllowed() {
        const screens = Workspace.screens;
        return windowMode() === "fullscreen" && screens.length === 1 && internalOutput(screens[0]);
    }

    // Any maximizable non-fullscreen window whose title bar KWin's global
    // borderlessMaximizedWindows option can hide (normal windows, resizable dialogs, transients,
    // modals, skip-taskbar windows, minimized windows). Kept separate from eligible(w), which
    // governs the tablet geometry policy (auto-maximizing and tiling).
    function trackableBorder(w) {
        return Snap.alive(w) && w.maximizable && !w.fullScreen;
    }

    function eligible(w) {
        return Snap.alive(w) && w.normalWindow && w.maximizable && !w.fullScreen && !w.minimized
            && !w.skipTaskbar && !w.transient && !w.modal && internalOutput(w.output);
    }

    // Whether the window may grow to the work area (placement "Maximizing" asks the same).
    function fitsMaximized(w) {
        const area = Workspace.clientArea(Workspace.MaximizeArea, w);
        return w.maxSize.width >= area.width && w.maxSize.height >= area.height;
    }

    // Placement "Maximizing" skips a window that comes with its own position (an X11 app with
    // position hints, e.g. Chrome restoring its last window: the owner's screencast of 2026-10-02
    // showed it opening at 743x606 in tablet posture). Such a window is maximized here like the
    // windows open when tablet posture starts, and gets its own geometry back in laptop posture.
    // Checked 200 ms after it appears: a Wayland window that placement maximized reports it once
    // the app has confirmed the new size.
    property var openedWindows: []
    Timer {
        id: openedCheck
        interval: 200
        onTriggered: {
            const list = root.openedWindows;
            root.openedWindows = [];
            for (let i = 0; i < list.length; ++i) {
                const w = list[i];
                if (root.applied && root.eligible(w) && w.maximizeMode !== 3 && !w.tile && root.fitsMaximized(w)) {
                    root.maximizedByUs[root.key(w)] = true;
                    w.setMaximize(true, true);
                    root.log("maximized on open: " + w.resourceClass);
                }
            }
        }
    }

    // Plasma can shrink the top bar before KWin releases the space it used to reserve.
    function topBarSpacePending(): bool {
        return barWindows.some(w => {
            if (!Snap.alive(w) || w.hidden || !TopBar.isTopBar(w, outputRect(w))) {
                return false;
            }
            const area = Workspace.clientArea(Workspace.MaximizeArea, w);
            return area.y > w.y + w.height + 1;
        });
    }

    function sync() {
        const want = tablet && policyAllowed();
        if (want && !applied) {
            enter();
        } else if (!want && applied) {
            // Only new windows need a laptop rectangle. Retry once, since another panel
            // may legitimately keep the extra space reserved.
            if (!tablet && !debounce.retried && Object.keys(openedInTablet).length > 0
                    && topBarSpacePending()) {
                debounce.retried = true;
                debounce.restart();
                return;
            }
            leave();
        }
    }

    function enter() {
        busy = true;
        laptopPlacement = Options.placement;
        laptopBorderless = Options.borderlessMaximizedWindows;
        const ws = Workspace.stackingOrder;
        // Snapshot every window's no-title-bar state before the policy touches anything: a bar the
        // user removed themselves (a no-titlebar rule) stays theirs, and leave() must not claim it
        // back. Enabling the option below already makes the windows that are maximized now
        // borderless, so the snapshot cannot wait until the loop below.
        for (let i = 0; i < ws.length; ++i) {
            const w = ws[i];
            if (trackableBorder(w)) {
                // A maximized window's missing title bar is the laptop setting's doing while that
                // setting is on (an un-maximize brings the bar back), not a state the user keeps.
                laptopNoBorder[key(w)] = w.noBorder && !(w.maximizeMode === 3 && laptopBorderless);
            } else if (Snap.alive(w) && w.maximizable && w.fullScreen) {
                // On Wayland, KWin leaves noBorder false for SSD windows even while fullscreen; on
                // X11 noBorder reports true while fullscreen, so wait for fullscreen exit to
                // snapshot border ownership and attach follow handlers.
                if (!w.noBorder) {
                    laptopNoBorder[key(w)] = false;
                }
                followFullScreen(w);
            }
        }
        Options.placement = placementMaximizing;
        Options.borderlessMaximizedWindows = true;
        moveChanged = setting("DisableWindowMove", false);
        if (moveChanged) {
            laptopMoveEnabled = Options.interactiveWindowMoveEnabled;
            Options.interactiveWindowMoveEnabled = false;
        }
        applied = true;
        let maximized = 0, tiles = 0;
        for (let i = 0; i < ws.length; ++i) {
            const w = ws[i];
            if (!eligible(w)) {
                continue;
            }
            follow(w);
            if (w.tile) {
                if (!w.noBorder) {
                    w.noBorder = true;
                    borderlessTiles[key(w)] = true;
                    tiles++;
                }
            } else if (w.maximizeMode !== 3) {
                maximizedByUs[key(w)] = true;
                w.setMaximize(true, true);
                maximized++;
            }
        }
        busy = false;
        log("enter: placement " + laptopPlacement + " -> " + Options.placement + ", borderless " + laptopBorderless
            + " -> true, maximized " + maximized + ", tiles without title bar " + tiles);
    }

    // 70 % of the work area, centred on the window's parent when it has one (dialogs), else on
    // the output: for windows that never had a laptop geometry.
    function restoreRect(w) {
        const area = Workspace.clientArea(Workspace.MaximizeArea, w);
        const width = Math.round(area.width * 0.7), height = Math.round(area.height * 0.7);
        let cx = area.x + area.width / 2, cy = area.y + area.height / 2;
        const parent = w.transient ? w.transientFor : null;
        if (Snap.alive(parent)) {
            const g = parent.frameGeometry;
            cx = g.x + g.width / 2;
            cy = g.y + g.height / 2;
        }
        const x = Math.round(Math.max(area.x, Math.min(cx - width / 2, area.x + area.width - width)));
        const y = Math.round(Math.max(area.y, Math.min(cy - height / 2, area.y + area.height - height)));
        return Qt.rect(x, y, width, height);
    }

    function leave() {
        busy = true;
        const ws = Workspace.stackingOrder;
        let restored = 0, placed = 0, tiles = 0, floats = 0, kept = 0;
        const unmaximizedNow = {};
        // Un-maximize first, while borderless is still on: KWin gives the title bar back on
        // un-maximize only while the option is set.
        for (let i = 0; i < ws.length; ++i) {
            const w = ws[i];
            if (!Snap.alive(w)) {
                continue;
            }
            const k = key(w);
            let usersNoBar = false;
            if (w.maximizeMode === 3 && maximizedByUs[k]) {
                w.setMaximize(false, false);
                restored++;
                unmaximizedNow[k] = true;
                usersNoBar = laptopNoBorder[k] === true;
            } else if (w.maximizeMode === 3 && openedInTablet[k]) {
                w.setMaximize(false, false, restoreRect(w));
                placed++;
                unmaximizedNow[k] = true;
                usersNoBar = rulesKeepNoTitleBar(w);
            }
            // That un-maximize gives every window its title bar (KWin 6.7.5 and 6.8.0
            // XdgToplevelWindow::maximize: setNoBorder(false) under the option), also one whose
            // missing bar is the user's: borderless before tablet posture (the snapshot of
            // enter()), or kept so by their rules when it opened in tablet posture ("apply
            // initially" acts only as it appears; a forced rule keeps it borderless anyway).
            if (usersNoBar && !w.noBorder) {
                w.noBorder = true;
                kept++;
            }
            if (borderlessTiles[k] && w.noBorder) {
                w.noBorder = false;
                tiles++;
            }
            if (borderlessFloating[k] && w.noBorder && w.maximizeMode !== 3) {
                w.noBorder = false;
                floats++;
            }
        }
        unfollowAll();
        Options.placement = laptopPlacement;
        Options.borderlessMaximizedWindows = laptopBorderless;
        if (moveChanged) {
            Options.interactiveWindowMoveEnabled = laptopMoveEnabled;
            moveChanged = false;
        }
        // Windows still maximized whose title bar the policy hid (laptopNoBorder === false) get
        // their title bar back, as Workspace::slotReconfigure does when the option goes off. Never
        // force noBorder = false onto windows that were already borderless / CSD (Chrome, Electron,
        // Firefox, GTK 4) or user-borderless before tablet mode, nor onto windows un-maximized
        // above (maximizeMode is the mode the client has taken, so they read 3 until it answers).
        if (!laptopBorderless) {
            for (let i = 0; i < ws.length; ++i) {
                const w = ws[i];
                if (!Snap.alive(w)) {
                    continue;
                }
                const k = key(w);
                if (w.maximizeMode === 3 && w.noBorder && !w.fullScreen
                    && !unmaximizedNow[k] && laptopNoBorder[k] === false) {
                    w.noBorder = false;
                }
            }
        }
        maximizedByUs = ({});
        openedInTablet = ({});
        borderlessTiles = ({});
        borderlessFloating = ({});
        laptopNoBorder = ({});
        appearedInTablet = ({});
        applied = false;
        busy = false;
        log("leave: restored " + restored + ", placed " + placed + ", tiles with title bar " + tiles
            + ", floated with title bar " + floats + ", kept without title bar " + kept
            + ", placement " + Options.placement + ", borderless " + Options.borderlessMaximizedWindows);
    }

    // Tiled windows follow their tile while window policy is applied: quick-tiling a borderless
    // maximized window gives it its title bar back, so a tile gets noBorder again (TABLET 4.2).
    // Maximize changes are followed too: a window the user un-maximizes (the window card's
    // "Full screen" switch, LEAD-1 resolution 11) keeps its size but not its title bar until
    // tablet posture ends (the appname pill is its title bar and menu); one that never had a
    // laptop geometry gets 70 % of the work area.
    function follow(w) {
        const k = key(w);
        if (tileHandlers[k]) {
            return;
        }
        const onTile = function () {
            root.tileChanged(w);
        };
        const onMaximize = function () {
            root.maximizeChanged(w);
        };
        // The first time a window becomes borderless while the policy runs (a no-titlebar rule at
        // its initial mapping, or the option when it is maximized) is the state it keeps: KWin does
        // not expose window rules to scripts, so it is taken as the user's (see the part page).
        // Only windows without a snapshot are recorded: the ones present at enter() have theirs.
        const onDecoration = function () {
            if (w.noBorder && !(key(w) in root.laptopNoBorder)) {
                root.laptopNoBorder[key(w)] = true;
            }
        };
        w.tileChanged.connect(onTile);
        w.maximizedChanged.connect(onMaximize);
        w.decorationPolicyChanged.connect(onDecoration);
        tileHandlers[k] = [w, onTile, onMaximize, onDecoration];
    }
    function followFullScreen(w) {
        const k = key(w);
        if (fullScreenHandlers[k] || !w.fullScreenChanged) {
            return;
        }
        const onFullScreen = function () {
            root.fullScreenExited(w);
        };
        w.fullScreenChanged.connect(onFullScreen);
        fullScreenHandlers[k] = [w, onFullScreen];
    }
    function unfollowFullScreen(k) {
        const entry = fullScreenHandlers[k];
        if (!entry) {
            return;
        }
        if (Snap.alive(entry[0]) && entry[0].fullScreenChanged) {
            entry[0].fullScreenChanged.disconnect(entry[1]);
        }
        delete fullScreenHandlers[k];
    }
    function fullScreenExited(w) {
        if (!applied || !Snap.alive(w) || w.fullScreen) {
            return;
        }
        const k = key(w);
        unfollowFullScreen(k);
        if (!(k in laptopNoBorder)) {
            if (w.maximizeMode !== 3) {
                laptopNoBorder[k] = Boolean(w.noBorder);
            } else {
                // Exited fullscreen directly into maximized while borderlessMaximizedWindows is
                // active: unless a window rule keeps it borderless, allow leave() to restore its
                // title bar (matching pre-policy behavior for SSD windows).
                laptopNoBorder[k] = Boolean(w.noBorder) && rulesKeepNoTitleBar(w);
            }
        }
        if (eligible(w)) {
            follow(w);
            if (w.tile) {
                tileChanged(w);
            }
        }
    }
    function unfollowAll() {
        for (const k in tileHandlers) {
            const entry = tileHandlers[k];
            if (Snap.alive(entry[0])) {
                entry[0].tileChanged.disconnect(entry[1]);
                entry[0].maximizedChanged.disconnect(entry[2]);
                entry[0].decorationPolicyChanged.disconnect(entry[3]);
            }
        }
        tileHandlers = ({});
        for (const k in fullScreenHandlers) {
            const entry = fullScreenHandlers[k];
            if (Snap.alive(entry[0]) && entry[0].fullScreenChanged) {
                entry[0].fullScreenChanged.disconnect(entry[1]);
            }
        }
        fullScreenHandlers = ({});
    }
    // A window that appeared while the policy ran was maximized, and so made borderless by the
    // option, as it appeared: that first no-title-bar state is the policy's, not the user's, though
    // follow()'s decoration handler records it as theirs (KWin gives scripts no window rules). Once
    // KWin shows its title bar again (an un-maximize under the option, a quick tile out of
    // maximized), nothing forces it borderless, so the bar is the policy's to take and to give back
    // at leave(). A window a rule forces borderless shows no bar here and stays the user's.
    // A rule that removes the bar only when the window appears ("apply initially") lets KWin show
    // it again on that un-maximize too, so the user's rules are read as well (Rules.js): a window
    // one of them keeps without a title bar stays the user's.
    function barShownAgain(w) {
        const k = key(w);
        if (appearedInTablet[k] && !w.noBorder && !rulesKeepNoTitleBar(w)) {
            laptopNoBorder[k] = false;
        }
    }
    // kwinrulesrc in every config directory KWin's KConfig reads it from: the user's first, then the
    // XDG config directories (~/.config/kdedefaults, /etc/xdg; QStandardPaths' order is KConfig's).
    // Read only: a Settings object stores every property declared on it in its file, so these
    // declare none (a delegate's modelData would be written into the user's window rules).
    Component {
        id: ruleFile
        Settings {}
    }
    readonly property var ruleFiles: StandardPaths
        .standardLocations(StandardPaths.GenericConfigLocation)
        .map(dir => ruleFile.createObject(root, { location: dir + "/kwinrulesrc" }))
    function rulesKeepNoTitleBar(w) {
        const readers = [];
        for (const file of ruleFiles) {
            if (file) {
                file.sync();
                readers.push(k => file.value(k));
            }
        }
        return Rules.filesKeepNoTitleBar(readers, w.resourceClass, w.resourceName,
                                         (p, t) => ruleRegex.matches(p, t), Qt.application.version);
    }
    // A rule's regular expression matched as KWin does (RuleRegex.qml: by QRegularExpression).
    RuleRegex {
        id: ruleRegex
    }
    function tileChanged(w) {
        if (!applied || !Snap.alive(w)) {
            return;
        }
        const k = key(w);
        if (w.tile) {
            barShownAgain(w);
            // A tile is drawn without a title bar. Claim it when this script takes the bar now, or
            // when the window is only borderless because of the policy: a window the user made
            // borderless themselves keeps that state and is not claimed (enter() tracks its own
            // tiles the same way).
            if (!w.noBorder) {
                w.noBorder = true;
                // Only claim the bar when the window is not one whose borderless state is the
                // user's: a record of true means the window was already borderless on its own, and
                // KWin may have put a bar back in between (an un-maximize), so removing it again is
                // not ours to restore.
                if (laptopNoBorder[k] !== true) {
                    borderlessTiles[k] = true;
                }
            } else if (laptopNoBorder[k] === false) {
                borderlessTiles[k] = true;
            }
        } else if (borderlessTiles[k] && w.maximizeMode !== 3) {
            delete borderlessTiles[k];
            // A window that leaves its tile is floating in tablet posture: like one the user
            // un-maximized, it keeps no title bar (the appname pill is its title bar and menu,
            // owner decision 2026-10-13) and is recorded so leave() gives the bar back with the
            // rest. settleUnmaximized() never saw it when a quick tile un-maximized it first.
            if (!w.noBorder) {
                w.noBorder = true;
            }
            borderlessFloating[k] = true;
        }
    }

    // Un-maximized by the user: settled after the event loop turn, so that a quick tile (which
    // un-maximizes first) has its tile by then and enter()/leave() are over.
    property var unmaximized: [] // windows un-maximized outside enter()/leave()
    function maximizeChanged(w) {
        if (!applied || busy || !Snap.alive(w)) {
            return;
        }
        if (w.maximizeMode === 3) {
            // Maximized again (the user's switch): the window is a maximized window now, so leave()
            // must not treat it as the floating window or the tile this script recorded earlier
            // (out of full screen it took a half: a tile; leave() gives a tile its title bar, and
            // a maximized window keeps the laptop's borderless setting).
            delete borderlessFloating[key(w)];
            delete borderlessTiles[key(w)];
            return;
        }
        unmaximized.push(w);
        Qt.callLater(settleUnmaximized);
    }
    // Full screen off (board TabletSnap.dc.html): where a window goes instead of floating
    // (Snap.js), from the quick tiles of the other windows shown with it (its screen, the current
    // desktop and activity), or null when it does not fit there.
    function snapPlace(w) {
        const area = Workspace.clientArea(Workspace.MaximizeArea, w);
        const tiles = Snap.occupiedTiles(w, Workspace.stackingOrder, Workspace.currentDesktop, Workspace.currentActivity);
        return Snap.placeFor(tiles, w.minSize.width, area.width);
    }
    // Nothing else tiled: the split back in the middle (KWin keeps a quick-tile split the divider
    // moved earlier), by the left half's edge as the divider moves it.
    function centreSplit(w) {
        splitAt(w, 0.5);
    }
    // The split of w's quick tiles where the left part is `share` of the work area.
    function splitAt(w, share) {
        const root = w && w.tile ? w.tile.parent : null;
        const left = root ? Array.from(root.tiles).find(t => Snap.isLeft(t.relativeGeometry)) : null;
        if (!left) {
            return false;
        }
        const area = Workspace.clientArea(Workspace.MaximizeArea, w);
        const edge = left.absoluteGeometry.x + left.absoluteGeometry.width;
        const delta = area.x + area.width * share - edge;
        if (Math.abs(delta) >= 1) {
            left.resizeByPixels(delta, Qt.RightEdge);
        }
        return true;
    }
    function settleUnmaximized() {
        const list = unmaximized;
        unmaximized = [];
        for (let i = 0; i < list.length; ++i) {
            const w = list[i];
            if (!applied || !Snap.alive(w) || w.maximizeMode === 3 || w.tile) {
                continue;
            }
            const k = key(w);
            const placed = openedInTablet[k] === true;
            delete maximizedByUs[k];
            delete openedInTablet[k];
            barShownAgain(w);
            // A window always has a place in tablet posture (owner decision 2026-10-18, replacing
            // the floating window of 2026-10-13): out of full screen it takes a half through KWin's
            // quick tile, so the split, its divider and the other half's pickers work as for any
            // split, and tileChanged() takes its title bar. One that does not fit a half floats.
            const place = snapPlace(w);
            if (place) {
                if (Workspace.activeWindow !== w) {
                    Workspace.activeWindow = w;
                }
                if (place.side === "left") {
                    Workspace.slotWindowQuickTileLeft();
                } else {
                    Workspace.slotWindowQuickTileRight();
                }
                if (place.reset) {
                    centreSplit(w);
                }
                log("windowed by the user: " + w.resourceClass + ", to the " + place.side + " ("
                    + Math.round(place.fraction * 100) + " %" + (place.reset ? ", the split in the middle" : "") + ")");
                continue;
            }
            if (placed) {
                w.frameGeometry = restoreRect(w);
            }
            // In tablet posture the appname pill is the window's title bar and menu, so the window
            // stays without one (owner decision 2026-10-13); KWin restored the title bar on the
            // un-maximize above, while borderlessMaximizedWindows is set. Only a bar the policy
            // took is remembered: a window the user made borderless themselves keeps that state.
            if (!w.noBorder) {
                w.noBorder = true;
            }
            if (laptopNoBorder[k] === false) {
                borderlessFloating[k] = true;
            }
            log("windowed by the user: " + w.resourceClass + " (wider than its side)" + (placed ? ", placed at 70 %" : "") + ", no title bar");
        }
    }

    Connections {
        target: Workspace
        function onWindowAdded(w) {
            if (!w) {
                return;
            }
            if (w.dock && String(w.resourceClass) === "plasmashell") {
                panelsAppeared.restart();
                root.trackBar(w);
            }
            root.trackOsd(w);
            if (!root.applied) {
                return;
            }
            const k = root.key(w);
            // Placement "Maximizing" opened it maximized (resizable dialogs and transients too,
            // owner decision 2): it has no laptop geometry to go back to.
            if (w.maximizeMode === 3) {
                root.openedInTablet[k] = true;
            }
            root.appearedInTablet[k] = true;
            if (root.trackableBorder(w)) {
                // Snapshot initial noBorder before maximize/follow: a window that appears
                // un-maximized already reports its own CSD/SSD state (borderlessMaximizedWindows
                // has not touched it), and one that already appears borderless while maximized is
                // recorded so leave() never forces an SSD frame onto a CSD window unless
                // barShownAgain() proves KWin restores a title bar on un-maximize.
                if (w.maximizeMode !== 3) {
                    root.laptopNoBorder[k] = Boolean(w.noBorder);
                } else if (w.noBorder) {
                    root.laptopNoBorder[k] = true;
                }
            } else if (Snap.alive(w) && w.maximizable && w.fullScreen) {
                if (!w.noBorder) {
                    root.laptopNoBorder[k] = false;
                }
                root.followFullScreen(w);
            }
            if (root.eligible(w)) {
                root.follow(w);
                root.openedWindows.push(w);
                openedCheck.restart();
            }
        }
        function onWindowRemoved(w) {
            if (!w) {
                return;
            }
            const bar = root.barWindows.indexOf(w);
            if (bar >= 0) {
                root.barWindows.splice(bar, 1);
                barsChanged.restart();
            }
            const osd = root.osdWindows.indexOf(w);
            if (osd >= 0) {
                root.osdWindows.splice(osd, 1);
            }
            const k = root.key(w);
            delete root.maximizedByUs[k];
            delete root.openedInTablet[k];
            delete root.borderlessTiles[k];
            delete root.borderlessFloating[k];
            delete root.laptopNoBorder[k];
            delete root.appearedInTablet[k];
            delete root.tileHandlers[k];
            root.unfollowFullScreen(k);
        }
        function onScreensChanged() {
            // An external monitor switches window policy off (or on again when it goes).
            if (root.known) {
                debounce.restart();
            }
        }
    }

    // A KWin reconfigure reloads the options from kwinrc (also once about 0.2 s after every session
    // start): set the tablet values again at once, inside the change handler, so that
    // Workspace::slotReconfigure finds the borderless option unchanged. The reloaded values are the
    // user's laptop values.
    Connections {
        target: Options
        function onPlacementChanged() {
            if (root.applied && !root.busy && Options.placement !== root.placementMaximizing) {
                root.laptopPlacement = Options.placement;
                Options.placement = root.placementMaximizing;
                root.log("placement set again after a reconfigure (laptop value " + root.laptopPlacement + ")");
            }
        }
        function onBorderlessMaximizedWindowsChanged() {
            if (root.applied && !root.busy && !Options.borderlessMaximizedWindows) {
                root.laptopBorderless = false;
                Options.borderlessMaximizedWindows = true;
                root.log("borderless set again after a reconfigure");
            }
        }
        function onInteractiveWindowMoveEnabledChanged() {
            if (root.applied && !root.busy && root.moveChanged && Options.interactiveWindowMoveEnabled) {
                root.laptopMoveEnabled = true;
                Options.interactiveWindowMoveEnabled = false;
            }
        }
    }

    // ---------------------------------------------------------------- panels

    // The built-in screen's scale (the tablet heights are snapped to its device pixels).
    function internalScale() {
        const screens = Workspace.screens;
        for (let i = 0; i < screens.length; ++i) {
            if (internalOutput(screens[i])) {
                return screens[i].devicePixelRatio;
            }
        }
        return screens.length > 0 ? screens[0].devicePixelRatio : 1;
    }
    // The panel script (TABLET 3.6, contents/ui/Panels.js), run in plasmashell.
    function applyPanels() {
        if (!known) {
            return;
        }
        panelRetry.stop();
        panelRetry.attempt = 0;
        callPanels();
    }
    function callPanels() {
        panelCall.arguments = [Panels.panelScript(tablet, dockHiding(), internalScale())];
        panelCall.call();
    }
    // Asks again with a growing delay (Panels.retryDelay) while plasmashell is not on the bus or
    // has not loaded its layout, so a session start or a shell restart still gets the posture.
    function retryPanels(why: string) {
        const delay = Panels.retryDelay(panelRetry.attempt);
        if (delay < 0) {
            log("panels: " + why + ", given up after " + Panels.retryLimit + " tries (the panels' windows ask again)");
            return;
        }
        log("panels: " + why + ", again in " + delay / 1000 + " s");
        panelRetry.attempt++;
        panelRetry.interval = delay;
        panelRetry.restart();
    }

    DBusCall {
        id: panelCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
        onFinished: returnValue => {
            const answer = returnValue.length > 0 ? String(returnValue[0]) : "";
            if (Panels.notReady(answer)) {
                root.retryPanels("plasmashell has not loaded its panels yet");
                return;
            }
            panelRetry.attempt = 0;
            root.log("panels: " + answer);
        }
        onFailed: root.retryPanels("plasmashell did not run the panel script (not running?)")
    }
    Timer {
        id: panelRetry
        property int attempt: 0
        onTriggered: root.callPanels()
    }

    // A plasmashell (re)start brings its panels back with the last saved thickness: apply the
    // posture once when its panel windows appear (several panels, one call).
    Timer {
        id: panelsAppeared
        interval: 500
        onTriggered: {
            root.applyPanels();
            root.sendBars(true);
        }
    }

    // ---------------------------------------------------------------- the top bar for the island

    // Plasmashell's panel windows, followed for their `hidden`, geometry and output; which of them
    // are top bars is decided by their geometry each time (TopBar.barsOf). The bars' state goes to
    // plasmashell when it changes (one call for changes in the same turn of the event loop) and
    // again when its panels appear (a restart).
    property var barWindows: []
    property string sentBars: ""
    function outputRect(w) {
        const g = w && w.output ? w.output.geometry : null;
        return g ? { x: g.x, y: g.y, width: g.width, height: g.height } : null;
    }
    function trackBar(w) {
        if (barWindows.indexOf(w) >= 0) {
            return;
        }
        barWindows.push(w);
        w.hiddenChanged.connect(barsChanged.restart);
        w.frameGeometryChanged.connect(barsChanged.restart);
        w.outputChanged.connect(barsChanged.restart);
        barsChanged.restart();
    }
    function sendBars(force: bool) {
        const bars = TopBar.barsOf(barWindows, w => root.outputRect(w));
        const script = TopBar.barScript(bars);
        if (!force && script === sentBars) {
            return;
        }
        sentBars = script;
        barCall.arguments = [script];
        barCall.call();
    }
    Timer {
        id: barsChanged
        interval: 0
        onTriggered: root.sendBars(false)
    }
    DBusCall {
        id: barCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
        onFinished: returnValue => {
            const answer = returnValue.length > 0 ? String(returnValue[0]).trim() : "";
            root.log("top bars " + JSON.stringify(TopBar.barState(TopBar.barsOf(root.barWindows, w => root.outputRect(w)))) + ": " + answer);
            root.islandCorners = TopBar.islandsAt(answer);
            for (const w of root.osdWindows) {
                root.applyOsd(w, false);
            }
        }
        // Sent again with the next change, or when the shell's panels appear.
        onFailed: root.sentBars = ""
    }
    Component.onCompleted: {
        for (const w of Workspace.stackingOrder) {
            if (w.dock && String(w.resourceClass) === "plasmashell") {
                trackBar(w);
            }
            trackOsd(w);
        }
    }

    // Plasma's own pop-up (the volume, the brightness and the rest; board Island.dc.html): while
    // the bar of the screen KWin puts it on is hidden and that screen's island is there (the
    // corners the bar script answers with), the window is made transparent and the island asked to
    // show the notice instead; elsewhere, and once the bar shows, Plasma's pop-up as it is. It is a
    // new window each time Plasma shows it.
    property var islandCorners: []
    property var osdWindows: []
    function trackOsd(w) {
        if (!TopBar.isPlasmaOsd(w) || osdWindows.indexOf(w) >= 0) {
            return;
        }
        osdWindows.push(w);
        applyOsd(w, true);
    }
    // FRESH: the window has just come up (its notice is the one the island gets).
    function applyOsd(w, fresh: bool) {
        const corner = TopBar.cornerOf(outputRect(w));
        const what = TopBar.osdOpacity(corner, islandCorners, fresh);
        if (what.opacity !== null) {
            w.opacity = what.opacity;
        }
        if (what.request) {
            noticeCall.arguments = [TopBar.noticeScript(corner, String(Date.now()))];
            noticeCall.call();
        }
        debug("Plasma's pop-up on " + (corner || "no screen") + ": " + (what.request ? "in the island" : what.opacity === null ? "kept" : "as it is"));
    }
    DBusCall {
        id: noticeCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
    }

    // A scale change (Display Configuration, kscreen-doctor) keeps the screen list, so
    // onScreensChanged does not run: snap the panel heights to the new device pixels (STRESS-1:
    // 4/3 -> 1.5 in tablet posture had left the 45 px top bar at 67.5 device px).
    Instantiator {
        model: Workspace.screens
        delegate: Connections {
            required property var modelData
            target: modelData
            function onScaleChanged() {
                scaleSettled.restart();
            }
        }
    }
    Timer {
        id: scaleSettled
        interval: 400
        onTriggered: {
            root.log("screen scale " + root.internalScale().toFixed(4) + ": panels again");
            root.applyPanels();
        }
    }

    // ---------------------------------------------------------------- shortcut and edges

    // Other parts change WindowMode, DockHiding or TentPosture, then invoke this.
    ShortcutHandler {
        name: "Plasma Fusion: Tablet Window Mode"
        text: "Plasma Fusion: Apply Tablet Window Mode"
        sequence: ""
        onActivated: {
            root.log("settings re-read: WindowMode " + root.windowMode() + ", DockHiding " + root.dockHiding());
            root.applyPanels();
            root.sync();
        }
    }

    // A saved app pair opens in the split it was saved with (docs/parts/apppairs.md): once both
    // apps are in their halves, the dock invokes one of these (no key of their own) for the active
    // window's split, also on the laptop.
    Instantiator {
        model: [{ "name": "One Third", "share": 1 / 3 }, { "name": "Half", "share": 0.5 },
                { "name": "Two Thirds", "share": 2 / 3 }]
        delegate: ShortcutHandler {
            required property var modelData
            name: "Plasma Fusion: Split " + modelData.name
            text: "Plasma Fusion: Split the Screen at " + modelData.name
            sequence: ""
            onActivated: {
                const w = Workspace.activeWindow;
                const done = root.splitAt(w, modelData.share);
                root.log("split at " + modelData.name.toLowerCase() + ": "
                         + (done ? String(w.resourceClass) : "no split here"));
            }
        }
    }

    ScreenEdgeHandler {
        edge: ScreenEdgeHandler.LeftEdge
        mode: ScreenEdgeHandler.Touch
        enabled: root.tablet && root.setting("EdgeLeft", false)
        onActivated: launcherCall.call()
    }
    DBusCall {
        id: launcherCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "activateLauncherMenu"
    }

    ScreenEdgeHandler {
        edge: ScreenEdgeHandler.RightEdge
        mode: ScreenEdgeHandler.Touch
        enabled: root.tablet && root.setting("EdgeRight", false)
        onActivated: {
            // Quick settings opens on an openRequest "<mode>:<nonce>:<output>": the widget on the
            // swiped screen opens (without the output, the one on KWin's active screen did, and
            // every one when KWin did not answer).
            const request = Requests.openRequest("sheet", Date.now(),
                Requests.swipeOutput(Workspace.screens, s => root.internalOutput(s), Workspace.activeScreen));
            quickSettingsCall.arguments = ["panels().forEach(function (p) { p.widgets(\"org.plasmafusion.quicksettings\").forEach(function (w) {"
                + " w.currentConfigGroup = [\"General\"]; w.writeConfig(\"openRequest\", " + JSON.stringify(request) + "); }); });"];
            quickSettingsCall.call();
        }
    }
    DBusCall {
        id: quickSettingsCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
    }

    // ---------------------------------------------------------------- start and stop

    // KWin quitting (logout, --replace) destroys the scripts after the workspace: leave() would
    // touch windows that are gone (a KWin crash at exit, seen in private sessions that ended in
    // tablet mode). The session's windows go with it, so there is nothing to restore then.
    property bool quitting: false
    Connections {
        target: Qt.application
        function onAboutToQuit() {
            root.quitting = true;
        }
    }

    Component.onDestruction: {
        // Disabled (the kill switch): laptop options and windows first.
        if (applied && !quitting) {
            leave();
        }
        // ... and no island is left: the live chips hear that no bar is hidden (their barHidden
        // is kept in the widget's config). The call goes out on KWin's own bus connection at once.
        if (!quitting && sentBars !== "") {
            barCall.arguments = [TopBar.barScript([])];
            barCall.call();
        }
        // ... and Plasma's pop-up shows as it is again.
        if (!quitting) {
            for (const w of osdWindows) {
                w.opacity = 1;
            }
        }
    }
}
