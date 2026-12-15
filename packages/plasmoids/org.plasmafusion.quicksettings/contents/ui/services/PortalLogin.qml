// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import "../../code/portal.js" as Portal

// User-initiated captive-portal sign-in launcher. Runs zero probes passively; only runs the
// external resolver helper (plasma-fusion-portal-login resolve) when the user activates Sign in.
// Single-flight and generation-fenced so stale results after disconnect, network switch, page
// close or PORTAL -> FULL transition are silently discarded without opening a browser.
Item {
    id: login

    property bool captivePortal: false
    property bool listVisible: false
    property string connectionContext: ""
    property var execService: null
    property var networkService: null
    property string helperCommandOverride: ""
    property int watchdogTimeoutMs: 12000
    property var urlOpener: url => Qt.openUrlExternally(url)
    property var recheckHandler: null

    property bool busy: false
    property bool rechecking: false
    property bool launched: false
    property string errorMessage: ""

    property int attemptGeneration: 0
    property int recheckGeneration: 0
    // Independent token checked by async callbacks after QML destruction.
    readonly property var life: QtObject { property bool alive: true }

    // Non-repeating safety watchdog started only by an explicit Sign in click so Quick Settings
    // cannot remain stuck in Checking if the helper process stalls or exits without a signal.
    Timer {
        id: attemptWatchdog
        interval: Math.max(50, login.watchdogTimeoutMs)
        repeat: false
        onTriggered: {
            if (!login.life.alive || !login.busy) {
                return;
            }
            ++login.attemptGeneration;
            login.busy = false;
            login.errorMessage = login.messageForError("timeout");
        }
    }

    function cancelPending(resetState: bool): void {
        attemptWatchdog.stop();
        ++attemptGeneration;
        ++recheckGeneration;
        busy = false;
        rechecking = false;
        if (resetState) {
            launched = false;
            errorMessage = "";
        }
    }

    onCaptivePortalChanged: {
        if (!captivePortal) {
            cancelPending(true);
        }
    }
    onListVisibleChanged: {
        if (!listVisible) {
            cancelPending(true);
        }
    }
    onConnectionContextChanged: cancelPending(true)
    Component.onDestruction: {
        attemptWatchdog.stop();
        life.alive = false;
        ++attemptGeneration;
        ++recheckGeneration;
    }

    function messageForError(code: string): string {
        switch (code) {
        case "timeout":
            return i18nc("@info:status", "Timed out looking for the sign-in page. Check your connection or try again.");
        case "network":
            return i18nc("@info:status", "Could not reach the network sign-in page. Try again or choose another network.");
        case "missing_helper":
            return i18nc("@info:status", "The network sign-in helper is not installed.");
        case "unsafe_url":
            return i18nc("@info:status", "The network returned an unusable sign-in address. Choose another network.");
        default:
            return i18nc("@info:status", "Could not find a sign-in page for this network. Try again or choose another network.");
        }
    }

    function openPortal(): bool {
        if (!life.alive || !listVisible || !captivePortal || busy || rechecking || !execService) {
            return false;
        }
        const gen = ++attemptGeneration;
        const token = life;
        busy = true;
        launched = false;
        errorMessage = "";
        attemptWatchdog.restart();
        const cmd = helperCommandOverride.length > 0 ? helperCommandOverride : Portal.helperCommand();
        execService.run(cmd, (exitCode, stdout) => {
            if (!token.alive || gen !== attemptGeneration || !captivePortal || !listVisible) {
                return;
            }
            attemptWatchdog.stop();
            busy = false;
            const parsed = Portal.parseHelperResult(exitCode, stdout, false);
            if (parsed.action === "open") {
                const ok = typeof urlOpener === "function"
                    ? urlOpener(parsed.url)
                    : Qt.openUrlExternally(parsed.url);
                if (ok === false) {
                    errorMessage = i18nc("@info:status", "Could not open your browser for network sign-in.");
                } else {
                    launched = true;
                    errorMessage = "";
                }
                return;
            }
            if (parsed.action === "online") {
                launched = false;
                if (!recheck()) {
                    errorMessage = i18nc("@info:status",
                        "This network appears to be online already. Try Recheck or open a webpage.");
                }
                return;
            }
            errorMessage = messageForError(parsed.code);
        });
        return true;
    }

    function recheck(): bool {
        const hasHandler = typeof recheckHandler === "function";
        const hasService = networkService !== null && networkService !== undefined
            && typeof networkService.recheckPortal === "function";
        if (!life.alive || !listVisible || !captivePortal || busy || rechecking
                || (!hasHandler && !hasService)) {
            return false;
        }
        const rgen = ++recheckGeneration;
        const token = life;
        rechecking = true;
        errorMessage = "";
        const finish = ok => {
            if (token.alive && rgen === recheckGeneration) {
                rechecking = false;
                if (ok === false && captivePortal && listVisible) {
                    errorMessage = i18nc("@info:status",
                        "Could not recheck network connectivity. Try again.");
                }
            }
        };
        const started = hasHandler ? recheckHandler(finish) : networkService.recheckPortal(finish);
        if (!started) {
            rechecking = false;
            errorMessage = i18nc("@info:status",
                "Could not recheck network connectivity. Try again.");
            return false;
        }
        return true;
    }
}
