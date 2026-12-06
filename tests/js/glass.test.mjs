// Run: node --test tests/js
import { test } from "node:test";
import assert from "node:assert/strict";
import { load } from "./load.mjs";

const G = load("core/glass/glass.js");
const S = { wallpaperPath: "/w/main.png", wallpaperPathDark: "/w/dark.png", wallpaperPathLight: "/w/light.png",
            perModeWallpaper: false, perMonitorWallpaper: false, monitorWallpapers: {}, monitorWallpapersDark: {},
            monitorWallpaperFillModes: {} };
test("plain session", () => assert.equal(G.wallpaperFor(S, "DP-3", "", "/h"), "/w/main.png"));
test("override wins, ~ expands", () => assert.equal(G.wallpaperFor(S, "DP-3", "~/a.jpg", "/h"), "/h/a.jpg"));
test("no session", () => assert.equal(G.wallpaperFor(null, "DP-3", "", "/h"), ""));
test("per-mode uses the dark path", () =>
  assert.equal(G.wallpaperFor({ ...S, perModeWallpaper: true }, "DP-3", "", "/h"), "/w/dark.png"));
test("empty main path falls back to dark", () =>
  assert.equal(G.wallpaperFor({ ...S, wallpaperPath: "" }, "DP-3", "", "/h"), "/w/dark.png"));
test("per-monitor wallpaper", () => {
  const s = { ...S, perMonitorWallpaper: true, monitorWallpapers: { "DP-3": "/w/dp3.png" } };
  assert.equal(G.wallpaperFor(s, "DP-3", "", "/h"), "/w/dp3.png");
  assert.equal(G.wallpaperFor(s, "HDMI-A-1", "", "/h"), "/w/main.png");
});
test("per-monitor + per-mode", () => {
  const s = { ...S, perMonitorWallpaper: true, perModeWallpaper: true, monitorWallpapersDark: { "DP-3": "/w/d3.png" } };
  assert.equal(G.wallpaperFor(s, "DP-3", "", "/h"), "/w/d3.png");
});
test("non-Fill mode means none", () =>
  assert.equal(G.wallpaperFor({ ...S, monitorWallpaperFillModes: { "DP-3": "Fit" } }, "DP-3", "", "/h"), ""));
test("Fill mode is fine", () =>
  assert.equal(G.wallpaperFor({ ...S, monitorWallpaperFillModes: { "DP-3": "Fill" } }, "DP-3", "", "/h"), "/w/main.png"));
test("colour wallpaper means none", () =>
  assert.equal(G.wallpaperFor({ ...S, wallpaperPath: "#1e1e2e" }, "DP-3", "", "/h"), ""));
test("isDark", () => {
  assert.equal(G.isDark(0.07, 0.07, 0.09), true);
  assert.equal(G.isDark(0.95, 0.95, 0.97), false);
  assert.equal(G.isDark(0, 1, 0), false);
});
test("clamp01", () => {
  assert.equal(G.clamp01(undefined, 0.1), 0.1);
  assert.equal(G.clamp01("0.5", 0.1), 0.1);
  assert.equal(G.clamp01(NaN, 0.42), 0.42);
  assert.equal(G.clamp01(1.7, 0.1), 1);
  assert.equal(G.clamp01(-1, 0.1), 0);
  assert.equal(G.clamp01(0.3, 0.1), 0.3);
});
