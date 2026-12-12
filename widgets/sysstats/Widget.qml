import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"
import "sysstats.js" as S

// CPU and RAM with a sparkline. A click opens SysPanel: RAM, swap, 5 minutes of history and the apps that use the most
// memory, with Close and Lower. While memory is low the RAM figure turns amber, then red (sysstats.js has the rules),
// and one notification names the app that uses the most.
// - Cost: the tile reads /proc/stat and /proc/meminfo every 1.5 s, as before. sysstats.py (per-app figures and the
//   actions) runs only while the dropdown is open, every 2 s, and once when a warning starts.
// - QUICKDOCK_MEMINFO (VM tests only): read this file instead of /proc/meminfo.
// - Keys and tests: `quickshell ipc -p <dock> call dock action sysstats "<command>"` with `toggle`, `lower <unit>` and
//   `close <unit>` (one press of that row's button; Close needs two).
Tile {
    id: w
    implicitWidth: 176
    onClicked: toggle()
    property real cpu: 0
    property real mem: 0
    property var hist: []                    // CPU %, the last 200 samples (5 minutes)
    property var memHist: []                 // RAM %, the same
    property var last: null
    property var meminfo: S.parseMeminfo("")
    property var memState: ({ level: 0, pending: 0, count: 0 })
    readonly property int level: memState.level
    readonly property real lowAt: num(config.lowAt, 15)
    readonly property real criticalAt: num(config.criticalAt, 10)
    readonly property string script: String(Qt.resolvedUrl("sysstats.py")).replace("file://", "")
    readonly property string runtime: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickdock"
    readonly property string selfCgroup: (/^0::(.*)$/m.exec(selfFile.text()) || ["", ""])[1].trim()

    // the dropdown's list: one row per app (helper rows that lead to the same desktop entry merge), and what its
    // buttons are doing, keyed by the row's key (the entry's id, else "unit:" and the helper's id)
    property var rows: []                    // { key, name, icon, ram, cpu, parts: [helper rows] }
    property real otherRam: 0
    property string appsError: ""
    property var errors: ({})                // key -> { text: "Couldn't close" / "Couldn't change", at: ms }
    property var closing: ({})               // key -> true after the second click on Close, until the row goes
    property string armed: ""                // key whose Close reads "Close?"
    property int warnLevel: 0                // a notification waits for the list

    readonly property int samples: 200

    function num(v, d) { const n = Number(v); return v === undefined || v === null || v === "" || isNaN(n) ? d : n; }
    function toggle() {
        pop.open = !pop.open;
        if (!pop.open) { armed = ""; closing = ({}); }
    }
    function action(arg) {
        const s = String(arg || ""), i = s.indexOf(" ");
        const cmd = i < 0 ? s : s.slice(0, i), unit = i < 0 ? "" : s.slice(i + 1);
        if (cmd === "toggle") { toggle(); return; }
        const row = w.rows.find(r => r.parts.some(p => p.units.indexOf(unit) >= 0));
        if (!row) return;
        if (cmd === "lower") lowerOrRestore(row);
        else if (cmd === "close") pressClose(row);
    }

    // ---- sampling ----
    FileView { id: stat; path: "/proc/stat"; blockLoading: true }
    FileView { id: meminfoFile; path: Quickshell.env("QUICKDOCK_MEMINFO") || "/proc/meminfo"; blockLoading: true }
    FileView { id: selfFile; path: "/proc/self/cgroup"; blockLoading: true }
    FileView { id: warnedFile; path: w.runtime + "/sysstats-warned.json"; blockLoading: true; blockWrites: true
        atomicWrites: true; printErrors: false }   // missing until the first notification
    Timer { interval: 1500; running: true; repeat: true; triggeredOnStart: true; onTriggered: w.sample() }
    function sample() {
        stat.reload();
        meminfoFile.reload();
        const s = stat.text();
        const c = s.slice(0, s.indexOf("\n")).trim().split(/\s+/).slice(1).map(Number);
        if (c.length >= 5) {
            const idle = c[3] + c[4], total = c.reduce((a, b) => a + b, 0);
            if (w.last) {
                const dt = total - w.last.total, di = idle - w.last.idle;
                w.cpu = dt > 0 ? 100 * (1 - di / dt) : 0;
                w.hist = w.hist.concat([w.cpu]).slice(-w.samples);
                spark.requestPaint();
            }
            w.last = { idle: idle, total: total };
        }
        const m = S.parseMeminfo(meminfoFile.text());
        w.meminfo = m;
        if (m.total > 0) {
            w.mem = 100 * (1 - m.available / m.total);
            w.memHist = w.memHist.concat([w.mem]).slice(-w.samples);
        }
        const before = w.memState.level;
        w.memState = S.nextState(w.memState, m, w.lowAt, w.criticalAt);
        const level = w.memState.level, now = Date.now();
        if (w.config.notify !== false && level > before && S.claim(before, level, w.warned(), now)) {
            // every screen's bar has a tile of its own: S.claim lets one of them notify; the file is for restarts
            warnedFile.setText(JSON.stringify({ level: level, time: now }));
            w.warnLevel = level;
            w.refresh();                      // the notification names the app at the top of the list
        }
    }
    function warned() {
        warnedFile.reload();
        try { const o = JSON.parse(warnedFile.text()); return o && typeof o.level === "number" ? o : null; }
        catch (e) { return null; }
    }
    function sendWarning(level) {
        const top = w.rows.reduce((a, b) => !a || b.ram > a.ram ? b : a, null);
        const body = top ? top.name + " uses " + w.gb(top.ram) + " GB" : "";
        Quickshell.execDetached(["notify-send", "-a", "System Stats", level === 2 ? "Memory almost full" : "Memory low", body]);
    }

    // ---- the list ----
    // a list asked for while one runs follows it (after an action the list must start after the action)
    function refresh() {
        if (appsProc.running) { appsProc.again = true; return; }
        appsDone.stop();                      // it belongs to the run before
        appsProc.again = false;
        appsProc.got = false;
        appsProc.startedAt = Date.now();
        appsProc.running = true;
    }
    Timer { interval: 2000; running: pop.open; repeat: true; triggeredOnStart: true; onTriggered: w.refresh() }
    Process {
        id: appsProc
        property bool again: false
        property bool got: false             // this run's output came
        property real startedAt: 0
        command: ["python3", "-I", w.script, "apps", "--self", w.selfCgroup]
        stdout: StdioCollector { onStreamFinished: { appsProc.got = true; w.gotApps(text, appsProc.startedAt); } }
        onRunningChanged: if (!running) appsDone.restart()
    }
    // a run that ended without output counts as a failed list: Quickshell ends the stream before `running` turns
    // false, except when the program couldn't start (python3 missing), which gives no stream at all
    Timer { id: appsDone; interval: 300
        onTriggered: {
            if (!appsProc.got) { appsProc.got = true; w.gotApps("", appsProc.startedAt); }
            if (appsProc.again) w.refresh();
        } }
    function gotApps(text, startedAt) {
        let r = null;
        try { r = JSON.parse(text); } catch (e) {}
        if (r && r.ok && Array.isArray(r.apps)) {
            w.rows = w.merge(r.apps);
            w.otherRam = Number(r.other && r.other.ram) || 0;
            w.appsError = "";
        } else {
            w.appsError = "Couldn't read apps";
        }
        const e = {};                         // an error stays until a list that started 2 s after it
        for (const k in w.errors) if (w.errors[k].at > startedAt - 2000) e[k] = w.errors[k];
        w.errors = e;
        const keys = w.rows.map(x => x.key), c = {};
        for (const k in w.closing) if (keys.indexOf(k) >= 0) c[k] = true;
        w.closing = c;
        if (w.warnLevel > 0) {
            const l = w.warnLevel;
            w.warnLevel = 0;
            w.sendWarning(l);
        }
    }

    // ---- names: the entry of the program the user launched, else the unit's desktop entry, else what the helper found
    function entryFor(a) {
        const e = a.exec ? S.entryForProgram(DesktopEntries.applications.values, a.exec) : null;
        return e || (a.desktop ? DesktopEntries.byId(a.desktop) : null);
    }
    function merge(apps) {
        const out = [], at = {};
        for (const a of apps) {
            const e = w.entryFor(a), key = e && e.id ? e.id : "unit:" + a.id;
            if (at[key] === undefined) {
                at[key] = out.length;
                out.push({ key: key, name: e && e.name ? e.name : a.name, icon: e && e.icon ? e.icon : "",
                           ram: a.ram, cpu: a.cpu, parts: [a] });
            } else {
                const x = out[at[key]];
                x.ram += a.ram;
                x.cpu += a.cpu;
                x.parts.push(a);
            }
        }
        return out;
    }
    function gb(bytes) { return (bytes / 1073741824).toFixed(1); }

    // ---- buttons: a merged row acts on every part that allows it ----
    function scopesOf(row, flag) { return [].concat(...row.parts.filter(p => p[flag]).map(p => p.scopes)); }
    function canClose(row) { return row.parts.some(p => p.close); }
    function isLowered(row) { return row.parts.some(p => p.lowered); }
    function canLower(row) { return isLowered(row) || row.parts.some(p => p.lower); }
    Timer { id: disarm; interval: 3000; onTriggered: w.armed = "" }
    function pressClose(row) {
        if (w.closing[row.key] || !w.canClose(row)) return;
        if (w.armed !== row.key) { w.armed = row.key; disarm.restart(); return; }
        if (!w.run("close", row.key, w.scopesOf(row, "close"))) return;   // another action runs: still armed
        w.armed = "";
        const c = Object.assign({}, w.closing); c[row.key] = true; w.closing = c;
    }
    function lowerOrRestore(row) {
        if (w.isLowered(row)) w.run("restore", row.key, w.scopesOf(row, "lowered"));
        else if (row.parts.some(p => p.lower)) w.run("lower", row.key, w.scopesOf(row, "lower"));
    }
    function run(kind, key, scopes) {
        if (actProc.running || !scopes.length) return false;
        actDone.stop();
        actProc.got = false;
        actProc.rowId = key;
        actProc.kind = kind;
        actProc.command = ["python3", "-I", w.script, kind, "--self", w.selfCgroup, "--"].concat(scopes);
        actProc.running = true;
        return true;
    }
    Process {
        id: actProc
        property string rowId: ""
        property string kind: ""
        property bool got: false
        stdout: StdioCollector { onStreamFinished: { actProc.got = true; w.acted(actProc.rowId, actProc.kind, text); } }
        onRunningChanged: if (!running) actDone.restart()
    }
    Timer { id: actDone; interval: 300
        onTriggered: if (!actProc.got) { actProc.got = true; w.acted(actProc.rowId, actProc.kind, ""); } }
    function acted(id, kind, text) {
        let r = null;
        try { r = JSON.parse(text); } catch (e) {}
        if (!r || !r.ok) {
            const e = Object.assign({}, w.errors);
            e[id] = { text: kind === "close" ? "Couldn't close" : "Couldn't change", at: Date.now() };
            w.errors = e;
            if (kind === "close") { const c = Object.assign({}, w.closing); delete c[id]; w.closing = c; }
            return;                           // the error stays until the next list
        }
        w.refresh();
    }

    // ---- the tile ----
    property color tint: Theme.load(cpu)
    Behavior on tint { ColorAnimation { duration: 500 } }
    property color memTint: level === 2 ? Theme.bad : (level === 1 ? Theme.warn : Theme.text)
    Behavior on memTint { ColorAnimation { duration: 500 } }

    Column {
        anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
        Row { spacing: 5
            Text { text: "CPU"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10; anchors.baseline: c1.baseline }
            Text { id: c1; text: Math.round(w.cpu) + "%"; color: w.tint; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Bold } }
        Row { spacing: 5
            Text { text: "RAM"; color: w.level > 0 ? w.memTint : Theme.textDim; font.family: Theme.font; font.pixelSize: 10; anchors.baseline: c2.baseline }
            Text { id: c2; text: Math.round(w.mem) + "%"; color: w.memTint; font.family: Theme.font; font.pixelSize: 13
                font.weight: w.level > 0 ? Font.Bold : Font.Normal } }
    }
    Canvas {
        id: spark
        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
        width: 70; height: parent.height - 20
        onPaint: {
            const c = getContext("2d"); c.reset();
            const h = w.hist.slice(-30); if (h.length < 2) return;
            const st = width / (h.length - 1);
            const y = v => height - Math.max(0, Math.min(100, v)) / 100 * (height - 2) - 1;
            c.beginPath(); c.moveTo(0, y(h[0]));
            for (let i = 1; i < h.length; i++) { const mx = ((i - 1) + i) * st / 2; c.bezierCurveTo(mx, y(h[i-1]), mx, y(h[i]), i * st, y(h[i])); }
            c.strokeStyle = w.tint; c.lineWidth = 1.8; c.stroke();
            c.lineTo(width, height); c.lineTo(0, height); c.closePath();
            const g = c.createLinearGradient(0, 0, 0, height);
            g.addColorStop(0, Qt.rgba(w.tint.r, w.tint.g, w.tint.b, 0.35)); g.addColorStop(1, Qt.rgba(w.tint.r, w.tint.g, w.tint.b, 0));
            c.fillStyle = g; c.fill();
        }
    }

    Popover {
        id: pop
        target: w
        panelWidth: 420
        panelHeight: panel.implicitHeight
        onOpenChanged: if (!open) { w.armed = ""; w.closing = ({}); }
        SysPanel { id: panel; anchors.fill: parent; host: w; shown: pop.open }
    }
}
