.pragma library
// Pure editing rules for the notes editor, kept out of QML so tests/js can run them under node.
// Positions are offsets into the note text (UTF-16 code units, as in a QML TextEdit). Lines end at "\n"; a "\r" right
// before it belongs to the line end, so CRLF text behaves like LF text.

// A list item: optional spaces or tabs, a marker (-, *, + or ASCII digits then . or )), at least one space or tab.
// The box after it, and the rule that a box inside a fenced code block is not a box, are the same as in notes.py's
// open count, so a box the dock can toggle is exactly a box the helper counts.
const ITEM = /^([ \t]*)([-*+]|[0-9]+[.)])([ \t]+)/;
const BOX = /^\[([ xX])\]/;
// A thematic break such as "* * *" or "- - -" looks like a list item but is a line across the page.
const RULE = /^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$/;
// Dropped from the end of a URL: sentence punctuation, Markdown emphasis, closing quotes and an ellipsis.
const URL_TRIM = ".,;:!?*_~\u201c\u201d\u2019\u00bb\u2026";

// Start and end of the line holding pos (end exclusive, before a "\r\n"), or null when pos is outside the text.
function lineAt(text, pos) {
    if (typeof text !== "string" || typeof pos !== "number" || !(pos >= 0 && pos <= text.length)) return null;
    pos = Math.floor(pos);
    const start = pos > 0 ? text.lastIndexOf("\n", pos - 1) + 1 : 0;
    let end = text.indexOf("\n", pos);
    if (end < 0) end = text.length;
    else if (end > start && text.charAt(end - 1) === "\r") end--;
    return { start: start, end: end };
}

// The fence that starts the line [start, end), or null: up to 3 spaces, then 3 or more backticks (96) or tildes (126).
// { ch, len, after } with `after` just past the fence characters.
function fenceOn(text, start, end) {
    let i = start;
    while (i < end && i - start < 3 && text.charCodeAt(i) === 32) i++;
    const c = text.charCodeAt(i);
    if (i >= end || (c !== 96 && c !== 126)) return null;
    let j = i + 1;
    while (j < end && text.charCodeAt(j) === c) j++;
    return j - i >= 3 ? { ch: c, len: j - i, after: j } : null;
}

// Whether fence f, on a line ending at `end`, closes the open fence: the same character, at least as long, then only
// spaces or tabs.
function closes(text, open, f, end) {
    if (f === null || f.ch !== open.ch || f.len < open.len) return false;
    for (let i = f.after; i < end; i++) {
        const c = text.charCodeAt(i);
        if (c !== 32 && c !== 9) return false;
    }
    return true;
}

// Tracks fenced code blocks by CommonMark's rules (see codeBlocks) over the lines that start before `stop`.
// { blocks: the closed blocks, open: the fence still open after those lines, or null }. Only lines holding ``` or ~~~
// can be fences, so it jumps from one such line to the next with indexOf and never walks the lines in between.
function scanFences(text, stop) {
    const blocks = [];
    let open = null;
    let lineNo = 0;
    let counted = 0;
    let ticks = text.indexOf("```");
    let tildes = text.indexOf("~~~");
    while (ticks >= 0 || tildes >= 0) {
        const p = tildes < 0 || (ticks >= 0 && ticks < tildes) ? ticks : tildes;
        const start = p > 0 ? text.lastIndexOf("\n", p - 1) + 1 : 0;
        if (start >= stop) break;
        const nl = text.indexOf("\n", p);
        let end = nl < 0 ? text.length : nl;
        if (nl >= 0 && end > start && text.charCodeAt(end - 1) === 13) end--;
        const f = p - start <= 3 ? fenceOn(text, start, end) : null;
        if (f !== null && open === null) {
            // A backtick fence's info string holds no backtick: ```ls``` on one line is inline code.
            if (f.ch !== 96 || text.slice(f.after, end).indexOf("`") < 0) {
                for (let i = text.indexOf("\n", counted); i >= 0 && i < start; i = text.indexOf("\n", i + 1)) lineNo++;
                counted = start;
                open = { ch: f.ch, len: f.len, line: lineNo, from: nl < 0 ? text.length : nl + 1 };
            }
        } else if (f !== null && closes(text, open, f, end)) {
            let to = Math.max(open.from, start - 1);
            if (to > open.from && text.charCodeAt(to - 1) === 13) to--;
            blocks.push({ line: open.line, from: open.from, to: to });
            open = null;
        }
        if (nl < 0) break;
        if (ticks >= 0 && ticks < nl) ticks = text.indexOf("```", nl);
        if (tildes >= 0 && tildes < nl) tildes = text.indexOf("~~~", nl);
    }
    return { blocks: blocks, open: open };
}

