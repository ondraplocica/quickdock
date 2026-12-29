import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import "../../core"

Tile {
    id: w
    implicitWidth: icons.implicitWidth + 28

    // ---------- state ----------
    property bool powerOpen: false
    property string listOpen: ""             // the list under the tiles: "wifi", "bt" or none
    property string uptimeText: ""
    property real brightness: 0
    property bool hasBacklight: false
    readonly property string user: Quickshell.env("USER") || "user"
    property string fullName: user

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [w.sink, w.source] }
    readonly property real vol: sink && sink.audio ? sink.audio.volume : 0
    readonly property bool volMuted: sink && sink.audio ? sink.audio.muted : false
    readonly property real micVol: source && source.audio ? source.audio.volume : 0
    readonly property bool micMuted: source && source.audio ? source.audio.muted : true
    readonly property var bt: Bluetooth.defaultAdapter
    readonly property var btConnected: bt ? bt.devices.values.filter(d => d.connected) : []

    function toggle() { if (!pop.open) pollNow(); pop.open = !pop.open; }
    // Fold the power row / device list only after the dropdown has faded out, so nothing jumps on reopen.
    Timer { id: resetPage; interval: 450; onTriggered: { w.powerOpen = false; w.devOpen = false; w.listOpen = ""; } }
    Connections { target: pop; function onOpenChanged() { if (pop.open) Quick.opening = ""; Quick.watch(pop.open); if (pop.open) { resetPage.stop(); w.step = 0; revealTimer.restart(); } else resetPage.restart(); } }
    Component.onDestruction: if (pop.open) Quick.watch(false)
    onClicked: toggle()
    // `ipc call dock settings quicksettings` and the gear in the footer: the settings window
    function openSettings() { pop.open = false; Dock.openSettings("general", ""); }
    function pollNow() { pUp.running = true; pBright.running = true; }   // Quick's states: Quick.watch
    function run(cmd) { Quickshell.execDetached(cmd); }
    function later() { repoll.restart(); }
    Timer { id: repoll; interval: 1200; onTriggered: w.pollNow() }
    // Quick polls its own states (see Quick.watch); network and battery push theirs
    Timer { interval: 8000; running: pop.open; repeat: true; onTriggered: w.pollNow() }

    function setMicVol(v) { if (source && source.audio) { source.audio.volume = v; if (source.audio.muted && v > 0) source.audio.muted = false; } }
    readonly property var mp: Mpris.players.values.find(x => x.isPlaying) ?? Mpris.players.values[0] ?? null
    function setVol(v) { if (sink && sink.audio) { sink.audio.volume = v; if (sink.audio.muted && v > 0) sink.audio.muted = false; } }
    // 3% per wheel notch; a touchpad sends many small steps, so it moves in proportion
    WheelHandler { acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: e => w.setVol(Math.max(0, Math.min(1, w.vol + e.angleDelta.y / 120 * 0.03))) }

    function nodeName(n) { return n ? (n.description || n.nickname || n.name || "") : ""; }
    // ---- audio device dropdowns (output / input) ----
    property bool devOpen: false
    property int step: 0                    // staggered entrance: modules appear one after another when the panel opens
    Timer { id: revealTimer; interval: 55; repeat: true; onTriggered: { w.step++; if (w.step > 10) stop(); } }
    property string devKind: "out"          // "out" | "in"
    readonly property var hwNodes: Pipewire.nodes.values.filter(n => !n.isStream)
    PwObjectTracker { objects: w.hwNodes }  // bind them so `properties` (media.class) is readable
    function mediaClass(n) { return (n.properties && n.properties["media.class"]) || ""; }
    function listFor(kind) {
        const c = hwNodes.filter(n => { const k = mediaClass(n); return kind === "out" ? (k ? k === "Audio/Sink" : n.isSink) : (k ? k === "Audio/Source" : (!n.isSink && !/monitor/i.test(n.name || ""))); });
        return c.filter(n => !/driver/i.test(n.name || "") && !/driver/i.test(nodeName(n))).sort((x, y) => nodeName(x).localeCompare(nodeName(y)));
    }
    function toggleDev(kind) { if (devOpen && devKind === kind) devOpen = false; else { devKind = kind; devOpen = true; } }
    function selectDevice(kind, n) {
        if (kind === "out") Pipewire.preferredDefaultAudioSink = n; else Pipewire.preferredDefaultAudioSource = n;
        devOpen = false;
    }
    function action(arg) { resetPage.stop(); step = 99; if (arg === "out" || arg === "in") { devKind = arg; devOpen = true; } if (arg === "wifi" || arg === "bt") listOpen = arg; pop.open = true; }   // `ipc call dock action quicksettings out`
    Connections { target: Dock; function onCloseAll() { w.devOpen = false; } }

    // What the panel shows: module order, hidden modules and the tiles of each zone all come from
    // widgetConfig.quicksettings (see core/QsLayout.qml); the defaults are the original fixed panel.
    // Edit them in the quick-settings builder (footer pencil, or `ipc call dock qsbuilder`).
    readonly property var lay: QsLayout.view()
    PanelWidgets { panelOpen: pop.visible; ids: QsLayout.widgets(w.lay) }
    function modVisible(m) {
        switch (m) {
        case "shortcuts": return lay.shortcuts.length > 0;
        case "display": return hasBacklight;
        case "battery": return Battery.present;
        case "player": return mp !== null;
        }
        return true;    // top / sound / mic
    }
    readonly property var visibleModules: lay.order.filter(m => lay.hiddenMods.indexOf(m) < 0 && modVisible(m))
    function tileSub(id) {
        if (Quick.busy(id)) return "Working…";
        switch (id) {
        case "vpn": return Quick.vpnOn ? "Tailscale" : "Off";
        case "dnd": return Quick.dndOn ? "Do Not Disturb" : "Off";
        }
        return Quick.hasState(id) ? (Quick.isOn(id) ? "On" : "Off") : "";
    }
    function tileIcon(id) { const m = Quick.meta(id); return m ? m.icon : "bolt"; }

    // ---------- backends ----------
    Process { id: pUp; command: ["sh", "-c", "cut -d' ' -f1 /proc/uptime"]
        stdout: StdioCollector { onStreamFinished: {
            const s = Math.floor(parseFloat(text)), d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
            const part = (n, u) => n + " " + u + (n === 1 ? "" : "s");
            w.uptimeText = "up " + (d ? part(d, "day") + ", " : "") + (h ? part(h, "hour") + ", " : "") + part(m, "minute");
        } } }
    Process { id: pBright; running: true; command: ["sh", "-c", "brightnessctl -m -c backlight 2>/dev/null | head -1"]
        stdout: StdioCollector { onStreamFinished: {
            const f = text.trim().split(",");
            w.hasBacklight = f.length >= 4;
            if (w.hasBacklight && !pSetBright.running && !brightFlush.running && w.pendingBright < 0) w.brightness = parseInt(f[3]) / 100;
        } } }
    property int pendingBright: -1
    Process { id: pSetBright
        onRunningChanged: if (!running && w.pendingBright >= 0) brightFlush.restart() }
    Timer { id: brightFlush; interval: 25; onTriggered: w.flushBrightness() }
    function flushBrightness() {
        if (pSetBright.running || pendingBright < 0) return;
        const p = pendingBright;
        pendingBright = -1;
        pSetBright.command = ["brightnessctl", "-c", "backlight", "set", p + "%"];
        pSetBright.running = true;
    }
    function setBrightness(v) {
        w.brightness = v;
        pendingBright = Math.max(1, Math.round(v * 100));
        if (!pSetBright.running && !brightFlush.running) flushBrightness();
    }
    Process { id: pName; command: ["sh", "-c", "getent passwd $USER | cut -d: -f5 | cut -d, -f1"]; running: true
        stdout: StdioCollector { onStreamFinished: if (text.trim()) w.fullName = text.trim() } }
    // ---------- dock tile ----------
    Row {
        id: icons
        anchors.centerIn: parent; spacing: 12
        Icon { name: Wifi.icon; size: 22; color: Wifi.online ? Theme.text : Theme.textDim }
        Icon { name: w.volMuted || w.vol === 0 ? "volume_off" : (w.vol < 0.4 ? "volume_down" : "volume_up"); size: 22 }
        Icon { name: w.bt && w.bt.enabled ? "bluetooth" : "bluetooth_disabled"; size: 22; color: w.bt && w.bt.enabled ? Theme.text : Theme.textDim }
    }

    // ---- macOS-style building blocks ----
    // Card: a tonal Material surface (primary container when `lit`), translucent with the panel opacity.
    component Card: Rectangle {
        id: card
        property bool lit: false
        default property alias content: inner.data
        radius: Theme.square ? 10 : QsStyle.cardRadius
        color: card.lit ? QsStyle.cardOn : QsStyle.onGlass(QsWindow.window) ? QsStyle.cardGlass : QsStyle.card
        Behavior on color { ColorAnimation { duration: 140 } }
        Item { id: inner; anchors.fill: parent }
    }
    // a widget's own tile, live, over its name (or its icon while it has nothing to show)
    component WidgetFace: Column {
        id: wf
        property string tid: ""
        readonly property alias plain: lt.plain
        readonly property alias lit: lt.lit
        anchors.centerIn: parent
        width: parent.width - 12; spacing: 3
        Item {
            width: parent.width; height: lt.implicitHeight
            LiveTile { id: lt; anchors.centerIn: parent; widgetId: wf.tid.slice(2); maxWidth: wf.width }
            Dot { visible: !lt.live; anchors.centerIn: parent; size: 36; icon: w.tileIcon(wf.tid) }
        }
        Text { textFormat: Text.PlainText; width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
            text: Quick.label(wf.tid); color: QsStyle.text; font.family: Theme.font; font.pixelSize: 10; font.weight: Font.Medium }
    }
    component Dot: Rectangle {
        id: dot
        property string icon: ""
        property bool on: false
        property int size: 32
        width: size; height: size; radius: size / 2
        color: dot.on ? QsStyle.dotOn : QsStyle.onGlass(QsWindow.window) ? QsStyle.iconBgGlass : QsStyle.iconBg
        Behavior on color { ColorAnimation { duration: 140 } }
        Icon { anchors.centerIn: parent; name: dot.icon; size: Math.round(dot.size * 0.54); filled: dot.on
            color: dot.on ? QsStyle.onDot : QsStyle.textDim }
        onOnChanged: pop2.restart()
        SequentialAnimation {   // little spring when toggled
            id: pop2
            NumberAnimation { target: dot; property: "scale"; to: 1.14; duration: 110; easing.type: Easing.OutQuad }
            NumberAnimation { target: dot; property: "scale"; to: 1; duration: 240; easing.type: Easing.OutBack }
        }
    }
    component DeviceList: Column {
        id: dl
        property string kind: "out"
        visible: w.devOpen && w.devKind === kind
        width: parent ? parent.width : 0
        spacing: 2
        Repeater {
            model: dl.visible ? w.listFor(dl.kind) : []
            delegate: Rectangle {
                id: dr
                required property var modelData
                readonly property bool cur: dl.kind === "out" ? modelData === w.sink : modelData === w.source
                width: dl.width; height: 34; radius: 10
                color: cur ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18) : (dm.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                Behavior on color { ColorAnimation { duration: 120 } }
                Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: dl.kind === "out" ? "volume_up" : "mic"; size: 17; color: dr.cur ? Theme.accent : Theme.textDim }
                Text { textFormat: Text.PlainText; x: 34; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 34 - 30; elide: Text.ElideRight
                    text: w.nodeName(dr.modelData); color: QsStyle.text; font.family: Theme.font; font.pixelSize: 12; font.weight: dr.cur ? Font.DemiBold : Font.Normal }
                Icon { visible: dr.cur; anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter } name: "check"; size: 17; color: Theme.accent }
                MouseArea { id: dm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: w.selectDevice(dl.kind, dr.modelData) }
            }
        }
        Text { visible: dl.visible && w.listFor(dl.kind).length === 0; text: "No devices found"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 12; topPadding: 4 }
    }

    // module: connectivity card + top tiles (zones.conn / zones.top)
    function tileAct(t) {
        if (t.id === "wifi") { if (Wifi.enabled && listOpen === "wifi") listOpen = ""; Wifi.toggle(); }
        else if (t.id === "bt") { if (bt) { if (bt.enabled && listOpen === "bt") listOpen = ""; bt.enabled = !bt.enabled; } }
        else if (t.tile) Quick.toggle(t.id);
    }
    // module: top block -- Network, Bluetooth, then every tile of zones.conn and zones.top, as equal tiles in two columns
    Component { id: cTop
        Flow {   // wraps: two equal tiles per row, an odd last tile spans the full row
            id: tg
            property int rank: 0
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > tg.rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            width: parent.width; spacing: 10
            readonly property var tiles: {
                const mk = id => ({ id: id, tile: true, icon: w.tileIcon(id), title: Quick.label(id), sub: w.tileSub(id), on: Quick.isOn(id) });
                // the wired tile makes room for Wi-Fi on a laptop that is not plugged into a network
                const net = [];
                if (Wifi.wired || !Wifi.hasWifi) net.push({ id: "eth", tile: false, icon: "settings_ethernet", title: "Network", sub: Wifi.wired ? "Ethernet" : "Disconnected", on: Wifi.wired });
                if (Wifi.hasWifi) net.push({ id: "wifi", tile: false, more: true, icon: Wifi.enabled ? "wifi" : "wifi_off", title: "Wi-Fi", sub: Wifi.status, on: Wifi.enabled });
                return net.concat([
                    { id: "bt", tile: false, more: !!w.bt, icon: w.bt && w.bt.enabled ? "bluetooth" : "bluetooth_disabled", title: "Bluetooth",
                      sub: w.bt && w.bt.enabled ? (w.btConnected.length ? w.btConnected.map(d => d.name).join(", ") : "On") : "Off", on: w.bt ? w.bt.enabled : false }
                ]).concat(w.lay.conn.map(mk)).concat(w.lay.topWide !== "" ? [mk(w.lay.topWide)] : []).concat(w.lay.topSquares.map(mk));
            }
            Repeater {
                model: tg.tiles
                delegate: Card {
                    id: tc
                    required property var modelData
                    required property int index
                    lit: modelData.on
                    // an odd last tile spans the full row
                    width: (tg.tiles.length % 2 === 1 && index === tg.tiles.length - 1) ? tg.width : (tg.width - tg.spacing) / 2
                    height: 70
                    scale: tcm.pressed ? 0.97 : 1
                    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutBack } }
                    readonly property bool widget: Quick.isWidget(modelData.id)
                    border.width: tcf.item && tcf.item.lit ? 1 : 0; border.color: Theme.accent
                    Loader { id: tcf; anchors.fill: parent; active: tc.widget; sourceComponent: Item { readonly property alias lit: tcw.lit; readonly property alias plain: tcw.plain; WidgetFace { id: tcw; tid: tc.modelData.id } } }
                    Dot { visible: !tc.widget; x: 12; anchors.verticalCenter: parent.verticalCenter; size: 40; icon: tc.modelData.icon; on: tc.modelData.on }
                    Column { visible: !tc.widget; x: 62; anchors.verticalCenter: parent.verticalCenter; width: parent.width - (tc.modelData.more ? 92 : 70)
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: tc.modelData.title; color: QsStyle.ink(tc.modelData.on)
                            font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: tc.modelData.sub; color: QsStyle.inkDim(tc.modelData.on)
                            font.family: Theme.font; font.pixelSize: 11 } }
                    MouseArea { id: tcm; anchors.fill: parent; enabled: !(tcf.item && tcf.item.plain); cursorShape: Qt.PointingHandCursor; onClicked: w.tileAct(tc.modelData) }
                    // Wi-Fi and Bluetooth: the tile switches it, the chevron lists the networks or devices
                    Rectangle { visible: tc.modelData.more === true; width: 26; height: 26; radius: 13
                        anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                        color: tcx.containsMouse ? Qt.rgba(0.5, 0.5, 0.5, 0.28) : "transparent"
                        Icon { anchors.centerIn: parent; name: "expand_more"; size: 20; color: QsStyle.ink(tc.modelData.on); rotation: w.listOpen === tc.modelData.id && tc.modelData.on ? 180 : 0
                            Behavior on rotation { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } } }
                        MouseArea { id: tcx; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!tc.modelData.on) { w.tileAct(tc.modelData); w.listOpen = tc.modelData.id; }
                                else w.listOpen = w.listOpen === tc.modelData.id ? "" : tc.modelData.id;
                            } } }
                }
            }
            Card {
                visible: w.listOpen === "wifi" && Wifi.hasWifi && Wifi.enabled
                width: tg.width; height: nets.implicitHeight + 16
                WifiList { id: nets; x: 8; y: 8; width: parent.width - 16; scanning: pop.open && w.listOpen === "wifi" && Wifi.enabled }
            }
            Card {
                visible: w.listOpen === "bt" && !!w.bt && w.bt.enabled
                width: tg.width; height: devs.implicitHeight + 16
                BtList { id: devs; x: 8; y: 8; width: parent.width - 16; scanning: pop.open && w.listOpen === "bt" && !!w.bt && w.bt.enabled }
            }
        }
    }

    // module: shortcuts grid (zones.shortcuts)
    Component { id: cShortcuts
        Flow {   // up to four cards per row; with fewer than four they share the row evenly
            id: sg
            property int rank: 0
            readonly property var widths: QsLayout.cardWidths(w.lay.shortcuts.map(id => {
                const s = Quick.isWidget(id) ? Quick.hosted[id.slice(2)] : null;
                return s ? s.natural * 0.85 : 0;
            }), width, spacing)
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > sg.rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            width: parent.width; spacing: 10
            Repeater {
                model: w.lay.shortcuts
                delegate: Card {
                    id: st1
                    required property string modelData
                    required property int index
                    readonly property bool widget: Quick.isWidget(modelData)
                    lit: Quick.isOn(modelData)
                    border.width: stf.item && stf.item.lit ? 1 : 0; border.color: Theme.accent
                    width: sg.widths[index] || 0; height: 76
                    Loader { id: stf; anchors.fill: parent; active: st1.widget; sourceComponent: Item { readonly property alias lit: stw.lit; readonly property alias plain: stw.plain; WidgetFace { id: stw; tid: st1.modelData } } }
                    scale: stm.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutBack } }
                    Column { visible: !st1.widget; anchors.centerIn: parent; spacing: 5; width: parent.width - 8
                        Dot { anchors.horizontalCenter: parent.horizontalCenter; size: 36; icon: w.tileIcon(st1.modelData); on: Quick.isOn(st1.modelData) }
                        Text { textFormat: Text.PlainText; anchors.horizontalCenter: parent.horizontalCenter; width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                            text: Quick.label(st1.modelData); color: QsStyle.ink(Quick.isOn(st1.modelData)); font.family: Theme.font; font.pixelSize: 10; font.weight: Font.Medium } }
                    MouseArea { id: stm; anchors.fill: parent; enabled: !(stf.item && stf.item.plain); cursorShape: Qt.PointingHandCursor; onClicked: Quick.toggle(st1.modelData) }
                }
            }
        }
    }

    // module: Display (only with a real backlight)
    Component { id: cDisplay
        Card {
            property int rank: 0
            implicitHeight: height
            width: parent.width; height: dispCol.implicitHeight + 22
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            Column { id: dispCol; x: 12; y: 10; width: parent.width - 24; spacing: 6
                Item { width: parent.width; height: 20
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "Display"; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                    Text { anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: Math.round(w.brightness * 100) + "%"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 } }
                MacSlider { width: parent.width; icon: "brightness_medium"; iconClickable: false; value: w.brightness
                    onMoved: v => w.setBrightness(v) } }
        }
    }
    // module: Battery (only with a laptop battery)
    Component { id: cBattery
        Card {
            property int rank: 0
            implicitHeight: height
            width: parent.width; height: batCol.implicitHeight + 22
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            Column { id: batCol; x: 12; y: 10; width: parent.width - 24; spacing: 8
                Item { width: parent.width; height: 22
                    Row { anchors.verticalCenter: parent.verticalCenter; spacing: 6
                        Icon { anchors.verticalCenter: parent.verticalCenter; name: Battery.icon; size: 18; color: Battery.tint }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: Battery.percent + "%"; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold } }
                    Text { anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: Battery.status; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 } }
                PowerModes { width: parent.width } }
        }
    }
    // module: Sound
    Component { id: cSound
        Card {
            property int rank: 0
            implicitHeight: height
            width: parent.width; height: soundCol.implicitHeight + 22
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            Column { id: soundCol; x: 12; y: 10; width: parent.width - 24; spacing: 6
                Row { width: parent.width; height: 20
                    Text { anchors.verticalCenter: parent.verticalCenter; width: parent.width - sdev.width - 6; text: "Sound"; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                    Rectangle { id: sdev; anchors.verticalCenter: parent.verticalCenter; height: 22; width: Math.min(200, sdl.implicitWidth + 40); radius: 11
                        color: sdm.containsMouse || (w.devOpen && w.devKind === "out") ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Text { id: sdl; textFormat: Text.PlainText; anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            width: Math.min(150, implicitWidth); elide: Text.ElideRight; text: w.nodeName(w.sink) || "No output"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 }
                        Icon { anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } name: "expand_more"; size: 16; color: Theme.text
                            rotation: w.devOpen && w.devKind === "out" ? 180 : 0
                            Behavior on rotation { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } } }
                        MouseArea { id: sdm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: w.toggleDev("out") } }
                }
                MacSlider { width: parent.width; icon: w.volMuted || w.vol === 0 ? "volume_off" : (w.vol < 0.4 ? "volume_down" : "volume_up"); value: w.vol; dim: w.volMuted
                    onMoved: v => w.setVol(v)
                    onIconClicked: { if (w.sink && w.sink.audio) w.sink.audio.muted = !w.sink.audio.muted; } }
                DeviceList { kind: "out" }
            }
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.RightButton; onClicked: w.toggleDev("out") }
        }
    }
    // module: Microphone
    Component { id: cMic
        Card {
            property int rank: 0
            implicitHeight: height
            width: parent.width; height: micCol.implicitHeight + 22
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            Column { id: micCol; x: 12; y: 10; width: parent.width - 24; spacing: 6
                Row { width: parent.width; height: 20
                    Text { anchors.verticalCenter: parent.verticalCenter; width: parent.width - mdev.width - 6; text: "Microphone"; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                    Rectangle { id: mdev; anchors.verticalCenter: parent.verticalCenter; height: 22; width: Math.min(200, mdl.implicitWidth + 40); radius: 11
                        color: mdm.containsMouse || (w.devOpen && w.devKind === "in") ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Text { id: mdl; textFormat: Text.PlainText; anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            width: Math.min(150, implicitWidth); elide: Text.ElideRight; text: w.nodeName(w.source) || "No input"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 }
                        Icon { anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } name: "expand_more"; size: 16; color: Theme.text
                            rotation: w.devOpen && w.devKind === "in" ? 180 : 0
                            Behavior on rotation { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } } }
                        MouseArea { id: mdm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: w.toggleDev("in") } }
                }
                MacSlider { width: parent.width; icon: w.micMuted ? "mic_off" : "mic"; value: w.micVol; dim: w.micMuted
                    onMoved: v => w.setMicVol(v)
                    onIconClicked: { if (w.source && w.source.audio) w.source.audio.muted = !w.source.audio.muted; } }
                DeviceList { kind: "in" }
            }
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.RightButton; onClicked: w.toggleDev("in") }
        }
    }
    // module: Now Playing
    Component { id: cPlayer
        Card {
            property int rank: 0
            implicitHeight: height
            width: parent.width; height: 76
            opacity: w.step > rank ? 1 : 0
            transform: Translate { y: w.step > rank ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 280 } }
            Row { x: 12; anchors.verticalCenter: parent.verticalCenter; spacing: 12; width: parent.width - 24
                Rectangle { width: 52; height: 52; radius: 10; clip: true; color: Qt.rgba(1, 1, 1, 0.1); anchors.verticalCenter: parent.verticalCenter
                    Image { anchors.fill: parent; fillMode: Image.PreserveAspectCrop; asynchronous: true; source: w.mp ? (w.mp.trackArtUrl || "") : "" }
                    Icon { anchors.centerIn: parent; name: "music_note"; size: 22; color: QsStyle.textDim; visible: !w.mp || !w.mp.trackArtUrl } }
                Column { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 52 - 12 - 108 - 12
                    Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: w.mp ? (w.mp.trackTitle || "Unknown") : ""; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                    Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: w.mp ? (w.mp.trackArtist || "") : ""; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 } }
                Row { anchors.verticalCenter: parent.verticalCenter; spacing: 0
                    IconButton { width: 34; height: 34; radius: 17; icon: "skip_previous"; onClicked: { if (w.mp) w.mp.previous(); } }
                    IconButton { width: 34; height: 34; radius: 17; icon: w.mp && w.mp.isPlaying ? "pause" : "play_arrow"; onClicked: { if (w.mp) w.mp.togglePlaying(); } }
                    IconButton { width: 34; height: 34; radius: 17; icon: "skip_next"; onClicked: { if (w.mp) w.mp.next(); } } }
            }
        }
    }

    Popover {
        id: pop
        target: w
        fancy: true
        bare: true
        panelWidth: 360
        panelHeight: qs.implicitHeight + 28

        Item {
            anchors.fill: parent

            // ---- the panel: one tonal Material surface; translucent when Panel opacity < 100% (Hyprland blurs behind it) ----
            // (while the popover shows glass, the popover draws the glass panel instead)
            Rectangle {
                anchors.fill: parent
                visible: !pop.glassShown
                radius: Theme.square ? 12 : QsStyle.panelRadius
                color: QsStyle.panel
                border.width: 1; border.color: QsStyle.panelEdge
            }

            // ======== quick settings (macOS Control Center style) ========
            Column {
                id: qs
                width: parent.width - 28; y: 14; x: 14
                spacing: 10

                // ---- modules, in the order set in the builder (widgetConfig.quicksettings.order / hidden) ----
                Repeater {
                    model: w.visibleModules
                    delegate: Loader {
                        id: modLoader
                        required property string modelData
                        required property int index
                        width: qs.width     // height follows the module's implicitHeight (an explicit height would resize the item)
                        sourceComponent: ({ top: cTop, shortcuts: cShortcuts, display: cDisplay, battery: cBattery, sound: cSound, mic: cMic, player: cPlayer })[modelData]
                        onLoaded: item.rank = Qt.binding(() => modLoader.index)
                    }
                }

                Row {   // power menu (two-step: nothing happens until you pick one)
                    visible: w.powerOpen
                    width: parent.width; spacing: 8
                    Repeater {
                        model: [ { l: "Suspend", i: "bedtime", c: ["systemctl", "suspend"] },
                                 { l: "Reboot", i: "restart_alt", c: ["systemctl", "reboot"] },
                                 { l: "Power off", i: "power_settings_new", c: ["systemctl", "poweroff"] } ]
                        delegate: Rectangle {
                            required property var modelData
                            width: (parent.width - 16) / 3; height: 40; radius: 20
                            color: pm.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07)
                            Row { anchors.centerIn: parent; spacing: 6
                                Icon { name: modelData.i; size: 17; color: Theme.accent }
                                Text { text: modelData.l; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 12 } }
                            MouseArea { id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { pop.open = false; Dock.launch(modelData.c); } }
                        }
                    }
                }

                // ---- footer: who you are + keep awake / lock / power / settings / edit ----
                Row {
                    opacity: w.step > w.visibleModules.length ? 1 : 0
                    transform: Translate { y: w.step > w.visibleModules.length ? 0 : 12; Behavior on y { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } } }
                    Behavior on opacity { NumberAnimation { duration: 280 } }
                    width: parent.width; height: 38; spacing: 8
                    Item {
                        id: av
                        width: 34; height: 34; anchors.verticalCenter: parent.verticalCenter
                        Rectangle { id: avMask; anchors.fill: parent; radius: 17; visible: false; layer.enabled: true }
                        Rectangle { anchors.fill: parent; radius: 17; color: Theme.accent
                            Text { anchors.centerIn: parent; text: w.fullName.split(" ").map(x => x[0]).slice(0, 2).join("").toUpperCase()
                                color: "#101218"; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Bold } }
                        Image {
                            anchors.fill: parent; fillMode: Image.PreserveAspectCrop; asynchronous: true
                            source: (w.config.avatar ? "file://" + w.config.avatar : "file:///var/lib/AccountsService/icons/" + w.user)
                            visible: status === Image.Ready
                            layer.enabled: true
                            layer.effect: MultiEffect { maskEnabled: true; maskSource: avMask; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }
                        }
                    }
                    Column { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 34 - 8 - 4 * 32 - 3 * 4 - 8
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: w.fullName; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 12; font.weight: Font.DemiBold }
                        Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: w.uptimeText; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 10 } }
                    Row { anchors.verticalCenter: parent.verticalCenter; spacing: 4
                        IconButton { width: 32; height: 32; radius: 16; icon: "lock"; onClicked: { pop.open = false; w.run(["dms", "ipc", "call", "lock", "lock"]); } }
                        IconButton { width: 32; height: 32; radius: 16; icon: "power_settings_new"; active: w.powerOpen; onClicked: w.powerOpen = !w.powerOpen }
                        IconButton { width: 32; height: 32; radius: 16; icon: "settings"; onClicked: w.openSettings() }
                        IconButton { width: 32; height: 32; radius: 16; icon: "edit"; onClicked: { pop.open = false; Dock.openSettings("quick", ""); } }
                    }
                }
            }
        }
    }
}
