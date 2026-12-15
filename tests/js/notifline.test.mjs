// Run: node --test tests/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

const n = load("core/notifline.js");

// a Notify call as `busctl monitor --json=short` prints it, with a size x size RGBA picture hint
function notify(size, key = "image-data") {
    const bytes = Array.from({ length: size * size * 4 }, (_, i) => (i * 7) % 256);
    const hints = { urgency: { type: "y", data: 2 } };
    if (size) hints[key] = { type: "(iiibiiay)", data: [size, size, size * 4, true, 8, 4, bytes] };
    return JSON.stringify({ type: "method_call", member: "Notify", payload: { type: "susssasa{sv}i",
        data: ["KDE Connect", 0, "", "Incoming call", "Test caller", [], hints, -1] } });
}

test("a caller photo is dropped and the text survives", () => {
    const line = notify(512);
    assert.ok(line.length > 3e6);
    const s = n.slim(line);
    assert.ok(s.length < 1000);
    const d = JSON.parse(s).payload.data;
    assert.deepEqual([d[0], d[3], d[4]], ["KDE Connect", "Incoming call", "Test caller"]);
    assert.deepEqual(d[6]["image-data"].data.slice(0, 6), [512, 512, 2048, true, 8, 4]);
    assert.deepEqual(d[6]["image-data"].data[6], []);
    assert.equal(d[6].urgency.data, 2);
});

test("older hint names are dropped too", () => {
    for (const key of ["image_data", "icon_data"]) {
        const d = JSON.parse(n.slim(notify(256, key))).payload.data;
        assert.deepEqual(d[6][key].data[6], [], key);
    }
});

test("a line with no picture is unchanged", () => {
    const line = notify(0);
    assert.equal(n.slim(line), line);
});

test("a tiny icon is dropped as well", () => {
    const d = JSON.parse(n.slim(notify(4))).payload.data;
    assert.deepEqual(d[6]["image-data"].data, [4, 4, 16, true, 8, 4, []]);
});

test("a photo with no alpha channel is dropped", () => {
    const line = notify(64).replace(",true,8,4,[", ",false,8,3,[");
    const d = JSON.parse(n.slim(line)).payload.data;
    assert.deepEqual(d[6]["image-data"].data, [64, 64, 256, false, 8, 3, []]);
});

test("text with digits and commas is not touched", () => {
    const body = "[" + "1,2,3,".repeat(400) + "]";
    const line = JSON.stringify({ member: "Notify", payload: { data: ["app", 0, "", "s", body, [], {}, -1] } });
    assert.equal(JSON.parse(n.slim(line)).payload.data[4], body);
});

test("a line still too big after slimming is refused", () => {
    const line = JSON.stringify({ member: "Notify", payload: { data: ["app", 0, "", "s", "x".repeat(300000), [], {}, -1] } });
    assert.equal(n.slim(line), "");
});