// Whether pos's line is code inside a fenced block (the fence lines themselves are not). A fence that is never closed
// runs to the end of the text, as while typing a new block. Walks the text only up to pos's line.
function inFence(text, pos) {
    const l = lineAt(text, pos);
    if (!l) return false;
    const open = scanFences(text, l.start).open;
    return open !== null && !closes(text, open, fenceOn(text, l.start, l.end), l.end);
}

// The [ ], [x] or [X] of the list item on pos's line: { start, end (exclusive), replacement (the toggled box) }.
function checkboxOnLine(text, pos) {
    const l = lineAt(text, pos);
    if (!l) return null;
    const line = text.slice(l.start, l.end);
    const m = ITEM.exec(line);
    if (!m) return null;
    const b = BOX.exec(line.slice(m[0].length));
    if (!b || inFence(text, pos)) return null;
    const start = l.start + m[0].length;
    return { start: start, end: start + 3, replacement: b[1] === " " ? "[x]" : "[ ]" };
}

// The box when pos is on it, edges included: positionAt() gives the nearer edge of the clicked character.
function checkboxHit(text, pos) {
    const b = checkboxOnLine(text, pos);
    return b && b.start <= pos && pos <= b.end ? b : null;
}

// A decimal string plus one, kept exact and as wide as before: "3" -> "4", "09" -> "10", "99" -> "100".
function increment(digits) {
    let i = digits.length - 1;
    while (i >= 0 && digits.charAt(i) === "9") i--;
    if (i < 0) return "1" + digits.replace(/9/g, "0");
    return digits.slice(0, i) + String(Number(digits.charAt(i)) + 1) + digits.slice(i + 1).replace(/9/g, "0");
}

// Enter at the end of a list item. { kind: "insert", text } starts the next item with the same indent, marker and
// spacing (a number counts up, a box starts unticked); { kind: "end", start, end } is an item with nothing after its
// marker and box: remove that range to end the list. null: a plain Enter, also on a thematic break and in code.
function enterAction(text, pos) {
    const l = lineAt(text, pos);
    if (!l || pos !== l.end) return null;
    const line = text.slice(l.start, l.end);
    const m = ITEM.exec(line);
    if (!m || RULE.test(line) || inFence(text, pos)) return null;
    let rest = line.slice(m[0].length);
    let marker = m[2];
    const num = /^([0-9]+)([.)])$/.exec(marker);
    if (num) marker = increment(num[1]) + num[2];
    let next = m[1] + marker + m[3];
    if (BOX.test(rest)) {
        rest = rest.slice(3);
        const gap = /^[ \t]*/.exec(rest)[0];
        next += "[ ]" + (gap || " ");
    }
    if (/^[ \t]*$/.test(rest)) return { kind: "end", start: l.start, end: l.end };
    return { kind: "insert", text: "\n" + next };
}

// Fenced code blocks: an opening fence of 3+ backticks or tildes (up to 3 spaces indent; a backtick fence's info
// string has no backticks), closed by a fence of the same character at least as long with nothing after it.
// [{ line (0-based, of the opening fence), from, to }]; text.slice(from, to) is the code without the line break before
// the closing fence. A fence that is never closed gets no block here (no Copy button), though inFence counts it.
function codeBlocks(text) {
    return typeof text === "string" ? scanFences(text, text.length + 1).blocks : [];
}

