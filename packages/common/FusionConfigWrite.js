/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Shell commands that change a setting the running session follows (KWin, plasmashell, the
    navigation effect): plasma-fusion-config-write, which writes like `kwriteconfig6 --notify` and
    makes sure the change notification reaches the bus (docs/parts/config-write.md; with
    kwriteconfig6 --notify a busy CPU lost it, issue 291). A shared library
    (tools/build-lib/shared-qml.sh copies it into the packages that import it). Tested by
    packages/common/tests/configwrite.test.js (node).
*/

.pragma library

const HELPER = "plasma-fusion-config-write";

// One shell word: the text in single quotes, each ' as '\''.
function quote(text) {
    return "'" + String(text).replace(/'/g, "'\\''") + "'";
}

// The command that runs the helper with ARGS, kwriteconfig6's options without --notify (for
// example ["--file", "kwinrc", "--group", "Input", "--key", "TabletMode", "on"]). The helper is
// taken from the places the setup puts its helpers, in its order (tools/device/fusion-config.sh,
// HELPER_DIRS), as quick settings runs the copy-text helper; every argument is one quoted word, so
// a device's or an app's name reaches it as it is. Where no helper is installed (a partial build,
// this widget installed per user over an older package), kwriteconfig6 --notify gets the same
// arguments: the setting is still written, only its notification can be lost, as before the
// helper. The exit status is the writer's. The command names the helper: quick settings' and the
// pen menu's services/Exec.qml and the dock pass its standard error to the journal (console.warn).
function command(args) {
    return "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" \"$@\"; fi; done; "
        + "echo \"" + HELPER + " is not installed: written with kwriteconfig6\" >&2; "
        + "exec kwriteconfig6 --notify \"$@\"' " + HELPER + " "
        + args.map(quote).join(" ");
}
