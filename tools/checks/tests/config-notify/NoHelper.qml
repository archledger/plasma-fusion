// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the fallback's exact form is allowed
// only in a file that runs the helper; this one does not (a name in a comment does not count), so
// the lines with an expect comment must be reported.
import QtQuick

Item {
    // plasma-fusion-config-write
    function writer(args) {
        return "sh -c 'exec kwriteconfig6 --notify \"$@\"' x " + args; // expect: notify-writer
    }
}
