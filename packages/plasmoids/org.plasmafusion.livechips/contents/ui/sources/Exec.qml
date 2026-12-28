// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support

// Plasma clears the result of a removed source, but its name remains a QML property. Reuse
// names so the camera's four-second check does not keep growing every consumer's property map.
Item {
    id: exec

    // The command as given to run(), its exit code and output.
    signal finished(string command, int exitCode, string stdout)

    // source -> {command, handler}
    property var pending: ({})

    // handler(exitCode, stdout), optional, is called once when this run has finished.
    function run(command: string, handler): void {
        // Identical calls can overlap before Plasma lists the source. After disconnect, the
        // engine can still return its cached result until it removes the source.
        const prefix = command + " #";
        let slot = 1;
        while (pending[prefix + slot] || source.sources.indexOf(prefix + slot) >= 0) {
            ++slot;
        }
        const name = prefix + slot;
        pending[name] = { "command": command, "handler": handler || null };
        source.connectSource(name);
    }

    P5Support.DataSource {
        id: source
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const job = exec.pending[sourceName];
            delete exec.pending[sourceName];
            disconnectSource(sourceName);
            const code = Number(data["exit code"]);
            const out = String(data["stdout"] || "");
            if (job && job.handler) {
                job.handler(code, out);
            }
            exec.finished(job ? job.command : sourceName, code, out);
        }
    }
}
