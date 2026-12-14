.pragma library

// The terminal widget's output and history, kept apart from the QML so node can test them (tests/js).

// the dropdown keeps this many lines, and cuts each line at this many characters
var MAX_LINES = 1000;
var MAX_LINE = 4000;

// One line as the dropdown shows it: no colour or other escape codes (TERM=dumb and NO_COLOR=1 stop most, not all), a
// line that a progress bar rewrote with \r shows its last state, no control characters but tabs, at most MAX_LINE
// characters.
function cleanLine(s) {
    let t = String(s)
        .replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)?/g, "")
        .replace(/\x1b\[[0-?]*[ -\/]*[@-~]/g, "")
        .replace(/\x1b[ -\/]*[0-~]/g, "");
    const parts = t.split("\r").filter(p => p !== "");
    t = parts.length ? parts[parts.length - 1] : "";
    t = t.replace(/[\x00-\x08\x0a-\x1f\x7f]/g, "");
    return t.length > MAX_LINE ? t.slice(0, MAX_LINE) + "…" : t;
}

// a new array: lines, then incoming cleaned, only the last MAX_LINES
function append(lines, incoming) {
    const add = incoming.length > MAX_LINES ? incoming.slice(incoming.length - MAX_LINES) : incoming;
    const out = lines.concat(add.map(cleanLine));
    return out.length > MAX_LINES ? out.slice(out.length - MAX_LINES) : out;
}

// ↑ (dir -1) and ↓ (dir +1) in the history, oldest first. index === history.length is the line being typed (draft),
// which comes back when ↓ leaves the newest entry.
function historyStep(history, index, draft, dir) {
    const n = history.length;
    const i = Math.max(0, Math.min(n, index + dir));
    return { index: i, text: i === n ? draft : history[i] };
}

// as in bash with ignorespace: a command that starts with a space stays out of the history
function shouldSave(cmd) {
    const s = String(cmd || "");
    return s.trim() !== "" && !/^\s/.test(s);
}

// the line under the output once the command ended: nothing when it worked
function status(code, stopped) {
    if (stopped) return "Stopped";
    return code === 0 ? "" : "exit " + code;
}
