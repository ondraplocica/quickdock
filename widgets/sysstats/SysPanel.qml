import QtQuick
import Quickshell
import "../../core"
import "sysstats.js" as S

// The sysstats dropdown: RAM and swap bars, 5 minutes of CPU and RAM, and the apps that use the most memory or CPU,
// with Lower / Restore and Close, then Other (everything the rows on show don't hold). A view of `host` (Widget.qml),
// which holds the figures and the rows and runs the actions.
Item {
    id: pane
    property var host
    property bool shown: false               // the dropdown is open: the graph is drawn only then
    property string sortBy: "ram"
    readonly property var m: host.meminfo
    readonly property var parts: S.breakdown(m)
    readonly property bool hasSwap: m.swapTotal > 0
    readonly property int maxRows: 8
    readonly property int rowH: 40
    readonly property int buttonsW: 132      // Restore + Close?, or an error; the columns before it line up
    implicitHeight: col.implicitHeight + 32

    // The rows on show live in a ListModel that is updated in place, so a click never lands on a delegate that a
    // refresh replaced. While the pointer is on the list (or a Close is armed) their order holds: figures change,
    // a row that went goes, and nothing moves under the pointer.
    readonly property var sorted: host.rows.slice().sort((a, b) => sortBy === "cpu" ? b.cpu - a.cpu || b.ram - a.ram
                                                                                     : b.ram - a.ram)
    readonly property bool holding: listHover.hovered || host.armed !== ""
    property var byKey: ({})                 // key -> the host's row (parts, for the buttons)
    property real shownRam: 0
    readonly property real otherRam: host.otherRam + host.rows.reduce((a, r) => a + r.ram, 0) - shownRam
    ListModel { id: rowModel }
    onSortedChanged: sync()
    onHoldingChanged: if (!holding) sync()
    Component.onCompleted: sync()
    function sync() {
        const next = sorted.slice(0, maxRows), map = {};
        let order = next;
        if (holding) {
            order = [];
            for (let i = 0; i < rowModel.count; i++) {
                const k = rowModel.get(i).key, r = sorted.find(x => x.key === k);
                if (r) order.push(r);
            }
            for (const r of next) if (order.length < maxRows && !order.some(x => x.key === r.key)) order.push(r);
        }
        for (const r of order) map[r.key] = r;
        byKey = map;
        for (let i = 0; i < order.length; i++) {
            const v = { key: order[i].key, name: order[i].name, icon: order[i].icon, ram: order[i].ram, cpu: order[i].cpu };
            if (i < rowModel.count) rowModel.set(i, v); else rowModel.append(v);
        }
        if (rowModel.count > order.length) rowModel.remove(order.length, rowModel.count - order.length);
        shownRam = order.reduce((a, r) => a + r.ram, 0);
    }

    function gbKb(kb) { return (kb / 1048576).toFixed(1); }

    component Bar: Item {
        id: bar
        property var segs: []                // [{ v, c }], v as a share of the whole
        width: parent.width; height: 8
        Rectangle { anchors.fill: parent; radius: 4; color: Theme.tileFill }
        Row {
            anchors.fill: parent
            Repeater {
                model: bar.segs
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: Math.max(0, Math.min(1, modelData.v)) * bar.width; height: bar.height
                    color: modelData.c
                    radius: index === 0 ? 4 : 0
                }
            }
        }
    }
    component Figure: Text {
        color: Theme.text; font.family: Theme.font; font.pixelSize: 12; textFormat: Text.PlainText
    }
    component Dim: Text {
        color: Theme.textDim; font.family: Theme.font; font.pixelSize: 11; textFormat: Text.PlainText
    }

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        spacing: 8

        // RAM
        Item { width: parent.width; height: 18
            Row { spacing: 8; anchors.verticalCenter: parent.verticalCenter
                Dim { text: "RAM"; anchors.baseline: ramUsed.baseline }
                Figure { id: ramUsed; text: pane.gbKb(pane.parts.used) + " / " + pane.gbKb(pane.m.total) + " GB"
                    color: host.memTint } }
            Figure { anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: pane.gbKb(pane.m.available) + " GB free" } }
        Bar { segs: pane.m.total > 0 ? [{ v: pane.parts.used / pane.m.total, c: host.level > 0 ? host.memTint : Theme.accent },
                                        { v: pane.parts.cache / pane.m.total, c: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35) }] : [] }
        Row { spacing: 12
            Repeater {
                model: [{ l: "used", c: host.level > 0 ? host.memTint : Theme.accent },
                        { l: "cache", c: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35) },
                        { l: "free", c: Theme.tileFill }]
                delegate: Row { required property var modelData; spacing: 4
                    Rectangle { width: 8; height: 8; radius: 4; color: modelData.c; anchors.verticalCenter: parent.verticalCenter }
                    Dim { text: modelData.l } }
            } }

        // Swap, only when there is some
        Item { visible: pane.hasSwap; width: parent.width; height: visible ? 18 : 0
            Row { spacing: 8; anchors.verticalCenter: parent.verticalCenter
                Dim { text: "Swap"; anchors.baseline: swapUsed.baseline }
                Figure { id: swapUsed; text: pane.gbKb(pane.m.swapTotal - pane.m.swapFree) + " / " + pane.gbKb(pane.m.swapTotal) + " GB" } } }
        Bar { visible: pane.hasSwap; height: visible ? 8 : 0
            segs: pane.hasSwap ? [{ v: (pane.m.swapTotal - pane.m.swapFree) / pane.m.swapTotal, c: Theme.textDim }] : [] }

        // 5 minutes of CPU and RAM
        Item { width: parent.width; height: 18
            Row { spacing: 14; anchors.verticalCenter: parent.verticalCenter
                Row { spacing: 5
                    Rectangle { width: 10; height: 2; color: host.tint; anchors.verticalCenter: parent.verticalCenter }
                    Dim { text: "CPU" }
                    Figure { text: Math.round(host.cpu) + "%" } }
                Row { spacing: 5
                    Rectangle { width: 10; height: 2; color: host.level > 0 ? host.memTint : Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                    Dim { text: "RAM" }
                    Figure { text: Math.round(host.mem) + "%" } } } }
        Canvas {
            id: graph
            width: parent.width; height: 64
            readonly property var cpuH: host.hist
            readonly property var memH: host.memHist
            onCpuHChanged: if (pane.shown) requestPaint()
            onMemHChanged: if (pane.shown) requestPaint()
            Connections { target: pane; function onShownChanged() { if (pane.shown) graph.requestPaint(); } }
            onPaint: {
                const c = getContext("2d"); c.reset();
                c.fillStyle = Theme.tileFill; c.fillRect(0, 0, width, height);
                const line = (h, col) => {
                    if (h.length < 2) return;
                    const st = width / (host.samples - 1), x0 = width - (h.length - 1) * st;
                    const y = v => height - Math.max(0, Math.min(100, v)) / 100 * (height - 4) - 2;
                    c.beginPath(); c.moveTo(x0, y(h[0]));
                    for (let i = 1; i < h.length; i++) c.lineTo(x0 + i * st, y(h[i]));
                    c.strokeStyle = col; c.lineWidth = 1.5; c.stroke();
                };
                line(memH, host.level > 0 ? host.memTint : Theme.accent);
                line(cpuH, host.tint);
            }
        }

        // the apps
        Segmented { options: [{ l: "Memory", v: "ram" }, { l: "CPU", v: "cpu" }]; current: pane.sortBy; itemWidth: 90
            onPicked: v => pane.sortBy = v }
        Item { visible: host.appsError !== ""; width: parent.width; height: visible ? pane.rowH : 0
            Figure { anchors.verticalCenter: parent.verticalCenter; text: host.appsError; color: Theme.bad } }
        Column {
            width: parent.width
            visible: host.appsError === ""
            HoverHandler { id: listHover }
            Repeater {
                model: rowModel
                delegate: Item {
                    id: r
                    required property string key
                    required property string name
                    required property string icon
                    required property real ram
                    required property real cpu
                    readonly property var row: pane.byKey[key]
                    width: col.width; height: pane.rowH
                    readonly property bool armed: host.armed === key
                    readonly property bool closing: !!host.closing[key]
                    readonly property string err: host.errors[key] ? host.errors[key].text : ""
                    HoverHandler { id: hov; onHoveredChanged: if (!hovered && r.armed) host.armed = "" }
                    Rectangle { anchors.fill: parent; radius: 10; color: hov.hovered ? Theme.tileFillHover : "transparent" }
                    Image { id: ic; x: 6; anchors.verticalCenter: parent.verticalCenter; width: 22; height: 22
                        sourceSize: Qt.size(44, 44); smooth: true; mipmap: true
                        source: r.icon ? Quickshell.iconPath(r.icon, true) : ""
                        visible: status === Image.Ready }
                    Icon { x: 7; anchors.verticalCenter: parent.verticalCenter; visible: !ic.visible; name: "apps"; size: 20; color: Theme.textDim }
                    Dim { id: cpuCol; width: 34; anchors { right: parent.right; rightMargin: pane.buttonsW + 6
                            verticalCenter: parent.verticalCenter }
                        horizontalAlignment: Text.AlignRight; text: Math.round(r.cpu) + "%" }
                    Figure { id: ramCol; width: 52; anchors { right: cpuCol.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        horizontalAlignment: Text.AlignRight; text: host.gb(r.ram) + " GB" }
                    Figure { anchors { left: parent.left; leftMargin: 36; right: ramCol.left; rightMargin: 8
                            verticalCenter: parent.verticalCenter }
                        elide: Text.ElideRight; text: r.name; font.pixelSize: 13 }
                    Row {
                        anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                        spacing: 4
                        Dim { visible: r.err !== ""; anchors.verticalCenter: parent.verticalCenter; text: r.err; color: Theme.bad }
                        PillButton { small: true; visible: r.err === "" && !!r.row && host.canLower(r.row)
                            text: r.row && host.isLowered(r.row) ? "Restore" : "Lower"
                            onClicked: host.lowerOrRestore(r.row) }
                        PillButton { small: true; visible: r.err === "" && !!r.row && host.canClose(r.row); danger: r.armed
                            enabled: !r.closing
                            text: r.armed || r.closing ? "Close?" : "Close"
                            onClicked: host.pressClose(r.row) }
                    }
                }
            }
        }
        Item { visible: host.appsError === ""; width: parent.width; height: visible ? 28 : 0
            Dim { x: 36; anchors.verticalCenter: parent.verticalCenter; text: "Other"; font.pixelSize: 13 }
            Figure { width: 52; anchors { right: parent.right; rightMargin: pane.buttonsW + 46; verticalCenter: parent.verticalCenter }
                horizontalAlignment: Text.AlignRight; text: host.gb(Math.max(0, pane.otherRam)) + " GB"; color: Theme.textDim } }
    }
}
