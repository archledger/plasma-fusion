// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Tests of contents/code/snippets.js (not installed). Run: node tests/snippets.test.js
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { pathToFileURL } = require("url");

const file = path.join(__dirname, "..", "contents", "code", "snippets.js");
const code = fs.readFileSync(file, "utf8").replace(/^\.pragma library$/m, (line) => " ".repeat(line.length));
vm.runInThisContext(code, { filename: pathToFileURL(file).href });
const {
    parse, serialize, parseTags, tagsText, upsert, remove, filter, expand,
    MAX_ITEMS, MAX_TITLE, MAX_TAGS, MAX_TAG_LENGTH, MAX_BODY, FALLBACK_TITLE_LENGTH
} = globalThis;

assert.deepStrictEqual(
    [MAX_ITEMS, MAX_TITLE, MAX_TAGS, MAX_TAG_LENGTH, MAX_BODY, FALLBACK_TITLE_LENGTH],
    [200, 120, 12, 32, 16384, 48],
    "bounded storage limits match specification"
);

// parse(): empty, corrupt, non-array and invalid inputs recover cleanly to [].
assert.deepStrictEqual(parse(""), [], "empty string parses to []");
assert.deepStrictEqual(parse(null), [], "null parses to []");
assert.deepStrictEqual(parse(undefined), [], "undefined parses to []");
assert.deepStrictEqual(parse("{not json"), [], "malformed JSON recovers cleanly");
assert.deepStrictEqual(parse("{}"), [], "JSON object (non-array) recovers cleanly");
assert.deepStrictEqual(parse("42"), [], "JSON number recovers cleanly");
assert.deepStrictEqual(parse("\"text\""), [], "JSON string recovers cleanly");
assert.deepStrictEqual(parse(JSON.stringify([null, 123, "str", [], {}, { body: "" }, { body: "   \n\t  " }])),
    [], "invalid items and empty/whitespace-only bodies are dropped");

// parse(): trims/bounds fields, deduplicates tags case-insensitively, generates stable string ids.
const longTitle = "  " + "T".repeat(160) + "  ";
const longBody = "B".repeat(20000);
const manyTags = [];
for (let i = 0; i < 20; ++i) {
    manyTags.push("  Tag" + i + "  ");
}
manyTags.unshift("tag0", "TAG0", "x".repeat(50), "");
const rawComplex = JSON.stringify([
    { id: "  s-1  ", title: longTitle, tags: manyTags, body: longBody },
    { title: "No ID entry", tags: ["Work", "work", "DEV"], body: "line one\nline two" },
    { id: "dup", title: "", tags: "alpha, Beta, alpha", body: "\n   First real line of body   \nsecond" },
    { id: "dup", title: "Second dup", tags: [null, 42, "ok"], body: "duplicate id item" }
]);
const parsed = parse(rawComplex);
assert.strictEqual(parsed.length, 4, "valid entries kept");
assert.strictEqual(parsed[0].id, "s-1", "id trimmed");
assert.strictEqual(parsed[0].title.length, 120, "title capped at 120 chars");
assert.strictEqual(parsed[0].body.length, 16384, "body capped at 16384 chars");
assert.strictEqual(parsed[0].tags.length, 12, "tags capped at 12");
assert.strictEqual(parsed[0].tags[0], "tag0", "case-insensitive tag dedupe preserves first spelling");
assert.strictEqual(parsed[0].tags[1].length, 32, "each tag capped at 32 chars");
assert.strictEqual(parsed[0].tags.filter((t) => t.toLowerCase() === "tag0").length, 1, "no duplicate tags");

assert.ok(typeof parsed[1].id === "string" && parsed[1].id.length > 0, "missing id auto-generated");
assert.strictEqual(parsed[1].id, parse(rawComplex)[1].id, "auto-generated id is stable across parses");
assert.deepStrictEqual(parsed[1].tags, ["Work", "DEV"], "tags deduplicated case-insensitively");

