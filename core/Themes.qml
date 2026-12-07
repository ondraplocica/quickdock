pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Themes: colours, and optionally a font and square corners. Every colour in the dock (core/Theme.qml for the bar, core/QsStyle.qml for dropdowns and the quick
// settings panel) is derived from the active palette here, so switching theme recolours everything live.
//
// dock.json:
//   "theme":        "auto" (default) | a preset id below | "user:<id>" (one of your own themes)
//   "customThemes": { "<id>": { "name": "My theme", "tint": 0.6, "colors": { "primary": "#…", … },
//                               "font": "Family" or ["First choice", "Fallback", …] (optional), "square": true (optional) } }
//   "accent":       optional override of the theme's primary colour ("" = follow the theme)
// "auto" uses the Material 3 palette DankMaterialShell generates from your wallpaper (read live from
// ~/.cache/DankMaterialShell/dms-colors.json) and falls back to the Lavender preset without DMS.
// Palette keys use the Material 3 names, plus "bar" (the base colour of the bar itself).
Singleton {
    id: t

    // the editable keys, in the order the theme editor shows them
    readonly property var keys: [
        { k: "primary",                   l: "Primary" },
        { k: "on_primary",                l: "Text on primary" },
        { k: "secondary",                 l: "Secondary" },
        { k: "bar",                       l: "Bar" },
        { k: "surface_container",         l: "Panel" },
        { k: "surface_container_high",    l: "Card" },
        { k: "surface_container_highest", l: "Track" },
        { k: "outline_variant",           l: "Outline" },
        { k: "on_surface",                l: "Text" },
        { k: "on_surface_variant",        l: "Dim text" }
    ]

    readonly property var presets: [
        { id: "lavender", name: "Lavender", tint: 1.0, colors: {
            primary: "#cba6f7", on_primary: "#1e1e2e", secondary: "#b4befe", bar: "#0d0d12",
            surface_container: "#211f26", surface_container_high: "#2b2930", surface_container_highest: "#36343b",
            outline_variant: "#49454f", on_surface: "#e6e1e9", on_surface_variant: "#cac4d0" } },
        { id: "graphite", name: "Graphite", tint: 0.25, colors: {
            primary: "#8ab4ff", on_primary: "#101218", secondary: "#a0b4d8", bar: "#0d0d12",
            surface_container: "#1c1d21", surface_container_high: "#25262b", surface_container_highest: "#2f3036",
            outline_variant: "#3a3b42", on_surface: "#f2f2f5", on_surface_variant: "#b4b6be" } },
        { id: "catppuccin", name: "Catppuccin Mocha", tint: 0.45, colors: {
            primary: "#cba6f7", on_primary: "#1e1e2e", secondary: "#89b4fa", bar: "#11111b",
            surface_container: "#181825", surface_container_high: "#1e1e2e", surface_container_highest: "#313244",
            outline_variant: "#45475a", on_surface: "#cdd6f4", on_surface_variant: "#a6adc8" } },
        { id: "nord", name: "Nord", tint: 0.3, colors: {
            primary: "#88c0d0", on_primary: "#2e3440", secondary: "#81a1c1", bar: "#242933",
            surface_container: "#2e3440", surface_container_high: "#3b4252", surface_container_highest: "#434c5e",
            outline_variant: "#4c566a", on_surface: "#eceff4", on_surface_variant: "#d8dee9" } },
        { id: "gruvbox", name: "Gruvbox", tint: 0.3, colors: {
            primary: "#fabd2f", on_primary: "#282828", secondary: "#83a598", bar: "#1d2021",
            surface_container: "#282828", surface_container_high: "#32302f", surface_container_highest: "#3c3836",
            outline_variant: "#504945", on_surface: "#ebdbb2", on_surface_variant: "#bdae93" } },
        { id: "tokyonight", name: "Tokyo Night", tint: 0.35, colors: {
            primary: "#7aa2f7", on_primary: "#1a1b26", secondary: "#bb9af7", bar: "#16161e",
            surface_container: "#1f2335", surface_container_high: "#24283b", surface_container_highest: "#292e42",
            outline_variant: "#3b4261", on_surface: "#c0caf5", on_surface_variant: "#a9b1d6" } },
        { id: "dracula", name: "Dracula", tint: 0.35, colors: {
            primary: "#bd93f9", on_primary: "#282a36", secondary: "#ff79c6", bar: "#1e1f29",
            surface_container: "#282a36", surface_container_high: "#343746", surface_container_highest: "#44475a",
            outline_variant: "#44475a", on_surface: "#f8f8f2", on_surface_variant: "#c3c6d4" } },
        { id: "rosepine", name: "Rosé Pine", tint: 0.4, colors: {
            primary: "#c4a7e7", on_primary: "#191724", secondary: "#ebbcba", bar: "#191724",
            surface_container: "#1f1d2e", surface_container_high: "#26233a", surface_container_highest: "#2a2837",
            outline_variant: "#403d52", on_surface: "#e0def4", on_surface_variant: "#908caa" } },
        { id: "everforest", name: "Everforest", tint: 0.3, colors: {
            primary: "#a7c080", on_primary: "#2d353b", secondary: "#83c092", bar: "#232a2e",
            surface_container: "#2d353b", surface_container_high: "#343f44", surface_container_highest: "#3d484d",
            outline_variant: "#475258", on_surface: "#d3c6aa", on_surface_variant: "#9da9a0" } },
        { id: "ember", name: "Ember", tint: 0.5, colors: {
            primary: "#ff9e64", on_primary: "#1f140f", secondary: "#f7768e", bar: "#120d0b",
            surface_container: "#1f1714", surface_container_high: "#2a201c", surface_container_highest: "#352925",
            outline_variant: "#4a3a33", on_surface: "#f3e6df", on_surface_variant: "#c9b5ab" } },
        // a whole look, not just colours: phosphor green on black, a monospace font, square corners
        { id: "terminal", name: "Terminal", tint: 0.2, square: true,
          font: ["JetBrains Mono", "JetBrainsMono Nerd Font", "Fira Code", "Source Code Pro", "Hack", "DejaVu Sans Mono"], colors: {
            primary: "#5af78e", on_primary: "#000000", secondary: "#3fc56f", bar: "#000000",
            surface_container: "#070b08", surface_container_high: "#0e1610", surface_container_highest: "#162119",
            outline_variant: "#1f4d2c", on_surface: "#b9f6c9", on_surface_variant: "#6fbf86" } }
    ]
    readonly property var fallback: presets[0]

    // ---- DankMaterialShell's live Material 3 palette (only used by "auto") ----
    property var m3: ({})
    readonly property bool dmsAvailable: Object.keys(m3).length > 0
    FileView {
        path: Quickshell.env("HOME") + "/.cache/DankMaterialShell/dms-colors.json"
        printErrors: false              // only exists with DankMaterialShell
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { const j = JSON.parse(text()); t.m3 = (j.colors && j.colors.dark) || ({}); } catch (e) { t.m3 = ({}); } }
        onLoadFailed: t.m3 = ({})
    }

    readonly property var custom: (Dock.cfg.customThemes && typeof Dock.cfg.customThemes === "object") ? Dock.cfg.customThemes : ({})
    readonly property string current: typeof Dock.cfg.theme === "string" && Dock.cfg.theme ? Dock.cfg.theme : "auto"

    function isHex(s) { return typeof s === "string" && /^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(s); }
    // a complete colour set: every key present and valid, missing ones from the fallback preset
    function complete(colors) {
        const out = {};
        keys.forEach(x => out[x.k] = isHex((colors || {})[x.k]) ? colors[x.k] : fallback.colors[x.k]);
        return out;
    }
    // a theme's "font" (one family or a list of choices) -> the first installed family; "monospace" when a list
    // names none of them, "" when the theme sets no font
    function fontList(f) {
        const l = Array.isArray(f) ? f : (typeof f === "string" ? [f] : []);
        return l.filter(x => typeof x === "string" && x.trim() !== "").slice(0, 8);
    }
    function pickFont(f) {
        const l = fontList(f);
        if (!l.length) return "";
        const have = Qt.fontFamilies();
        return l.find(x => have.indexOf(x) >= 0) || "monospace";
    }
    // id -> { id, name, tint, colors (complete), font (list), square, kind: "auto" | "preset" | "user" }
    function resolve(id) {
        if (!id || id === "auto") {
            if (!dmsAvailable) return { id: "auto", name: "Auto (" + fallback.name + ")", tint: fallback.tint, colors: complete(fallback.colors), kind: "auto" };
            const c = {};
            keys.forEach(x => { if (isHex(m3[x.k])) c[x.k] = m3[x.k]; });
            c.bar = "#0d0d12";            // DMS has no bar colour; keep the neutral near-black the dock always used
            return { id: "auto", name: "Material You", tint: 1.0, colors: complete(c), kind: "auto" };
        }
        if (id.indexOf("user:") === 0) {
            const u = custom[id.slice(5)];
            if (u && typeof u === "object")
                return { id: id, name: u.name || id.slice(5), tint: typeof u.tint === "number" ? u.tint : 1.0, colors: complete(u.colors),
                         font: fontList(u.font), square: u.square === true, kind: "user" };
        }
        const p = presets.find(x => x.id === id);
        if (p) return { id: p.id, name: p.name, tint: p.tint, colors: complete(p.colors), font: fontList(p.font), square: p.square === true, kind: "preset" };
        return resolve("auto");
    }

    readonly property var active: resolve(current)
    readonly property var palette: active.colors
    readonly property real tint: Math.max(0, Math.min(2, active.tint))
    readonly property string font: pickFont(active.font)          // "" = the dock's default font
    readonly property bool square: active.square === true
    function c(key) { return palette[key] || fallback.colors[key] || "#ff00ff"; }

    // helpers shared by Theme / QsStyle / the theme editor
    function withAlpha(col, a) { const q = Qt.color(col); return Qt.rgba(q.r, q.g, q.b, Math.max(0, Math.min(1, a))); }
    function mix(a0, b0, k) { const a = Qt.color(a0), b = Qt.color(b0); return Qt.rgba(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, 1); }
    function hex(col) {
        const q = Qt.color(col), h = v => ("0" + Math.round(v * 255).toString(16)).slice(-2);
        return "#" + h(q.r) + h(q.g) + h(q.b);
    }
    // a free id for a new user theme, from its name
    function newId(name) {
        let base = String(name || "theme").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "theme";
        let id = base, n = 2;
        while (custom[id]) id = base + "-" + n++;
        return id;
    }
}
