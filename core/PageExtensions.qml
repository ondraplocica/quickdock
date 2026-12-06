import QtQuick
import Quickshell

// Settings -> Extensions: every widget (built-in and yours) with its settings, and the tools to change the widget
// itself: customise a built-in one (an editable copy in ~/.config/quickdock/widgets), create a new one, open its files.
// Settings come from, in order: the widget's own Settings.qml (manifest "settings": true), a form generated from
// manifest "options", and always the raw JSON of its widgetConfig block. They save immediately.
Item {
    id: pg
    property var host: null
    readonly property var list: host ? host.extList : []
    readonly property string helper: Dock.repoDir + "/scripts/extensions.py"

    property string selected: ""            // base id
    property string instance: ""            // full id (e.g. folder:work) whose settings are shown
    property string query: ""
    property string msg: ""
    property bool msgBad: false
    property bool needsRestart: false
    property string confirm: ""             // an action waiting for a second click

    readonly property var m: list.find(x => x.id === selected) || null
    readonly property var barIds: (Dock.cfg.widgets || []).filter(x => x !== "|" && x[0] !== "@")
    function instancesOf(base) { return barIds.filter(x => x.split(":")[0] === base); }
    readonly property var instances: selected ? instancesOf(selected) : []
    readonly property var block: instance ? ((Dock.cfg.widgetConfig || {})[instance] || ({})) : ({})
    readonly property var shown: {
        const q = query.trim().toLowerCase();
        return list.filter(x => x.id !== "qtile" && (!q || (x.name + " " + x.id + " " + (x.description || "")).toLowerCase().indexOf(q) >= 0));
    }

    function focusOn(id) {
        const base = String(id || "").split(":")[0];
        if (!base) return;
        selected = base;
        instance = String(id).indexOf(":") >= 0 ? String(id) : base;
        confirm = ""; msg = "";
    }
    onSelectedChanged: { if (instance.split(":")[0] !== selected) instance = selected; loadRaw(); }
    onInstanceChanged: loadRaw()
    onListChanged: if (!selected && list.length) focusOn((list.find(x => x.id === "clock") || list[0]).id)

    Component { id: jobComp; Job {} }
    function run(args, cb) { jobComp.createObject(pg, { command: ["python3", "-I", helper].concat(args), done: cb || null }); }
    // success shows as the changed state (badge, buttons, restart prompt); only failures get words
    function report(o) {
        msgBad = !(o && o.ok);
        msg = o && o.ok ? "" : ((o && o.error) || "Failed");
        if (o && o.ok) { needsRestart = true; if (host) host.reloadExtensions(); }
    }

    // ---------------- bar membership ----------------
    function addToBar(id) {
        const w = (Dock.cfg.widgets || []).slice();
        const r = w.indexOf("@right");
        if (r >= 0) w.splice(r, 0, id); else w.push(id);       // end of the centre zone (like a click in the bar builder)
        Dock.saveSafely({ widgets: w });
        msg = "";
    }
    function removeFromBar(id) {
        Dock.saveSafely({ widgets: (Dock.cfg.widgets || []).filter(x => x !== id) });
        msg = "";
    }

    // ---------------- settings ----------------
    function setOpt(key, value) {
        const b = Object.assign({}, block);
        if (value === undefined || value === null || value === "" || (Array.isArray(value) && value.length === 0)) delete b[key];
        else b[key] = value;
        Dock.setWidgetConfig(instance, b);
    }
    property string rawError: ""
    function loadRaw() { rawBox.text = Object.keys(block).length ? JSON.stringify(block, null, 2) : "{}"; rawError = ""; }
    onBlockChanged: if (!rawBox.input.activeFocus) loadRaw()     // also covers dock.json loading after this page
    function saveRaw() {
        let v;
        try { v = JSON.parse(rawBox.text.trim() || "{}"); } catch (e) { rawError = "Not valid JSON: " + e.message; return; }
        if (!v || typeof v !== "object" || Array.isArray(v)) { rawError = "The settings block must be an object { … }"; return; }
        rawError = ""; Dock.setWidgetConfig(instance, v);
    }

    function sourceLabel(x) { return x.source === "override" ? "Customised" : (x.source === "user" ? "Yours" : "Built-in"); }
    function iconOf(x) { return (x && x.icon) || "extension"; }

    // ---------------- option controls ----------------
    component OptRow: Item {
        id: orow
        property var opt: ({})
        readonly property var cur: pg.block[opt.key]
        readonly property bool isSet: cur !== undefined
        readonly property bool wide: opt.type === "list" || opt.type === "json"
        readonly property string type: ["string", "path", "number", "bool", "choice", "list", "json"].indexOf(opt.type) >= 0 ? opt.type : "string"
        readonly property Item ctl: ({ bool: cBool, choice: cChoice, number: cNumber, list: cList, json: cJson })[type] || cString
        width: parent ? parent.width : 400
        height: Math.max(48, lab.implicitHeight + 18, ctl.height + 14)
        Text {
            id: lab
            anchors.verticalCenter: parent.verticalCenter
            width: orow.wide ? parent.width * 0.38 : parent.width - orow.ctl.width - 24; wrapMode: Text.WordWrap
            text: orow.opt.label || orow.opt.key; color: Theme.text; font.family: Theme.font; font.pixelSize: 13
        }
        Field { id: cString; visible: orow.type === "string" || orow.type === "path"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 320
            hint: orow.opt.placeholder || (orow.opt.default !== undefined && orow.opt.default !== "" ? String(orow.opt.default) : "")
            text: orow.cur !== undefined ? String(orow.cur) : ""
            onEdited: t => pg.setOpt(orow.opt.key, t.trim()) }
        Field { id: cNumber; visible: orow.type === "number"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 140; mono: true
            hint: orow.opt.default !== undefined ? String(orow.opt.default) : ""
            text: orow.cur !== undefined ? String(orow.cur) : ""
            invalid: text.trim() !== "" && (isNaN(Number(text.trim())) || (orow.opt.min !== undefined && Number(text) < orow.opt.min) || (orow.opt.max !== undefined && Number(text) > orow.opt.max))
            onEdited: t => { const v = t.trim(); if (v === "") pg.setOpt(orow.opt.key, undefined); else if (!invalid) pg.setOpt(orow.opt.key, Number(v)); } }
        Toggle { id: cBool; visible: orow.type === "bool"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
            checked: orow.cur !== undefined ? orow.cur === true : orow.opt.default === true
            onToggled: v => pg.setOpt(orow.opt.key, v) }
        Segmented { id: cChoice; visible: orow.type === "choice"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; itemWidth: 96
            options: (orow.opt.choices || []).map(c => typeof c === "string" ? ({ l: c, v: c }) : c)
            current: orow.cur !== undefined ? String(orow.cur) : String(orow.opt.default ?? "")
            onPicked: v => pg.setOpt(orow.opt.key, v) }
        TextBox { id: cList; visible: orow.type === "list"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: parent.width * 0.6; height: 96; mono: true
            hint: orow.opt.placeholder || (Array.isArray(orow.opt.default) ? orow.opt.default.join("\n") : "")
            text: Array.isArray(orow.cur) ? orow.cur.join("\n") : ""
            input.onActiveFocusChanged: if (!input.activeFocus && visible) {
                const v = text.split("\n").map(x => x.trim()).filter(x => x !== "");
                if (JSON.stringify(v) !== JSON.stringify(Array.isArray(orow.cur) ? orow.cur : [])) pg.setOpt(orow.opt.key, v);
            } }
        Column { id: cJson; visible: orow.type === "json"
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: parent.width * 0.6; spacing: 4
            property string err: ""
            TextBox { width: parent.width; height: 110; mono: true; invalid: cJson.err !== ""
                hint: orow.opt.placeholder || JSON.stringify(orow.opt.default ?? null)
                text: orow.cur !== undefined ? JSON.stringify(orow.cur, null, 2) : ""
                input.onActiveFocusChanged: if (!input.activeFocus && cJson.visible) {
                    const v0 = text.trim();
                    if (v0 === "") { cJson.err = ""; pg.setOpt(orow.opt.key, undefined); return; }
                    try { const v = JSON.parse(v0); cJson.err = ""; if (JSON.stringify(v) !== JSON.stringify(orow.cur)) pg.setOpt(orow.opt.key, v); }
                    catch (e) { cJson.err = "Not valid JSON"; }
                } }
            Text { visible: cJson.err !== ""; text: cJson.err; color: Theme.bad; font.family: Theme.font; font.pixelSize: 11 } }
    }

    // ======================= layout =======================
    // ---- left: the list ----
    Rectangle {
        id: side
        x: 20; y: 20; width: 300; height: parent.height - 40; radius: 18
        color: Theme.card; border.width: 1; border.color: Theme.hairline
        Field { id: search; x: 12; y: 12; width: parent.width - 24; hint: "Search extensions"; input.onTextChanged: pg.query = input.text }
        ListView {
            id: lv
            x: 8; y: 56; width: parent.width - 16; height: parent.height - 56 - newBox.height - 16
            clip: true; spacing: 2; boundsBehavior: Flickable.StopAtBounds
            model: pg.shown
            delegate: Rectangle {
                id: item
                required property var modelData
                readonly property bool sel: pg.selected === modelData.id
                readonly property int onBar: pg.instancesOf(modelData.id).length
                width: lv.width; height: 40; radius: 12
                color: sel ? Themes.withAlpha(Theme.accent, 0.16) : (lma.containsMouse ? Theme.cardHover : "transparent")
                Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: pg.iconOf(item.modelData); size: 20; color: item.sel ? Theme.accent : Theme.text }
                Text { x: 40; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 40 - 30; elide: Text.ElideRight; textFormat: Text.PlainText
                    text: item.modelData.name; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: item.sel ? Font.DemiBold : Font.Normal }
                // green dot = on the bar
                Rectangle { visible: item.onBar > 0; width: 6; height: 6; radius: 3; color: Theme.good; anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter }
                MouseArea { id: lma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pg.focusOn(item.modelData.id) }
            }
        }
        // new extension
        Column {
            id: newBox
            x: 12; width: parent.width - 24; anchors.bottom: parent.bottom; anchors.bottomMargin: 12; spacing: 6
            property bool open: false
            Row { visible: newBox.open; width: parent.width; spacing: 6
                Field { id: newId; width: (parent.width - 6) * 0.42; hint: "id"; maxLen: 32; mono: true
                    invalid: text !== "" && !/^[a-z][a-z0-9_-]*$/.test(text) }
                Field { id: newName; width: (parent.width - 6) * 0.58; hint: "Name"; maxLen: 40 } }
            Row { spacing: 6
                PillButton { icon: newBox.open ? "check" : "add"; text: newBox.open ? "Create" : "New extension"; primary: newBox.open
                    enabled: !newBox.open || /^[a-z][a-z0-9_-]*$/.test(newId.text)
                    onClicked: {
                        if (!newBox.open) { newBox.open = true; newId.input.forceActiveFocus(); return; }
                        const id = newId.text;
                        pg.run(["new", id, newName.text.trim() || id], o => {
                            pg.report(o);
                            if (o && o.ok) { newBox.open = false; newId.text = ""; newName.text = ""; pg.selected = id; }
                        });
                    } }
                PillButton { visible: newBox.open; text: "Cancel"; onClicked: newBox.open = false } }
        }
    }

    // ---- right: details ----
    Flickable {
        id: det
        x: side.x + side.width + 20; y: 0; width: parent.width - x; height: parent.height
        contentHeight: dbody.implicitHeight + 44
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: dbody
            x: 4; y: 24; width: det.width - 32
            spacing: 14
            visible: pg.m !== null

            // header
            Row { width: parent.width; spacing: 14
                Rectangle { width: 56; height: 56; radius: 18; color: Themes.withAlpha(Theme.accent, 0.16)
                    Icon { anchors.centerIn: parent; name: pg.iconOf(pg.m); size: 30; color: Theme.accent } }
                Text { anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: pg.m ? pg.m.name : ""
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }
                // state, not a caption: which copy of the widget runs (built-in ones get no badge)
                Rectangle { visible: !!pg.m && pg.m.source !== "builtin"; anchors.verticalCenter: parent.verticalCenter; height: 22; radius: 11; width: srcT.implicitWidth + 18
                    color: Themes.withAlpha(Theme.accent, 0.2)
                    Text { id: srcT; anchors.centerIn: parent; text: pg.m ? pg.sourceLabel(pg.m) : ""; color: Theme.text; font.family: Theme.font; font.pixelSize: 11 } } }

            // actions
            Flow { width: parent.width; spacing: 8
                PillButton { visible: pg.instances.length === 0; primary: true; icon: "add"; text: "Add to bar"; onClicked: pg.addToBar(pg.selected) }
                PillButton { visible: pg.instances.indexOf(pg.instance) >= 0; icon: "remove"; text: "Remove from bar"; onClicked: pg.removeFromBar(pg.instance) }
                PillButton { visible: pg.instances.length > 0; icon: "dashboard_customize"; text: "Arrange on the bar"; onClicked: if (pg.host) pg.host.go("bar", "") }
                PillButton { icon: "folder_open"; text: "Open folder"; onClicked: Quickshell.execDetached(["xdg-open", pg.m.dir]) }
                PillButton { visible: pg.m && pg.m.source !== "builtin"; icon: "code"; text: "Edit Widget.qml"; onClicked: Quickshell.execDetached(["xdg-open", pg.m.dir + "/Widget.qml"]) }
                // an editable copy in ~/.config/quickdock/widgets that replaces the built-in one (no more git pull updates)
                PillButton { visible: pg.m && pg.m.source === "builtin"; icon: "edit_note"; text: "Customise"
                    onClicked: pg.run(["customize", pg.selected], o => pg.report(o)) }
                PillButton { visible: pg.m && pg.m.source !== "builtin"; danger: true; icon: pg.m && pg.m.source === "override" ? "undo" : "inventory_2"
                    text: pg.confirm === "shelve" ? "Confirm" : (pg.m && pg.m.source === "override" ? "Use built-in" : "Put aside")
                    onClicked: {
                        if (pg.confirm !== "shelve") { pg.confirm = "shelve"; return; }
                        pg.confirm = "";
                        pg.run(["shelve", pg.selected], o => pg.report(o));      // moved to .shelved/, never deleted
                    } }
            }
            Row {
                visible: pg.msg !== "" || pg.needsRestart
                spacing: 10
                PillButton { visible: pg.needsRestart && Dock.canRestart; primary: true; icon: "restart_alt"; text: "Restart dock"; onClicked: Dock.restart() }
                PillButton { visible: pg.needsRestart && !Dock.canRestart; icon: "content_copy"; text: "Copy restart command"
                    onClicked: Quickshell.execDetached(["wl-copy", "systemctl --user restart quickdock"]) }
                Text { anchors.verticalCenter: parent.verticalCenter; text: pg.msg; textFormat: Text.PlainText; color: Theme.bad; font.family: Theme.font; font.pixelSize: 12 }
            }

            // instances (several copies of one widget, e.g. folder:work)
            SetCard {
                visible: pg.instances.length > 1 || (pg.m && pg.m.multi === true)
                width: parent.width; title: "Instances"
                spacing: 8
                Flow { width: parent.width; spacing: 6
                    Repeater { model: pg.instances
                        delegate: PillButton { required property string modelData; small: true; text: modelData; primary: pg.instance === modelData; onClicked: pg.instance = modelData } }
                    Field { id: instName; width: 150; height: 28; hint: "Name"; maxLen: 24; invalid: text !== "" && !/^[a-z0-9_-]+$/.test(text) }
                    PillButton { small: true; icon: "add"; text: "Add copy"; enabled: /^[a-z0-9_-]+$/.test(instName.text) && pg.barIds.indexOf(pg.selected + ":" + instName.text) < 0
                        onClicked: { const id = pg.selected + ":" + instName.text; pg.addToBar(id); instName.text = ""; pg.instance = id; } } }
            }

            // the widget's own settings page
            SetCard {
                id: ownCard
                readonly property bool has: !!(pg.m && pg.m.settings && pg.m.hasSettingsFile)
                visible: has
                width: parent.width; title: "Settings" + (pg.instance && pg.instance !== pg.selected ? " · " + pg.instance : "")
                Loader {
                    id: ownLoader
                    width: parent.width; height: active ? 300 : 0
                    active: ownCard.has
                    source: active ? "file://" + pg.m.dir + "/Settings.qml" : ""
                }
                Binding { target: ownLoader.item; property: "instanceId"; value: pg.instance; when: ownLoader.item !== null }
            }

            // generated from manifest "options"
            SetCard {
                visible: !!(pg.m && Array.isArray(pg.m.options) && pg.m.options.length)
                width: parent.width; title: (ownCard.has ? "More settings" : "Settings") + (pg.instance && pg.instance !== pg.selected ? " · " + pg.instance : "")
                spacing: 0
                Repeater {
                    model: pg.m && Array.isArray(pg.m.options) ? pg.m.options : []
                    delegate: OptRow { required property var modelData; opt: modelData }
                }
            }

            // raw JSON, always available
            SetCard {
                width: parent.width; title: "JSON"      // dock.json -> widgetConfig.<instance>
                spacing: 8
                TextBox { id: rawBox; width: parent.width; height: 160; invalid: pg.rawError !== "" }
                Row { spacing: 8
                    PillButton { small: true; primary: true; icon: "save"; text: "Save JSON"; onClicked: pg.saveRaw() }
                    PillButton { small: true; icon: "undo"; text: "Revert"; onClicked: pg.loadRaw() }
                    PillButton { small: true; danger: true; icon: "restart_alt"; text: pg.confirm === "reset" ? "Confirm reset" : "Reset"
                        onClicked: { if (pg.confirm !== "reset") { pg.confirm = "reset"; return; } pg.confirm = ""; Dock.setWidgetConfig(pg.instance, {}); } }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: pg.rawError; color: Theme.bad; font.family: Theme.font; font.pixelSize: 11 } }
            }
        }
    }
}
