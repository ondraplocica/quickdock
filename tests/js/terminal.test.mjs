// Run: node --test tests/js
import { test } from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

// historyStep returns an object from the vm context: spread it so deepEqual compares only its fields
const T = load("widgets/terminal/terminal.js");

test("colour codes go", () => assert.equal(T.cleanLine("\x1b[01;34mdir\x1b[0m x"), "dir x"));
test("OSC title goes", () => assert.equal(T.cleanLine("\x1b]0;title\x07ok"), "ok"));
test("OSC ended by ST goes", () => assert.equal(T.cleanLine("\x1b]8;;http://x\x1b\\link\x1b]8;;\x1b\\"), "link"));
test("two-byte escape goes", () => assert.equal(T.cleanLine("\x1b(Bplain"), "plain"));
test("progress keeps the last state", () => assert.equal(T.cleanLine(" 10%\r 55%\r100%"), "100%"));
test("trailing CR is ignored", () => assert.equal(T.cleanLine("done\r"), "done"));
test("control chars go, tab stays", () => assert.equal(T.cleanLine("a\x07\tb\x00"), "a\tb"));
test("long line is cut", () => {
  const s = T.cleanLine("x".repeat(5000));
  assert.equal(s.length, 4001);
  assert.ok(s.endsWith("…"));
});
test("append caps at 1000", () => {
  const out = T.append(Array.from({ length: 990 }, (_, i) => "a" + i), Array.from({ length: 20 }, (_, i) => "b" + i));
  assert.equal(out.length, 1000);
  assert.equal(out[0], "a10");
  assert.equal(out[999], "b19");
});
test("append a flood keeps the newest", () => {
  const out = T.append([], Array.from({ length: 5000 }, (_, i) => String(i)));
  assert.equal(out.length, 1000);
  assert.equal(out[0], "4000");
});
test("append cleans", () => assert.deepEqual(T.append([], ["\x1b[1mx\x1b[0m"]), ["x"]));
test("append leaves the input alone", () => {
  const a = ["x"];
  T.append(a, ["y"]);
  assert.deepEqual(a, ["x"]);
});
test("up from the draft goes to the newest", () => assert.deepEqual({ ...T.historyStep(["a", "b"], 2, "dr", -1) }, { index: 1, text: "b" }));
test("up stops at the oldest", () => assert.deepEqual({ ...T.historyStep(["a", "b"], 0, "dr", -1) }, { index: 0, text: "a" }));
test("down past the newest gives the draft back", () => assert.deepEqual({ ...T.historyStep(["a", "b"], 1, "dr", 1) }, { index: 2, text: "dr" }));
test("down on the draft stays", () => assert.deepEqual({ ...T.historyStep(["a"], 1, "dr", 1) }, { index: 1, text: "dr" }));
test("empty history", () => assert.deepEqual({ ...T.historyStep([], 0, "dr", -1) }, { index: 0, text: "dr" }));
test("leading space is not saved", () => {
  assert.equal(T.shouldSave(" secret"), false);
  assert.equal(T.shouldSave("  "), false);
  assert.equal(T.shouldSave(""), false);
  assert.equal(T.shouldSave("ls"), true);
});
test("status", () => {
  assert.equal(T.status(0, false), "");
  assert.equal(T.status(2, false), "exit 2");
  assert.equal(T.status(143, true), "Stopped");
  assert.equal(T.status(0, true), "Stopped");
});
