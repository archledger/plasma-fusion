// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
// must be reported, no other line.
import QtQuick

import "FusionConfigWrite.js" as ConfigWrite

Item {
    function run(command) {
    }
    function tabletMode(value) {
        run("kwriteconfig6 --notify --file kwinrc --group Input --key TabletMode " + value); // expect: notify-writer
    }
    function popups(entry, on) {
        // The option on the command's last line: the line it is on is reported.
        run("kwriteconfig6 --file plasmanotifyrc --group Applications --group " + entry
            + " --key ShowPopups" + (on ? " --delete" : " --type bool false")
            + " --notify"); // expect: notify-writer
    }
    function asList() {
        return ["kwriteconfig6", "--file", "kwinrc", "--key", "K", "--notify", "v"]; // expect: notify-writer
    }
    function fine() {
        // kwriteconfig6 --notify in a comment is not a write.
        /* Nor kwriteconfig6 --notify here,
           over two lines --notify */
        run(ConfigWrite.command(["--file", "kwinrc", "--group", "Input", "--key", "TabletMode", "on"]));
        run("kwriteconfig6 --file kwinrc --group G --key K v");
        run("notify-send --app-name x hello --notify-only-not-an-option");
    }
    // A // inside a string starts no comment, also after an escaped quote.
    property string url: "file:///x // --notify" // expect: notify-writer
    property string escaped: "a\" // " + "--notify" // expect: notify-writer
    // The fallback's form in a QML function that runs the helper: still reported. Only the lookup
    // functions may carry it (config_write() in a script, command() in JavaScript: Command.js).
    function fallback(args) {
        return "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\"; do "
            + "if [ -x \"$d/plasma-fusion-config-write\" ]; then exec \"$d/plasma-fusion-config-write\" \"$@\"; fi; done; "
            + "exec kwriteconfig6 --notify \"$@\"' x " + args; // expect: notify-writer
    }
    function notTheFallback() {
        run("kwriteconfig6 --notify \"$@\" --file kwinrc"); // expect: notify-writer
        run("kwriteconfig6 --notify \"$1\""); // expect: notify-writer
        run("kwriteconfig6 --notify --file kwinrc \"$@\""); // expect: notify-writer
        run("kwriteconfig6 --notify \"$@\" >/dev/null"); // expect: notify-writer
    }
}
