// Run: node --test tests/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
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

// The same lines as OPEN_BOX in widgets/notes/notes.py: a box the dock can click is a box the helper counts.
test("box rule matches the helper", () => {
  for (const line of ["- [ ] a", "* [ ] a", "+ [ ] a", "1. [ ] a", "12) [ ] a", "\t- [ ] a", " \t 3. [ ] a",
                      "-\t[ ] a", "-   [ ] a", "- [ ]", "- [ ]a"])
    assert.ok(N.checkboxOnLine(line, 0), JSON.stringify(line));
  for (const line of ["-[ ] a", "[ ] a", "a. [ ] a", "1 [ ] a", "1.[ ] a", "> - [ ] a", "- [  ] a", "- [y] a",
                      "x - [ ] a", " - [ ] a", "-  [ ] a", "٣. [ ] a"])
    assert.equal(N.checkboxOnLine(line, 0), null, JSON.stringify(line));
});
test("box inside a code block still toggles, as the helper counts it", () => {
  const t = "```\n- [ ] a\n```";
  assert.deepEqual(plain(N.checkboxOnLine(t, 6)), { start: 6, end: 9, replacement: "[x]" });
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
test("enter inside a code block continues the list too, like the box rule", () =>
  assert.deepEqual(plain(N.enterAction("```\n- a\n```", 7)), { kind: "insert", text: "\n- " }));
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
  assert.equal(N.codeBlocks("~~~\n```\n~~~").length, 1);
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
});
test("sort: ties, nothing pinned, input left alone", () => {
  const notes = [{ title: "b", mtime: 5 }, { title: "A", mtime: 5 }, { title: "c", mtime: 9 }];
  assert.deepEqual(plain(N.sortNotes(notes, null).map(n => n.title)), ["c", "A", "b"]);
  assert.deepEqual(notes.map(n => n.title), ["b", "A", "c"]);
  assert.deepEqual(plain(N.sortNotes([], ["x"])), []);
});
