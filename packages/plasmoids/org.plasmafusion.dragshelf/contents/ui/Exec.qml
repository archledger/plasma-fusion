// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support

// Serial-tagged command runner for plasma-fusion-dragshelf with a per-command 12 s watchdog.
// Each run gets its own source name ("COMMAND #N") so identical concurrent commands never
// collide inside Plasma's executable engine. All diagnostics use the widget's LoggingCategory.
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

    property int serial: 0
    // sourceName -> { command, handler, deadline, timeoutMs }
    property var pending: ({})
    property bool alive: true

    // Starts COMMAND and invokes optional handler(exitCode, stdout) once. Returns the serial id
    // (or 0 when command is empty).
    function run(command: string, handler, timeoutMs): int {
        if (!alive || !command || command.length === 0) {
            return 0;
        }
        const id = ++serial;
        const name = command + " #" + id;
        const limit = (typeof timeoutMs === "number" && timeoutMs > 0) ? timeoutMs : watchdogTimeoutMs;
        pending[name] = {
            "command": command,
            "handler": typeof handler === "function" ? handler : null,
            "deadline": Date.now() + Math.max(50, limit),
            "timeoutMs": Math.max(50, limit)
        };
        rescheduleWatchdog();
        source.connectSource(name);
        return id;
    }

    function cancelAll(): void {
        watchdogTimer.stop();
        const names = Object.keys(pending);
        pending = ({});
        for (let i = 0; i < names.length; ++i) {
            source.disconnectSource(names[i]);
        }
    }

    function rescheduleWatchdog(): void {
        const names = Object.keys(pending);
        if (names.length === 0) {
            watchdogTimer.stop();
            return;
        }
        const now = Date.now();
        let earliest = pending[names[0]].deadline;
        for (let i = 1; i < names.length; ++i) {
            const d = pending[names[i]].deadline;
            if (d < earliest) {
                earliest = d;
            }
        }
        watchdogTimer.interval = Math.max(10, earliest - now);
        watchdogTimer.restart();
    }

    Component.onDestruction: {
        alive = false;
        cancelAll();
    }

    Timer {
        id: watchdogTimer
        interval: 12000
        repeat: false
        onTriggered: {
            if (!exec.alive) {
                return;
            }
            const now = Date.now();
            const names = Object.keys(exec.pending);
            const expired = [];
            for (let i = 0; i < names.length; ++i) {
                const name = names[i];
                const job = exec.pending[name];
                if (job && job.deadline <= now + 5) {
                    expired.push({ "name": name, "job": job });
                    delete exec.pending[name];
                }
            }
            exec.rescheduleWatchdog();
            const payload = JSON.stringify({ "status": "error", "code": "timeout" });
            for (let i = 0; i < expired.length; ++i) {
                const entry = expired[i];
                source.disconnectSource(entry.name);
                console.warn(log, "dragshelf: helper timed out after " + entry.job.timeoutMs + " ms");
                if (entry.job.handler) {
                    entry.job.handler(-1, payload);
                }
                exec.finished(entry.job.command, -1, payload);
            }
        }
    }

    P5Support.DataSource {
        id: source
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const job = exec.pending[sourceName];
            delete exec.pending[sourceName];
            disconnectSource(sourceName);
            exec.rescheduleWatchdog();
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
