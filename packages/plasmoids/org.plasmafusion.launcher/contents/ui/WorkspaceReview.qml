/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.activities as Activities

import "../code/commands.js" as Commands

// Review and Retry of a saved workspace set (docs/parts/shell-launcher.md, "Review and Retry"):
// its own window, opened from the set's row in the launcher and left open when the launcher
// closes. It asks the helper for a read-only review, shows where each saved app is, and lets the
// user choose what to do again. Nothing is chosen at first, and nothing starts or moves before
// Retry. Retry sends only the chosen slots, and a fresh review then shows where things are now.
// The review's token and window handles stay in this window's memory and the helper's
// arguments: no text, accessible name or log line carries them.
PlasmaCore.Dialog {
    id: window

    // main.qml: runExec(command, handler) and appInfos(desktopIds).
    property var launcher
    // The screen to centre on (logical px).
    property rect area: Qt.rect(0, 0, 1440, 900)
    property bool tablet: false
    readonly property alias pal: colors
    readonly property alias metrics: fusionMetrics
    // The colour scheme's window background that the text is drawn for.
    readonly property alias themeBackground: holder.themeBackground

    property string setId: ""
    property string setName: ""
    // idle, loading, ready, retrying, expired, error (no review) or activity (another activity).
    property string phase: "idle"
    property var review: null
    property var selection: []
    // The selection the user confirmed the moves for (Commands.workspaceConsentKey).
    property string consentKey: ""
    // The last retry's answers by slot index, each with the saved place it was asked for, and how
    // it ended: complete, partial, unconfirmed, lost, lost-other (another set's retry), not-sent,
    // mismatch (an answer about other apps) or changed (the set changed since).
    property var results: ({})
    property string notice: ""
    // Retries by set ID. pending holds each unanswered request's serial, even after closing.
    // how records a warning still needing a review: unconfirmed for an older window's
    // answer, lost for no usable answer or mismatch for an answer about other apps.
    // A new retry cannot clear it. Only a review begun after all replies can do that.
    // seen lists the other sets whose own review arrived since: their lists are current, and KWin
    // checks again at Retry, so they no longer warn about it.
    // Set IDs such as "constructor" must never match inherited properties.
    property var unsettled: Object.create(null)
    // Why the last review could not be made (phase error): the helper's reason, no-set,
    // no-helper, refused (Commands.parseWorkspaceReview()) or unreadable.
    property string failure: ""
    property var apps: ({})
    // Only the latest request can change the displayed answers.
    property int serial: 0
    // The activity the shown review belongs to.
    property string reviewActivity: ""
    // Put the keyboard on the first choice when the next review arrives.
    property bool focusOnReady: false

    readonly property string selectionKey: Commands.workspaceConsentKey(review, selection)
    readonly property bool movesChosen: selectionKey !== ""
    readonly property bool consentGiven: movesChosen && consentKey === selectionKey
    readonly property bool canRetry: phase === "ready" && selection.length > 0 && (!movesChosen || consentGiven)

    title: i18nc("@title:window", "Review and Retry")
    type: PlasmaCore.Dialog.Normal
    location: PlasmaCore.Types.Floating
    hideOnWindowDeactivate: false
    // The theme's solid dialog background: the standard one is 85 % opaque, so a white or a black
    // desktop showed through it and took the palette's text and boxes below WCAG AA and 3:1.
    backgroundHints: PlasmaCore.Dialog.SolidBackground
    x: Math.round(area.x + (area.width - width) / 2)
    y: Math.round(area.y + (area.height - height) / 2)

    // Qt Wayland applies a configure's size even below the minimum the window declared, and one
    // sent before the window grew can be applied after it: KWin's activation of a new window
    // carries the size it was mapped with. libplasma's Dialog then writes that size into the main
    // item and resizes the window only when the content's size changes again, so a review whose
    // list was already capped kept its loading height. The limits are the Dialog's own, from what
    // the content asks for (the main item's Layout.*): keep the real window inside them. KWin tiles
    // and maximizes only resizable windows, so only full screen sizes this one otherwise. It runs on
    // the next turn of the event loop: Dialog::resizeEvent() and Qt's applyConfigure() are still
    // running when the size changes.
    function keepWithinLimits(): void {
        if (!visible || visibility !== Window.Windowed) {
            return;
        }
        const w = Math.max(minimumWidth, Math.min(width, maximumWidth));
        const h = Math.max(minimumHeight, Math.min(height, maximumHeight));
        if (w !== width) {
            width = w;
        }
        if (h !== height) {
            height = h;
        }
    }
    onWidthChanged: Qt.callLater(keepWithinLimits)
    onHeightChanged: Qt.callLater(keepWithinLimits)
    onMinimumWidthChanged: Qt.callLater(keepWithinLimits)
    onMaximumWidthChanged: Qt.callLater(keepWithinLimits)
    onMinimumHeightChanged: Qt.callLater(keepWithinLimits)
    onMaximumHeightChanged: Qt.callLater(keepWithinLimits)

    function start(id: string, name: string): void {
        if (visible && id === setId) {
            // Chosen again while its window is open: to the front as it is, with the review or retry
            // in flight, the choices and the answers. Only a ready review's confirmation of moves is
            // taken back. With no review shown (it failed, or the activity changed), nothing is
            // there to keep: the set is reviewed again.
            raise();
            requestActivate();
            if (phase === "error" || phase === "activity") {
                focusOnReady = true;
                reviewAgain();
            } else if (phase === "ready") {
                consentKey = "";
            }
            return;
        }
        // Another set chosen while a retry runs: that answer is dropped, and its moves may have been
        // made (unsettled). So may an earlier retry's that got no answer.
        setId = id;
        setName = name;
        review = null;
        results = ({});
        notice = pendingNotice(id);
        focusOnReady = true;
        visible = true;
        requestActivate();
        runReview();
    }

    function closeReview(): void {
        visible = false;
    }

    onVisibleChanged: {
        if (!visible) {
            ++serial;
            expiry.stop();
            phase = "idle";
            review = null;
            selection = [];
            consentKey = "";
            results = ({});
            notice = "";
        }
    }

    // Review Again: a new review without the last retry's answers. That moves may have been made
    // is still said until a review made after the retry arrives.
    function reviewAgain(): void {
        results = ({});
        notice = pendingNotice(setId);
        runReview();
    }

    // The warning a window showing set `id` gives for retries whose effect is not known.
    function pendingNotice(id: string): string {
        const own = unsettled[id];
        if (own !== undefined) {
            return own.pending.length > 0 ? "unconfirmed" : own.how;
        }
        return otherSets(id).length > 0 ? "lost-other" : "";
    }

    // The names of the other sets whose retry the window showing set `id` still warns about.
    function otherSets(id: string): var {
        const names = [];
        for (const key of Object.keys(unsettled)) {
            if (key !== id && unsettled[key].seen.indexOf(id) < 0) {
                names.push(unsettled[key].name);
            }
        }
        return names;
    }

    function markSent(s: int): void {
        const next = Object.assign(Object.create(null), unsettled);
        const x = next[setId] || { how: "", pending: [] };
        next[setId] = { how: x.how, name: setName, seen: [], pending: x.pending.concat([s]) };
        unsettled = next;
    }

    // The window can close and reopen on the same set before a retry finishes. An old
    // callback accounts only for its own request, never for a newer retry or another set.
    function finishRetry(id: string, s: int, how: string): void {
        const x = unsettled[id];
        if (!x || x.pending.indexOf(s) < 0) {
            return;
        }
        const next = Object.assign(Object.create(null), unsettled);
        const pending = x.pending.filter(n => n !== s);
        const warning = x.how || how;
        if (pending.length === 0 && warning === "") {
            delete next[id];
        } else {
            next[id] = Object.assign({}, x, { pending: pending, how: warning });
        }
        unsettled = next;
    }

    // Other sets' retries no longer warn here. A review that raced this set's own retry
    // may have read the old positions, even if the retry's answer came back first.
    function reviewedSince(id: string, racedRetry: bool): void {
        const next = Object.create(null);
        for (const key of Object.keys(unsettled)) {
            const x = unsettled[key];
            if (key === id) {
                if (racedRetry) {
                    next[key] = x;
                }
            } else {
                next[key] = x.seen.indexOf(id) >= 0 ? x : Object.assign({}, x, { seen: x.seen.concat([id]) });
            }
        }
        unsettled = next;
    }

    // A read-only review. While it runs nothing can be chosen; the last retry's answers stay.
    function runReview(): void {
        const s = ++serial;
        expiry.stop();
        selection = [];
        consentKey = "";
        reviewActivity = activityNow();
        const command = Commands.workspaceReviewCommand(setId);
        if (!launcher || command === "") {
            review = null;
            failure = "no-set";
            phase = "error";
            return;
        }
        const racedRetry = unsettled[setId] !== undefined && unsettled[setId].pending.length > 0;
        phase = "loading";
        launcher.runExec(command, (code, out) => {
            if (s === window.serial) {
                window.reviewArrived(code, out, racedRetry);
            }
        });
    }

    function reviewArrived(code: int, out: string, racedRetry: bool): void {
        if (reviewActivity === "") {
            // The activity service had not answered when the review started (KWin's retry still
            // refuses a review from another activity: activity-changed).
            reviewActivity = activityNow();
        } else if (activityNow() !== reviewActivity) {
            leaveActivity();
            return;
        }
        const r = Commands.parseWorkspaceReview(code, out);
        if (!r || !r.available || r.set !== setId) {
            // A failed recheck after a retry keeps the reviewed apps for the retry's answers; no
            // status or choice from before the retry is shown (statusText(), the rows).
            if (Object.keys(results).length === 0) {
                review = null;
            }
            failure = r && !r.available ? r.reason : "unreadable";
            phase = "error";
            return;
        }
        reviewedSince(setId, racedRetry);
        if (notice === "lost-other" || (notice === "unconfirmed" && !racedRetry)) {
            notice = "";
        }
        const ids = [];
        for (const slot of r.slots) {
            ids.push(slot.app);
        }
        // An answer stays only beside the app and saved place it was asked for: the set may have
        // been saved again since the retry.
        const kept = {};
        let dropped = false;
        for (const key of Object.keys(results)) {
            const x = results[key];
            const now = r.slots[x.index];
            if (now && now.app === x.app && now.target.display === x.target.display && now.target.desktop === x.target.desktop) {
                kept[key] = x;
            } else {
                dropped = true;
            }
        }
        results = kept;
        if (dropped && notice !== "unconfirmed") {
            notice = "changed";
        }
        apps = launcher.appInfos(ids) || ({});
        review = r;
        const left = r.expiresAtMs - Commands.WORKSPACE_REVIEW_MARGIN_MS - Date.now();
        if (left <= 0) {
            expire();
            return;
        }
        phase = "ready";
        expiry.interval = left;
        expiry.restart();
        if (focusOnReady) {
            focusOnReady = false;
            Qt.callLater(focusFirstChoice);
        }
    }

    function toggle(slotIndex: int, candidateIndex: int): void {
        if (phase !== "ready") {
            return;
        }
        if (Commands.workspaceReviewExpired(review, Date.now())) {
            expire();
            return;
        }
        const next = Commands.toggleWorkspaceChoice(review, selection, slotIndex, candidateIndex);
        if (JSON.stringify(next) !== JSON.stringify(selection)) {
            // A confirmation is for one selection: choosing the same again later needs a new one.
            consentKey = "";
        }
        selection = next;
    }

    function confirmMoves(on: bool): void {
        consentKey = on && movesChosen ? selectionKey : "";
    }

    function retry(): void {
        if (!canRetry) {
            return;
        }
        const command = Commands.workspaceRetryCommand(review, selection, consentGiven, Date.now());
        if (command === "") {
            expire();
            return;
        }
        const asked = { "review": review, "selection": selection };
        const s = ++serial;
        expiry.stop();
        markSent(s);
        phase = "retrying";
        focusOnReady = true;
        launcher.runExec(command, (code, out) => {
            if (s === window.serial) {
                window.retryArrived(code, out, asked, s);
            } else {
                window.finishRetry(asked.review.set, s, "unconfirmed");
            }
        });
    }

    // An answer is never taken for placement: a fresh review shows where things are now.
    function retryArrived(code: int, out: string, asked: var, s: int): void {
        const r = Commands.parseWorkspaceRetry(code, out, asked.review, asked.selection);
        const byIndex = {};
        if (r && r.available) {
            for (const x of r.results) {
                byIndex[x.index] = Object.assign({ target: asked.review.slots[x.index].target }, x);
            }
            notice = r.complete ? "complete" : "partial";
        } else {
            // Unreadable counts as no answer: moves may stand.
            notice = r ? r.reason : "lost";
        }
        // Known when answered, or when nothing was sent.
        finishRetry(setId, s, notice === "lost" || notice === "mismatch" ? notice : "");
        if (unsettled[setId]) {
            notice = pendingNotice(setId);
        }
        results = byIndex;
        runReview();
    }

    function expire(): void {
        expiry.stop();
        selection = [];
        consentKey = "";
        phase = "expired";
    }

    // Another activity's windows are not shown, and an answer for the old one is dropped.
    function leaveActivity(): void {
        ++serial;
        expiry.stop();
        review = null;
        selection = [];
        consentKey = "";
        results = ({});
        notice = pendingNotice(setId);
        phase = "activity";
    }

    // The current activity, or "" while the activity service has not answered (KActivities then
    // reports the null UUID).
    function activityNow(): string {
        const id = String(currentActivity.activityId || "");
        return /^0{8}-0{4}-0{4}-0{4}-0{12}$/.test(id) ? "" : id;
    }

    onActiveFocusItemChanged: Qt.callLater(viewport.revealFocus)

    function focusFirstChoice(): void {
        if (phase !== "ready") {
            return;
        }
        flick.contentY = 0;
        for (let i = 0; i < slotRepeater.count; ++i) {
            const block = slotRepeater.itemAt(i);
            const row = block ? block.firstAvailable() : null;
            if (row) {
                row.forceActiveFocus(Qt.TabFocusReason);
                return;
            }
        }
        againButton.forceActiveFocus(Qt.TabFocusReason);
    }

    // Scrolls the list so that a focused choice in it is in view (not before the list has its size,
    // and never past either end).
    function reveal(item: Item): void {
        let inList = false;
        for (let it = item; it && !inList; it = it.parent) {
            inList = it === slotColumn;
        }
        if (!inList || flick.height <= 0 || !flick.visible) {
            return;
        }
        const p = item.mapToItem(slotColumn, 0, 0);
        let y = flick.contentY;
        if (p.y < y) {
            y = p.y;
        } else if (p.y + item.height > y + flick.height) {
            y = p.y + item.height - flick.height;
        }
        flick.contentY = Math.max(0, Math.min(y, slotColumn.implicitHeight - flick.height));
    }

    function choiceFor(slotIndex: int, candidateIndex: int): var {
        return candidateIndex === -1 ? Commands.workspaceLaunchChoice(review, selection, slotIndex)
                                     : Commands.workspaceMoveChoice(review, selection, slotIndex, candidateIndex);
    }

    function appName(slot: var): string {
        const info = apps[slot.app];
        return info && info.name ? String(info.name) : slot.app.replace(/\.desktop$/, "");
    }

    function phaseText(): string {
        switch (phase) {
        case "loading":
            return notice !== "" ? i18nc("@info review status", "Checking again to show where things are now.")
                                 : i18nc("@info review status", "Checking where each app is. Nothing changes until you choose.");
        case "ready":
            return notice === "unconfirmed"
                ? i18nc("@info review status", "Choose what to retry.")
                : i18nc("@info review status", "Choose what to retry. Nothing changes until you press Retry.");
        case "retrying":
            return i18nc("@info review status", "Sending your choices.");
        case "expired":
            return i18nc("@info review status", "This review has expired. Review again to choose.");
        case "error":
            return failureText(failure);
        case "activity":
            return i18nc("@info review status", "The activity changed. Review again to see this activity's windows.");
        }
        return "";
    }

    // Why a review could not be made, and what to do about it. No claim about what changed: a
    // review that failed after a retry, or after one that got no answer, cannot tell.
    function failureText(reason: string): string {
        switch (reason) {
        case "timeout":
            return i18nc("@info review status", "Could not check where the apps are: KWin did not answer. If Plasma Fusion was updated since you logged in, log out and back in, then try Review Again.");
        case "reply":
            return i18nc("@info review status", "Could not check where the apps are: KWin's answer was not in the expected form. If Plasma Fusion was updated since you logged in, log out and back in, then try Review Again.");
        case "kwin":
            return i18nc("@info review status", "Could not check where the apps are: KWin could not be reached. Reviews need a Plasma session with KWin. Try Review Again in a moment.");
        case "transport":
            return i18nc("@info review status", "Could not check where the apps are: this session's private runtime folder is missing or could not be used. Log out and back in, then try Review Again.");
        case "no-set":
            return i18nc("@info review status", "Could not read this set. It may have been removed or changed. Try Review Again.");
        case "no-helper":
            return i18nc("@info review status", "Could not check where the apps are: the Workspace Sets helper is not installed. Reinstall Plasma Fusion.");
        case "refused":
            return i18nc("@info review status", "Could not check where the apps are: the installed Workspace Sets helper does not take reviews. Update Plasma Fusion, then log out and back in.");
        }
        return i18nc("@info review status", "Could not check where the apps are: the helper's answer could not be read. Try Review Again.");
    }

    function noticeText(): string {
        // Whether a review made since the retry is shown: the list then shows where things are now.
        const current = phase === "ready" || phase === "expired";
        switch (notice) {
        case "complete":
            // Only a recheck that arrived shows where things are now.
            return current
                ? i18nc("@info after a retry", "Your choices were sent. Each app shows the answer; the list shows where things are now.")
                : i18nc("@info after a retry", "Your choices were sent. Each app shows the answer.");
        case "partial":
            return i18nc("@info after a retry", "Some choices were not done. Each app shows what happened.");
        case "unconfirmed":
            return i18nc("@info after a retry", "Some moves may have been made. Review again after the retry finishes to check where the apps are.");
        case "lost":
            return current
                ? i18nc("@info after a retry", "No answer came back, so some moves may have been made. The list shows where things are now.")
                : i18nc("@info after a retry", "No answer came back, so some moves may have been made. Review again to see where things are.");
        case "lost-other": {
            const names = otherSets(setId).map(n => i18nc("@item:intext %1 a workspace set's name", "“%1”", n));
            return names.length === 0 ? ""
                : i18ncp("@info after a retry, %2 the names of other workspace sets",
                         "An earlier retry of %2 was not confirmed, so some of its moves may have been made.",
                         "Earlier retries of %2 were not confirmed, so some of their moves may have been made.",
                         names.length, names.join(i18nc("@item:intext between workspace set names", ", ")));
        }
        case "not-sent":
            return i18nc("@info after a retry", "Nothing was sent, so nothing changed.");
        case "mismatch":
            return current
                ? i18nc("@info after a retry", "The answer was about other apps than you chose, so what was done is not confirmed. Some moves may have been made. The list shows where things are now.")
                : i18nc("@info after a retry", "The answer was about other apps than you chose, so what was done is not confirmed. Some moves may have been made. Review again to see where things are.");
        case "changed":
            return i18nc("@info after a retry", "Your choices were sent, but the set has changed since. Apps that changed show no answer; the list shows where things are now.");
        }
        return "";
    }

    function statusText(slot: var): string {
        if (phase === "loading" || phase === "retrying") {
            return i18nc("@info a saved app's status", "Checking");
        }
        if (phase === "error") {
            return i18nc("@info a saved app's status", "Not checked");
        }
        switch (slot.status) {
        case "placed":
            return i18nc("@info a saved app's status", "In its saved place");
        case "elsewhere":
            return i18nc("@info a saved app's status", "Open, not in its saved place");
        case "waiting":
            return i18nc("@info a saved app's status", "Starting, no window yet");
        case "missing":
            return i18nc("@info a saved app's status", "Not open");
        }
        return slot.target.displayAvailable ? i18nc("@info a saved app's status", "Saved desktop missing")
                                            : i18nc("@info a saved app's status", "Saved display not connected");
    }

    function targetText(slot: var): string {
        const target = slot.target;
        const place = target.display !== ""
            ? i18nc("@info %1 a display, %2 a desktop number", "Saved place: %1, desktop %2", target.display, target.desktop)
            : i18nc("@info %1 a desktop number", "Saved place: desktop %1", target.desktop);
        return i18nc("@info %1 slot number in the saved set, %2 its destination", "Slot %1. %2", slot.index + 1, place);
    }

    // Use the same position and size KWin compares, never a title or a window ID.
    function windowPlace(c: var): string {
        const geometry = i18nc("@info window position and size as percentages of the work area, %1 x, %2 y, %3 width, %4 height",
                               "%1% from left, %2% from top, %3% × %4%", c.x, c.y, c.width, c.height);
        return c.desktop === null ? i18nc("@info %1 a window position", "All desktops, %1", geometry)
                                  : i18nc("@info %1 a desktop number, %2 a window position", "Desktop %1, %2", c.desktop, geometry);
    }

    // Why a choice cannot be made, and how to get it back.
    function reasonText(reason: string): string {
        switch (reason) {
        case "fullscreen":
            return i18nc("@info why a window cannot be moved", "Full screen. Leave full screen, then review again.");
        case "tiled":
            return i18nc("@info why a window cannot be moved", "Tiled. Untile it, then review again.");
        case "target-tiled":
            return i18nc("@info why a window cannot be moved", "Its saved desktop tiles windows. Turn tiling off there, then review again.");
        case "multi-desktop":
            return i18nc("@info why a window cannot be moved", "On all desktops. Put it on one desktop, then review again.");
        case "keep-above":
            return i18nc("@info why a window cannot be moved", "Kept above others. Turn that off, then review again.");
        case "held":
            // KWin will not move or resize it (a window rule that forces its position or size, a
            // window of a fixed size), or not let it leave its display.
            return i18nc("@info why a window cannot be moved", "KWin keeps it in place, so it cannot be moved here. Move it yourself, or check its window rules.");
        case "minimized":
            return i18nc("@info why a window cannot be moved", "Minimized. Restore it, then review again.");
        case "indistinguishable":
            return i18nc("@info why a window cannot be moved", "Looks the same as another window of this app. Move it yourself.");
        case "ambiguous":
            return i18nc("@info why a window cannot be moved", "Not clear which app it belongs to. Move it yourself.");
        case "chosen-elsewhere":
            return i18nc("@info why a window cannot be moved", "Already chosen for another place of this app.");
        case "not-offered":
            return i18nc("@info why a window cannot be moved", "Not offered by this review.");
        case "display-missing":
            return i18nc("@info why an app cannot be started", "Its saved display is not connected. Connect it, then review again.");
        case "desktop-missing":
            return i18nc("@info why an app cannot be started", "Its saved desktop no longer exists. Add it back, then review again.");
        case "waiting":
            return i18nc("@info why an app cannot be started", "Already starting. Review again in a minute if no window appears.");
        case "placed":
            return i18nc("@info why an app cannot be started", "Already in its saved place.");
        case "not-missing":
            return i18nc("@info why an app cannot be started", "Already open.");
        }
        return "";
    }

    function declinedText(reason: string): string {
        switch (reason) {
        case "expired":
            return i18nc("@info why a retry was not done", "the review expired");
        case "set-changed":
            return i18nc("@info why a retry was not done", "the set changed");
        case "activity-changed":
            return i18nc("@info why a retry was not done", "the activity changed");
        case "not-offered":
            return i18nc("@info why a retry was not done", "not offered by the review");
        case "placed":
            return i18nc("@info why a retry was not done", "already in its saved place");
        case "waiting":
            return i18nc("@info why a retry was not done", "already starting");
        case "unavailable":
            return i18nc("@info why a retry was not done", "its saved display or desktop is missing");
        case "window-gone":
            return i18nc("@info why a retry was not done", "the window closed");
        case "window-changed":
            return i18nc("@info why a retry was not done", "the window changed");
        case "tiling":
            return i18nc("@info why a retry was not done", "tiling");
        case "minimized":
            return i18nc("@info why a retry was not done", "minimized");
        case "fullscreen":
            return i18nc("@info why a retry was not done", "full screen");
        case "multi-desktop":
            return i18nc("@info why a retry was not done", "on all desktops");
        case "keep-above":
            return i18nc("@info why a retry was not done", "kept above others");
        case "held":
            return i18nc("@info why a retry was not done", "KWin keeps it in place");
        case "indistinguishable":
            return i18nc("@info why a retry was not done", "looks the same as another window");
        case "ambiguous":
            return i18nc("@info why a retry was not done", "not clear which app it belongs to");
        case "not-missing":
            return i18nc("@info why a retry was not done", "already open");
        case "launch-limit":
            return i18nc("@info why a retry was not done", "too many recent starts, try again in a minute");
        }
        return "";
    }

    // What the last retry answered for a slot (what was asked, not where it is now).
    function resultText(result: var): string {
        if (!result) {
            return "";
        }
        if (result.outcome === "moved") {
            return i18nc("@info the last retry's answer for an app", "Last retry: moved");
        }
        if (result.outcome === "requested") {
            return result.action === "move" ? i18nc("@info the last retry's answer for an app", "Last retry: move requested")
                                            : i18nc("@info the last retry's answer for an app", "Last retry: start requested");
        }
        if (result.outcome === "failed") {
            return i18nc("@info the last retry's answer for an app", "Last retry: could not start");
        }
        return i18nc("@info the last retry's answer for an app, %1 is why", "Last retry: not done, %1", declinedText(result.reason));
    }

    mainItem: FocusScope {
        id: holder

        readonly property real maxHeight: Math.max(1, window.area.height - 32)
        readonly property color themeBackground: Kirigami.Theme.backgroundColor
        // The size the content asks for, never read back from the size the Dialog gives this item.
        // libplasma's Dialog writes that size itself (QQuickItem::setSize() in resizeEvent() and
        // updateLayoutParameters(), which bypasses the bindings here), on Wayland while the window
        // still has its previous size; limits bound to it kept that stale height.
        readonly property real wantedWidth: fusionMetrics.windowSize(Math.min(fusionMetrics.px(520), window.area.width - 32))
                                            - window.margins.left - window.margins.right
        readonly property real wantedHeight: Math.max(1, Math.min(layout.implicitHeight,
                                                                maxHeight - window.margins.top - window.margins.bottom))
        width: wantedWidth
        height: wantedHeight
        Layout.minimumWidth: wantedWidth
        Layout.maximumWidth: wantedWidth
        Layout.minimumHeight: wantedHeight
        Layout.maximumHeight: wantedHeight
        focus: true

        Kirigami.Theme.colorSet: Kirigami.Theme.Window
        Kirigami.Theme.inherit: false

        Keys.onEscapePressed: window.closeReview()

        // Not at the window's root: a Dialog's children are its main item.
        Activities.ActivityInfo {
            id: currentActivity
            activityId: ":current"
            // A switch of the current activity comes as nameChanged (ActivityInfo::setCurrentActivity).
            onNameChanged: {
                const now = window.activityNow();
                if (window.reviewActivity === "") {
                    // The activity service answered after the review started.
                    window.reviewActivity = now;
                } else if (window.phase !== "idle" && window.phase !== "activity" && now !== window.reviewActivity) {
                    window.leaveActivity();
                }
            }
        }

        Timer {
            id: expiry
            onTriggered: {
                if (window.phase === "ready") {
                    window.expire();
                }
            }
        }

        FusionMetrics {
            id: fusionMetrics
            area: window.area
            tablet: window.tablet
        }

        FusionColors {
            id: colors
            dark: {
                const c = holder.themeBackground;
                return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) < 0.5;
            }
            accent: Kirigami.Theme.highlightColor
        }

        // Keep the header and actions fixed while the list fits between them. On
        // very short screens scroll one continuous page, including the actions.
        Flickable {
            id: viewport
            anchors.fill: parent
            readonly property bool wholePage: height < layout.implicitHeight
                - (flick.visible ? Math.max(0, slotColumn.implicitHeight - fusionMetrics.px(120)) : 0)
            contentWidth: width
            contentHeight: layout.height
            interactive: wholePage
            boundsBehavior: Flickable.StopAtBounds
            clip: wholePage

            function revealFocus(): void {
                const item = window.activeFocusItem;
                if (!wholePage || !item || !window.visible) {
                    contentY = 0;
                    return;
                }
                const top = item.mapToItem(layout, 0, 0).y;
                if (top < contentY || top + item.height > contentY + height) {
                    contentY = Math.max(0, Math.min(top, contentHeight - height));
                }
            }

            onHeightChanged: Qt.callLater(revealFocus)
            onContentHeightChanged: Qt.callLater(revealFocus)
            T.ScrollBar.vertical: ThinScrollBar {
                id: pageBar
                pal: colors
                visible: viewport.wholePage && size < 1.0
            }
        }

        ColumnLayout {
            id: layout
            parent: viewport.contentItem
            // Leave the overlay scrollbar clear of buttons and keyboard focus rings.
            width: viewport.width - (pageBar.visible ? pageBar.width + 4 : 0)
            height: viewport.wholePage ? implicitHeight : viewport.height
            spacing: fusionMetrics.px(12)

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: fusionMetrics.px(4)
                spacing: fusionMetrics.px(12)

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: fusionMetrics.px(2)

                    FusionText {
                        Layout.fillWidth: true
                        text: i18nc("@title", "Review and Retry")
                        color: colors.text
                        metrics: fusionMetrics
                        px: 17
                        weight: 800
                        wrapMode: Text.Wrap
                        Accessible.role: Accessible.Heading
                        Accessible.name: text
                    }
                    FusionText {
                        Layout.fillWidth: true
                        text: window.setName
                        color: colors.muted
                        metrics: fusionMetrics
                        px: 13
                        weight: 700
                        elide: Text.ElideRight
                    }
                }

                RoundButton {
                    objectName: "reviewClose"
                    Layout.alignment: Qt.AlignTop
                    pal: colors
                    glyph: "clear"
                    // Touch: 44 px whatever the text size (as Chip).
                    size: Math.max(fusionMetrics.touch ? 44 : 0, fusionMetrics.hit(fusionMetrics.px(32)))
                    text: i18nc("@action:button", "Close")
                    onClicked: window.closeReview()
                }
            }

            FusionText {
                objectName: "reviewStatus"
                Layout.fillWidth: true
                text: window.phaseText()
                color: colors.textSecondary
                metrics: fusionMetrics
                px: 13
                wrapMode: Text.Wrap
                Accessible.role: Accessible.StaticText
                Accessible.name: text
            }

            FusionText {
                objectName: "reviewNotice"
                Layout.fillWidth: true
                visible: text.length > 0
                text: window.noticeText()
                color: colors.text
                metrics: fusionMetrics
                px: 13
                weight: 700
                wrapMode: Text.Wrap
                Accessible.role: Accessible.StaticText
                Accessible.name: text
            }

            Flickable {
                id: flick
                interactive: !viewport.wholePage
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: slotColumn.implicitHeight
                Layout.minimumHeight: Math.min(fusionMetrics.px(120), slotColumn.implicitHeight)
                visible: slotRepeater.count > 0
                contentWidth: width
                contentHeight: slotColumn.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                T.ScrollBar.vertical: ThinScrollBar {
                    id: slotBar
                    pal: colors
                    visible: size < 1.0
                }

                ColumnLayout {
                    id: slotColumn
                    // The scroll bar lies over the list's right edge: leave it a gutter.
                    width: flick.width - (slotBar.visible ? slotBar.width + fusionMetrics.px(4) : 0)
                    spacing: fusionMetrics.px(10)

                    Repeater {
                        id: slotRepeater
                        model: window.review ? window.review.slots : []

                        delegate: ColumnLayout {
                            id: block

                            required property var modelData
                            required property int index
                            readonly property var slot: modelData
                            readonly property var result: window.results[slot.index] || null
                            readonly property bool launchable: slot.status === "missing" || slot.status === "unavailable"
                                                               || slot.status === "waiting"

                            Layout.fillWidth: true
                            spacing: fusionMetrics.px(6)

                            function firstAvailable(): Item {
                                for (let i = 0; i < candidateRepeater.count; ++i) {
                                    const row = candidateRepeater.itemAt(i);
                                    if (row && row.choiceRow.enabled) {
                                        return row.choiceRow;
                                    }
                                }
                                return launchRow.visible && launchRow.enabled ? launchRow : null;
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.bottomMargin: fusionMetrics.px(4)
                                implicitHeight: fusionMetrics.hairline
                                visible: block.index > 0
                                color: colors.footerEdge
                            }

                            // The app's heading, also a stop for Tab (before the app's choices), so
                            // an app with nothing to choose, or an expired review, is still reached
                            // and read: the app, its saved place, its status and the last retry's
                            // answer. A click does not focus it. The ring is on its own edge, inside
                            // the list's gutter.
                            T.Control {
                                id: heading
                                objectName: "reviewSlotHeading-" + block.slot.index
                                Layout.fillWidth: true
                                // A template control has no size of its own (a style gives it one).
                                implicitWidth: implicitContentWidth + leftPadding + rightPadding
                                implicitHeight: implicitContentHeight + topPadding + bottomPadding
                                focusPolicy: Qt.TabFocus
                                horizontalPadding: fusionMetrics.px(8)
                                verticalPadding: fusionMetrics.px(4)

                                Accessible.role: Accessible.Heading
                                Accessible.name: block.result !== null
                                    ? i18nc("@info:accessible %1 an app, %2 its saved place, %3 its status, %4 the last retry's answer",
                                            "%1. %2. %3. %4", window.appName(block.slot), window.targetText(block.slot),
                                            window.statusText(block.slot), window.resultText(block.result))
                                    : i18nc("@info:accessible %1 an app, %2 its saved place, %3 its status", "%1. %2. %3",
                                            window.appName(block.slot), window.targetText(block.slot),
                                            window.statusText(block.slot))

                                onActiveFocusChanged: if (activeFocus) window.reveal(heading)

                                background: Rectangle {
                                    visible: heading.visualFocus
                                    radius: fusionMetrics.px(10)
                                    color: "transparent"
                                    border.width: 2
                                    border.color: colors.focusRing
                                }

                                contentItem: ColumnLayout {
                                    spacing: fusionMetrics.px(6)

                                    // The status beside the app, or under it on a narrow window.
                                    GridLayout {
                                        id: slotHead
                                        readonly property bool narrow: slotColumn.width < fusionMetrics.px(400)
                                        Layout.fillWidth: true
                                        columns: narrow ? 2 : 3
                                        columnSpacing: fusionMetrics.px(10)
                                        rowSpacing: fusionMetrics.px(2)

                                        Kirigami.Icon {
                                            Layout.row: 0
                                            Layout.column: 0
                                            Layout.rowSpan: slotHead.narrow ? 2 : 1
                                            Layout.alignment: Qt.AlignTop
                                            Layout.preferredWidth: fusionMetrics.px(28)
                                            Layout.preferredHeight: fusionMetrics.px(28)
                                            source: {
                                                const info = window.apps[block.slot.app];
                                                return info && info.icon ? info.icon : "application-x-executable";
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.row: 0
                                            Layout.column: 1
                                            Layout.fillWidth: true
                                            spacing: fusionMetrics.px(2)

                                            FusionText {
                                                Layout.fillWidth: true
                                                text: window.appName(block.slot)
                                                color: colors.text
                                                metrics: fusionMetrics
                                                px: 14
                                                weight: 800
                                                elide: Text.ElideRight
                                            }
                                            FusionText {
                                                Layout.fillWidth: true
                                                text: window.targetText(block.slot)
                                                color: colors.muted
                                                metrics: fusionMetrics
                                                px: 12
                                                wrapMode: Text.Wrap
                                            }
                                        }

                                        FusionText {
                                            objectName: "reviewSlotStatus-" + block.slot.index
                                            Layout.row: slotHead.narrow ? 1 : 0
                                            Layout.column: slotHead.narrow ? 1 : 2
                                            Layout.fillWidth: slotHead.narrow
                                            Layout.alignment: Qt.AlignTop
                                            Layout.maximumWidth: slotHead.narrow ? Number.POSITIVE_INFINITY : slotColumn.width * 0.42
                                            text: window.statusText(block.slot)
                                            color: colors.textSecondary
                                            metrics: fusionMetrics
                                            px: 12
                                            weight: 700
                                            wrapMode: Text.Wrap
                                            horizontalAlignment: slotHead.narrow ? Text.AlignLeft : Text.AlignRight
                                        }
                                    }

                                    FusionText {
                                        objectName: "reviewSlotResult-" + block.slot.index
                                        Layout.fillWidth: true
                                        visible: block.result !== null
                                        text: window.resultText(block.result)
                                        color: colors.text
                                        metrics: fusionMetrics
                                        px: 12
                                        weight: 700
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }

                            Repeater {
                                id: candidateRepeater
                                model: window.phase === "error" ? [] : block.slot.candidates

                                delegate: ColumnLayout {
                                    id: candidateBlock

                                    required property var modelData
                                    required property int index
                                    readonly property var choice: window.choiceFor(block.slot.index, index)
                                    readonly property alias choiceRow: moveRow

                                    Layout.fillWidth: true
                                    spacing: fusionMetrics.px(2)

                                    ChoiceRow {
                                        id: moveRow
                                        objectName: "reviewChoice-" + block.slot.index + "-" + candidateBlock.index
                                        Layout.fillWidth: true
                                        pal: colors
                                        metrics: fusionMetrics
                                        enabled: window.phase === "ready" && candidateBlock.choice.available
                                        checked: candidateBlock.choice.chosen
                                        text: candidateBlock.modelData.display !== ""
                                              ? i18nc("@option:check %1 a display", "Move the window from %1", candidateBlock.modelData.display)
                                              : i18nc("@option:check", "Move this window")
                                        detail: window.windowPlace(candidateBlock.modelData)
                                        reason: window.phase === "ready" ? window.reasonText(candidateBlock.choice.reason) : ""
                                        Accessible.name: i18nc("@info:accessible %1 an app, %2 a display, %3 where on it",
                                                               "Move the %1 window from %2, %3, to its saved place",
                                                               window.appName(block.slot), candidateBlock.modelData.display,
                                                               moveRow.detail)
                                        onClicked: window.toggle(block.slot.index, candidateBlock.index)
                                        onActiveFocusChanged: if (activeFocus) window.reveal(moveRow)
                                    }

                                    FusionText {
                                        objectName: "reviewReason-" + block.slot.index + "-" + candidateBlock.index
                                        Layout.fillWidth: true
                                        Layout.leftMargin: moveRow.textInset
                                        visible: text.length > 0
                                        text: moveRow.reason
                                        color: colors.textSecondary
                                        metrics: fusionMetrics
                                        px: 12
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }

                            ChoiceRow {
                                id: launchRow
                                readonly property var choice: window.choiceFor(block.slot.index, -1)
                                objectName: "reviewLaunch-" + block.slot.index
                                Layout.fillWidth: true
                                visible: block.launchable && window.phase !== "error"
                                pal: colors
                                metrics: fusionMetrics
                                enabled: window.phase === "ready" && launchRow.choice.available
                                checked: launchRow.choice.chosen
                                text: i18nc("@option:check %1 an app", "Start %1", window.appName(block.slot))
                                detail: ""
                                reason: window.phase === "ready" ? window.reasonText(launchRow.choice.reason) : ""
                                Accessible.name: launchRow.text
                                onClicked: window.toggle(block.slot.index, -1)
                                onActiveFocusChanged: if (activeFocus) window.reveal(launchRow)
                            }

                            FusionText {
                                objectName: "reviewReason-" + block.slot.index + "--1"
                                Layout.fillWidth: true
                                Layout.leftMargin: launchRow.textInset
                                visible: launchRow.visible && text.length > 0
                                text: launchRow.reason
                                color: colors.textSecondary
                                metrics: fusionMetrics
                                px: 12
                                wrapMode: Text.Wrap
                            }

                            FusionText {
                                Layout.fillWidth: true
                                visible: block.slot.omitted > 0 && window.phase !== "error"
                                text: i18ncp("@info", "%1 more window of this app is not listed", "%1 more windows of this app are not listed",
                                             block.slot.omitted)
                                color: colors.muted
                                metrics: fusionMetrics
                                px: 12
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }

            // Moves need a confirmation for this selection: a moved window can land on a display
            // that others are watching.
            ChoiceRow {
                id: consentRow
                objectName: "reviewConsent"
                Layout.fillWidth: true
                visible: window.movesChosen && (window.phase === "ready" || window.phase === "retrying")
                pal: colors
                metrics: fusionMetrics
                enabled: window.phase === "ready"
                checked: window.consentGiven
                text: i18nc("@option:check", "Move the chosen windows")
                detail: i18nc("@info", "Each moved window goes to its saved display. If that display is shared in a meeting or recorded, others will see the window.")
                Accessible.name: consentRow.text
                onClicked: window.confirmMoves(!window.consentGiven)
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: fusionMetrics.px(4)
                spacing: fusionMetrics.px(8)

                FusionText {
                    Layout.fillWidth: true
                    text: window.selection.length === 0 ? i18nc("@info", "Nothing chosen")
                                                        : i18ncp("@info", "%1 chosen", "%1 chosen", window.selection.length)
                    color: colors.muted
                    metrics: fusionMetrics
                    px: 12
                    weight: 700
                    elide: Text.ElideRight
                }

                ActionButton {
                    id: againButton
                    objectName: "reviewAgain"
                    pal: colors
                    metrics: fusionMetrics
                    enabled: window.phase !== "loading" && window.phase !== "retrying"
                    text: i18nc("@action:button", "Review Again")
                    onClicked: window.reviewAgain()
                }

                ActionButton {
                    objectName: "reviewRetry"
                    pal: colors
                    metrics: fusionMetrics
                    primary: true
                    enabled: window.canRetry
                    text: i18nc("@action:button", "Retry")
                    onClicked: window.retry()
                }
            }
        }
    }

    // A choice: a check box row with a second line, and why it cannot be chosen (shown below it by
    // the caller, so that the reason keeps full contrast while the row is dimmed).
    component ChoiceRow: T.CheckBox {
        id: row

        property FusionColors pal
        property FusionMetrics metrics
        property string detail: ""
        property string reason: ""
        readonly property real textInset: box.width + metrics.px(10) + horizontalPadding

        // Touch: 44 px whatever the text size (as Chip). The text is centred in the row, and the
        // box beside its first line.
        implicitHeight: Math.max(metrics.touch ? 44 : 0, metrics.hit(metrics.px(36)), labels.implicitHeight + 2 * metrics.px(8))
        horizontalPadding: metrics.px(8)
        verticalPadding: (implicitHeight - labels.implicitHeight) / 2
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        // The window owns the choice: a press asks it, and `checked` follows its answer.
        nextCheckState: () => row.checkState

        Accessible.role: Accessible.CheckBox
        Accessible.name: text
        Accessible.checkable: true
        Accessible.checked: row.checked
        Accessible.description: reason !== "" ? reason : detail

        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()

        background: Rectangle {
            radius: row.metrics.px(10)
            color: row.hovered && row.enabled ? row.pal.rowHover : "transparent"

            // The keyboard ring on the row's own edge: a ring outside it would cover the next row.
            Rectangle {
                visible: row.visualFocus
                anchors.fill: parent
                radius: parent.radius
                color: "transparent"
                border.width: 2
                border.color: row.pal.focusRing
            }
        }

        contentItem: RowLayout {
            spacing: row.metrics.px(10)
            opacity: row.enabled ? 1 : 0.55

            Rectangle {
                id: box
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: row.metrics.px(1)
                implicitWidth: row.metrics.px(18)
                implicitHeight: row.metrics.px(18)
                radius: row.metrics.px(5)
                color: row.checked ? row.pal.accentFill : row.pal.field
                border.width: row.checked ? 0 : Math.max(1, row.metrics.hairline)
                border.color: row.pal.muted

                Glyph {
                    anchors.centerIn: parent
                    visible: row.checked
                    name: "check"
                    size: row.metrics.px(14)
                    strokeWidth: 2.4
                    color: "#ffffff"
                }
            }

            ColumnLayout {
                id: labels
                Layout.fillWidth: true
                spacing: row.metrics.px(2)

                FusionText {
                    Layout.fillWidth: true
                    text: row.text
                    color: row.pal.text
                    metrics: row.metrics
                    px: 13
                    weight: 700
                    wrapMode: Text.Wrap
                }
                FusionText {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: row.detail
                    color: row.pal.muted
                    metrics: row.metrics
                    px: 12
                    wrapMode: Text.Wrap
                }
            }
        }
    }

    // A footer action as a pill: the accent gradient for the main one, the pill colours otherwise.
    component ActionButton: T.AbstractButton {
        id: action

        property FusionColors pal
        property FusionMetrics metrics
        property bool primary: false

        implicitWidth: Math.max(label.implicitWidth + metrics.px(32), implicitHeight)
        // Touch: 44 px whatever the text size (as Chip).
        implicitHeight: Math.max(metrics.touch ? 44 : 0, metrics.hit(metrics.px(34)))
        hoverEnabled: true
        focusPolicy: Qt.TabFocus
        // Disabled while it works, the button loses the focus, and Qt gives it back with no reason,
        // so without its ring: a press from the keyboard keeps the ring.
        property bool keyFocus: false
        onVisualFocusChanged: if (visualFocus) keyFocus = true
        onActiveFocusChanged: if (!activeFocus && enabled) keyFocus = false
        onEnabledChanged: if (enabled && keyFocus && activeFocus && !visualFocus) focusReason = Qt.TabFocusReason

        Accessible.role: Accessible.Button
        Accessible.name: text

        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()

        background: Rectangle {
            radius: height / 2
            opacity: action.enabled ? 1 : 0.45
            border.width: action.primary || action.pal.dark ? 0 : action.metrics.hairline
            border.color: action.pal.chipBorder
            antialiasing: true
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: action.primary ? action.pal.accentTop
                         : (action.hovered || action.down ? action.pal.pillHoverTop : action.pal.pillTop)
                }
                GradientStop {
                    position: 1.0
                    color: action.primary ? action.pal.accentBottom
                         : (action.hovered || action.down ? action.pal.pillHoverBottom : action.pal.pillBottom)
                }
            }

            FusionSpecularRim {
                anchors.fill: parent
                radius: parent.radius
                inset: parent.border.width
                color: action.primary ? Qt.rgba(1, 1, 1, 0.24) : action.pal.chipRim
                visible: !action.down
            }

            FocusRing {
                visible: action.visualFocus
                baseRadius: action.height / 2
                ringColor: action.pal.focusRing
            }
        }

        contentItem: FusionText {
            id: label
            text: action.text
            color: action.primary ? "#ffffff" : action.pal.textSecondary
            opacity: action.enabled ? 1 : 0.7
            metrics: action.metrics
            px: 13
            weight: 700
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
}
