import QtQuick
import Quickshell
import Quickshell.Io

// Settings -> Bar: the interactive bar builder.
//  - three zones (left / centre / right), each a row of segments, each segment a row of widget chips
//  - drag a chip (or a shelf card) onto a gap to place it; drop it on the shelf to remove it
//  - click a chip to open that widget's settings on the Extensions page
//  - edits are a draft; "Apply" writes dock.json once (closing dropdowns first), "Revert" reloads the live bar
//  Open with:  quickshell -p ~/quickdock ipc call dock builder
Item {
    id: win
    property var host: null                 // the settings window (shared manifests, navigation)

    // ---------------- data ----------------
    property var zones: ({ left: [], center: [], right: [] })     // zone -> array of segments (arrays of widget ids)
    readonly property var manifests: host ? host.manifests : ({})    // id -> manifest (+ source, hasSettings)
    property bool dirty: false
    property string status: ""
    readonly property var zoneNames: [ { k: "left", l: "Left" }, { k: "center", l: "Centre" }, { k: "right", l: "Right" } ]

    readonly property var icons: ({
        workspaces: "grid_view", focusedwindow: "web_asset", clock: "schedule", weather: "partly_cloudy_day", apps: "apps",
        nowplaying: "music_note", sysstats: "monitoring", gpu: "memory_alt", claude: "smart_toy", home: "home", folder: "folder",
        github: "commit", tasks: "checklist", focustimer: "timer", kdeconnect: "smartphone", notifications: "notifications",
        dnd: "do_not_disturb_on", clipboard: "content_paste", notes: "sticky_note_2", screenshot: "screenshot_region",
        recentfiles: "history",
        quicksettings: "tune", qtile: "toggle_on", tray: "inbox", network: "network_check", printer: "print",
        peripherals: "mouse", nextevent: "event_upcoming", privacy: "mic", quickconvert: "currency_exchange",
        tailscale: "lan", syncthing: "sync" })
    function baseId(id) { return id.split(":")[0]; }
    function iconFor(id) { const m = manifests[baseId(id)]; return (m && m.icon) || icons[baseId(id)] || "widgets"; }
    function nameFor(id) {
        const m = manifests[baseId(id)], suffix = id.indexOf(":") >= 0 ? " · " + id.split(":").slice(1).join(":") : "";
        return (m && m.name ? m.name : baseId(id)) + suffix;
    }

    // ---------------- flat list <-> zones (same rules as shell.qml) ----------------
    function parse(flat) {
        const z = { left: [[]], center: [[]], right: [[]] };
        const last = a => a[a.length - 1];
        let zone = "left";
        (flat || []).forEach(id => {
            if (id === "@left" || id === "@center" || id === "@right") { zone = id.slice(1); if (last(z[zone]).length) z[zone].push([]); }
            else if (id === "|") { if (last(z[zone]).length) z[zone].push([]); }
            else last(z[zone]).push(id);
        });
        const out = {};
        Object.keys(z).forEach(k => out[k] = z[k].filter(g => g.length > 0));
        return out;
    }
    function flatten(z) {
        const out = [];
        zoneNames.forEach(zn => {
            out.push("@" + zn.k);
            (z[zn.k] || []).forEach((seg, i) => { if (i) out.push("|"); seg.forEach(id => out.push(id)); });
        });
        return out;
    }
    function placed() { const s = {}; zoneNames.forEach(zn => (zones[zn.k] || []).forEach(seg => seg.forEach(id => s[id] = true))); return s; }
    function available() {
        const have = placed(), ids = Object.keys(manifests).filter(i => i !== "qtile" && i !== "example" && !have[i]);
        ids.sort((a, b) => nameFor(a).localeCompare(nameFor(b)));
        return ids;
    }

    // ---------------- edits (always on a deep copy, so the UI rebinds) ----------------
    function copy(z) { const o = {}; zoneNames.forEach(zn => o[zn.k] = (z[zn.k] || []).map(s => s.slice())); return o; }
    function clean(z) { zoneNames.forEach(zn => z[zn.k] = z[zn.k].filter(s => s.length > 0)); return z; }
    // slot = { zone, seg, idx, newSeg }: idx = insert position inside segment `seg`; newSeg => a new segment at index `seg`
    function place(id, slot) {
        const z = copy(zones), TOKEN = "\u0000drop";
        const segs = z[slot.zone];
        if (slot.newSeg) segs.splice(Math.min(slot.seg, segs.length), 0, [TOKEN]);
        else { if (!segs.length) segs.push([]); segs[Math.min(slot.seg, segs.length - 1)].splice(slot.idx, 0, TOKEN); }
        // remove the old occurrence (if the widget was already on the bar), then resolve the token
        let removed = false;
        zoneNames.forEach(zn => z[zn.k].forEach(seg => {
            if (removed) return;
            const i = seg.indexOf(id);
            if (i >= 0) { seg.splice(i, 1); removed = true; }
        }));
        zoneNames.forEach(zn => z[zn.k].forEach(seg => { const i = seg.indexOf(TOKEN); if (i >= 0) seg[i] = id; }));
        setZones(clean(z));
    }
    function remove(id) {
        const z = copy(zones);
        zoneNames.forEach(zn => z[zn.k].forEach(seg => { const i = seg.indexOf(id); if (i >= 0) seg.splice(i, 1); }));
        setZones(clean(z));
    }
    function addDefault(id) {      // click on a palette card: append to the centre zone's last segment
        const segs = zones.center, last = segs.length ? segs.length - 1 : 0;
        place(id, { zone: "center", seg: last, idx: segs.length ? segs[last].length : 0, newSeg: segs.length === 0 });
    }
    function setZones(z) { zones = z; dirty = true; status = ""; }

    // ---------------- load / apply / revert ----------------
    function revert() {
        zones = parse(Dock.cfg.widgets || []);
        dirty = false; status = "";
    }
    function apply() {
        Dock.closeAll();
        applyTimer.restart();
        status = "Applying…";
    }
    Timer { id: applyTimer; interval: 450
        onTriggered: {
            Dock.save({ widgets: win.flatten(win.zones), layout: "sections" });
            win.dirty = false; win.status = "Applied to the bar";
        } }
    Component.onCompleted: revert()
    onVisibleChanged: if (visible && !dirty) revert()
    // the live widget list changed elsewhere (Extensions page, a hand edit): follow it unless you have unsaved edits
    Connections { target: Dock; function onCfgChanged() { if (!win.dirty) win.revert(); } }

    // ---------------- drag & drop ----------------
    function hasSettings(id) { const m = manifests[baseId(id)]; return !!(m && (m.settings || m.options)); }
    property string dragId: ""
    property bool dragging: false
    function startDrag(id, item, mx, my) {
        dragId = id; dragging = true;
        const p = item.mapToItem(root, mx, my);
        ghost.x = p.x - ghost.width / 2; ghost.y = p.y - ghost.height / 2;
    }
    function moveDrag(item, mx, my) {
        const p = item.mapToItem(root, mx, my);
        ghost.x = p.x - ghost.width / 2; ghost.y = p.y - ghost.height / 2;
    }
    function endDrag() {
        if (dragging) ghost.Drag.drop();
        dragging = false; dragId = "";
    }

    // ---------------- visuals ----------------
    component Chip: Rectangle {
        id: chip
        property string wid: ""
        property bool inBar: true
        width: 74; height: 62; radius: 14
        color: ma.containsMouse && !win.dragging ? Theme.cardHover : Theme.control
        border.width: 1; border.color: win.dragId === wid ? Theme.accent : Theme.hairline
        opacity: win.dragging && win.dragId === wid ? 0.35 : 1
        Behavior on color { ColorAnimation { duration: 120 } }
        Column { anchors.centerIn: parent; spacing: 3; width: parent.width - 8
            Icon { anchors.horizontalCenter: parent.horizontalCenter; name: win.iconFor(chip.wid); size: 22; color: Theme.text }
            Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; textFormat: Text.PlainText
                text: win.nameFor(chip.wid); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10 } }
        MouseArea {
            id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: win.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property real sx: 0; property real sy: 0; property bool moved: false
            onPressed: m => { sx = m.x; sy = m.y; moved = false; }
            onPositionChanged: m => {
                if (!pressed) return;
                if (!moved && Math.hypot(m.x - sx, m.y - sy) > 14) { moved = true; win.startDrag(chip.wid, ma, m.x, m.y); }
                else if (moved) win.moveDrag(ma, m.x, m.y);
            }
            onReleased: { if (moved) win.endDrag(); else if (chip.inBar) { if (win.host) win.host.go("extensions", chip.wid); } else win.addDefault(chip.wid); }
        }
        // this widget has settings (click it to open them on the Extensions page)
        Icon { visible: chip.inBar && win.hasSettings(chip.wid); x: 6; y: 4; name: "tune"; size: 12; color: Theme.accent }
        // remove (bar chips only)
        Rectangle {
            visible: chip.inBar && ma.containsMouse && !win.dragging
            width: 18; height: 18; radius: 9; x: parent.width - 14; y: -4
            color: xma.containsMouse ? Theme.bad : Theme.windowBg; border.width: 1; border.color: Theme.hairlineHover
            Icon { anchors.centerIn: parent; name: "close"; size: 12; color: Theme.text }
            MouseArea { id: xma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.remove(chip.wid) }
        }
    }

    // a drop target: thin line that grows + lights up while a chip hovers over it
    component Slot: DropArea {
        id: slot
        property var target: ({})
        property bool vertical: true       // vertical line (between chips) vs horizontal bar (between segments)
        keys: ["w"]
        width: vertical ? (containsDrag ? 22 : 12) : 0
        height: 62
        Behavior on width { NumberAnimation { duration: 110 } }
        onDropped: drop => { drop.accept(); win.place(win.dragId, slot.target); }
        Rectangle { anchors.centerIn: parent; width: 3; height: parent.height - 8; radius: 2
            color: Theme.accent; opacity: slot.containsDrag ? 1 : (win.dragging ? 0.28 : 0) }
    }

    Flickable {
      id: pageFlick
      anchors.fill: parent
      contentHeight: root.height; clip: true; boundsBehavior: Flickable.StopAtBounds
      interactive: !win.dragging
      Item {
        id: root
        width: pageFlick.width
        height: Math.max(pageFlick.height, shelf.y + 230 + 24)     // a very full bar pushes the shelf down; the page scrolls

        // header
        Item { id: header; x: 28; y: 24; width: parent.width - 56; height: 48
            Text { anchors.verticalCenter: parent.verticalCenter; text: "Bar"; color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }
            Row { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 10
                Text { anchors.verticalCenter: parent.verticalCenter; text: win.status; color: Theme.good; font.family: Theme.font; font.pixelSize: 12 }
                PillButton { text: "Revert"; enabled: win.dirty; onClicked: win.revert() }
                PillButton { text: "Apply"; primary: true; enabled: win.dirty; onClicked: win.apply() }
            }
        }

        // the bar: three zones
        Column { id: bar; x: 28; y: 92; width: parent.width - 56; spacing: 10
            Repeater {
                model: win.zoneNames
                delegate: Rectangle {
                    id: zrow
                    required property var modelData
                    readonly property var segs: win.zones[modelData.k] || []
                    width: bar.width; height: Math.max(94, flow.implicitHeight + 28); radius: 18
                    color: Themes.withAlpha(Themes.c("bar"), 0.9); border.width: 1; border.color: Theme.hairline
                    Text { x: 16; y: 8; text: zrow.modelData.l.toUpperCase(); color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 1.2 }
                    Flow {
                        id: flow
                        x: 12; y: 26; width: parent.width - 24; spacing: 8
                        // drop target at the very start (new first segment)
                        Slot { target: ({ zone: zrow.modelData.k, seg: 0, idx: 0, newSeg: true }); visible: zrow.segs.length > 0 }
                        Repeater {
                            model: zrow.segs
                            delegate: Row {
                                id: segr
                                required property var modelData
                                required property int index
                                spacing: 0
                                Rectangle {   // one segment (wraps onto more lines when it is wider than the zone)
                                    readonly property real natural: 12 + segr.modelData.length * 86 + 10
                                    height: Math.max(62, inner.implicitHeight); radius: 16; color: Theme.card; border.width: 1; border.color: Theme.hairline
                                    width: Math.min(natural, flow.width - 56) + 12      // leaves room for the slots before and after it
                                    Flow { id: inner; x: 6; width: parent.width - 12; anchors.verticalCenter: parent.verticalCenter; spacing: 0
                                        Slot { target: ({ zone: zrow.modelData.k, seg: segr.index, idx: 0, newSeg: false }) }
                                        Repeater {
                                            model: segr.modelData
                                            delegate: Row {
                                                required property string modelData
                                                required property int index
                                                spacing: 0
                                                Chip { wid: modelData }
                                                Slot { target: ({ zone: zrow.modelData.k, seg: segr.index, idx: index + 1, newSeg: false }) }
                                            }
                                        }
                                    }
                                }
                                Slot { target: ({ zone: zrow.modelData.k, seg: segr.index + 1, idx: 0, newSeg: true }) }
                            }
                        }
                        // empty zone: one big target
                        Slot { visible: zrow.segs.length === 0; vertical: true; width: 160; height: 62
                            target: ({ zone: zrow.modelData.k, seg: 0, idx: 0, newSeg: true })
                            Rectangle { anchors.fill: parent; radius: 14; color: "transparent"; border.width: 1; border.color: Theme.hairlineHover
                                Icon { anchors.centerIn: parent; name: "add"; size: 20; color: Theme.textDim } } }
                    }
                }
            }
        }

        // shelf: available widgets (also the remove target)
        DropArea {
            id: shelf
            x: 28; y: bar.y + bar.height + 18; width: parent.width - 56; height: parent.height - y - 24
            keys: ["w"]
            onDropped: drop => { drop.accept(); if (win.dragId) win.remove(win.dragId); }
            Rectangle { anchors.fill: parent; radius: 18; color: shelf.containsDrag ? Qt.rgba(0.94, 0.33, 0.31, 0.14) : Theme.card
                border.width: 1; border.color: shelf.containsDrag ? Theme.bad : Theme.hairline
                Behavior on color { ColorAnimation { duration: 120 } } }
            Text { x: 16; y: 10; text: shelf.containsDrag ? "REMOVE" : "AVAILABLE"
                color: shelf.containsDrag ? Theme.bad : Theme.textDim; font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 1.2 }
            Flickable {
                x: 12; y: 32; width: parent.width - 24; height: parent.height - 42
                contentHeight: shelfFlow.implicitHeight; clip: true; boundsBehavior: Flickable.StopAtBounds
                Flow { id: shelfFlow; width: parent.width; spacing: 10
                    Repeater { model: win.available(); delegate: Chip { required property string modelData; wid: modelData; inBar: false } }
                }
            }
        }

        // the dragged chip
        Rectangle {
            id: ghost
            visible: win.dragging
            width: 74; height: 62; radius: 14
            color: Themes.withAlpha(Theme.accent, 0.28); border.width: 2; border.color: Theme.accent
            z: 100
            Drag.active: win.dragging
            Drag.keys: ["w"]
            Drag.hotSpot.x: width / 2; Drag.hotSpot.y: height / 2
            Column { anchors.centerIn: parent; spacing: 3; width: parent.width - 8
                Icon { anchors.horizontalCenter: parent.horizontalCenter; name: win.iconFor(win.dragId); size: 22 }
                Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; textFormat: Text.PlainText
                    text: win.dragId ? win.nameFor(win.dragId) : ""; color: Theme.text; font.family: Theme.font; font.pixelSize: 10 } }
        }
    }
  }
}