// The http(s) URL under pos (edges included), or "", with the scheme in lower case for xdg-open. It starts at a word
// boundary and stops at whitespace, quotes, brackets and the characters a URL may not hold unescaped. Trailing
// URL_TRIM characters go, and so does a ) without its ( (Markdown links and prose in parentheses lose it, a Wikipedia
// "Foo_(bar)" keeps it).
function urlAt(text, pos) {
    const l = lineAt(text, pos);
    if (!l) return "";
    const line = text.slice(l.start, l.end);
    const re = /\bhttps?:\/\/[^\s<>"'`\[\]{}|\\^]+/gi;
    let m;
    while ((m = re.exec(line)) !== null) {
        const u = m[0];
        const host = u.indexOf("/") + 2;
        let opened = 0, closed = 0;
        for (let i = host; i < u.length; i++) {
            const c = u.charCodeAt(i);
            if (c === 40) opened++;
            else if (c === 41) closed++;
        }
        let end = u.length;
        for (; end > host; end--) {
            const c = u.charAt(end - 1);
            if (c === ")" && closed > opened) closed--;
            else if (URL_TRIM.indexOf(c) < 0) break;
        }
        const s = l.start + m.index;
        if (end > host && s <= pos && pos <= s + end) return u.slice(0, host).toLowerCase() + u.slice(host, end);
    }
    return "";
}

// Pinned notes first, then the rest; each group newest first, ties by title ignoring case, then by exact title.
// Returns a new array; titles in `pinned` with no note are ignored.
function sortNotes(notes, pinned) {
    const pin = {};
    if (pinned) for (let i = 0; i < pinned.length; i++) pin["t:" + pinned[i]] = true;
    function key(n) {
        return { pinned: pin["t:" + n.title] === true, mtime: typeof n.mtime === "number" ? n.mtime : 0,
                 title: String(n.title) };
    }
    return (notes || []).map(function (n) { return { note: n, key: key(n) }; }).sort(function (a, b) {
        const x = a.key, y = b.key;
        if (x.pinned !== y.pinned) return x.pinned ? -1 : 1;
        if (x.mtime !== y.mtime) return y.mtime - x.mtime;
        const xl = x.title.toLowerCase(), yl = y.title.toLowerCase();
        if (xl !== yl) return xl < yl ? -1 : 1;
        return x.title < y.title ? -1 : x.title > y.title ? 1 : 0;
    }).map(function (e) { return e.note; });
}

// Invisible or direction-changing characters a title must not hide (notes.py INVISIBLE): zero-width space and
// non-joiner, LRM, RLM, BOM, line and paragraph separators, bidi embeddings, overrides and isolates.
const INVISIBLE = "\u200b\u200c\u200e\u200f\ufeff\u2028\u2029\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069";

// The title `notes.py new` makes of t (safe_title there; keep the two alike): / \, control characters, lone surrogates
// and invisible characters become -; no leading dots or surrounding spaces; at most 120 characters and 200 bytes as
// UTF-8; empty becomes Untitled.
function safeTitle(t) {
    let s = "";
    for (const c of String(t)) {
        const n = c.codePointAt(0);
        const bad = c === "/" || c === "\\" || n < 0x20 || (n >= 0x7f && n < 0xa0)
            || (n >= 0xd800 && n < 0xe000) || INVISIBLE.indexOf(c) >= 0;
        s += bad ? "-" : c;
    }
    for (;;) {
        const u = s.trim().replace(/^\.+/, "");
        if (u === s) break;
        s = u;
    }
    const cps = Array.from(s).slice(0, 120);
    let bytes = 0;
    for (const c of cps) bytes += utf8Length(c);
    while (bytes > 200) bytes -= utf8Length(cps.pop());
    return cps.join("").replace(/\s+$/, "") || "Untitled";
}

function utf8Length(c) {
    const n = c.codePointAt(0);
    return n < 0x80 ? 1 : n < 0x800 ? 2 : n < 0x10000 ? 3 : 4;
}
