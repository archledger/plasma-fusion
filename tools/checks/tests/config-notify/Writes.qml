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
    // A // inside a string starts no comment.
    property string url: "file:///x // --notify" // expect: notify-writer
}
