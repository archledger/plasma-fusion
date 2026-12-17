// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import "../../code/tailscale.js" as TailscaleJs

// Optional Tailscale exit-node service for Quick Settings. Runs zero passive polling and emits
// zero errors when the tailscale binary is absent or its daemon is stopped: one silent probe at
// startup (once `exec` is bound) and on-demand single-flight refreshes whenever the VPN drawer
// opens or after an exit-node switch.
Item {
    id: ts

    property var exec: null
    // Bound by Backend to `popupOpen && page === "vpn"`.
    property bool active: false

    property bool installed: false
    property bool running: false
    property bool busy: false
    property string activeExitNodeId: ""
    property string activeExitNodeName: ""
    property var exitNodes: []
    property string errorText: ""
    property bool needsOperator: false
    readonly property bool available: installed && running

    property int generation: 0
    property bool _ready: false
    property bool _initialProbeStarted: false
    property bool _refreshing: false

    // Independent token checked by async callbacks after QML destruction.
    QtObject {
        id: life
        property bool alive: true
    }

    function maybeInitialProbe(): void {
        if (!_ready || _initialProbeStarted || !exec || !life.alive) {
            return;
        }
        _initialProbeStarted = true;
        refresh();
    }

    Component.onCompleted: {
        _ready = true;
        maybeInitialProbe();
    }
    onExecChanged: maybeInitialProbe()
    onActiveChanged: {
        if (active) {
            refresh();
        } else {
            errorText = "";
            needsOperator = false;
        }
    }
    Component.onDestruction: {
        life.alive = false;
        ++generation;
    }

    function refresh(): void {
        if (!life.alive || !exec || busy || _refreshing) {
            return;
        }
        _initialProbeStarted = true;
        _refreshing = true;
        const gen = ++generation;
        const token = life;
        exec.run(TailscaleJs.statusCommand(), (exitCode, stdout) => {
            if (!token.alive || gen !== ts.generation) {
                return;
            }
            ts._refreshing = false;
            if (exitCode !== 0) {
                ts.installed = false;
                ts.running = false;
                ts.activeExitNodeId = "";
                ts.activeExitNodeName = "";
                ts.exitNodes = [];
                return;
            }
            const parsed = TailscaleJs.parseStatus(stdout);
            ts.installed = parsed.available;
            ts.running = parsed.running;
            ts.activeExitNodeId = parsed.running ? parsed.activeExitNodeId : "";
            ts.activeExitNodeName = parsed.running ? parsed.activeExitNodeName : "";
            ts.exitNodes = parsed.running ? parsed.exitNodes : [];
        });
    }

    function selectExitNode(target: string): void {
        if (!life.alive || !exec || busy) {
            return;
        }
        const cmd = TailscaleJs.setExitNodeCommand(target);
        if (cmd.length === 0) {
            return;
        }
        const gen = ++generation;
        const token = life;
        _refreshing = false;
        busy = true;
        errorText = "";
        needsOperator = false;
        exec.run(cmd, (exitCode, stdout) => {
            if (!token.alive || gen !== ts.generation) {
                return;
            }
            ts.busy = false;
            if (exitCode !== 0) {
                if (TailscaleJs.isOperatorPermissionError(stdout)) {
                    ts.needsOperator = true;
                    ts.errorText = i18nc("@info",
                        "Run “sudo tailscale set --operator=$USER” once in a terminal to switch exit nodes without root.");
                } else {
                    const summary = TailscaleJs.summarizeError(stdout);
                    ts.errorText = summary.length > 0
                        ? summary
                        : i18nc("@info:status", "Could not change the Tailscale exit node.");
                }
            }
            ts.refresh();
        });
    }
}
