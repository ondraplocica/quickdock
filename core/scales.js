.pragma library
// Per-screen bar and dropdown scale helpers, kept out of QML so tests/js can run them under node.

function clampBar(v) {
    if (typeof v !== "number" || !isFinite(v)) return 1;
    return Math.max(0.5, Math.min(1.6, v));
}

function clampDrop(v) {
    if (typeof v !== "number" || !isFinite(v)) return 1;
    return Math.max(0.5, Math.min(1.8, v));
}

function screenEntry(cfg, name) {
    const m = cfg && typeof cfg === "object" ? cfg.screens : null;
    if (!name || typeof name !== "string" || !m || typeof m !== "object" || Array.isArray(m)) return null;
    const e = m[name];
    return (e && typeof e === "object" && !Array.isArray(e)) ? e : null;
}

function scaleFor(cfg, name) {
    const e = screenEntry(cfg, name);
    if (e && typeof e.scale === "number" && isFinite(e.scale)) return clampBar(e.scale);
    return clampBar(cfg && typeof cfg.scale === "number" && isFinite(cfg.scale) ? cfg.scale : 1);
}

function dropScaleFor(cfg, name) {
    const e = screenEntry(cfg, name);
    if (e && typeof e.dropdownScale === "number" && isFinite(e.dropdownScale)) return clampDrop(e.dropdownScale);
    if (cfg && typeof cfg.dropdownScale === "number" && isFinite(cfg.dropdownScale)) return clampDrop(cfg.dropdownScale);
    return scaleFor(cfg, name);
}

function hasOverride(cfg, name, key) {
    const e = screenEntry(cfg, name);
    if (!e) return false;
    if (key) return typeof e[key] === "number" && isFinite(e[key]);
    return (typeof e.scale === "number" && isFinite(e.scale))
        || (typeof e.dropdownScale === "number" && isFinite(e.dropdownScale));
}

// Merge `patch` into `cfg.screens[name]`; keys set to null/undefined are removed, and empty screen entries are dropped.
function patchScreen(cfg, name, patch) {
    const out = {};
    const src = cfg && typeof cfg === "object" && cfg.screens && typeof cfg.screens === "object" && !Array.isArray(cfg.screens)
        ? cfg.screens : {};
    for (const k in src) {
        if (src[k] && typeof src[k] === "object" && !Array.isArray(src[k])) out[k] = Object.assign({}, src[k]);
    }
    if (!name || typeof name !== "string") return out;
    const cur = Object.assign({}, out[name] || {}, patch || {});
    for (const k in cur) {
        if (cur[k] === undefined || cur[k] === null) delete cur[k];
    }
    if (Object.keys(cur).length) out[name] = cur; else delete out[name];
    return out;
}

// Connected screens first (in compositor order), followed by saved disconnected screens from `cfg.screens`.
function screenList(connected, cfg) {
    const seen = {};
    const rows = [];
    (connected || []).forEach(s => {
        if (!s || !s.name || seen[s.name]) return;
        seen[s.name] = true;
        rows.push({ name: s.name, width: s.width || 0, height: s.height || 0, connected: true });
    });
    const m = cfg && typeof cfg === "object" && cfg.screens && typeof cfg.screens === "object" && !Array.isArray(cfg.screens)
        ? cfg.screens : {};
    Object.keys(m).sort().forEach(name => {
        if (seen[name] || !hasOverride(cfg, name)) return;
        seen[name] = true;
        rows.push({ name: name, width: 0, height: 0, connected: false });
    });
    return rows;
}
