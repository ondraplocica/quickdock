import QtQuick
import Quickshell.Bluetooth

// Bluetooth devices: click a known one to connect or disconnect it, a new one to pair and connect it. Looks for new
// devices only while `scanning`. Devices that show a code to type need a pairing agent, so those fail here.
Column {
    id: bl
    property bool scanning: false
    property string trying: ""             // address of the device last clicked, for its error
    property string error: ""
    readonly property int shown: 6
    readonly property var adapter: Bluetooth.defaultAdapter
    // connected first, then paired, then new ones; nameless devices (beacons) are left out
    readonly property var devices: !adapter ? [] : adapter.devices.values.filter(d => d.paired || d.connected || d.deviceName !== "").sort((a, b) =>
        (b.connected - a.connected) || (b.paired - a.paired) || a.name.localeCompare(b.name))
    spacing: 2

    onScanningChanged: { trying = ""; error = ""; if (adapter) adapter.discovering = scanning; }
    Component.onDestruction: if (scanning && adapter) adapter.discovering = false

    function icon(d) {
        const i = d.icon || "";
        return /head(set|phones)/.test(i) ? "headphones" : /audio|speaker/.test(i) ? "speaker" : /mouse/.test(i) ? "mouse"
            : /keyboard/.test(i) ? "keyboard" : /gaming/.test(i) ? "sports_esports" : /phone/.test(i) ? "smartphone"
            : /computer/.test(i) ? "computer" : "bluetooth";
    }
    function pick(d) {
        error = "";
        trying = d.address;
        if (d.connected) d.disconnect();
        else if (d.paired) d.connect();
        else if (d.pairing) d.cancelPair();
        else d.pair();
    }

    Flickable {
        width: parent.width
        height: Math.min(contentHeight, bl.shown * 38)
        contentHeight: list.implicitHeight
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: list
            width: parent.width
            spacing: 2
            Repeater {
                model: bl.devices
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    readonly property bool mine: bl.trying === modelData.address
                    readonly property bool busy: modelData.pairing || modelData.state === BluetoothDeviceState.Connecting
                        || modelData.state === BluetoothDeviceState.Disconnecting
                    property bool connecting: false
                    width: list.width; height: 36; radius: 12
                    color: modelData.connected ? Qt.rgba(QsStyle.accent.r, QsStyle.accent.g, QsStyle.accent.b, 0.18)
                        : (rm.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Connections {
                        target: row.modelData
                        function onPairedChanged() {      // paired from here: trust it, so it reconnects by itself later
                            if (!row.mine || !row.modelData.paired) return;
                            row.modelData.trusted = true;
                            row.modelData.connect();
                        }
                        function onPairingChanged() { if (!row.modelData.pairing) pairEnd.restart(); }
                        function onStateChanged() {
                            const s = row.modelData.state;
                            if (row.connecting && s === BluetoothDeviceState.Disconnected && row.mine) bl.error = "Could not connect";
                            row.connecting = s === BluetoothDeviceState.Connecting;
                        }
                    }
                    // `paired` may arrive just after `pairing` ends
                    Timer { id: pairEnd; interval: 500; onTriggered: if (row.mine && !row.modelData.paired) bl.error = "Could not pair" }
                    Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: bl.icon(row.modelData); size: 18
                        color: row.modelData.connected ? QsStyle.accent : QsStyle.textDim }
                    Text { textFormat: Text.PlainText; x: 36; width: parent.width - 36 - tail.width - 16; anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight; text: row.modelData.name; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 12
                        font.weight: row.modelData.connected ? Font.DemiBold : Font.Normal }
                    Row {
                        id: tail
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Text { anchors.verticalCenter: parent.verticalCenter
                            readonly property bool failed: bl.error !== "" && row.mine && !row.busy
                            text: row.busy ? "Working…" : failed ? bl.error
                                : row.modelData.connected ? (row.modelData.batteryAvailable ? Math.round(row.modelData.battery * 100) + "%" : "")
                                : row.modelData.paired ? "Paired" : "New"
                            visible: text !== ""; color: failed ? Theme.bad : QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 }
                        Icon { anchors.verticalCenter: parent.verticalCenter; visible: row.modelData.connected; name: "check"; size: 15; color: QsStyle.accent }
                    }
                    MouseArea { id: rm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bl.pick(row.modelData) }
                }
            }
        }
    }
    Text { visible: bl.devices.length === 0; text: "Searching…"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 12 }
}
