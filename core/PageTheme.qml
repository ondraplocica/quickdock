import QtQuick
import Quickshell

// Settings -> Theme: pick a theme (Material You from DankMaterialShell, a preset, or one of yours), override the accent,
// and edit your own themes. Everything saves immediately and the dock recolours live (see core/Themes.qml).
Item {
    id: pg
    property var host: null

    readonly property var all: {
        const list = [Themes.resolve("auto")].concat(Themes.presets.map(p => Themes.resolve(p.id)));
        Object.keys(Themes.custom).sort().forEach(k => list.push(Themes.resolve("user:" + k)));
        return list;
    }
    readonly property bool editingUser: Themes.active.kind === "user"
    readonly property string userKey: editingUser ? Themes.current.slice(5) : ""
    readonly property var userTheme: editingUser ? (Themes.custom[userKey] || ({})) : ({})
    property string msg: ""
    property bool confirmDelete: false
    property bool showImport: false
    Timer { id: copied; interval: 1500 }      // Export shows "Copied" while running

    function round2(v) { return Math.round(v * 100) / 100; }
    // [-] value [+]  (as on the General page)
    component Step: Row {
        id: stp
        property string valueText: ""
        signal minus()
        signal plus()
        spacing: 8
        IconButton { width: 30; height: 30; radius: 15; icon: "remove"; onClicked: stp.minus() }
        Text { anchors.verticalCenter: parent.verticalCenter; width: 56; horizontalAlignment: Text.AlignHCenter
            text: stp.valueText; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.features: { "tnum": 1 } }
        IconButton { width: 30; height: 30; radius: 15; icon: "add"; onClicked: stp.plus() }
    }

    function select(id) { Dock.save({ theme: id, accent: "" }); confirmDelete = false; msg = ""; }
    function saveUser(key, obj) {
        const ct = Object.assign({}, Themes.custom);
        ct[key] = obj;
        return ct;
    }
    // copy the active theme into a new theme of yours and switch to it
    function duplicate() {
        const a = Themes.active, name = a.name + " (mine)", id = Themes.newId(name);
        Dock.save({ customThemes: saveUser(id, Object.assign({ name: name, tint: a.tint, colors: Object.assign({}, a.colors) }, looks(a))), theme: "user:" + id, accent: "" });
        msg = "";
    }
    // the font and corners a theme sets, if any (kept when copying, exporting and importing)
    function looks(a) {
        const o = {};
        if (a.font && a.font.length) o.font = a.font.slice();
        if (a.square) o.square = true;
        return o;
    }
    function setColor(key, value) {
        if (!editingUser) return;
        const v = String(value).trim();
        if (!Themes.isHex(v)) { msg = "Not a hex colour"; return; }
        const t = JSON.parse(JSON.stringify(userTheme));
        t.colors = Object.assign({}, t.colors || {}); t.colors[key] = v.toLowerCase();
        Dock.save({ customThemes: saveUser(userKey, t) }); msg = "";
    }
    function setProp(key, value) {
        if (!editingUser) return;
        const t = JSON.parse(JSON.stringify(userTheme)); t[key] = value;
        Dock.save({ customThemes: saveUser(userKey, t) });
    }
    function deleteUser() {
        const ct = Object.assign({}, Themes.custom); delete ct[userKey];
        Dock.save({ customThemes: ct, theme: "auto" }); confirmDelete = false; msg = "";
    }
    function exportJson() {
        const a = Themes.active;
        Dock.launch(["wl-copy", JSON.stringify(Object.assign({ name: a.name, tint: a.tint, colors: a.colors }, looks(a)), null, 2)]);
        copied.restart();
    }
    function importJson(text) {
        let j;
        try { j = JSON.parse(text); } catch (e) { msg = "Not valid JSON"; return; }
        if (!j || typeof j !== "object" || !j.colors || typeof j.colors !== "object") { msg = "No \"colors\" object"; return; }
        const colors = {};
        Themes.keys.forEach(x => { if (Themes.isHex(j.colors[x.k])) colors[x.k] = j.colors[x.k]; });
        if (!Object.keys(colors).length) { msg = "No usable colours"; return; }
        const name = String(j.name || "Imported").slice(0, 40), id = Themes.newId(name);
        const look = looks({ font: Themes.fontList(j.font).map(f => f.slice(0, 64)), square: j.square === true });
        Dock.save({ customThemes: saveUser(id, Object.assign({ name: name, tint: typeof j.tint === "number" ? j.tint : 0.5, colors: colors }, look)), theme: "user:" + id, accent: "" });
        showImport = false; msg = "";
    }

    // miniature of a theme: a bar with tiles and an accent, and a panel card
    component Preview: Item {
        id: pv
        property var th: ({ colors: {} })
        readonly property var c: th.colors || ({})
        Rectangle { anchors.fill: parent; radius: pv.th.square ? 4 : 12; color: Themes.mix(pv.c.bar || "#000", pv.c.surface_container || "#000", 0.35) }
        Rectangle {   // panel
            x: parent.width * 0.52; y: 8; width: parent.width * 0.48 - 8; height: parent.height - 16; radius: pv.th.square ? 2 : 9
            color: Themes.mix(pv.c.surface_container || "#000", pv.c.primary || "#fff", 0.10 * (pv.th.tint || 0)); border.width: 1; border.color: Themes.withAlpha(pv.c.outline_variant || "#444", 0.6)
            Rectangle { x: 6; y: 6; width: parent.width - 12; height: 14; radius: 7; color: Themes.mix(pv.c.primary || "#fff", "#ffffff", 0.06) }
            Rectangle { x: 6; y: 25; width: (parent.width - 16) / 2; height: 14; radius: 7; color: Themes.mix(pv.c.surface_container_high || "#222", pv.c.primary || "#fff", 0.17 * (pv.th.tint || 0)) }
            Rectangle { x: 10 + (parent.width - 16) / 2; y: 25; width: (parent.width - 16) / 2; height: 14; radius: 7; color: Themes.mix(pv.c.surface_container_high || "#222", pv.c.primary || "#fff", 0.17 * (pv.th.tint || 0)) }
            Rectangle { x: 6; y: 45; width: parent.width - 12; height: 5; radius: 3; color: Themes.mix(pv.c.surface_container_highest || "#333", pv.c.primary || "#fff", 0.24 * (pv.th.tint || 0))
                Rectangle { width: parent.width * 0.6; height: parent.height; radius: 3; color: pv.c.secondary || "#888" } }
        }
        Rectangle {   // bar
            x: 8; y: parent.height - 30; width: parent.width * 0.52 - 12; height: 22; radius: pv.th.square ? 2 : 11
            color: Themes.withAlpha(pv.c.bar || "#000", 0.9); border.width: 1; border.color: Themes.withAlpha(pv.c.on_surface || "#fff", 0.1)
            Row { anchors.centerIn: parent; spacing: 4
                Rectangle { width: 12; height: 12; radius: 4; color: Themes.withAlpha(pv.c.on_surface || "#fff", 0.16) }
                Rectangle { width: 12; height: 12; radius: 4; color: pv.c.primary || "#fff" }
                Rectangle { width: 12; height: 12; radius: 4; color: Themes.withAlpha(pv.c.on_surface || "#fff", 0.16) }
                Rectangle { width: 12; height: 12; radius: 4; color: Themes.withAlpha(pv.c.on_surface || "#fff", 0.16) } }
        }
        readonly property string fam: Themes.pickFont(th.font) || "Inter"       // each card in its own theme's font
        Text { x: 10; y: 8; text: "Aa"; color: pv.c.on_surface || "#fff"; font.family: pv.fam; font.pixelSize: 16; font.weight: Font.DemiBold }
        Text { x: 34; y: 12; text: "dim"; color: pv.c.on_surface_variant || "#aaa"; font.family: pv.fam; font.pixelSize: 11 }
    }

    Flickable {
        id: fl
        anchors.fill: parent
        contentHeight: body.implicitHeight + 48
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: body
            x: 28; y: 24; width: fl.width - 56
            spacing: 16

            Item { width: parent.width; height: 48
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Theme"; color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }
                Row { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 8
                    Text { anchors.verticalCenter: parent.verticalCenter; text: pg.msg; color: Theme.warn; font.family: Theme.font; font.pixelSize: 12 }
                    PillButton { icon: "upload"; text: "Import"; onClicked: pg.showImport = !pg.showImport }
                    PillButton { icon: copied.running ? "check" : "content_copy"; text: copied.running ? "Copied" : "Export"; onClicked: pg.exportJson() }
                    PillButton { primary: true; icon: "palette"; text: "Customise"; visible: !pg.editingUser; onClicked: pg.duplicate() } }
            }

            SetCard {
                visible: pg.showImport; width: parent.width; title: "Import"; spacing: 8
                TextBox { id: importBox; width: parent.width; height: 120; hint: "Theme JSON" }
                Row { spacing: 8
                    PillButton { primary: true; text: "Import"; enabled: importBox.text.trim() !== ""; onClicked: pg.importJson(importBox.text) }
                    PillButton { text: "Cancel"; onClicked: pg.showImport = false } }
            }

            // ---- gallery ----
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: pg.all
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        readonly property bool sel: Themes.current === modelData.id || (modelData.id === "auto" && Themes.current === "auto")
                        width: Math.floor((body.width - 3 * 12) / 4); height: 136; radius: 16
                        color: tma.containsMouse ? Theme.cardHover : Theme.card
                        border.width: sel ? 2 : 1; border.color: sel ? Theme.accent : Theme.hairline
                        Preview { x: 8; y: 8; width: parent.width - 16; height: 96; th: card.modelData }
                        Text { x: 12; y: 110; width: parent.width - 48; elide: Text.ElideRight; textFormat: Text.PlainText; text: card.modelData.name
                            color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium }
                        Icon { visible: card.sel; anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 12; name: "check_circle"; filled: true; size: 20; color: Theme.accent }
                        MouseArea { id: tma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pg.select(card.modelData.id) }
                    }
                }
            }

            // ---- accent ----
            SetCard {
                width: parent.width; title: "Accent"
                Row {
                    spacing: 10; height: 44
                    PillButton { anchors.verticalCenter: parent.verticalCenter; text: "Follow theme"; primary: !Themes.isHex(Dock.cfg.accent); onClicked: Dock.save({ accent: "" }) }
                    Repeater {
                        model: ["#8ab4ff", "#c4a7ff", "#ff9ec7", "#ffb74d", "#66d98b", "#5ce1e6", "#f38ba8", "#e0e0e0"]
                        delegate: Rectangle {
                            required property string modelData
                            readonly property bool sel: Themes.isHex(Dock.cfg.accent) && Qt.colorEqual(Dock.cfg.accent, modelData)
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30; height: 30; radius: 15; color: modelData
                            border.width: sel ? 3 : 0; border.color: Theme.text
                            scale: am.containsMouse ? 1.12 : 1
                            Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack } }
                            MouseArea { id: am; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Dock.save({ accent: modelData }) }
                        }
                    }
                    Field { anchors.verticalCenter: parent.verticalCenter; width: 120; mono: true; hint: "#rrggbb"; maxLen: 9
                        text: Themes.isHex(Dock.cfg.accent) ? Dock.cfg.accent : ""
                        invalid: text !== "" && !Themes.isHex(text.trim())
                        onEdited: t => { if (t.trim() === "") Dock.save({ accent: "" }); else if (Themes.isHex(t.trim())) Dock.save({ accent: t.trim() }); } }
                }
            }

            // ---- glass (core/GlassBackdrop.qml, core/GlassPanel.qml); its tints replace the bar and dropdown opacity ----
            SetCard {
                width: parent.width; title: "Glass"
                SetRow { label: "Glass"
                    Toggle { checked: Dock.glass; onToggled: v => Dock.save({ glass: v }) } }
                SetRow { label: "Live glass"; visible: Dock.glass && Dock.liveGlassAvailable
                    Toggle { checked: Dock.glassLive; onToggled: v => Dock.save({ glassLive: v }) } }
                SetRow { label: "Edges"; visible: Dock.glass
                    Step { valueText: Math.round(Dock.glassEdge * 100) + "%"
                        onMinus: Dock.save({ glassEdge: Math.max(0, pg.round2(Dock.glassEdge - 0.1)) })
                        onPlus: Dock.save({ glassEdge: Math.min(1, pg.round2(Dock.glassEdge + 0.1)) }) } }
                SetRow { label: "Bar tint"; visible: Dock.glass
                    Step { valueText: Math.round(Dock.glassTint * 100) + "%"
                        onMinus: Dock.save({ glassTint: Math.max(0, pg.round2(Dock.glassTint - 0.05)) })
                        onPlus: Dock.save({ glassTint: Math.min(1, pg.round2(Dock.glassTint + 0.05)) }) } }
                SetRow { label: "Dropdown tint"; visible: Dock.glass
                    Step { valueText: Math.round(Dock.glassPopTint * 100) + "%"
                        onMinus: Dock.save({ glassPopTint: Math.max(0, pg.round2(Dock.glassPopTint - 0.05)) })
                        onPlus: Dock.save({ glassPopTint: Math.min(1, pg.round2(Dock.glassPopTint + 0.05)) }) } }
            }

            // ---- editor (your themes only) ----
            SetCard {
                visible: pg.editingUser       // presets are read-only: "Customise" makes an editable copy
                width: parent.width; title: "Colours"
                spacing: 6
                Row { spacing: 10; height: 44
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "Name"; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; width: 110 }
                    Field { anchors.verticalCenter: parent.verticalCenter; width: 240; maxLen: 40; text: Themes.active.name; onEdited: t => { if (t.trim()) pg.setProp("name", t.trim()); } }
                    Text { anchors.verticalCenter: parent.verticalCenter; leftPadding: 20; text: "Tint"; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                    IconButton { anchors.verticalCenter: parent.verticalCenter; width: 30; height: 30; radius: 15; icon: "remove"
                        onClicked: pg.setProp("tint", Math.max(0, Math.round((Themes.tint - 0.1) * 10) / 10)) }
                    Text { anchors.verticalCenter: parent.verticalCenter; width: 44; horizontalAlignment: Text.AlignHCenter; text: Math.round(Themes.tint * 100) + "%"
                        color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                    IconButton { anchors.verticalCenter: parent.verticalCenter; width: 30; height: 30; radius: 15; icon: "add"
                        onClicked: pg.setProp("tint", Math.min(2, Math.round((Themes.tint + 0.1) * 10) / 10)) }
                }
                Grid {
                    width: parent.width; columns: 2; columnSpacing: 24; rowSpacing: 6
                    Repeater {
                        model: Themes.keys
                        delegate: Item {
                            required property var modelData
                            width: (parent.width - 24) / 2; height: 44
                            Rectangle { id: sw; width: 34; height: 34; radius: 10; anchors.verticalCenter: parent.verticalCenter
                                color: Themes.palette[modelData.k]; border.width: 1; border.color: Theme.hairlineHover }
                            Text { x: 46; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 46 - hexField.width - 10; elide: Text.ElideRight
                                text: modelData.l; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                            Field { id: hexField; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 104; mono: true; maxLen: 9
                                text: Themes.palette[modelData.k]; invalid: !Themes.isHex(text.trim())
                                onEdited: t => pg.setColor(modelData.k, t) }
                        }
                    }
                }
                Row { spacing: 8; topPadding: 6
                    PillButton { icon: "content_copy"; text: "Duplicate"; onClicked: pg.duplicate() }
                    PillButton { danger: true; icon: "delete"; text: pg.confirmDelete ? "Confirm delete" : "Delete"
                        onClicked: { if (!pg.confirmDelete) pg.confirmDelete = true; else pg.deleteUser(); } } }
            }
        }
    }
}
