// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of FusionConfigWrite.js (the shared library, not installed by itself): the command that
// runs plasma-fusion-config-write, run with sh -c as Plasma's executable engine runs a command
// with shell syntax (KProcess::setShellCommand; also with dash, Debian's /bin/sh, when it is
// installed), against a stand-in helper that records its
// arguments: every argument arrives as it was given (quotes, "$", backquotes, a newline, a
// leading dash, text outside ASCII, an empty value), also with the " #N" comment quick settings
// and the pen menu add to a command (services/Exec.qml); the user's copy is found before the
// system's; a helper that fails gives its exit status and nothing writes after it; with no
// helper installed, a stand-in kwriteconfig6 gets --notify and the same arguments, and its exit
// status is the command's (the setting is never left unwritten).
// Run: node packages/common/tests/configwrite.test.js
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { execFileSync, spawnSync } = require("child_process");
const { pathToFileURL } = require("url");
const file = path.join(__dirname, "..", "FusionConfigWrite.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const { quote, command } = globalThis;
assert.strictEqual(typeof command, "function", "FusionConfigWrite.js does not define command");

// quote: one shell word.
assert.strictEqual(quote("a b"), "'a b'");
assert.strictEqual(quote("it's"), "'it'\\''s'");
assert.strictEqual(quote(""), "''");
assert.strictEqual(quote(20), "'20'");

// Each shell: the command as given to it, against stand-ins in a throw-away HOME.
function check(shell) {
    const work = fs.mkdtempSync(path.join(os.tmpdir(), "pf-configwrite-"));
    try {
        const home = path.join(work, "home");
        const userDir = path.join(home, ".local", "libexec", "plasma-fusion");
        fs.mkdirSync(userDir, { recursive: true });
        const out = path.join(work, "args");
        // The stand-ins: their arguments, NUL-separated, and which one ran (exit status
        // $PF_TEST_STATUS, 0 by default). A kwriteconfig6 of the test's own comes first in PATH.
        const standIn = (name) => "#!/bin/sh\nprintf '%s\\0' " + name + " \"$@\" >\"$PF_TEST_OUT\"\nexit \"${PF_TEST_STATUS:-0}\"\n";
        const bin = path.join(work, "bin");
        fs.mkdirSync(bin);
        fs.writeFileSync(path.join(bin, "kwriteconfig6"), standIn("kwriteconfig6"), { mode: 0o755 });
        const run = (cmd, env) => spawnSync(shell, ["-c", cmd], { env: Object.assign({ PATH: bin + ":" + process.env.PATH, PF_TEST_OUT: out }, env) });
        const recorded = () => fs.readFileSync(out, "utf8").split("\0").slice(0, -1);
        const nasty = [
            "--file", "kcminputrc", "--group", "ButtonRebinds", "--group", "TabletTool",
            "--group", "Wacom HID 534D Pen", "--key", "331",
            "Key,it's \"$HOME\" `id` $(id) a;b|c&d\\e\nline 2 * ? [x] ~user #no -x Grüße",
        ];

        // No helper anywhere: kwriteconfig6 --notify with the same arguments writes the setting
        // (checked where the system has no helper of its own either).
        const systemHas = ["/usr/local/libexec", "/usr/libexec", "/usr/lib", "/run/current-system/sw/libexec"]
            .some((d) => fs.existsSync(path.join(d, "plasma-fusion", "plasma-fusion-config-write")));
        if (!systemHas) {
            for (const suffix of ["", " #12"]) {
                const r = run(command(nasty) + suffix, { HOME: home });
                assert.strictEqual(r.status, 0, "no helper: exit " + r.status + ": " + r.stderr);
                // config-notify-lint: reference begin (the fallback's writer, as command() runs it)
                assert.deepStrictEqual(recorded(), ["kwriteconfig6", "--notify"].concat(nasty),
                                       "no helper: kwriteconfig6 did not get --notify and the same arguments");
                // config-notify-lint: reference end
                assert.match(String(r.stderr), /plasma-fusion-config-write is not installed: written with kwriteconfig6/);
            }
            const failed = run(command(["--key", "K", "v"]), { HOME: home, PF_TEST_STATUS: "2" });
            assert.strictEqual(failed.status, 2, "no helper: kwriteconfig6's exit status is the command's");
        } else {
            console.log("configwrite.test.js: a system copy of the helper is installed; the no-helper case is not run");
        }

        fs.writeFileSync(path.join(userDir, "plasma-fusion-config-write"), standIn("user"), { mode: 0o755 });
        // A helper that is there but fails: its exit status, and kwriteconfig6 does not write after
        // it (both stand-ins write the same record).
        const failing = run(command(nasty), { HOME: home, PF_TEST_STATUS: "2" });
        assert.strictEqual(failing.status, 2, "a failing helper: exit status " + failing.status);
        assert.deepStrictEqual(recorded(), ["user"].concat(nasty), "a failing helper was followed by another write");
        for (const suffix of ["", " #12"]) {
            const r = run(command(nasty) + suffix, { HOME: home });
            assert.strictEqual(r.status, 0, "exit " + r.status + ": " + r.stderr);
            assert.deepStrictEqual(recorded(), ["user"].concat(nasty), "arguments changed" + (suffix ? " with" + suffix : ""));
        }
        for (const args of [["--key", "K", ""], ["--key", "K", "--delete"], ["--key", "-leading", "--", "-1"], ["--key", "K", "v'"]]) {
            assert.strictEqual(run(command(args), { HOME: home }).status, 0);
            assert.deepStrictEqual(recorded(), ["user"].concat(args));
        }
        // Followed by more, as the dock's "... && gdbus call ...": one shell command.
        assert.strictEqual(run(command(["--key", "K", "v"]) + " && echo after", { HOME: home }).stdout.toString(), "after\n");
        // A HOME with a space and a quote in it.
        const odd = path.join(work, "o'dd home");
        fs.mkdirSync(path.join(odd, ".local", "libexec", "plasma-fusion"), { recursive: true });
        fs.writeFileSync(path.join(odd, ".local", "libexec", "plasma-fusion", "plasma-fusion-config-write"), standIn("odd"), { mode: 0o755 });
        assert.strictEqual(run(command(["--key", "K", "v"]), { HOME: odd }).status, 0);
        assert.deepStrictEqual(recorded(), ["odd", "--key", "K", "v"]);
        // The real sh splits it the same way execFileSync's argument list would.
        assert.strictEqual(execFileSync(shell, ["-c", "printf %s " + quote("a'b $c")]).toString(), "a'b $c");
    } finally {
        fs.rmSync(work, { recursive: true, force: true });
    }
}

const shells = ["sh"].concat(spawnSync("dash", ["-c", "true"]).status === 0 ? ["dash"] : []);
shells.forEach(check);
console.log("configwrite.test.js: ok (" + shells.join(", ") + ")");
