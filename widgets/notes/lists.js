.pragma library

// Search and sections for the Commands and Shortcuts views (items as lists.py read gives them).

// the words of a query, lower case
function words(query) {
    return String(query || "").toLowerCase().split(/\s+/).filter(w => w !== "");
}

// the text a search looks in: a command's name, command and explanation; a shortcut's keys, keycaps and action
function haystack(item, kind) {
    if (kind === "shortcuts") {
        const caps = (item.combos || []).map(c => (c || []).join(" ")).join(" ");
        return [item.keys || "", caps, item.action || ""].join("\n").toLowerCase();
    }
    return [item.name || "", item.command || "", item.explanation || ""].join("\n").toLowerCase();
}

// every word of the query is somewhere in the item, in any case; an empty query matches everything
function matches(item, query, kind) {
    const h = haystack(item || {}, kind);
    return words(query).every(w => h.indexOf(w) >= 0);
}

function filtered(items, query, kind) {
    return Array.prototype.filter.call(items || [], it => matches(it, query, kind));
}

// [{ name, items }] in the order of `sections`, each with its matching shortcuts; sections with none are left out, and
// a heading used twice in the file gives one section
function grouped(items, sections, query) {
    const hits = filtered(items, query, "shortcuts");
    const out = [];
    const seen = new Set();
    for (const name of Array.prototype.slice.call(sections || [])) {
        if (seen.has(name)) continue;
        seen.add(name);
        const mine = hits.filter(it => (it.section || "") === name);
        if (mine.length > 0) out.push({ name: name, items: mine });
    }
    return out;
}