assert.strictEqual(parsed[2].title, "First real line of body", "empty title falls back to first non-empty line");
assert.deepStrictEqual(parsed[2].tags, ["alpha", "Beta"], "comma-separated tags accepted");
assert.notStrictEqual(parsed[2].id, parsed[3].id, "duplicate ids disambiguated");
assert.deepStrictEqual(parsed[3].tags, ["ok"], "non-string tag values dropped cleanly");

// parse(): 200-entry cap.
const oversized = [];
for (let i = 0; i < 250; ++i) {
    oversized.push({ id: "id-" + i, title: "Item " + i, tags: [], body: "Body " + i });
}
assert.strictEqual(parse(JSON.stringify(oversized)).length, 200, "parse caps at 200 items");

// parseTags() & tagsText().
assert.deepStrictEqual(parseTags(" work,  Work ,  email , , ops , EMAIL "), ["work", "email", "ops"],
    "parseTags splits, trims and deduplicates case-insensitively");
assert.deepStrictEqual(parseTags(""), [], "parseTags empty string");
assert.deepStrictEqual(parseTags(undefined), [], "parseTags undefined");
assert.strictEqual(tagsText(["work", "email", "ops"]), "work, email, ops", "tagsText joins cleanly");
assert.strictEqual(tagsText([]), "", "tagsText empty");

// serialize(): compact JSON round-trip.
const compact = serialize([{ id: "a", title: "Hello", tags: ["t1", "t2"], body: "Body\n2" }]);
assert.ok(!compact.includes("\n"), "serialize produces compact JSON");
assert.deepStrictEqual(parse(compact), [{ id: "a", title: "Hello", tags: ["t1", "t2"], body: "Body\n2" }],
    "serialize/parse round-trip");

// upsert(): create, fallback title, collision suffix, update in place, reject blank, 200 cap.
let list = [];
const rejected = upsert(list, { title: "Ignored", tags: ["a"], body: "   \n  " }, 1000);
assert.strictEqual(rejected.id, "", "whitespace-only body rejected");
assert.deepStrictEqual(rejected.items, [], "list untouched on reject");

const created1 = upsert(list, { title: "Greeting", tags: "mail, Mail, Work", body: "Hello there" }, 1000);
assert.strictEqual(created1.id, "s-1000", "created id uses s-<nowMs>");
assert.strictEqual(created1.items.length, 1);
assert.deepStrictEqual(created1.items[0], {
    id: "s-1000", title: "Greeting", tags: ["mail", "Work"], body: "Hello there"
});

const longFirstLine = "   This is a very long first line of a snippet that exceeds forty eight characters easily\nsecond";
const created2 = upsert(created1.items, { title: "", tags: [], body: longFirstLine }, 1000);
assert.notStrictEqual(created2.id, created1.id, "same-ms create gets collision suffix");
assert.ok(created2.id.startsWith("s-1000-"), "collision suffix appended to s-<nowMs>");
assert.strictEqual(created2.items[0].id, created2.id, "new snippet prepended to top");
assert.ok(created2.items[0].title.length <= 48 && created2.items[0].title.endsWith("…"),
    "empty title derives bounded single-line fallback <= 48 chars");

const updated = upsert(created2.items, {
    id: created1.id, title: "Greeting v2", tags: ["updated"], body: "Hi again"
}, 2000);
assert.strictEqual(updated.id, created1.id, "update keeps original id");
assert.strictEqual(updated.items.length, 2);
assert.strictEqual(updated.items[1].title, "Greeting v2", "update edits in place without reordering");
assert.strictEqual(updated.items[0].id, created2.id, "other entries stay in order");

// upsert(): enforces 200-item cap on prepend.
const full200 = parse(JSON.stringify(oversized));
const capped = upsert(full200, { title: "Newest", tags: [], body: "Top entry" }, 9999);
assert.strictEqual(capped.items.length, 200, "upsert keeps 200-item cap");
assert.strictEqual(capped.items[0].title, "Newest", "newest item sits at top");

