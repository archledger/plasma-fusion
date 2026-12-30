/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import QtCore
import org.kde.kwin
import org.kde.plasma.workspace.dbus as DBus
import "Placement.js" as Placement
import "Tiling.js" as Tiling
import "Dwindle.js" as Dwindle
import "WorkspaceSets.js" as WorkspaceSets

// Plasma Fusion window placement memory (bug 15329 - the desktop's most-duplicated open wish):
// each app's window is remembered where and how big it was left, and given back when the app
// opens again, like Windows and macOS do. A record only applies while its centre still lies on a
// screen the session has; a spot on a monitor that is gone is left to KWin's placement.
//
// - One record per app: its desktop file (stable across Wayland and X11), else the window class.
//   Several windows of one app share the record - the one the user moves (or closes) last sets
//   it, and a new window is not stacked exactly on the remembered spot when an instance of the
//   app already holds it (KWin's own placement then offsets it, and that record stays).
// - A window is remembered while it floats (not maximized, full screen or tiled), once shortly
//   after it opens and where it was when it closes; a window opened maximized keeps its last
//   floating record. A window KWin holds in place (a window rule that forces its position) is
//   left to KWin: the script's geometry write would bypass the rule.
// - A maximize KWin has asked for counts as maximized until the window has taken it: the commit
//   with which a Wayland client answers the request updates the frame before the maximize mode,
//   so the frame change already shows the maximized frame while maximizeMode still reads 0 (KWin
//   6.7.5, xdgshellwindow.cpp handleCommit; issue #128). The script mirrors KWin's requested mode
//   from maximizedAboutToChange (emitted with the request, Wayland and X11, and the last emission
//   is exactly what KWin keeps as the requested mode); at maximizedChanged, when a restore has
//   been taken, the floating frame the window went back to is recorded.
// - On a KWin with Window.requestedGeometry (the optional backport, packaging/patches/kwin), a
//   frame the client has not yet brought up to KWin's request is not recorded: after an untile it
//   can still have the tile's size (KDE bug 527821). Without the property every frame counts.
// - The memory lives in ~/.config/plasmafusion-placementrc [Windows] and is written and read
//   through plasmashell's desktop scripting: the KWin scripting API has no file write (only
//   readConfig). The file is read once at start (with a few retries while plasmashell comes up);
//   windows opened before that answer keep KWin's placement.
// - Settings (kwinrc [Script-plasmafusion-placement], contents/config/main.xml): RememberSize,
//   IgnoreApps (app ids or window classes) and the tiler's MasterFraction and StackGap. The KWin
//   Scripts KCM writes them; KWin's reconfigure reloads them in place.
//
// Dynamic tiling (issue #115, Option A): the master window rides the native transient
// ownership; the stack windows are placed by direct frameGeometry writes with their
// pre-tiling floats saved for the untoggle. The tiler lives inside this package because
// the writer takes exactly one provider and the tiler IS that provider's policy consumer.
//
// No timer runs while idle: one shot per window open, one for a pending memory write.
Item {
    id: root

    // ---------------------------------------------------------------- memory state

    // app id -> {x, y, width, height}: the memory file's [Windows] group, one JSON entry.
    property var apps: ({})
    property bool loaded: false
    onLoadedChanged: {
        if (loaded && nativeWriter) {
            Qt.callLater(tiler.reconcilePreferred);
        }
    }
    property int revision: 0 // bumped by every memory change
    property int sentRevision: 0 // the revision the last write carried
    property int sendingRevision: -1
    property bool sending: false
    property int readTries: 0
    // How long after an open the memory ignores geometry changes: the restore itself and an app's
    // own late repositioning must not churn the record before the window settles.
    readonly property int quietMillis: 1000

    // The script is going (disabled, reloaded, KWin quitting). KWin unloads a declarative
    // script by deleting the object that owns it, and the first thing that goes with it is the
    // script's own context, with the KWin object in it: Component.onDestruction runs while that
    // context is being torn down. Reading the KWin object from there crashed the compositor
    // (2026-11-14): the tiler's teardown moved a stack window back to its float, the window's
    // frameGeometryChanged reached the memory's handler, and the handler read a setting. So
    // from here on no setting is read, and nothing of the script stays connected to answer
    // what the teardown writes.
    property bool going: false

    readonly property string memoryFile: "plasmafusion-placementrc"
    readonly property string memoryGroup: "Windows"
    readonly property string memoryKey: "windows"

    Settings {
        id: layoutSettings

        location: String(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation))
                  + "/plasmafusion-layouts.ini"
        category: "DesktopLayouts"
    }

    Settings {
        id: runtimeBaselinesSettings

        location: {
            const dir = String(StandardPaths.writableLocation(StandardPaths.RuntimeLocation) || "");
            return dir !== "" ? dir + "/plasmafusion-workspace-baselines.ini" : "";
        }
        category: "Baselines"
    }

    // Desktop UUIDs known during this session (for DefaultWorkspaceLayout on newly added
    // desktops and pruning removed desktop UUIDs from plasmafusion-layouts.ini).
    property var knownDesktopIds: ({})
    property var writtenLayoutIds: ({})
    property int layoutWriteRevision: 0
    property int layoutPruneStartedRevision: 0

    Timer {
        id: pruneLayoutsTimer
        interval: 400
        onTriggered: root.pruneDeadDesktopLayouts()
    }

    DBusCall {
        id: layoutPruneCall
        objectName: "layoutPruneCall"
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
        onFinished: {
            if (root.going) {
                return;
            }
            if (root.layoutPruneStartedRevision !== root.layoutWriteRevision) {
                for (const id of Object.keys(root.writtenLayoutIds)) {
                    const mode = root.writtenLayoutIds[id];
                    if (Tiling.isDesktopLayout(mode) && mode !== "floating") {
                        layoutSettings.setValue(id, mode);
                    }
                }
            }
            layoutSettings.sync();
        }
        onFailed: {}
    }

    Settings {
        id: wsApplySettings

        location: String(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation))
                  + "/plasmafusion-workspacesets-apply.ini"
        category: "Apply"
    }

    Settings {
        id: wsCaptureSettings

        location: String(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation))
                  + "/plasmafusion-workspacesets-capture.ini"
        category: "Capture"
    }

    // A review asks and is answered in the private runtime directory, never in the config files.
    Settings {
        id: wsReviewSettings

        location: {
            const dir = String(StandardPaths.writableLocation(StandardPaths.RuntimeLocation) || "");
            return dir !== "" ? dir + "/plasmafusion-workspacesets-review.ini" : "";
        }
        category: "Review"
    }

    // A retry likewise, in a file of its own: a script with reviews alone never sees one.
    Settings {
        id: wsRetrySettings

        location: {
            const dir = String(StandardPaths.writableLocation(StandardPaths.RuntimeLocation) || "");
            return dir !== "" ? dir + "/plasmafusion-workspacesets-retry.ini" : "";
        }
        category: "Retry"
    }

    // Armed Named Workspace Set placement plans awaiting newly opened windows.
    property var pendingWorkspaceSets: []
    // Recent reviews (WorkspaceSets.reviewSet sessions): their handles name windows only here.
    property var workspaceSetReviews: []
    // Retry requests already answered ({nonce, expiresAtMs}), and the launches retries approved
    // (WorkspaceSets.holdLaunch): a held slot waits for its app and gets no second launch.
    property var workspaceSetRetries: []
    property var workspaceSetLaunches: []

    function wsEnsureDesktop(oneBasedIndex, plan) {
        if (going) {
            return null;
        }
        const resolved = WorkspaceSets.resolveDesktopForPlan(
            plan,
            oneBasedIndex,
            () => Workspace.desktops,
            target => {
                while (Workspace.desktops.length < target && Workspace.desktops.length < 25) {
                    if (typeof Workspace.createDesktop !== "function") {
                        break;
                    }
                    const nextPos = Workspace.desktops.length;
                    Workspace.createDesktop(nextPos, "Desktop " + (nextPos + 1));
                    if (Workspace.desktops.length <= nextPos) {
                        break;
                    }
                }
            }
        );
        return resolved || Workspace.currentDesktop;
    }

    function wsResolveScreen(screenName, fallbackOutput) {
        if (going) {
            return null;
        }
        const liveScreens = Workspace.screens || [];
        if (typeof screenName === "string" && screenName.length > 0) {
            const saved = WorkspaceSets.namedScreen(liveScreens, screenName);
            if (saved) {
                return saved;
            }
            if (Workspace.activeScreen && liveScreens.indexOf(Workspace.activeScreen) >= 0) {
                return Workspace.activeScreen;
            }
        }
        if (fallbackOutput && liveScreens.indexOf(fallbackOutput) >= 0) {
            return fallbackOutput;
        }
        return Workspace.activeScreen || (liveScreens.length > 0 ? liveScreens[0] : null);
    }

    function wsDesktopIndexFor(w) {
        const liveDesktops = Workspace.desktops || [];
        const target = (!w.onAllDesktops && w.desktops && w.desktops.length > 0)
            ? w.desktops[0] : Workspace.currentDesktop;
        if (target) {
            for (let i = 0; i < liveDesktops.length; ++i) {
                if (Tiling.desktopMatches(liveDesktops[i], target)) {
                    return i + 1;
                }
            }
        }
        return 1;
    }

    function wsApplyRuleToWindow(w, rule, entry, plan) {
        if (going || !Tiling.alive(w) || !rule) {
            return false;
        }
        const targetDesktop = wsEnsureDesktop(rule.desktop, plan);
        const targetOutput = wsResolveScreen(rule.screen, w.output);
        const area = targetOutput && targetDesktop
            ? Workspace.clientArea(Workspace.MaximizeArea, targetOutput, targetDesktop)
            : Workspace.clientArea(Workspace.MaximizeArea, w);
        const rect = WorkspaceSets.slotRect(area, rule);
        if (!rect) {
            return false;
        }
        // Install placement-memory suppression and automatic-tiling exclusion BEFORE mutating
        // desktop, output, tile/maximize state, or geometry so synchronous KWin signals cannot
        // overwrite normal per-app memory or re-enroll the window into automatic tiling.
        const key = String(w.internalId);
        const watch = entry || watched[key] || null;
        const now = Date.now();
        if (watch) {
            watch.settleSkip = true;
            watch.wsPlaced = true;
            watch.autotileOnSettle = false;
            watch.quietUntil = now + quietMillis;
            watch.wsGuardRect = rect;
            watch.wsGuardUntil = now + quietMillis;
            watch.wsGuardReapplied = false;
        }
        // Unconditionally detach from workspace tiling (do not use detachManualWorkspaceWindow,
        // which skips windows still sitting at their assigned cell rect before geometry changes).
        if (tiler.workspaceDwindleOwns(w)) {
            tiler.removeWorkspaceDwindleWindow(w);
        }
        delete tiler.workspaceFloatingBaselines[key];
        // A Named Workspace Set places windows at explicit custom geometries: cleanly transition
        // a tiled target desktop to Floating so subsequent launches do not tile over the set.
        if (targetDesktop && desktopLayout(String(targetDesktop.id)) !== "floating") {
            const targetId = String(targetDesktop.id);
            if (tiler.canPlaceWorkspaceDwindle) {
                let transitioned = false;
                tiler.applyWorkspaceMode({
                    desktop: targetDesktop,
                    activity: String(Workspace.currentActivity),
                    output: targetOutput || Workspace.activeScreen,
                    mode: "floating",
                    window: w,
                    scope: "desktop"
                }, result => {
                    transitioned = result === "done";
                });
                if (!transitioned) {
                    setDesktopLayout(targetId, "floating");
                    tiler.reportSession();
                }
            } else {
                setDesktopLayout(targetId, "floating");
                tiler.reportSession();
            }
        }
        if (tiler.session.active && (tiler.manages(w)
                || (targetDesktop && Tiling.desktopMatches(tiler.session.desktop, targetDesktop)))) {
            if (w === tiler.session.master
                    || (targetDesktop && Tiling.desktopMatches(tiler.session.desktop, targetDesktop))) {
                tiler.untoggle();
            } else {
                tiler.detachManual(w);
            }
        }
        if (targetDesktop) {
            tiler.manualFloats[key] = String(targetDesktop.id);
        }
        if (targetDesktop) {
            w.desktops = [targetDesktop];
        }
        if (targetOutput && w.output !== targetOutput && typeof Workspace.sendClientToScreen === "function") {
            Workspace.sendClientToScreen(w, targetOutput);
        }
        if (w.tile && typeof w.tile.unmanage === "function") {
            w.tile.unmanage(w);
        }
        if (w.maximizeMode !== 0 && typeof w.setMaximize === "function") {
            w.setMaximize(false, false);
        }
        if (w.fullScreen) {
            w.fullScreen = false;
        }
        if (w.minimized) {
            w.minimized = false;
        }
        w.frameGeometry = Qt.rect(rect.x, rect.y, rect.width, rect.height);
        log("workspace-set: placed " + rule.desktopId + " at " + rect.x + "," + rect.y + " " + rect.width + "x" + rect.height);
        return true;
    }

    function wsTryMatchWindow(w, entry) {
        if (going || !pendingWorkspaceSets || pendingWorkspaceSets.length === 0 || !Tiling.alive(w)) {
            return false;
        }
        const curActivity = String(Workspace.currentActivity || "");
        if (!WorkspaceSets.isOnActivity(w.activities, curActivity)) {
            return false;
        }
        const now = Date.now();
        const ids = WorkspaceSets.windowIdentities(
            String(w.resourceClass || ""),
            String(w.desktopFileName || ""),
            String(w.resourceName || "")
        );
        const winKey = String(w.internalId);
        const res = WorkspaceSets.matchAnyPlan(pendingWorkspaceSets, ids, winKey, now);
        pendingWorkspaceSets = res.plans;
        if (!res.rule) {
            return false;
        }
        if (!wsApplyRuleToWindow(w, res.rule, entry, res.plan)) {
            res.rule.matched = false;
            res.rule.windowId = "";
            if (res.plan && res.plan.matchedIds) {
                delete res.plan.matchedIds[winKey];
            }
            pendingWorkspaceSets = WorkspaceSets.enqueuePlan(pendingWorkspaceSets, res.plan, now);
            return false;
        }
        return true;
    }

    function applyWorkspaceSetFromIpc() {
        if (going) {
            return;
        }
        const now = Date.now();
        wsApplySettings.sync();
        const rawPayload = wsApplySettings.value("Payload", "");
        const plan = WorkspaceSets.parsePlan(typeof rawPayload === "string" ? rawPayload : "");
        if (!plan || WorkspaceSets.isExpired(plan, now)) {
            pendingWorkspaceSets = WorkspaceSets.prunePlans(pendingWorkspaceSets, now);
            return;
        }
        const matchedIndices = [];
        const curActivity = String(Workspace.currentActivity || "");
        if (plan.reuse) {
            const windows = Workspace.stackingOrder;
            for (let i = 0; i < windows.length; ++i) {
                const w = windows[i];
                if (!Tiling.alive(w) || !w.normalWindow || w.transient || w.modal
                        || w.specialWindow || w.skipTaskbar || w.skipSwitcher
                        || !WorkspaceSets.isOnActivity(w.activities, curActivity)) {
                    continue;
                }
                const winKey = String(w.internalId);
                const ids = WorkspaceSets.windowIdentities(
                    String(w.resourceClass || ""),
                    String(w.desktopFileName || ""),
                    String(w.resourceName || "")
                );
                const rule = WorkspaceSets.matchRule(plan, ids, winKey);
                if (rule) {
                    if (wsApplyRuleToWindow(w, rule, watched[winKey] || null, plan)) {
                        matchedIndices.push(rule.index);
                    } else {
                        rule.matched = false;
                        rule.windowId = "";
                        delete plan.matchedIds[winKey];
                    }
                }
            }
        }
        pendingWorkspaceSets = WorkspaceSets.enqueuePlan(pendingWorkspaceSets, plan, now);
        wsApplySettings.setValue("MatchedIndices", JSON.stringify(matchedIndices));
        // Older helpers read the reply back with no room for this field, so only plans that ask
        // for it get it. Newly launched windows may arrive after the display configuration changes.
        if (plan.reportMissingScreen) {
            wsApplySettings.setValue("MissingScreen", WorkspaceSets.hasMissingScreen(plan, Workspace.screens || []));
        }
        wsApplySettings.setValue("AckNonce", plan.nonce);
        wsApplySettings.sync();
    }

    // What a review reads (WorkspaceSets.reviewSet): the windows Open with reuse would consider,
    // the displays, desktops and their tiling, the pending Opens and the launches retries hold.
    // Reads only.
    function wsReviewView() {
        const screens = Workspace.screens || [];
        const desktops = Workspace.desktops || [];
        const curActivity = String(Workspace.currentActivity || "");
        const desktopIndex = d => desktops.findIndex(live => Tiling.desktopMatches(live, d)) + 1;
        const windows = [];
        const stack = Workspace.stackingOrder || [];
        for (let i = 0; i < stack.length; ++i) {
            const w = stack[i];
            if (!Tiling.alive(w) || !w.normalWindow || w.transient || w.modal
                    || w.specialWindow || w.skipTaskbar || w.skipSwitcher
                    || !WorkspaceSets.isOnActivity(w.activities, curActivity)) {
                continue;
            }
            windows.push({
                key: String(w.internalId),
                identities: WorkspaceSets.windowIdentities(
                    String(w.resourceClass || ""),
                    String(w.desktopFileName || ""),
                    String(w.resourceName || "")
                ),
                display: w.output ? String(w.output.name || "") : "",
                desktops: (w.desktops || []).map(desktopIndex).filter(n => n > 0),
                allDesktops: !!w.onAllDesktops,
                // Compared by a retry only; never part of a reply.
                activities: Array.from(w.activities || [], a => String(a)),
                fullScreen: !!w.fullScreen,
                keepAbove: !!w.keepAbove,
                held: !w.moveable || !w.resizeable,
                // Whether KWin lets it go to another display; unknown counts as no.
                acrossScreens: w.moveableAcrossScreens === true,
                tiled: !!w.tile || tiler.manages(w) || tiler.workspaceDwindleOwns(w),
                minimized: !!w.minimized,
                frame: frameRect(w),
                area: Workspace.clientArea(Workspace.MaximizeArea, w),
            });
        }
        return {
            activity: curActivity,
            displays: screens.map(s => String(s.name)),
            desktopCount: desktops.length,
            // Whether windows placed there now would be tiled: the desktop's saved layout, when
            // this KWin can tile it, or a session or layout live on that display in this
            // activity. A slot without a display asks about every display.
            tilingFor: (display, oneBased) => {
                const desktop = desktops[oneBased - 1];
                if (!desktop) {
                    return false;
                }
                if (WorkspaceSets.layoutTiles(desktopLayout(String(desktop.id)), tiler.canResizeWidth,
                                              tiler.canPlaceWorkspaceDwindle)) {
                    return true;
                }
                const outputs = display === "" ? screens : [WorkspaceSets.namedScreen(screens, display)];
                return outputs.some(output => {
                    if (!output) {
                        return false;
                    }
                    return (tiler.session.active && Tiling.sameView(tiler.session, desktop, curActivity, output))
                        || tiler.isWorkspaceViewTiled(String(desktop.id), curActivity, String(output.name));
                });
            },
            pending: pendingWorkspaceSets,
            launches: workspaceSetLaunches,
            areaFor: (display, oneBased) => {
                const output = WorkspaceSets.namedScreen(screens, display);
                const desktop = desktops[oneBased - 1];
                return output && desktop ? Workspace.clientArea(Workspace.MaximizeArea, output, desktop) : null;
            },
            windows: windows,
        };
    }

    // A separate action from Apply: a script from before reviews would place every window a
    // review names. Answers a fresh request whose nonce its payload repeats, once: invoking the
    // action again for the same request adds no review.
    function reviewWorkspaceSetFromIpc() {
        if (going || String(wsReviewSettings.location || "") === "") {
            return;
        }
        const now = Date.now();
        wsReviewSettings.sync();
        const nonce = String(wsReviewSettings.value("Nonce", "") || "").trim();
        const rawPayload = wsReviewSettings.value("Payload", "");
        const plan = WorkspaceSets.parsePlan(typeof rawPayload === "string" ? rawPayload : "");
        if (!plan || nonce === "" || plan.nonce !== nonce || WorkspaceSets.isExpired(plan, now)
                || WorkspaceSets.reviewAnswered(workspaceSetReviews, nonce)) {
            return;
        }
        const review = WorkspaceSets.reviewSet(plan, wsReviewView(), now, WorkspaceSets.randomHex);
        // The helper stops waiting when the request expires and then removes it; an answer
        // written later would leave the request behind.
        if (!review || WorkspaceSets.isExpired(plan, Date.now())) {
            return;
        }
        workspaceSetLaunches = review.launches;
        workspaceSetReviews = WorkspaceSets.keepReview(workspaceSetReviews, review.session, now);
        wsReviewSettings.setValue("Reply", JSON.stringify(review.reply));
        wsReviewSettings.setValue("ReplyNonce", nonce);
        wsReviewSettings.sync();
    }

    // A retry can be the first observation of a launch too. Assess each fresh view once.
    function wsRetryView(plan) {
        const view = wsReviewView();
        view.assessment = WorkspaceSets.assessSet(plan, view, Date.now());
        workspaceSetLaunches = view.assessment.launches;
        return view;
    }

    function wsWindowByKey(key) {
        const stack = Workspace.stackingOrder || [];
        for (let i = 0; i < stack.length; ++i) {
            if (Tiling.alive(stack[i]) && String(stack[i].internalId) === key) {
                return stack[i];
            }
        }
        return null;
    }

    // Moves the one window a retry chose (WorkspaceSets.checkMove) into its slot, on the saved
    // display and desktop as they are: never another display or a new desktop, and no change to
    // tiling or to any other window. Returns {outcome, reason}: "moved" once the window is seen
    // in the slot, "requested" while its client has yet to follow, or "declined" with the reason,
    // before anything changes, when the display or desktop is gone or KWin does not say the
    // window may leave its display for the slot's.
    function wsRetryMove(w, rule, check) {
        const output = WorkspaceSets.namedScreen(Workspace.screens || [], check.display);
        const desktop = (Workspace.desktops || [])[check.desktop - 1];
        if (!output || !desktop) {
            return { outcome: "declined", reason: "unavailable" };
        }
        // Read live, as checkMove's view did: a window KWin does not say may leave its display
        // (or on no known display) goes to no other one, and nothing about it changes.
        const crossing = !w.output || String(w.output.name || "") !== check.display;
        if (crossing && w.moveableAcrossScreens !== true) {
            return { outcome: "declined", reason: "held" };
        }
        // As Open places a window: memory and automatic tiling leave the new geometry alone
        // while it settles, and one late resize by the client is put back.
        const key = String(w.internalId);
        const watch = watched[key];
        const now = Date.now();
        if (watch) {
            watch.settleSkip = true;
            watch.wsPlaced = true;
            watch.autotileOnSettle = false;
            watch.quietUntil = now + quietMillis;
            watch.wsGuardRect = check.rect;
            watch.wsGuardUntil = now + quietMillis;
            watch.wsGuardReapplied = false;
        }
        w.desktops = [desktop];
        if (w.output !== output && typeof Workspace.sendClientToScreen === "function") {
            Workspace.sendClientToScreen(w, output);
        }
        if (w.maximizeMode !== 0 && typeof w.setMaximize === "function") {
            w.setMaximize(false, false);
        }
        w.frameGeometry = Qt.rect(check.rect.x, check.rect.y, check.rect.width, check.rect.height);
        const view = wsReviewView();
        const seen = view.windows.find(v => v.key === key);
        const placed = seen && WorkspaceSets.isPlacedAt(seen, rule, check.display, view);
        return { outcome: placed ? "moved" : "requested", reason: "" };
    }

    // A fourth action: a script with reviews alone ignores a retry. Carries out only the moves
    // and launches chosen from a live review of the same set, each checked against the windows
    // as they are just before it, and answers each request once and only while it is unexpired,
    // so the helper launches only what an answer it read in time approves.
    function retryWorkspaceSetFromIpc() {
        if (going || String(wsRetrySettings.location || "") === "") {
            return;
        }
        const now = Date.now();
        wsRetrySettings.sync();
        const nonce = String(wsRetrySettings.value("Nonce", "") || "").trim();
        const rawPayload = wsRetrySettings.value("Payload", "");
        const request = WorkspaceSets.parseRetry(typeof rawPayload === "string" ? rawPayload : "");
        if (!request || nonce === "" || request.plan.nonce !== nonce || WorkspaceSets.isExpired(request.plan, now)
                || WorkspaceSets.reviewAnswered(workspaceSetRetries, nonce)) {
            return;
        }
        // Remembered before anything happens, as reviews are: invoking the action again for
        // this request changes nothing more.
        workspaceSetRetries = WorkspaceSets.keepReview(workspaceSetRetries,
                                                       { nonce: nonce, expiresAtMs: request.plan.expiresAtMs }, now);
        workspaceSetLaunches = WorkspaceSets.keepLaunches(workspaceSetLaunches, now);
        const plan = request.plan;
        const found = WorkspaceSets.retrySession(workspaceSetReviews, request, now);
        // A choice made after the helper stopped waiting would be one it never hears of, and one
        // made after the review expired one it no longer stands for.
        const refusal = () => {
            const at = Date.now();
            return found.reason
                || (WorkspaceSets.isExpired(plan, at) || !(found.session.expiresAtMs > at) ? "expired" : "");
        };
        const results = [];
        for (const move of request.moves) {
            let reason = refusal();
            let outcome = "declined";
            if (reason === "") {
                const check = WorkspaceSets.checkMove(found.session, plan, wsRetryView(plan), move, Date.now());
                // Reading the windows can take a while: the request must still be current after.
                reason = check.reason || refusal();
                const w = reason === "" ? wsWindowByKey(check.key) : null;
                if (w) {
                    const done = wsRetryMove(w, plan.rules[move.index], check);
                    outcome = done.outcome;
                    reason = done.reason;
                } else if (reason === "") {
                    reason = "window-gone";
                }
            }
            results.push({ index: move.index, action: "move", outcome: reason === "" ? outcome : "declined",
                           reason: reason === "" ? null : reason });
        }
        const approved = [];
        for (const index of request.launches) {
            let reason = refusal();
            if (reason === "") {
                const view = wsRetryView(plan);
                reason = WorkspaceSets.checkLaunch(found.session, plan, view, index,
                                                   Date.now(), approved.length).reason || refusal();
                if (reason === "") {
                    approved.push({ index: index, view: view });
                }
            }
            results.push({ index: index, action: "launch", outcome: reason === "" ? "approved" : "declined",
                           reason: reason === "" ? null : reason });
        }
        // Use the checked snapshots. Reading every window again could outlast the
        // request or treat a new arrival as a window known before the approval.
        let launches = workspaceSetLaunches;
        for (const approval of approved) {
            launches = WorkspaceSets.holdLaunch(launches, plan, approval.index, approval.view, Date.now());
        }
        const reply = JSON.stringify({ results: results });
        // Publish neither the reply nor the new holds after the request expires.
        if (WorkspaceSets.isExpired(plan, Date.now())) {
            return;
        }
        workspaceSetLaunches = launches;
        wsRetrySettings.setValue("Reply", reply);
        wsRetrySettings.setValue("ReplyNonce", nonce);
        wsRetrySettings.sync();
    }

    function captureWorkspaceSetToIpc() {
        if (going) {
            return;
        }
        wsCaptureSettings.sync();
        const nonce = String(wsCaptureSettings.value("RequestNonce", "") || "").trim();
        if (nonce === "") {
            return;
        }
        const captured = WorkspaceSets.captureWindows(
            Workspace.stackingOrder,
            w => Workspace.clientArea(Workspace.MaximizeArea, w),
            w => root.wsDesktopIndexFor(w),
            String(Workspace.currentActivity || "")
        );
        wsCaptureSettings.setValue("ResponseNonce", nonce);
        wsCaptureSettings.setValue("Payload", JSON.stringify({ apps: captured }));
        wsCaptureSettings.sync();
    }

    function desktopLayout(desktopId: string): string {
        const saved = layoutSettings.value(desktopId, "");
        return Tiling.isDesktopLayout(saved) ? saved : "floating";
    }

    function requestLayoutFileCleanup(liveIds: var, deleteKeys: var): void {
        if (going || nativeRefused) {
            return;
        }
        const scriptText = "try {\n"
            + "  var c = ConfigFile('plasmafusion-layouts.ini', 'DesktopLayouts');\n"
            + "  var live = " + JSON.stringify(liveIds || null) + ";\n"
            + "  var del = " + JSON.stringify(deleteKeys || []) + ";\n"
            + "  for (var i = 0; i < del.length; ++i) {\n"
            + "    var dk = String(del[i]);\n"
            + "    var dv = String(c.readEntry(dk) || '');\n"
            + "    if (dv === '' || dv === 'floating') { c.deleteEntry(dk); }\n"
            + "  }\n"
            + "  if (live !== null) {\n"
            + "    var ks = typeof c.keyList === 'function' ? c.keyList() : (c.keyList || []);\n"
            + "    for (var j = 0; j < ks.length; ++j) {\n"
            + "      var k = String(ks[j]);\n"
            + "      var v = String(c.readEntry(k) || '');\n"
            + "      if (live.indexOf(k) < 0 || v === '' || v === 'floating') { c.deleteEntry(k); }\n"
            + "    }\n"
            + "  }\n"
            + "} catch (e) {}\n";
        layoutPruneStartedRevision = layoutWriteRevision;
        layoutPruneCall.arguments = [scriptText];
        layoutPruneCall.call();
    }

    function setDesktopLayout(desktopId: string, mode: string): void {
        if (desktopLayout(desktopId) !== mode) {
            // An output with no new frames can still settle a previous toggle later.
            for (const batch of Object.values(tiler.workspaceDwindleBatches)) {
                if (batch.osd?.tilingEvent && String(batch.view.desktop?.id) === desktopId) {
                    tiler.cancelShortcutOsd(batch.osd);
                }
            }
            layoutWriteRevision += 1;
            if (mode === "floating") {
                // Avoid writing explicit "=floating" defaults: clear locally and delete the
                // entry from plasmafusion-layouts.ini via plasmashell ConfigFile.
                layoutSettings.setValue(desktopId, "");
                layoutSettings.sync();
                delete writtenLayoutIds[desktopId];
                requestLayoutFileCleanup(null, [desktopId]);
            } else {
                layoutSettings.setValue(desktopId, mode);
                layoutSettings.sync();
                writtenLayoutIds[desktopId] = mode;
            }
            layoutProvider.revision += 1;
        }
    }

    function handleDesktopsChanged(): void {
        if (going) {
            return;
        }
        const liveList = Workspace.desktops || [];
        const liveSet = Object.create(null);
        const defaultMode = defaultWorkspaceLayout();
        for (let i = 0; i < liveList.length; ++i) {
            const d = liveList[i];
            if (!d || d.id === undefined || d.id === null) {
                continue;
            }
            const id = String(d.id);
            liveSet[id] = true;
            if (!knownDesktopIds[id]) {
                knownDesktopIds[id] = true;
                if (defaultMode !== "floating" && desktopLayout(id) === "floating") {
                    setDesktopLayout(id, defaultMode);
                }
            }
        }
        let removedAny = false;
        for (const id of Object.keys(knownDesktopIds)) {
            if (!liveSet[id]) {
                removedAny = true;
                break;
            }
        }
        if (removedAny) {
            pruneLayoutsTimer.restart();
        }
    }

    function pruneDeadDesktopLayouts(): void {
        if (going) {
            return;
        }
        const liveList = Workspace.desktops || [];
        if (liveList.length === 0) {
            return;
        }
        const liveIds = [];
        const liveSet = Object.create(null);
        for (let i = 0; i < liveList.length; ++i) {
            const d = liveList[i];
            if (d && d.id !== undefined && d.id !== null) {
                const id = String(d.id);
                liveIds.push(id);
                liveSet[id] = true;
            }
        }
        const deadIds = [];
        for (const id of Object.keys(knownDesktopIds)) {
            if (!liveSet[id]) {
                delete knownDesktopIds[id];
                delete tiler.lastTiledModeByDesktop[id];
                if (writtenLayoutIds[id] || desktopLayout(id) !== "floating") {
                    layoutSettings.setValue(id, "");
                    delete writtenLayoutIds[id];
                    deadIds.push(id);
                }
            }
        }
        if (deadIds.length > 0) {
            layoutWriteRevision += 1;
            layoutSettings.sync();
        }
        requestLayoutFileCleanup(liveIds, deadIds);
    }

    function log(message) {
        console.info("plasmafusion-placement: " + message);
    }

    // ---------------------------------------------------------------- settings

    function setting(key, fallback) {
        // The KWin object is a property of the script's own context, which KWin tears down
        // first when it unloads the script; reading it from the script's teardown crashes the
        // compositor (see going).
        if (going) {
            return fallback;
        }
        const value = KWin.readConfig(key, fallback);
        if (typeof fallback === "boolean") {
            return value === true || value === "true";
        }
        return value === undefined || value === null ? fallback : String(value);
    }
    function rememberSize() {
        return setting("RememberSize", true);
    }
    function ignoreList() {
        return setting("IgnoreApps", "");
    }
    // The tiler's settings: the keys are flat (no group) because KWin.readConfig reads the
    // script's own kwinrc group and nothing below it - a KConfigXT <group> would write the
    // KCM's values where readConfig cannot see them.
    function tilingMasterFraction() {
        return parseFloat(setting("MasterFraction", 0.5));
    }
    function tilingStackGap() {
        return parseInt(setting("StackGap", 8));
    }
    function tilingSmartGaps() {
        return setting("SmartGaps", false);
    }
    function defaultWorkspaceLayout() {
        const raw = String(setting("DefaultWorkspaceLayout", "floating")).trim().toLowerCase();
        if (raw === "1" || raw === "master-stack") {
            return "master-stack";
        }
        if (raw === "2" || raw === "dwindle") {
            return "dwindle";
        }
        if ((raw === "3" || raw === "columns") && tiler.canPlaceWorkspaceDwindle) {
            return "columns";
        }
        return "floating";
    }
    function layoutSwitchOsd() {
        return setting("LayoutSwitchOsd", true);
    }
    function autoFloatList() {
        return setting("AutoFloatApps", "");
    }
    function autoFloatedWindow(w) {
        return Tiling.matchesAppList(
            Placement.identities(String(w.resourceClass || ""), String(w.desktopFileName || "")),
            autoFloatList());
    }
    function reloadSettings() {
        if (going) {
            return;
        }
        tiler.onConfigChanged();
    }

    // ---------------------------------------------------------------- the memory writer
    // The compositor's placement writer (docs/NATIVE-TILING-CONTRACT.md): typed native calls
    // replace the legacy plasmashell D-Bus file transport. The writer's own C++ methods are not
    // callable from QML (its QUuid tokens and struct arguments do not cross that boundary), so
    // every call goes through Workspace.transientTiling(), the facade the fork exposes for the
    // provider side (fork PRs #17-#19). The token is opaque text to QML; the writer validates
    // every submission natively. On a KWin without the facade (stock or older forks) the script
    // falls back to the legacy transport below.

    property bool nativeWriter: false
    property bool nativeRefused: false // registration refused: no legacy fallback
    property var api: null // the transientTiling() facade
    property string providerToken: ""
    property int writerRevision: 0
    // app id -> the last event sequence submitted for it: the writer orders a key's events
    // globally, so every window of one app draws from the same counter.
    property var eventSequences: ({})
    // window internalId -> the app id the writer holds the window under (one key per window
    // for the window's whole lifetime; the writer refuses a second trackWindow). false marks a
    // binding the writer holds under another key (an identity that changed across a reload):
    // the window is never recorded natively again.
    property var trackedKeys: ({})

    // TransientPlacementWriter::Result, in its enum order (the type itself is not a QML enum):
    // OutdatedEvent is not a policy decision but the reload signal the sequence catch-up
    // handles; the three outcomes that are the writer's own policy decisions follow.
    readonly property var writerResult: ({ "Accepted": 0, "OutdatedEvent": 5,
                                            "Deferred": 10, "Suppressed": 11 })

    function detectNativeWriter() {
        try {
            nativeWriter = typeof Workspace.transientTiling === "function";
        } catch (e) {
            nativeWriter = false;
        }
        if (!nativeWriter) {
            log("no native placement writer; using the legacy transport");
        }
        return nativeWriter;
    }

    function registerWithWriter() {
        if (!nativeWriter || api) {
            return;
        }
        api = Workspace.transientTiling();
        if (!api) {
            // The facade exists (the detection saw the function) but answers nothing: a broken
            // compositor side. The retired legacy transport must not write behind the sole
            // native writer, so the session runs without the memory, like a refused provider.
            log("the native facade did not answer; the memory stays disabled this session");
            nativeWriter = false;
            nativeRefused = true;
            return;
        }
        providerToken = String(api.registerProvider(root));
        if (Placement.providerRefused(providerToken)) {
            // A native session must not bypass the sole native writer: the memory stays
            // disabled rather than falling back to a transport the contract retires.
            log("the writer refused the provider registration; the memory stays disabled this session");
            nativeWriter = false;
            api = null;
            nativeRefused = true;
            // The refusal's text is no token: keep none, so providerToken stays empty for
            // every session that has no accepted registration.
            providerToken = "";
            return;
        }
        log("registered as the placement provider");
    }

    // Bind the window to the writer under its app id (Placement.trackingDecision): a window
    // that opens before its identity is usable (no desktop file and no class yet) is bound at
    // its first record instead, and an identity that changed after the binding is never
    // rebound - the writer would file every later record under the app the window no longer is.
    function trackWithWriter(w) {
        if (!nativeWriter || !api || !w) {
            return;
        }
        const id = String(w.internalId);
        const key = appIdOf(w);
        const decision = Placement.trackingDecision(trackedKeys[id], key);
        if (decision === "track") {
            if (api.trackWindow(w, key)) {
                trackedKeys[id] = key;
                return;
            }
            // The refusal cannot be told apart on its own, so the writer is asked which key it
            // holds the window under (windowBinding, fork PR #20): a record files under the
            // binding's key, never under a key the caller passes, so writing on an assumed key
            // after an identity changed across a reload would overwrite that app's entry where
            // no comparison could detect or undo it.
            if (typeof api.windowBinding !== "function") {
                // An older fork's facade has no question to ask: the record stays in the
                // session cache rather than being filed under an assumed key.
                trackedKeys[id] = false;
                log("the writer refused the track for " + key + " and cannot be asked for its binding; it is not recorded natively");
                return;
            }
            const outcome = Placement.refusedBindingDecision(String(api.windowBinding(w)), key);
            if (outcome === "confirmed") {
                // The reload case: the binding an earlier incarnation of this script left is
                // the one to keep writing through.
                trackedKeys[id] = key;
            } else if (outcome === "changed") {
                trackedKeys[id] = false;
                log("the writer holds this window of " + key + " under an earlier key; it is not recorded natively");
            }
            // "retry": the writer was busy and holds nothing - the next record tries the track
            // again, and until then the record lives in the session cache only.
        }
    }

    function recordWithWriter(w, frame) {
        if (!nativeWriter || !api || !w || providerToken === "") {
            return;
        }
        trackWithWriter(w);
        const key = appIdOf(w);
        if (trackedKeys[String(w.internalId)] !== key) {
            // The window has no identity yet, its identity changed after the writer bound it,
            // or the writer holds it under an earlier key (an identity that changed across a
            // script reload): a submission would be filed under the wrong key, so the record
            // lives in the session cache only.
            return;
        }
        const rect = Qt.rect(frame.x, frame.y, frame.width, frame.height);
        let seq = Placement.nextEventSequence(eventSequences, key);
        // The facade call: the provider incarnation token first (the writer rejects submissions
        // from retired incarnations), then the revision, the window, the already rounded
        // rectangle, the key's event sequence and the origin (0 = Manual).
        let result = api.record(providerToken, ++writerRevision, w, rect, seq, 0);
        // A reload left the writer holding this key's watermark (the writer outlives provider
        // incarnations, and its watermarks are not readable through the facade), so the
        // submission is rejected as outdated until the counter passes it. The same rectangle is
        // resubmitted with exponentially increasing sequences - they only have to be strictly
        // increasing - so the record that finally passes carries today's frame, not a lost one;
        // the bound keeps the sequence inside the facade's int and the loop short.
        while (result === writerResult.OutdatedEvent && seq < 0x40000000) {
            seq = Placement.caughtUpSequence(seq);
            result = api.record(providerToken, ++writerRevision, w, rect, seq, 0);
        }
        eventSequences[key] = seq;
        // Accepted, Deferred (an active reservation) and Suppressed (a restore watermark) are
        // the writer's decisions; anything else is a contract violation worth a line.
        if (result !== writerResult.Accepted && result !== writerResult.Deferred
                && result !== writerResult.Suppressed) {
            log("the writer refused a record for " + key + " (result " + result + ")");
        }
        // Reconcile the cache with the writer's decision: when the submission was suppressed or
        // deferred, the writer's entry for this key is the authority, not the in-memory cache
        // the policy just wrote.
        reconcileKeyWithWriter(key);
    }

    function reconcileKeyWithWriter(key) {
        if (!nativeWriter || !api || key === "") {
            return;
        }
        const snap = api.snapshot();
        if (!snap || !snap.entries) {
            return;
        }
        // Placement.reconciled adopts the writer's entry: a deferred same-key update only
        // becomes visible in the snapshot after its barrier ended, later than the cache's own
        // write, and a suppressed or deferred submission leaves the entry at the writer's
        // decision.
        apps = Placement.reconciled(apps, snap.entries, key);
    }

    function readFromWriter() {
        if (!nativeWriter || !api || loaded) {
            return;
        }
        const snap = api.snapshot();
        if (!snap) {
            // The writer may not be ready at script-load time; retry like the legacy path.
            if (readTries < 10) {
                readTries++;
                readRetry.start();
            } else {
                log("the native writer did not answer; this session runs without the window memory");
            }
            return;
        }
        const entries = snap.entries;
        const out = {};
        for (const key in entries) {
            const r = entries[key];
            out[key] = { x: r.x, y: r.y, width: r.width, height: r.height };
        }
        apps = out;
        loaded = true;
        log("memory loaded from the native writer: " + Object.keys(apps).length + " app(s)");
    }

    // ---------------------------------------------------------------- the legacy transport
    // Used when the session's KWin does not expose the placement writer (stock or older forks).

    function readScript() {
        return "var out = '';\n"
            + "try {\n"
            + "    var c = ConfigFile('" + memoryFile + "', '" + memoryGroup + "');\n"
            + "    var v = c.readEntry('" + memoryKey + "');\n"
            + "    if (typeof v === 'string') { out = v; }\n"
            + "} catch (e) {}\n"
            + "print(out);";
    }

    function writeScript(text) {
        return "var c = ConfigFile('" + memoryFile + "', '" + memoryGroup + "');\n"
            + "c.writeEntry('" + memoryKey + "', " + JSON.stringify(text) + ");";
    }

    function read() {
        if (loaded || nativeRefused) {
            return;
        }
        if (nativeWriter) {
            readFromWriter();
            return;
        }
        readTries++;
        readCall.arguments = [readScript()];
        readCall.call();
    }

    function readDone(text) {
        if (loaded) {
            return;
        }
        apps = Placement.parse(text);
        loaded = true;
        log("memory loaded: " + Object.keys(apps).length + " app(s)");
    }

    DBusCall {
        id: readCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
        onFinished: returnValue => root.readDone(returnValue.length > 0 ? String(returnValue[0]) : "")
        onFailed: {
            if (root.readTries < 10) {
                readRetry.start();
            } else {
                root.log("plasmashell did not answer; this session runs without the window memory");
            }
        }
    }

    Timer {
        id: readRetry
        interval: 2000
        onTriggered: root.read()
    }

    function write() {
        if (!loaded || sending || sentRevision === revision) {
            return;
        }
        if (nativeWriter) {
            sentRevision = revision;
            return;
        }
        sending = true;
        sendingRevision = revision;
        writeCall.arguments = [writeScript(Placement.serialize(apps))];
        writeCall.call();
    }

    DBusCall {
        id: writeCall
        service: "org.kde.plasmashell"
        path: "/PlasmaShell"
        dbusInterface: "org.kde.PlasmaShell"
        method: "evaluateScript"
        onFinished: {
            root.sending = false;
            root.sentRevision = root.sendingRevision;
            if (root.revision !== root.sentRevision) {
                flush.interval = 2000;
                flush.restart();
            }
        }
        onFailed: {
            root.sending = false;
            root.log("the memory file could not be written (plasmashell down?); trying again shortly");
            flush.interval = 15000;
            flush.restart();
        }
    }

    Timer {
        id: flush
        interval: 2000
        onTriggered: root.write()
    }

    // The tiler's two retries (tiler.settleStep, tiler.retryStart): their pacing and bounds.
    // A client answers a configure within a frame or two; three seconds of settle attempts
    // and four tenths of a second of admission attempts cover a busy one.
    // How long after a float restore the answer to the cell the window had last been given
    // is still taken back (tiler.returnFromStaleCell).
    property int staleCellMillis: 5000
    property int settleRetryMillis: 100
    property int settleRetryLimit: 30
    property int admitRetryMillis: 50
    property int admitRetryLimit: 8

    Timer {
        id: settleRetry
        interval: root.settleRetryMillis
        onTriggered: tiler.settleStep()
    }

    Timer {
        id: admitRetry
        interval: root.admitRetryMillis
        onTriggered: tiler.retryStart()
    }

    Timer {
        id: workspaceAddRetry
        interval: root.admitRetryMillis
        onTriggered: tiler.retryWorkspaceAdds()
    }

    Timer {
        id: autotileSettleRetry
        interval: 200
        onTriggered: tiler.retryUnsettledAutotile()
    }

    Timer {
        id: preferredWidthRetry
        property var owner: null
        onTriggered: {
            if (tiler.session === owner) {
                tiler.relayout();
            }
            if (!running) {
                owner = null;
            }
        }
    }

    function changed() {
        revision++;
        if (!nativeWriter && !sending) {
            flush.interval = 2000;
            flush.restart();
        }
    }

    // ---------------------------------------------------------------- windows

    // internalId -> {w, onGeometry, onAboutToMaximize, onMaximized, quietUntil, settleSkip, held,
    // maximizeRequested}: every ordinary window under watch.
    property var watched: ({})
    // Windows whose settling pass is still due (compared by identity).
    property var settling: []

    // The window's state for the pure rules. entry: its watch entry, which carries the maximize
    // mode KWin asked for (Placement.maximized); without one the mode taken alone counts.
    function stateOf(w, entry) {
        return {
            normal: w.normalWindow,
            transient: w.transient,
            modal: w.modal,
            fullScreen: w.fullScreen,
            tiled: !!w.tile,
            minimized: w.minimized,
            maximizeMode: w.maximizeMode,
            maximizeRequested: entry ? entry.maximizeRequested : undefined,
            movable: w.moveable,
            resizable: w.resizeable,
            skipTaskbar: Boolean(w.skipTaskbar),
            skipSwitcher: Boolean(w.skipSwitcher)
        };
    }

    function frameRect(w) {
        const g = w.frameGeometry;
        return { x: g.x, y: g.y, width: g.width, height: g.height };
    }

    // The geometry KWin last asked the window to take, or null on a KWin without the property
    // (Placement.settled).
    function requestedRect(w) {
        const g = w.requestedGeometry;
        return g ? { x: g.x, y: g.y, width: g.width, height: g.height } : null;
    }

    function appIdOf(w) {
        return Placement.appId(
            String(w.resourceClass || ""),
            String(w.desktopFileName || ""),
            String(w.resourceName || "")
        );
    }

    // IgnoreApps is matched against the app id and the window class (Placement.identities).
    function ignoredWindow(w) {
        return Placement.ignored(
            Placement.identities(
                String(w.resourceClass || ""),
                String(w.desktopFileName || ""),
                String(w.resourceName || "")
            ),
            ignoreList()
        );
    }

    function screenRects() {
        const out = [];
        const screens = Workspace.screens;
        for (let i = 0; i < screens.length; ++i) {
            const g = screens[i].geometry;
            out.push({ x: g.x, y: g.y, width: g.width, height: g.height });
        }
        return out;
    }

    // The desktop and activity views the pure guard takes (Placement.sameDesktop/sameActivity).
    function desktopView(w) {
        return { allDesktops: w.onAllDesktops, desktops: w.desktops };
    }
    function activityView(w) {
        return { activities: w.activities };
    }

    // The open windows of the same app on the same desktop and activity (the stack guard's input).
    function siblings(id, w) {
        const out = [];
        const windows = Workspace.stackingOrder;
        for (let i = 0; i < windows.length; ++i) {
            const o = windows[i];
            if (o === w || !Tiling.alive(o) || !o.normalWindow || appIdOf(o) !== id) {
                continue;
            }
            if (!Placement.sameDesktop(desktopView(w), desktopView(o)) || !Placement.sameActivity(activityView(w), activityView(o))) {
                continue;
            }
            // A window the tiler holds at an automatic rectangle counts where it floats: that
            // is where it returns, and a new window of the app restored onto that spot would
            // end up exactly under it (a second window of the master's app ends the session,
            // and the master goes back to the app's remembered place).
            out.push(tiler.floatOf(o) || frameRect(o));
        }
        return out;
    }

    // The callers decide whether the window may still be read: the close path records a window KWin
    // already marked deleted (its geometry and state stay readable for the close animation).
    function record(w, id, floatRect) {
        if (!loaded || !w) {
            return;
        }
        if (tiler.workspaceDwindleOwns(w) || tiler.hasPendingWorkspaceRestore(w)) {
            return;
        }
        // The tiler's membership decision comes before the memory's policies: a stack window
        // the user moved or resized by hand has just left the session (the master has its own
        // native teardown for that) - the tiler never fights the user for a cell, the move is
        // the window's new floating placement, and the untoggle cannot write the saved float
        // over it - and that is as true for a window the memory ignores (IgnoreApps) as for
        // one it records: a later relayout would otherwise put an ignored member back in its
        // cell and the untoggle would overwrite its move. The tiler's own writes never read
        // as this hand: they run under placing, and they land on the cell the layout assigned,
        // to the output's pixel (the synchronous write and the client's late commit of it
        // alike; Tiling.isOwnCell). A settle pass carrying the saved float can run before
        // the client commits its cell, when the old frame says nothing about a manual move.
        if (!floatRect && tiler.manualMoveOf(w)) {
            tiler.detachManual(w);
            log("tiling: a member was moved by hand; it floats");
        }
        // A master a native teardown released stands at its tile's size, or is on its way
        // back to its float, until the native layer has settled its record: nothing of it is
        // a floating placement yet. Its geometry changed, so the settle is asked again; the
        // place it settles at is recorded then (tiler.settleStep).
        if (tiler.holds(w)) {
            tiler.settleSoon(w);
            return;
        }
        // A cell the tiler has taken back is no floating placement for as long as the window
        // stands on it, whenever it is read: in the quiet second or after it, by a geometry
        // change, the settle pass or the window's close (tiler.onStaleCell).
        if (tiler.onStaleCell(w)) {
            return;
        }
        // A settle pass remembering a managed window's float: the rectangle is the saved
        // float, not the cell the window sits at (invariant 7 keeps the cell out of the
        // memory), and it is not a live frame a pending configure could still change - the
        // settled() question does not apply to it. The memory's ignore policy still decides
        // whether anything is recorded at all: an ignored app's window joins the stack like
        // any other (the tiler ignores the list), but its float must not reach the memory
        // either - the policy that nothing of an ignored app is recorded survives the tiler.
        if (floatRect) {
            if (ignoredWindow(w)) {
                return;
            }
            if (Placement.eligible(stateOf(w, watched[String(w.internalId)]))) {
                if (Placement.remember(apps, id, floatRect)) {
                    changed();
                }
                const submission = Placement.valid(floatRect);
                if (submission) {
                    recordWithWriter(w, submission);
                }
            }
            return;
        }
        if (ignoredWindow(w)) {
            return;
        }
        // The tiler's managed windows are not the user's floating placement (invariant 7). The
        // window being admitted is one already: the native admission can land it on the tile
        // before admitTile returns, the session is not active until then, and a record at that
        // moment would put the tile into the memory and move the provider's revision under the
        // admission, which the native layer answers by superseding it and holding the window.
        if (tiler.admitting === w || (tiler.session.active && (w === tiler.session.master || tiler.manages(w)))) {
            return;
        }
        if (!Placement.eligible(stateOf(w, watched[String(w.internalId)]))) {
            return;
        }
        // A frame the client has not brought up to KWin's request yet is not the window's place
        // (the late tile-sized commit after an untile); the change that settles it records it.
        const frame = frameRect(w);
        if (!Placement.settled(requestedRect(w), frame)) {
            return;
        }
        if (Placement.remember(apps, id, frame)) {
            changed();
        }
        // The writer's contract takes an already rounded rectangle within the size limits: a
        // frame it could not represent (fractional on a scaled output) is not submitted.
        const submission = Placement.valid(frame);
        if (submission) {
            recordWithWriter(w, submission);
        }
    }

    // Whether another window of the app is open, on any desktop: the native key is the app's,
    // for all of its windows.
    function hasOtherWindow(id, w) {
        for (const key in watched) {
            const o = watched[key].w;
            if (o !== w && Tiling.alive(o) && (appIdOf(o) === id || trackedKeys[key] === id)) {
                return true;
            }
        }
        return false;
    }

    // Before a native admission: the window's floating frame becomes the app's remembered
    // place, by the memory's ordinary record and under its rules. The native layer admits a
    // window only from the place the memory has for its app (NATIVE-TILING-CONTRACT.md, the
    // admission's steps 2 and 3), and the two differ whenever the app's last record was
    // another window's. On hardware the master's app had opened a second window, that window
    // was closed where it stood, and every later toggle on the master was refused (8) until
    // the master moved. A toggle is the user's choice of this window, so its place is the
    // app's from then on. Automatic admission checks the settled float even in the quiet
    // second. Another window sharing the key prevents admission and leaves the memory alone.
    function recordForAdmission(w, automatic) {
        const entry = watched[String(w.internalId)];
        const id = appIdOf(w);
        if (!entry || !loaded || id === "" || entry.held || hasOtherWindow(id, w)
                || (Date.now() < entry.quietUntil && !automatic)) {
            return;
        }
        reconcileKeyWithWriter(id);
        const frame = Placement.valid(frameRect(w));
        if (!frame || Placement.same(apps[id], frame)) {
            return;
        }
        record(w, id);
    }

    // A geometry change the memory was told about (never during the quiet window after a restore;
    // the settling pass reads the window then instead).
    function geometryChanged(key) {
        const entry = watched[key];
        if (!entry || !Tiling.alive(entry.w)) {
            return;
        }
        // Guard one late initial Wayland configure resize (Firefox/Chromium) inside the quiet
        // window after a Workspace Set placement without fighting user drag/resize.
        if (entry.dragging || entry.w.move || entry.w.resize) {
            entry.wsPlaced = false;
            entry.wsGuardRect = null;
        }
        if (entry.wsGuardRect) {
            const now = Date.now();
            if (now >= entry.wsGuardUntil) {
                entry.wsGuardRect = null;
            } else if (!entry.wsGuardReapplied) {
                const cur = frameRect(entry.w);
                const g = entry.wsGuardRect;
                if (Math.abs(cur.x - g.x) > 4 || Math.abs(cur.y - g.y) > 4
                        || Math.abs(cur.width - g.width) > 4 || Math.abs(cur.height - g.height) > 4) {
                    entry.wsGuardReapplied = true;
                    entry.settleSkip = true;
                    entry.quietUntil = Math.max(entry.quietUntil, now + quietMillis);
                    entry.w.frameGeometry = Qt.rect(g.x, g.y, g.width, g.height);
                    return;
                }
            }
        }
        // The late answer to a cell the tiler took back is neither the window's place nor the
        // end of its way: its float is asked for again (tiler.returnFromStaleCell), in the
        // quiet second or not.
        const awaitingFloat = entry.autotileOnSettle || tiler.returning[key];
        if (tiler.returnFromStaleCell(entry.w)) {
            return;
        }
        if (tiler.maybeDetachExternalWorkspaceMove(entry)) {
            return;
        }
        if (awaitingFloat && tiler.canResizeWidth
                && Placement.settled(requestedRect(entry.w), frameRect(entry.w))) {
            entry.autotileOnSettle = false;
            const target = entry.autotileTarget || null;
            entry.autotileTarget = null;
            entry.autotileSettleTries = 0;
            Qt.callLater(tiler.reconcilePreferred, target);
        }
        if (!loaded || entry.wsPlaced || Date.now() < entry.quietUntil) {
            return;
        }
        record(entry.w, appIdOf(entry.w));
    }

    function windowOpened(w, restoreAllowed) {
        const key = String(w.internalId);
        if (watched[key]) {
            return;
        }
        const id = appIdOf(w);
        // held: KWin holds the window in place (a forced-position rule), taken now because an X11
        // window's rules are already dropped when it closes.
        // maximizeRequested: the maximize mode KWin asked for, mirrored from maximizedAboutToChange
        // (Placement.requestedMode); the mode taken to begin with. It is not reset from the mode
        // taken: with two requests in flight (a restore, then a maximize) a client that answers
        // them one by one takes the restore first, and the mirror must still say maximized when the
        // maximized frame follows. Only a signal without a usable mode (-1) is settled by
        // maximizedChanged.
        const entry = {
            w: w, quietUntil: 0, settleSkip: false, wsPlaced: false, dragging: false,
            held: w.moveable === false,
            maximizeRequested: w.maximizeMode, autotileOnSettle: restoreAllowed && tiler.canResizeWidth
        };
        const onGeometry = function () {
            tiler.observeMasterWidth(entry);
            tiler.workAreaMayHaveMoved();
            root.geometryChanged(key);
        };
        entry.onGeometry = onGeometry;
        w.frameGeometryChanged.connect(onGeometry);
        const onAboutToMaximize = function (mode) {
            entry.maximizeRequested = Placement.requestedMode(mode);
        };
        // The mode is taken: a restore leaves the window floating at a frame the commit brought
        // before this signal, so the state that settled it records that frame (never during the
        // quiet second, like any geometry change).
        const onMaximized = function () {
            if (entry.maximizeRequested === -1) {
                entry.maximizeRequested = w.maximizeMode;
            }
            onGeometry();
            if (tiler.canResizeWidth) {
                tiler.workspaceWindowContextChanged(w);
            }
        };
        entry.onAboutToMaximize = onAboutToMaximize;
        entry.onMaximized = onMaximized;
        // Both signals exist on every KWin this script runs on (6.7 and later), so unlike
        // requestedGeometryChanged they are connected without a check.
        w.maximizedAboutToChange.connect(onAboutToMaximize);
        w.maximizedChanged.connect(onMaximized);
        // A KWin with requestedGeometry: the request can catch up with the frame without a frame
        // change (a commit that answers the last configure at the size already shown).
        if (w.requestedGeometryChanged) {
            w.requestedGeometryChanged.connect(onGeometry);
            entry.onRequested = true;
        }
        if (tiler.canResizeWidth) {
            entry.onFullScreen = () => {
                tiler.observeMasterWidth(entry);
                tiler.workspaceWindowContextChanged(w);
            };
            w.fullScreenChanged.connect(entry.onFullScreen);
            entry.onOutput = () => {
                tiler.workspaceWindowContextChanged(w);
                if (entry.unfitTarget) {
                    entry.autotileOnSettle = true;
                    Qt.callLater(tiler.reconcilePreferred);
                }
            };
            w.outputChanged.connect(entry.onOutput);
            if (w.desktopsChanged) {
                entry.onDesktops = () => tiler.workspaceWindowContextChanged(w);
                w.desktopsChanged.connect(entry.onDesktops);
            }
            if (w.keepAboveChanged) {
                entry.onKeepAbove = () => tiler.workspaceWindowContextChanged(w);
                w.keepAboveChanged.connect(entry.onKeepAbove);
            }
            if (w.activitiesChanged) {
                entry.onActivities = () => tiler.workspaceWindowContextChanged(w);
                w.activitiesChanged.connect(entry.onActivities);
            }
            if (w.tileChanged) {
                entry.onTile = () => tiler.workspaceWindowContextChanged(w);
                w.tileChanged.connect(entry.onTile);
            }
            if (w.skipTaskbarChanged) {
                entry.onSkipTaskbar = () => tiler.workspaceWindowContextChanged(w);
                w.skipTaskbarChanged.connect(entry.onSkipTaskbar);
            }
            if (w.skipSwitcherChanged) {
                entry.onSkipSwitcher = () => tiler.workspaceWindowContextChanged(w);
                w.skipSwitcherChanged.connect(entry.onSkipSwitcher);
            }
            if (w.minimizedChanged) {
                entry.onWorkspaceMinimized = () => {
                    if (root.going) {
                        return;
                    }
                    if (w.minimized) {
                        tiler.workspaceWindowContextChanged(w);
                    } else if (tiler.canPlaceWorkspaceDwindle) {
                        tiler.clearWorkspaceDeclinedWindow(String(w.internalId));
                        tiler.addWorkspaceDwindleWindow(w, null, false);
                    }
                };
                w.minimizedChanged.connect(entry.onWorkspaceMinimized);
            }
            if (w.transientRestorationCompleted) {
                entry.onRestored = () => {
                    // A native explicit restore bypasses untoggle(). A compositor-driven
                    // release instead goes through settleWindow and emits no such signal.
                    const owner = tiler.session;
                    if (owner.persistent && owner.master === w) {
                        tiler.manualFloats[key] = String(owner.desktop.id);
                    } else if (entry.detachedMaster) {
                        tiler.manualFloats[key] = entry.detachedMaster;
                    }
                    entry.detachedMaster = "";
                    Qt.callLater(tiler.reconcilePreferred);
                };
                w.transientRestorationCompleted.connect(entry.onRestored);
            }
        }
        if (w.interactiveMoveResizeStarted) {
            entry.onUserMove = () => {
                entry.dragging = true;
                entry.dragStartFrame = root.frameRect(w);
                entry.wsPlaced = false;
                entry.wsGuardRect = null;
                if (tiler.canResizeWidth && tiler.session.persistent && tiler.session.master === w) {
                    entry.userMoveSession = tiler.session;
                }
            };
            w.interactiveMoveResizeStarted.connect(entry.onUserMove);
            entry.onDragFinished = () => {
                entry.dragging = false;
                const startFrame = entry.dragStartFrame || null;
                entry.dragStartFrame = null;
                entry.wsPlaced = false;
                entry.wsGuardRect = null;
                if (tiler.canResizeWidth) {
                    const swapped = tiler.tryDragSwapWorkspaceWindow(w, startFrame);
                    if (!swapped) {
                        const curFrame = root.frameRect(w);
                        const noOpDrag = !!startFrame
                            && Math.abs(curFrame.x - startFrame.x) <= 2
                            && Math.abs(curFrame.y - startFrame.y) <= 2
                            && Math.abs(curFrame.width - startFrame.width) <= 2
                            && Math.abs(curFrame.height - startFrame.height) <= 2;
                        if (!noOpDrag) {
                            entry.autotileOnSettle = false;
                            entry.autotileTarget = null;
                            entry.autotileSettleTries = 0;
                            delete tiler.workspaceFloatingBaselines[key];
                            delete tiler.pendingWorkspaceAdds[key];
                            delete tiler.manualTiles[key];
                        }
                        tiler.detachManualWorkspaceWindow(w, startFrame);
                    }
                    if (entry.userMoveSession === tiler.session && !tiler.vacated()) {
                        entry.userMoveSession = null;
                    }
                    tiler.workAreaMayHaveMoved();
                }
            };
            w.interactiveMoveResizeFinished.connect(entry.onDragFinished);
        }
        watched[key] = entry;
        trackWithWriter(w);

        // Pending Named Workspace Set rules take precedence over single-app placement memory
        // and mark settleSkip + quietUntil so the slot geometry never overwrites normal memory.
        if (restoreAllowed && wsTryMatchWindow(w, entry)) {
            return;
        }

        const state = stateOf(w, entry);
        // The remembered floating placement, computed once: the tiler path saves it as the
        // window's float (the untoggle returns the app to its remembered spot, as the memory
        // would have placed it), the ordinary path applies it as before.
        let remembered = null;
        if (restoreAllowed && loaded && id !== "" && !ignoredWindow(w) && Placement.eligible(state)) {
            // A deferred same-key update (an active reservation held the key) only becomes
            // visible in the writer's snapshot after its barrier ended - later than the last
            // reconciliation. The writer's entry decides the restore, not a stale mirror.
            reconcileKeyWithWriter(id);
            const saved = apps[id];
            const current = frameRect(w);
            const screens = screenRects();
            const others = siblings(id, w);
            remembered = Placement.restoreFor(id, state, saved, screens, others, ignoreList(), rememberSize(), current);
        }
        // The stack gets the first chance at a new window on its workspace. If the window
        // cannot join, the ordinary restore still applies unless a newer request superseded
        // the stack placement.
        // Not a session whose master has left its tile: that session is over, only the
        // notice is still on its way (tiler.vacated), and its stack is about to go back.
        if (restoreAllowed && tiler.addWorkspaceDwindleWindow(w, remembered, true)) {
            return;
        }
        const declinedByWorkspace = restoreAllowed && tiler.workspaceDeclinedWindow(w);
        if (!declinedByWorkspace && tiler.session.active && !tiler.vacated() && tiler.managesDesktop(w) && tiler.addWindow(w, remembered)) {
            // Record the saved float for an enrolled member, or the newer geometry if
            // it superseded the stack request. Neither case needs the open restore.
            if (restoreAllowed) {
                settling.push(w);
                settle.restart();
            }
            return;
        }
        if (declinedByWorkspace) {
            entry.settleSkip = true;
            entry.quietUntil = Date.now() + quietMillis;
        } else if (remembered) {
            entry.quietUntil = Date.now() + quietMillis;
            w.frameGeometry = Qt.rect(remembered.x, remembered.y, remembered.width, remembered.height);
            log("restored " + id + " to " + remembered.x + "," + remembered.y + " " + remembered.width + "x" + remembered.height);
        } else if (remembered === null && restoreAllowed && loaded && id !== "" && !ignoredWindow(w) && Placement.eligible(state) && apps[id]) {
            // No place to restore to, but a record exists: another instance of the app may hold
            // the spot - its record stays, and this window's placement is not recorded as the new
            // one - neither by the settling pass nor by the window's own geometry changes while it
            // opens (the quiet second, as after a restore); the user's later moves are. (When the
            // spot itself is unusable - off a screen - the settle pass heals the record to where
            // KWin placed it.)
            const saved = apps[id];
            const current = frameRect(w);
            const screens = screenRects();
            const others = siblings(id, w);
            const finalRect = Placement.restoreRect(saved, current, Placement.restoreSize(state, rememberSize()));
            if (Placement.onScreen(finalRect, screens) && Placement.collides(finalRect, others)) {
                entry.settleSkip = true;
                entry.quietUntil = Date.now() + quietMillis;
            }
        }
        // An adopted window is not settled: the user has not touched it, and recording every open
        // window when the script loads would replace the records they left (the last window of an
        // app in stacking order winning). Its moves and its close record it.
        if (restoreAllowed) {
            settling.push(w);
            settle.restart();
            if (tiler.canResizeWidth) {
                Qt.callLater(tiler.reconcilePreferred);
            }
        }
    }

    // Every handler the entry put on its window (the close path and the teardown).
    function disconnectHandlers(entry) {
        const w = entry.w;
        if (!w) {
            return;
        }
        if (entry.onGeometry) {
            w.frameGeometryChanged.disconnect(entry.onGeometry);
            if (entry.onRequested) {
                w.requestedGeometryChanged.disconnect(entry.onGeometry);
            }
        }
        if (entry.onAboutToMaximize) {
            w.maximizedAboutToChange.disconnect(entry.onAboutToMaximize);
        }
        if (entry.onMaximized) {
            w.maximizedChanged.disconnect(entry.onMaximized);
        }
        if (entry.onFullScreen) {
            w.fullScreenChanged.disconnect(entry.onFullScreen);
            w.outputChanged.disconnect(entry.onOutput);
        }
        if (entry.onDesktops) {
            w.desktopsChanged.disconnect(entry.onDesktops);
        }
        if (entry.onKeepAbove) {
            w.keepAboveChanged.disconnect(entry.onKeepAbove);
        }
        if (entry.onActivities) {
            w.activitiesChanged.disconnect(entry.onActivities);
        }
        if (entry.onTile) {
            w.tileChanged.disconnect(entry.onTile);
        }
        if (entry.onSkipTaskbar) {
            w.skipTaskbarChanged.disconnect(entry.onSkipTaskbar);
        }
        if (entry.onSkipSwitcher) {
            w.skipSwitcherChanged.disconnect(entry.onSkipSwitcher);
        }
        if (entry.onWorkspaceMinimized) {
            w.minimizedChanged.disconnect(entry.onWorkspaceMinimized);
        }
        if (entry.onUserMove) {
            w.interactiveMoveResizeStarted.disconnect(entry.onUserMove);
            w.interactiveMoveResizeFinished.disconnect(entry.onDragFinished);
        }
        if (entry.onRestored) {
            w.transientRestorationCompleted.disconnect(entry.onRestored);
        }
    }

    function windowClosed(w) {
        const key = String(w.internalId);
        delete tiler.manualFloats[key];
        delete tiler.manualTiles[key];
        delete tiler.pendingWorkspaceAdds[key];
        const entry = watched[key];
        if (!entry) {
            return;
        }
        // The tiler: a closed managed window leaves the layout. The close record is skipped
        // for it (invariant 7 again - the stack cell it died in is not the app's floating
        // place), so the managed verdict is taken before the removal erases it.
        const hadPendingRestore = tiler.hasPendingWorkspaceRestore(w);
        tiler.closeStackSlot(key);
        const wasManaged = tiler.removeWorkspaceDwindleWindow(w, true) || hadPendingRestore
                || entry.closedMaster || (tiler.session.active
                && (w === tiler.session.master || tiler.manages(w)));
        if (tiler.session.active) {
            tiler.removeWindow(w);
        }
        // A released master that closes takes its entry along: the native record ends with
        // the window, and the entry's reference is about to point at a destroyed window.
        const wasReleased = tiler.holds(w);
        tiler.forgetWindow(w);
        // A window that dies on a cell the tiler took back records nothing either; the
        // verdict is taken before its entry goes.
        const onStaleCell = tiler.onStaleCell(w);
        delete tiler.returning[key];
        // The last place before the window went. KWin marks a closing window deleted before
        // windowRemoved (Wayland and X11), so the window is read as it is: its frame geometry,
        // maximize mode and tile stay as they were (requestTile is a no-op once deleted).
        if (loaded && !entry.held && !entry.wsPlaced && !wasManaged && !wasReleased && !onStaleCell && Date.now() >= entry.quietUntil) {
            record(w, appIdOf(w));
        }
        disconnectHandlers(entry);
        delete watched[key];
    }

    Connections {
        target: Workspace
        function onWindowAdded(w) {
            if (w?.dock) {
                Qt.callLater(tiler.recoverWorkspacePlacements);
            }
            if (!Tiling.alive(w) || !w.normalWindow || w.transient || w.modal) {
                return;
            }
            root.windowOpened(w, true);
        }
        function onWindowRemoved(w) {
            if (w?.dock) {
                Qt.callLater(tiler.recoverWorkspacePlacements);
            }
            if (w) {
                root.windowClosed(w);
            }
            if (!tiler.session.active && tiler.canResizeWidth) {
                Qt.callLater(tiler.reconcilePreferred);
            }
        }
        function onWindowActivated(w) {
            if (tiler.canResizeWidth && Tiling.alive(w) && w.normalWindow) {
                tiler.rememberWorkspaceDwindleFocus(w);
                Qt.callLater(tiler.reconcilePreferred);
            }
        }
        function onScreensChanged() {
            if (tiler.canResizeWidth) {
                tiler.pruneWorkspaceDwindleViews();
                tiler.recoverWorkspacePlacements(true);
            }
            // The output geometry moved (a screen changed): the master's tile is relative to
            // the output's root, so the native layer rescales it, and the stack's divider
            // follows the master's new right edge instead of the stale stored one.
            if (tiler.session.active) {
                tiler.relayout();
            } else if (tiler.canResizeWidth) {
                Qt.callLater(tiler.reconcilePreferred);
            }
        }
        function onDesktopsChanged() {
            root.handleDesktopsChanged();
            if (tiler.canResizeWidth) {
                tiler.pruneWorkspaceDwindleViews();
                tiler.reportSession();
            }
        }
        function onVirtualScreenGeometryChanged() {
            tiler.refitWorkspaceLayouts();
        }
        function onCurrentDesktopChanged() {
            Qt.callLater(tiler.reconcilePreferred);
        }
        function onCurrentActivityChanged() {
            Qt.callLater(tiler.reconcilePreferred);
        }
    }

    Connections {
        id: optionsConnections
        target: Options
        enabled: !root.going
        function onConfigChanged() {
            if (!root.going) {
                root.reloadSettings();
            }
        }
    }

    // The settling pass: what a window's geometry is shortly after it opens is the record (the
    // restored spot unless the app moved itself again). One shot per burst of opens.
    Timer {
        id: settle
        interval: 1000
        onTriggered: {
            const list = root.settling;
            root.settling = [];
            for (let i = 0; i < list.length; ++i) {
                const w = list[i];
                if (!Tiling.alive(w)) {
                    continue;
                }
                const entry = root.watched[String(w.internalId)];
                if (!entry || entry.settleSkip) {
                    continue;
                }
                // A member the session still holds sits at its cell one second after it
                // opened - not a floating placement (invariant 7). What the memory must
                // learn is the float saved when the window joined: that is where the
                // untoggle returns it, the placement the ordinary path would have recorded
                // without the tiler. A window that already left the session (floated by
                // hand or by a reflow) records its own current frame, as ever.
                const sid = String(w.internalId);
                const floatRect = tiler.session.active && tiler.manages(w)
                        ? tiler.session.savedFloats[sid] : null;
                root.record(w, root.appIdOf(w), floatRect || undefined);
            }
            tiler.reconcilePreferred();
        }
    }

    // ---------------------------------------------------------------- dynamic tiling (issue #115)

    // The tiler's session state. One session at a time: the controller holds one tree, the
    // TileManager allows one transient root per desktop. The master window rides the native
    // transient ownership; the stack windows are script-placed with saved floats.
    QtObject {
        id: tiler
        objectName: "tiler"

        property var session: Tiling.createSession()
        // The facade (present only on the fork with TransientTilingApi).
        property var api: null
        property bool apiAvailable: false
        readonly property bool canResizeWidth: root.nativeWriter && apiAvailable && !!api
                                              && typeof api.resizeMasterWidth === "function"
        // window internalId -> {w, handler}: the minimize watch the tiler keeps on every
        // session member. The set doubles as the live membership list: floated and closed
        // windows are unwatched, minimized ones stay watched for the rejoin.
        property var minimizeHandlers: ({})
        // window internalId -> the cell the last layout assigned (the frame the tiler wrote):
        // a geometry change landing there, to the output's pixel, is the tiler's own write
        // arriving; anything else is the user's hand moving a stack window.
        property var cellRects: ({})
        // Cells previously assigned to each window before a newer relayout superseded them,
        // so a client committing an older configure while the newer request is pending is not
        // misread as a manual move. Kept for root.staleCellMillis and cleared on session end or
        // member detach.
        property var priorCellRects: ({})
        // True while the tiler writes its own placements (the relayout, the float restores):
        // those writes must not read as the user's manual moves.
        property bool placing: false
        // Geometry notifications can synchronously start a newer pass on the same session.
        property var stackLayoutPass: null
        property var workspaceDwindleViews: ({})
        property var workspaceDwindleDispatch: null
        property var workspaceDwindleBatches: ({})
        property var workspaceDwindleSettled: ({})
        property var workspaceDwindleEarlyMismatches: ({})
        property var workspaceDeclined: ({})
        property var workspaceFloatingBaselines: ({})
        // A check of the desktop layouts' work areas is queued (workAreaMayHaveMoved()).
        property bool workAreaCheckQueued: false
        readonly property bool canPlaceWorkspaceDwindle: typeof api?.applyWorkspaceLayout === "function"
        // An opening member can be placed by a nested pass before addWindow() returns.
        property var pendingStackOpens: ({})
        // internalId -> {float, cell, until, asked}: the stack windows a session gave their
        // floats back, with the cell each had last been given. For staleCellMillis a late
        // answer to that cell is taken back (returnFromStaleCell); for as long as the window
        // stands on it the cell is no placement of the window (onStaleCell).
        property var returning: ({})
        // The window inside the native admission call, if any: managed from that moment for
        // the memory's purposes (record()), before the session exists.
        property var admitting: null
        // Whether the facade can settle a released master's record (settleWindow; a fork
        // build from before it leaves such a master as it stands until it closes).
        property bool canSettle: false
        // window internalId -> {w, float, tile, scale, returned, attempts, held, onFinished}:
        // the masters a native teardown released without restoring them, until the native
        // layer has settled their records (releaseMaster). Nothing of such a window is
        // recorded meanwhile, and no session takes it into its stack.
        property var released: ({})
        // A start whose admission was refused for a state that passes, to be tried again:
        // {invoked: the view the shortcut was invoked on, attempts}.
        property var pendingStart: null
        property var manualFloats: ({})
        property var manualTiles: ({})
        property var lastTiledModeByDesktop: ({})
        property var pendingWorkspaceAdds: ({})

        function detectApi() {
            try {
                apiAvailable = typeof Workspace.transientTiling === "function";
            } catch (e) {
                apiAvailable = false;
            }
            if (apiAvailable) {
                api = Workspace.transientTiling();
                if (!api) {
                    // The facade exists (the detection saw the function) but answers nothing:
                    // leave the tiler off without interrupting the script. The placement memory
                    // is off as well: registerWithWriter met the same silence and disabled it
                    // for the session, as it does a refused provider.
                    apiAvailable = false;
                    log("tiling: the native facade did not answer; the tiler stays off this session");
                    return apiAvailable;
                }
                if (typeof api.restoreWindow !== "function") {
                    // A facade that cannot restore the master could start a session and never
                    // end it (the untoggle is that restore): the tiler stays off instead.
                    apiAvailable = false;
                    log("tiling: the native facade has no restoreWindow; the tiler stays off this session");
                    return apiAvailable;
                }
                // The native teardown: the facade forwards the controller's treeChanged; a
                // change with no live tree is session-end (master close, output removal,
                // desktop removal, provider retirement, key conflict, a manual quick-tile
                // or move of the master, an output transfer — every native path at once).
                api.treeChanged.connect(tiler.onTreeChanged);
                if (api.workspaceLayoutMismatch) {
                    api.workspaceLayoutMismatch.connect(tiler.onWorkspaceLayoutMismatch);
                }
                if (api.workspaceLayoutSettled) {
                    api.workspaceLayoutSettled.connect(tiler.onWorkspaceLayoutSettled);
                }
                canSettle = typeof api.settleWindow === "function";
            }
            return apiAvailable;
        }

        function onTreeChanged() {
            if (!session.active || !apiAvailable || !api) {
                return;
            }
            if (!api.hasTree()) {
                nativeTeardown();
            }
        }

        // The native layer ended the session: restore the stack floats, then the master
        // (releaseMaster: the explicit restore is returning it by itself; every other native
        // release left it standing at the tile's size).
        function nativeTeardown(members) {
            log("tiling: the tree ended natively; restoring the stack");
            const master = session.master;
            const float = session.masterFloat;
            const tile = session.masterTile;
            const output = session.output;
            const persistent = session.persistent;
            if (persistent && Tiling.alive(master) && managesDesktop(master)) {
                const key = String(master.internalId);
                const entry = root.watched[key];
                const desktopId = String(session.desktop.id);
                if (master.move || master.resize || master.tile || entry?.userMoveSession === session) {
                    manualFloats[key] = desktopId;
                } else if (entry) {
                    entry.detachedMaster = desktopId;
                }
                if (entry) {
                    entry.userMoveSession = null;
                }
            }
            if (!Tiling.alive(master) && master?.internalId !== undefined) {
                const entry = root.watched[String(master.internalId)];
                if (entry) {
                    entry.closedMaster = true;
                }
            }
            restoreStackFloats(members);
            disconnectMinimizeHandlers();
            session = Tiling.createSession();
            cellRects = {};
            priorCellRects = {};
            reportSession();
            log("tiling: off (native teardown)");
            releaseMaster(master, float, tile, output);
            if (persistent && !root.going) {
                Qt.callLater(reconcilePreferred);
            }
        }

        // The master after a native teardown. The explicit restore is returning it to its
        // floating frame and completes its record by itself, and a closed master has none: the
        // native layer answers that there is nothing to settle, and the tiler touches
        // nothing. Every other release (a removed desktop or output, a second window of its
        // app, a move or a quick tile of the master, a change of the work area) is
        // detach-only: the window stands where the release left it, at the tile's size, and
        // the native layer holds its record, so no later session can admit it. The tiler ends
        // that as it does for the stack: the master goes back to its floating frame, unless
        // the user's own move put it where it is, and the native layer settles the record
        // once the window's geometry has settled (settleStep).
        function releaseMaster(master, float, tile, output) {
            // A closed master has no record to settle, and by the time the tree's end arrives
            // it can be destroyed already (Tiling.alive).
            if (!canSettle || !Tiling.alive(master)) {
                return;
            }
            const id = String(master.internalId);
            forget(id);
            const entry = { w: master, float: float, tile: tile, scale: output ? output.devicePixelRatio : 1,
                            returned: false, attempts: 0, held: false, onFinished: null };
            // The end of the user's drag changes no geometry, and it is what the native
            // layer waits for.
            if (master.interactiveMoveResizeFinished) {
                entry.onFinished = function () {
                    tiler.settleSoon(master);
                };
                master.interactiveMoveResizeFinished.connect(entry.onFinished);
            }
            released[id] = entry;
            settleStep();
        }

        // Windows the native layer still has a record for that this tiler holds nothing of,
        // found when the script starts: an earlier instance released them and went before it
        // ended their records (its teardown's restore never started, the user moved the
        // window while the restore was in flight, or it stopped without its teardown;
        // plasma-fusion#175). A fork build that lets the current provider settle such a
        // record makes them this tiler's released masters: back to the floating frame unless
        // the user put the window where it is, then settled, and the window can be tiled
        // again. A fork that keeps the record to the provider that admitted the window
        // answers 2 (another provider's): the entry goes and the window stays out of the
        // tiling as before (nativeKeeps). A restoration still in flight answers 1 and
        // completes by itself.
        function adoptStranded(windows) {
            if (!canSettle) {
                return;
            }
            let found = 0;
            for (let i = 0; i < windows.length; ++i) {
                const w = windows[i];
                if (!Tiling.alive(w) || holds(w) || !nativeKeeps(w)) {
                    continue;
                }
                found += 1;
                // No float of this tiler's own and no tile: the native record's floating
                // frame is where the window goes back to (returnTarget).
                releaseMaster(w, null, null, w.output);
            }
            if (found > 0) {
                log("tiling: " + found + " window(s) still held by an earlier instance; ending their records");
            }
        }

        // Drop a released master's entry and its watch. The window may be destroyed by now:
        // its signals are gone with it.
        function forget(id) {
            const entry = released[id];
            if (!entry) {
                return;
            }
            if (entry.onFinished && Tiling.alive(entry.w) && entry.w.interactiveMoveResizeFinished) {
                entry.w.interactiveMoveResizeFinished.disconnect(entry.onFinished);
            }
            delete released[id];
        }

        // A window closed: a released master's entry goes with it (its native record ends
        // with the window). Found by identity, the id being unreadable once it is destroyed.
        function forgetWindow(w) {
            for (const id in released) {
                if (released[id].w === w) {
                    forget(id);
                }
            }
        }

        // The script is going (see going): every connection of the tiler goes before anything
        // is written - the members' watches, a released master's drag, the facade's
        // treeChanged (the release below reports it before it returns) - and the session then
        // ends with writes nothing of the script answers: the stack back on its saved floats,
        // the master restored and its tree released through the facade, as the shortcut ends
        // it. What that end connected for later (a released master's drag, after a native
        // release in between) goes as well. The memory's own window handlers are gone
        // before this is called.
        // Persist active per-workspace floating baselines across script reload/reconfigure
        // (XDG_RUNTIME_DIR, session-scoped) so a reloaded script never captures tiled cells as
        // floating baselines. Never reads KWin config so it is safe from teardown().
        function saveRuntimeBaselines(): void {
            if (!runtimeBaselinesSettings.location) {
                return;
            }
            const out = Object.create(null);
            for (const view of Object.values(workspaceDwindleViews)) {
                const desktopId = view?.desktop?.id !== undefined ? String(view.desktop.id) : "";
                if (!desktopId || !view.windows) {
                    continue;
                }
                for (const id of Object.keys(view.windows)) {
                    const member = view.windows[id];
                    if (member && Tiling.alive(member.window) && member.floating) {
                        out[id] = {
                            desktopId: desktopId,
                            activity: String(view.activity || ""),
                            floating: cloneRect(member.floating)
                        };
                    }
                }
            }
            for (const id of Object.keys(workspaceFloatingBaselines)) {
                if (out[id]) {
                    continue;
                }
                const entry = workspaceFloatingBaselines[id];
                if (entry && Tiling.alive(entry.window) && entry.desktopId && entry.floating) {
                    out[id] = {
                        desktopId: String(entry.desktopId),
                        activity: String(entry.activity || ""),
                        floating: cloneRect(entry.floating)
                    };
                }
            }
            runtimeBaselinesSettings.setValue("entries", Object.keys(out).length > 0 ? JSON.stringify(out) : "");
            runtimeBaselinesSettings.sync();
        }

        function restoreRuntimeBaselines(): void {
            if (root.going || !runtimeBaselinesSettings.location) {
                return;
            }
            const raw = String(runtimeBaselinesSettings.value("entries", "") || "");
            if (raw === "") {
                return;
            }
            runtimeBaselinesSettings.setValue("entries", "");
            runtimeBaselinesSettings.sync();
            let parsed = null;
            try {
                parsed = JSON.parse(raw);
            } catch (e) {
                return;
            }
            if (!parsed || typeof parsed !== "object") {
                return;
            }
            const curActivity = String(Workspace.currentActivity || "");
            for (const id of Object.keys(parsed)) {
                const saved = parsed[id];
                const watch = root.watched[id];
                const f = saved?.floating;
                if (!watch || !Tiling.alive(watch.w) || !saved.desktopId || !f
                        || !Number.isFinite(f.x) || !Number.isFinite(f.y)
                        || !Number.isFinite(f.width) || !Number.isFinite(f.height)
                        || f.width <= 0 || f.height <= 0) {
                    continue;
                }
                workspaceFloatingBaselines[id] = {
                    window: watch.w,
                    desktopId: String(saved.desktopId),
                    activity: String(saved.activity || curActivity),
                    floating: cloneRect(f),
                    pendingRevision: "",
                    fromRestore: false
                };
            }
        }

        function teardown() {
            saveRuntimeBaselines();
            const members = stackMembers();
            disconnectMinimizeHandlers();
            disconnectAll();
            untoggle(members);
            for (const id in released) {
                forget(id);
            }
            workspaceFloatingBaselines = ({});
            workspaceDwindleBatches = ({});
            workspaceDwindleEarlyMismatches = ({});
            workspaceDwindleViews = ({});
            workspaceDwindleSettled = ({});
        }

        // The script is going: nothing of the tiler stays connected to a window or to the
        // facade, both of which outlive it (a held master's drag would otherwise end in a
        // callback of a script that is gone, and every reload would add one).
        function disconnectAll() {
            settleRetry.stop();
            admitRetry.stop();
            workspaceAddRetry.stop();
            autotileSettleRetry.stop();
            pruneLayoutsTimer.stop();
            preferredWidthRetry.stop();
            preferredWidthRetry.owner = null;
            pendingStart = null;
            pendingWorkspaceAdds = ({});
            workspaceDeclined = ({});
            for (const id in released) {
                forget(id);
            }
            if (apiAvailable && api) {
                api.treeChanged.disconnect(tiler.onTreeChanged);
                if (api.workspaceLayoutMismatch) {
                    api.workspaceLayoutMismatch.disconnect(tiler.onWorkspaceLayoutMismatch);
                }
                if (api.workspaceLayoutSettled) {
                    api.workspaceLayoutSettled.disconnect(tiler.onWorkspaceLayoutSettled);
                }
            }
        }

        // Whether a window is a released master whose record is not settled yet. True of
        // one that is closing (marked deleted, still readable); a destroyed window's id
        // reads undefined.
        function holds(w) {
            return !!w && w.internalId !== undefined && released[String(w.internalId)] !== undefined;
        }

        // Where a released master goes back to: the floating frame its native record holds
        // (the facade's floatingFrame: it follows the window to another output), or the
        // frame the tiler saved before the admission on a fork build without it. Never a
        // frame on a display that is gone.
        function returnTarget(entry) {
            let float = entry.float;
            if (api && typeof api.floatingFrame === "function") {
                const native = api.floatingFrame(entry.w);
                if (native && native.width > 0 && native.height > 0) {
                    float = { x: native.x, y: native.y, width: native.width, height: native.height };
                }
            }
            return float && Tiling.touchesScreen(float, screenRects()) ? float : null;
        }

        // Where a window the tiler holds at an automatic rectangle floats: the master's and
        // the stack's saved floats, a released master's return, and the float a stack window
        // was given back for as long as it may still stand on its cell (returning: the
        // float's configure in flight, or a late answer to the cell). Null for any other
        // window.
        function floatOf(w) {
            if (!w) {
                return null;
            }
            const id = String(w.internalId);
            if (released[id] !== undefined) {
                return returnTarget(released[id]);
            }
            if (session.active && w === session.master) {
                return session.masterFloat;
            }
            if (session.active && session.savedFloats[id] !== undefined) {
                return session.savedFloats[id];
            }
            if (returning[id] !== undefined) {
                return returning[id].float;
            }
            return null;
        }

        // Whether the native layer still has a record for a window this tiler holds nothing
        // of: a release left it where it stands and nobody has returned it (the script was
        // loaded afterwards, or could not). Where it stands is nobody's choice, and only the
        // provider that admitted it can end its record: it is no master (its admission
        // answers busy), no stack member, and nothing of it is recorded for a toggle. False
        // on a fork build that cannot say.
        function nativeKeeps(w) {
            if (!apiAvailable || !api || typeof api.floatingFrame !== "function" || !Tiling.alive(w)) {
                return false;
            }
            const kept = api.floatingFrame(w);
            return !!kept && kept.width > 0;
        }

        // Give a released master its floating frame back: an ordinary request, under placing
        // and the restore's quiet like the stack's floats. Not while it is maximized, full
        // screen or in a tile of the user's (the mode owns the frame and returns to the
        // tile's size; the record waits for the ordinary state), nor in the middle of the
        // user's own move or resize.
        function returnReleased(entry) {
            const w = entry.w;
            if (!Tiling.alive(w) || w.fullScreen || w.maximizeMode !== 0 || w.tile || w.move || w.resize) {
                return false;
            }
            const target = returnTarget(entry);
            if (!target || Tiling.sameRect(target, frameRect(w))) {
                return false;
            }
            entry.returned = true;
            placing = true;
            w.frameGeometry = Qt.rect(target.x, target.y, target.width, target.height);
            placing = false;
            const watch = watched[String(w.internalId)];
            if (watch) {
                watch.quietUntil = Date.now() + quietMillis;
            }
            return true;
        }

        // Ask the native layer to settle every released master's record. It does so only once
        // the window's geometry is settled and the window stands on its floating frame or
        // where the user's own move left it, so no automatic rectangle reaches the memory.
        // The native layer never moves the window; the tiler returns it when the answer is
        // that it stands somewhere else (4), and at once while it still stands on its tile
        // with the release's configure unanswered (3). The question is asked again, a
        // bounded number of times, while the client answers. A record that does not settle
        // in that time is held (a maximized or full-screen master, a float that cannot be
        // applied): the window's next geometry change or the end of a drag asks again
        // (settleSoon), and so does a toggle on it (start).
        function settleStep() {
            settleRetry.stop();
            let again = false;
            for (const id in released) {
                const entry = released[id];
                // A window that closed has no record left, and a reference to a destroyed
                // window must not reach the facade: the call would throw and take the rest
                // of this step, or the toggle that asked, with it.
                if (!Tiling.alive(entry.w) || !apiAvailable || !api) {
                    forget(id);
                    continue;
                }
                const result = api.settleWindow(entry.w, providerToken);
                if (Tiling.settleAgain(result)) {
                    if (result === 4 || (!entry.returned && Tiling.onMasterTile(entry.tile, frameRect(entry.w), entry.scale))) {
                        returnReleased(entry);
                    }
                    if (++entry.attempts < settleRetryLimit) {
                        again = true;
                    } else if (!entry.held) {
                        entry.held = true;
                        log("tiling: a released master has not settled; its record is held");
                    }
                    continue;
                }
                forget(id);
                if (result === 0) {
                    log("tiling: a released master's record is settled");
                    // The frame it settled at is its floating placement: the one it had (the
                    // memory holds it already, unless the window went to another output) or
                    // the one the user's move gave it. Not while the script is going: the
                    // memory reads its settings to record (see going).
                    if (!root.going) {
                        root.record(entry.w, root.appIdOf(entry.w));
                        if (canResizeWidth) {
                            Qt.callLater(reconcilePreferred);
                        }
                    }
                } else if (result !== 1) {
                    log("tiling: a released master's record was not settled (" + result + ")");
                }
            }
            if (again) {
                settleRetry.restart();
            }
        }

        // A released master changed its geometry, or the user's drag of it ended: ask again,
        // from the start.
        function settleSoon(w) {
            const entry = released[String(w.internalId)];
            if (entry) {
                entry.attempts = 0;
                entry.held = false;
                settleRetry.restart();
            }
        }

        // A refused admission that may pass (Tiling.admitAgain) is tried again shortly, a
        // bounded number of times, for the view the shortcut was invoked on. False once the
        // attempts are used up: the refusal stands.
        function scheduleStartRetry(invoked) {
            const attempts = pendingStart ? pendingStart.attempts : 0;
            if (attempts >= admitRetryLimit) {
                pendingStart = null;
                return false;
            }
            pendingStart = { invoked: invoked, attempts: attempts + 1 };
            admitRetry.restart();
            return true;
        }

        function retryStart() {
            const pending = pendingStart;
            if (!pending || session.active) {
                pendingStart = null;
                if (pending && typeof pending.invoked.outcome === "function") {
                    pending.invoked.outcome("refused", "busy");
                }
                return;
            }
            // A set's retry (P5) first checks what its start needs still holds - its target, its
            // view's existence, the provider's lifetime and the shell connection the set came
            // from - and is refused with what failed.
            let trouble = "";
            try {
                const check = pending.invoked.check;
                trouble = typeof check === "function" ? check() : "";
                if (trouble === "") {
                    start(pending.invoked);
                }
            } catch (error) {
                log("tiling: the queued start failed: " + error);
                trouble = "unavailable";
                admitRetry.stop();
            }
            // A start that scheduled nothing new has ended the matter either way.
            if (trouble !== "" || pendingStart === pending) {
                pendingStart = null;
            }
            if (trouble !== "" && typeof pending.invoked.outcome === "function") {
                pending.invoked.outcome("refused", trouble);
            }
        }

        // The shortcut's press, the newer intent, drops a start still being retried; a set's start
        // is told it was cancelled (P5).
        function cancelPendingStart() {
            const pending = pendingStart;
            pendingStart = null;
            admitRetry.stop();
            if (pending && typeof pending.invoked.outcome === "function") {
                pending.invoked.outcome("refused", "cancelled");
            }
        }

        // Whether a window is one of this session's managed windows.
        function manages(w) {
            if (!session.active || !w) {
                return false;
            }
            if (w === session.master) {
                return true;
            }
            return session.stack.indexOf(w) >= 0;
        }

        // Whether a window is on the session's workspace: the one rule (Tiling.onWorkspace)
        // the candidates, the managed windows and the leavers read - desktop, activity, and
        // the session's output (the session tiles its own screen).
        function managesDesktop(w) {
            return session.active && Tiling.onWorkspace(w, session.desktop, session.activity, session.output);
        }

        // The screen a press of the shortcut tiles: the active window's own. KWin's active
        // screen is where the window stood when it was activated, and a window moved to
        // another screen since then (a script's move, a rule's) leaves it behind; a tile
        // made there admits no window of another screen. On hardware such a press did
        // nothing (7), on the virtual second screen of the re-entry tests among others.
        function viewOutput(w) {
            return w && w.output ? w.output : Workspace.activeScreen;
        }

        // Toggle the tiling on or off. The one-tree contract allows one session at a time, so
        // a toggle on another workspace ends that session first (its floats restore there)
        // and lays out the current one: the action always applies to the workspace it was
        // invoked on, never by untoggling a desktop the user left behind. The workspace is
        // the desktop and the activity and the output (Tiling.sameView, the session's one
        // scoping rule): a toggle while another screen is the active one tiles that screen.
        // The invocation's view is captured BEFORE the untoggle: the master's native restore
        // raises and focuses the old master, which carries the active window and screen over
        // to the old session's view - the new session must tile the view the shortcut was
        // invoked on, not where the teardown looked last. The focus goes back to the window
        // the shortcut was invoked on, too: the new master, or the window the user was in.
        function layoutModeIcon(mode: string): string {
            if (mode === "dwindle") {
                return "view-grid";
            }
            if (mode === "master-stack" || mode === "columns") {
                return "view-split-left-right";
            }
            return "window-restore";
        }

        function layoutModeLabel(mode: string): string {
            if (mode === "master-stack") {
                return i18nd("plasmafusion", "Master/Stack");
            }
            if (mode === "dwindle") {
                return i18nd("plasmafusion", "Dwindle");
            }
            if (mode === "columns") {
                return i18nd("plasmafusion", "Columns");
            }
            return i18nd("plasmafusion", "Floating");
        }

        // Brief Plasma OSD for explicit keyboard-shortcut layout and Tile Zoom transitions only.
        function showLayoutOsd(iconName: string, label: string): void {
            if (root.going || !root.layoutSwitchOsd() || !iconName || !label) {
                return;
            }
            DBus.SessionBus.asyncCall({
                service: "org.kde.plasmashell",
                path: "/org/kde/osdService",
                iface: "org.kde.osdService",
                member: "showText",
                signature: "(ss)",
                arguments: [iconName, label]
            }, () => {}, () => {});
        }

        function createShortcutOsd(iconName: string, label: string): var {
            return { icon: iconName, label: label, remaining: 0, armed: false, cancelled: false, fired: false };
        }

        function trackShortcutOsd(osd: var): void {
            if (osd && !osd.cancelled && !osd.fired) {
                osd.remaining += 1;
            }
        }

        function cancelShortcutOsd(osd: var): void {
            if (osd) {
                osd.cancelled = true;
            }
        }

        function finishShortcutOsd(osd: var): void {
            osd.fired = true;
            if (osd.tilingEvent) {
                log(osd.tilingEvent);
            }
            showLayoutOsd(osd.icon, osd.label);
        }

        function settleShortcutOsd(osd: var): void {
            if (!osd || osd.cancelled || osd.fired) {
                return;
            }
            osd.remaining = Math.max(0, osd.remaining - 1);
            if (osd.armed && osd.remaining === 0) {
                finishShortcutOsd(osd);
            }
        }

        function armShortcutOsd(osd: var): void {
            if (!osd || osd.cancelled || osd.fired) {
                return;
            }
            osd.armed = true;
            if (osd.remaining === 0) {
                finishShortcutOsd(osd);
            }
        }

        function toggle() {
            // The shortcut again is the newer intent: a start still being retried is dropped.
            cancelPendingStart();
            if (canPlaceWorkspaceDwindle) {
                const active = Workspace.activeWindow;
                const output = viewOutput(active);
                const desktop = output ? Workspace.currentDesktopForScreen(output) : Workspace.currentDesktop;
                const activity = String(Workspace.currentActivity);
                if (!output || !desktop) {
                    return;
                }
                if (session.active) {
                    untoggleKeepingFocus(active, false, desktop);
                }
                const desktopId = String(desktop.id);
                const currentMode = root.desktopLayout(desktopId);
                let nextMode = "floating";
                if (currentMode !== "floating") {
                    lastTiledModeByDesktop[desktopId] = currentMode;
                    nextMode = "floating";
                } else {
                    const remembered = lastTiledModeByDesktop[desktopId];
                    const fallback = root.defaultWorkspaceLayout();
                    nextMode = (remembered === "master-stack" || remembered === "dwindle" || remembered === "columns")
                        ? remembered
                        : (fallback !== "floating" ? fallback : "master-stack");
                }
                const osd = currentMode !== nextMode
                    ? createShortcutOsd(layoutModeIcon(nextMode), layoutModeLabel(nextMode)) : null;
                applyWorkspaceMode({
                    desktop: desktop,
                    activity: activity,
                    output: output,
                    mode: nextMode,
                    window: active,
                    scope: "desktop",
                    toggle: true,
                    osd: osd
                }, () => {});
                if (Tiling.alive(active) && Workspace.activeWindow !== active) {
                    Workspace.activeWindow = active;
                }
                return;
            }
            const announceTransientStart = result => {
                if (result === "done" && session.active) {
                    showLayoutOsd(layoutModeIcon(session.policy), layoutModeLabel(session.policy));
                }
            };
            if (session.active) {
                const invoked = { window: Workspace.activeWindow, desktop: Workspace.currentDesktop,
                                  activity: String(Workspace.currentActivity),
                                  output: viewOutput(Workspace.activeWindow) };
                const same = Tiling.sameView(session, invoked.desktop, invoked.activity, invoked.output);
                untoggle();
                if (same) {
                    if (!session.active) {
                        showLayoutOsd(layoutModeIcon("floating"), layoutModeLabel("floating"));
                    }
                } else {
                    invoked.outcome = announceTransientStart;
                    start(invoked);
                }
                if (Tiling.alive(invoked.window) && Workspace.activeWindow !== invoked.window) {
                    Workspace.activeWindow = invoked.window;
                }
                return;
            }
            const activeWin = Workspace.activeWindow;
            start({ window: activeWin, desktop: Workspace.currentDesktop,
                    activity: String(Workspace.currentActivity),
                    output: viewOutput(activeWin),
                    outcome: announceTransientStart });
        }

        // The current native cell is also used to return a released master to its float,
        // even when an unsettled width request keeps the stack on the previous divider.
        // Do not overwrite session.masterTile while width state remains pinned (pending
        // receipt or Superseded staged cell): master stays on its last settled cell until
        // a width receipt actually settles.
        function readMasterCell(owner: var, updateMasterTile: bool): var {
            const tile = apiAvailable && api ? api.masterWindowRect() : null;
            if (!tile || !Number.isFinite(tile.x) || !Number.isFinite(tile.y)
                    || !Number.isFinite(tile.width) || !Number.isFinite(tile.height)
                    || tile.width <= 0 || tile.height <= 0) {
                return null;
            }
            const rect = { x: tile.x, y: tile.y, width: tile.width, height: tile.height };
            if (updateMasterTile) {
                owner.masterTile = rect;
            }
            return rect;
        }

        // Lay out the invoked view. `invoked` is the view captured when the shortcut fired
        // (toggle): start() runs right after an untoggle that activated the old master, and
        // KWin's activation may have moved the current desktop and screen under the script -
        // the captured view, not a fresh read, is what the user asked for. A null invoked is
        // a plain start with no teardown behind it. A bar's set (applyMode) passes its outcome
        // too, which every end of the start calls once, a retry's once the retry ends.
        function start(invoked) {
            const tell = invoked && typeof invoked.outcome === "function" ? invoked.outcome
                : () => {};
            if (session.active || !loaded) {
                tell("refused", "unavailable");
                return;
            }
            const w = invoked ? invoked.window : Workspace.activeWindow;
            if (!Tiling.eligibleForMaster(w)) {
                log("tiling: the active window is not eligible");
                tell("refused", "not-eligible");
                return;
            }
            const output = invoked ? invoked.output : viewOutput(w);
            const desktop = invoked ? invoked.desktop : Workspace.currentDesktop;
            const activity = invoked ? invoked.activity : String(Workspace.currentActivity);
            if (!output || !desktop) {
                tell("refused", "unavailable");
                return;
            }

            // The stack candidates (before the master is admitted): this workspace's, this
            // output's, stacking order top first.
            // A released master whose record is not settled yet is left alone: it is on its
            // way back to its float, and a cell would be one more automatic rectangle for it.
            let candidates = Tiling.stackCandidates(Workspace.stackingOrder, w, desktop, activity, output)
                .filter(c => !holds(c) && !nativeKeeps(c));
            const persistent = invoked?.policy !== undefined;
            const desktopId = persistent ? String(desktop.id) : "";
            const fraction = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            if (persistent) {
                candidates = candidates.filter(c => fitsPreferredPeer(w, c, output, desktop, fraction));
            }
            const allocation = persistent && candidates.length === 0 ? 1 : fraction;
            if (allocation === 1 && refusedFullTarget(w, output, desktop)) {
                tell("refused", "known-unfit-target");
                return;
            }
            // The master's float, as it is before the admission: where the tiler returns it
            // after a native teardown that did not, on a fork build that does not say where
            // (releaseMaster).
            const masterFloat = frameRect(w);

            // A master an earlier teardown released: its record is settled first, if it can
            // be; the admission answers busy until it is.
            if (holds(w)) {
                settleStep();
            }

            // The native admission first (invariant 8: before any stack write).
            if (apiAvailable && api) {
                const tileRect = Tiling.masterTileRect(allocation);
                const result = api.createTile(output, desktop, Qt.rect(tileRect.x, tileRect.y, tileRect.width, tileRect.height));
                if (!result || result.result !== 0) { // 0 = Accepted
                    log("tiling: the tree was refused");
                    tell("refused", "tree-refused");
                    return;
                }
                const gen = result.generation;
                let admitResult = -1;
                try {
                    if (persistent && typeof api.enableLayoutTransitions === "function") {
                        api.enableLayoutTransitions(gen, providerToken);
                    }
                    const key = appIdOf(w);
                    // The place the native layer admits the window from is the one the memory has
                    // for its app: this window's, from here on (recordForAdmission). Do not record a
                    // window the native layer still has a record for: where it stands after release
                    // is nobody's choice, and admission answers busy. A fork build without
                    // floatingFrame cannot distinguish this from a window the user placed there.
                    if (typeof api.floatingFrame === "function" && !nativeKeeps(w)) {
                        root.recordForAdmission(w, persistent);
                    }
                    admitting = w;
                    admitResult = api.admitTile(gen, w, key, providerToken);
                } finally {
                    admitting = null;
                    // An unaccepted attempt owns no session to release its tree, even if it threw.
                    if (admitResult !== 0) {
                        api.releaseTile(gen);
                    }
                }
                if (admitResult !== 0) { // 0 = Accepted
                    // A retry keeps what the start was given, a set's outcome and check too.
                    const retry = Object.assign({}, invoked,
                                                { window: w, desktop: desktop, activity: activity,
                                                  output: output });
                    if (Tiling.admitAgain(admitResult) && scheduleStartRetry(retry)) {
                        return;
                    }
                    log("tiling: the admission was refused (" + admitResult + ")");
                    tell("refused", "admission-refused");
                    return;
                }
                session.generation = gen;
                if (canResizeWidth) {
                    // Admission can dispatch a Wayland configure before the client commits it.
                    const receipt = persistent ? root.requestedRect(w) : null;
                    const pending = receipt && !Placement.same(receipt, root.frameRect(w));
                    session.width = { tile: w.tile, initial: fraction, accepted: fraction,
                                      allocation: allocation, automaticPending: !!pending,
                                      retryWidth: 0, retries: 0,
                                      alternate: fraction <= 0.5 ? 0.6 : 0.4,
                                      pinned: !!pending, receipt: pending ? receipt : null, call: null };
                }
            } else {
                log("tiling: the native facade is not available; the tiler needs the fork");
                tell("refused", "unavailable");
                return;
            }

            session.active = true;
            session.persistent = persistent;
            if (persistent) {
                session.policy = invoked.policy;
            }
            session.master = w;
            session.masterKey = appIdOf(w);
            const entry = root.watched[String(w.internalId)];
            if (entry) {
                entry.detachedMaster = "";
                entry.userMoveSession = null;
            }
            session.masterFloat = masterFloat;
            session.output = output;
            session.desktop = desktop;
            session.activity = activity;
            session.stack = [];
            session.savedFloats = {};

            // Save every candidate's float, then layout (the divider follows the master).
            // The cells of this session are its members' own from here on: a late answer to
            // an earlier session's cell lands on a window this one manages (their entries
            // go; a window this session does not take keeps its own).
            delete returning[String(w.internalId)];
            for (let i = 0; i < candidates.length; ++i) {
                const g = floatEntering(candidates[i]);
                session.savedFloats[String(candidates[i].internalId)] =
                    { x: g.x, y: g.y, width: g.width, height: g.height };
                delete returning[String(candidates[i].internalId)];
            }
            session.stack = candidates;
            for (let i = 0; i < session.stack.length; ++i) {
                watchMinimize(session.stack[i]);
            }
            // The workspace's minimized windows are members-to-be: their floats are saved and
            // they are watched now, because restoring one during the session emits no
            // windowAdded - it was there all along - and without a watch it would float over
            // the managed layout until the next relayout never comes for it.
            const dormant = Tiling.dormantCandidates(Workspace.stackingOrder, w, desktop, activity, output)
                .filter(c => !holds(c) && !nativeKeeps(c)
                    && (!persistent || manualFloats[String(c.internalId)] !== desktopId));
            for (let i = 0; i < dormant.length; ++i) {
                const g = floatEntering(dormant[i]);
                session.savedFloats[String(dormant[i].internalId)] =
                    { x: g.x, y: g.y, width: g.width, height: g.height };
                delete returning[String(dormant[i].internalId)];
                watchMinimize(dormant[i]);
            }
            relayout();
            log("tiling: on (" + session.stack.length + " stack window(s))");
            reportSession();
            tell("done");
        }

        // A bar's set through the layout provider (P5): the mode for the view the bar's menu was
        // prepared for, with the app it was opened from. done(result, reason) is called once.
        // Floating ends the session on that view, or leaves everything as it is. Tiled leaves a
        // view already tiled as it is - re-selecting is no toggle - and otherwise moves the one
        // session there as the shortcut's transfer does: the session elsewhere ends first,
        // reported, then the start, whose outcome is the set's, at once or when its retry ends;
        // a refusal leaves the old session ended. A view whose master has left its tile is tiled
        // no more, though its session's end is still queued (vacated): Tiled is handled there as
        // on an untiled view, the vacated teardown taken now as a press takes it (untoggle).
        // Focus goes to the app right after the first attempt, as toggle() gives it back to the
        // window the shortcut was pressed in.
        function workspaceDwindleKey(desktop: var, activity: var, output: var): string {
            return JSON.stringify([String(desktop.id), String(activity), String(output.name)]);
        }

        function workspaceDwindleOwns(w: var): bool {
            const id = String(w.internalId);
            return !!workspaceDwindleDispatch?.windows[id]
                || !!workspaceDwindleMemberView(id);
        }

        function resolveLiveDesktop(desktop: var): var {
            return desktop ? Workspace.desktops.find(candidate => Tiling.desktopMatches(candidate, desktop)) || null : null;
        }

        function cloneRect(rect: var): var {
            return rect ? { x: rect.x, y: rect.y, width: rect.width, height: rect.height } : null;
        }

        function cloneWorkspaceWindows(source: var): var {
            const copy = Object.create(null);
            if (!source) {
                return copy;
            }
            for (const id of Object.keys(source)) {
                const entry = source[id];
                if (entry) {
                    copy[id] = { window: entry.window, floating: cloneRect(entry.floating),
                                 restoreFrame: cloneRect(entry.restoreFrame) };
                }
            }
            return copy;
        }

        function workspaceMinimumKey(w: var): var {
            const min = workspaceMinimum(w);
            return { width: min.width, height: min.height };
        }

        function workspaceDeclinedKey(id: var, activity: string): string {
            return String(id) + "\n" + String(activity || "");
        }

        function hasPendingWorkspaceRestore(w: var): bool {
            if (!Tiling.alive(w)) {
                return false;
            }
            const id = String(w.internalId);
            const baseline = workspaceFloatingBaselines[id];
            if (!baseline?.pendingRevision) {
                return false;
            }
            if (typeof api?.workspaceLayoutStatus === "function") {
                const st = api.workspaceLayoutStatus(Number(baseline.pendingRevision));
                if (st === 1) {
                    if (workspaceDwindleBatches[baseline.pendingRevision]) {
                        finishWorkspaceLayoutBatch(workspaceDwindleBatches[baseline.pendingRevision]);
                    } else {
                        delete workspaceFloatingBaselines[id];
                    }
                    return false;
                }
                if (st === 3 || st === -1) {
                    baseline.pendingRevision = "";
                    return false;
                }
            }
            return true;
        }

        function workspaceBaselineMatches(entry: var, desktopId: string, activity: string): bool {
            if (!entry || !Tiling.alive(entry.window) || entry.desktopId !== desktopId) {
                return false;
            }
            const acts = entry.window.activities || [];
            return entry.activity === activity || acts.length === 0 || acts.includes(activity);
        }

        function existingWorkspaceFloating(id: string, desktop: var, activity: string): var {
            if (!desktop) {
                return null;
            }
            const desktopId = String(desktop.id);
            const saved = workspaceFloatingBaselines[id];
            if (workspaceBaselineMatches(saved, desktopId, activity)) {
                return cloneRect(saved.floating);
            }
            for (const view of Object.values(workspaceDwindleViews)) {
                if (view && Tiling.desktopMatches(view.desktop, desktop) && view.windows[id]?.floating) {
                    return cloneRect(view.windows[id].floating);
                }
            }
            return null;
        }

        function isWorkspaceDeclined(w: var, desktop: var, output: var, activity = null): bool {
            if (!Tiling.alive(w) || !desktop || !output) {
                return false;
            }
            const act = activity === null ? String(Workspace.currentActivity) : String(activity);
            const record = workspaceDeclined[workspaceDeclinedKey(w.internalId, act)];
            if (!record) {
                return false;
            }
            const min = workspaceMinimumKey(w);
            return record.desktopId === String(desktop.id) && record.output === output
                && record.minWidth === min.width && record.minHeight === min.height;
        }

        function workspaceDeclinedWindow(w: var): bool {
            if (!Tiling.alive(w) || !w.output || w.onAllDesktops || !w.desktops || w.desktops.length !== 1) {
                return false;
            }
            const desktop = resolveLiveDesktop(w.desktops[0]);
            return !!desktop && root.desktopLayout(String(desktop.id)) !== "floating"
                && isWorkspaceDeclined(w, desktop, w.output, String(Workspace.currentActivity));
        }

        function markWorkspaceDeclined(w: var, desktop: var, output: var, activity = null): void {
            if (!Tiling.alive(w) || !desktop || !output) {
                return;
            }
            const id = String(w.internalId);
            const act = activity === null ? String(Workspace.currentActivity) : String(activity);
            const min = workspaceMinimumKey(w);
            workspaceDeclined[workspaceDeclinedKey(id, act)] = {
                id: id, desktopId: String(desktop.id), activity: act, output: output,
                minWidth: min.width, minHeight: min.height
            };
        }

        function clearWorkspaceDeclinedWindow(id: string, activity = null): void {
            if (activity !== null) {
                delete workspaceDeclined[workspaceDeclinedKey(id, String(activity))];
                return;
            }
            for (const key of Object.keys(workspaceDeclined)) {
                if (workspaceDeclined[key]?.id === id) {
                    delete workspaceDeclined[key];
                }
            }
        }

        function clearWorkspaceDeclinedFor(desktop: var, output: var, activity = null): void {
            if (!desktop || !output) {
                return;
            }
            const desktopId = String(desktop.id);
            for (const key of Object.keys(workspaceDeclined)) {
                const record = workspaceDeclined[key];
                if (record && record.desktopId === desktopId && record.output === output
                        && (activity === null || record.activity === String(activity))) {
                    delete workspaceDeclined[key];
                }
            }
        }

        function preserveWorkspaceBaselines(view: var, liveDesktop: var): void {
            if (!view?.windows || !liveDesktop) {
                return;
            }
            const desktopId = String(liveDesktop.id);
            for (const id of Object.keys(view.windows)) {
                const member = view.windows[id];
                if (member && Tiling.alive(member.window) && member.floating) {
                    workspaceFloatingBaselines[id] = {
                        window: member.window,
                        desktopId: desktopId,
                        activity: view.activity,
                        floating: cloneRect(member.floating),
                        pendingRevision: "",
                        fromRestore: false
                    };
                }
            }
        }

        function hasWorkspaceFloatingBaselinesOn(desktop: var, activity: string, output: var): bool {
            if (!desktop || !output) {
                return false;
            }
            const desktopId = String(desktop.id);
            for (const id of Object.keys(workspaceFloatingBaselines)) {
                const entry = workspaceFloatingBaselines[id];
                if (workspaceBaselineMatches(entry, desktopId, activity) && entry.window.output === output) {
                    return true;
                }
            }
            return false;
        }

        // A zoom refresh has two disjoint native revisions but one logical settlement.
        // Keep the peer revision as the view's key and accept signals from either half.
        function workspaceBatchForRevision(rev: string): var {
            return workspaceDwindleBatches[rev]
                || Object.values(workspaceDwindleBatches).find(batch => batch.zoomRevision === rev);
        }

        function workspaceBatchStatus(batch: var): int {
            const status = api.workspaceLayoutStatus(Number(batch.revision));
            if (!batch.zoomRevision || (status !== 0 && status !== 1)) {
                return status;
            }
            const zoom = api.workspaceLayoutStatus(Number(batch.zoomRevision));
            return zoom === 1 ? status : zoom;
        }

        function pruneWorkspaceLayoutBatches(): void {
            if (typeof api?.workspaceLayoutStatus !== "function") {
                return;
            }
            for (const rev of Object.keys(workspaceDwindleBatches)) {
                const batch = workspaceDwindleBatches[rev];
                const st = workspaceBatchStatus(batch);
                if (st === 3 || st === -1) {
                    delete workspaceDwindleBatches[rev];
                    delete workspaceDwindleEarlyMismatches[rev];
                    cancelShortcutOsd(batch?.osd);
                    if (batch && String(batch.view.pendingRevision) === rev) {
                        batch.view.pendingRevision = 0;
                    }
                    if (batch?.restore) {
                        for (const id of Object.keys(workspaceFloatingBaselines)) {
                            if (workspaceFloatingBaselines[id]?.pendingRevision === rev) {
                                workspaceFloatingBaselines[id].pendingRevision = "";
                            }
                        }
                    }
                } else if (st === 1 && batch) {
                    finishWorkspaceLayoutBatch(batch);
                }
            }
        }

        function isWorkspaceViewLive(view: var): bool {
            const liveDesktop = resolveLiveDesktop(view?.desktop);
            if (view && liveDesktop) {
                view.desktop = liveDesktop;
            }
            return !!view && Workspace.screens.includes(view.output)
                && !!liveDesktop
                && view.cells.length > 0;
        }

        function pruneWorkspaceDwindleViews(): void {
            pruneWorkspaceLayoutBatches();
            for (const key of Object.keys(workspaceDwindleViews)) {
                const view = workspaceDwindleViews[key];
                const liveDesktop = resolveLiveDesktop(view?.desktop);
                if (!isWorkspaceViewLive(view)) {
                    if (view && liveDesktop) {
                        clearWorkspaceDeclinedFor(liveDesktop, view.output, view.activity);
                        if (!Workspace.screens.includes(view.output)) {
                            preserveWorkspaceBaselines(view, liveDesktop);
                        }
                    }
                    delete workspaceDwindleViews[key];
                    delete workspaceDwindleSettled[key];
                }
            }
            for (const id of Object.keys(workspaceFloatingBaselines)) {
                const entry = workspaceFloatingBaselines[id];
                const desktop = Workspace.desktops.find(d => String(d.id) === entry?.desktopId);
                const w = entry?.window;
                const acts = Tiling.alive(w) ? (w.activities || []) : [];
                const actOk = Tiling.alive(w) && (acts.length === 0 || acts.includes(entry.activity));
                const deskOk = Tiling.alive(w) && !!desktop
                    && (w.onAllDesktops || (w.desktops || []).some(d => Tiling.desktopMatches(d, desktop)));
                if (!entry || !actOk || !deskOk || !w.output) {
                    delete workspaceFloatingBaselines[id];
                }
            }
        }

        function workspaceDwindleMemberView(id: string): var {
            return Object.values(workspaceDwindleViews).find(view => !!view.windows[id]);
        }

        function workspaceDwindleMemberViews(id: string): var {
            return Object.keys(workspaceDwindleViews).filter(key => !!workspaceDwindleViews[key]?.windows[id]);
        }

        function hasWorkspaceDwindleDesktopView(desktop: var): bool {
            if (!desktop) {
                return false;
            }
            if (Object.values(workspaceDwindleViews).some(view => Tiling.desktopMatches(view.desktop, desktop))) {
                return true;
            }
            const desktopId = String(desktop.id);
            return Object.values(workspaceFloatingBaselines).some(
                entry => entry && Tiling.alive(entry.window) && entry.desktopId === desktopId);
        }

        function workspaceDwindleViewForWindow(w: var): var {
            const id = String(w.internalId);
            const output = w.output;
            const desktop = output ? Workspace.currentDesktopForScreen(output) : null;
            const activity = String(Workspace.currentActivity);
            const activeView = desktop ? workspaceDwindleViews[workspaceDwindleKey(desktop, activity, output)] : null;
            if (activeView?.windows[id]) {
                return activeView;
            }
            return workspaceDwindleMemberView(id);
        }

        function recordSubmittedRects(view: var, cells: var): void {
            if (!view || !cells) {
                return;
            }
            if (!view.submittedRects) {
                view.submittedRects = Object.create(null);
            }
            for (const cell of cells) {
                if (cell && cell.id && cell.rect) {
                    view.submittedRects[cell.id] = cloneRect(cell.rect);
                }
            }
        }

        // Expected geometry for a workspace-tiled member: its zoomed MaximizeArea while zoomed,
        // its last submitted rect when sitting behind another zoomed member (so in-place peer
        // updates never falsely detach while external snaps still detach), or its planned cell rect.
        function expectedCellRect(view: var, id: string): var {
            if (!view) {
                return null;
            }
            if (view.zoomedId === id && view.zoomedRect) {
                return view.zoomedRect;
            }
            if (view.zoomedId && view.zoomedId !== id && view.submittedRects && view.submittedRects[id]) {
                return view.submittedRects[id];
            }
            const cell = view.cells?.find(c => c.id === id);
            return cell ? cell.rect : null;
        }

        // PlacementTracker can request the saved floats before screensChanged. Replace
        // those requests synchronously, before clients commit apparent external moves.
        // Later, a panel's strut can make checkWorkspacePosition rewrite even identical
        // rectangles as ordinary requests. Only refresh cells still in place then: KWin
        // requires a provider-owned request to restore the float when tiling ends.
        function recoverWorkspacePlacements(screensChanged = false): void {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return;
            }
            for (const view of Object.values(workspaceDwindleViews)) {
                if (!isWorkspaceViewLive(view) || view.activity !== String(Workspace.currentActivity)
                        || view.needsRefit || workspaceDwindleBatches[view.pendingRevision]?.restore
                        || !Tiling.sameRect(view.area, workspaceArea(view.output, view.desktop))) {
                    continue;
                }
                const cells = view.cells.map(({ id }) => ({ id: id, rect: expectedCellRect(view, id) }));
                if (cells.every(cell => canRefreshWorkspaceCell(view, cell, screensChanged))) {
                    const result = submitWorkspaceDwindle(view, cells, false, { splitZoom: view.zoomedId });
                    if (result === 2 && view.zoomedId) { // InvalidGeometry, e.g. a new maxSize
                        unzoomWorkspaceView(view);
                    }
                }
            }
        }

        // KWin also tracks the frame restored after fullscreen or maximize, which
        // can be a temporary master cell. It must never replace the user's saved float.
        function matchesWorkspaceReplay(member: var, rect: var, slack: real): bool {
            return Tiling.isOwnCell(member.floating, rect, slack)
                || Tiling.isOwnCell(member.restoreFrame, rect, slack);
        }

        function canRefreshWorkspaceCell(view: var, cell: var, allowReplay: bool): bool {
            const member = view.windows[cell.id];
            const w = member?.window;
            if (!Tiling.eligibleForStack(w) || !Tiling.onWorkspace(w, view.desktop, view.activity, view.output)
                    || w.move || w.resize || root.watched[cell.id]?.dragging) {
                return false;
            }
            const requested = root.requestedRect(w);
            const slack = landingSlack();
            // A client may not have committed its first configure yet. KWin can silently
            // supersede that revision on the next commit, after the last output event.
            return (allowReplay && matchesWorkspaceReplay(member, requested, slack))
                || (Tiling.isOwnCell(cell.rect, requested, slack)
                    && (Boolean(view.pendingRevision) || Tiling.isOwnCell(cell.rect, root.frameRect(w), slack)));
        }

        function unzoomWorkspaceView(view: var, submitCells = true, submitOptions = null): bool {
            if (!view || !view.zoomedId) {
                return false;
            }
            const prevZoomedId = view.zoomedId;
            const prevZoomedRect = view.zoomedRect;
            view.zoomedId = "";
            view.zoomedRect = null;
            if (!submitCells || !canPlaceWorkspaceDwindle || !view.cells || view.cells.length === 0) {
                return true;
            }
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (!liveDesktop || !Workspace.screens.includes(view.output)) {
                return true;
            }
            view.desktop = liveDesktop;
            if (workspaceDwindleDispatch) {
                view.needsRefit = true;
                Qt.callLater(refitWorkspaceLayouts);
                return true;
            }
            const key = workspaceDwindleKey(liveDesktop, view.activity, view.output);
            if (view.needsRefit) {
                const refitRes = refitWorkspaceView(view, tilingStackGap(), root.tilingSmartGaps(),
                    Tiling.masterFraction({ masterFraction: tilingMasterFraction() }), submitOptions);
                if (refitRes === 0) {
                    return true;
                }
                if (refitRes !== 6 && workspaceDwindleViews[key] === view && view.windows[prevZoomedId]) {
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
                return false;
            }
            const res = submitWorkspaceDwindle(view, view.cells, false, submitOptions);
            if (res !== 0) {
                if (res !== 6) {
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
                return false;
            }
            return true;
        }

        function toggleTileZoom(): bool {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return false;
            }
            const w = Workspace.activeWindow;
            if (!Tiling.alive(w)) {
                return false;
            }
            const id = String(w.internalId);
            const view = workspaceDwindleViewForWindow(w);
            if (!view || !view.windows[id] || !view.cells || view.cells.length <= 1) {
                return false;
            }
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (!liveDesktop || !Workspace.screens.includes(view.output)) {
                return false;
            }
            view.desktop = liveDesktop;
            if (view.zoomedId === id) {
                const osd = createShortcutOsd("view-restore", layoutModeLabel(view.mode));
                if (!unzoomWorkspaceView(view, true, { osd: osd })) {
                    cancelShortcutOsd(osd);
                    return false;
                }
                if (Tiling.alive(w) && Workspace.activeWindow !== w) {
                    Workspace.activeWindow = w;
                }
                armShortcutOsd(osd);
                return true;
            }
            if (view.zoomedId !== "") {
                if (!unzoomWorkspaceView(view, true)) {
                    return false;
                }
            }
            const area = workspaceArea(view.output, liveDesktop);
            const min = workspaceMinimum(w);
            if (!Tiling.feasibleInCell(min, area)) {
                return false;
            }
            const osd = createShortcutOsd("window-maximize", i18nd("plasmafusion", "Tile Zoom"));
            view.zoomedId = id;
            view.zoomedRect = cloneRect(area);
            const res = submitWorkspaceDwindle(view, [{ id: id, rect: area }], false, { osd: osd });
            if (res !== 0) {
                cancelShortcutOsd(osd);
                if (view.zoomedId === id) {
                    view.zoomedId = "";
                    view.zoomedRect = null;
                }
                return false;
            }
            view.focused = id;
            if (Tiling.alive(w)) {
                if (typeof Workspace.raiseWindow === "function") {
                    Workspace.raiseWindow(w);
                }
                if (Workspace.activeWindow !== w) {
                    Workspace.activeWindow = w;
                }
            }
            armShortcutOsd(osd);
            return true;
        }

        function activateTiledTarget(view: var, target: var): void {
            if (!Tiling.alive(target)) {
                return;
            }
            const targetId = String(target.internalId);
            if (view && view.zoomedId && view.zoomedId !== targetId) {
                unzoomWorkspaceView(view, true);
            }
            Workspace.activeWindow = target;
        }

        function rememberWorkspaceDwindleFocus(w: var): void {
            const id = String(w.internalId);
            const view = workspaceDwindleViewForWindow(w);
            if (view) {
                view.focused = id;
                if (view.zoomedId && view.zoomedId !== id) {
                    unzoomWorkspaceView(view, true);
                    if (Tiling.alive(w) && Workspace.activeWindow !== w) {
                        Workspace.activeWindow = w;
                    }
                }
            }
        }

        function eligibleForWorkspaceTiling(w: var, desktopId: string): bool {
            if (!Tiling.eligibleForStack(w) || Tiling.isX11Window(w)) {
                return false;
            }
            const id = String(w.internalId);
            if (manualTiles[id] === desktopId) {
                return true;
            }
            if (Tiling.isPictureInPicture(w) || root.autoFloatedWindow(w)) {
                return false;
            }
            return true;
        }

        function isWorkspaceViewTiled(desktopId: string, activityId: string, outputName: string): bool {
            const key = JSON.stringify([String(desktopId), String(activityId), String(outputName)]);
            const view = workspaceDwindleViews[key];
            return !!(view && view.cells && view.cells.length > 0);
        }

        function activeWorkspaceView(): var {
            if (!canPlaceWorkspaceDwindle) {
                return null;
            }
            pruneWorkspaceDwindleViews();
            const active = Workspace.activeWindow;
            if (Tiling.alive(active)) {
                const memberView = workspaceDwindleViewForWindow(active);
                if (memberView && memberView.cells.length > 0) {
                    return memberView;
                }
            }
            const output = viewOutput(active);
            const desktop = output ? Workspace.currentDesktopForScreen(output) : Workspace.currentDesktop;
            if (!output || !desktop) {
                return null;
            }
            const view = workspaceDwindleViews[workspaceDwindleKey(desktop, String(Workspace.currentActivity), output)];
            return view && view.cells.length > 0 ? view : null;
        }

        function liveViewWindows(view: var): var {
            const out = [];
            if (!view?.cells || !view.windows) {
                return out;
            }
            for (let i = 0; i < view.cells.length; ++i) {
                const member = view.windows[view.cells[i].id];
                if (member && Tiling.alive(member.window) && !member.window.minimized) {
                    out.push(member.window);
                }
            }
            return out;
        }

        function stackSlotsFor(output: var, desktopId: string, activity: string): var {
            return Object.values(workspaceFloatingBaselines)
                .filter(entry => entry.stackSlot && entry.stackSlot.output === output
                    && entry.desktopId === desktopId && entry.activity === activity)
                .map(entry => entry.stackSlot);
        }

        // A closed window leaves a permanent gap. A returning window fills its own slot.
        function closeStackSlot(id: string): void {
            const entry = workspaceFloatingBaselines[id];
            if (!entry?.stackSlot) {
                return;
            }
            for (const slot of stackSlotsFor(entry.stackSlot.output, entry.desktopId, entry.activity)) {
                if (slot.index > entry.stackSlot.index) {
                    --slot.index;
                }
            }
        }

        // Visible cells close ranks during fullscreen or maximize. Count earlier absences
        // when saving a slot, then discount those still absent when the window returns.
        function reservedStackSlots(view: var): var {
            return stackSlotsFor(view.output, String(view.desktop.id), view.activity)
                .map(slot => slot.index)
                .sort((a, b) => a - b);
        }

        function workspaceStackSlot(view: var, id: string): var {
            let index = view.cells.findIndex(cell => cell.id === id);
            for (const reserved of reservedStackSlots(view)) {
                if (reserved <= index) {
                    ++index;
                }
            }
            return { output: view.output, index: index };
        }

        function workspaceWindowContextChanged(w: var): void {
            if (root.going || workspaceDwindleDispatch || !Tiling.alive(w)) {
                return;
            }
            const id = String(w.internalId);
            clearWorkspaceDeclinedWindow(id);
            if (manualFloats[id]) {
                const keptDesktop = !w.onAllDesktops && (w.desktops || []).some(d => String(d.id) === manualFloats[id]);
                if (!keptDesktop) {
                    delete manualFloats[id];
                }
            }
            if (manualTiles[id]) {
                const keptTileDesktop = !w.onAllDesktops && (w.desktops || []).some(d => String(d.id) === manualTiles[id]);
                if (!keptTileDesktop) {
                    delete manualTiles[id];
                    delete pendingWorkspaceAdds[id];
                }
            }
            const baseline = workspaceFloatingBaselines[id];
            if (baseline) {
                const baselineDesktop = Workspace.desktops.find(d => String(d.id) === baseline.desktopId);
                const acts = w.activities || [];
                const actOk = acts.length === 0 || acts.includes(baseline.activity);
                const deskOk = !!baselineDesktop
                    && (w.onAllDesktops || (w.desktops || []).some(d => Tiling.desktopMatches(d, baselineDesktop)));
                if (!actOk || !deskOk || !w.output) {
                    delete workspaceFloatingBaselines[id];
                }
            }
            let changed = false;
            const expanded = w.fullScreen || w.maximizeMode !== 0;
            const excludedState = expanded || !!w.tile
                || Boolean(w.keepAbove) || Boolean(w.minimized)
                || Boolean(w.skipTaskbar) || Boolean(w.skipSwitcher);
            if (excludedState && pendingWorkspaceAdds[id]) {
                delete pendingWorkspaceAdds[id];
                delete manualTiles[id];
            }
            for (const key of workspaceDwindleMemberViews(id)) {
                const view = workspaceDwindleViews[key];
                if (!view) {
                    continue;
                }
                const liveDesktop = resolveLiveDesktop(view.desktop);
                if (liveDesktop) {
                    view.desktop = liveDesktop;
                }
                if (!Workspace.screens.includes(view.output) || !liveDesktop || excludedState
                        || !Tiling.onWorkspace(w, liveDesktop, view.activity, view.output)) {
                    // An all-activities window may leave several views. Keep the slot and
                    // baseline of the active one regardless of their creation order.
                    if (excludedState && liveDesktop && Workspace.screens.includes(view.output)
                            && Tiling.onWorkspace(w, liveDesktop, view.activity, view.output)
                            && (view.activity === String(Workspace.currentActivity)
                                || workspaceFloatingBaselines[id]?.activity !== String(Workspace.currentActivity))
                            && view.windows[id]?.floating) {
                        workspaceFloatingBaselines[id] = {
                            window: w,
                            desktopId: String(liveDesktop.id),
                            activity: view.activity,
                            floating: cloneRect(view.windows[id].floating),
                            stackSlot: expanded && view.mode === "master-stack"
                                ? workspaceStackSlot(view, id) : null,
                            pendingRevision: "",
                            fromRestore: false
                        };
                    }
                    if (removeWindowFromWorkspaceView(key, id)) {
                        changed = true;
                    }
                }
            }
            if (changed) {
                reportSession();
            }
            if (canPlaceWorkspaceDwindle
                    && !w.onAllDesktops && w.desktops && w.desktops.length === 1
                    && w.output && Workspace.screens.includes(w.output)) {
                const destDesktop = resolveLiveDesktop(w.desktops[0]);
                const activity = String(Workspace.currentActivity);
                if (destDesktop && eligibleForWorkspaceTiling(w, String(destDesktop.id))
                        && Tiling.onWorkspace(w, destDesktop, activity, w.output)
                        && root.desktopLayout(String(destDesktop.id)) !== "floating") {
                    const destKey = workspaceDwindleKey(destDesktop, activity, w.output);
                    if (!workspaceDwindleViews[destKey]?.windows[id]) {
                        if (!Placement.settled(root.requestedRect(w), root.frameRect(w))) {
                            markAwaitingSettle(w, w.output, destDesktop);
                        }
                        Qt.callLater(reconcilePreferred, { output: w.output, desktop: destDesktop });
                    }
                }
            }
        }

        function workspaceArea(output: var, desktop: var): var {
            const area = Workspace.clientArea(Workspace.MaximizeArea, output, desktop);
            return { x: area.x, y: area.y, width: area.width, height: area.height };
        }

        function workspaceMinimum(w: var): var {
            if (!Tiling.alive(w)) {
                return { width: 1, height: 1 };
            }
            return typeof api.workspaceLayoutMinimum === "function"
                ? api.workspaceLayoutMinimum(w) : Tiling.minimumFrameSize(w);
        }

        // A window's frame changed. KWin keeps windows on the edges of their output's work area
        // when the area changes (Window::checkWorkspacePosition), and the area can change with no
        // workspace signal: after an output is added or removed, plasmashell gives its panels
        // back after screensChanged, and their struts move the area later. A desktop layout made
        // on the area of that moment is laid out again on the area it has now (0.9.0 release
        // round, two outputs: KWin moved the tiles to the panels' area, and the Master/Stack
        // windows overlapped by 26 px until the next layout change). Nothing is laid out while
        // every view's area is the one it was laid out on.
        // Only where the members' own handlers are connected (canResizeWidth): a drag, a maximize, an
        // output change must be seen for a refit to wait for them or drop the window.
        function workAreaMayHaveMoved(): void {
            if (canResizeWidth && canPlaceWorkspaceDwindle && !workAreaCheckQueued
                    && Object.keys(workspaceDwindleViews).length > 0) {
                workAreaCheckQueued = true;
                Qt.callLater(refitMovedWorkAreas);
            }
        }

        function refitMovedWorkAreas(): void {
            workAreaCheckQueued = false;
            if (root.going || workspaceDwindleDispatch) {
                return;
            }
            pruneWorkspaceDwindleViews();
            const activity = String(Workspace.currentActivity);
            // A layout that does not fit the new area, or that KWin refuses, is tried once from
            // here while the area stays the same (view.areaTried, the last area tried): a frame
            // change of any window must not try it again. A view already waiting for a refit
            // (needsRefit) is left to the triggers that retry it.
            const moved = Object.values(workspaceDwindleViews).filter(view => {
                if (view.activity !== activity || !view.area || view.needsRefit) {
                    return false;
                }
                const area = workspaceArea(view.output, view.desktop);
                return !Tiling.sameRect(area, view.area) && !(view.areaTried && Tiling.sameRect(area, view.areaTried));
            });
            // Not under a window the user is moving or resizing: the end of the drag asks again.
            if (moved.length === 0
                    || moved.some(view => Object.keys(view.windows).some(id => root.watched[id]?.dragging))) {
                return;
            }
            for (const view of moved) {
                view.areaTried = workspaceArea(view.output, view.desktop);
            }
            // Only these views: another view refused on its area, or waiting for a refit, stays as
            // it is.
            refitWorkspaceLayouts(moved);
        }

        function onConfigChanged(): void {
            if (root.going || !root.loaded) {
                return;
            }
            if (canPlaceWorkspaceDwindle && !workspaceDwindleDispatch) {
                pruneWorkspaceDwindleViews();
                let detachedAny = false;
                for (const key of Object.keys(workspaceDwindleViews)) {
                    const view = workspaceDwindleViews[key];
                    if (!view) {
                        continue;
                    }
                    const liveDesktop = resolveLiveDesktop(view.desktop);
                    if (!liveDesktop) {
                        continue;
                    }
                    const desktopId = String(liveDesktop.id);
                    for (const id of Object.keys(view.windows)) {
                        const member = view.windows[id];
                        if (!member || !Tiling.alive(member.window)) {
                            continue;
                        }
                        if (manualTiles[id] !== desktopId && root.autoFloatedWindow(member.window)) {
                            const saved = cloneRect(member.floating);
                            if (removeWindowFromWorkspaceView(key, id, false)) {
                                detachedAny = true;
                                if (saved && Workspace.screens.includes(view.output)) {
                                    member.window.frameGeometry = Qt.rect(saved.x, saved.y, saved.width, saved.height);
                                }
                            }
                        }
                    }
                }
                refitWorkspaceLayouts();
                if (detachedAny) {
                    reportSession();
                }
            }
            if (session.active) {
                relayout();
            }
        }

        function refitWorkspaceView(view: var, configuredGap: int, smartGaps: bool, configuredFraction: real,
                                    submitOptions = null): int {
            if (!view || view.activity !== String(Workspace.currentActivity)) {
                return -1;
            }
            const area = workspaceArea(view.output, view.desktop);
            const gap = Tiling.effectiveGap(configuredGap, view.cells.length, smartGaps);
            const prevBaseFraction = view.baseFraction !== undefined ? view.baseFraction : view.fraction;
            const baseFractionChanged = Math.abs(configuredFraction - prevBaseFraction) >= 0.0001;
            const fractionChanged = (view.mode === "master-stack" && baseFractionChanged)
                || (view.mode === "columns" && (view.columnFocusFraction || 0) > 0 && baseFractionChanged);
            const nextFraction = (view.mode === "master-stack" && baseFractionChanged)
                ? configuredFraction : view.fraction;
            const nextColFocusId = view.mode === "columns" && view.columnFocusId && view.windows[view.columnFocusId]
                ? view.columnFocusId : "";
            const nextColFocusFraction = view.mode === "columns" && nextColFocusId !== ""
                ? (baseFractionChanged ? (configuredFraction > 0.5 ? configuredFraction : 0.60)
                    : (view.columnFocusFraction || 0))
                : 0;
            const gapChanged = view.gap !== gap
                || (view.configuredGap !== undefined ? view.configuredGap !== configuredGap : false)
                || Boolean(view.smartGaps) !== smartGaps;
            if (!view.needsRefit && Tiling.sameRect(area, view.area) && !gapChanged && !fractionChanged) {
                if (view.mode === "columns" && baseFractionChanged) {
                    view.baseFraction = configuredFraction;
                }
                return -1;
            }
            const minimumFor = id => workspaceMinimum(view.windows[id].window);
            const ids = view.cells.map(cell => cell.id);
            const plan = view.mode === "master-stack"
                ? Tiling.planWorkspaceMasterStack(ids, ids[0], area, gap, nextFraction, minimumFor)
                : view.mode === "columns"
                    ? Tiling.planWorkspaceColumns(ids, nextColFocusId, area, gap, nextColFocusFraction, minimumFor)
                    : view.needsRefit || view.gap !== gap
                        ? Dwindle.planEntry(ids, view.focused, area, gap, minimumFor)
                        : { tree: view.tree, cells: Dwindle.resizeCells(view.tree, view.cells, view.area,
                              area, gap, minimumFor) };
            if (!plan?.cells) {
                return -1;
            }
            const prevTree = view.tree;
            const prevCells = view.cells;
            const prevArea = view.area;
            const prevGap = view.gap;
            const prevConfiguredGap = view.configuredGap;
            const prevSmartGaps = view.smartGaps;
            const prevFraction = view.fraction;
            const prevBase = view.baseFraction;
            const prevColFocusId = view.columnFocusId || "";
            const prevColFocusFraction = view.columnFocusFraction || 0;
            const prevNeedsRefit = view.needsRefit;
            const prevZoomedId = view.zoomedId || "";
            const prevZoomedRect = view.zoomedRect || null;
            view.tree = plan.tree;
            view.cells = plan.cells;
            view.area = area;
            view.gap = gap;
            view.configuredGap = configuredGap;
            view.smartGaps = smartGaps;
            view.fraction = nextFraction;
            view.columnFocusId = nextColFocusId;
            view.columnFocusFraction = nextColFocusFraction;
            if (baseFractionChanged || view.baseFraction === undefined) {
                view.baseFraction = configuredFraction;
            }
            view.needsRefit = false;
            let res = 0;
            if (prevZoomedId && view.windows[prevZoomedId]) {
                view.zoomedRect = cloneRect(area);
                res = submitWorkspaceDwindle(view, [{ id: prevZoomedId, rect: area }], false, submitOptions);
                if (res !== 0 && res !== 6) {
                    view.zoomedId = "";
                    view.zoomedRect = null;
                    res = submitWorkspaceDwindle(view, plan.cells, false, submitOptions);
                }
            } else {
                res = submitWorkspaceDwindle(view, plan.cells, false, submitOptions);
            }
            if (res !== 0) {
                if (res !== 6 || view.cells === plan.cells) {
                    view.tree = prevTree;
                    view.cells = prevCells;
                    view.area = prevArea;
                    view.gap = prevGap;
                    view.configuredGap = prevConfiguredGap;
                    view.smartGaps = prevSmartGaps;
                    view.fraction = prevFraction;
                    view.baseFraction = prevBase;
                    view.columnFocusId = prevColFocusId;
                    view.columnFocusFraction = prevColFocusFraction;
                    view.needsRefit = prevNeedsRefit;
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
            } else if (!Tiling.sameRect(area, prevArea) || prevGap !== gap || fractionChanged) {
                clearWorkspaceDeclinedFor(view.desktop, view.output);
            }
            return res;
        }

        // `only`: the views to refit (refitMovedWorkAreas()); every view when it is not given.
        function refitWorkspaceLayouts(only = null): void {
            if (root.going || workspaceDwindleDispatch) {
                return;
            }
            pruneWorkspaceDwindleViews();
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const configuredFraction = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            const live = Object.values(workspaceDwindleViews);
            for (const view of (only ? only.filter(view => live.includes(view)) : live)) {
                refitWorkspaceView(view, configuredGap, smartGaps, configuredFraction, null);
            }
        }

        function promoteWorkspaceMaster(): void {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return;
            }
            const w = Workspace.activeWindow;
            if (!Tiling.alive(w)) {
                return;
            }
            const id = String(w.internalId);
            const view = workspaceDwindleViewForWindow(w);
            if (!view || (view.mode !== "master-stack" && view.mode !== "columns")) {
                return;
            }
            const order = view.cells.map(cell => cell.id);
            const index = order.indexOf(id);
            if (index <= 0) {
                if (view.zoomedId) {
                    unzoomWorkspaceView(view, true);
                }
                return;
            }
            if (view.mode === "columns") {
                order.splice(index, 1);
                order.unshift(id);
            } else {
                order[index] = order[0];
                order[0] = id;
            }
            const area = workspaceArea(view.output, view.desktop);
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const gap = Tiling.effectiveGap(configuredGap, order.length, smartGaps);
            const minimumFor = member => workspaceMinimum(view.windows[member].window);
            const colFocusId = view.columnFocusId && order.includes(view.columnFocusId) ? view.columnFocusId : "";
            const colFocusFrac = colFocusId !== "" ? (view.columnFocusFraction || 0) : 0;
            const plan = view.mode === "columns"
                ? Tiling.planWorkspaceColumns(order, colFocusId, area, gap, colFocusFrac, minimumFor)
                : Tiling.planWorkspaceMasterStack(order, id, area, gap, view.fraction, minimumFor);
            if (plan) {
                const prevCells = view.cells;
                const prevArea = view.area;
                const prevGap = view.gap;
                const prevConfiguredGap = view.configuredGap;
                const prevSmartGaps = view.smartGaps;
                const prevZoomedId = view.zoomedId || "";
                const prevZoomedRect = view.zoomedRect || null;
                view.cells = plan.cells;
                view.area = area;
                view.gap = gap;
                view.configuredGap = configuredGap;
                view.smartGaps = smartGaps;
                view.zoomedId = "";
                view.zoomedRect = null;
                const res = submitWorkspaceDwindle(view, plan.cells, false);
                if (res !== 0 && (res !== 6 || view.cells === plan.cells)) {
                    view.cells = prevCells;
                    view.area = prevArea;
                    view.gap = prevGap;
                    view.configuredGap = prevConfiguredGap;
                    view.smartGaps = prevSmartGaps;
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
            }
        }

        // "Toggle Master Column Width" on a desktop laid out from the layout menu: its Master/Stack
        // view switches between the configured MasterFraction and the alternate (60 %, or 40 % when
        // the setting is above 50 %), as the transient tiler's toggle does. On a Columns view it
        // toggles between Equal widths and Focused-Wide anchored on the active column at toggle
        // time. Returns whether the shown desktop has such a layout, so that the transient tiler
        // is not asked as well.
        function toggleWorkspaceMasterWidth(): bool {
            if (!canPlaceWorkspaceDwindle) {
                return false;
            }
            pruneWorkspaceDwindleViews();
            const output = viewOutput(Workspace.activeWindow);
            const desktop = output ? Workspace.currentDesktopForScreen(output) : null;
            const view = desktop
                ? workspaceDwindleViews[workspaceDwindleKey(desktop, String(Workspace.currentActivity), output)] : null;
            if (!view) {
                return false;
            }
            if ((view.mode !== "master-stack" && view.mode !== "columns")
                    || view.cells.length < 2 || workspaceDwindleDispatch) {
                return true;
            }
            const initial = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            const order = view.cells.map(cell => cell.id);
            const area = workspaceArea(view.output, view.desktop);
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const gap = Tiling.effectiveGap(configuredGap, order.length, smartGaps);
            const minimumFor = member => workspaceMinimum(view.windows[member].window);
            let plan = null;
            let nextFraction = view.fraction;
            let nextColFocusId = view.columnFocusId || "";
            let nextColFocusFraction = view.columnFocusFraction || 0;
            if (view.mode === "columns") {
                const active = Workspace.activeWindow;
                const activeId = Tiling.alive(active) && view.windows[String(active.internalId)]
                    ? String(active.internalId)
                    : (view.windows[view.focused] ? view.focused : order[0]);
                const wideFraction = initial > 0.5 ? initial : 0.60;
                if (nextColFocusFraction > 0 && nextColFocusId === activeId) {
                    nextColFocusId = "";
                    nextColFocusFraction = 0;
                } else {
                    nextColFocusId = activeId;
                    nextColFocusFraction = wideFraction;
                }
                plan = Tiling.planWorkspaceColumns(order, nextColFocusId, area, gap,
                    nextColFocusFraction, minimumFor);
            } else {
                const alternate = initial <= 0.5 ? 0.6 : 0.4;
                nextFraction = Math.abs(view.fraction - initial) < 0.0001 ? alternate : initial;
                plan = Tiling.planWorkspaceMasterStack(order, order[0], area, gap, nextFraction, minimumFor);
            }
            if (!plan) {
                return true;
            }
            const prevCells = view.cells;
            const prevFraction = view.fraction;
            const prevColFocusId = view.columnFocusId || "";
            const prevColFocusFraction = view.columnFocusFraction || 0;
            const prevArea = view.area;
            const prevGap = view.gap;
            const prevConfiguredGap = view.configuredGap;
            const prevSmartGaps = view.smartGaps;
            const prevZoomedId = view.zoomedId || "";
            const prevZoomedRect = view.zoomedRect || null;
            view.cells = plan.cells;
            view.fraction = nextFraction;
            view.columnFocusId = nextColFocusId;
            view.columnFocusFraction = nextColFocusFraction;
            if (view.baseFraction === undefined) {
                view.baseFraction = initial;
            }
            view.area = area;
            view.gap = gap;
            view.configuredGap = configuredGap;
            view.smartGaps = smartGaps;
            view.zoomedId = "";
            view.zoomedRect = null;
            const res = submitWorkspaceDwindle(view, plan.cells, false);
            if (res !== 0 && (res !== 6 || view.cells === plan.cells)) {
                view.cells = prevCells;
                view.fraction = prevFraction;
                view.columnFocusId = prevColFocusId;
                view.columnFocusFraction = prevColFocusFraction;
                view.area = prevArea;
                view.gap = prevGap;
                view.configuredGap = prevConfiguredGap;
                view.smartGaps = prevSmartGaps;
                view.zoomedId = prevZoomedId;
                view.zoomedRect = prevZoomedRect;
            }
            return true;
        }

        function markAwaitingSettle(w: var, output: var, desktop: var): void {
            if (root.going || !Tiling.alive(w) || !output || !desktop) {
                return;
            }
            const watch = root.watched[String(w.internalId)];
            if (!watch) {
                return;
            }
            watch.autotileOnSettle = true;
            watch.autotileTarget = { output: output, desktop: desktop };
            watch.autotileSettleTries = 0;
            autotileSettleRetry.restart();
        }

        function retryUnsettledAutotile(): void {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return;
            }
            const activity = String(Workspace.currentActivity);
            let needMore = false;
            for (const key of Object.keys(root.watched)) {
                const entry = root.watched[key];
                if (!entry || !entry.autotileOnSettle || !entry.autotileTarget) {
                    continue;
                }
                const w = entry.w;
                if (!Tiling.alive(w) || workspaceDwindleOwns(w)) {
                    entry.autotileOnSettle = false;
                    entry.autotileTarget = null;
                    entry.autotileSettleTries = 0;
                    continue;
                }
                const desktop = resolveLiveDesktop(entry.autotileTarget.desktop);
                const output = entry.autotileTarget.output;
                if (!desktop || !output || !Workspace.screens.includes(output)
                        || root.desktopLayout(String(desktop.id)) === "floating"
                        || !eligibleForWorkspaceTiling(w, String(desktop.id))
                        || manualFloats[key] === String(desktop.id)) {
                    entry.autotileOnSettle = false;
                    entry.autotileTarget = null;
                    entry.autotileSettleTries = 0;
                    continue;
                }
                if (Placement.settled(root.requestedRect(w), root.frameRect(w))) {
                    entry.autotileOnSettle = false;
                    entry.autotileTarget = null;
                    entry.autotileSettleTries = 0;
                    reconcilePreferred({ output: output, desktop: desktop });
                } else if (workspaceBaselineMatches(workspaceFloatingBaselines[key], String(desktop.id), activity)) {
                    // A client whose size-hint rounding keeps frameGeometry slightly off
                    // requestedGeometry already has its true pre-tiling baseline preserved.
                    entry.autotileOnSettle = false;
                    entry.autotileTarget = null;
                    entry.autotileSettleTries = 0;
                    workspaceFloatingBaselines[key].fromRestore = true;
                    addWorkspaceDwindleWindow(w, null, false);
                } else if ((entry.autotileSettleTries || 0) < 4) {
                    entry.autotileSettleTries = (entry.autotileSettleTries || 0) + 1;
                    needMore = true;
                } else {
                    entry.autotileOnSettle = false;
                    entry.autotileTarget = null;
                    entry.autotileSettleTries = 0;
                }
            }
            if (needMore) {
                autotileSettleRetry.restart();
            }
        }

        function scheduleWorkspaceAddRetry(w: var, remembered: var, allowOverflow: bool): bool {
            if (root.going || !Tiling.alive(w)) {
                return false;
            }
            const id = String(w.internalId);
            const prev = pendingWorkspaceAdds[id];
            const attempts = prev ? prev.attempts : 0;
            if (attempts >= root.admitRetryLimit) {
                delete pendingWorkspaceAdds[id];
                return false;
            }
            pendingWorkspaceAdds[id] = {
                w: w,
                remembered: remembered ? cloneRect(remembered) : null,
                allowOverflow: Boolean(allowOverflow),
                attempts: attempts + 1
            };
            workspaceAddRetry.restart();
            return true;
        }

        function retryWorkspaceAdds(): void {
            if (root.going || !canPlaceWorkspaceDwindle) {
                pendingWorkspaceAdds = ({});
                return;
            }
            const keys = Object.keys(pendingWorkspaceAdds);
            for (let i = 0; i < keys.length; ++i) {
                const id = keys[i];
                const entry = pendingWorkspaceAdds[id];
                if (!entry) {
                    continue;
                }
                if (!Tiling.alive(entry.w)) {
                    delete pendingWorkspaceAdds[id];
                    delete manualTiles[id];
                    continue;
                }
                const admitted = addWorkspaceDwindleWindow(entry.w, entry.remembered, entry.allowOverflow);
                if (admitted || pendingWorkspaceAdds[id] === entry) {
                    delete pendingWorkspaceAdds[id];
                }
                if (!admitted && !pendingWorkspaceAdds[id]) {
                    delete manualTiles[id];
                }
            }
        }

        function addWorkspaceDwindleWindow(w: var, remembered: var, allowOverflow = true): bool {
            const output = w.output;
            const desktop = output && !w.onAllDesktops && w.desktops && w.desktops.length === 1
                ? resolveLiveDesktop(w.desktops[0]) : null;
            const activity = String(Workspace.currentActivity);
            if (!root.loaded || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch || !desktop
                    || !eligibleForWorkspaceTiling(w, String(desktop.id))
                    || holds(w) || nativeKeeps(w)
                    || !Tiling.onWorkspace(w, desktop, activity, output)) {
                return false;
            }
            const mode = root.desktopLayout(String(desktop.id));
            if (mode === "floating") {
                clearWorkspaceDeclinedWindow(String(w.internalId), activity);
                return false;
            }
            if (manualFloats[String(w.internalId)] === String(desktop.id)) {
                return false;
            }
            const key = workspaceDwindleKey(desktop, activity, output);
            const view = workspaceDwindleViews[key];
            if (!view) {
                let admitted = false;
                let reason = "";
                applyWorkspaceMode({ desktop: desktop, activity: activity, output: output, mode: mode,
                                     window: Workspace.activeWindow, incoming: w, remembered: remembered },
                                   (result, why) => {
                                       admitted = result === "done";
                                       reason = why || "";
                                   });
                if (!admitted) {
                    if (reason === "layout-busy") {
                        scheduleWorkspaceAddRetry(w, remembered, allowOverflow);
                    } else {
                        markWorkspaceDeclined(w, desktop, output);
                    }
                }
                return admitted;
            }
            const id = String(w.internalId);
            if (view.windows[id]) {
                return true;
            }
            const area = workspaceArea(output, desktop);
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const configuredFraction = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            const currentGap = Tiling.effectiveGap(configuredGap, view.cells.length, smartGaps);
            const gapStale = view.gap !== currentGap
                || (view.configuredGap !== undefined ? view.configuredGap !== configuredGap : false)
                || Boolean(view.smartGaps) !== smartGaps;
            const prevBaseFraction = view.baseFraction !== undefined ? view.baseFraction : view.fraction;
            const fractionStale = (view.mode === "master-stack"
                    || (view.mode === "columns" && (view.columnFocusFraction || 0) > 0))
                && Math.abs(configuredFraction - prevBaseFraction) >= 0.0001;
            if (view.needsRefit || !Tiling.sameRect(area, view.area) || gapStale || fractionStale) {
                refitWorkspaceLayouts();
                const refittedGap = Tiling.effectiveGap(configuredGap, view.cells.length, smartGaps);
                if (view.needsRefit || !Tiling.sameRect(area, view.area) || view.gap !== refittedGap) {
                    return declineWorkspaceWindow(w, desktop, output);
                }
            }
            const nextGap = Tiling.effectiveGap(configuredGap, view.cells.length + 1, smartGaps);
            const focused = view.windows[view.focused] ? view.focused : view.cells[0]?.id ?? null;
            const minimumFor = member => workspaceMinimum(member === id ? w : view.windows[member].window);
            const currentIds = view.cells.map(cell => cell.id);
            const savedBaseline = workspaceFloatingBaselines[id];
            const baselineMatched = workspaceBaselineMatches(savedBaseline, String(desktop.id), activity);
            const slot = baselineMatched && savedBaseline.activity === activity
                && savedBaseline.stackSlot?.output === output ? savedBaseline.stackSlot : null;
            let plan = null;
            if (view.mode === "dwindle") {
                plan = Dwindle.planInsertion(view.tree, view.cells, focused, id, area, nextGap, minimumFor);
            } else if (view.mode === "columns") {
                const colIds = currentIds.slice();
                const activeIdx = focused ? colIds.indexOf(focused) : -1;
                if (activeIdx >= 0) {
                    colIds.splice(activeIdx + 1, 0, id);
                } else {
                    colIds.push(id);
                }
                const colFocusId = view.columnFocusId && colIds.includes(view.columnFocusId) ? view.columnFocusId : "";
                const colFocusFrac = colFocusId !== "" ? (view.columnFocusFraction || 0) : 0;
                plan = Tiling.planWorkspaceColumns(colIds, colFocusId, area, nextGap, colFocusFrac, minimumFor);
            } else {
                const index = slot
                    ? slot.index - reservedStackSlots(view).filter(i => i < slot.index).length
                    : currentIds.length;
                currentIds.splice(index, 0, id);
                plan = Tiling.planWorkspaceMasterStack(currentIds, currentIds[0],
                    area, nextGap, view.fraction, minimumFor);
            }
            if (!plan) {
                return allowOverflow
                    ? overflowWorkspaceWindow(w, remembered, view)
                    : declineWorkspaceWindow(w, desktop, output);
            }
            const fallbackFloatingRect = baselineMatched
                ? cloneRect(savedBaseline.floating) : existingWorkspaceFloating(id, desktop, activity);
            const prevTree = view.tree;
            const prevCells = view.cells;
            const prevFocused = view.focused;
            const prevGap = view.gap;
            const prevConfiguredGap = view.configuredGap;
            const prevSmartGaps = view.smartGaps;
            const prevZoomedId = view.zoomedId || "";
            const prevZoomedRect = view.zoomedRect || null;
            view.windows[id] = { window: w,
                restoreFrame: slot ? cloneRect(root.frameRect(w)) : null,
                floating: fallbackFloatingRect || remembered || cloneRect(root.frameRect(w)) };
            view.tree = plan.tree;
            view.cells = plan.cells;
            view.gap = nextGap;
            view.configuredGap = configuredGap;
            view.smartGaps = smartGaps;
            view.zoomedId = "";
            view.zoomedRect = null;
            if (Workspace.activeWindow === w || !view.focused) {
                view.focused = id;
            }
            const result = submitWorkspaceDwindle(view, plan.cells, false);
            if (result !== 0) {
                log("tiling: workspace admission was refused (" + result + ")");
                if (result !== 6 || view.cells === plan.cells) {
                    delete view.windows[id];
                    view.tree = prevTree;
                    view.cells = prevCells;
                    view.focused = prevFocused;
                    view.gap = prevGap;
                    view.configuredGap = prevConfiguredGap;
                    view.smartGaps = prevSmartGaps;
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
                // Superseded means a newer request owns the newcomer. Do not run the
                // ordinary remembered-placement fallback over that request.
                if (result === 6 || !Tiling.alive(w) || !Tiling.onWorkspace(w, desktop, activity, output)) {
                    return true;
                }
                // Busy (3): transient compositor contention; schedule a bounded retry instead
                // of permanently declining the window or showing a misleading size notice.
                if (result === 3) {
                    scheduleWorkspaceAddRetry(w, remembered, allowOverflow);
                    return false;
                }
                return declineWorkspaceWindow(w, desktop, output);
            }
            if (baselineMatched) {
                delete workspaceFloatingBaselines[id];
            }
            delete pendingWorkspaceAdds[id];
            clearWorkspaceDeclinedWindow(id, activity);
            reportSession();
            return true;
        }

        function notifyWorkspaceLayout(message: string): void {
            // The session bus notification keeps a background launch discoverable without
            // redirecting the current view or keyboard focus.
            DBus.SessionBus.asyncCall({
                service: "org.freedesktop.Notifications", path: "/org/freedesktop/Notifications",
                iface: "org.freedesktop.Notifications", member: "Notify", signature: "(susssasa{sv}i)",
                arguments: ["Plasma Fusion", 0, "view-grid", i18nd("plasmafusion", "Workspace layout"),
                            message, [], {}, -1]
            });
        }

        function declineWorkspaceWindow(w: var, desktop = null, output = null): bool {
            if (Tiling.alive(w)) {
                if (desktop && output) {
                    markWorkspaceDeclined(w, desktop, output);
                }
                notifyWorkspaceLayout(i18nd("plasmafusion", "The new window does not fit this layout. Make room or move it to another desktop."));
            }
            return false;
        }

        function overflowWorkspaceWindow(w: var, remembered: var, source: var): bool {
            if (source.mode !== "dwindle") {
                return declineWorkspaceWindow(w, source.desktop, source.output);
            }
            const output = source.output;
            const sourceId = String(source.desktop.id);
            const id = String(w.internalId);
            const min = workspaceMinimum(w);
            const empty = desktop => !Workspace.stackingOrder.some(other => other !== w && Tiling.alive(other)
                && other.normalWindow && !other.transient && other.output === output
                && Tiling.userWindow(other) && !other.onAllDesktops && !other.keepAbove
                && (!(other.activities || []).length || source.activity === ""
                    || (other.activities || []).includes(source.activity))
                && (other.desktops || []).some(candidate => Tiling.desktopMatches(candidate, desktop)));
            const desktops = Workspace.desktops;
            const selected = Dwindle.overflowDesktop(desktops.map(desktop => ({
                id: String(desktop.id), mode: root.desktopLayout(String(desktop.id)), output: String(output.name),
                empty: empty(desktop), area: Workspace.clientArea(Workspace.MaximizeArea, output, desktop)
            })), sourceId, String(output.name), min);
            const destination = desktops.find(desktop => String(desktop.id) === selected);
            if (!destination || !empty(destination)) {
                return declineWorkspaceWindow(w, source.desktop, output);
            }
            const area = workspaceArea(output, destination);
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const gap = Tiling.effectiveGap(configuredGap, 1, smartGaps);
            const plan = Dwindle.planEntry([id], id, area, gap, () => min);
            if (!plan) {
                return declineWorkspaceWindow(w, source.desktop, output);
            }
            const key = workspaceDwindleKey(destination, source.activity, output);
            const windows = Object.create(null);
            const before = root.frameRect(w);
            windows[id] = { window: w, floating: remembered || cloneRect(before) };
            const next = { desktop: destination, activity: source.activity, output: output, windows: windows,
                           tree: plan.tree, cells: plan.cells, focused: id, mode: "dwindle", area: area,
                           gap: gap, configuredGap: configuredGap, smartGaps: smartGaps,
                           submittedRects: Object.create(null),
                           isSettled: false, overflowSource: source.desktop };
            const follows = Workspace.activeWindow === w;
            workspaceDwindleDispatch = next;
            try {
                w.desktops = [destination];
            } finally {
                workspaceDwindleDispatch = null;
                drainEarlyWorkspaceMismatches();
            }
            const stillOn = desktop => Tiling.alive(w) && Tiling.onWorkspace(w, desktop, source.activity, output);
            if (!stillOn(destination)) {
                return !stillOn(source.desktop) || declineWorkspaceWindow(w, source.desktop, output);
            }
            const focusAfterTransfer = Workspace.activeWindow;
            const result = empty(destination) ? submitWorkspaceDwindle(next, plan.cells, false) : 1;
            if (result === 6 || !stillOn(destination)) {
                return true;
            }
            if (result !== 0 || !empty(destination)) {
                const restored = result !== 0
                    || submitWorkspaceDwindle(next, [{ id: id, rect: before }], true) === 0;
                if (restored && stillOn(destination)) {
                    w.desktops = [source.desktop];
                }
                if (!stillOn(source.desktop)) {
                    return true;
                }
                return declineWorkspaceWindow(w, source.desktop, output);
            }
            workspaceDwindleViews[key] = next;
            clearWorkspaceDeclinedWindow(id, source.activity);
            if (follows && Workspace.activeWindow === focusAfterTransfer
                    && Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), source.desktop)) {
                Workspace.setCurrentDesktopForScreen(destination, output);
                if (Tiling.alive(w) && Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), destination)) {
                    Workspace.activeWindow = w;
                }
            } else if (typeof api.announceWorkspaceOverflow !== "function"
                    || !api.announceWorkspaceOverflow(w, output, destination, providerToken)) {
                notifyWorkspaceLayout(i18nd("plasmafusion", "The new window opened on %1.", String(destination.name || destination.id)));
            }
            reportSession();
            return true;
        }

        function removeWindowFromWorkspaceView(key: string, id: string, preferSiblingFocus = false): bool {
            const view = workspaceDwindleViews[key];
            if (!view?.windows[id]) {
                return false;
            }
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (liveDesktop) {
                view.desktop = liveDesktop;
            }
            if (!Workspace.screens.includes(view.output) || !liveDesktop) {
                if (liveDesktop && !Workspace.screens.includes(view.output)) {
                    preserveWorkspaceBaselines(view, liveDesktop);
                }
                delete workspaceDwindleViews[key];
                delete workspaceDwindleSettled[key];
                return true;
            }
            const remaining = view.cells.filter(cell => cell.id !== id);
            if (remaining.length === 0) {
                delete view.windows[id];
                view.submittedRects = Object.create(null);
                view.tree = null;
                view.cells = [];
                view.zoomedId = "";
                view.zoomedRect = null;
                view.columnFocusId = "";
                view.columnFocusFraction = 0;
                clearWorkspaceDeclinedFor(liveDesktop, view.output, view.activity);
                delete workspaceDwindleViews[key];
                delete workspaceDwindleSettled[key];
                return true;
            }
            const closingWin = view.windows[id].window;
            const activeWin = Workspace.activeWindow;
            const isCurrentView = view.activity === String(Workspace.currentActivity)
                && Tiling.desktopMatches(Workspace.currentDesktopForScreen(view.output), liveDesktop);
            const wasFocusedHere = Boolean(preferSiblingFocus) && !root.going && isCurrentView
                && (activeWin === closingWin
                    || ((!activeWin || !Tiling.alive(activeWin)) && view.focused === id));
            let siblingId = "";
            if (view.mode === "dwindle" && view.tree) {
                const sibs = Dwindle.siblingIds(view.tree, id);
                for (let i = 0; i < sibs.length; ++i) {
                    const member = view.windows[sibs[i]];
                    if (member && Tiling.alive(member.window) && !member.window.minimized) {
                        siblingId = sibs[i];
                        break;
                    }
                }
            } else {
                const oldIdx = view.cells.findIndex(c => c.id === id);
                if (oldIdx >= 0) {
                    const nextIdx = Math.min(oldIdx, remaining.length - 1);
                    const candidate = remaining[nextIdx];
                    const member = candidate ? view.windows[candidate.id] : null;
                    if (member && Tiling.alive(member.window) && !member.window.minimized) {
                        siblingId = candidate.id;
                    }
                }
            }
            if (!siblingId) {
                for (let i = 0; i < remaining.length; ++i) {
                    const member = view.windows[remaining[i].id];
                    if (member && Tiling.alive(member.window) && !member.window.minimized) {
                        siblingId = remaining[i].id;
                        break;
                    }
                }
            }
            const siblingWin = siblingId ? view.windows[siblingId]?.window : null;
            const area = workspaceArea(view.output, liveDesktop);
            const minimumFor = member => member === id ? { width: 1, height: 1 }
                : workspaceMinimum(view.windows[member].window);
            if (view.activity !== String(Workspace.currentActivity)) {
                delete view.windows[id];
                if (view.submittedRects) {
                    delete view.submittedRects[id];
                }
                view.tree = Dwindle.remove(view.tree, id);
                view.cells = remaining;
                if (view.focused === id) {
                    view.focused = siblingId || remaining[0].id;
                }
                if (view.mode === "columns" && (view.columnFocusId === id || remaining.length <= 1)) {
                    view.columnFocusId = "";
                    view.columnFocusFraction = 0;
                }
                if (view.zoomedId === id || remaining.length <= 1) {
                    view.zoomedId = "";
                    view.zoomedRect = null;
                }
                view.needsRefit = true;
                clearWorkspaceDeclinedFor(liveDesktop, view.output, view.activity);
                return true;
            }
            const wasZoomedSelf = view.zoomedId === id;
            const keepZoom = Boolean(view.zoomedId && !wasZoomedSelf && remaining.length >= 2 && view.windows[view.zoomedId]);
            if (!keepZoom) {
                view.zoomedId = "";
                view.zoomedRect = null;
            }
            if (view.mode === "columns" && (view.columnFocusId === id || remaining.length <= 1)) {
                view.columnFocusId = "";
                view.columnFocusFraction = 0;
            }
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const oldGap = view.gap !== undefined ? view.gap : configuredGap;
            const nextGap = Tiling.effectiveGap(configuredGap, remaining.length, smartGaps);
            const collapsed = view.mode === "dwindle"
                ? Dwindle.planRemoval(view.tree, view.cells, id, area, oldGap, minimumFor) : null;
            delete view.windows[id];
            if (view.submittedRects) {
                delete view.submittedRects[id];
            }
            view.tree = collapsed ? collapsed.tree : Dwindle.remove(view.tree, id);
            view.cells = remaining;
            if (view.focused === id) {
                view.focused = keepZoom ? view.zoomedId : (siblingId || remaining[0].id);
            }
            const remainingIds = view.cells.map(cell => cell.id);
            const colFocusId = view.columnFocusId && remainingIds.includes(view.columnFocusId) ? view.columnFocusId : "";
            const colFocusFrac = colFocusId !== "" ? (view.columnFocusFraction || 0) : 0;
            const cells = view.mode === "dwindle"
                ? collapsed?.cells
                : view.mode === "columns"
                    ? Tiling.planWorkspaceColumns(remainingIds, colFocusId, area, nextGap, colFocusFrac, minimumFor)?.cells
                    : Tiling.planWorkspaceMasterStack(remainingIds, view.cells[0]?.id,
                          area, nextGap, view.fraction, minimumFor)?.cells;
            if (keepZoom) {
                // Keep the zoomed window undisturbed while refreshing the underlying layout in place.
                if (cells) {
                    view.cells = cells;
                    view.area = area;
                    view.gap = nextGap;
                    view.configuredGap = configuredGap;
                    view.smartGaps = smartGaps;
                    view.needsRefit = false;
                } else {
                    view.needsRefit = true;
                }
                clearWorkspaceDeclinedFor(liveDesktop, view.output, view.activity);
                return true;
            }
            view.needsRefit = !cells || submitWorkspaceDwindle(view, cells, false) !== 0;
            if (!view.needsRefit) {
                view.cells = cells;
                view.area = area;
                view.gap = nextGap;
                view.configuredGap = configuredGap;
                view.smartGaps = smartGaps;
            } else {
                Qt.callLater(refitWorkspaceLayouts);
            }
            clearWorkspaceDeclinedFor(liveDesktop, view.output, view.activity);
            if (wasFocusedHere && siblingWin && Tiling.alive(siblingWin) && !siblingWin.minimized) {
                view.focused = siblingId;
                Workspace.activeWindow = siblingWin;
            }
            return true;
        }

        function removeWorkspaceDwindleWindow(w: var, preferSiblingFocus = false): bool {
            const id = String(w.internalId);
            clearWorkspaceDeclinedWindow(id);
            delete workspaceFloatingBaselines[id];
            const keys = workspaceDwindleMemberViews(id);
            if (keys.length === 0) {
                return false;
            }
            let removed = false;
            for (const key of keys) {
                if (removeWindowFromWorkspaceView(key, id, preferSiblingFocus)) {
                    removed = true;
                }
            }
            if (removed) {
                reportSession();
            }
            return removed;
        }

        function detachManualWorkspaceWindow(w: var, startFrame = null): bool {
            if (!canPlaceWorkspaceDwindle || !Tiling.alive(w)) {
                return false;
            }
            const id = String(w.internalId);
            const keys = workspaceDwindleMemberViews(id);
            if (keys.length === 0) {
                return false;
            }
            const currentFrame = root.frameRect(w);
            if (startFrame
                    && Math.abs(currentFrame.x - startFrame.x) <= 2
                    && Math.abs(currentFrame.y - startFrame.y) <= 2
                    && Math.abs(currentFrame.width - startFrame.width) <= 2
                    && Math.abs(currentFrame.height - startFrame.height) <= 2) {
                return false;
            }
            const slack = landingSlack();
            let movedDesktopId = "";
            let detached = false;
            for (const key of keys) {
                const view = workspaceDwindleViews[key];
                const expected = expectedCellRect(view, id);
                if (!view || (expected && Tiling.isOwnCell(expected, currentFrame, slack))) {
                    continue;
                }
                const liveDesktop = resolveLiveDesktop(view.desktop);
                if (liveDesktop && view.activity === String(Workspace.currentActivity)) {
                    movedDesktopId = String(liveDesktop.id);
                }
                if (removeWindowFromWorkspaceView(key, id, false)) {
                    detached = true;
                }
            }
            if (!detached) {
                return false;
            }
            delete workspaceFloatingBaselines[id];
            delete manualTiles[id];
            if (movedDesktopId !== "") {
                manualFloats[id] = movedDesktopId;
            }
            root.record(w, root.appIdOf(w));
            reportSession();
            return true;
        }

        // Detach a settled workspace-tiled window whose geometry was moved externally (e.g.,
        // plasmafusion-snap placing a 1/3 geometry snap) without fighting work-area moves or
        // terminal cell-size rounding.
        function maybeDetachExternalWorkspaceMove(entry: var, confirmed = false): bool {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch || !entry) {
                return false;
            }
            const w = entry.w;
            // On Wayland the fullscreen frame can arrive before fullScreenChanged. KWin
            // has already disabled moving and resizing by then. Leave the baseline and
            // slot for workspaceWindowContextChanged instead of recording a manual float.
            if (!Tiling.alive(w) || entry.dragging || w.move || w.resize
                    || (!w.moveable && !w.resizeable)) {
                return false;
            }
            // Skip maximize, fullscreen, tile, minimize, keepAbove, and scratchpad/hidden
            // transitions (including pending maximizeRequested before maximizeMode updates on
            // Wayland) so workspaceWindowContextChanged preserves the floating baseline cleanly.
            const state = root.stateOf(w, entry);
            if (!Placement.floating(state) || Boolean(w.keepAbove)
                    || state.skipTaskbar || state.skipSwitcher) {
                return false;
            }
            const id = String(w.internalId);
            const keys = workspaceDwindleMemberViews(id);
            if (keys.length === 0) {
                return false;
            }
            const frame = root.frameRect(w);
            const requested = root.requestedRect(w);
            if (!Placement.settled(requested, frame)) {
                return false;
            }
            const slack = landingSlack();
            let movedDesktopId = "";
            let detached = false;
            for (const key of keys) {
                const view = workspaceDwindleViews[key];
                if (!view || !view.isSettled || view.pendingRevision || view.needsRefit) {
                    continue;
                }
                const liveDesktop = resolveLiveDesktop(view.desktop);
                if (!liveDesktop || !Workspace.screens.includes(view.output)) {
                    continue;
                }
                if (!Tiling.sameRect(workspaceArea(view.output, liveDesktop), view.area)) {
                    continue;
                }
                const expected = expectedCellRect(view, id);
                if (!expected) {
                    continue;
                }
                if (Tiling.isOwnCell(expected, frame, slack)) {
                    continue;
                }
                if (requested && Tiling.isOwnCell(expected, requested, slack)) {
                    continue;
                }
                // A move without a resize can commit inside PlacementTracker::restore,
                // before screensChanged. Give that signal one turn to supersede the move.
                if (!confirmed && matchesWorkspaceReplay(view.windows[id], frame, slack)) {
                    Qt.callLater(() => {
                        if (root.watched[id] === entry) {
                            maybeDetachExternalWorkspaceMove(entry, true);
                        }
                    });
                    return false;
                }
                if (view.activity === String(Workspace.currentActivity)) {
                    movedDesktopId = String(liveDesktop.id);
                }
                if (removeWindowFromWorkspaceView(key, id, false)) {
                    detached = true;
                }
            }
            if (!detached) {
                return false;
            }
            delete workspaceFloatingBaselines[id];
            delete manualTiles[id];
            if (movedDesktopId !== "") {
                manualFloats[id] = movedDesktopId;
            }
            root.record(w, root.appIdOf(w));
            reportSession();
            return true;
        }

        function drainEarlyWorkspaceMismatches(): void {
            while (!workspaceDwindleDispatch) {
                const pending = Object.keys(workspaceDwindleEarlyMismatches);
                if (pending.length === 0) {
                    break;
                }
                const rev = pending[0];
                delete workspaceDwindleEarlyMismatches[rev];
                const batch = workspaceBatchForRevision(rev);
                if (batch) {
                    recoverWorkspaceLayoutBatch(batch);
                }
            }
        }

        function onWorkspaceLayoutMismatch(revision: var): void {
            const rev = String(revision);
            if (workspaceDwindleDispatch) {
                workspaceDwindleEarlyMismatches[rev] = true;
                return;
            }
            const batch = workspaceBatchForRevision(rev);
            if (batch) {
                recoverWorkspaceLayoutBatch(batch);
            }
        }

        function onWorkspaceLayoutSettled(revision: var): void {
            const batch = workspaceBatchForRevision(String(revision));
            if (!batch) {
                return;
            }
            const rev = batch.revision;
            if (String(batch.view.pendingRevision) !== rev) {
                cancelShortcutOsd(batch.osd);
                delete workspaceDwindleBatches[rev];
                return;
            }
            if (!batch.zoomRevision || workspaceBatchStatus(batch) === 1) {
                finishWorkspaceLayoutBatch(batch);
            }
        }

        function workspaceLayoutSnapshot(view: var): var {
            return { mode: view.mode, tree: view.tree,
                     cells: (view.cells || []).map(cell => ({ id: cell.id, rect: cloneRect(cell.rect) })),
                     windows: cloneWorkspaceWindows(view.windows),
                     focused: view.focused, fraction: view.fraction,
                     baseFraction: view.baseFraction !== undefined ? view.baseFraction : view.fraction,
                     columnFocusId: view.columnFocusId || "",
                     columnFocusFraction: view.columnFocusFraction || 0,
                     area: cloneRect(view.area),
                     gap: view.gap !== undefined ? view.gap : tilingStackGap(),
                     configuredGap: view.configuredGap !== undefined ? view.configuredGap : tilingStackGap(),
                     smartGaps: Boolean(view.smartGaps) };
        }

        function recoverWorkspaceLayoutBatch(batch: var): void {
            const view = batch.view;
            cancelShortcutOsd(batch.osd);
            if (root.going) {
                return;
            }
            const rev = String(batch.revision);
            delete workspaceDwindleBatches[rev];
            delete workspaceDwindleEarlyMismatches[rev];
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (liveDesktop) {
                view.desktop = liveDesktop;
            }
            if (!Workspace.screens.includes(view.output)
                    || !liveDesktop
                    || String(view.pendingRevision) !== rev) {
                return;
            }
            view.pendingRevision = 0;
            view.zoomedId = "";
            view.zoomedRect = null;
            const key = workspaceDwindleKey(liveDesktop, view.activity, view.output);
            const clearPendingBaselines = () => {
                for (const id of Object.keys(workspaceFloatingBaselines)) {
                    if (workspaceFloatingBaselines[id]?.pendingRevision === rev) {
                        delete workspaceFloatingBaselines[id];
                    }
                }
            };
            const area = workspaceArea(view.output, liveDesktop);
            const screens = root.screenRects();
            const collectLiveIds = (sourceWindows, ordering, allowMinimized) => {
                const live = [];
                for (const cell of ordering) {
                    const entry = sourceWindows[cell.id];
                    const w = entry?.window;
                    if (entry && Tiling.alive(w) && !w.fullScreen && w.maximizeMode === 0
                            && !w.tile && !w.move && !w.resize
                            && (!w.minimized || allowMinimized)
                            && Tiling.onWorkspace(w, liveDesktop, view.activity, view.output)) {
                        live.push(cell.id);
                    }
                }
                return live;
            };
            const floatingRectFor = member => {
                const rect = member.floating;
                const visible = Placement.onScreen(rect, screens) || Workspace.screens.length === 0;
                return visible ? cloneRect(rect) : {
                    x: Tiling.clamp(rect.x, area.x, area.x + Math.max(0, area.width - rect.width)),
                    y: Tiling.clamp(rect.y, area.y, area.y + Math.max(0, area.height - rect.height)),
                    width: rect.width, height: rect.height
                };
            };
            const applyFloatingDirect = (targetDesktop, restoreCells, sourceWindows) => {
                if (restoreCells.length === 0) {
                    return true;
                }
                const frames = restoreCells.map(cell => {
                    const r = cell.rect;
                    return { id: cell.id, frame: Qt.rect(r.x, r.y, r.width, r.height) };
                });
                if (typeof api.applyWorkspaceLayoutDetailed !== "function"
                        && api.applyWorkspaceLayout(view.output, targetDesktop, frames, true, providerToken) === 0) {
                    return true;
                }
                for (const frameItem of frames) {
                    const member = sourceWindows[frameItem.id];
                    if (Tiling.alive(member?.window)) {
                        member.window.frameGeometry = frameItem.frame;
                    }
                }
                return false;
            };
            const fallbackFloating = (sourceWindows, sourceOrdering, notify, direct) => {
                const ordered = [];
                const seen = Object.create(null);
                for (const cell of (sourceOrdering || [])) {
                    if (cell && cell.id && !seen[cell.id]) {
                        seen[cell.id] = true;
                        ordered.push(cell);
                    }
                }
                for (const id of Object.keys(sourceWindows || {})) {
                    if (!seen[id]) {
                        seen[id] = true;
                        ordered.push({ id: id });
                    }
                }
                const ids = collectLiveIds(sourceWindows || {}, ordered, true);
                const liveWindows = Object.create(null);
                const restoreCells = [];
                for (const id of ids) {
                    liveWindows[id] = { window: sourceWindows[id].window, floating: cloneRect(sourceWindows[id].floating) };
                    restoreCells.push({ id: id, rect: floatingRectFor(liveWindows[id]) });
                    if (root.watched[id]) {
                        root.watched[id].quietUntil = Date.now() + root.quietMillis;
                    }
                }
                if (view.overflowSource) {
                    const sourceDesktop = resolveLiveDesktop(view.overflowSource);
                    delete workspaceDwindleSettled[key];
                    delete workspaceDwindleViews[key];
                    const returnedWindows = Object.create(null);
                    const returnedCells = [];
                    if (sourceDesktop) {
                        for (let i = 0; i < ids.length; ++i) {
                            const id = ids[i];
                            const w = liveWindows[id].window;
                            if (Tiling.alive(w)) {
                                workspaceDwindleDispatch = view;
                                try {
                                    w.desktops = [sourceDesktop];
                                } finally {
                                    workspaceDwindleDispatch = null;
                                    drainEarlyWorkspaceMismatches();
                                }
                                if (Tiling.onWorkspace(w, sourceDesktop, view.activity, view.output)) {
                                    markWorkspaceDeclined(w, sourceDesktop, view.output, view.activity);
                                    returnedWindows[id] = liveWindows[id];
                                    returnedCells.push(restoreCells[i]);
                                }
                            }
                        }
                    }
                    const restoreTarget = sourceDesktop || liveDesktop;
                    const finalWindows = sourceDesktop ? returnedWindows : liveWindows;
                    const finalCells = sourceDesktop ? returnedCells : restoreCells;
                    if (finalCells.length > 0) {
                        const overflowRestoreView = {
                            desktop: restoreTarget, activity: view.activity, output: view.output,
                            windows: finalWindows, tree: null, cells: finalCells,
                            mode: "floating", pendingRevision: 0, restoreOnly: true
                        };
                        const submitted = submitWorkspaceDwindle(
                            overflowRestoreView, finalCells, true, { fallback: null, terminal: true });
                        if (submitted !== 0 && submitted !== 6) {
                            applyFloatingDirect(restoreTarget, finalCells, finalWindows);
                        }
                    }
                    if (notify) {
                        notifyWorkspaceLayout(i18nd("plasmafusion", "The new window does not fit this layout. Make room or move it to another desktop."));
                    }
                    reportSession();
                    return;
                }
                if (view.restoreOnly) {
                    if (direct) {
                        clearPendingBaselines();
                        applyFloatingDirect(liveDesktop, restoreCells, liveWindows);
                    } else if (ids.length > 0) {
                        const submitted = submitWorkspaceDwindle(view, restoreCells, true,
                            { fallback: null, terminal: true });
                        if (submitted !== 0 && submitted !== 6) {
                            clearPendingBaselines();
                            applyFloatingDirect(liveDesktop, restoreCells, liveWindows);
                        }
                    }
                    return;
                }
                clearPendingBaselines();
                view.windows = liveWindows;
                view.mode = "floating";
                view.tree = null;
                view.cells = restoreCells;
                view.focused = ids[0] || "";
                view.settled = null;
                delete workspaceDwindleSettled[key];
                delete workspaceDwindleViews[key];
                let accepted = ids.length === 0;
                if (!accepted) {
                    if (direct) {
                        accepted = applyFloatingDirect(liveDesktop, restoreCells, liveWindows);
                    } else {
                        const submitted = submitWorkspaceDwindle(
                            view, restoreCells, true, { fallback: null, terminal: true });
                        if (submitted === 6) {
                            return;
                        }
                        accepted = submitted === 0 || applyFloatingDirect(liveDesktop, restoreCells, liveWindows);
                    }
                }
                if (!accepted) {
                    const desktopId = String(liveDesktop.id);
                    for (const id of ids) {
                        const member = liveWindows[id];
                        if (member && Tiling.alive(member.window)) {
                            workspaceFloatingBaselines[id] = {
                                window: member.window,
                                desktopId: desktopId,
                                activity: view.activity,
                                floating: cloneRect(member.floating),
                                pendingRevision: "",
                                fromRestore: true
                            };
                        }
                    }
                }
                if (!accepted || notify) {
                    notifyWorkspaceLayout(i18nd("plasmafusion", "A window did not accept its tiled size. Make room or choose another layout before retrying."));
                }
                root.setDesktopLayout(String(liveDesktop.id), "floating");
                for (const otherKey of Object.keys(workspaceDwindleViews)) {
                    const other = workspaceDwindleViews[otherKey];
                    if (!other || other === view || other.activity !== view.activity
                            || !Tiling.desktopMatches(other.desktop, liveDesktop)) {
                        continue;
                    }
                    delete workspaceDwindleSettled[otherKey];
                    delete workspaceDwindleViews[otherKey];
                    const otherIds = collectLiveIds(other.windows || {}, other.cells || [], true);
                    const otherWindows = Object.create(null);
                    const otherArea = workspaceArea(other.output, liveDesktop);
                    const otherCells = [];
                    for (const id of otherIds) {
                        const member = other.windows[id];
                        otherWindows[id] = { window: member.window, floating: cloneRect(member.floating) };
                        const rect = member.floating;
                        const visible = Placement.onScreen(rect, screens) || Workspace.screens.length === 0;
                        otherCells.push({
                            id: id,
                            rect: visible ? cloneRect(rect) : {
                                x: Tiling.clamp(rect.x, otherArea.x, otherArea.x + Math.max(0, otherArea.width - rect.width)),
                                y: Tiling.clamp(rect.y, otherArea.y, otherArea.y + Math.max(0, otherArea.height - rect.height)),
                                width: rect.width, height: rect.height
                            }
                        });
                        if (root.watched[id]) {
                            root.watched[id].quietUntil = Date.now() + root.quietMillis;
                        }
                    }
                    if (otherCells.length > 0 && Workspace.screens.includes(other.output)) {
                        const restoreOther = {
                            desktop: liveDesktop, activity: other.activity, output: other.output,
                            windows: otherWindows, tree: null, cells: otherCells,
                            mode: "floating", pendingRevision: 0, restoreOnly: true
                        };
                        const submitted = submitWorkspaceDwindle(
                            restoreOther, otherCells, true, { fallback: null, terminal: true });
                        if (submitted === 0 && restoreOther.pendingRevision) {
                            const rev = String(restoreOther.pendingRevision);
                            const desktopId = String(liveDesktop.id);
                            for (const id of otherIds) {
                                const member = otherWindows[id];
                                if (member && Tiling.alive(member.window)) {
                                    workspaceFloatingBaselines[id] = {
                                        window: member.window,
                                        desktopId: desktopId,
                                        activity: other.activity,
                                        floating: cloneRect(member.floating),
                                        pendingRevision: rev,
                                        fromRestore: true
                                    };
                                }
                            }
                        } else if (submitted !== 0 && submitted !== 6) {
                            const detailedApi = typeof api.applyWorkspaceLayoutDetailed === "function";
                            const frames = otherCells.map(cell => ({
                                id: cell.id,
                                frame: Qt.rect(cell.rect.x, cell.rect.y, cell.rect.width, cell.rect.height)
                            }));
                            const fallbackOk = !detailedApi
                                && api.applyWorkspaceLayout(other.output, liveDesktop, frames, true, providerToken) === 0;
                            if (!fallbackOk) {
                                for (const frameItem of frames) {
                                    const member = otherWindows[frameItem.id];
                                    if (Tiling.alive(member?.window)) {
                                        member.window.frameGeometry = frameItem.frame;
                                    }
                                }
                                const desktopId = String(liveDesktop.id);
                                for (const id of otherIds) {
                                    const member = otherWindows[id];
                                    if (member && Tiling.alive(member.window)) {
                                        workspaceFloatingBaselines[id] = {
                                            window: member.window,
                                            desktopId: desktopId,
                                            activity: other.activity,
                                            floating: cloneRect(member.floating),
                                            pendingRevision: "",
                                            fromRestore: true
                                        };
                                    }
                                }
                            }
                        }
                    }
                }
                reportSession();
            };
            const batchWindows = batch.windows || view.windows || {};
            const batchOrdering = batch.cells || view.cells || [];
            if (batch.terminal || batch.isRecovery) {
                fallbackFloating(batchWindows, batchOrdering, !view.restoreOnly, true);
                return;
            }
            const previous = batch.previous;
            if (previous && previous.mode !== "floating") {
                const prevWindows = previous.windows || {};
                const prevOrdering = previous.cells || [];
                const prevIds = collectLiveIds(prevWindows, prevOrdering, true);
                if (prevIds.length > 0) {
                    const prevLiveWindows = Object.create(null);
                    for (const id of prevIds) {
                        prevLiveWindows[id] = { window: prevWindows[id].window, floating: cloneRect(prevWindows[id].floating) };
                    }
                    const minimumFor = id => workspaceMinimum(prevLiveWindows[id].window);
                    const configuredGap = tilingStackGap();
                    const smartGaps = root.tilingSmartGaps();
                    const recoveryGap = Tiling.effectiveGap(configuredGap, prevIds.length, smartGaps);
                    // The settled layout's master width (overflow views' snapshots carry none).
                    const settledFraction = previous.fraction || 0.5;
                    const prevColFocusId = previous.mode === "columns" && previous.columnFocusId
                        && prevIds.includes(previous.columnFocusId) ? previous.columnFocusId : "";
                    const prevColFocusFrac = prevColFocusId !== "" ? (previous.columnFocusFraction || 0) : 0;
                    let plan = null;
                    if (previous.mode === "dwindle") {
                        const reusable = previous.tree && prevIds.length === prevOrdering.length
                            && Tiling.sameRect(area, previous.area)
                            && prevOrdering.every(cell => Dwindle.fits(cell.rect, minimumFor(cell.id)));
                        plan = reusable
                            ? { tree: previous.tree, cells: prevOrdering.map(cell => ({ id: cell.id, rect: cloneRect(cell.rect) })) }
                            : Dwindle.planEntry(prevIds, previous.focused, area, recoveryGap, minimumFor);
                    } else if (previous.mode === "columns") {
                        plan = Tiling.planWorkspaceColumns(prevIds, prevColFocusId, area, recoveryGap,
                            prevColFocusFrac, minimumFor);
                    } else {
                        plan = Tiling.planWorkspaceMasterStack(prevIds, prevIds[0], area, recoveryGap,
                            settledFraction, minimumFor);
                    }
                    if (!plan?.cells) {
                        const merged = cloneWorkspaceWindows(batchWindows);
                        for (const id of prevIds) {
                            merged[id] = prevLiveWindows[id];
                        }
                        fallbackFloating(merged, prevOrdering.concat(batchOrdering), true, false);
                        return;
                    }
                    const newcomerIds = collectLiveIds(batchWindows, batchOrdering, true)
                        .filter(id => !prevLiveWindows[id]);
                    if (newcomerIds.length > 0) {
                        const newcomerWindows = Object.create(null);
                        const newcomerCells = [];
                        for (const id of newcomerIds) {
                            const member = batchWindows[id];
                            const rect = floatingRectFor(member);
                            if (root.watched[id]) {
                                root.watched[id].quietUntil = Date.now() + root.quietMillis;
                            }
                            markWorkspaceDeclined(member.window, liveDesktop, view.output, view.activity);
                            newcomerWindows[id] = { window: member.window, floating: rect };
                            newcomerCells.push({ id: id, rect: rect });
                        }
                        const newcomerRestoreView = {
                            desktop: liveDesktop, activity: view.activity, output: view.output,
                            windows: newcomerWindows, tree: null, cells: newcomerCells,
                            mode: "floating", pendingRevision: 0, restoreOnly: true
                        };
                        const restoreStatus = submitWorkspaceDwindle(
                            newcomerRestoreView, newcomerCells, true, { fallback: null, terminal: true });
                        if (restoreStatus !== 0 && restoreStatus !== 6) {
                            applyFloatingDirect(liveDesktop, newcomerCells, newcomerWindows);
                        }
                    }
                    view.windows = prevLiveWindows;
                    view.mode = previous.mode;
                    view.fraction = settledFraction;
                    view.baseFraction = previous.baseFraction !== undefined ? previous.baseFraction : settledFraction;
                    view.columnFocusId = prevColFocusId;
                    view.columnFocusFraction = prevColFocusFrac;
                    view.zoomedId = "";
                    view.zoomedRect = null;
                    view.tree = plan.tree ?? null;
                    view.cells = plan.cells;
                    view.area = area;
                    view.gap = recoveryGap;
                    view.configuredGap = configuredGap;
                    view.smartGaps = smartGaps;
                    view.focused = prevIds.includes(previous.focused) ? previous.focused : prevIds[0];
                    view.submittedRects = Object.create(null);
                    view.settled = previous;
                    workspaceDwindleSettled[key] = previous;
                    const recoveryResult = submitWorkspaceDwindle(
                        view, plan.cells, false, { fallback: null, terminal: false, isRecovery: true });
                    if (recoveryResult === 6) {
                        return;
                    }
                    if (recoveryResult !== 0) {
                        const merged = cloneWorkspaceWindows(batchWindows);
                        for (const id of prevIds) {
                            merged[id] = prevLiveWindows[id];
                        }
                        fallbackFloating(merged, prevOrdering.concat(batchOrdering), true, false);
                        return;
                    }
                    root.setDesktopLayout(String(liveDesktop.id), view.mode);
                    workspaceDwindleViews[key] = view;
                    for (const other of Object.values(workspaceDwindleViews)) {
                        if (other && other !== view && other.activity === view.activity
                                && Tiling.desktopMatches(other.desktop, liveDesktop)
                                && other.mode !== view.mode) {
                            Qt.callLater(reconcilePreferred, { output: other.output, desktop: liveDesktop });
                        }
                    }
                    reportSession();
                    return;
                }
            }
            const merged = cloneWorkspaceWindows(previous?.windows);
            for (const id of Object.keys(batchWindows)) {
                if (!merged[id]) {
                    merged[id] = batchWindows[id];
                }
            }
            fallbackFloating(merged, (previous?.cells || []).concat(batchOrdering), !!view.overflowSource, false);
        }

        function finishWorkspaceLayoutBatch(batch: var): void {
            const rev = String(batch.revision);
            delete workspaceDwindleBatches[rev];
            delete workspaceDwindleEarlyMismatches[rev];
            const liveDesktop = resolveLiveDesktop(batch.view.desktop);
            if (liveDesktop) {
                batch.view.desktop = liveDesktop;
            }
            if (!Workspace.screens.includes(batch.view.output) && batch.restore) {
                for (const id of Object.keys(workspaceFloatingBaselines)) {
                    if (workspaceFloatingBaselines[id]?.pendingRevision === rev) {
                        workspaceFloatingBaselines[id].pendingRevision = "";
                    }
                }
            }
            if (root.going || !Workspace.screens.includes(batch.view.output)
                    || !liveDesktop
                    || String(batch.view.pendingRevision) !== rev) {
                cancelShortcutOsd(batch.osd);
                return;
            }
            batch.view.pendingRevision = 0;
            delete batch.view.overflowSource;
            if (batch.restore) {
                for (const id of Object.keys(workspaceFloatingBaselines)) {
                    if (workspaceFloatingBaselines[id]?.pendingRevision === rev) {
                        delete workspaceFloatingBaselines[id];
                    }
                }
                settleShortcutOsd(batch.osd);
                return;
            }
            // Mark KWin confirmation before checking workspaceDwindleViews: synchronous st === 1
            // settlement runs inside commitWorkspacePlanOutput before workspaceDwindleViews[key]
            // is assigned, and reportSession() snapshots only confirmed (isSettled) views.
            batch.view.isSettled = true;
            const key = workspaceDwindleKey(liveDesktop, batch.view.activity, batch.view.output);
            if (workspaceDwindleViews[key] !== batch.view) {
                if (batch.osd && batch.osd.armed) {
                    cancelShortcutOsd(batch.osd);
                } else {
                    settleShortcutOsd(batch.osd);
                }
                return;
            }
            batch.view.settled = workspaceLayoutSnapshot(batch.view);
            workspaceDwindleSettled[key] = batch.view.settled;
            settleShortcutOsd(batch.osd);
        }

        function submitWorkspaceDwindle(view: var, cells: var, restore: bool, options = null): int {
            if (workspaceDwindleDispatch) {
                return 3;
            }
            pruneWorkspaceLayoutBatches();
            if (view.pendingRevision && api.workspaceLayoutStatus(Number(view.pendingRevision)) === 1) {
                onWorkspaceLayoutSettled(view.pendingRevision);
            }
            const hasFallback = !!options && Object.prototype.hasOwnProperty.call(options, "fallback");
            const previous = hasFallback ? options.fallback
                : (view.settled || workspaceDwindleSettled[workspaceDwindleKey(view.desktop, view.activity, view.output)] || null);
            let deferredRecovery = null;
            workspaceDwindleDispatch = view;
            try {
                const frames = cells.map(cell => {
                    const r = cell.rect;
                    return { id: cell.id, frame: Qt.rect(r.x, r.y, r.width, r.height) };
                });
                if (frames.length === 0) {
                    return 0;
                }
                const detailed = typeof api.applyWorkspaceLayoutDetailed === "function";
                const apply = targets => detailed
                    ? api.applyWorkspaceLayoutDetailed(view.output, view.desktop, targets, restore, providerToken)
                    : { result: api.applyWorkspaceLayout(view.output, view.desktop, targets, restore, providerToken), revision: 0 };
                // KWin refuses overlapping targets. Issue both batches before returning
                // to the event loop so no client receives the stale floating configure.
                const zoom = options?.splitZoom;
                const answer = apply(zoom ? frames.filter(f => f.id !== zoom) : frames);
                let zoomRevision = "";
                if (zoom && answer.result === 0) {
                    const second = apply(frames.filter(f => f.id === zoom));
                    if (second.result !== 0) {
                        view.isSettled = false;
                        return second.result;
                    }
                    zoomRevision = String(second.revision);
                }
                const result = answer.result;
                if (result !== 0 || !detailed) {
                    if (result === 0 && !detailed && !restore) {
                        view.isSettled = true;
                        recordSubmittedRects(view, cells);
                    }
                    return result;
                }
                const revision = String(answer.revision);
                const targetDesktop = resolveLiveDesktop(view.desktop) || view.desktop;
                const targetDesktopId = targetDesktop ? String(targetDesktop.id) : "";
                for (const oldRev of Object.keys(workspaceDwindleBatches)) {
                    if (oldRev === revision) {
                        continue;
                    }
                    const oldBatch = workspaceDwindleBatches[oldRev];
                    const oldDesktop = resolveLiveDesktop(oldBatch?.view?.desktop) || oldBatch?.view?.desktop;
                    if (oldBatch && String(oldDesktop?.id || "") === targetDesktopId
                            && oldBatch.view.activity === view.activity
                            && oldBatch.view.output === view.output) {
                        cancelShortcutOsd(oldBatch.osd);
                        delete workspaceDwindleBatches[oldRev];
                        delete workspaceDwindleEarlyMismatches[oldRev];
                    }
                }
                const batch = { revision: revision, zoomRevision: zoomRevision,
                                view: view, previous: previous, restore: restore,
                                windows: cloneWorkspaceWindows(view.windows),
                                cells: cells.map(cell => ({ id: cell.id, rect: cloneRect(cell.rect) })),
                                terminal: Boolean(options && options.terminal),
                                isRecovery: Boolean(options && options.isRecovery),
                                osd: options && options.osd ? options.osd : null };
                workspaceDwindleBatches[revision] = batch;
                trackShortcutOsd(batch.osd);
                view.pendingRevision = revision;
                view.isSettled = false;
                const status = workspaceBatchStatus(batch);
                if (workspaceDwindleEarlyMismatches[revision]
                        || workspaceDwindleEarlyMismatches[zoomRevision] || status === 2) {
                    cancelShortcutOsd(batch.osd);
                    delete workspaceDwindleEarlyMismatches[revision];
                    deferredRecovery = batch;
                    return 6;
                } else if (status === 3 || status === -1) {
                    cancelShortcutOsd(batch.osd);
                    delete workspaceDwindleBatches[revision];
                    delete workspaceDwindleEarlyMismatches[revision];
                    if (String(view.pendingRevision) === revision) {
                        view.pendingRevision = 0;
                    }
                    return 6;
                } else {
                    if (!restore) {
                        recordSubmittedRects(view, cells);
                    }
                    if (status === 1) {
                        finishWorkspaceLayoutBatch(batch);
                    }
                }
                return result;
            } finally {
                workspaceDwindleDispatch = null;
                if (deferredRecovery) {
                    recoverWorkspaceLayoutBatch(deferredRecovery);
                }
                drainEarlyWorkspaceMismatches();
            }
        }

        function planWorkspaceModeOutput(desktop: var, activity: string, output: var, mode: string,
                                         focusWindow: var, incoming: var, remembered: var,
                                         respectManualFloats = true): var {
            const key = workspaceDwindleKey(desktop, activity, output);
            let view = workspaceDwindleViews[key];
            if (view?.pendingRevision && typeof api.workspaceLayoutStatus === "function") {
                const st = api.workspaceLayoutStatus(Number(view.pendingRevision));
                if (st === 1) {
                    onWorkspaceLayoutSettled(view.pendingRevision);
                } else if (st === 3 || st === -1) {
                    pruneWorkspaceLayoutBatches();
                }
                view = workspaceDwindleViews[key];
            }
            if (mode === "floating") {
                const screens = root.screenRects();
                const area = workspaceArea(output, desktop);
                const desktopId = String(desktop.id);
                const restores = [];
                const restoreWindows = Object.create(null);
                const savedBaselines = Object.create(null);
                const clampFloating = saved => Placement.onScreen(saved, screens) ? cloneRect(saved) : {
                    x: Tiling.clamp(saved.x, area.x, area.x + Math.max(0, area.width - saved.width)),
                    y: Tiling.clamp(saved.y, area.y, area.y + Math.max(0, area.height - saved.height)),
                    width: saved.width, height: saved.height
                };
                if (view?.windows) {
                    for (const id in view.windows) {
                        const member = view.windows[id];
                        if (!Tiling.alive(member.window) || member.window.tile) {
                            continue;
                        }
                        restoreWindows[id] = { window: member.window, floating: cloneRect(member.floating) };
                        restores.push({ id: id, rect: clampFloating(member.floating) });
                    }
                }
                for (const id of Object.keys(workspaceFloatingBaselines)) {
                    const baseline = workspaceFloatingBaselines[id];
                    // KWin rejects the entire restore if a target has a native tile.
                    if (!workspaceBaselineMatches(baseline, desktopId, activity)
                            || baseline.window.output !== output || baseline.window.tile || restoreWindows[id]) {
                        continue;
                    }
                    savedBaselines[id] = {
                        window: baseline.window,
                        desktopId: baseline.desktopId,
                        activity: baseline.activity,
                        floating: cloneRect(baseline.floating)
                    };
                    restoreWindows[id] = { window: baseline.window, floating: cloneRect(baseline.floating) };
                    restores.push({ id: id, rect: clampFloating(baseline.floating) });
                }
                if (!view && restores.length === 0) {
                    return { ok: true, skip: true, key: key, view: null };
                }
                return {
                    ok: true, skip: false, key: key, mode: mode,
                    priorView: view || null,
                    baselineOnly: !view,
                    savedBaselines: savedBaselines,
                    view: {
                        desktop: desktop, activity: activity, output: output,
                        windows: restoreWindows, mode: view ? view.mode : "floating",
                        cells: view ? view.cells : [], settled: view ? view.settled : null,
                        restoreOnly: !view
                    },
                    restores: restores
                };
            }
            if (view?.mode === mode) {
                return { ok: true, skip: true, key: key, view: view };
            }
            if (session.active && Tiling.sameView(session, desktop, activity, output)) {
                return { ok: false, reason: "layout-busy" };
            }
            const windows = Object.create(null);
            const desktopId = String(desktop.id);
            if (view?.windows) {
                for (const id in view.windows) {
                    const entry = view.windows[id];
                    if (entry && Tiling.alive(entry.window)
                            && eligibleForWorkspaceTiling(entry.window, desktopId)
                            && Tiling.onWorkspace(entry.window, desktop, activity, output)) {
                        windows[id] = { window: entry.window, floating: cloneRect(entry.floating) };
                    }
                }
            }
            const consumedBaselines = [];
            const candidates = Tiling.stackCandidates(Workspace.stackingOrder, null, desktop, activity, output);
            for (const w of candidates) {
                const id = String(w.internalId);
                if (windows[id] || holds(w) || nativeKeeps(w)
                        || !eligibleForWorkspaceTiling(w, desktopId)
                        || (respectManualFloats && manualFloats[id] === desktopId)) {
                    continue;
                }
                let baseline = workspaceFloatingBaselines[id];
                if (baseline && baseline.pendingRevision && typeof api.workspaceLayoutStatus === "function") {
                    const st = api.workspaceLayoutStatus(Number(baseline.pendingRevision));
                    if (st === 1) {
                        if (workspaceDwindleBatches[baseline.pendingRevision]) {
                            finishWorkspaceLayoutBatch(workspaceDwindleBatches[baseline.pendingRevision]);
                        } else {
                            delete workspaceFloatingBaselines[id];
                        }
                        baseline = workspaceFloatingBaselines[id];
                    } else if (st === 3 || st === -1) {
                        baseline.pendingRevision = "";
                    }
                }
                const validBaseline = workspaceBaselineMatches(baseline, String(desktop.id), activity)
                    ? baseline : null;
                const fallbackFloatingRect = validBaseline
                    ? cloneRect(validBaseline.floating) : existingWorkspaceFloating(id, desktop, activity);
                const frame = root.frameRect(w);
                if (!Placement.settled(root.requestedRect(w), frame)
                        && !(validBaseline && validBaseline.fromRestore)) {
                    if (root.desktopLayout(desktopId) !== "floating") {
                        markAwaitingSettle(w, output, desktop);
                    }
                    return { ok: false, reason: "layout-busy" };
                }
                if (validBaseline) {
                    consumedBaselines.push(id);
                }
                windows[id] = {
                    window: w,
                    floating: fallbackFloatingRect
                        || (w === incoming && remembered ? cloneRect(remembered) : cloneRect(frame))
                };
            }
            const area = workspaceArea(output, desktop);
            const focused = Tiling.alive(focusWindow) ? String(focusWindow.internalId) : "";
            const minimumFor = id => workspaceMinimum(windows[id].window);
            const fraction = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const ids = Object.keys(windows);
            const gap = Tiling.effectiveGap(configuredGap, ids.length, smartGaps);
            const orderedIds = mode === "columns"
                ? (view?.cells?.length
                    ? view.cells.map(c => c.id).filter(id => !!windows[id])
                        .concat(ids.filter(id => !view.cells.some(c => c.id === id)))
                    : (focused && ids.includes(focused) ? [focused].concat(ids.filter(id => id !== focused)) : ids))
                : ids;
            const plan = mode === "dwindle"
                ? Dwindle.planEntry(ids, focused, area, gap, minimumFor)
                : mode === "columns"
                    ? Tiling.planWorkspaceColumns(orderedIds, "", area, gap, 0, minimumFor)
                    : Tiling.planWorkspaceMasterStack(ids, focused, area, gap, fraction, minimumFor);
            if (!plan) {
                return { ok: false, reason: "windows-do-not-fit" };
            }
            const settledSnapshot = view ? (view.settled || workspaceDwindleSettled[key] || null) : null;
            return {
                ok: true, skip: false, key: key, view: view, mode: mode,
                priorSnapshot: settledSnapshot,
                consumedBaselines: consumedBaselines,
                next: { desktop: desktop, activity: activity, output: output, windows: windows,
                        tree: plan.tree, cells: plan.cells, focused: focused, mode: mode,
                        fraction: fraction, baseFraction: fraction,
                        columnFocusId: "", columnFocusFraction: 0,
                        zoomedId: "", zoomedRect: null,
                        submittedRects: Object.create(null),
                        area: area, gap: gap,
                        configuredGap: configuredGap, smartGaps: smartGaps,
                        isSettled: false, settled: settledSnapshot }
            };
        }

        function commitWorkspacePlanOutput(entry: var, osd = null): var {
            if (entry.skip) {
                return { reason: "", recovered: false };
            }
            if (entry.mode === "floating") {
                for (const item of entry.restores) {
                    if (root.watched[item.id]) {
                        root.watched[item.id].quietUntil = Date.now() + root.quietMillis;
                    }
                }
                const status = submitWorkspaceDwindle(entry.view, entry.restores, true,
                        { fallback: null, terminal: true, osd: osd });
                if (status !== 0) {
                    return { reason: status === 3 ? "layout-busy" : "restore-refused", recovered: status === 6 };
                }
                const rev = entry.view.pendingRevision ? String(entry.view.pendingRevision) : "";
                entry.restoreRevision = rev;
                const desktopId = String(entry.view.desktop.id);
                for (const item of entry.restores) {
                    const member = entry.view.windows[item.id];
                    if (rev && member && Tiling.alive(member.window)) {
                        workspaceFloatingBaselines[item.id] = {
                            window: member.window,
                            desktopId: desktopId,
                            activity: entry.view.activity,
                            floating: cloneRect(member.floating),
                            pendingRevision: rev,
                            fromRestore: true
                        };
                    } else {
                        delete workspaceFloatingBaselines[item.id];
                    }
                }
                delete workspaceDwindleSettled[entry.key];
                delete workspaceDwindleViews[entry.key];
                return { reason: "", recovered: false };
            }
            if (!entry.view) {
                delete workspaceDwindleSettled[entry.key];
            } else if (entry.view.pendingRevision && typeof api.workspaceLayoutStatus === "function"
                    && api.workspaceLayoutStatus(Number(entry.view.pendingRevision)) === 1) {
                onWorkspaceLayoutSettled(entry.view.pendingRevision);
            }
            const submitOptions = !entry.view ? { fallback: null, osd: osd } : (osd ? { osd: osd } : null);
            const status = submitWorkspaceDwindle(entry.next, entry.next.cells, false, submitOptions);
            if (status !== 0) {
                return { reason: status === 3 ? "layout-busy" : "admission-refused", recovered: status === 6 };
            }
            for (const id of (entry.consumedBaselines || [])) {
                delete workspaceFloatingBaselines[id];
            }
            if (entry.next.cells.length > 0) {
                workspaceDwindleViews[entry.key] = entry.next;
            } else {
                delete workspaceDwindleSettled[entry.key];
                delete workspaceDwindleViews[entry.key];
            }
            return { reason: "", recovered: false };
        }

        function rollbackWorkspacePlanOutputs(applied: var, desktop: var, activity: string, forceFloating = false): void {
            const fallbackRollbackFloating = (targetView, cells) => {
                delete workspaceDwindleSettled[workspaceDwindleKey(desktop, activity, targetView.output)];
                delete workspaceDwindleViews[workspaceDwindleKey(desktop, activity, targetView.output)];
                if (cells.length === 0) {
                    return;
                }
                const res = submitWorkspaceDwindle(targetView, cells, true, { fallback: null, terminal: true });
                const desktopId = String(desktop.id);
                if (res === 6) {
                    return;
                }
                if (res === 0) {
                    const rev = targetView.pendingRevision ? String(targetView.pendingRevision) : "";
                    if (rev) {
                        for (const c of cells) {
                            const member = targetView.windows[c.id];
                            if (member && Tiling.alive(member.window)) {
                                workspaceFloatingBaselines[c.id] = {
                                    window: member.window,
                                    desktopId: desktopId,
                                    activity: activity,
                                    floating: cloneRect(member.floating),
                                    pendingRevision: rev,
                                    fromRestore: true
                                };
                            }
                        }
                    }
                    return;
                }
                const detailedApi = typeof api.applyWorkspaceLayoutDetailed === "function";
                const frames = cells.map(c => ({
                    id: c.id,
                    frame: Qt.rect(c.rect.x, c.rect.y, c.rect.width, c.rect.height)
                }));
                const fallbackOk = !detailedApi
                    && api.applyWorkspaceLayout(targetView.output, desktop, frames, true, providerToken) === 0;
                if (!fallbackOk) {
                    for (const frameItem of frames) {
                        const member = targetView.windows[frameItem.id];
                        if (Tiling.alive(member?.window)) {
                            member.window.frameGeometry = frameItem.frame;
                        }
                    }
                    for (const c of cells) {
                        const member = targetView.windows[c.id];
                        if (member && Tiling.alive(member.window)) {
                            workspaceFloatingBaselines[c.id] = {
                                window: member.window,
                                desktopId: desktopId,
                                activity: activity,
                                floating: cloneRect(member.floating),
                                pendingRevision: "",
                                fromRestore: true
                            };
                        }
                    }
                }
            };
            for (let i = applied.length - 1; i >= 0; --i) {
                const entry = applied[i];
                if (entry.mode === "floating") {
                    if (entry.restoreRevision) {
                        for (const id of Object.keys(workspaceFloatingBaselines)) {
                            if (workspaceFloatingBaselines[id]?.pendingRevision === entry.restoreRevision) {
                                delete workspaceFloatingBaselines[id];
                            }
                        }
                    }
                    if (entry.savedBaselines) {
                        for (const id of Object.keys(entry.savedBaselines)) {
                            const b = entry.savedBaselines[id];
                            if (b && Tiling.alive(b.window)) {
                                workspaceFloatingBaselines[id] = {
                                    window: b.window,
                                    desktopId: b.desktopId,
                                    activity: b.activity,
                                    floating: cloneRect(b.floating),
                                    pendingRevision: "",
                                    fromRestore: false
                                };
                            }
                        }
                    }
                    if (entry.priorView) {
                        entry.priorView.zoomedId = "";
                        entry.priorView.zoomedRect = null;
                        const res = submitWorkspaceDwindle(entry.priorView, entry.priorView.cells, false, { fallback: null });
                        if (res === 0) {
                            workspaceDwindleViews[entry.key] = entry.priorView;
                            if (entry.priorView.settled) {
                                workspaceDwindleSettled[entry.key] = entry.priorView.settled;
                            }
                        } else if (res !== 6) {
                            entry.priorView.needsRefit = true;
                            workspaceDwindleViews[entry.key] = entry.priorView;
                            Qt.callLater(refitWorkspaceLayouts);
                        }
                    }
                } else if (!forceFloating && entry.priorSnapshot && entry.priorSnapshot.mode !== "floating") {
                    const restored = {
                        desktop: desktop, activity: activity, output: entry.view.output,
                        windows: cloneWorkspaceWindows(entry.priorSnapshot.windows),
                        tree: entry.priorSnapshot.tree,
                        cells: entry.priorSnapshot.cells.map(c => ({ id: c.id, rect: cloneRect(c.rect) })),
                        focused: entry.priorSnapshot.focused, mode: entry.priorSnapshot.mode,
                        fraction: entry.priorSnapshot.fraction,
                        baseFraction: entry.priorSnapshot.baseFraction !== undefined
                            ? entry.priorSnapshot.baseFraction : entry.priorSnapshot.fraction,
                        columnFocusId: entry.priorSnapshot.columnFocusId || "",
                        columnFocusFraction: entry.priorSnapshot.columnFocusFraction || 0,
                        zoomedId: "",
                        zoomedRect: null,
                        submittedRects: Object.create(null),
                        area: cloneRect(entry.priorSnapshot.area),
                        gap: entry.priorSnapshot.gap !== undefined ? entry.priorSnapshot.gap : tilingStackGap(),
                        configuredGap: entry.priorSnapshot.configuredGap !== undefined
                            ? entry.priorSnapshot.configuredGap : tilingStackGap(),
                        smartGaps: Boolean(entry.priorSnapshot.smartGaps),
                        isSettled: false,
                        settled: entry.priorSnapshot
                    };
                    const res = submitWorkspaceDwindle(restored, restored.cells, false, { fallback: null });
                    if (res === 0) {
                        workspaceDwindleViews[entry.key] = restored;
                        workspaceDwindleSettled[entry.key] = entry.priorSnapshot;
                    } else if (res !== 6) {
                        restored.needsRefit = true;
                        workspaceDwindleViews[entry.key] = restored;
                        Qt.callLater(refitWorkspaceLayouts);
                    }
                } else {
                    const cells = Object.keys(entry.next.windows).map(id => ({
                        id: id, rect: cloneRect(entry.next.windows[id].floating)
                    }));
                    fallbackRollbackFloating(entry.next, cells);
                }
            }
        }

        function applyWorkspaceMode(request: var, done: var): void {
            const desktopId = String(request.desktop.id);
            const priorPolicy = root.desktopLayout(desktopId);
            const osd = request.osd || null;
            // Tear down any active legacy transient session on this desktop before applying the
            // per-workspace layout so the two tiling engines never deadlock on layout-busy.
            if (session.active && Tiling.desktopMatches(session.desktop, request.desktop)) {
                if (request.mode !== "floating") {
                    const sessionDesktopId = String(session.desktop.id);
                    const sessionActivity = String(session.activity || request.activity);
                    if (Tiling.alive(session.master) && session.masterFloat) {
                        const mid = String(session.master.internalId);
                        workspaceFloatingBaselines[mid] = {
                            window: session.master,
                            desktopId: sessionDesktopId,
                            activity: sessionActivity,
                            floating: cloneRect(session.masterFloat),
                            pendingRevision: "",
                            fromRestore: true
                        };
                    }
                    for (const sid of Object.keys(session.savedFloats || {})) {
                        const wEntry = root.watched[sid];
                        const saved = session.savedFloats[sid];
                        if (wEntry && Tiling.alive(wEntry.w) && saved) {
                            workspaceFloatingBaselines[sid] = {
                                window: wEntry.w,
                                desktopId: sessionDesktopId,
                                activity: sessionActivity,
                                floating: cloneRect(saved),
                                pendingRevision: "",
                                fromRestore: true
                            };
                        }
                    }
                }
                cancelPendingStart();
                untoggleKeepingFocus(request.window || Workspace.activeWindow, false, request.desktop);
            }
            if (request.scope === "desktop") {
                for (const k of Object.keys(workspaceDeclined)) {
                    if (workspaceDeclined[k]?.desktopId === desktopId
                            && workspaceDeclined[k]?.activity === request.activity) {
                        delete workspaceDeclined[k];
                    }
                }
            }
            const targetOutputs = [request.output];
            if (request.scope === "desktop") {
                for (const otherOutput of Workspace.screens) {
                    if (otherOutput === request.output) {
                        continue;
                    }
                    const otherKey = workspaceDwindleKey(request.desktop, request.activity, otherOutput);
                    const otherView = workspaceDwindleViews[otherKey];
                    if (request.mode === "floating") {
                        if (otherView || hasWorkspaceFloatingBaselinesOn(request.desktop, request.activity, otherOutput)) {
                            targetOutputs.push(otherOutput);
                        }
                    } else if ((otherView && otherView.mode !== request.mode)
                            || (!otherView && (Tiling.desktopMatches(Workspace.currentDesktopForScreen(otherOutput), request.desktop)
                                || Tiling.stackCandidates(Workspace.stackingOrder, null, request.desktop, request.activity, otherOutput)
                                    .some(c => eligibleForWorkspaceTiling(c, desktopId) && !holds(c) && !nativeKeeps(c))))) {
                        targetOutputs.push(otherOutput);
                    }
                }
            }
            const plans = [];
            for (let i = 0; i < targetOutputs.length; ++i) {
                const output = targetOutputs[i];
                const focusWindow = i === 0 ? request.window : null;
                const incoming = i === 0 ? request.incoming : null;
                const remembered = i === 0 ? request.remembered : null;
                const planned = planWorkspaceModeOutput(request.desktop, request.activity, output,
                    request.mode, focusWindow, incoming, remembered, request.scope !== "desktop");
                if (!planned.ok) {
                    cancelShortcutOsd(osd);
                    if (planned.reason === "windows-do-not-fit" && request.scope === "desktop") {
                        notifyWorkspaceLayout(i18nd("plasmafusion", "Some windows do not fit this layout. Make room or move a window to another desktop, then try again."));
                    }
                    done("refused", planned.reason);
                    return;
                }
                plans.push(planned);
            }
            const applied = [];
            for (const entry of plans) {
                const outcome = commitWorkspacePlanOutput(entry, osd);
                if (outcome.reason !== "") {
                    cancelShortcutOsd(osd);
                    if (outcome.recovered) {
                        if (applied.length > 0) {
                            rollbackWorkspacePlanOutputs(applied, request.desktop, request.activity,
                                    root.desktopLayout(desktopId) === "floating");
                        }
                    } else {
                        rollbackWorkspacePlanOutputs(applied, request.desktop, request.activity, false);
                        root.setDesktopLayout(desktopId, priorPolicy);
                    }
                    reportSession();
                    done("refused", outcome.reason);
                    return;
                }
                if (!entry.skip) {
                    applied.push(entry);
                }
            }
            if (request.mode === "master-stack" || request.mode === "dwindle" || request.mode === "columns") {
                lastTiledModeByDesktop[desktopId] = request.mode;
            }
            root.setDesktopLayout(desktopId, request.mode);
            if (request.scope === "desktop") {
                for (const key in manualFloats) {
                    if (manualFloats[key] === desktopId) {
                        delete manualFloats[key];
                    }
                }
                if (request.mode === "floating") {
                    // Retain the old float if the user unsnaps before leaving the layout, or
                    // another output refuses the switch. After success KWin owns that restore.
                    for (const id of Object.keys(workspaceFloatingBaselines)) {
                        const saved = workspaceFloatingBaselines[id];
                        if (workspaceBaselineMatches(saved, desktopId, request.activity)
                                && saved.window.tile) {
                            delete workspaceFloatingBaselines[id];
                        }
                    }
                    for (const key in manualTiles) {
                        if (manualTiles[key] === desktopId) {
                            delete manualTiles[key];
                        }
                    }
                    for (const key of Object.keys(pendingWorkspaceAdds)) {
                        const pw = pendingWorkspaceAdds[key]?.w;
                        if (!Tiling.alive(pw) || (pw.desktops || []).some(d => String(d.id) === desktopId)) {
                            delete pendingWorkspaceAdds[key];
                        }
                    }
                }
            }
            if (request.scope === "desktop" && request.mode === "floating" && session.active
                    && Tiling.desktopMatches(session.desktop, request.desktop)) {
                untoggleKeepingFocus(request.window || Workspace.activeWindow, true);
            }
            reportSession();
            // A saved preference on an empty desktop is not a tiling transition.
            if (request.toggle && osd && applied.some(plan => plan.next?.cells.length || plan.restores?.length)) {
                osd.tilingEvent = request.mode === "floating" ? "tiling: off" : "tiling: on (" + request.mode + ")";
            }
            armShortcutOsd(osd);
            done("done");
        }

        function applyMode(request, done) {
            if (request.scope === "desktop") {
                const problem = typeof request.check === "function" ? request.check() : "";
                if (problem !== "") {
                    done("refused", problem);
                    return;
                }
                if (canPlaceWorkspaceDwindle && (request.mode !== "floating"
                        || hasWorkspaceDwindleDesktopView(request.desktop))) {
                    applyWorkspaceMode(request, done);
                    return;
                }
                if (request.mode === "columns") {
                    done("refused", "unavailable");
                    return;
                }
                const id = String(request.desktop.id);
                root.setDesktopLayout(id, request.mode);
                cancelPendingStart();
                if (request.mode === "floating") {
                    if (session.active && Tiling.desktopMatches(session.desktop, request.desktop)) {
                        untoggleKeepingFocus(request.window || Workspace.activeWindow, true);
                    }
                } else {
                    for (const key in manualFloats) {
                        if (manualFloats[key] === id) {
                            delete manualFloats[key];
                        }
                    }
                    for (const key in root.watched) {
                        if (root.watched[key].unfitTarget?.desktopId === id) {
                            root.watched[key].unfitTarget = null;
                        }
                    }
                    reconcilePreferred(request);
                }
                done("done");
                return;
            }
            const here = session.active
                && Tiling.sameView(session, request.desktop, request.activity, request.output);
            if (request.mode === "floating") {
                if (here) {
                    untoggle();
                }
                done("done");
                return;
            }
            if (here && !vacated()) {
                done("done");
                return;
            }
            if (!request.window) {
                done("refused", "no-target");
                return;
            }
            if (session.active) {
                untoggle();
            }
            start({ window: request.window, desktop: request.desktop, activity: request.activity,
                    output: request.output, outcome: done, check: request.check });
            if (Tiling.alive(request.window) && Workspace.activeWindow !== request.window) {
                Workspace.activeWindow = request.window;
            }
        }

        function fitsPreferredSplit(master: var, stack: var, output: var, desktop: var, fraction: real): bool {
            const area = Workspace.clientArea(Workspace.MaximizeArea, output, desktop);
            const width = Math.round(area.width * fraction);
            const masterMin = Tiling.minimumFrameSize(master);
            const stackMin = Tiling.minimumFrameSize(stack);
            return masterMin.width <= width && masterMin.height <= area.height
                && stackMin.width <= area.width - width - Math.ceil(tilingStackGap() / 2)
                && stackMin.height <= area.height;
        }

        function fitsPreferredPeer(master: var, peer: var, output: var, desktop: var, fraction: real): bool {
            return manualFloats[String(peer.internalId)] !== String(desktop.id)
                && !holds(peer) && !nativeKeeps(peer)
                && fitsPreferredSplit(master, peer, output, desktop, fraction);
        }

        function refusedFullTarget(w: var, output: var, desktop: var): bool {
            const refused = root.watched[String(w.internalId)]?.unfitTarget;
            return !!refused && refused.desktopId === String(desktop.id) && refused.output === output
                && Tiling.sameRect(refused.area, Workspace.clientArea(Workspace.MaximizeArea, output, desktop))
                && refused.maxWidth === w.maxSize?.width && refused.maxHeight === w.maxSize?.height
                && refused.minWidth === w.minSize.width && refused.minHeight === w.minSize.height;
        }

        function reconcilePreferred(request: var): void {
            if (root.going || !root.loaded || !canResizeWidth || admitting || pendingStart) {
                return;
            }
            const focused = Workspace.activeWindow;
            const output = request?.output || viewOutput(focused);
            if (!output || Workspace.screens.indexOf(output) < 0) {
                return;
            }
            const desktop = (request?.desktop ? resolveLiveDesktop(request.desktop) : null)
                || Workspace.currentDesktopForScreen(output);
            const activity = String(Workspace.currentActivity);
            if (!desktop) {
                return;
            }
            const desktopId = String(desktop.id);
            const policy = root.desktopLayout(desktopId);
            if (canPlaceWorkspaceDwindle) {
                pruneWorkspaceDwindleViews();
                const key = workspaceDwindleKey(desktop, activity, output);
                const existing = workspaceDwindleViews[key];
                if (policy === "floating") {
                    if (existing) {
                        applyWorkspaceMode({ desktop: desktop, activity: activity, output: output,
                                             mode: "floating", window: focused, scope: "reconcile" }, () => {});
                    }
                    refitWorkspaceLayouts();
                    return;
                }
                if (!existing || existing.mode !== policy) {
                    applyWorkspaceMode({ desktop: desktop, activity: activity, output: output,
                                         mode: policy, window: focused, scope: "reconcile" }, () => {});
                    return;
                }
                const eligibleNewcomers = Tiling.stackCandidates(Workspace.stackingOrder, null, desktop, activity, output)
                    .filter(c => !existing.windows[String(c.internalId)]
                        && eligibleForWorkspaceTiling(c, desktopId)
                        && manualFloats[String(c.internalId)] !== desktopId
                        && !holds(c) && !nativeKeeps(c)
                        && !isWorkspaceDeclined(c, desktop, output));
                const newcomers = [];
                for (let i = 0; i < eligibleNewcomers.length; ++i) {
                    const candidate = eligibleNewcomers[i];
                    if (Placement.settled(root.requestedRect(candidate), root.frameRect(candidate))) {
                        newcomers.push(candidate);
                    } else {
                        markAwaitingSettle(candidate, output, desktop);
                    }
                }
                for (let i = 0; i < newcomers.length; ++i) {
                    if (workspaceDwindleViews[key] !== existing) {
                        break;
                    }
                    addWorkspaceDwindleWindow(newcomers[i], null, false);
                }
                refitWorkspaceLayouts();
                reportSession();
                return;
            }
            if (policy === "floating" || policy === "columns") {
                return;
            }
            if (session.active && Tiling.sameView(session, desktop, activity, output)) {
                if (!vacated() && (session.persistent || request)) {
                    const converting = !session.persistent;
                    session.persistent = true;
                    if (converting && typeof api.enableLayoutTransitions === "function") {
                        api.enableLayoutTransitions(session.generation, providerToken);
                    }
                    const changedPolicy = Tiling.setSessionPolicy(session, policy) === "changed";
                    const newcomers = Tiling.stackCandidates(Workspace.stackingOrder, session.master, desktop, activity, output)
                        .filter(c => !manages(c) && !holds(c) && !nativeKeeps(c)
                            && manualFloats[String(c.internalId)] !== desktopId);
                    let enrolled = false;
                    for (let i = 0; i < newcomers.length; ++i) {
                        if (!session.active || vacated()) {
                            break;
                        }
                        if (addWindow(newcomers[i], null)) {
                            enrolled = true;
                        }
                    }
                    if (session.active && !vacated()) {
                        if ((changedPolicy || converting) && !enrolled) {
                            relayout();
                        }
                        if (changedPolicy || converting || enrolled) {
                            reportSession();
                        }
                    }
                }
                return;
            }
            const candidates = Tiling.stackCandidates(Workspace.stackingOrder, null, desktop, activity, output);
            const fraction = Tiling.masterFraction({ masterFraction: tilingMasterFraction() });
            const ready = w => candidates.indexOf(w) >= 0 && manualFloats[String(w.internalId)] !== desktopId
                && Tiling.eligibleForMaster(w) && Tiling.onWorkspace(w, desktop, activity, output)
                && (!refusedFullTarget(w, output, desktop)
                    || candidates.some(c => c !== w && fitsPreferredPeer(w, c, output, desktop, fraction)))
                && !hasOtherWindow(appIdOf(w), w)
                && !holds(w) && !nativeKeeps(w) && !onStaleCell(w)
                && Placement.settled(root.requestedRect(w), root.frameRect(w));
            const preferred = request?.window || focused;
            const ordered = ready(preferred) ? [preferred].concat(candidates.filter(w => w !== preferred)) : candidates;
            if (!ordered.some(ready)) {
                return;
            }
            if (session.active) {
                untoggleKeepingFocus(preferred, false, desktop);
            }
            const viewCurrent = () => !root.going && Workspace.screens.indexOf(output) >= 0
                && viewOutput(Workspace.activeWindow) === output
                && Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), desktop)
                && String(Workspace.currentActivity) === activity
                && root.desktopLayout(desktopId) === policy;
            let next = 0;
            const tryNext = () => {
                if (!viewCurrent()) {
                    if (!root.going) {
                        Qt.callLater(reconcilePreferred);
                    }
                    return;
                }
                if (session.active || admitting || pendingStart) {
                    return;
                }
                while (next < ordered.length) {
                    const w = ordered[next++];
                    if (ready(w)) {
                        start({ window: w, desktop: desktop, activity: activity, output: output, policy: policy,
                                check: () => viewCurrent() && ready(w) ? "" : "view-changed",
                                outcome: (result, reason) => {
                                    if (result === "refused" && reason !== "cancelled") {
                                        Qt.callLater(tryNext);
                                    }
                                } });
                        break;
                    }
                }
            };
            tryNext();
        }

        // The native restore raises its window. Put focus back only when that action took it
        // and the original focus still belongs to the same visible view.
        function untoggleKeepingFocus(focus: var, animateRestore = false, targetDesktop = null): void {
            const previous = session.master;
            const previousDesktop = session.desktop;
            const output = viewOutput(focus) || (targetDesktop ? Workspace.activeScreen : null);
            const desktop = targetDesktop || (output ? Workspace.currentDesktopForScreen(output) : null);
            const activity = String(Workspace.currentActivity);
            untoggle(undefined, animateRestore);
            const switchedToPrevious = !!previousDesktop && !!desktop
                    && !Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), desktop)
                    && Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), previousDesktop)
                    && Workspace.desktops.some(d => Tiling.desktopMatches(d, desktop));
            if (switchedToPrevious && Workspace.screens.indexOf(output) >= 0
                    && String(Workspace.currentActivity) === activity) {
                Workspace.currentDesktop = desktop;
            }
            if (Tiling.alive(focus) && focus !== previous && Workspace.activeWindow === previous
                    && focus.output === output && !focus.minimized && !focus.hidden
                    && Workspace.screens.indexOf(output) >= 0
                    && Tiling.desktopMatches(Workspace.currentDesktopForScreen(output), desktop)
                    && String(Workspace.currentActivity) === activity
                    && (focus.onAllDesktops
                        || (focus.desktops || []).some(d => Tiling.desktopMatches(d, desktop)))
                    && (!(focus.activities || []).length || (focus.activities || []).includes(activity))) {
                Workspace.activeWindow = focus;
            }
        }

        // The session owns the current desktop, activity and active window's output together.
        function onActiveView(): bool {
            return session.active && !vacated() && Tiling.sameView(session, Workspace.currentDesktop,
                                                                   String(Workspace.currentActivity),
                                                                   viewOutput(Workspace.activeWindow));
        }

        // The selection keeps the native anchor and ordered membership. Only a real policy
        // change causes geometry work or a provider revision.
        function selectPolicy(policy) {
            if (canPlaceWorkspaceDwindle) {
                if (!Tiling.isDesktopLayout(policy) || policy === "floating") {
                    return "refused";
                }
                const active = Workspace.activeWindow;
                const output = viewOutput(active);
                const desktop = output ? Workspace.currentDesktopForScreen(output) : Workspace.currentDesktop;
                if (!output || !desktop) {
                    return "refused";
                }
                const desktopId = String(desktop.id);
                const prior = root.desktopLayout(desktopId);
                if (prior === policy && !session.active) {
                    const existing = workspaceDwindleViews[workspaceDwindleKey(desktop, String(Workspace.currentActivity), output)];
                    if (existing?.mode === policy) {
                        return "unchanged";
                    }
                }
                let outcome = "refused";
                const osd = prior !== policy
                    ? createShortcutOsd(layoutModeIcon(policy), layoutModeLabel(policy)) : null;
                applyWorkspaceMode({
                    desktop: desktop,
                    activity: String(Workspace.currentActivity),
                    output: output,
                    mode: policy,
                    window: active,
                    scope: "desktop",
                    osd: osd
                }, result => {
                    outcome = result === "done" ? (prior === policy ? "unchanged" : "changed") : "refused";
                });
                return outcome;
            }
            if (!onActiveView()) {
                return "refused";
            }
            const result = Tiling.setSessionPolicy(session, policy);
            if (result === "changed") {
                if (session.persistent) {
                    root.setDesktopLayout(String(session.desktop.id), policy);
                }
                relayout();
                reportSession();
                showLayoutOsd(layoutModeIcon(policy), layoutModeLabel(policy));
            }
            return result;
        }

        function widthOwnerIsCurrent(owner: var): bool {
            // The master and generation are fixed once this session object becomes active.
            return !root.going && session === owner && owner.active && owner.generation > 0
                    && Tiling.alive(owner.master) && !!owner.width.tile
                    && owner.master.tile === owner.width.tile;
        }

        function toggleMasterWidth(): void {
            if (toggleWorkspaceMasterWidth()) {
                return;
            }
            const owner = session;
            const width = owner.width;
            if (!canResizeWidth || !width || width.call || !widthOwnerIsCurrent(owner)
                    || !onActiveView() || (owner.persistent && (owner.stack.length === 0 || width.automaticPending))) {
                return;
            }
            const fraction = width.accepted === width.initial ? width.alternate : width.initial;
            resizeMasterWidth(owner, fraction, false);
        }

        function resizeMasterWidth(owner: var, fraction: real, automatic: bool): void {
            const width = owner.width;
            if (automatic && width.retryWidth !== fraction) {
                width.retryWidth = fraction;
                width.retries = 0;
            }
            const wasPinned = width.pinned;
            const call = { relayout: false };
            width.pinned = true;
            width.call = call;
            let reply;
            try {
                reply = api.resizeMasterWidth(owner.generation, owner.master, fraction, root.providerToken);
            } catch (e) {
                root.log("tiling: the master width request failed: " + e);
            } finally {
                width.call = null;
            }
            if (!widthOwnerIsCurrent(owner)) {
                return;
            }
            switch (reply?.result) { // TransientTileController::Result
            case 0: // Accepted
                if (!automatic) {
                    width.accepted = fraction;
                }
                width.allocation = fraction;
                width.retries = 0;
                width.receipt = reply.target || null;
                width.automaticPending = automatic && !!width.receipt;
                break;
            case -1: // No native controller
            case 1: // InvalidContext
            case 2: // InvalidGeometry
            case 3: // Busy
            case 4: // StaleGeneration
            case 5: // GenerationExhausted
            case 7: // Ineligible
            case 8: // Refused
                width.pinned = wasPinned;
                // shortcut: Qt has no state-only configure completion signal for KWin
                // scripts. While the automatic resize is pending, back off after a short
                // retry burst. A Busy shortcut press still queues nothing.
                const busyWithSizeConflict = automatic && reply?.result === 3
                    && !currentMasterSizeFits(owner.master);
                if (busyWithSizeConflict) {
                    Qt.callLater(floatUnfitMaster, owner);
                } else if (automatic && reply?.result === 3) {
                    preferredWidthRetry.interval = width.retries < root.settleRetryLimit
                        ? root.admitRetryMillis : 1000;
                    width.retries = Math.min(width.retries + 1, root.settleRetryLimit);
                    preferredWidthRetry.owner = owner;
                    preferredWidthRetry.restart();
                }
                if (automatic && (reply?.result === 7 || reply?.result === 8)) {
                    if (fraction === 1) {
                        Qt.callLater(floatUnfitMaster, owner);
                    } else if (width.allocation === 1) {
                        // No stack cell was assigned: keep these windows where they float.
                        for (const w of owner.stack.slice()) {
                            detachWindow(w, false);
                        }
                    }
                }
                break;
            case 6: // Superseded
                // Superseded can leave a staged cell; keep pinned until a later accepted resize settles.
                width.receipt = null;
                break;
            default:
                width.pinned = wasPinned;
                width.receipt = null;
            }
            // A synchronous delivery ran before we had the receipt. Read again after the call,
            // when native stack placement is no longer busy with the width mutation.
            reflowMasterWidth(owner, root.watched[String(owner.master.internalId)], true, call.relayout);
        }

        function observeMasterWidth(entry: var): void {
            const owner = session;
            if (!owner.width || entry.w !== owner.master) {
                return;
            }
            if (owner.width.receipt) {
                reflowMasterWidth(owner, entry, false, false);
            } else if (owner.persistent && !owner.width.call
                       && owner.width.allocation !== (owner.stack.length > 0 ? owner.width.accepted : 1)) {
                Qt.callLater(resumePreferredWidth, owner);
            }
        }

        function resumePreferredWidth(owner: var): void {
            if (session === owner && !root.going
                    && !(preferredWidthRetry.running && preferredWidthRetry.owner === owner)) {
                owner.width.retries = 0;
                relayout();
            }
        }

        function floatUnfitMaster(owner: var): void {
            if (!widthOwnerIsCurrent(owner) || (owner.stack.length !== 0 && currentMasterSizeFits(owner.master))) {
                return;
            }
            const entry = root.watched[String(owner.master.internalId)];
            if (entry) {
                const master = owner.master;
                entry.unfitTarget = { desktopId: String(owner.desktop.id), output: owner.output,
                    area: Workspace.clientArea(Workspace.MaximizeArea, owner.output, owner.desktop),
                    maxWidth: master.maxSize?.width, maxHeight: master.maxSize?.height,
                    minWidth: master.minSize.width, minHeight: master.minSize.height };
            }
            untoggleKeepingFocus(Workspace.activeWindow);
        }

        function currentMasterSizeFits(master: var): bool {
            const client = master.clientGeometry;
            const frame = root.frameRect(master);
            const target = root.requestedRect(master) || frame;
            const width = target.width - (client ? Math.max(0, frame.width - client.width) : 0);
            const height = target.height - (client ? Math.max(0, frame.height - client.height) : 0);
            const max = master.maxSize;
            const min = master.minSize;
            // Match XdgToplevelWindow's tolerance for fractional frame arithmetic.
            const scale = master.output?.devicePixelRatio || 1;
            const slack = 1 / (1024 * scale);
            return (!max || (width - max.width < slack && height - max.height < slack))
                && min.width - width < slack && min.height - height < slack;
        }

        function reflowMasterWidth(owner: var, entry: var, refreshCell: bool, deferred: bool): void {
            const width = owner.width;
            if (width.call || !widthOwnerIsCurrent(owner)) {
                return;
            }
            const master = owner.master;
            const receipt = width.receipt;
            const settled = receipt && entry && !master.fullScreen && master.maximizeMode === 0
                    && entry.maximizeRequested === 0
                    && Placement.same(receipt, root.requestedRect(master))
                    && Placement.same(receipt, root.frameRect(master));
            const tile = settled || refreshCell ? readMasterCell(owner, Boolean(settled || !width.pinned)) : null;
            let moved = false;
            if (settled && tile) {
                width.receipt = null;
                width.pinned = false;
                moved = width.automaticPending || owner.dividerX !== tile.x + tile.width;
                width.automaticPending = false;
            }
            if (moved || deferred) {
                relayout(tile);
            }
        }

        // The layout provider is told where a session starts or ends: on or off, and the view
        // it tiles as a bar names one - the desktop's id, the activity, the output's name.
        // Only a live session's view is read; both resets hand in a session that is off, so
        // the script's teardown reads nothing of KWin here (see going).
        function reportSession() {
            // Teardown runs while the script context is being destroyed, and the provider is
            // already retired. Reading KWin objects here can crash the compositor.
            if (root.going) {
                return;
            }
            pruneWorkspaceDwindleViews();
            const tiledSummary = [];
            for (const view of Object.values(workspaceDwindleViews)) {
                if (view.isSettled && !view.pendingRevision) {
                    view.settled = workspaceLayoutSnapshot(view);
                    workspaceDwindleSettled[workspaceDwindleKey(view.desktop, view.activity, view.output)] = view.settled;
                }
                if (view?.cells?.length) {
                    tiledSummary.push(String(view.desktop.id) + "|" + String(view.activity)
                                      + "|" + String(view.output.name) + "=" + view.mode);
                }
            }
            tiledSummary.sort();
            const summary = tiledSummary.join(";");
            const output = viewOutput(Workspace.activeWindow);
            const desktop = output ? Workspace.currentDesktopForScreen(output) : null;
            const activity = String(Workspace.currentActivity);
            const view = desktop ? workspaceDwindleViews[workspaceDwindleKey(desktop, activity, output)] : null;
            if (view?.cells.length) {
                layoutProvider.setSessionWithViews(true, String(desktop.id), activity, String(output.name),
                                                   view.mode, summary);
                return;
            }
            if (!session.active) {
                layoutProvider.setSessionWithViews(false, "", "", "", "", summary);
                return;
            }
            layoutProvider.setSessionWithViews(true, String(session.desktop.id), String(session.activity),
                                               String(session.output.name), session.policy, summary);
        }

        // Whether the session's master has left its tile. The native layer releases the
        // master at once (a second window of its app, its close) and the facade ends the tree
        // in a queued call, so for a moment the session still reads active. A window that
        // opens in that moment - the second window itself - is no member: it would be given a
        // cell and, an instant later, a float it has no configure for (returnFromStaleCell).
        // An owned master keeps its tile through full screen and back.
        function vacated() {
            return session.active && (!Tiling.alive(session.master) || !session.master.tile);
        }

        // A stack window was given its float back: remember the cell it had last been given.
        function expectReturn(id, float) {
            const cell = cellRects[id];
            if (cell) {
                returning[id] = { float: { x: float.x, y: float.y, width: float.width, height: float.height },
                                  cell: cell, until: Date.now() + root.staleCellMillis, asked: false };
            }
        }

        // Whether a window stands on a cell the tiler has taken back: the answer to the cell
        // landed after the float was given back, and the float has not followed (yet, or
        // ever: it is asked for once). That rectangle is no floating placement of the window.
        function onStaleCell(w) {
            const pending = returning[String(w.internalId)];
            return !!pending && Tiling.isOwnCell(pending.cell, frameRect(w), landingSlack());
        }

        // A geometry change of a window that was given its float back. On the cell it had
        // last been given: the late answer to that cell (Tiling.staleCellLanding) - the float
        // is asked for once more, where the sizes differ now and the client is told. Once,
        // within staleCellMillis, and not while the window is in the user's hand or in a mode
        // of its own; a window that lands there again, or later, stays, and nothing of it is
        // recorded while it does (onStaleCell). Anywhere else: the entry goes once the float
        // has been asked again, or once the bound has passed and the window has settled where
        // it stands - until then the cell's answer may still land, and it stays no placement
        // however late it does. A window that has settled somewhere else in the meantime (the
        // user moved it, the app moved itself) is taken back to that place, not to the float
        // the session saved: the cell's answer of a slow client can land after the move.
        // True when the change is the cell's: it is no placement.
        function returnFromStaleCell(w) {
            const id = String(w.internalId);
            const pending = returning[id];
            if (!pending) {
                return false;
            }
            const expired = Date.now() > pending.until;
            const frame = frameRect(w);
            if (!Tiling.isOwnCell(pending.cell, frame, landingSlack())) {
                const settled = Placement.settled(requestedRect(w), frame);
                if (pending.asked || (expired && settled)) {
                    delete returning[id];
                } else if (settled) {
                    pending.float = frame;
                }
                return false;
            }
            if (!pending.asked && !expired
                    && Tiling.staleCellLanding(pending, frameRect(w), requestedRect(w), landingSlack())
                    && !w.fullScreen && w.maximizeMode === 0 && !w.tile && !w.move && !w.resize
                    && Placement.onScreen(pending.float, screenRects())) {
                pending.asked = true;
                // Quiet first: nothing between here and the float is the window's place.
                const quietEntry = watched[id];
                if (quietEntry) {
                    quietEntry.quietUntil = Date.now() + quietMillis;
                }
                placing = true;
                w.frameGeometry = Qt.rect(pending.float.x, pending.float.y, pending.float.width, pending.float.height);
                placing = false;
                log("tiling: a window's late answer to its cell; its float is asked again");
            }
            return true;
        }

        // The floating frame a window brings into a session: where it stands, or where it is
        // going. A window that still stands on a cell the last session gave it has the float
        // that session saved; one whose frame KWin has not brought up to its request yet is
        // on its way to the request (the float's configure, in flight after an off and an on
        // in quick succession). The frame of either is a cell, and saved as the float it
        // would be where every later untoggle puts the window.
        function floatEntering(w) {
            const frame = frameRect(w);
            const pending = returning[String(w.internalId)];
            if (pending && Tiling.isOwnCell(pending.cell, frame, landingSlack())) {
                return pending.float;
            }
            const requested = requestedRect(w);
            if (requested && !Placement.settled(requested, frame)) {
                return requested;
            }
            return frame;
        }

        // Give every session member back its saved float - but only a float that still lands
        // on a screen the session has: an output that went away takes its coordinates with it,
        // and KWin has already evacuated such a window, which a stale absolute rectangle would
        // drag offscreen. The minimize watches are the live membership: minimized members are
        // out of the layout but keep their floats, while floated and closed windows were
        // unwatched and their floats dropped with them.
        // The members whose floats the end of a session restores: their ids and windows, read
        // from the members' watches.
        function stackMembers() {
            const out = [];
            for (const id in minimizeHandlers) {
                out.push({ id: id, w: minimizeHandlers[id].w });
            }
            return out;
        }

        // members: what stackMembers() gave (the script's teardown reads it before the
        // members' watches go); the watches as they are otherwise.
        function restoreStackFloats(members, animateRestore = false) {
            const list = members || stackMembers();
            placing = true;
            const screens = screenRects();
            for (let i = 0; i < list.length; ++i) {
                const id = list[i].id;
                const w = list[i].w;
                const saved = session.savedFloats[id];
                if (Tiling.alive(w) && saved && Placement.onScreen(saved, screens)) {
                    const frame = Qt.rect(saved.x, saved.y, saved.width, saved.height);
                    if (!animateRestore || !session.persistent || !session.generation
                            || typeof api?.restoreLayoutStackWindow !== "function"
                            || !api.restoreLayoutStackWindow(session.generation, w, frame, providerToken)) {
                        w.frameGeometry = frame;
                    }
                    expectReturn(id, saved);
                }
                // The restored window's own late commits of a cell must not record: the
                // geometry settles after the client acknowledges, and the quiet window the
                // restore path uses after moving a window is the tiler's here too.
                const entry = watched[id];
                if (entry) {
                    entry.quietUntil = Date.now() + quietMillis;
                }
            }
            placing = false;
        }

        // members: the stack's members as the script's teardown read them (teardown);
        // the members' watches otherwise.
        function untoggle(members, animateRestore = false) {
            if (!session.active) {
                return;
            }
            if (vacated() && apiAvailable && api) {
                // The native layer has released the master already and the tree's end is on
                // its way: this is that teardown, taken now (a press, or the script going, in
                // between). The explicit restore below would find nothing it owns, and the
                // master would be left at the tile's size with nobody to settle its record.
                const vacatedTree = session.generation;
                nativeTeardown(members);
                if (vacatedTree > 0) {
                    api.releaseTile(vacatedTree);
                }
                return;
            }
            restoreStackFloats(members, animateRestore);
            const master = session.master;
            const generation = session.generation;
            const animateMaster = animateRestore && session.persistent && generation > 0;
            const entry = root.watched[String(master.internalId)];
            if (entry) {
                entry.detachedMaster = "";
            }
            // The session is over before the native layer is told: releasing the tree reports
            // treeChanged with no live tree, and onTreeChanged would read that as a native
            // teardown of the session this untoggle is still ending.
            disconnectMinimizeHandlers();
            session = Tiling.createSession();
            cellRects = {};
            priorCellRects = {};
            reportSession();
            // The master's native restore: the Window Restore action (Meta+Backspace's path)
            // for that window, through the facade - the scripting Workspace has no slot for
            // the action, and it addresses a window, not whichever is active. KWin raises and
            // focuses the restored window, as the action does. Before the release: the action
            // restores an owned window, and a released one stays where it stands.
            try {
                if (apiAvailable && api && Tiling.alive(master)) {
                    if (!animateMaster || typeof api.restoreLayoutMasterWindow !== "function"
                            || !api.restoreLayoutMasterWindow(generation, master, providerToken)) {
                        api.restoreWindow(master);
                    }
                }
            } finally {
                // Release the tree whatever the restore did (a tree left behind blocks every
                // later createTile, and this session has already ended).
                if (apiAvailable && api && generation > 0) {
                    api.releaseTile(generation);
                }
            }
            log("tiling: off");
        }

        function relayout(knownCell: var) {
            if (!session.active) {
                return;
            }
            const layoutSession = session;
            const width = layoutSession.width;
            if (width && width.call) {
                // An unrelated membership or screen event may run inside a native notification.
                // Placing there would get Busy and take still-live members out of the stack.
                width.call.relayout = true;
                return;
            }
            if (layoutSession.persistent && width) {
                if (width.automaticPending) {
                    return;
                }
                const desired = layoutSession.stack.length > 0 ? width.accepted : 1;
                if (desired !== width.allocation) {
                    const entry = root.watched[String(layoutSession.master.internalId)];
                    if (!width.pinned && widthOwnerIsCurrent(layoutSession)
                            && !layoutSession.master.fullScreen && layoutSession.master.maximizeMode === 0
                            && entry?.maximizeRequested === 0
                            && !(preferredWidthRetry.running && preferredWidthRetry.owner === layoutSession)) {
                        resizeMasterWidth(layoutSession, desired, true);
                    }
                    return;
                }
            }
            const pass = {};
            stackLayoutPass = pass;
            const area = Workspace.clientArea(Workspace.MaximizeArea, session.output, session.desktop);
            const tile = knownCell || readMasterCell(layoutSession, !width || !width.pinned);
            if (!width || !width.pinned) {
                if (tile) {
                    layoutSession.dividerX = tile.x + tile.width;
                } else {
                    const fraction = Tiling.masterFraction({ masterFraction: root.tilingMasterFraction() });
                    layoutSession.dividerX = area.x + Math.round(area.width * fraction);
                }
            }
            const gap = tilingStackGap();
            const result = Tiling.layoutForSession(session, area, session.dividerX, gap);
            // The tiler's own writes: while these run, a geometry change is not the user's
            // hand (the manual-move detach reads this).
            const wasPlacing = placing;
            placing = true;
            try {
                applyStackLayout(result, layoutSession, pass);
            } finally {
                placing = wasPlacing;
            }
            if (session === layoutSession && layoutSession.persistent
                    && width.allocation !== 1 && layoutSession.stack.length === 0) {
                Qt.callLater(expandIfAlone, layoutSession);
            }
        }

        function expandIfAlone(owner: var): void {
            if (session === owner && owner.stack.length === 0 && !root.going) {
                relayout();
            }
        }

        function applyStackLayout(result, layoutSession, pass) {
            const layoutIsCurrent = () => session === layoutSession && stackLayoutPass === pass;
            const refused = [];
            // A later change landing on a cell is this write arriving (synchronously or in
            // the client's commit), not a manual move.
            for (let i = 0; i < result.placed.length; ++i) {
                const p = result.placed[i];
                const w = p.window;
                if (!Tiling.alive(w)) {
                    continue;
                }
                const id = String(w.internalId);
                const cell = Qt.rect(p.rect.x, p.rect.y, p.rect.width, p.rect.height);
                const oldCell = cellRects[id];
                const priorSnapshot = priorCellRects[id] ? priorCellRects[id].slice() : null;
                // A nested relayout or teardown can run after the geometry has changed,
                // before the facade returns. It needs to know which cell we just asked for.
                cellRects[id] = p.rect;
                if (oldCell && !Tiling.sameRect(oldCell, p.rect)) {
                    const now = Date.now();
                    const priors = (priorCellRects[id] || []).filter(entry =>
                        now <= entry.until && !Tiling.sameRect(entry.cell, p.rect) && !Tiling.sameRect(entry.cell, oldCell)
                    );
                    priors.push({ cell: oldCell, until: now + root.staleCellMillis });
                    priorCellRects[id] = priors;
                }
                let answer = 0; // TransientTileController::Result::Accepted
                if (api && typeof api.placeStackWindow === "function") {
                    answer = api.placeStackWindow(layoutSession.generation, w, cell, providerToken);
                    if (answer !== 0) {
                        log("tiling: a stack placement was refused (" + answer + ")");
                    }
                } else {
                    w.frameGeometry = cell;
                }
                if (answer === 6 && pendingStackOpens[id]) {
                    pendingStackOpens[id].superseded = true;
                }
                if (!layoutIsCurrent()) {
                    return;
                }
                if (!Tiling.alive(w)) {
                    delete cellRects[id];
                    delete priorCellRects[id];
                    continue;
                }
                if (answer !== 0) {
                    if (oldCell) {
                        cellRects[id] = oldCell;
                    } else {
                        delete cellRects[id];
                    }
                    if (priorSnapshot) {
                        priorCellRects[id] = priorSnapshot;
                    } else {
                        delete priorCellRects[id];
                    }
                    // A native refusal is not permission to make an unmarked cell write.
                    // Superseded (6) means a newer request won: equal geometry does not
                    // prove this tiler still owns it. Other refusals may leave our old cell.
                    if (answer !== 6 && oldCell && !w.move && !w.resize && Tiling.eligibleForStack(w)
                            && Tiling.onWorkspace(w, session.desktop, session.activity, session.output)
                            && Tiling.isOwnCell(oldCell, requestedRect(w) || frameRect(w), landingSlack())) {
                        result.floated.push(w);
                    } else {
                        refused.push(w);
                    }
                }
            }
            // A window whose minimum size does not fit its cell stops being managed. One the
            // layout had placed sits at a cell no untoggle can undo, so its saved float goes
            // back first; one the layout never placed already sits at its own float (the
            // geometry it keeps is its own). Either way the tiler never wrote anything it
            // owns, its moves reach the placement memory again, and the untoggle does not
            // drag it back to a rectangle it left before the session.
            const restores = Tiling.floatRestores(result.floated, session.savedFloats, cellRects);
            for (let i = 0; i < restores.length; ++i) {
                if (Tiling.alive(restores[i].window)) {
                    restores[i].window.frameGeometry =
                        Qt.rect(restores[i].rect.x, restores[i].rect.y, restores[i].rect.width, restores[i].rect.height);
                    if (!layoutIsCurrent()) {
                        return;
                    }
                    if (!Tiling.alive(restores[i].window)) {
                        continue;
                    }
                    expectReturn(String(restores[i].window.internalId), restores[i].rect);
                    // The restore's quiet: the starved member leaves the session right
                    // after this, and its client may still commit the old cell configure
                    // (a window without requestedGeometry support shows that commit as a
                    // settled frame) - unmanaged and unquieted, that late cell would record
                    // as the window's floating placement. The untoggle's float restores
                    // quiet the same second for the same reason.
                    const quietEntry = watched[String(restores[i].window.internalId)];
                    if (quietEntry) {
                        quietEntry.quietUntil = Date.now() + quietMillis;
                    }
                }
            }
            for (const w of result.floated.concat(refused)) {
                if (Tiling.alive(w)) {
                    detachWindow(w, false);
                }
            }
        }

        // Take a window out of the stack without touching the layout (a relayout that
        // floats windows is already computing the new column). keepFloat is the minimize
        // case: the window stays a member (it rejoins on restore, and the untoggle still
        // puts it back where it floated before the session).
        function detachWindow(w, keepFloat) {
            const idx = session.stack.indexOf(w);
            if (idx >= 0) {
                session.stack.splice(idx, 1);
            }
            if (!keepFloat) {
                delete session.savedFloats[String(w.internalId)];
                delete cellRects[String(w.internalId)];
                delete priorCellRects[String(w.internalId)];
                unwatchMinimize(w);
            }
        }

        // True skips the ordinary open restore: the stack enrolled the window (possibly
        // dormant), or newer intent superseded its stack request. An ineligible or ordinarily
        // refused addition still falls through to the open restore. The saved float is the
        // remembered placement when there is one, otherwise the window's current geometry.
        function addWindow(w, remembered) {
            if (!session.active || !w || manages(w) || holds(w)) {
                return false;
            }
            if (!managesDesktop(w) || (session.persistent
                    && (manualFloats[String(w.internalId)] === String(session.desktop.id)
                    || !fitsPreferredSplit(session.master, w, session.output, session.desktop,
                                          session.width.accepted)))) {
                return false;
            }
            const id = String(w.internalId);
            // A window that arrives minimized is the same member-to-be the toggle-on scan
            // watches (Tiling.eligibleDormant, the one rule): for it too, a later restore
            // emits no windowAdded - it was there all along - so the watch must go on now or
            // its restore floats over the managed column. The watch's restore path enrolls
            // it, with the eligibility recheck, and the float is the remembered placement
            // when the memory has one, as for every new member.
            if (Tiling.eligibleDormant(w)) {
                const g = remembered || w.frameGeometry;
                session.savedFloats[id] = { x: g.x, y: g.y, width: g.width, height: g.height };
                watchMinimize(w);
                return true;
            }
            if (!Tiling.eligibleForStack(w)) {
                return false;
            }
            const g = remembered || w.frameGeometry;
            session.savedFloats[id] = { x: g.x, y: g.y, width: g.width, height: g.height };
            session.stack.push(w);
            watchMinimize(w);
            const pending = { superseded: false };
            pendingStackOpens[id] = pending;
            try {
                relayout();
                return pending.superseded || session.stack.indexOf(w) >= 0;
            } finally {
                delete pendingStackOpens[id];
            }
        }

        // A stack window the user moved or resized by hand leaves the session: the move is its
        // new floating placement (recorded by the caller), the tiler never fights the user for
        // a cell, and the untoggle cannot write the saved float over the move. The master is
        // not this: its manual teardown is native (a manual move ends the tree), and a
        // maximize or full-screen frame of the master is a mode change, not a hand - cellRects
        // holds stack cells only, so including the master here would read its full-area frame
        // as a move and relayout the stack to nothing.
        function manualMoveOf(w) {
            if (!tiler.session.active || tiler.placing || !tiler.manages(w) || w === tiler.session.master) {
                return false;
            }
            const id = String(w.internalId);
            const cell = tiler.cellRects[id];
            if (tiler.session.persistent && !cell) {
                return Boolean(w.move || w.resize || w.tile || w.fullScreen || w.maximizeMode !== 0);
            }
            const frame = frameRect(w);
            const slack = landingSlack();
            if (Tiling.isOwnCell(cell, frame, slack)) {
                return false;
            }
            const requested = requestedRect(w);
            if (!w.move && !w.resize && (!requested || Tiling.isOwnCell(cell, requested, slack))) {
                const priors = tiler.priorCellRects[id];
                if (priors) {
                    const now = Date.now();
                    for (let i = priors.length - 1; i >= 0; --i) {
                        if (now <= priors[i].until && Tiling.isOwnCell(priors[i].cell, frame, slack)) {
                            return false;
                        }
                    }
                }
            }
            return true;
        }

        // How far a landed frame may be from its cell: the largest slack over the outputs. A
        // Wayland window lands on its own output's pixels, an X11 window on Xwayland's scale,
        // which is not the session output's on a mixed-scale setup.
        function landingSlack() {
            let slack = 0;
            const screens = Workspace.screens || [];
            for (let i = 0; i < screens.length; ++i) {
                slack = Math.max(slack, Tiling.cellSlack(screens[i] ? screens[i].devicePixelRatio : 1));
            }
            return slack;
        }

        // The user's manual move or resize of a stack member: it leaves the session (the
        // cell refills) and the move stands - the caller records it as the floating
        // placement the window now is.
        function detachManual(w) {
            if (session.persistent) {
                manualFloats[String(w.internalId)] = String(session.desktop.id);
            }
            detachWindow(w, false);
            relayout();
        }

        // A closed window leaves the session for good.
        function removeWindow(w) {
            if (!session.active || !w) {
                return;
            }
            detachWindow(w, false);
            relayout();
        }

        // The membership watch on every session member (and every dormant one): a window
        // that minimizes leaves the layout (its cell refills) and rejoins on restore - the
        // saved float survives both, so the untoggle still restores it - and a window that
        // moves to another desktop or activity during the session stops being managed:
        // the session is per-workspace, its cell belongs to the workspace it left, and the
        // move itself is the user's (the geometry it carries over stays its own; the float
        // is dropped so the untoggle cannot drag it back).
        function watchMinimize(w) {
            const id = String(w.internalId);
            if (!w || minimizeHandlers[id] || !w.minimizedChanged) {
                return;
            }
            const handler = function () {
                if (!session.active) {
                    return;
                }
                if (w.minimized) {
                    if (session.stack.indexOf(w) >= 0) {
                        detachWindow(w, true);
                        relayout();
                    }
                    return;
                }
                if (session.stack.indexOf(w) < 0 && managesDesktop(w) && Tiling.eligibleForStack(w)
                        && session.savedFloats[String(w.internalId)] !== undefined) {
                    session.stack.push(w);
                    relayout();
                }
            };
            // The leave check: a member that moved to another desktop, another activity or
            // another output stops being managed - the session is per-workspace and
            // per-screen, its cell belongs where the window no longer is, and the move
            // itself is the user's (the geometry it carries stays its own; the float is
            // dropped so the untoggle cannot drag it back). A dormant member-to-be (minimized
            // at toggle-on, not yet in the stack) has no cell, but its saved float belongs to
            // the view it left: drop it too, or the untoggle would drag the window back to a
            // desktop, activity or output it was moved away from while minimized.
            const workspaceLeft = function () {
                if (!session.active) {
                    return;
                }
                if (session.stack.indexOf(w) >= 0) {
                    if (!managesDesktop(w) || Boolean(w.keepAbove)) {
                        detachWindow(w, false);
                        relayout();
                        log("tiling: a member left the workspace");
                    }
                    return;
                }
                if (session.savedFloats[String(w.internalId)] !== undefined && (!managesDesktop(w) || Boolean(w.keepAbove))) {
                    delete session.savedFloats[String(w.internalId)];
                    unwatchMinimize(w);
                }
            };
            minimizeHandlers[id] = { w: w, handler: handler, onWorkspace: workspaceLeft };
            w.minimizedChanged.connect(handler);
            if (w.desktopsChanged) {
                w.desktopsChanged.connect(workspaceLeft);
            }
            if (w.keepAboveChanged) {
                w.keepAboveChanged.connect(workspaceLeft);
            }
            if (w.activitiesChanged) {
                w.activitiesChanged.connect(workspaceLeft);
            }
            if (w.outputChanged) {
                w.outputChanged.connect(workspaceLeft);
            }
        }

        function unwatchMinimize(w) {
            const id = String(w.internalId);
            const entry = minimizeHandlers[id];
            if (entry && entry.w) {
                if (entry.w.minimizedChanged) {
                    entry.w.minimizedChanged.disconnect(entry.handler);
                }
                if (entry.onWorkspace) {
                    if (entry.w.desktopsChanged) {
                        entry.w.desktopsChanged.disconnect(entry.onWorkspace);
                    }
                    if (entry.w.keepAboveChanged) {
                        entry.w.keepAboveChanged.disconnect(entry.onWorkspace);
                    }
                    if (entry.w.activitiesChanged) {
                        entry.w.activitiesChanged.disconnect(entry.onWorkspace);
                    }
                    if (entry.w.outputChanged) {
                        entry.w.outputChanged.disconnect(entry.onWorkspace);
                    }
                }
            }
            delete minimizeHandlers[id];
        }

        function disconnectMinimizeHandlers() {
            for (const id in minimizeHandlers) {
                unwatchMinimize(minimizeHandlers[id].w);
            }
        }

        function focusMaster() {
            if (session.active) {
                if (Tiling.alive(session.master)) {
                    Workspace.activeWindow = session.master;
                }
                return;
            }
            const view = activeWorkspaceView();
            const list = liveViewWindows(view);
            if (list.length > 0 && Tiling.alive(list[0])) {
                activateTiledTarget(view, list[0]);
            }
        }

        function focusNext() {
            if (session.active) {
                const next = Tiling.nextInCycle(session, Workspace.activeWindow);
                if (Tiling.alive(next)) {
                    Workspace.activeWindow = next;
                }
                return;
            }
            const view = activeWorkspaceView();
            const next = Tiling.nextInList(liveViewWindows(view), Workspace.activeWindow);
            if (Tiling.alive(next)) {
                activateTiledTarget(view, next);
            }
        }

        function focusPrevious() {
            if (session.active) {
                const prev = Tiling.previousInCycle(session, Workspace.activeWindow);
                if (Tiling.alive(prev)) {
                    Workspace.activeWindow = prev;
                }
                return;
            }
            const view = activeWorkspaceView();
            const prev = Tiling.previousInList(liveViewWindows(view), Workspace.activeWindow);
            if (Tiling.alive(prev)) {
                activateTiledTarget(view, prev);
            }
        }

        function toggleWindowFloating(): void {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return;
            }
            const w = Workspace.activeWindow;
            if (!Tiling.alive(w) || !w.normalWindow || w.transient || w.modal) {
                return;
            }
            const id = String(w.internalId);
            const keys = workspaceDwindleMemberViews(id);
            if (keys.length > 0) {
                let savedFloat = null;
                let targetDesktop = null;
                let targetOutput = w.output;
                let targetActivity = String(Workspace.currentActivity);
                let detached = false;
                for (const key of keys) {
                    const view = workspaceDwindleViews[key];
                    if (!view || !view.windows[id]) {
                        continue;
                    }
                    if (!savedFloat && view.windows[id].floating) {
                        savedFloat = cloneRect(view.windows[id].floating);
                        targetDesktop = resolveLiveDesktop(view.desktop);
                        targetOutput = view.output;
                        targetActivity = view.activity;
                    }
                    if (removeWindowFromWorkspaceView(key, id, false)) {
                        detached = true;
                    }
                }
                if (!detached) {
                    return;
                }
                delete workspaceFloatingBaselines[id];
                delete manualTiles[id];
                if (targetDesktop) {
                    manualFloats[id] = String(targetDesktop.id);
                }
                if (savedFloat && targetDesktop && targetOutput && Workspace.screens.includes(targetOutput)) {
                    const screens = root.screenRects();
                    const area = workspaceArea(targetOutput, targetDesktop);
                    const targetRect = Placement.onScreen(savedFloat, screens) ? savedFloat : {
                        x: Tiling.clamp(savedFloat.x, area.x, area.x + Math.max(0, area.width - savedFloat.width)),
                        y: Tiling.clamp(savedFloat.y, area.y, area.y + Math.max(0, area.height - savedFloat.height)),
                        width: savedFloat.width, height: savedFloat.height
                    };
                    if (root.watched[id]) {
                        root.watched[id].quietUntil = Date.now() + root.quietMillis;
                    }
                    const restoreWindows = Object.create(null);
                    restoreWindows[id] = { window: w, floating: cloneRect(targetRect) };
                    const restoreCells = [{ id: id, rect: targetRect }];
                    const restoreView = {
                        desktop: targetDesktop, activity: targetActivity, output: targetOutput,
                        windows: restoreWindows, tree: null, cells: restoreCells,
                        mode: "floating", pendingRevision: 0, restoreOnly: true
                    };
                    const res = submitWorkspaceDwindle(restoreView, restoreCells, true,
                                                       { fallback: null, terminal: true });
                    if (res !== 0 && res !== 6) {
                        w.frameGeometry = Qt.rect(targetRect.x, targetRect.y, targetRect.width, targetRect.height);
                    }
                }
                if (Tiling.alive(w) && Workspace.activeWindow !== w) {
                    Workspace.activeWindow = w;
                }
                reportSession();
                return;
            }
            if (!w.output || w.onAllDesktops || !w.desktops || w.desktops.length !== 1) {
                return;
            }
            const desktop = resolveLiveDesktop(w.desktops[0]);
            if (!desktop) {
                return;
            }
            const desktopId = String(desktop.id);
            if (root.desktopLayout(desktopId) === "floating" || Tiling.isX11Window(w) || !Tiling.eligibleForStack(w)) {
                return;
            }
            if (pendingWorkspaceAdds[id]) {
                delete pendingWorkspaceAdds[id];
                delete manualTiles[id];
                manualFloats[id] = desktopId;
                return;
            }
            delete manualFloats[id];
            clearWorkspaceDeclinedWindow(id);
            manualTiles[id] = desktopId;
            if (!addWorkspaceDwindleWindow(w, null, false)) {
                // Keep manualTiles[id] while a Busy(3) retry is queued; retryWorkspaceAdds()
                // clears it if admission fails terminally or exhausts retries.
                if (!pendingWorkspaceAdds[id]) {
                    delete manualTiles[id];
                }
            } else if (Tiling.alive(w) && Workspace.activeWindow !== w) {
                Workspace.activeWindow = w;
            }
        }

        function focusDirection(direction: string): void {
            if (root.going) {
                return;
            }
            const active = Workspace.activeWindow;
            if (canPlaceWorkspaceDwindle) {
                const view = activeWorkspaceView();
                if (!view || view.cells.length < 2) {
                    return;
                }
                const activeId = Tiling.alive(active) && view.windows[String(active.internalId)]
                    ? String(active.internalId) : (view.focused || view.cells[0].id);
                const liveCells = view.cells.filter(c => {
                    const member = view.windows[c.id];
                    return member && Tiling.alive(member.window) && !member.window.minimized;
                });
                const targetId = Tiling.findNeighbor(liveCells, activeId, direction);
                const target = targetId ? view.windows[targetId]?.window : null;
                if (Tiling.alive(target)) {
                    activateTiledTarget(view, target);
                }
                return;
            }
            if (!onActiveView() || !Tiling.alive(active)) {
                return;
            }
            const cells = [];
            if (Tiling.alive(session.master) && !session.master.minimized) {
                cells.push({ id: String(session.master.internalId), rect: root.frameRect(session.master) });
            }
            for (let i = 0; i < session.stack.length; ++i) {
                const s = session.stack[i];
                if (Tiling.alive(s) && !s.minimized) {
                    cells.push({ id: String(s.internalId), rect: root.frameRect(s) });
                }
            }
            const targetId = Tiling.findNeighbor(cells, String(active.internalId), direction);
            if (!targetId) {
                return;
            }
            const all = [session.master].concat(session.stack);
            const target = all.find(w => Tiling.alive(w) && String(w.internalId) === targetId);
            if (Tiling.alive(target)) {
                Workspace.activeWindow = target;
            }
        }

        function swapWorkspaceViewMembers(view: var, idA: string, idB: string, activeWin: var): bool {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch || !view) {
                return false;
            }
            if (!idA || !idB || idA === idB || !view.windows[idA] || !view.windows[idB]
                    || !view.cells || view.cells.length < 2) {
                return false;
            }
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (!liveDesktop || !Workspace.screens.includes(view.output)) {
                return false;
            }
            view.desktop = liveDesktop;
            const area = workspaceArea(view.output, liveDesktop);
            const configuredGap = tilingStackGap();
            const smartGaps = root.tilingSmartGaps();
            const gap = Tiling.effectiveGap(configuredGap, view.cells.length, smartGaps);
            const minimumFor = member => workspaceMinimum(view.windows[member].window);
            let nextTree = view.tree;
            let nextCells = null;
            if (view.mode === "dwindle") {
                nextTree = Dwindle.swapIds(view.tree, idA, idB);
                if (!nextTree) {
                    return false;
                }
                const swappedCells = view.cells.map(c => {
                    if (c.id === idA) {
                        return { id: idB, rect: cloneRect(c.rect) };
                    }
                    if (c.id === idB) {
                        return { id: idA, rect: cloneRect(c.rect) };
                    }
                    return { id: c.id, rect: cloneRect(c.rect) };
                });
                const sameArea = Tiling.sameRect(area, view.area) && view.gap === gap;
                const directFits = sameArea && swappedCells.every(c => Dwindle.fits(c.rect, minimumFor(c.id)));
                nextCells = directFits
                    ? swappedCells
                    : Dwindle.resizeCells(nextTree, swappedCells, view.area || area, area, gap, minimumFor);
            } else {
                const order = view.cells.map(c => c.id);
                const idxA = order.indexOf(idA);
                const idxB = order.indexOf(idB);
                if (idxA < 0 || idxB < 0) {
                    return false;
                }
                order[idxA] = idB;
                order[idxB] = idA;
                if (view.mode === "columns") {
                    const colFocusId = view.columnFocusId && order.includes(view.columnFocusId) ? view.columnFocusId : "";
                    const colFocusFrac = colFocusId !== "" ? (view.columnFocusFraction || 0) : 0;
                    const plan = Tiling.planWorkspaceColumns(order, colFocusId, area, gap, colFocusFrac, minimumFor);
                    nextCells = plan ? plan.cells : null;
                } else {
                    const plan = Tiling.planWorkspaceMasterStack(order, order[0], area, gap, view.fraction, minimumFor);
                    nextCells = plan ? plan.cells : null;
                }
            }
            if (!nextCells) {
                return false;
            }
            const prevTree = view.tree;
            const prevCells = view.cells;
            const prevArea = view.area;
            const prevGap = view.gap;
            const prevConfiguredGap = view.configuredGap;
            const prevSmartGaps = view.smartGaps;
            const prevFocused = view.focused;
            const prevZoomedId = view.zoomedId || "";
            const prevZoomedRect = view.zoomedRect || null;
            view.tree = nextTree;
            view.cells = nextCells;
            view.area = area;
            view.gap = gap;
            view.configuredGap = configuredGap;
            view.smartGaps = smartGaps;
            view.focused = idA;
            view.zoomedId = "";
            view.zoomedRect = null;
            const res = submitWorkspaceDwindle(view, nextCells, false);
            if (res !== 0) {
                if (res !== 6 || view.cells === nextCells) {
                    view.tree = prevTree;
                    view.cells = prevCells;
                    view.area = prevArea;
                    view.gap = prevGap;
                    view.configuredGap = prevConfiguredGap;
                    view.smartGaps = prevSmartGaps;
                    view.focused = prevFocused;
                    view.zoomedId = prevZoomedId;
                    view.zoomedRect = prevZoomedRect;
                }
                return false;
            }
            if (Tiling.alive(activeWin) && Workspace.activeWindow !== activeWin) {
                Workspace.activeWindow = activeWin;
            }
            reportSession();
            return true;
        }

        function tryDragSwapWorkspaceWindow(w: var, startFrame: var): bool {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch
                    || !Tiling.alive(w) || !startFrame) {
                return false;
            }
            if (w.tile || w.maximizeMode !== 0 || w.fullScreen || w.minimized || Boolean(w.keepAbove)) {
                return false;
            }
            const curFrame = root.frameRect(w);
            const dx = Math.abs(curFrame.x - startFrame.x);
            const dy = Math.abs(curFrame.y - startFrame.y);
            const dw = Math.abs(curFrame.width - startFrame.width);
            const dh = Math.abs(curFrame.height - startFrame.height);
            if (dx <= 2 && dy <= 2 && dw <= 2 && dh <= 2) {
                return false;
            }
            if (dw > 2 || dh > 2) {
                return false;
            }
            const id = String(w.internalId);
            const view = workspaceDwindleMemberView(id);
            if (!view || !view.windows[id] || !view.cells || view.cells.length < 2 || view.zoomedId) {
                return false;
            }
            const liveDesktop = resolveLiveDesktop(view.desktop);
            if (!liveDesktop || !Workspace.screens.includes(view.output)) {
                return false;
            }
            view.desktop = liveDesktop;
            if (!Tiling.onWorkspace(w, liveDesktop, view.activity, view.output)) {
                return false;
            }
            const area = workspaceArea(view.output, liveDesktop);
            let dropPoint = { x: curFrame.x + curFrame.width / 2, y: curFrame.y + curFrame.height / 2 };
            const cp = Workspace.cursorPos;
            if (cp && Number.isFinite(cp.x) && Number.isFinite(cp.y)
                    && cp.x >= curFrame.x && cp.x <= curFrame.x + curFrame.width
                    && cp.y >= curFrame.y && cp.y <= curFrame.y + curFrame.height) {
                dropPoint = { x: cp.x, y: cp.y };
            }
            const targetId = Tiling.findDragSwapTarget(view.cells, id, dropPoint, area);
            if (!targetId || targetId === id || !view.windows[targetId]) {
                return false;
            }
            return swapWorkspaceViewMembers(view, id, targetId, w);
        }

        function swapDirection(direction: string): void {
            if (root.going || !canPlaceWorkspaceDwindle || workspaceDwindleDispatch) {
                return;
            }
            const active = Workspace.activeWindow;
            if (!Tiling.alive(active)) {
                return;
            }
            const id = String(active.internalId);
            const view = workspaceDwindleViewForWindow(active);
            if (!view || !view.windows[id] || view.cells.length < 2) {
                return;
            }
            const targetId = Tiling.findNeighbor(view.cells, id, direction);
            if (!targetId || targetId === id || !view.windows[targetId]) {
                return;
            }
            swapWorkspaceViewMembers(view, id, targetId, active);
        }
    }

    // The tiler's shortcuts (sequence-less: the user assigns them; none claims a default key
    // from another action).
    ShortcutHandler {
        name: "Plasma Fusion: Tile Workspace"
        text: i18nd("plasmafusion", "Toggle dynamic tiling on this workspace")
        sequence: ""
        onActivated: tiler.toggle()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Use Master/Stack Layout"
        text: i18nd("plasmafusion", "Use the master-and-stack layout for this tiling session")
        sequence: ""
        onActivated: tiler.selectPolicy("master-stack")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Use Dwindle Layout"
        text: i18nd("plasmafusion", "Use the dwindle layout for this tiling session")
        sequence: ""
        onActivated: tiler.selectPolicy("dwindle")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Use Columns Layout"
        text: i18nd("plasmafusion", "Switch workspace layout to Columns")
        sequence: ""
        onActivated: tiler.selectPolicy("columns")
    }
    Loader {
        // A refused writer registers no width action, as for the transient tiler's resize.
        active: tiler.canResizeWidth || (root.nativeWriter && tiler.canPlaceWorkspaceDwindle)
        sourceComponent: ShortcutHandler {
            name: "Plasma Fusion: Toggle Master Column Width"
            text: i18nd("plasmafusion", "Toggle the width of the tiling master column")
            sequence: ""
            onActivated: tiler.toggleMasterWidth()
        }
    }
    Loader {
        active: tiler.canPlaceWorkspaceDwindle
        sourceComponent: ShortcutHandler {
            name: "Plasma Fusion: Promote Window to Master"
            text: i18nd("plasmafusion", "Swap the focused window with the Master/Stack master")
            sequence: ""
            onActivated: tiler.promoteWorkspaceMaster()
        }
    }
    ShortcutHandler {
        name: "Plasma Fusion: Toggle Window Floating"
        text: i18nd("plasmafusion", "Toggle floating state for the active window on a tiled desktop")
        sequence: ""
        onActivated: tiler.toggleWindowFloating()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Toggle Tile Zoom"
        text: i18nd("plasmafusion", "Toggle zoom for the active tiled window")
        sequence: ""
        onActivated: tiler.toggleTileZoom()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Master"
        text: i18nd("plasmafusion", "Focus the tiling master window")
        sequence: ""
        onActivated: tiler.focusMaster()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Next"
        text: i18nd("plasmafusion", "Focus the next window in the tiling cycle")
        sequence: ""
        onActivated: tiler.focusNext()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Previous"
        text: i18nd("plasmafusion", "Focus the previous window in the tiling cycle")
        sequence: ""
        onActivated: tiler.focusPrevious()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Left"
        text: i18nd("plasmafusion", "Focus the tiled window to the left")
        sequence: ""
        onActivated: tiler.focusDirection("left")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Right"
        text: i18nd("plasmafusion", "Focus the tiled window to the right")
        sequence: ""
        onActivated: tiler.focusDirection("right")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Up"
        text: i18nd("plasmafusion", "Focus the tiled window above")
        sequence: ""
        onActivated: tiler.focusDirection("up")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Focus Down"
        text: i18nd("plasmafusion", "Focus the tiled window below")
        sequence: ""
        onActivated: tiler.focusDirection("down")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Swap Left"
        text: i18nd("plasmafusion", "Swap the active tiled window with the window to the left")
        sequence: ""
        onActivated: tiler.swapDirection("left")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Swap Right"
        text: i18nd("plasmafusion", "Swap the active tiled window with the window to the right")
        sequence: ""
        onActivated: tiler.swapDirection("right")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Swap Up"
        text: i18nd("plasmafusion", "Swap the active tiled window with the window above")
        sequence: ""
        onActivated: tiler.swapDirection("up")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Tile Swap Down"
        text: i18nd("plasmafusion", "Swap the active tiled window with the window below")
        sequence: ""
        onActivated: tiler.swapDirection("down")
    }
    ShortcutHandler {
        name: "Plasma Fusion: Apply Workspace Set"
        text: i18nd("plasmafusion", "Apply a pending Plasma Fusion workspace set layout")
        sequence: ""
        onActivated: root.applyWorkspaceSetFromIpc()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Capture Workspace Set"
        text: i18nd("plasmafusion", "Capture current windows for a Plasma Fusion workspace set")
        sequence: ""
        onActivated: root.captureWorkspaceSetToIpc()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Review Workspace Set"
        text: i18nd("plasmafusion", "Review a Plasma Fusion workspace set without changing any window")
        sequence: ""
        onActivated: root.reviewWorkspaceSetFromIpc()
    }
    ShortcutHandler {
        name: "Plasma Fusion: Retry Workspace Set"
        text: i18nd("plasmafusion", "Move or start only the windows chosen in a Plasma Fusion workspace set review")
        sequence: ""
        onActivated: root.retryWorkspaceSetFromIpc()
    }

    // What the bars' layout controls are told about tiling (LayoutProvider.qml). Capable on the
    // native verdict alone: the writer accepted the registration (nativeWriter stays true only
    // then), the memory loaded from it, and the tiler's facade is complete - so the legacy
    // lane, a refused registration and a facade without restoreWindow never report ready, and
    // a memory that loads late turns it capable then. The session goes in through
    // tiler.reportSession.
    LayoutProvider {
        id: layoutProvider
        objectName: "layoutProvider"
        nativeCapable: root.nativeWriter && root.loaded && tiler.apiAvailable
        desktopLayoutFor: tiler.canResizeWidth ? root.desktopLayout : null
        tiledViewFor: tiler.canPlaceWorkspaceDwindle ? tiler.isWorkspaceViewTiled : null
        // A bar's set is refused busy while a start is retried (applier: Component.onCompleted).
        startPending: tiler.pendingStart !== null
    }

    // ---------------------------------------------------------------- start and stop

    Component.onCompleted: {
        log("started");
        const initialDesktops = Workspace.desktops || [];
        for (let i = 0; i < initialDesktops.length; ++i) {
            const d = initialDesktops[i];
            if (d && d.id !== undefined && d.id !== null) {
                knownDesktopIds[String(d.id)] = true;
            }
        }
        detectNativeWriter();
        registerWithWriter();
        tiler.detectApi();
        read();
        // Windows already open when the script (re)loads - a Fusion setup enables it in a running
        // session, a reconfigure can reload it - are watched so their moves and closes are
        // remembered; they are never moved by the script itself (KWin placed them already) and not
        // recorded until the user moves or closes them.
        const windows = Workspace.stackingOrder;
        let adopted = 0;
        for (let i = 0; i < windows.length; ++i) {
            const w = windows[i];
            if (!Tiling.alive(w) || !w.normalWindow || w.transient || w.modal) {
                continue;
            }
            if (!watched[String(w.internalId)]) {
                windowOpened(w, false);
                adopted++;
            }
        }
        if (adopted > 0) {
            log("adopted " + adopted + " open window(s)");
        }
        tiler.restoreRuntimeBaselines();
        // The records an earlier instance left (tiler.adoptStranded): after the provider's
        // registration, which settling needs (nativeWriter stays true only once it is
        // accepted), and the windows' adoption.
        if (tiler.apiAvailable && nativeWriter) {
            tiler.adoptStranded(windows);
        }
        // The provider applies a bar's set through the tiler, never holding the tiler itself.
        layoutProvider.applier = (request, done) => tiler.applyMode(request, done);
        layoutProvider.start();
    }

    // Disabled or KWin going away: the newest record goes out one last time, best effort (the D-Bus
    // message is on its way before the object dies) - also when an earlier write is still in
    // flight, as that one carries an older snapshot. Then the geometry handlers are disconnected:
    // KWin keeps one QML engine for its scripts and the windows outlive this object, so a handler
    // left connected would call into a destroyed context, and every disable/enable cycle would add
    // another.
    Component.onDestruction: {
        // See going. Nothing of the script answers anything from here on: the layout provider
        // goes offline first, then the memory's window handlers go, then the tiler's own
        // connections, and only then does the session end (tiler.teardown) - which moves the
        // provider no more.
        going = true;
        optionsConnections.enabled = false;
        optionsConnections.target = null;
        pruneLayoutsTimer.stop();
        pendingWorkspaceSets = [];
        workspaceSetReviews = [];
        workspaceSetRetries = [];
        workspaceSetLaunches = [];
        layoutProvider.retire();
        for (const key in watched) {
            disconnectHandlers(watched[key]);
        }
        tiler.teardown();
        if (!nativeWriter && Placement.teardownWrite(loaded, revision, sentRevision, sending, sendingRevision)) {
            writeCall.arguments = [writeScript(Placement.serialize(apps))];
            writeCall.call();
        }
    }
}
