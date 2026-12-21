// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/shelf.js (not installed). Run: node tests/shelf.test.js
"use strict";
const fs = require("fs");
const os = require("os");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { execFileSync } = require("child_process");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "shelf.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });

const {
    HELPER,
    HELPER_DIRS,
    DEFAULT_MAX_ITEMS,
    MAX_BATCH_ITEMS,
    shellQuote,
    helperCommand,
    inspectCommand,
    listActionsCommand,
    runActionCommand,
    zipCommand,
    sendTargetsCommand,
    sendKdeConnectCommand,
    sendLocalSendCommand,
    parseInspectResult,
    parseActionsResult,
    parseZipResult,
    parseSendTargetsResult,
    parseSimpleResult,
    parseSendKdeConnectResult,
    formatUriList,
    extractDropUris,
    hasFileUrl,
    extractPaths,
    formatPathsForClipboard,
    formatSize,
    isImageMime,
    clampMaxItems,
    normalizePocketEdge,
    trimItems,
    mergeItems,
    removeItem,
    removeItems,
    clearItems,
    pathsOf,
    urlsOf,
    groupActions,
    pocketPosition,
    createDragState,
    onDragEnter,
    onDragLeave,
    onDrop,
    requestHide,
    cancelDeferredHide,
    onSettleTimer,
} = globalThis;

let checks = 0;
function check(fn) {
    fn();
    checks += 1;
}

// ---- Helper command construction & CWE-78 shell-injection resistance ----
check(() => {
    assert.strictEqual(HELPER, "plasma-fusion-dragshelf");
    assert.deepStrictEqual(HELPER_DIRS, [
        "$HOME/.local/libexec/plasma-fusion",
        "/usr/local/libexec/plasma-fusion",
        "/usr/libexec/plasma-fusion",
        "/usr/lib/plasma-fusion",
        "/run/current-system/sw/libexec/plasma-fusion",
    ]);
});

