// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/presentation.js (not installed).
// Run: node packages/plasmoids/org.plasmafusion.quicksettings/tests/presentation.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "presentation.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    HELPER,
    HELPER_DIRS,
    DEFAULT_EXCLUDED_APPS,
    MAX_EXCLUDED_APPS_LENGTH,
    defaultState,
    validateExcludedApps,
    buildHelperArgs,
    helperCommand,
    statusCommand,
    enterCommand,
    exitCommand,
    toggleCommand,
    updateAppsCommand,
    parseHelperResult,
    statusKind,
} = globalThis;

// 1. Exported constants & 5-path HELPER_DIRS lookup.
assert.strictEqual(HELPER, "plasma-fusion-presentation");
assert.deepStrictEqual(HELPER_DIRS, [
    "$HOME/.local/libexec/plasma-fusion",
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion",
]);
assert.ok(DEFAULT_EXCLUDED_APPS.includes("keepassxc"));
assert.ok(DEFAULT_EXCLUDED_APPS.includes("org.gnome.seahorse.Application"));
assert.strictEqual(MAX_EXCLUDED_APPS_LENGTH, 512);

// 2. validateExcludedApps: valid inputs and strict CWE-78 rejection.
{
    const ok = validateExcludedApps(" KeePassXC, org.gnome.seahorse.Application , signal-desktop, keepassxc , ");
    assert.strictEqual(ok.valid, true);
    assert.strictEqual(ok.tooLong, false);
    assert.deepStrictEqual(ok.invalidTokens, []);
    assert.strictEqual(ok.cleaned, "KeePassXC,org.gnome.seahorse.Application,signal-desktop");
}
{
    const empty = validateExcludedApps("  , , ");
    assert.strictEqual(empty.valid, true);
    assert.strictEqual(empty.cleaned, "");
}
for (const malicious of [
    "keepassxc;id",
    "$(whoami)",
    "`touch /tmp/pwn`",
    "keepassxc' ; rm -rf / #",
    "keepassxc\" && echo x",
    "keepassxc\nsignal",
    "keepassxc|cat",
    "keepassxc & bg",
    "../secret",
    "app/with/slash",
    "two words",
    "a".repeat(MAX_EXCLUDED_APPS_LENGTH + 1),
]) {
    const res = validateExcludedApps(malicious);
    assert.strictEqual(res.valid, false, "must reject unsafe input: " + JSON.stringify(malicious));
    assert.strictEqual(
        enterCommand({ excludedApps: malicious }),
        "",
        "enterCommand must fail closed on unsafe input: " + JSON.stringify(malicious),
    );
}

// 3. buildHelperArgs & helperCommand structure.
assert.deepStrictEqual(buildHelperArgs("status"), ["status"]);
assert.strictEqual(buildHelperArgs("exec-shell"), null, "unknown action rejected");
assert.strictEqual(helperCommand("rm -rf"), "", "unknown action returns empty command");

{
    const args = buildHelperArgs("enter", {
        dnd: false,
        hideIcons: false,
        excludeApps: true,
        cursorFx: false,
        virtualDesktop: true,
        virtualScreen: true,
        excludedApps: "keepassxc,1password",
        dryRun: true,
    });
    assert.deepStrictEqual(args, [
        "enter",
        "--no-dnd",
        "--no-hide-icons",
        "--no-cursor-fx",
        "--virtual-desktop",
        "--virtual-screen",
        "--excluded-apps",
        "keepassxc,1password",
        "--dry-run",
    ]);
}

{
    const cmd = statusCommand();
    for (const dir of HELPER_DIRS) {
        assert.ok(cmd.includes(dir), "command must search " + dir);
    }
    assert.ok(cmd.includes('exec "$d/' + HELPER + '" "$@"'), "forwards positional args cleanly via $@");
    assert.ok(cmd.endsWith(" " + HELPER + " 'status'"), "status passed as single-quoted positional arg");
}

{
    const cmd = enterCommand({
        dnd: true,
        hideIcons: true,
        excludeApps: true,
        cursorFx: true,
        virtualDesktop: true,
        excludedApps: "keepassxc,org.gnome.seahorse.Application",
    });
    const scriptEnd = cmd.indexOf("' " + HELPER + " ");
    assert.ok(scriptEnd > 0, "shell script body must terminate before argv0 + positional args");
    const scriptBody = cmd.slice(0, scriptEnd);
    assert.ok(!scriptBody.includes("keepassxc"), "user value must NEVER be interpolated inside sh -c body");
    assert.ok(cmd.includes("'--virtual-desktop'"));
    assert.ok(cmd.includes("'--excluded-apps' 'keepassxc,org.gnome.seahorse.Application'"));
}

