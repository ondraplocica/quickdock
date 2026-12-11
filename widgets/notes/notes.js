.pragma library
// Pure editing rules for the notes editor, kept out of QML so tests/js can run them under node.
// Positions are offsets into the note text (UTF-16 code units, as in a QML TextEdit). Lines end at "\n"; a "\r" right
// before it belongs to the line end, so CRLF text behaves like LF text.

// A list item: optional spaces or tabs, a marker (-, *, + or ASCII digits then . or )), at least one space or tab.
// The box after it is the same rule as OPEN_BOX in notes.py, so a box the dock can toggle is exactly a box the helper
// counts. Like the helper, it looks at single lines only: a box inside a code block still counts.
const ITEM = /^([ \t]*)([-*+]|[0-9]+[.)])([ \t]+)/;
const BOX = /^\[([ xX])\]/;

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

// The [ ], [x] or [X] of the list item on pos's line: { start, end (exclusive), replacement (the toggled box) }.
function checkboxOnLine(text, pos) {
    const l = lineAt(text, pos);
    if (!l) return null;
    const line = text.slice(l.start, l.end);
    const m = ITEM.exec(line);
    if (!m) return null;
    const b = BOX.exec(line.slice(m[0].length));
    if (!b) return null;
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
// marker and box: remove that range to end the list. null: a plain Enter. Line by line, like the box rule, so a list
// inside a code block continues too.
function enterAction(text, pos) {
    const l = lineAt(text, pos);
    if (!l || pos !== l.end) return null;
    const line = text.slice(l.start, l.end);
    const m = ITEM.exec(line);
    if (!m) return null;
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
// string has no backticks, so ```ls``` on one line is inline code), closed by a fence of the same character at least
// as long with nothing after it. [{ line (0-based, of the opening fence), from, to }]; text.slice(from, to) is the code
// without the line break before the closing fence. A fence that is never closed is not a block.
function codeBlocks(text) {
    const blocks = [];
    if (typeof text !== "string") return blocks;
    let open = null;
    let lineNo = 0;
    let start = 0;
    for (;;) {
        const nl = text.indexOf("\n", start);
        const lineEnd = nl < 0 ? text.length : nl;
        let line = text.slice(start, lineEnd);
        if (line.charAt(line.length - 1) === "\r") line = line.slice(0, -1);
        const f = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
        if (!open) {
            if (f && !(f[1].charAt(0) === "`" && f[2].indexOf("`") >= 0))
                open = { line: lineNo, fence: f[1], from: lineEnd + 1 };
        } else if (f && f[1].charAt(0) === open.fence.charAt(0) && f[1].length >= open.fence.length
                   && /^[ \t]*$/.test(f[2])) {
            let to = Math.max(open.from, start - 1);
            if (to > open.from && text.charAt(to - 1) === "\r") to--;
            blocks.push({ line: open.line, from: open.from, to: to });
            open = null;
        }
        if (nl < 0) return blocks;
        start = nl + 1;
        lineNo++;
    }
}

// The http(s) URL under pos (edges included), or "". A URL stops at whitespace, quotes, brackets and the characters
// a URL may not hold unescaped, and drops trailing punctuation: .,;:!?*_~ and a ) without its ( (Markdown links and
// prose in parentheses lose it, a Wikipedia "Foo_(bar)" keeps it).
function urlAt(text, pos) {
    const l = lineAt(text, pos);
    if (!l) return "";
    const line = text.slice(l.start, l.end);
    const re = /https?:\/\/[^\s<>"'`\[\]{}|\\^]+/g;
    let m;
    while ((m = re.exec(line)) !== null) {
        let url = m[0];
        for (;;) {
            const c = url.charAt(url.length - 1);
            if (".,;:!?*_~".indexOf(c) >= 0) url = url.slice(0, -1);
            else if (c === ")" && url.split("(").length < url.split(")").length) url = url.slice(0, -1);
            else break;
        }
        const s = l.start + m.index;
        if (url.length > url.indexOf("://") + 3 && s <= pos && pos <= s + url.length) return url;
    }
    return "";
}

// Pinned notes first, then the rest; each group newest first, ties by title ignoring case (the helper's list order).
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
