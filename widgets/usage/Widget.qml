import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"

// Claude, Codex and Antigravity limits in one tile: a ring per service, one tab per service in the dropdown.
// widgetConfig.usage = { claude, codex, antigravity: false hides one; tile: "rings" | "percent" | "highest",
//   icons: { codex: "~/icons/codex.svg" } replaces a logo with your own picture }
// Data: the helper scripts of the separate widgets (your own copy of a widget wins, as on the dock), brought into one
// shape: { ok, stale, plan, note, used, groups: [{ title, rows: [{ label, used, reset }] }] }.
Tile {
    id: w
    implicitWidth: row.implicitWidth + 24
    readonly property var names: ({ claude: "Claude", codex: "Codex", antigravity: "Antigravity" })
    readonly property var shown: ["claude", "codex", "antigravity"].filter(s => (config || {})[s] !== false)
    function logo(s) {
        const own = ((config || {}).icons || {})[s];
        return own ? "file://" + own.replace(/^~(?=\/)/, Quickshell.env("HOME")) : "../" + s + "/" + s + ".svg";
    }
    readonly property string look: (config || {}).tile || "rings"
    property var data_: ({})                 // service -> its reading
    property var claudeRaw: ({})             // cost and token totals
    function read(s) { return data_[s] || ({ ok: false, stale: true, plan: "", note: "", used: 0, groups: [] }); }
    readonly property string highest: shown.reduce((a, b) => a && read(a).used >= read(b).used ? a : b, "")
    readonly property var onTile: look === "highest" ? (highest ? [highest] : []) : shown

    property string picked: ""
    readonly property string tab: shown.indexOf(picked) >= 0 ? picked : (shown[0] || "")
    readonly property var cur: read(tab)

    function toggle() { pop.open = !pop.open; }
    onClicked: toggle()
    function tint(v) { return v > 85 ? Theme.bad : (v > 60 ? Theme.warn : Theme.accent); }
    function until(ms) {
        if (!ms) return "";
        const m = Math.max(0, Math.round((ms - Date.now()) / 60000)), dd = Math.floor(m / 1440), h = Math.floor(m % 1440 / 60);
        return "resets in " + (dd ? dd + "d " : "") + (h ? h + "h " : "") + (m % 60) + "m";
    }
    function ago(ts) {
        const s = Math.max(0, Date.now() / 1000 - (ts || 0));
        return s < 5400 ? Math.round(s / 60) + " min ago" : (s < 129600 ? Math.round(s / 3600) + " h ago" : Math.round(s / 86400) + " d ago");
    }
    function tok(n) { return n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : (n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : (n >= 1e3 ? Math.round(n / 1e3) + "k" : n)); }
    function script(id, file) { return UserWidgets.has(id) ? UserWidgets.dir + "/" + id + "/" + file : Dock.repoDir + "/widgets/" + id + "/" + file; }
    function put(s, r) {
        const all = r.groups.reduce((a, g) => a.concat(g.rows), []);
        // the ring: the fullest 5-hour window, as that is the one you run into; without one, the fullest of all
        const five = all.filter(x => x.five), pool = five.length ? five : all;
        r.used = pool.length ? Math.max.apply(null, pool.map(x => x.used)) : 0;
        const o = Object.assign({}, data_); o[s] = r; data_ = o;
    }

    function parseClaude(text) {
        const o = {};
        text.trim().split("\n").forEach(l => { const i = l.indexOf("="); if (i > 0) o[l.slice(0, i)] = l.slice(i + 1); });
        claudeRaw = o;
        const ok = o.FIVE_HOUR_UTIL !== undefined;
        put("claude", { ok: ok, stale: !ok, plan: o.SUBSCRIPTION_TYPE || "", note: "", groups: !ok ? [] : [{ title: "", rows: [
            { label: "5-hour", five: true, used: parseFloat(o.FIVE_HOUR_UTIL || 0), reset: Date.parse(o.FIVE_HOUR_RESET || "") || 0 },
            { label: "Weekly", used: parseFloat(o.SEVEN_DAY_UTIL || 0), reset: Date.parse(o.SEVEN_DAY_RESET || "") || 0 }] }] });
    }
    function parseCodex(text) {
        const d = JSON.parse(text), ok = d.ok === true, stale = !ok || Date.now() / 1000 - (d.ts || 0) > 5400;
        // a window past its reset is back to 0: the recorded number is from before it
        put("codex", { ok: ok, stale: stale, plan: d.plan || "", note: ok && stale ? "Last reading " + ago(d.ts) : "",
            groups: [{ title: "", rows: (d.windows || []).map(x => ({ label: x.label, five: x.minutes === 300, used: x.expired ? 0 : x.used, reset: x.expired ? 0 : x.resets_at * 1000 })) }] });
    }
    function parseAntigravity(text) {
        const d = JSON.parse(text), ok = d.ok === true, stale = d.stale !== false;
        put("antigravity", { ok: ok, stale: stale, plan: "", note: ok && stale ? "Last reading " + ago(d.ts) : "",
            groups: (d.groups || []).map(g => ({ title: g.displayName, rows: (g.buckets || []).map(b => ({
                label: b.window === "5h" ? "5-hour" : (b.window === "weekly" ? "Weekly" : b.window), five: b.window === "5h",
                used: 100 * (1 - (b.remainingFraction || 0)), reset: Date.parse(b.resetTime || "") || 0 })) })) });
    }

    component Source: Item {
        id: src
        property string service
        property var command
        property int every: 60000
        property var parse
        Timer { interval: src.every; repeat: true; triggeredOnStart: true; running: UserWidgets.settled && w.shown.indexOf(src.service) >= 0
            onTriggered: if (!proc.running) proc.running = true }
        Process { id: proc; command: src.command
            stdout: StdioCollector { onStreamFinished: { try { src.parse(text); } catch (e) { console.warn("usage:", src.service, e); } } } }
    }
    Source { service: "claude"; every: 120000; command: ["bash", w.script("claude", "get-claude-usage")]; parse: t => w.parseClaude(t) }
    Source { service: "codex"; command: ["python3", "-I", w.script("codex", "codex-limits.py")]; parse: t => w.parseCodex(t) }
    Source { service: "antigravity"; command: ["python3", "-I", w.script("antigravity", "agy-quota.py")]; parse: t => w.parseAntigravity(t) }

    Row {
        id: row
        anchors.centerIn: parent; spacing: 10
        Repeater {
            model: w.onTile
            delegate: Row {
                id: one
                required property string modelData
                readonly property var r: w.read(modelData)
                spacing: 6; opacity: r.stale ? 0.55 : 1
                Item { width: 30; height: 30; anchors.verticalCenter: parent.verticalCenter
                    Ring { anchors.fill: parent; size: 30; thickness: 3.5; value: one.r.used / 100; fill: w.tint(one.r.used) }
                    Image { anchors.centerIn: parent; width: 17; height: 17; fillMode: Image.PreserveAspectFit; source: w.logo(one.modelData); sourceSize: Qt.size(68, 68); smooth: true; mipmap: true } }
                Text { anchors.verticalCenter: parent.verticalCenter; visible: w.look !== "rings"; text: one.r.ok ? Math.round(one.r.used) + "%" : "--"
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Bold }
            }
        }
        Icon { visible: w.shown.length === 0; anchors.verticalCenter: parent.verticalCenter; name: "data_usage"; size: 22; color: Theme.textDim }
    }

    Popover {
        id: pop
        target: w
        panelWidth: 360
        panelHeight: card.implicitHeight + 32
        Column {
            id: card
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
            spacing: 14
            Segmented { visible: w.shown.length > 1; itemWidth: (card.width - spacing * (w.shown.length - 1)) / Math.max(1, w.shown.length)
                options: w.shown.map(s => ({ l: w.names[s], v: s })); current: w.tab; onPicked: v => w.picked = v }
            Row { spacing: 8
                visible: w.shown.length === 1 || w.cur.plan !== "" || w.cur.note !== ""
                Text { visible: w.shown.length === 1; text: w.names[w.tab] || ""; color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                Rectangle { visible: w.cur.plan !== ""; height: 20; width: pl.implicitWidth + 14; radius: 10; color: Theme.tileFill; anchors.verticalCenter: parent.verticalCenter
                    Text { id: pl; anchors.centerIn: parent; textFormat: Text.PlainText; text: w.cur.plan; color: Theme.accent; font.family: Theme.font; font.pixelSize: 10; font.capitalization: Font.AllUppercase } }
                Text { visible: w.cur.note !== ""; anchors.verticalCenter: parent.verticalCenter; text: w.cur.note; color: Theme.warn; font.family: Theme.font; font.pixelSize: 10 } }
            Text { visible: !w.cur.ok; text: w.shown.length ? "No reading yet" : "Nothing selected"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }

            Repeater {
                model: w.cur.groups
                delegate: Column {
                    id: grp
                    required property var modelData
                    width: card.width; spacing: 10
                    Text { visible: text !== ""; textFormat: Text.PlainText; text: grp.modelData.title; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11; font.weight: Font.DemiBold }
                    Repeater {
                        model: grp.modelData.rows
                        delegate: Column {
                            id: lim
                            required property var modelData
                            width: grp.width; spacing: 5
                            Item { width: parent.width; height: 16
                                Text { text: lim.modelData.label; color: Theme.text; font.family: Theme.font; font.pixelSize: 12 }
                                Text { anchors.right: parent.right; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11
                                    text: [Math.round(lim.modelData.used) + "%", w.until(lim.modelData.reset)].filter(x => x).join("  ·  ") } }
                            Rectangle { width: parent.width; height: 8; radius: 4; color: Theme.tileFill
                                Rectangle { height: 8; radius: 4; color: w.tint(lim.modelData.used); visible: lim.modelData.used > 0
                                    width: pop.open ? Math.max(8, parent.width * lim.modelData.used / 100) : 0
                                    Behavior on width { NumberAnimation { duration: 700; easing.type: Easing.OutCubic } } } }
                        }
                    }
                }
            }

            Row {   // Claude: costs
                visible: w.tab === "claude" && w.cur.ok; spacing: 8
                Repeater {
                    model: [{ l: "Today", v: w.claudeRaw.TODAY_COST }, { l: "Week", v: w.claudeRaw.WEEK_COST }, { l: "Month", v: w.claudeRaw.MONTH_COST }]
                    delegate: Rectangle {
                        id: cost
                        required property var modelData
                        width: (card.width - 16) / 3; height: 54; radius: 14; color: Theme.tileFill
                        Column { anchors.centerIn: parent
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "$" + (cost.modelData.v || "0"); color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.DemiBold }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: cost.modelData.l + " (est.)"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10 } }
                    }
                }
            }
            Column {   // Claude: tokens per day
                visible: w.tab === "claude" && w.cur.ok; width: card.width; spacing: 8
                Text { text: "Tokens this week · " + w.tok(parseFloat(w.claudeRaw.WEEK_TOKENS || 0)); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
                Row {
                    id: days
                    spacing: 8; height: 74
                    readonly property var daily: (w.claudeRaw.DAILY || "0,0,0,0,0,0,0").split(",").map(Number)
                    readonly property real most: Math.max.apply(null, daily.concat([1]))
                    Repeater {
                        model: days.daily
                        delegate: Item {
                            id: day
                            required property real modelData
                            required property int index
                            width: (card.width - 48) / 7; height: 74
                            Rectangle { anchors { bottom: lbl.top; bottomMargin: 4; horizontalCenter: parent.horizontalCenter }
                                width: parent.width; radius: 5; color: Theme.accent; opacity: day.modelData === days.most ? 1 : 0.4
                                height: pop.open ? Math.max(3, (parent.height - 18) * day.modelData / days.most) : 0
                                Behavior on height { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } } }
                            Text { id: lbl; anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                                text: "MTWTFSS"[day.index]; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10 }
                        }
                    }
                }
            }
        }
    }
}
