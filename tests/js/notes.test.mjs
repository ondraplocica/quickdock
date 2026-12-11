// Run: node --test tests/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { load } from "./load.mjs";

const N = load("widgets/notes/notes.js");
// Plain copies: objects made inside the vm context fail deepStrictEqual's prototype check.
const plain = (v) => JSON.parse(JSON.stringify(v));

test("box on line", () => assert.deepEqual(plain(N.checkboxOnLine("x\n- [ ] milk\n", 9)), { start: 4, end: 7, replacement: "[x]" }));
test("ticked toggles back", () => assert.deepEqual(plain(N.checkboxOnLine("- [X] a", 0)), { start: 2, end: 5, replacement: "[ ]" }));
test("nested and numbered", () => { assert.ok(N.checkboxOnLine("  * [ ] a", 0)); assert.ok(N.checkboxOnLine("1. [ ] a", 0)); });
test("not a list item", () => assert.equal(N.checkboxOnLine("[ ] a", 0), null));
test("hit only on the box", () => { assert.ok(N.checkboxHit("- [ ] milk", 3)); assert.equal(N.checkboxHit("- [ ] milk", 8), null); });
test("enter continues a box as unticked", () => assert.deepEqual(plain(N.enterAction("- [x] milk", 10)), { kind: "insert", text: "\n- [ ] " }));
test("enter keeps indent and bullet", () => assert.deepEqual(plain(N.enterAction("  * item", 8)), { kind: "insert", text: "\n  * " }));
test("enter counts up", () => assert.deepEqual(plain(N.enterAction("3. item", 7)), { kind: "insert", text: "\n4. " }));
test("enter on empty item ends the list", () => assert.deepEqual(plain(N.enterAction("- [ ] ", 6)), { kind: "end", start: 0, end: 6 }));
test("enter mid-line or plain text", () => { assert.equal(N.enterAction("- milk", 3), null); assert.equal(N.enterAction("plain", 5), null); });
test("code block", () => { const t = "a\n```sh\nls -l\npwd\n```\nb"; const b = N.codeBlocks(t);
  assert.equal(b.length, 1); assert.equal(b[0].line, 1); assert.equal(t.slice(b[0].from, b[0].to), "ls -l\npwd"); });
test("tilde fence, two blocks, unclosed", () => { assert.equal(N.codeBlocks("~~~\nx\n~~~\n```\ny\n```").length, 2);
  assert.equal(N.codeBlocks("```\nopen").length, 0); });
test("url under cursor", () => { assert.equal(N.urlAt("see https://e.com/a).", 6), "https://e.com/a"); assert.equal(N.urlAt("see https://e.com", 1), ""); });
test("sort", () => assert.deepEqual(plain(N.sortNotes([{ title: "a", mtime: 1 }, { title: "b", mtime: 3 }, { title: "c", mtime: 2 }, { title: "d", mtime: 0 }], ["d", "a", "gone"]).map(n => n.title)), ["a", "d", "b", "c"]));

// Cases the plan leaves open.