// remove(): returns new array without mutating input.
const beforeRemove = updated.items.slice();
const afterRemove = remove(updated.items, created2.id);
assert.strictEqual(updated.items.length, 2, "remove does not mutate caller array");
assert.deepStrictEqual(updated.items, beforeRemove);
assert.strictEqual(afterRemove.length, 1);
assert.strictEqual(afterRemove[0].id, created1.id);

// filter(): case- and accent-insensitive multi-word match across title, tags, body.
const corpus = [
    { id: "1", title: "Café meeting", tags: ["work", "notes"], body: "Agenda for {{date}}" },
    { id: "2", title: "SQL snippet", tags: ["db", "postgres"], body: "SELECT * FROM users WHERE active = true;" },
    { id: "3", title: "Sign-off", tags: ["email"], body: "Best regards,\nÉlodie" }
];
assert.strictEqual(filter(corpus, "").length, 3, "empty query returns all");
assert.strictEqual(filter(corpus, "   ").length, 3, "blank query returns all");
assert.deepStrictEqual(filter(corpus, "cafe agenda").map((s) => s.id), ["1"],
    "matches words across title and body ignoring accents");
assert.deepStrictEqual(filter(corpus, "postgres select").map((s) => s.id), ["2"],
    "matches words across tags and body in any order");
assert.deepStrictEqual(filter(corpus, "elodie email").map((s) => s.id), ["3"],
    "matches accented body and tag");
assert.deepStrictEqual(filter(corpus, "c++ (1)").map((s) => s.id), [],
    "regex metacharacters treated as plain text");
assert.deepStrictEqual(filter(corpus, "work postgres").map((s) => s.id), [],
    "every word must match in the same snippet");

// expand(): deterministic offline local-time tokens, zero expression evaluation.
const fixed = new Date(2026, 3, 5, 9, 7, 42); // 2026-04-05 09:07 local time
assert.strictEqual(expand("Date: {{date}}", fixed), "Date: 2026-04-05", "{{date}} -> YYYY-MM-DD");
assert.strictEqual(expand("Time: {{time}}", fixed), "Time: 09:07", "{{time}} -> HH:MM");
assert.strictEqual(expand("Stamp: {{datetime}}", fixed), "Stamp: 2026-04-05 09:07", "{{datetime}} -> YYYY-MM-DD HH:MM");
assert.strictEqual(expand("{{date}} {{time}} {{date}}", fixed), "2026-04-05 09:07 2026-04-05",
    "multiple tokens expand in one pass");
assert.strictEqual(expand("Keep {{1+1}} {{process.exit(1)}} {{DATE}} {{unknown}}", fixed),
    "Keep {{1+1}} {{process.exit(1)}} {{DATE}} {{unknown}}",
    "arbitrary expressions and unknown tokens are never evaluated");
assert.strictEqual(expand("", fixed), "", "empty body stays empty");

// QVariantList-like array objects from Qt6 QML delegates (Array.isArray() is false in QV4).
const qvariantTags = { 0: "work", 1: "notes", 2: "WORK", length: 3 };
assert.deepStrictEqual(parseTags(qvariantTags), ["work", "notes"],
    "parseTags accepts Qt QVariantList-like tag sequences");
assert.strictEqual(tagsText(qvariantTags), "work, notes",
    "tagsText formats Qt QVariantList-like tag sequences");
const qvariantItems = {
    0: { id: "qv-1", title: "Standup", tags: qvariantTags, body: "Status update" },
    length: 1
};
assert.strictEqual(filter(qvariantItems, "notes").length, 1,
    "filter matches QVariantList-like items and tags");
assert.strictEqual(JSON.parse(serialize(qvariantItems))[0].tags.length, 2,
    "serialize preserves QVariantList-like tags");
assert.deepStrictEqual(upsert(qvariantItems, { id: "qv-1", title: "Standup v2", tags: qvariantTags, body: "Status" }).items[0].tags,
    ["work", "notes"], "upsert preserves QVariantList-like items and tags");
assert.strictEqual(remove(qvariantItems, "qv-1").length, 0,
    "remove accepts QVariantList-like item sequences");

console.log("snippets: all checks passed");
