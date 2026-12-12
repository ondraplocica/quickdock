// Run: node --test tests/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

const L = load("widgets/notes/lists.js");
// Plain copies: objects made inside the vm context fail deepStrictEqual's prototype check.
const plain = (v) => JSON.parse(JSON.stringify(v));

const fwd = { name: "Forward a port", command: "ssh -L 9000:localhost:3000 myserver", explanation: "Then open it" };
const du = { name: "Biggest folders", command: "du -sh -- * | sort -h", explanation: "" };

test("commands: all words, any case, any field", () => {
  assert.equal(L.matches(fwd, "SSH open", "commands"), true);
  assert.equal(L.matches(fwd, "ssh docker", "commands"), false);
  assert.equal(L.matches(fwd, "  ", "commands"), true);
  assert.equal(L.matches(fwd, "", "commands"), true);
  assert.equal(L.matches(du, "sort folders", "commands"), true);
});

test("shortcuts match keys or action", () => {
  const q = { section: "Windows", keys: "Super + Q", combos: [["Super", "Q"]], action: "Close window" };
  assert.equal(L.matches(q, "super q", "shortcuts"), true);
  assert.equal(L.matches(q, "close", "shortcuts"), true);
  assert.equal(L.matches(q, "ctrl", "shortcuts"), false);
  assert.equal(L.matches(q, "windows", "shortcuts"), false);
});

test("filtered keeps order", () => {
  assert.deepEqual(plain(L.filtered([fwd, du], "", "commands")).map((c) => c.name), ["Forward a port", "Biggest folders"]);
  assert.deepEqual(plain(L.filtered([fwd, du], "folders", "commands")).map((c) => c.name), ["Biggest folders"]);
  assert.deepEqual(plain(L.filtered(null, "x", "commands")), []);
});

test("grouped hides empty sections, keeps section order", () => {
  const items = [
    { section: "", keys: "Super + Space", combos: [["Super", "Space"]], action: "Launcher" },
    { section: "Windows", keys: "Super + Q", combos: [["Super", "Q"]], action: "Close" },
    { section: "Windows", keys: "Super + F", combos: [["Super", "F"]], action: "Fullscreen" },
  ];
  const all = plain(L.grouped(items, ["", "Windows", "Empty"], ""));
  assert.deepEqual(all.map((g) => [g.name, g.items.length]), [["", 1], ["Windows", 2]]);
  assert.deepEqual(plain(L.grouped(items, ["", "Windows", "Empty"], "close")).map((g) => g.name), ["Windows"]);
  assert.deepEqual(plain(L.grouped(items, ["", "Windows"], "nothing")), []);
});

test("grouped lists a section named twice once", () => {
  const items = [
    { section: "Apps", keys: "Super + T", combos: [["Super", "T"]], action: "Terminal" },
    { section: "Apps", keys: "Super + B", combos: [["Super", "B"]], action: "Browser" },
  ];
  assert.deepEqual(plain(L.grouped(items, ["Apps", "Other", "Apps"], "")).map((g) => [g.name, g.items.length]),
    [["Apps", 2]]);
});
