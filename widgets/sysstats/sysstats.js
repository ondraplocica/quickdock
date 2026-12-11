.pragma library
// Memory levels for the sysstats tile, kept out of QML so tests/js can run them under node. Sizes are in kB, as
// /proc/meminfo gives them. Levels: 0 normal, 1 low (amber), 2 critical (red).
// Swap alone never raises a level: zram swap fills with cold pages and can stay full while the machine runs fine. Low
// RAM matters only while swap can no longer take the overflow (or there is no swap).

const FIELDS = { total: "MemTotal", available: "MemAvailable", cached: "Cached", buffers: "Buffers",
                 sreclaimable: "SReclaimable", swapTotal: "SwapTotal", swapFree: "SwapFree" };
const LOW_SWAP = 50;        // swap % used from which low RAM counts as low
const CRITICAL_SWAP = 80;   // ... and as critical
const MARGIN = 3;           // points a reading must be clear of a threshold before its level ends
const SAMPLES = 2;          // readings in a row before a level starts or ends
const QUIET_MS = 30 * 60 * 1000;

function parseMeminfo(text) {
    const m = {};
    for (const k of Object.keys(FIELDS)) {
        const r = new RegExp("^" + FIELDS[k] + ":\\s+(\\d+)", "m").exec(String(text || ""));
        m[k] = r ? parseInt(r[1], 10) : 0;
    }
    return m;
}

// used + cache + free = total; cache is the reclaimable part, never more than what is available
function breakdown(m) {
    const used = Math.max(0, m.total - m.available);
    const cache = Math.min(m.cached + m.buffers + m.sreclaimable, m.available);
    return { used: used, cache: cache, free: Math.max(0, m.total - used - cache) };
}

// the level a reading is at; `margin` moves every threshold that many points the safe way (for ending a level)
function levelAt(m, lowAt, criticalAt, margin) {
    if (!(m.total > 0)) return 0;
    const avail = 100 * m.available / m.total;
    const swapUsed = m.swapTotal > 0 ? 100 * (m.swapTotal - m.swapFree) / m.swapTotal : null;
    const swapFull = over => swapUsed === null || swapUsed > over - margin;
    if (avail < criticalAt + margin && swapFull(CRITICAL_SWAP)) return 2;
    if (avail < lowAt + margin && swapFull(LOW_SWAP)) return 1;
    return 0;
}

function rawLevel(m, lowAt, criticalAt) {
    return levelAt(m, lowAt, criticalAt, 0);
}

// state = { level, pending, count }: a higher level starts after SAMPLES readings at it; a level ends after SAMPLES
// readings that are MARGIN points clear of it
function nextState(state, m, lowAt, criticalAt) {
    const raw = levelAt(m, lowAt, criticalAt, 0);
    const held = levelAt(m, lowAt, criticalAt, MARGIN);
    const want = raw > state.level ? raw : (held < state.level ? held : state.level);
    if (want === state.level) return { level: state.level, pending: state.level, count: 0 };
    const count = want === state.pending ? state.count + 1 : 1;
    if (count >= SAMPLES) return { level: want, pending: want, count: 0 };
    return { level: state.level, pending: want, count: count };
}

// a notification when the level rises, unless this level (or a higher one) was notified in the last 30 minutes;
// warned = { level, time } of the last one, or null
function shouldNotify(prevLevel, level, warned, nowMs) {
    if (level < 1 || level <= prevLevel) return false;
    return !(warned && warned.level >= level && nowMs - warned.time < QUIET_MS);
}

// The last warning a tile of this dock sent. A `.pragma library` file has one copy per dock, so the tiles of all
// screens share it: the first one to see a new level claims the notification and the others find the claim here, even
// when their timers fire in the same moment. fromFile (sysstats-warned.json) carries it across restarts.
var sent = null;
function claim(prevLevel, level, fromFile, nowMs) {
    const last = !sent ? fromFile : (!fromFile || sent.time >= fromFile.time ? sent : fromFile);
    if (!shouldNotify(prevLevel, level, last, nowMs)) return false;
    sent = { level: level, time: nowMs };
    return true;
}