// A box the dock can tick is exactly a box the helper counts. Each text with its number of open boxes; the test runs
// both checkboxOnLine here and `notes.py list`, so the two rules can't drift apart.
const BOX_CASES = [
  ["- [ ] a", 1], ["* [ ] a", 1], ["+ [ ] a", 1], ["1. [ ] a", 1], ["12) [ ] a", 1], ["\t- [ ] a", 1],
  [" \t 3. [ ] a", 1], ["-\t[ ] a", 1], ["-   [ ] a", 1], ["- [ ]", 1], ["- [ ]a", 1], ["- [x] a", 0], ["- [X] a", 0],
  ["-[ ] a", 0], ["[ ] a", 0], ["a. [ ] a", 0], ["1 [ ] a", 0], ["1.[ ] a", 0], ["> - [ ] a", 0], ["- [  ] a", 0],
  ["- [y] a", 0], ["x - [ ] a", 0], ["\u00a0- [ ] a", 0], ["- \u00a0[ ] a", 0], ["\u0663. [ ] a", 0],
  // fenced code blocks hide their boxes; a fence never closed hides the rest of the note
  ["```\n- [ ] a\n```", 0], ["~~~ md\n- [ ] a\n~~~", 0], ["```\n- [ ] a\n```\n- [ ] b", 1],
  ["```sh\n- [ ] a\n- [ ] b", 0], ["- [ ] a\n~~~\n- [ ] b", 1], ["~~~\n- [ ] a\n~~", 0],
  ["```ls```\n- [ ] a", 1], ["    ```\n- [ ] a\n    ```", 1], ["   ```\n- [ ] a\n   ```", 0],
  ["~~~\n```\n- [ ] a\n~~~\n- [ ] b", 1], ["````\n```\n- [ ] a\n````\n- [ ] b", 1], ["```\n`````\n- [ ] a", 1],
  ["```\n``` x\n- [ ] a\n```\n- [ ] b", 1], ["```\r\n- [ ] a\r\n```\r\n- [ ] b\r\n", 1],
];
function jsOpen(text) {
  let n = 0;
  for (let s = 0; ; s++) {
    const b = N.checkboxOnLine(text, s);
    if (b && b.replacement === "[x]") n++;
    s = text.indexOf("\n", s);
    if (s < 0) return n;
  }
}
test("box rule and fences: the same counts here and in notes.py", () => {
  const home = mkdtempSync(join(tmpdir(), "quickdock-notes-"));
  try {
    const dir = join(home, "notes");
    mkdirSync(dir);
    BOX_CASES.forEach(([text], i) => writeFileSync(join(dir, "c" + i + ".md"), text));
    const helper = resolve(dirname(fileURLToPath(import.meta.url)), "../../widgets/notes/notes.py");
    const out = JSON.parse(execFileSync("python3", ["-I", helper, "list", dir],
                                        { cwd: home, env: { ...process.env, HOME: home }, input: "", encoding: "utf8" }));
    const py = {};
    for (const n of out.notes) py[n.title] = n.open;
    BOX_CASES.forEach(([text, want], i) => {
      assert.equal(jsOpen(text), want, "notes.js " + JSON.stringify(text));
      assert.equal(py["c" + i], want, "notes.py " + JSON.stringify(text));
    });
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
});
test("no box inside a code block", () => {
  assert.equal(N.checkboxOnLine("```\n- [ ] a\n```", 6), null);
  assert.equal(N.checkboxHit("```\n- [ ] a\n```", 6), null);
  assert.equal(N.checkboxHit("~~~\n- [ ] a", 6), null);
  assert.deepEqual(plain(N.checkboxHit("```\nx\n```\n- [ ] a", 12)), { start: 12, end: 15, replacement: "[x]" });
});
test("inFence: code lines only, an open fence runs to the end", () => {
  const t = "a\n```\nx\n```\nb";
  assert.deepEqual([0, 2, 6, 8, 12].map(p => N.inFence(t, p)), [false, false, true, false, false]);
  assert.equal(N.inFence("```sh\n- a", 9), true);
  assert.equal(N.inFence("~~~\n```\nx", 8), true);
  assert.equal(N.inFence("```\n`````\nx", 10), false);
  assert.equal(N.inFence("```ls```\nx", 9), false);
  assert.equal(N.inFence("    ```\nx", 8), false);
  assert.equal(N.inFence("```\r\nx\r\n```\r\ny", 12), false);
  assert.equal(N.inFence("```\r\nx\r\n```\r\ny", 5), true);
  assert.equal(N.inFence("```\nx", 99), false);
});
test("box on the line, not the next or previous one", () => {
  assert.equal(N.checkboxOnLine("\n- [ ] a", 0), null);
  assert.equal(N.checkboxOnLine("- [ ] a\nb", 9), null);
  assert.ok(N.checkboxOnLine("- [ ] a\nb", 7));
  assert.equal(N.checkboxOnLine("- [ ] a", 8), null);
  assert.equal(N.checkboxOnLine("- [ ] a", -1), null);
});
test("hit includes both edges of the box", () => {
  assert.ok(N.checkboxHit("- [ ] milk", 2)); assert.ok(N.checkboxHit("- [ ] milk", 5));
  assert.equal(N.checkboxHit("- [ ] milk", 1), null); assert.equal(N.checkboxHit("- [ ] milk", 6), null);
});
test("enter: ) numbers, carry, leading zeros", () => {
  assert.deepEqual(plain(N.enterAction("3) item", 7)), { kind: "insert", text: "\n4) " });
  assert.deepEqual(plain(N.enterAction("9. item", 7)), { kind: "insert", text: "\n10. " });
  assert.deepEqual(plain(N.enterAction("09. item", 8)), { kind: "insert", text: "\n10. " });
  assert.deepEqual(plain(N.enterAction("01. item", 8)), { kind: "insert", text: "\n02. " });
});
test("enter keeps the spacing as typed", () => {
  assert.deepEqual(plain(N.enterAction("\t-\t[X]  milk", 12)), { kind: "insert", text: "\n\t-\t[ ]  " });
  assert.deepEqual(plain(N.enterAction("1. [ ]milk", 10)), { kind: "insert", text: "\n2. [ ] " });
});
test("enter on empty items", () => {
  assert.deepEqual(plain(N.enterAction("a\n  - ", 6)), { kind: "end", start: 2, end: 6 });
  assert.deepEqual(plain(N.enterAction("- [x]", 5)), { kind: "end", start: 0, end: 5 });
  assert.deepEqual(plain(N.enterAction("4. ", 3)), { kind: "end", start: 0, end: 3 });
  assert.equal(N.enterAction("-", 1), null);
});
test("enter at the end of a line in the middle of the text", () =>
  assert.deepEqual(plain(N.enterAction("- a\n- b\n", 3)), { kind: "insert", text: "\n- " }));
test("enter inside a code block is a plain Enter", () => {
  assert.equal(N.enterAction("```sh\n- a", 9), null);
  assert.equal(N.enterAction("```\n- a\n```", 7), null);
  assert.equal(N.enterAction("~~~\n- \n~~~", 6), null);
  assert.deepEqual(plain(N.enterAction("```\nx\n```\n- a", 13)), { kind: "insert", text: "\n- " });
});
test("enter on a thematic break is a plain Enter", () => {
  for (const line of ["* * *", "- - -", "***", "___", "  - - -", "*\t*\t*", "- - - -"])
    assert.equal(N.enterAction(line, line.length), null, JSON.stringify(line));
  assert.deepEqual(plain(N.enterAction("- - x", 5)), { kind: "insert", text: "\n- " });
  assert.deepEqual(plain(N.enterAction("+ + +", 5)), { kind: "insert", text: "\n+ " });
});
test("CRLF line ends", () => {
  assert.deepEqual(plain(N.checkboxOnLine("a\r\n- [ ] b\r\n", 3)), { start: 5, end: 8, replacement: "[x]" });
  assert.deepEqual(plain(N.enterAction("- a\r\nb", 3)), { kind: "insert", text: "\n- " });
  assert.deepEqual(plain(N.enterAction("- \r\nb", 2)), { kind: "end", start: 0, end: 2 });
  const t = "```sh\r\nls\r\npwd\r\n```\r\n"; const b = N.codeBlocks(t);
  assert.equal(b.length, 1); assert.equal(t.slice(b[0].from, b[0].to), "ls\r\npwd");
  assert.equal(N.urlAt("https://e.com\r\n", 3), "https://e.com");
});
test("code blocks: fence rules", () => {
  const t = "````\n```\nx\n````\n";
  assert.equal(t.slice(N.codeBlocks(t)[0].from, N.codeBlocks(t)[0].to), "```\nx");
  const tb = N.codeBlocks("~~~\n```\n~~~");
  assert.equal(tb.length, 1); assert.equal(tb[0].to, 7);
  const lb = N.codeBlocks("```\nx\n`````\ny");
  assert.equal(lb.length, 1); assert.equal(lb[0].from, 4); assert.equal(lb[0].to, 5);
  assert.equal(N.codeBlocks("```ls```\nx\n```").length, 0);
  assert.equal(N.codeBlocks("    ```\nx\n    ```").length, 0);
  assert.equal(N.codeBlocks("   ```\nx\n   ```").length, 1);
  assert.equal(N.codeBlocks("```\nx\n``` y\n```").length, 1);
  assert.equal(N.codeBlocks("```\nx\n``` y\n```")[0].to, 11);
  const e = N.codeBlocks("```\n```"); assert.equal(e.length, 1); assert.equal(e[0].from, e[0].to);
  assert.deepEqual(plain(N.codeBlocks("~~~\nx\n~~~\n```\ny\n```").map(b => b.line)), [0, 3]);
  assert.equal(N.codeBlocks("```\nx\n```\n```\nunclosed").length, 1);
});
test("url: end of text, edges, Markdown", () => {
  assert.equal(N.urlAt("go https://e.com", 16), "https://e.com");
  assert.equal(N.urlAt("go https://e.com", 3), "https://e.com");
  assert.equal(N.urlAt("go https://e.com", 2), "");
  assert.equal(N.urlAt("[t](https://e.com/x)", 10), "https://e.com/x");
  assert.equal(N.urlAt("[https://a.com](https://b.com)", 20), "https://b.com");
  assert.equal(N.urlAt("<http://e.com>", 5), "http://e.com");
  assert.equal(N.urlAt("**https://e.com**", 5), "https://e.com");
  assert.equal(N.urlAt("(https://en.wikipedia.org/wiki/Foo_(bar))", 5), "https://en.wikipedia.org/wiki/Foo_(bar)");
  assert.equal(N.urlAt("see https://e.com/a?b=1&c=2.", 8), "https://e.com/a?b=1&c=2");
  assert.equal(N.urlAt("a https://x.com b https://y.com", 20), "https://y.com");
  assert.equal(N.urlAt("https://", 3), ""); assert.equal(N.urlAt("https://.", 3), "");
  assert.equal(N.urlAt("ftp://e.com", 3), "");
  assert.equal(N.urlAt("a\nsee https://e.com", 9), "https://e.com");
});
test("url: quotes and ellipsis, scheme case, word boundary", () => {
  assert.equal(N.urlAt("\u201chttps://e.com/a\u201d", 5), "https://e.com/a");
  assert.equal(N.urlAt("https://e.com/a\u2019", 5), "https://e.com/a");
  assert.equal(N.urlAt("\u00abhttps://e.com\u00bb", 5), "https://e.com");
  assert.equal(N.urlAt("see https://e.com\u2026", 6), "https://e.com");
  assert.equal(N.urlAt("https://e.com/a).\u201d", 3), "https://e.com/a");
  assert.equal(N.urlAt("HTTPS://E.COM/Path", 3), "https://E.COM/Path");
  assert.equal(N.urlAt("Http://e.com", 3), "http://e.com");
  assert.equal(N.urlAt("xhttps://e.com", 4), "");
  assert.equal(N.urlAt("1https://e.com", 4), "");
  assert.equal(N.urlAt("(https://e.com)", 4), "https://e.com");
});
test("sort: ties, nothing pinned, input left alone", () => {
  const notes = [{ title: "b", mtime: 5 }, { title: "A", mtime: 5 }, { title: "c", mtime: 9 }];
  assert.deepEqual(plain(N.sortNotes(notes, null).map(n => n.title)), ["c", "A", "b"]);
  assert.deepEqual(notes.map(n => n.title), ["b", "A", "c"]);
  assert.deepEqual(plain(N.sortNotes([], ["x"])), []);
  assert.deepEqual(plain(N.sortNotes([{ title: "B", mtime: 1 }, { title: "a", mtime: 1 }], []).map(n => n.title)), ["a", "B"]);
});

// `action notes "open <title>"` cleans the title as `notes.py new` does (safe_title there): each case runs both.
const TITLE_CASES = [
  "Shop/ping", "a\\b", "  ..hidden. ", ". . .", "", "   ", "tab\there", "line\nbreak", "\u0085x", "\u200bzero\u200d",
  "rtl\u202eover", "\u2066iso\u2069", "sep\u2028x", "\ufeffbom", "\ud800lone", "end \u00a0", "\u3000wide\u3000",
  "x".repeat(130), "\u017e".repeat(150), "\u{1f40e}".repeat(60), "ok \u{1f40e} \u017elu\u0165ou\u010dk\u00fd",
  "a".repeat(119) + " b", "..", "Untitled",
];
test("safe title: the same here and in notes.py", () => {
  const helper = resolve(dirname(fileURLToPath(import.meta.url)), "../../widgets/notes/notes.py");
  const home = mkdtempSync(join(tmpdir(), "quickdock-notes-"));
  try {
    TITLE_CASES.forEach((t, i) => {
      const dir = join(home, "n" + i);
      const out = JSON.parse(execFileSync("python3", ["-I", helper, "new", dir],
                                          { cwd: home, env: { ...process.env, HOME: home },
                                            input: JSON.stringify({ title: t }) + "\n", encoding: "utf8" }));
      assert.equal(out.ok, true, JSON.stringify(t));
      assert.equal(N.safeTitle(t), out.title, JSON.stringify(t));
    });
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
});
