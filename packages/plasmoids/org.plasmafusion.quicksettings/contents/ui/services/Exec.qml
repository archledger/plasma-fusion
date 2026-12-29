// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support

// Runs short helper commands (kwriteconfig6, kreadconfig6, plasma-apply-lookandfeel). Each call is
// a source of its own, "COMMAND #N" (a shell comment: the executable engine runs it through sh -c):
// the engine runs a source once while it is connected, so an identical command started before the
// previous one had finished was dropped, and a second handler took the place of the first.
// tests/exec_test.py.
Item {
    id: exec

    // The command as given to run(), its exit code and output.
    signal finished(string command, int exitCode, string stdout)

    // source -> {command, handler}
    property var pending: ({})

    // handler(exitCode, stdout), optional, is called once when this run has finished.
    function run(command: string, handler): void {
        // Retired names remain QML keys. Reuse one only after the request has finished
        // and Plasma has removed the source, including its cached result.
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
            // A settings write (FusionConfigWrite.js: its command names plasma-fusion-config-write)
            // says on standard error what the journal should have: no helper installed, the bus not
            // told, kwriteconfig6's own errors. Other commands' standard error stays out of it.
            const err = String(data["stderr"] || "").trim();
            if (err.length > 0 && job && job.command.indexOf("plasma-fusion-config-write") >= 0) {
                console.warn("quicksettings: " + err);
            }
            if (job && job.handler) {
                job.handler(code, out);
            }
            exec.finished(job ? job.command : sourceName, code, out);
        }
    }
}
