.pragma library
// Pure decisions for the Glass look, kept out of QML so tests/js can run them under node.

// Absolute path of the wallpaper behind the dock on `screen`, or "" when there is none we can use.
// `session` is DankMaterialShell's parsed session.json (or null); `override` is dock.json's glassWallpaper.
function wallpaperFor(session, screen, override, home) {
    function abs(p) { return typeof p === "string" && p.charAt(0) === "/" ? p : ""; }
    if (typeof override === "string" && override !== "") {
        if (override.indexOf("~/") === 0) override = home + override.slice(1);
        return abs(override);
    }
    if (!session || typeof session !== "object") return "";
    // The bar crops the image like DMS's "Fill" mode; any other mode would not line up, so treat it as no wallpaper.
    const modes = session.monitorWallpaperFillModes;
    if (modes && typeof modes === "object" && modes[screen] !== undefined && modes[screen] !== "Fill") return "";
    const perMode = session.perModeWallpaper === true;
    if (session.perMonitorWallpaper === true) {
        const map = perMode ? session.monitorWallpapersDark : session.monitorWallpapers;
        const p = map && typeof map === "object" ? abs(map[screen]) : "";
        if (p) return p;
    }
    // Fall back to the other path only when the first is unset. A colour wallpaper ("#1e1e2e") is a choice, not a gap,
    // and abs() turns it into "".
    const first = perMode ? session.wallpaperPathDark : session.wallpaperPath;
    const other = perMode ? session.wallpaperPath : session.wallpaperPathDark;
    return abs(first ? first : other);
}

// Theme brightness from the bar colour (channels 0..1), by Rec. 709 luma.
function isDark(r, g, b) {
    return 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.5;
}

// A 0..1 setting from config: `def` unless it is a finite number.
function clamp01(v, def) {
    if (typeof v !== "number" || !isFinite(v)) return def;
    return Math.max(0, Math.min(1, v));
}

// Whether live glass can run safely, from `hyprctl getoption animations:enabled -j` (opt) and `hyprctl animations -j`
// (anims: [ [ { name, overridden, enabled, speed }, ... ], beziers ]). A closed window stays in Hyprland until its
// close animations end; with no close animation, a capture request that crosses the window's `closed` event on the
// socket is never created on Hyprland's side and ends the dock's Wayland connection later. So live glass needs
// animations on, and both the window close (windowsOut) and the fade out (fadeOut) animating. An entry that is not
// overridden inherits from its parent (windowsOut -> windows -> global, fadeOut -> fade -> global). Anything unreadable
// counts as not available.
function liveGlassAvailable(opt, anims) {
    if (!opt || typeof opt !== "object" || opt.int !== 1) return false;
    const list = Array.isArray(anims) && Array.isArray(anims[0]) ? anims[0] : null;
    if (!list) return false;
    const byName = {};
    for (const a of list) if (a && typeof a.name === "string") byName[a.name] = a;
    function animates(chain) {
        for (const n of chain) {
            const a = byName[n];
            if (!a || a.overridden !== true) continue;
            return a.enabled === true && typeof a.speed === "number" && a.speed > 0;
        }
        return false;
    }
    return animates(["windowsOut", "windows", "global"]) && animates(["fadeOut", "fade", "global"]);
}

// The answer of `hyprctl -j --batch "getoption animations:enabled; animations"`: the option object, then the animation
// list, one after the other. true / false from liveGlassAvailable, or null when the answer is not JSON at all (hyprctl
// timed out while Hyprland was busy): the caller keeps what it knew and asks again.
function parseLiveCheck(text) {
    if (typeof text !== "string") return null;
    const end = text.indexOf("}");
    if (end < 0) return null;
    try {
        return liveGlassAvailable(JSON.parse(text.slice(0, end + 1)), JSON.parse(text.slice(end + 1)));
    } catch (e) {
        return null;
    }
}