assert.ok(exitCommand().endsWith(" " + HELPER + " 'exit'"));
assert.ok(exitCommand({ dryRun: true }).endsWith(" " + HELPER + " 'exit' '--dry-run'"));
assert.ok(toggleCommand({ virtualDesktop: true }).includes("'toggle' '--virtual-desktop'"));

// 4. parseHelperResult: normal state, reduced motion, missing helper, errors, malformed JSON.
{
    const raw = JSON.stringify({
        active: true,
        reducedMotion: true,
        cursorFxSkippedReducedMotion: true,
        virtualScreenSupported: true,
        excludedApps: "keepassxc,signal",
        options: {
            dnd: true,
            hideIcons: true,
            excludeApps: true,
            cursorFx: true,
            virtualDesktop: true,
            virtualScreen: false,
        },
        virtualDesktopId: "uuid-pres-1",
        virtualScreen: { requested: false, supported: true, active: false, status: "idle" },
        warnings: ["<b>plain</b>"],
    });
    const parsed = parseHelperResult(0, raw);
    assert.strictEqual(parsed.ok, true);
    assert.strictEqual(parsed.missingHelper, false);
    assert.strictEqual(parsed.error, "");
    assert.strictEqual(parsed.state.active, true);
    assert.strictEqual(parsed.state.reducedMotion, true);
    assert.strictEqual(parsed.state.cursorFxSkippedReducedMotion, true);
    assert.strictEqual(parsed.state.virtualScreenSupported, true);
    assert.strictEqual(parsed.state.excludedApps, "keepassxc,signal");
    assert.strictEqual(parsed.state.options.virtualDesktop, true);
    assert.strictEqual(parsed.state.virtualDesktopId, "uuid-pres-1");
    assert.deepStrictEqual(parsed.state.warnings, ["<b>plain</b>"]);
}

{
    const missing = parseHelperResult(0, JSON.stringify({ active: false, error: "missing_helper" }));
    assert.strictEqual(missing.ok, false);
    assert.strictEqual(missing.missingHelper, true);
    assert.strictEqual(missing.error, "missing_helper");
}

{
    const err = parseHelperResult(2, JSON.stringify({ active: false, error: "invalid_excluded_apps", message: "bad token" }));
    assert.strictEqual(err.ok, false);
    assert.strictEqual(err.missingHelper, false);
    assert.strictEqual(err.error, "invalid_excluded_apps");
    assert.strictEqual(err.message, "bad token");
}

{
    const corrupt = parseHelperResult(0, "not-json{");
    assert.strictEqual(corrupt.ok, false);
    assert.strictEqual(corrupt.error, "invalid_output");
}

{
    const def = defaultState();
    assert.strictEqual(def.active, false);
    assert.strictEqual(def.options.dnd, true);
    assert.strictEqual(def.options.hideIcons, true);
    assert.strictEqual(def.options.excludeApps, true);
    assert.strictEqual(def.options.cursorFx, true);
    assert.strictEqual(def.options.virtualDesktop, false);
    assert.strictEqual(def.options.virtualScreen, false);
}

// 5. updateAppsCommand builds safe update-apps args including explicit empty list.
{
    assert.deepStrictEqual(
        buildHelperArgs("update-apps", { excludedApps: "keepassxc, signal" }),
        ["update-apps", "--excluded-apps", "keepassxc,signal"]
    );
    assert.deepStrictEqual(
        buildHelperArgs("update-apps", { excludedApps: "" }),
        ["update-apps", "--excluded-apps", ""]
    );
    assert.strictEqual(buildHelperArgs("update-apps", { excludedApps: "bad;cmd" }), null);
    const cmd = updateAppsCommand("keepassxc,signal");
    assert.ok(cmd.includes("'update-apps' '--excluded-apps' 'keepassxc,signal'"));
    assert.strictEqual(updateAppsCommand("bad;cmd"), "");
    const emptyParsed = parseHelperResult(0, JSON.stringify({ active: true, excludedApps: "" }));
    assert.strictEqual(emptyParsed.ok, true);
    assert.strictEqual(emptyParsed.state.excludedApps, "", "explicit empty excludedApps preserved");
}

const active = { active: true, options: { excludeApps: true }, excludedApps: "editor",
                 kwinScriptLoaded: true, kwinScriptActive: true, warnings: [] };
