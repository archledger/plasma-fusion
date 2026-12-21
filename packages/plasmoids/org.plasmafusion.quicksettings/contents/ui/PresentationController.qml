// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import "../code/presentation.js" as Presentation

// The tile and shortcut outlive the page, including while a restore is in flight.
QtObject {
    id: controller

    required property var execService
    required property bool popupOpen
    property bool loading: false
    signal attentionRequested(string text)

    property var result: null
    property bool active: false
    property bool busy: false
    property bool refreshing: false
    property var pendingToggles: []
    property int generation: 0
    readonly property var life: QtObject { property bool alive: true }
    readonly property string kind: Presentation.statusKind(result)
    readonly property bool available: !!execService && (!result || !result.missingHelper)
    readonly property bool needsAttention: kind === "partial" || kind === "restore" || kind === "unverified"
    readonly property string subtitle: {
        if (busy || (!result && refreshing)) {
            return i18nc("@info:status Presentation", "Updating…");
        }
        switch (kind) {
        case "restore":
            return i18nc("@info:status Presentation", "Restore failed");
        case "partial":
            return i18nc("@info:status Presentation", "Partial");
        case "unverified":
            return i18nc("@info:status Presentation", "Unverified");
        case "active":
            return i18nc("@info:status Presentation", "Active");
        default:
            return i18nc("@info:status Presentation", "Off");
        }
    }

    Component.onDestruction: life.alive = false
    onExecServiceChanged: Qt.callLater(drain)
    onLoadingChanged: Qt.callLater(drain)

    function drain(): void {
        if (!busy && pendingToggles.length && (execService || !loading)) {
            toggle(pendingToggles.shift());
        }
    }

    function finish(code: int, stdout: string, shortcut: bool): void {
        busy = false;
        refreshing = false;
        const parsed = Presentation.parseHelperResult(code, stdout);
        if (parsed.ok || parsed.error === "restore_failed") {
            active = parsed.state.active;
        } else if (kind === "restore") {
            // A failed reply cannot show that restoring finished, so keep the steps still pending.
            parsed.state = result.state;
        }
        result = parsed;
        // Screen shares can include the OSD. Never pass through helper diagnostics.
        if (needsAttention && !popupOpen && (shortcut || (!parsed.ok && pendingToggles.includes(true)))) {
            attentionRequested(i18nc("@info:osd", "Check Presentation settings"));
        }
        if (!parsed.ok) {
            pendingToggles = [];
        } else {
            drain();
        }
    }

    function run(command: string, status: bool, shortcut: bool): void {
        const token = life;
        const current = ++generation;
        refreshing = status;
        busy = !status;
        if (!execService || !command) {
            finish(1, "", shortcut);
            return;
        }
        execService.run(command, (code, output) => {
            if (token && token.alive && current === controller.generation) {
                controller.finish(code, output, shortcut);
            }
        });
    }

    function refresh(): void {
        if (!busy && !refreshing && (execService || !loading)) {
            run(Presentation.statusCommand(), true, false);
        }
    }

    function toggle(shortcut: bool): bool {
        if (busy || (!execService && loading)) {
            pendingToggles.push(shortcut);
            return true;
        }
        run(Presentation.toggleCommand(), false, shortcut);
        return !!execService;
    }
}
