/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Fixture of config-notify-lint.py (tools/checks/tests/run.sh): the lines with an expect comment
    must be reported, no other line. The fallback is allowed once, inside command(), which runs the
    helper through a constant set to its name, as FusionConfigWrite.js does; not in another
    function of the same file.
*/

.pragma library

const HELPER = "plasma-fusion-config-write";

function command(args) {
    return "sh -c 'for d in a b; do if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" \"$@\"; fi; done; "
        + "exec kwriteconfig6 --notify \"$@\"' " + HELPER + " " + args;
}

function other(args) {
    return "sh -c 'exec kwriteconfig6 --notify \"$@\"' " + HELPER + " " + args; // expect: notify-writer
}