const parse = (extra, code = 0) => parseHelperResult(code, JSON.stringify({ ...active, ...extra }));
const SESSION = "0123456789abcdef";
const partial = parse({ partial: true, failedEnterSteps: ["hideIcons"], canRetry: true, session: SESSION,
                        warnings: ["Icons visible", "Apps visible", "Icons visible"],
                        virtualScreen: { requested: true, message: "Select an output" } });
assert.strictEqual(partial.state.canRetry, true);
assert.strictEqual(partial.state.session, SESSION);
assert.deepStrictEqual(partial.state.warnings, ["Icons visible", "Apps visible"]);
assert.strictEqual(statusKind(partial), "partial");
assert.strictEqual(statusKind(parse({})), "active");
assert.strictEqual(statusKind(parse({ active: false })), "off");
assert.strictEqual(statusKind(parse({ cursorFxSkippedReducedMotion: true })), "active");
assert.strictEqual(statusKind(parse({ virtualScreen: { requested: true, supported: true,
    status: "portal_consent_required", message: "Select an output" } })), "active");
assert.strictEqual(statusKind(parse({ virtualScreen: { requested: true, status: "unsupported" } })), "partial");
for (const extra of [{ kwinScriptLoaded: false }, { kwinScriptActive: false }, { kwinScriptLoaded: "true" },
                     { warnings: ["Unconfirmed"] }, { excludedApps: "" }]) {
    assert.strictEqual(statusKind(parse(extra)), "unverified");
}
assert.strictEqual(statusKind(parse({ options: { excludeApps: false }, kwinScriptLoaded: false })), "active");
assert.strictEqual(statusKind(parseHelperResult(0, "{}")), "unverified");
assert.strictEqual(statusKind(parseHelperResult(0, '{"active":"false"}')), "unverified");
assert.strictEqual(statusKind(parse({ warnings: "not an array" })), "unverified");
assert.strictEqual(statusKind(parse({ partial: "false" })), "unverified");
for (const bad of [{ warnings: [1] }, { failedSteps: [{}] }, { failedEnterSteps: [null] },
                   { excludedApps: ", ," }, { excludedApps: "../invalid" }, { excludedAppsKnown: false }]) {
    assert.strictEqual(statusKind(parse(bad)), "unverified", JSON.stringify(bad));
}
assert.strictEqual(statusKind(parseHelperResult(1, "")), "unverified");
assert.strictEqual(statusKind(parse({ error: "missing_helper", active: false })), "unverified");
assert.strictEqual(parse({ partial: true, failedEnterSteps: ["hideIcons"] }).state.canRetry, false);
const restoring = { failedSteps: ["dnd_restore"], canRetryRestore: true, session: SESSION };
for (const outcome of [parse({ ...restoring, error: "restore_failed" }, 1), parse(restoring)]) {
    assert.strictEqual(statusKind(outcome), "restore");
    assert.strictEqual(outcome.state.active, true);
    assert.strictEqual(outcome.state.canRetryRestore, true);
    assert.strictEqual(outcome.state.canRetry, false);
}
// A retry names the session it was offered for. Without a valid identifier the page keeps the
// status but offers only manual recovery.
for (const session of [undefined, null, "", "0123456789ABCDEF", "0123456789abcde", "0123456789abcdef0", 12345]) {
    const label = JSON.stringify(session);
    const unbound = parse({ partial: true, failedEnterSteps: ["hideIcons"], canRetry: true, session });
    assert.strictEqual(unbound.state.session, "", label);
    assert.strictEqual(unbound.state.canRetry, false, label);
    assert.strictEqual(statusKind(unbound), "partial", label);
    const unboundRestore = parse({ ...restoring, session });
    assert.strictEqual(unboundRestore.state.canRetryRestore, false, label);
    assert.strictEqual(statusKind(unboundRestore), "restore", label);
}
assert.deepStrictEqual(buildHelperArgs("retry"), ["retry"]);
assert.deepStrictEqual(buildHelperArgs("retry", { restore: true, excludedApps: "uncommitted" }), ["retry", "--restore"]);
assert.deepStrictEqual(buildHelperArgs("retry", { session: SESSION }), ["retry", "--session", SESSION]);
assert.deepStrictEqual(buildHelperArgs("retry", { restore: true, session: SESSION }),
                       ["retry", "--restore", "--session", SESSION]);
for (const session of ["", "0123456789ABCDEF", "x' ; rm -rf ~ #", 12345, {}]) {
    assert.strictEqual(buildHelperArgs("retry", { session }), null, JSON.stringify(session));
    assert.strictEqual(helperCommand("retry", { session }), "", JSON.stringify(session));
}
console.log("presentation.test.js: ok");
