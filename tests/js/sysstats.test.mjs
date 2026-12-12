// Run: node --test tests/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

const s = load("widgets/sysstats/sysstats.js");
// objects made in the vm context have another Object.prototype: compare plain copies
const plain = v => JSON.parse(JSON.stringify(v));
// total 1000 kB, `avail` % available; swap 1000 kB with `swapUsed` % used, or no swap for null
const mem = (avail, swapUsed) => ({
    total: 1000, available: avail * 10, cached: 0, buffers: 0, sreclaimable: 0,
    swapTotal: swapUsed === null ? 0 : 1000, swapFree: swapUsed === null ? 0 : 1000 - swapUsed * 10,
});

test("parse and breakdown add up", () => {
    const m = s.parseMeminfo("MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 300 kB\nBuffers: 20 kB\n" +
        "Cached: 150 kB\nSReclaimable: 30 kB\nSwapTotal: 800 kB\nSwapFree: 0 kB\n");
    assert.deepEqual(plain(m), { total: 1000, available: 300, cached: 150, buffers: 20, sreclaimable: 30,
                                 swapTotal: 800, swapFree: 0 });
    assert.deepEqual(plain(s.breakdown(m)), { used: 700, cache: 200, free: 100 });
});
test("cache never takes more than what is available", () => {
    const m = s.parseMeminfo("MemTotal: 1000 kB\nMemAvailable: 100 kB\nBuffers: 50 kB\nCached: 400 kB\n" +
        "SReclaimable: 50 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n");
    assert.deepEqual(plain(s.breakdown(m)), { used: 900, cache: 100, free: 0 });
});
test("a missing field reads as 0", () => {
    assert.equal(s.parseMeminfo("MemTotal: 5 kB\n").swapTotal, 0);
});
test("swap alone never warns", () => {
    assert.equal(s.rawLevel(mem(40, 100), 15, 10), 0);
});
test("low needs swap over half used, or none", () => {
    assert.equal(s.rawLevel(mem(14, 60), 15, 10), 1);
    assert.equal(s.rawLevel(mem(14, 40), 15, 10), 0);
    assert.equal(s.rawLevel(mem(14, null), 15, 10), 1);
});
test("critical needs swap over 80 % used, or none", () => {
    assert.equal(s.rawLevel(mem(9, 85), 15, 10), 2);
    assert.equal(s.rawLevel(mem(9, 70), 15, 10), 1);
    assert.equal(s.rawLevel(mem(9, null), 15, 10), 2);
});
test("no reading yet is level 0", () => {
    assert.equal(s.rawLevel(s.parseMeminfo(""), 15, 10), 0);
});
test("a level starts after 2 samples and ends 3 points clear for 2 samples", () => {
    let st = { level: 0, pending: 0, count: 0 };
    st = s.nextState(st, mem(14, 60), 15, 10); assert.equal(st.level, 0);
    st = s.nextState(st, mem(14, 60), 15, 10); assert.equal(st.level, 1);
    st = s.nextState(st, mem(16, 60), 15, 10); assert.equal(st.level, 1);   // clear by 1 point only
    st = s.nextState(st, mem(18, 60), 15, 10); assert.equal(st.level, 1);   // 3 clear, first sample
    st = s.nextState(st, mem(18, 60), 15, 10); assert.equal(st.level, 0);
});
test("one sample of a level doesn't start it", () => {
    let st = { level: 0, pending: 0, count: 0 };
    st = s.nextState(st, mem(9, 90), 15, 10);
    st = s.nextState(st, mem(40, 90), 15, 10);
    st = s.nextState(st, mem(9, 90), 15, 10);
    assert.equal(st.level, 0);
    st = s.nextState(st, mem(9, 90), 15, 10);
    assert.equal(st.level, 2);
});
test("critical eases to low only 3 points above the critical threshold", () => {
    let st = { level: 2, pending: 0, count: 0 };
    st = s.nextState(st, mem(12, 90), 15, 10); assert.equal(st.level, 2);
    st = s.nextState(st, mem(12, 90), 15, 10); assert.equal(st.level, 2);
    st = s.nextState(st, mem(13, 90), 15, 10); assert.equal(st.level, 2);
    st = s.nextState(st, mem(13, 90), 15, 10); assert.equal(st.level, 1);
});
test("the swap side ends a level too, once swap frees up", () => {
    let st = { level: 1, pending: 0, count: 0 };
    st = s.nextState(st, mem(10, 20), 15, 10);
    st = s.nextState(st, mem(10, 20), 15, 10);
    assert.equal(st.level, 0);
});
test("notify on the way up, once per level in 30 minutes", () => {
    const t = 1_000_000_000;
    assert.equal(s.shouldNotify(0, 1, null, t), true);
    assert.equal(s.shouldNotify(1, 2, { level: 1, time: t }, t + 1000), true);
    assert.equal(s.shouldNotify(1, 1, null, t), false);
    assert.equal(s.shouldNotify(2, 1, null, t), false);
    assert.equal(s.shouldNotify(0, 1, { level: 1, time: t }, t + 29 * 60e3), false);
    assert.equal(s.shouldNotify(0, 1, { level: 2, time: t }, t + 29 * 60e3), false);
    assert.equal(s.shouldNotify(0, 1, { level: 1, time: t }, t + 31 * 60e3), true);
});
test("the tiles of one dock share one claim per level", () => {
    const d = load("widgets/sysstats/sysstats.js"), t = 1_000_000_000;
    assert.equal(d.claim(0, 1, null, t), true);
    assert.equal(d.claim(0, 1, null, t), false);                                // the other screen's tile
    assert.equal(d.claim(1, 2, { level: 1, time: t }, t + 1000), true);
    assert.equal(d.claim(1, 2, { level: 1, time: t }, t + 1000), false);        // the file is behind the dock
    assert.equal(d.claim(0, 1, { level: 2, time: t + 1000 }, t + 1000 + 29 * 60e3), false);
    assert.equal(d.claim(0, 1, { level: 2, time: t + 1000 }, t + 1000 + 31 * 60e3), true);
});
test("after a restart the file holds the claim", () => {
    const d = load("widgets/sysstats/sysstats.js"), t = 1_000_000_000;
    assert.equal(d.claim(0, 2, { level: 2, time: t }, t + 60e3), false);
});
test("readings at a higher level count towards a lower one", () => {
    // available alternates around criticalAt with swap full: below lowAt the whole time, so low after 2 samples
    let st = { level: 0, pending: 0, count: 0 };
    for (let i = 0; i < 4; i++) st = s.nextState(st, mem(i % 2 ? 10.2 : 9.8, 85), 15, 10);
    assert.equal(st.level, 1);
});
test("readings clear of every level count towards easing to a lower one", () => {
    // coming down from critical, available alternates between "still low" and "clear": never critical again
    let st = { level: 2, pending: 2, count: 0 };
    for (let i = 0; i < 4; i++) st = s.nextState(st, mem(i % 2 ? 18.5 : 13.5, 85), 15, 10);
    assert.equal(st.level, 1);
    for (let i = 0; i < 6; i++) st = s.nextState(st, mem(i % 2 ? 18.5 : 13.5, 85), 15, 10);
    assert.equal(st.level, 1);                                  // 13.5 is not 3 points clear of low
});
test("a program names an app only when it is the app's own and no other entry has it", () => {
    const e = (id, ...command) => ({ id: id, command: command });
    const entries = [e("org.example.Editor", "/usr/bin/editor", "%F"), e("tool", "sh", "-c", "tool"),
                     e("browser", "browser"), e("browser-app", "browser", "--app=x"), e("script", "python3", "x.py")];
    assert.equal(s.entryForProgram(entries, "/usr/bin/editor").id, "org.example.Editor");
    assert.equal(s.entryForProgram(entries, "editor").id, "org.example.Editor");
    assert.equal(s.entryForProgram(entries, "/bin/sh"), null);            // a shell runs anything
    assert.equal(s.entryForProgram(entries, "/usr/bin/python3"), null);   // so does an interpreter
    assert.equal(s.entryForProgram(entries, "/usr/bin/python3.13"), null);
    for (const runner of ["prime-run", "gamemoderun", "electron", "electron33", "node22", "java21", "bwrap", "firejail"])
        assert.equal(s.entryForProgram(entries.concat([e("one", runner, "app")]), runner), null, runner);
    assert.equal(s.entryForProgram(entries, "browser"), null);            // two entries start it
    assert.equal(s.entryForProgram(entries, "/usr/bin/other"), null);
    assert.equal(s.entryForProgram(entries, ""), null);
});
