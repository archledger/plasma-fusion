// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support

// Instance- and serial-tagged command runner for plasma-fusion-dragshelf with per-command
// monotonic watchdogs. Each run gets its own source name ("COMMAND #<instance>-<N>") so
// identical concurrent commands across one or multiple shelf instances never collide inside
// Plasma's shared executable engine. All diagnostics use the widget's LoggingCategory.
Item {
    id: exec

    LoggingCategory {
        id: log
        name: "org.plasmafusion.dragshelf"
        defaultLogLevel: LoggingCategory.Warning
    }

    // Default watchdog timeout per helper invocation (ms); overridable by tests.
    property int watchdogTimeoutMs: 12000

    // The command as given to run(), its exit code (-1 on timeout), and stdout.
    signal finished(string command, int exitCode, string stdout)

    // Unique per-instance tag so multiple Drag Shelf instances never collide on shared DataEngine sources.
    readonly property string instanceTag: Math.floor(Math.random() * 0x100000000).toString(36)
        + Math.floor(Math.random() * 0x10000).toString(36)
    property int serial: 0
    // sourceName -> { command, handler, timer, timeoutMs }
    property var pending: ({})
    property bool alive: true

    // Starts COMMAND and invokes optional handler(exitCode, stdout) once. Returns the serial id
    // (or 0 when command is empty).
    function run(command: string, handler, timeoutMs): int {
        if (!alive || !command || command.length === 0) {
            return 0;
        }
        const id = ++serial;
        const name = command + " #" + instanceTag + "-" + id;
        const limit = Math.max(50, (typeof timeoutMs === "number" && timeoutMs > 0) ? timeoutMs : watchdogTimeoutMs);
        const timer = jobTimerComponent.createObject(exec, {
            "sourceName": name,
            "interval": limit
        });
        pending[name] = {
            "command": command,
            "handler": typeof handler === "function" ? handler : null,
            "timer": timer,
            "timeoutMs": limit
        };
        if (timer) {
            timer.start();
        }
        source.connectSource(name);
        return id;
    }

    function disposeTimer(job): void {
        if (job && job.timer) {
            job.timer.stop();
            job.timer.destroy();
            job.timer = null;
        }
    }

    function expireJob(sourceName: string): void {
        const job = pending[sourceName];
        if (!job) {
            return;
        }
        delete pending[sourceName];
        disposeTimer(job);
        source.disconnectSource(sourceName);
        if (!alive) {
            return;
        }
        const payload = JSON.stringify({ "status": "error", "code": "timeout" });
        console.warn(log, "dragshelf: helper timed out after " + job.timeoutMs + " ms");
        if (job.handler) {
            job.handler(-1, payload);
        }
        finished(job.command, -1, payload);
    }

    function cancelAll(): void {
        const names = Object.keys(pending);
        const jobs = pending;
        pending = ({});
        for (let i = 0; i < names.length; ++i) {
            disposeTimer(jobs[names[i]]);
            source.disconnectSource(names[i]);
        }
    }

    Component.onDestruction: {
        alive = false;
        cancelAll();
    }

    // Per-job relative QTimer (uses Qt's monotonic clock, immune to wall-clock jumps).
    Component {
        id: jobTimerComponent
        Timer {
            property string sourceName: ""
            repeat: false
            onTriggered: exec.expireJob(sourceName)
        }
    }

    P5Support.DataSource {
        id: source
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const job = exec.pending[sourceName];
            delete exec.pending[sourceName];
            exec.disposeTimer(job);
            disconnectSource(sourceName);
            if (!exec.alive || !job) {
                console.debug(log, "dragshelf: discarding late reply for inactive command");
                return;
            }
            const code = Number(data["exit code"]);
            const out = String(data["stdout"] || "");
            const err = String(data["stderr"] || "").trim();
            if (err.length > 0 && code !== 0) {
                console.warn(log, "dragshelf: helper stderr: " + err);
            }
            if (job.handler) {
                job.handler(code, out);
            }
            exec.finished(job.command, code, out);
        }
    }
}
