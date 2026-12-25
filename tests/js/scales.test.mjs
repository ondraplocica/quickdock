import test from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

const s = load("core/scales.js");
const plain = v => JSON.parse(JSON.stringify(v));

test("defaults and bounds", () => {
  assert.equal(s.scaleFor({}, "eDP-1"), 1);
  assert.equal(s.dropScaleFor({}, "eDP-1"), 1);
  assert.equal(s.scaleFor({ scale: 0.2 }, "eDP-1"), 0.5);
  assert.equal(s.scaleFor({ scale: 3 }, "eDP-1"), 1.6);
  assert.equal(s.dropScaleFor({ dropdownScale: 0.2 }, "eDP-1"), 0.5);
  assert.equal(s.dropScaleFor({ dropdownScale: 3 }, "eDP-1"), 1.8);
});

test("per-screen bar and dropdown scale overrides", () => {
  const cfg = {
    scale: 1,
    dropdownScale: 1,
    screens: {
      "eDP-1": { scale: 0.7 },
      "DP-1": { scale: 1.15, dropdownScale: 1.25 }
    }
  };
  assert.equal(s.scaleFor(cfg, "eDP-1"), 0.7);
  assert.equal(s.dropScaleFor(cfg, "eDP-1"), 1);
  assert.equal(s.scaleFor(cfg, "DP-1"), 1.15);
  assert.equal(s.dropScaleFor(cfg, "DP-1"), 1.25);
  assert.equal(s.scaleFor(cfg, "HDMI-A-1"), 1);
  assert.equal(s.dropScaleFor(cfg, "HDMI-A-1"), 1);
});

test("dropdown scale follows per-screen bar scale when global dropdownScale is unset", () => {
  const cfg = { scale: 1, screens: { "eDP-1": { scale: 0.75 } } };
  assert.equal(s.dropScaleFor(cfg, "eDP-1"), 0.75);
  assert.equal(s.dropScaleFor(cfg, "DP-1"), 1);
});

test("patchScreen merges and cleans up removed overrides", () => {
  let cfg = { scale: 1 };
  cfg = { ...cfg, screens: plain(s.patchScreen(cfg, "eDP-1", { scale: 0.75 })) };
  assert.deepEqual(cfg.screens, { "eDP-1": { scale: 0.75 } });
  assert.equal(s.hasOverride(cfg, "eDP-1", "scale"), true);
  assert.equal(s.hasOverride(cfg, "eDP-1", "dropdownScale"), false);

  cfg = { ...cfg, screens: plain(s.patchScreen(cfg, "eDP-1", { dropdownScale: 0.9 })) };
  assert.deepEqual(cfg.screens, { "eDP-1": { scale: 0.75, dropdownScale: 0.9 } });

  cfg = { ...cfg, screens: plain(s.patchScreen(cfg, "eDP-1", { scale: null, dropdownScale: null })) };
  assert.deepEqual(cfg.screens, {});
  assert.equal(s.hasOverride(cfg, "eDP-1"), false);
});

test("screenList orders connected screens first then saved disconnected ones", () => {
  const cfg = { screens: { "DP-2": { scale: 1.1 }, "eDP-1": { scale: 0.7 }, "HDMI-A-1": {} } };
  const rows = plain(s.screenList([{ name: "eDP-1", width: 1920, height: 1200 }, { name: "DP-1", width: 2560, height: 1440 }], cfg));
  assert.deepEqual(rows, [
    { name: "eDP-1", width: 1920, height: 1200, connected: true },
    { name: "DP-1", width: 2560, height: 1440, connected: true },
    { name: "DP-2", width: 0, height: 0, connected: false }
  ]);
});