check(() => {
    const cmd = sendTargetsCommand();
    assert.ok(cmd.startsWith("sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" "));
    assert.ok(cmd.includes("/usr/local/libexec/plasma-fusion"));
    assert.ok(cmd.includes("/usr/libexec/plasma-fusion"));
    assert.ok(cmd.includes("/usr/lib/plasma-fusion"));
    assert.ok(cmd.includes("/run/current-system/sw/libexec/plasma-fusion"));
    assert.ok(cmd.includes('exec "$d/plasma-fusion-dragshelf" "$@"'));
    assert.ok(cmd.endsWith(" plasma-fusion-dragshelf 'send-targets'"));
});

check(() => {
    assert.strictEqual(shellQuote("plain"), "'plain'");
    assert.strictEqual(shellQuote("it's $(id) `uname`"), "'it'\\''s $(id) `uname`'");
});

// Malicious filenames must NEVER enter the sh -c code body and must reach argv verbatim.
check(() => {
    const evilPaths = [
        "/tmp/$(touch /tmp/pf-should-not-exist)",
        "/tmp/file with 'quotes' and \"double\" and `id`; echo pwn #comment",
        "-rf",
        "--help",
        "/tmp/line1\nline2",
    ];
    const cmd = inspectCommand(evilPaths);
    const bodyEnd = cmd.indexOf("' " + HELPER + " ");
    assert.ok(bodyEnd > 0, "command has constant sh -c body before helper argv0");
    const body = cmd.slice(0, bodyEnd);
    assert.ok(!body.includes("touch"), "dynamic argument never interpolated into sh -c body");
    assert.ok(!body.includes("-rf"), "leading-dash filename never interpolated into sh -c body");

    // Execute via real /bin/sh with a fake helper in a temporary HOME and serial comment suffix.
    const tmpHome = fs.mkdtempSync(path.join(os.tmpdir(), "pf-shelf-sh-"));
    try {
        // 1. Missing helper emits structured missing_helper JSON cleanly, isolated from any
        //    system-installed helper under /usr/libexec/plasma-fusion etc.
        const isolatedCmd = cmd
            .replace("/usr/local/libexec/plasma-fusion", '"' + path.join(tmpHome, "absent-local") + '"')
            .replace("/usr/libexec/plasma-fusion", '"' + path.join(tmpHome, "absent-libexec") + '"')
            .replace("/usr/lib/plasma-fusion", '"' + path.join(tmpHome, "absent-lib") + '"')
            .replace("/run/current-system/sw/libexec/plasma-fusion", '"' + path.join(tmpHome, "absent-nix") + '"');
        const missingOut = execFileSync("/bin/sh", ["-c", isolatedCmd + " #1"], {
            env: { HOME: tmpHome, PATH: "/usr/bin:/bin" },
            encoding: "utf8",
        });
        assert.deepStrictEqual(JSON.parse(missingOut.trim()), { status: "error", code: "missing_helper" });

        // 2. Installed helper receives every evil argument verbatim via "$@".
        const helperDir = path.join(tmpHome, ".local", "libexec", "plasma-fusion");
        fs.mkdirSync(helperDir, { recursive: true });
        const helperPath = path.join(helperDir, HELPER);
        fs.writeFileSync(
            helperPath,
            "#!" + process.execPath + "\nconsole.log(JSON.stringify(process.argv.slice(2)));\n",
            { mode: 0o755 }
        );
        const rawOut = execFileSync("/bin/sh", ["-c", cmd + " #2"], {
            env: { HOME: tmpHome, PATH: "/usr/bin:/bin" },
            encoding: "utf8",
        });
        assert.deepStrictEqual(JSON.parse(rawOut.trim()), ["inspect", "--", ...evilPaths]);
        assert.ok(!fs.existsSync("/tmp/pf-should-not-exist"), "no command injection occurred");

        // 3. All remaining helper subcommands match exact CLI contract.
        const subCmds = [
            [listActionsCommand(["/a", "/b"]), ["list-actions", "--", "/a", "/b"]],
            [runActionCommand("compress.desktop", "zip_here", ["/a"]), ["run-action", "compress.desktop", "zip_here", "--", "/a"]],
            [zipCommand(["/a", "/b"]), ["builtin", "zip", "--", "/a", "/b"]],
            [sendTargetsCommand(), ["send-targets"]],
            [sendKdeConnectCommand("dev_123", ["/a"]), ["send-kdeconnect", "dev_123", "--", "/a"]],
            [sendLocalSendCommand(["/a", "/b"]), ["send-localsend", "--", "/a", "/b"]],
        ];
        for (const [built, expectedArgv] of subCmds) {
            const out = execFileSync("/bin/sh", ["-c", built + " #7"], {
                env: { HOME: tmpHome, PATH: "/usr/bin:/bin" },
                encoding: "utf8",
            });
            assert.deepStrictEqual(JSON.parse(out.trim()), expectedArgv);
        }
    } finally {
        fs.rmSync(tmpHome, { recursive: true, force: true });
    }
});

// Reject empty inputs and NUL bytes in command builders.
check(() => {
    assert.strictEqual(inspectCommand([]), "");
    assert.strictEqual(listActionsCommand([]), "");
    assert.strictEqual(zipCommand([]), "");
    assert.strictEqual(sendLocalSendCommand([]), "");
    assert.strictEqual(runActionCommand("", "act", ["/a"]), "");
    assert.strictEqual(runActionCommand("m.desktop", "", ["/a"]), "");
    assert.strictEqual(runActionCommand("m.desktop", "act", []), "");
    assert.strictEqual(sendKdeConnectCommand("", ["/a"]), "");
    assert.strictEqual(sendKdeConnectCommand("dev", []), "");
    assert.strictEqual(inspectCommand(["/tmp/bad\0name"]), "");
    assert.strictEqual(helperCommand(["ok", "nul\0byte"]), "");

    // inspectCommand caps > MAX_BATCH_ITEMS (64) to match helper batch limit.
    assert.strictEqual(MAX_BATCH_ITEMS, 64);
    const overBatch = Array.from({ length: 70 }, (_, idx) => `/tmp/item-${idx}.txt`);
    const boundedCmd = inspectCommand(overBatch);
    assert.ok(boundedCmd.includes("'/tmp/item-63.txt'"), "64th item kept in inspect command");
    assert.ok(!boundedCmd.includes("'/tmp/item-64.txt'"), "65th item capped before helper invocation");
});

// ---- Response parsers ----
check(() => {
    const ok = parseInspectResult(0, JSON.stringify({
        status: "ok",
        items: [
            { path: "/home/u/pic.png", url: "file:///home/u/pic.png", name: "pic.png", mime: "image/png", icon: "image-png", size: 4096, isDir: false },
            { path: "/home/u/dir", url: "file:///home/u/dir", name: "dir", mime: "inode/directory", icon: "folder", size: 0, isDir: true },
            { path: "", url: "file:///bad" },
            { path: "/bad/scheme", url: "https://evil.example/x" },
        ],
        skipped: ["https://remote.example/a"],
    }));
    assert.strictEqual(ok.ok, true);
    assert.strictEqual(ok.items.length, 2);
    assert.strictEqual(ok.items[0].name, "pic.png");
    assert.strictEqual(ok.items[1].isDir, true);
    assert.deepStrictEqual(ok.skipped, ["https://remote.example/a"]);

    const missing = parseInspectResult(0, '{"status":"error","code":"missing_helper"}');
    assert.strictEqual(missing.ok, false);
    assert.strictEqual(missing.code, "missing_helper");

    const badJson = parseInspectResult(0, "not-json");
    assert.strictEqual(badJson.ok, false);
    assert.strictEqual(badJson.code, "invalid_json");

    const nonZero = parseInspectResult(1, '{"status":"error","code":"denied","message":"Not allowed"}');
    assert.strictEqual(nonZero.ok, false);
    assert.strictEqual(nonZero.code, "denied");
    assert.strictEqual(nonZero.message, "Not allowed");
});

check(() => {
    const res = parseActionsResult(0, JSON.stringify({
        status: "ok",
        actions: [
            { menuFile: "ark.desktop", actionId: "compress", name: "Compress", icon: "archive-insert", submenu: "" },
            { menuFile: "ark.desktop", actionId: "compress", name: "Duplicate", icon: "", submenu: "" },
            { menuFile: "img.desktop", actionId: "rot90", name: "Rotate 90", icon: "object-rotate-right", submenu: "Images" },
            { menuFile: "", actionId: "bad", name: "Bad" },
        ],
    }));
    assert.strictEqual(res.ok, true);
    assert.strictEqual(res.actions.length, 2);
    assert.strictEqual(res.actions[0].name, "Compress");
    assert.strictEqual(res.actions[1].submenu, "Images");

    const grouped = groupActions(res.actions);
    assert.strictEqual(grouped.length, 2);
    assert.strictEqual(grouped[0].submenu, "");
    assert.strictEqual(grouped[0].actions.length, 1);
    assert.strictEqual(grouped[1].submenu, "Images");
    assert.strictEqual(grouped[1].actions.length, 1);

    // Object.prototype property names (e.g. "constructor", "toString") work safely as submenu names.
    const protoGrouped = groupActions([
        { menuFile: "p.desktop", actionId: "c1", name: "Make", icon: "", submenu: "constructor" },
        { menuFile: "p.desktop", actionId: "t1", name: "Fmt", icon: "", submenu: "toString" },
    ]);
    assert.strictEqual(protoGrouped.length, 2);
    assert.strictEqual(protoGrouped[0].submenu, "constructor");
    assert.strictEqual(protoGrouped[0].actions.length, 1);
    assert.strictEqual(protoGrouped[1].submenu, "toString");
    assert.strictEqual(protoGrouped[1].actions.length, 1);
});

check(() => {
    const zip = parseZipResult(0, JSON.stringify({
        status: "ok",
        archive: { path: "/tmp/bundle.zip", url: "file:///tmp/bundle.zip", name: "bundle.zip", size: 2048, entries: 3 },
    }));
    assert.strictEqual(zip.ok, true);
    assert.strictEqual(zip.archive.name, "bundle.zip");
    assert.strictEqual(zip.archive.entries, 3);

    const badZip = parseZipResult(0, JSON.stringify({ status: "ok", archive: { path: "/tmp/a.zip", url: "http://bad" } }));
    assert.strictEqual(badZip.ok, false);
});

check(() => {
    const targets = parseSendTargetsResult(0, JSON.stringify({
        status: "ok",
        kdeConnectRunning: true,
        kdeConnectDevices: [
            { id: "abc", name: "Pixel 9" },
            { id: "", name: "Invalid" },
        ],
        localsendAvailable: true,
    }));
    assert.strictEqual(targets.ok, true);
    assert.strictEqual(targets.kdeConnectRunning, true);
    assert.deepStrictEqual(targets.kdeConnectDevices, [{ id: "abc", name: "Pixel 9" }]);
    assert.strictEqual(targets.localsendAvailable, true);

    assert.strictEqual(parseSimpleResult(0, '{"status":"ok"}').ok, true);
    assert.strictEqual(parseSimpleResult(1, "").ok, false);

    // Partial KDE Connect failure preserves submitted paths and failedPath.
    const partial = parseSendKdeConnectResult(1, JSON.stringify({
        status: "error",
        code: "send_failed",
        message: "device unreachable",
        submitted: ["/tmp/a.txt"],
        failedPath: "/tmp/b.txt",
    }));
    assert.strictEqual(partial.ok, false);
    assert.strictEqual(partial.code, "send_failed");
    assert.deepStrictEqual(partial.submitted, ["/tmp/a.txt"]);
    assert.strictEqual(partial.failedPath, "/tmp/b.txt");
});

// ---- RFC 2483 URI list formatting & extraction ----
check(() => {
    assert.strictEqual(formatUriList([]), "");
    assert.strictEqual(
        formatUriList(["file:///tmp/a.txt", "file:///tmp/b%20c.png"]),
        "file:///tmp/a.txt\r\nfile:///tmp/b%20c.png\r\n"
    );
    // Rejects CRLF injection and NUL bytes inside individual URLs.
    assert.strictEqual(
        formatUriList(["file:///tmp/ok.txt", "file:///tmp/bad\r\nfile:///etc/passwd", "file:///tmp/n\0"]),
        "file:///tmp/ok.txt\r\n"
    );
});

check(() => {
    assert.deepStrictEqual(
        extractDropUris("# comment\r\nfile:///tmp/a.txt\r\n\r\nfile:///tmp/a.txt\r\nfile:///tmp/b.txt\r\n"),
        ["file:///tmp/a.txt", "file:///tmp/b.txt"]
    );
    assert.deepStrictEqual(
        extractDropUris(["file:///tmp/a.txt", "file:///tmp/b.txt", "file:///tmp/a.txt", "", "file:///bad\0"]),
        ["file:///tmp/a.txt", "file:///tmp/b.txt"]
    );
    assert.deepStrictEqual(
        extractDropUris(["file:///tmp/report.txt "]),
        ["file:///tmp/report.txt%20"]
    );
    assert.deepStrictEqual(
        extractDropUris(["file:///tmp/report.txt ", "file:///tmp/report.txt%20", "file:///tmp/report.txt"]),
        ["file:///tmp/report.txt%20", "file:///tmp/report.txt"]
    );
    // Qt QVariantList / QList<QUrl> array-like sequences (Array.isArray === false in QJSEngine).
    assert.deepStrictEqual(
        extractDropUris({ 0: "file:///tmp/seq1.txt", 1: "file:///tmp/seq2.txt", length: 2 }),
        ["file:///tmp/seq1.txt", "file:///tmp/seq2.txt"]
    );
    assert.strictEqual(
        formatPathsForClipboard({ 0: "/tmp/p1", 1: "/tmp/p2", length: 2 }),
        "/tmp/p1\n/tmp/p2"
    );
    // A single path containing an embedded newline counts as 1 entry in extractPaths.
    assert.deepStrictEqual(extractPaths(["/tmp/line1\nline2"]), ["/tmp/line1\nline2"]);
});

check(() => {
    assert.strictEqual(typeof hasFileUrl, "function", "shelf.js exports hasFileUrl()");
    assert.strictEqual(typeof filterFileUris, "function", "shelf.js exports filterFileUris()");
    assert.strictEqual(hasFileUrl(["file:///tmp/a.txt"]), true);
    assert.strictEqual(hasFileUrl(["file://localhost/tmp/a.txt"]), true, "localhost file authority accepted");
    assert.strictEqual(hasFileUrl(["FILE://LOCALHOST/tmp/a.txt"]), true, "case-insensitive localhost accepted");
    assert.strictEqual(hasFileUrl(["https://example.com", "file:///tmp/a.txt"]), true, "mixed drag with a local file is accepted");
    assert.strictEqual(hasFileUrl({ 0: "file:///tmp/seq.txt", length: 1 }), true, "Qt QList<QUrl>-like sequence");
    assert.strictEqual(hasFileUrl("https://example.com\r\nfile:///tmp/a.txt\r\n"), true);
    assert.strictEqual(hasFileUrl(["file://server/share/a.txt"]), false, "remote file:// host rejected");
    assert.strictEqual(hasFileUrl(["file:///tmp/a.txt?query=1"]), false, "file URI with query rejected");
    assert.strictEqual(hasFileUrl(["file:///tmp/a.txt#frag"]), false, "file URI with fragment rejected");
    assert.strictEqual(hasFileUrl(["file:///tmp/%00evil"]), false, "file URI with percent-encoded NUL rejected");
    assert.strictEqual(hasFileUrl(["file://localhost"]), false, "file URI without path rejected");
    assert.strictEqual(hasFileUrl(["https://example.com"]), false, "pure https URL rejected");
    assert.strictEqual(hasFileUrl(["http://example.com/img.png", "chrome://settings", "data:image/png;base64,AAAA"]), false);
    assert.strictEqual(hasFileUrl({ 0: "https://example.com", length: 1 }), false);
    assert.strictEqual(hasFileUrl("https://example.com\r\n"), false);
    assert.strictEqual(hasFileUrl([]), false);
    assert.strictEqual(hasFileUrl(""), false);
    assert.strictEqual(hasFileUrl(null), false);
    assert.strictEqual(hasFileUrl(undefined), false);
    assert.deepStrictEqual(
        filterFileUris(["https://example.com", "file://server/share/a.txt", "file:///tmp/a.txt", "file://localhost/tmp/b.txt"]),
        ["file:///tmp/a.txt", "file://localhost/tmp/b.txt"],
        "filterFileUris keeps only valid local file URIs"
    );
});

// ---- Formatting & state machine ----
check(() => {
    assert.strictEqual(isImageMime("image/png"), true);
    assert.strictEqual(isImageMime("IMAGE/JPEG"), true);
    assert.strictEqual(isImageMime("image/svg+xml"), true);
    assert.strictEqual(isImageMime("application/pdf"), false);
    assert.strictEqual(formatSize(0, false), "0 B");
    assert.strictEqual(formatSize(512, false), "512 B");
    assert.strictEqual(formatSize(1536, false), "1.5 KiB");
    assert.strictEqual(formatSize(2 * 1024 * 1024, false), "2.0 MiB");
    assert.strictEqual(formatSize(4096, true), "");
    assert.strictEqual(clampMaxItems(undefined), DEFAULT_MAX_ITEMS);
    assert.strictEqual(clampMaxItems(0), 1);
    assert.strictEqual(MAX_MAX_ITEMS, 64);
    assert.strictEqual(clampMaxItems(999), 64);
    assert.strictEqual(clampMaxItems(16), 16);
    assert.strictEqual(normalizePocketEdge("left"), "left");
    assert.strictEqual(normalizePocketEdge("center"), "center");
    assert.strictEqual(normalizePocketEdge("bogus"), "right");
});

check(() => {
    const a = { path: "/tmp/a.txt", url: "file:///tmp/a.txt", name: "a.txt", mime: "text/plain", icon: "text-plain", size: 10, isDir: false };
    const b = { path: "/tmp/b.txt", url: "file:///tmp/b.txt", name: "b.txt", mime: "text/plain", icon: "text-plain", size: 20, isDir: false };
    const c = { path: "/tmp/c.txt", url: "file:///tmp/c.txt", name: "c.txt", mime: "text/plain", icon: "text-plain", size: 30, isDir: false };
    const a2 = Object.assign({}, a, { size: 99 });

    const m1 = mergeItems([], [a, b], 2);
    assert.strictEqual(m1.items.length, 2);
    assert.strictEqual(m1.addedCount, 2);
    assert.strictEqual(m1.cappedCount, 0);

    // Re-dropping existing path updates metadata without duplicating; third item hits cap.
    const m2 = mergeItems(m1.items, [a2, c], 2);
    assert.strictEqual(m2.items.length, 2);
    assert.strictEqual(m2.items[0].size, 99);
    assert.strictEqual(m2.duplicateCount, 1);
    assert.strictEqual(m2.cappedCount, 1);

    // Lowering maxItems trims already-staged items cleanly.
    assert.deepStrictEqual(pathsOf(trimItems(m2.items, 1)), ["/tmp/a.txt"]);
    assert.deepStrictEqual(pathsOf(mergeItems(m2.items, [], 1).items), ["/tmp/a.txt"]);

    assert.deepStrictEqual(pathsOf(m2.items), ["/tmp/a.txt", "/tmp/b.txt"]);
    assert.deepStrictEqual(urlsOf(m2.items), ["file:///tmp/a.txt", "file:///tmp/b.txt"]);
    assert.strictEqual(formatPathsForClipboard(m2.items), "/tmp/a.txt\n/tmp/b.txt");

    const afterSingle = removeItem(m2.items, "/tmp/a.txt");
    assert.deepStrictEqual(pathsOf(afterSingle), ["/tmp/b.txt"]);
    const afterMany = removeItems(m2.items, ["/tmp/a.txt", "/tmp/b.txt"]);
    assert.deepStrictEqual(afterMany, []);
    assert.deepStrictEqual(clearItems(), []);
});

// ---- Pocket geometry ----
check(() => {
    const area = { x: 0, y: 32, width: 1440, height: 868 };
    const right = pocketPosition(area, 352, 400, "right", 12);
    assert.strictEqual(right.x, 1440 - 352 - 12);
    assert.strictEqual(right.y, 44);

    const left = pocketPosition(area, 352, 400, "left", 12);
    assert.strictEqual(left.x, 12);
    assert.strictEqual(left.y, 44);

    const center = pocketPosition(area, 352, 400, "center", 12);
    assert.strictEqual(center.x, Math.round((1440 - 352) / 2));

    // Narrow screen clamps cleanly without negative coordinates.
    const narrow = pocketPosition({ x: 100, y: 20, width: 320, height: 300 }, 352, 400, "right", 12);
    assert.strictEqual(narrow.x, 112);
    assert.strictEqual(narrow.y, 32);
});

// ---- KWin 6.8.4 SeatInterface DnD Survival & Orphaned-Drop Guard ----
check(() => {
    let st = createDragState();
    assert.strictEqual(st.dragActive, false);
    assert.strictEqual(st.dragEntered, false);

    // 1. Orphaned drop before any drag enter is safely ignored.
    const orphan1 = onDrop(st, "pocket");
    assert.strictEqual(orphan1.orphaned, true);
    assert.strictEqual(orphan1.accept, false);

    // 2. Non-URL drag enter is rejected and leaves dragActive false.
    const noUrls = onDragEnter(st, "pocket", false);
    assert.strictEqual(noUrls.accept, false);
    assert.strictEqual(noUrls.state.dragActive, false);

    // 3. Valid URL drag enters pocket.
    const entered = onDragEnter(st, "pocket", true);
    assert.strictEqual(entered.accept, true);
    st = entered.state;
    assert.strictEqual(st.dragActive, true);
    assert.strictEqual(st.dragEntered, true);

    // 4. Hide requested while drag is hovering MUST defer hiding (never hide surface mid-drag!).
    const hideWhileDrag = requestHide(st, false);
    assert.strictEqual(hideWhileDrag.hideNow, false);
    st = hideWhileDrag.state;
    assert.strictEqual(st.hideDeferred, true);

    // 5. Drag leaves -> schedules settle timer, still waits for settle before hiding.
    const left = onDragLeave(st, "pocket");
    st = left.state;
    assert.strictEqual(st.dragActive, false);
    assert.strictEqual(st.dragEntered, false);
    assert.strictEqual(left.scheduleSettle, true);

    // 6. Stale drop arriving AFTER drag leave (stock KWin pre-#62 quirk) is safely ignored!
    const orphanAfterLeave = onDrop(st, "pocket");
    assert.strictEqual(orphanAfterLeave.orphaned, true);
    assert.strictEqual(orphanAfterLeave.accept, false);

    // 7. Settle timer fires with no active drag -> now safe to hide!
    const settled = onSettleTimer(st, false);
    assert.strictEqual(settled.hideNow, true);
    assert.strictEqual(settled.state.hideDeferred, false);
});

check(() => {
    // Re-entering drag before settle timer fires cancels deferred hide!
    let st = createDragState();
    st = onDragEnter(st, "pocket", true).state;
    st = requestHide(st, false).state;
    st = onDragLeave(st, "pocket").state;
    st = onDragEnter(st, "pocket", true).state;
    assert.strictEqual(st.hideDeferred, false);
    const settled = onSettleTimer(st, true);
    assert.strictEqual(settled.hideNow, false);

    // Valid drop while entered is accepted.
    const dropped = onDrop(st, "pocket");
    assert.strictEqual(dropped.orphaned, false);
    assert.strictEqual(dropped.accept, true);
    assert.strictEqual(dropped.state.dragActive, false);

    // Hide requested when not dragging hides immediately.
    const immediateHide = requestHide(dropped.state, false);
    assert.strictEqual(immediateHide.hideNow, true);

    // Explicit Qt containsDrag=true forces deferred hide even if state map was idle.
    const forcedDefer = requestHide(createDragState(), true);
    assert.strictEqual(forcedDefer.hideNow, false);
    assert.strictEqual(forcedDefer.state.hideDeferred, true);
    assert.strictEqual(cancelDeferredHide(forcedDefer.state).hideDeferred, false);
});

console.log("shelf.test.js: " + checks + " checks passed");
