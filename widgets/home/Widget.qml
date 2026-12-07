import QtQuick
import Quickshell.Io
import "../../core"

// Home Assistant: temperature pills on top, then pinned entities as tiles in a grid, optionally in named sections.
// The pencil switches to edit mode: drag tiles and pills to reorder or move them between sections and the pill row,
// click one to rename it, change its icon, make it wide, turn it into a pill or unpin it.
// Config (dock.json -> widgetConfig.home):
//   pinned   ["light.x", ...]                     every pinned entity
//   sections [{ "name": "", "ids": [...] }, { "name": "Office", "ids": [...] }]   order; the first one has no name
//   names    { "light.x": "Desk lamp" }   icons { "light.x": "desk" }   wide { "light.x": true }
//   place    { "sensor.t": "tile", "person.n": "pill" }   overrides the default (temperature/humidity sensors are pills)
Tile {
    id: w
    implicitWidth: row.implicitWidth + 24
    readonly property string cfgId: instanceId || "home"
    readonly property var homeCfg: (Dock.cfg.widgetConfig || {})[cfgId] || ({})
    readonly property var pinned: Array.isArray(homeCfg.pinned) ? homeCfg.pinned : []
    readonly property var names: homeCfg.names || ({})
    readonly property var icons: homeCfg.icons || ({})
    readonly property var wide: homeCfg.wide || ({})
    readonly property var place: homeCfg.place || ({})
    readonly property string script: String(Qt.resolvedUrl("ha.py")).replace("file://", "")
    property var ents: []
    readonly property var byId: { const m = {}; ents.forEach(e => m[e.id] = e); return m; }
    property string state: "loading"       // loading | ok | no-config | error
    readonly property var toggles: ents.filter(e => isToggle(e))
    readonly property int onCount: toggles.filter(e => e.state === "on").length
    property string mode: "list"           // list | pick
    property bool editing: false
    property string selectedId: ""
    active: false

    // ---- entity helpers ----
    readonly property var toggleDomains: ["light", "switch", "fan", "input_boolean", "automation"]
    readonly property var runDomains: ["scene", "script", "button"]
    function ent(id) { return byId[id] || { id: id, domain: id.split(".")[0], name: id, state: "loading", unit: "", deviceClass: "", temp: null, brightness: null, dimmable: false, rgb: null }; }
    function isToggle(e) { return toggleDomains.indexOf(e.domain) >= 0; }
    function isRun(e) { return runDomains.indexOf(e.domain) >= 0; }
    function canPill(e) { return !isToggle(e) && !isRun(e) && e.domain !== "cover"; }
    function isPill(e) {
        if (!canPill(e)) return false;
        if (place[e.id] === "pill") return true;
        if (place[e.id] === "tile") return false;
        return e.domain === "sensor" && (e.deviceClass === "temperature" || e.deviceClass === "humidity");
    }
    function displayName(e) { return (names[e.id] || "").trim() || e.name; }
    function iconFor(e, on) {
        const own = (icons[e.id] || "").trim();
        if (own) return own;
        switch (e.domain) {
        case "light": return on ? "lightbulb" : "light_off";
        case "switch": case "input_boolean": return on ? "toggle_on" : "toggle_off";
        case "fan": return "mode_fan";
        case "cover": return "blinds";
        case "climate": return "thermostat";
        case "scene": return "palette";
        case "script": case "button": return "play_circle";
        case "automation": return "automation";
        case "person": case "device_tracker": return "person";
        case "binary_sensor": return on ? "radio_button_checked" : "radio_button_unchecked";
        }
        switch (e.deviceClass) {
        case "temperature": return "device_thermostat";
        case "humidity": return "water_drop";
        case "battery": return "battery_full";
        case "power": case "energy": return "bolt";
        }
        return "sensors";
    }
    function num(v) { return Math.round(v * 10) / 10; }
    function valueText(e) {
        if (e.domain === "climate") return (e.temp !== null && e.temp !== undefined ? num(e.temp) + "°  " : "") + e.state;
        if (e.domain === "person" || e.domain === "device_tracker") return e.state === "home" ? "Home" : (e.state === "not_home" ? "Away" : e.state);
        if (e.domain === "cover") return e.state;
        const v = parseFloat(e.state);
        return (isNaN(v) ? e.state : (Math.round(v * 100) / 100)) + (e.unit ? " " + e.unit : "");
    }
    function pillValue(e) {           // short: "24.5°", "41%"
        if (e.domain === "climate") return e.temp !== null && e.temp !== undefined ? num(e.temp) + "°" : e.state;
        const v = parseFloat(e.state);
        if (isNaN(v)) return valueText(e);
        if (e.unit === "°C" || e.unit === "°F") return num(v) + "°";
        return num(v) + (e.unit === "%" ? "%" : (e.unit ? " " + e.unit : ""));
    }
    function statusText(e) {
        if (e.state === "unavailable" || e.state === "unknown") return "Unavailable";
        if (isToggle(e)) return e.state === "on" ? (e.dimmable && e.brightness !== null ? "On · " + Math.round(e.brightness * 100) + "%" : "On") : "Off";
        if (isRun(e)) return e.domain === "button" ? "Press" : "Run";
        if (e.domain === "climate") return (e.state === "off" ? "Off" : e.state) + (e.temp !== null && e.temp !== undefined ? " · " + num(e.temp) + "°" : "");
        return valueText(e);
    }
    function onColor(e) {             // the light's own colour when it has a real one, warm amber otherwise
        if (e.rgb) { const c = Qt.color(e.rgb); if (c.hsvSaturation > 0.25) return c; }
        return Theme.warn;
    }

    // ---- layout: sections own the order; pills are the pinned entities that show as pills, in that order ----
    readonly property var sections: {
        const pin = {}; pinned.forEach(id => pin[id] = true);
        const seen = {}, out = [];
        (Array.isArray(homeCfg.sections) ? homeCfg.sections : []).forEach((s, i) => {
            const ids = (Array.isArray(s.ids) ? s.ids : []).filter(id => pin[id] && !seen[id]);
            ids.forEach(id => seen[id] = true);
            out.push({ name: i === 0 ? "" : (String(s.name || "").trim() || "Section"), ids: ids });
        });
        if (!out.length) out.push({ name: "", ids: [] });
        pinned.forEach(id => { if (!seen[id]) out[0].ids.push(id); });
        return out;
    }
    // Repeaters take their models from `layout`, which is only replaced when the arrangement really changes, so a
    // state refresh never rebuilds the tiles.
    readonly property string layoutKey: JSON.stringify({
        pills: sections.reduce((a, s) => a.concat(s.ids), []).filter(id => isPill(ent(id))),
        secs: sections.map(s => ({ name: s.name, ids: s.ids.filter(id => !isPill(ent(id))) }))
    })
    property var layout: ({ pills: [], secs: [] })
    onLayoutKeyChanged: layout = JSON.parse(layoutKey)
    Component.onCompleted: layout = JSON.parse(layoutKey)

    function saveHome(patch) { Dock.saveWidget(cfgId, patch); }
    function copySecs() { return sections.map(s => ({ name: s.name, ids: s.ids.slice() })); }
    function saveSecs(secs, extra) {
        saveHome(Object.assign({ sections: secs, pinned: secs.reduce((a, s) => a.concat(s.ids), []) }, extra || {}));
    }
    function without(obj, id) { const n = Object.assign({}, obj); delete n[id]; return n; }
    function setName(id, text) { const t = text.trim(); saveHome({ names: t ? Object.assign({}, names, { [id]: t }) : without(names, id) }); }
    function setIcon(id, text) { const t = text.trim(); saveHome({ icons: t ? Object.assign({}, icons, { [id]: t }) : without(icons, id) }); }
    function setWide(id, on) { saveHome({ wide: on ? Object.assign({}, wide, { [id]: true }) : without(wide, id) }); }
    function setPill(id, on) {
        const e = ent(id);
        const def = e.domain === "sensor" && (e.deviceClass === "temperature" || e.deviceClass === "humidity");
        saveHome({ place: on === def ? without(place, id) : Object.assign({}, place, { [id]: on ? "pill" : "tile" }) });
    }
    function unpin(id) {
        const secs = copySecs(); secs.forEach(s => s.ids = s.ids.filter(x => x !== id));
        saveSecs(secs, { names: without(names, id), icons: without(icons, id), wide: without(wide, id), place: without(place, id) });
        if (selectedId === id) selectedId = "";
    }
    function pin(id) { if (pinned.indexOf(id) < 0) { const secs = copySecs(); secs[0].ids.push(id); saveSecs(secs); } }
    function addSection() { const secs = copySecs(); secs.push({ name: "Section " + secs.length, ids: [] }); saveSecs(secs); }
    function renameSection(i, text) { const t = text.trim(); if (!t || i < 1) return; const secs = copySecs(); secs[i].name = t; saveSecs(secs); }
    function moveSection(i, d) {
        const j = i + d; if (i < 1 || j < 1 || j >= sections.length) return;
        const secs = copySecs(); const t = secs[i]; secs[i] = secs[j]; secs[j] = t; saveSecs(secs);
    }
    function deleteSection(i) { if (i < 1) return; const secs = copySecs(); secs[0].ids = secs[0].ids.concat(secs[i].ids); secs.splice(i, 1); saveSecs(secs); }
    // drop `id` before/after `ref`, or at the end of section `sec`; `pill` says which row it lands in
    function moveEntity(id, ref, after, sec, pill) {
        if (pill && !canPill(ent(id))) return;
        const secs = copySecs(); secs.forEach(s => s.ids = s.ids.filter(x => x !== id));
        if (ref) {
            const s = secs.find(s => s.ids.indexOf(ref) >= 0); if (!s) return;
            s.ids.splice(s.ids.indexOf(ref) + (after ? 1 : 0), 0, id);
        } else if (pill) {
            const ps = layout.pills.filter(x => x !== id), last = ps[ps.length - 1];
            const s = last ? secs.find(s => s.ids.indexOf(last) >= 0) : secs[0];
            s.ids.splice(last ? s.ids.indexOf(last) + 1 : s.ids.length, 0, id);
        } else secs[Math.max(0, Math.min(secs.length - 1, sec))].ids.push(id);
        const e = ent(id);
        const def = e.domain === "sensor" && (e.deviceClass === "temperature" || e.deviceClass === "humidity");
        saveSecs(secs, { place: pill === def ? without(place, id) : Object.assign({}, place, { [id]: pill ? "pill" : "tile" }) });
    }

    function toggle() { pop.open = !pop.open; if (pop.open) { mode = "list"; editing = false; selectedId = ""; refresh(); } }
    function openSettings() { mode = "pick"; pop.open = true; runSearch(); }      // `ipc call dock settings home` opens the picker
    onClicked: toggle()
    onPinnedChanged: Qt.callLater(refresh)
    Connections { target: Dock; function onCloseAll() { w.editing = false; w.selectedId = ""; } }
    function refresh() {
        if (!pinned.length) { ents = []; if (state === "loading") state = "ok"; return; }
        lister.running = true;
    }
    function call(domain, service, id, data) {
        actor.command = ["python3", "-I", script, "call", domain, service, id].concat(data ? [JSON.stringify(data)] : []);
        actor.running = true;
    }
    function patchEnt(id, p) { ents = ents.map(e => e.id === id ? Object.assign({}, e, p) : e); }
    function activate(e) {             // click on a tile outside edit mode
        if (e.state === "unavailable") return;
        if (isToggle(e)) { const on = e.state === "on"; patchEnt(e.id, { state: on ? "off" : "on" }); call(e.domain, on ? "turn_off" : "turn_on", e.id); }
        else if (isRun(e)) call(e.domain, e.domain === "button" ? "press" : "turn_on", e.id);
        else if (e.domain === "cover") call("cover", "toggle", e.id);
    }
    // brightness from the wheel or the bar: shown at once, sent once the hand stops
    property string briId: ""
    property int briPct: 0
    function setBrightness(e, pct) {
        pct = Math.max(0, Math.min(100, Math.round(pct)));
        if (briId && briId !== e.id) sendBrightness();
        briId = e.id; briPct = pct;
        patchEnt(e.id, { brightness: pct / 100, state: pct > 0 ? "on" : "off" });
        briTimer.restart();
    }
    function sendBrightness() { if (briId) call("light", "turn_on", briId, { brightness_pct: briPct }); briId = ""; briTimer.stop(); }
    Timer { id: briTimer; interval: 300; onTriggered: w.sendBrightness() }

    Timer { interval: 30000; running: true; repeat: true; triggeredOnStart: true; onTriggered: w.refresh() }
    Timer { interval: 5000; running: pop.open && w.mode === "list" && !w.editing; repeat: true; onTriggered: w.refresh() }
    Process {
        id: lister
        command: ["python3", "-I", w.script, "states"].concat(w.pinned)
        stdout: StdioCollector { onStreamFinished: {
            try {
                const r = JSON.parse(text);
                if (r.ok) { w.ents = r.entities; w.state = "ok"; } else w.state = r.error === "no-config" ? "no-config" : "error";
            } catch (e) { w.state = "error"; } } }
    }
    Process { id: actor; stdout: StdioCollector { onStreamFinished: w.refresh() } }

    // ---- picker data ----
    property string query: ""
    property string domainFilter: ""
    property var results: []
    property int resultTotal: 0
    property bool searching: false
    function runSearch() { searchTimer.restart(); }
    function openPicker() { mode = "pick"; query = ""; domainFilter = ""; runSearch(); sf.text = ""; sf.forceActiveFocus(); }
    Timer { id: searchTimer; interval: 220; onTriggered: { sp.command = ["python3", "-I", w.script, "search", w.query, w.domainFilter]; sp.running = true; w.searching = true; } }
    Process { id: sp
        stdout: StdioCollector { onStreamFinished: {
            w.searching = false;
            try { const r = JSON.parse(text); if (r.ok) { w.results = r.entities; w.resultTotal = r.total; } } catch (e) { } } }
    }

    // ---- the bar tile ----
    Row {
        id: row
        anchors.centerIn: parent; spacing: 8
        Icon { anchors.verticalCenter: parent.verticalCenter; name: w.toggles.length === 0 ? "home" : (w.onCount > 0 ? "lightbulb" : "light_off"); size: 24
            color: w.onCount > 0 ? Theme.warn : Theme.textDim
            Behavior on color { ColorAnimation { duration: 250 } }
            Rectangle {   // only when Home Assistant can't be reached
                visible: w.state === "error"
                width: 8; height: 8; radius: 4; color: Theme.bad; border.width: 1.5; border.color: Theme.dockFill
                anchors { right: parent.right; top: parent.top; rightMargin: -3; topMargin: -1 } } }
        Text { anchors.verticalCenter: parent.verticalCenter; visible: w.state === "ok" && w.toggles.length > 0; text: w.onCount + "/" + w.toggles.length
            color: Theme.text; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
    }

    // ---- drag and drop in edit mode ----
    // Tiles, pills and drop zones register here so the one drag area can find what is under the pointer.
    property var reg: []
    function track(item, kind, id, zone) { reg = reg.concat([{ item: item, kind: kind, id: id, zone: zone }]); }
    function untrack(item) { reg = reg.filter(r => r.item !== item); }
    property string dragId: ""
    property bool dragging: false
    property var dropTarget: null          // { item, id, after, zone } or { item, end: true, zone }
    function targetAt(area, x, y) {
        const hit = (r) => { const p = r.item.mapFromItem(area, x, y); return r.item.visible && p.x >= 0 && p.y >= 0 && p.x < r.item.width && p.y < r.item.height ? p : null; };
        for (const r of reg) if (r.kind === "item") {
            const p = hit(r);
            if (p) return r.id === dragId ? null : { item: r.item, id: r.id, after: p.x > r.item.width / 2, zone: r.zone };
        }
        for (const r of reg) if (r.kind === "zone" && hit(r)) return { item: r.item, end: true, zone: r.zone };
        return null;
    }
    function itemAt(area, x, y) {
        for (const r of reg) if (r.kind === "item") {
            const p = r.item.mapFromItem(area, x, y);
            if (r.item.visible && p.x >= 0 && p.y >= 0 && p.x < r.item.width && p.y < r.item.height) return r.id;
        }
        return "";
    }

    Popover {
        id: pop
        target: w
        panelWidth: 380
        panelHeight: w.mode === "pick" ? 500 : (w.state === "ok" ? Math.min(body.implicitHeight + 28, 720) : 150)

        Text { visible: w.state !== "ok"; anchors.centerIn: parent; width: parent.width - 40; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13
            text: w.state === "no-config" ? "Create ~/.config/quickdock/ha.json with your Home Assistant url and token."
                : w.state === "loading" ? "Loading…" : "Couldn't reach Home Assistant." }

        // ================= pills + tiles =================
        Flickable {
            id: flick
            visible: w.state === "ok" && w.mode === "list"
            x: 14; y: 14; width: parent.width - 28; height: parent.height - 28
            contentHeight: body.implicitHeight; clip: true
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            readonly property real cell: Math.floor((width - 12) / 3)

            Column {
                id: body
                width: flick.width
                spacing: 10

                Item { width: parent.width; height: 30
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "Home"; color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                    IconButton { anchors { right: parent.right; verticalCenter: parent.verticalCenter } width: 30; height: 30; radius: 15
                        icon: w.editing ? "check" : "edit"; active: w.editing
                        onClicked: { w.editing = !w.editing; w.selectedId = ""; if (!w.editing) w.refresh(); } } }

                Flow {   // pills
                    id: pillRow
                    width: parent.width; spacing: 6
                    readonly property bool dropHint: w.dragging && w.canPill(w.ent(w.dragId)) && w.layout.pills.length === 0
                    visible: w.layout.pills.length > 0 || dropHint
                    Component.onCompleted: w.track(pillRow, "zone", "", "pill")
                    Component.onDestruction: w.untrack(pillRow)
                    Rectangle { visible: pillRow.dropHint; width: parent.width; height: 30; radius: 15; color: "transparent"
                        border.width: 1; border.color: Theme.hairlineHover
                        Text { anchors.centerIn: parent; text: "Pills"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 } }
                    Repeater {
                        model: w.layout.pills
                        delegate: Rectangle {
                            id: pl
                            required property string modelData
                            readonly property var e: w.ent(modelData)
                            height: 30; width: plRow.implicitWidth + 22; radius: 15
                            color: Theme.tileFill
                            border.width: w.editing && w.selectedId === modelData ? 2 : 0; border.color: Theme.accent
                            opacity: w.dragging && w.dragId === modelData ? 0.35 : (e.state === "unavailable" ? 0.5 : 1)
                            Component.onCompleted: w.track(pl, "item", modelData, "pill")
                            Component.onDestruction: w.untrack(pl)
                            Row { id: plRow; anchors.centerIn: parent; spacing: 6
                                Icon { anchors.verticalCenter: parent.verticalCenter; name: w.iconFor(pl.e, false); size: 15; color: Theme.textDim }
                                Text { anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: w.displayName(pl.e)
                                    color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                                Text { anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: w.pillValue(pl.e)
                                    color: Theme.text; font.family: Theme.font; font.pixelSize: 12; font.weight: Font.DemiBold } }
                        }
                    }
                }

                Repeater {   // sections; the first has no heading
                    id: secRep
                    model: w.layout.secs
                    delegate: Column {
                        id: sec
                        required property var modelData
                        required property int index
                        width: body.width; spacing: 6
                        visible: w.editing || modelData.ids.length > 0
                        Component.onCompleted: w.track(sec, "zone", "", index)
                        Component.onDestruction: w.untrack(sec)

                        Item {   // heading
                            visible: sec.index > 0
                            width: parent.width; height: w.editing ? 30 : 18
                            Text { visible: !w.editing; anchors.bottom: parent.bottom; textFormat: Text.PlainText; text: sec.modelData.name.toUpperCase()
                                color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11; font.letterSpacing: 0.8 }
                            Rectangle { visible: w.editing; width: parent.width - 98; height: 30; radius: 8; color: Theme.tileFill
                                border.width: 1; border.color: secName.activeFocus ? Theme.accent : Theme.hairline
                                TextInput { id: secName; anchors { fill: parent; leftMargin: 10; rightMargin: 10 } verticalAlignment: TextInput.AlignVCenter
                                    text: sec.modelData.name; clip: true; selectByMouse: true
                                    color: Theme.text; font.family: Theme.font; font.pixelSize: 13
                                    onEditingFinished: if (text.trim() && text.trim() !== sec.modelData.name) w.renameSection(sec.index, text) } }
                            Row { visible: w.editing; anchors.right: parent.right; spacing: 2
                                IconButton { width: 30; height: 30; radius: 15; icon: "arrow_upward"; opacity: sec.index > 1 ? 1 : 0.3; onClicked: w.moveSection(sec.index, -1) }
                                IconButton { width: 30; height: 30; radius: 15; icon: "arrow_downward"; opacity: sec.index < secRep.count - 1 ? 1 : 0.3; onClicked: w.moveSection(sec.index, 1) }
                                IconButton { width: 30; height: 30; radius: 15; icon: "delete"; onClicked: w.deleteSection(sec.index) } }
                        }

                        Flow {
                            width: parent.width; spacing: 6
                            Rectangle {   // somewhere to drop while a section is empty
                                visible: w.editing && sec.modelData.ids.length === 0
                                width: parent.width; height: 44; radius: 14; color: "transparent"
                                border.width: 1; border.color: Theme.hairline }
                            Repeater {
                                model: sec.modelData.ids
                                delegate: Rectangle {
                                    id: t
                                    required property string modelData
                                    readonly property var e: w.ent(modelData)
                                    readonly property bool on: e.state === "on"
                                    readonly property bool dead: e.state === "unavailable"
                                    readonly property bool isWide: !!w.wide[modelData]
                                    readonly property bool showBar: isWide && e.domain === "light" && e.dimmable && on
                                    readonly property color tint: w.onColor(e)
                                    width: isWide ? flick.cell * 2 + 6 : flick.cell; height: 78; radius: 16
                                    color: on ? Qt.rgba(tint.r, tint.g, tint.b, 0.16) : (hov.containsMouse && !w.editing && !dead ? Theme.tileFillHover : Theme.tileFill)
                                    border.width: w.editing && w.selectedId === modelData ? 2 : 0; border.color: Theme.accent
                                    opacity: w.dragging && w.dragId === modelData ? 0.35 : (dead ? 0.45 : 1)
                                    Behavior on color { ColorAnimation { duration: 160 } }
                                    Component.onCompleted: w.track(t, "item", modelData, sec.index)
                                    Component.onDestruction: w.untrack(t)

                                    MouseArea {
                                        id: hov
                                        anchors.fill: parent; hoverEnabled: true; enabled: !w.editing
                                        cursorShape: !t.dead && (w.isToggle(t.e) || w.isRun(t.e) || t.e.domain === "cover") ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: w.activate(t.e)
                                        onWheel: wh => {
                                            if (t.e.domain !== "light" || !t.e.dimmable || t.dead) { wh.accepted = false; return; }
                                            const cur = t.on && t.e.brightness !== null ? t.e.brightness * 100 : 0;
                                            w.setBrightness(t.e, cur + (wh.angleDelta.y > 0 ? 10 : -10));
                                        }
                                    }
                                    Icon { x: 11; y: 10; name: w.iconFor(t.e, t.on); size: 22; filled: t.on; color: t.on ? t.tint : Theme.textDim }
                                    Text { visible: t.isWide; anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 13 }
                                        textFormat: Text.PlainText; text: w.statusText(t.e); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
                                    Text { x: 11; y: t.showBar ? 38 : 40; width: parent.width - 22; elide: Text.ElideRight; textFormat: Text.PlainText
                                        text: w.displayName(t.e); color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                                    Text { visible: !t.isWide; x: 11; y: 57; width: parent.width - 22; elide: Text.ElideRight; textFormat: Text.PlainText
                                        text: w.statusText(t.e); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
                                    Item {   // brightness bar on wide lights
                                        visible: t.showBar
                                        x: 11; y: 56; width: parent.width - 22; height: 16
                                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 6; radius: 3; color: Qt.rgba(1, 1, 1, 0.12)
                                            Rectangle { height: 6; radius: 3; color: t.tint; width: Math.max(6, parent.width * (t.e.brightness ?? 0)) } }
                                        MouseArea { anchors.fill: parent; enabled: !w.editing; cursorShape: Qt.PointingHandCursor
                                            onPressed: m => w.setBrightness(t.e, 100 * m.x / width)
                                            onPositionChanged: m => { if (pressed) w.setBrightness(t.e, 100 * Math.max(0, Math.min(width, m.x)) / width); } }
                                    }
                                }
                            }
                        }
                    }
                }

                Text { visible: !w.editing && w.pinned.length === 0; width: parent.width; horizontalAlignment: Text.AlignHCenter
                    text: "Nothing pinned yet"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }

                Rectangle {   // the selected entity, in edit mode
                    id: editor
                    readonly property var e: w.selectedId ? w.ent(w.selectedId) : null
                    readonly property bool pill: !!e && w.isPill(e)
                    visible: w.editing && !!e
                    width: parent.width; height: edCol.implicitHeight + 24; radius: 14; color: Theme.tileFill
                    Column { id: edCol; x: 12; y: 12; width: parent.width - 24; spacing: 8
                        Text { width: parent.width; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: editor.e ? editor.e.id : ""
                            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
                        Row { width: parent.width; spacing: 8
                            Rectangle { width: parent.width - 128; height: 32; radius: 8; color: Qt.rgba(1, 1, 1, 0.06)
                                border.width: 1; border.color: nameIn.activeFocus ? Theme.accent : Theme.hairline
                                TextInput { id: nameIn; anchors { fill: parent; leftMargin: 10; rightMargin: 10 } verticalAlignment: TextInput.AlignVCenter
                                    text: editor.e ? w.displayName(editor.e) : ""; clip: true; selectByMouse: true
                                    color: Theme.text; font.family: Theme.font; font.pixelSize: 13
                                    onEditingFinished: if (editor.e && text !== w.displayName(editor.e)) w.setName(editor.e.id, text === editor.e.name ? "" : text) } }
                            Rectangle { width: 120; height: 32; radius: 8; color: Qt.rgba(1, 1, 1, 0.06)
                                border.width: 1; border.color: iconIn.activeFocus ? Theme.accent : Theme.hairline
                                Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; size: 18; color: Theme.textDim
                                    name: editor.e ? w.iconFor(editor.e, editor.e.state === "on") : "" }
                                TextInput { id: iconIn; anchors { fill: parent; leftMargin: 32; rightMargin: 8 } verticalAlignment: TextInput.AlignVCenter
                                    text: editor.e ? (w.icons[editor.e.id] || "") : ""; clip: true; selectByMouse: true
                                    color: Theme.text; font.family: Theme.font; font.pixelSize: 12
                                    onEditingFinished: if (editor.e && text.trim() !== (w.icons[editor.e.id] || "")) w.setIcon(editor.e.id, text)
                                    Text { visible: !iconIn.text; anchors.verticalCenter: parent.verticalCenter; text: "lightbulb"; color: Theme.textDim; font: iconIn.font } } }
                        }
                        Row { spacing: 6
                            PillButton { small: true; visible: !editor.pill; text: "Wide"; primary: !!editor.e && !!w.wide[editor.e.id]
                                onClicked: w.setWide(editor.e.id, !w.wide[editor.e.id]) }
                            PillButton { small: true; visible: !!editor.e && w.canPill(editor.e); text: "Pill"; primary: editor.pill
                                onClicked: w.setPill(editor.e.id, !editor.pill) }
                            PillButton { small: true; danger: true; text: "Unpin"; onClicked: w.unpin(editor.e.id) } }
                    }
                }

                Row {   // edit-mode actions; "Pin" also shows while nothing is pinned
                    visible: w.editing || w.pinned.length === 0
                    width: parent.width; spacing: 6
                    Repeater {
                        model: w.editing ? [{ l: "Add section", i: "add", a: "section" }, { l: "Pin entities", i: "keep", a: "pin" }] : [{ l: "Pin entities", i: "keep", a: "pin" }]
                        delegate: Rectangle { required property var modelData
                            width: (body.width - 6) / (w.editing ? 2 : 1); height: 38; radius: 12
                            color: am.containsMouse ? Theme.tileFillHover : Qt.rgba(1, 1, 1, 0.06)
                            border.width: 1; border.color: Theme.hairlineHover
                            Row { anchors.centerIn: parent; spacing: 6
                                Icon { name: modelData.i; size: 18; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                                Text { text: modelData.l; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter } }
                            MouseArea { id: am; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: modelData.a === "section" ? w.addSection() : w.openPicker() } }
                    }
                }
            }

            // One area handles every drag in edit mode. A press that is not on a tile or pill falls through to the
            // headings and the editor underneath.
            MouseArea {
                id: dragArea
                width: body.width; height: body.height; z: 10
                enabled: w.editing
                preventStealing: true
                property point start
                onPressed: m => {
                    const id = w.itemAt(dragArea, m.x, m.y);
                    if (!id) { m.accepted = false; return; }
                    w.dragId = id; start = Qt.point(m.x, m.y);
                }
                onPositionChanged: m => {
                    if (!w.dragId) return;
                    if (!w.dragging && Math.abs(m.x - start.x) + Math.abs(m.y - start.y) > 6) w.dragging = true;
                    if (!w.dragging) return;
                    ghost.x = m.x - ghost.width / 2; ghost.y = m.y - ghost.height / 2;
                    const t = w.targetAt(dragArea, m.x, m.y);
                    w.dropTarget = t && !(t.zone === "pill" && !w.canPill(w.ent(w.dragId))) ? t : null;
                }
                onReleased: {
                    if (w.dragging && w.dropTarget) {
                        const t = w.dropTarget;
                        w.moveEntity(w.dragId, t.end ? "" : t.id, !!t.after, t.zone === "pill" ? 0 : t.zone, t.zone === "pill");
                    } else if (!w.dragging && w.dragId) w.selectedId = w.selectedId === w.dragId ? "" : w.dragId;
                    w.dragging = false; w.dragId = ""; w.dropTarget = null;
                }
                onCanceled: { w.dragging = false; w.dragId = ""; w.dropTarget = null; }
            }
            Rectangle {   // where the drop lands
                z: 11
                readonly property var t: w.dropTarget
                readonly property point p: t ? t.item.mapToItem(dragArea, 0, 0) : Qt.point(0, 0)
                visible: w.dragging && !!t
                color: t && t.end ? "transparent" : Theme.accent
                border.width: t && t.end ? 2 : 0; border.color: Theme.accent
                radius: t && t.end ? 14 : 1.5
                x: !t ? 0 : (t.end ? p.x - 2 : p.x + (t.after ? t.item.width + 1.5 : -4.5))
                y: t ? p.y - (t.end ? 2 : 0) : 0
                width: !t ? 0 : (t.end ? t.item.width + 4 : 3)
                height: !t ? 0 : t.item.height + (t.end ? 4 : 0)
            }
            Rectangle {   // what is being dragged
                id: ghost
                z: 12; visible: w.dragging
                width: Math.min(160, gt.implicitWidth + 24); height: 32; radius: 16; color: Theme.accent; opacity: 0.9
                Text { id: gt; anchors.centerIn: parent; width: Math.min(implicitWidth, 136); elide: Text.ElideRight; textFormat: Text.PlainText
                    text: w.dragId ? w.displayName(w.ent(w.dragId)) : ""; color: "#101218"; font.family: Theme.font; font.pixelSize: 12; font.weight: Font.DemiBold }
            }
        }

        // ================= picker: search all entities, pin with one click =================
        Column {
            id: pickCol
            visible: w.state === "ok" && w.mode === "pick"
            x: 14; y: 14; width: parent.width - 28; spacing: 8
            Row { spacing: 8; height: 34
                IconButton { width: 32; height: 32; radius: 16; icon: "arrow_back"; onClicked: { w.mode = "list"; w.refresh(); } }
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Pin entities"; color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold } }
            Rectangle {
                width: parent.width; height: 38; radius: 12; color: Theme.tileFill
                border.width: 1; border.color: sf.activeFocus ? Theme.accent : Theme.hairline
                Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: "search"; size: 18; color: Theme.textDim }
                TextInput { id: sf
                    anchors { left: parent.left; leftMargin: 36; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 13; clip: true; selectByMouse: true
                    onTextChanged: { w.query = text; w.runSearch(); }
                    Text { visible: !sf.text; text: "Search entities"; color: Theme.textDim; font: sf.font; anchors.verticalCenter: parent.verticalCenter } }
            }
            Flow {   // domain filter
                width: parent.width; spacing: 6
                Repeater {
                    model: [ { l: "All", d: "" }, { l: "Lights", d: "light" }, { l: "Switches", d: "switch" }, { l: "Sensors", d: "sensor" },
                             { l: "Climate", d: "climate" }, { l: "Covers", d: "cover" }, { l: "Scenes", d: "scene" } ]
                    delegate: Rectangle { required property var modelData
                        readonly property bool sel: w.domainFilter === modelData.d
                        height: 26; width: fl.implicitWidth + 22; radius: 13; color: sel ? Theme.accent : Qt.rgba(1, 1, 1, 0.08)
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Text { id: fl; anchors.centerIn: parent; text: modelData.l; color: sel ? "#101218" : Theme.text; font.family: Theme.font; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { w.domainFilter = modelData.d; w.runSearch(); } } }
                }
            }
            Text { text: w.searching ? "Searching…" : (w.resultTotal + " match" + (w.resultTotal === 1 ? "" : "es") + (w.resultTotal > w.results.length ? " · showing " + w.results.length : ""))
                color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
            ListView {
                width: parent.width; height: pop.panelHeight - 28 - y
                clip: true; spacing: 0; boundsBehavior: Flickable.StopAtBounds
                model: w.results
                delegate: Rectangle {
                    id: pr
                    required property var modelData
                    readonly property bool isPinned: w.pinned.indexOf(modelData.id) >= 0
                    width: ListView.view.width; height: 42; radius: 10; color: prm.containsMouse ? Theme.tileFillHover : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: w.iconFor(pr.modelData, pr.modelData.state === "on"); size: 20
                        color: pr.modelData.state === "on" ? Theme.warn : Theme.textDim }
                    Column { x: 38; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 38 - 90
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: pr.modelData.name; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: pr.modelData.id; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10 } }
                    Text { textFormat: Text.PlainText; anchors { right: pinBtn.left; rightMargin: 8; verticalCenter: parent.verticalCenter } text: w.valueText(pr.modelData)
                        color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11 }
                    IconButton { id: pinBtn; width: 30; height: 30; radius: 15; anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                        icon: pr.isPinned ? "keep_off" : "keep"; active: pr.isPinned
                        onClicked: pr.isPinned ? w.unpin(pr.modelData.id) : w.pin(pr.modelData.id) }
                    MouseArea { id: prm; anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: pinBtn.left } hoverEnabled: true; acceptedButtons: Qt.NoButton }
                }
            }
        }
    }
}
