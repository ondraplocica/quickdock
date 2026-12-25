import QtQuick
import Quickshell.Networking

// Wi-Fi networks in range: click to join (asks for a password the first time), click the connected one to leave it.
// Scans only while `scanning`. Networks that need a user name (company, eduroam) open NetworkManager's own editor.
Column {
    id: wl
    property bool scanning: false
    property string asking: ""             // the network whose password field is open
    property string trying: ""             // the network last clicked, for its error
    property string error: ""
    readonly property int shown: 6
    spacing: 2

    onScanningChanged: { asking = ""; trying = ""; error = ""; }
    Binding { target: Wifi.wifi; when: Wifi.wifi !== null; property: "scannerEnabled"; value: wl.scanning; restoreMode: Binding.RestoreNone }
    Component.onDestruction: if (Wifi.wifi) Wifi.wifi.scannerEnabled = false

    function ask(n) { trying = n.name; asking = n.name; }
    function pick(n) {
        error = "";
        if (n.connected) { n.disconnect(); return; }
        if (asking === n.name) { asking = ""; return; }
        asking = "";
        trying = n.name;
        if (n.known || Wifi.isOpen(n)) n.connect();
        else if (Wifi.takesPassword(n)) ask(n);
        else { Dock.closeAll(); Dock.launch(["nm-connection-editor", "--create", "--type=802-11-wireless"]); }
    }

    Flickable {
        width: parent.width
        height: Math.min(contentHeight, wl.shown * 38 + (wl.asking !== "" ? 44 : 0))
        contentHeight: list.implicitHeight
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: list
            width: parent.width
            spacing: 2
            Repeater {
                model: Wifi.networks
                delegate: Column {
                    id: row
                    required property var modelData
                    readonly property bool asked: wl.asking === modelData.name
                    readonly property bool busy: modelData.stateChanging
                    width: list.width
                    spacing: 4
                    Connections {
                        target: row.modelData
                        function onConnectionFailed(reason) {
                            if (wl.trying !== row.modelData.name) return;
                            const auth = reason === ConnectionFailReason.NoSecrets || reason === ConnectionFailReason.WifiAuthTimeout;
                            wl.error = auth ? "Wrong password" : "Could not connect";
                            if (auth && Wifi.takesPassword(row.modelData)) wl.ask(row.modelData);
                        }
                    }
                    Rectangle {
                        width: parent.width; height: 36; radius: 12
                        color: row.modelData.connected ? Qt.rgba(QsStyle.accent.r, QsStyle.accent.g, QsStyle.accent.b, 0.18)
                            : (rm.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: Wifi.signalIcon(row.modelData.signalStrength); size: 18
                            color: row.modelData.connected ? QsStyle.accent : QsStyle.textDim }
                        Text { textFormat: Text.PlainText; x: 36; width: parent.width - 36 - tail.width - 16; anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight; text: row.modelData.name; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 12
                            font.weight: row.modelData.connected ? Font.DemiBold : Font.Normal }
                        Row {
                            id: tail
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            spacing: 6
                            Text { anchors.verticalCenter: parent.verticalCenter
                                readonly property bool failed: wl.error !== "" && wl.trying === row.modelData.name && !row.busy
                                text: row.busy ? "Working…" : failed ? wl.error : (row.modelData.known && !row.modelData.connected ? "Saved" : "")
                                visible: text !== ""; color: failed ? Theme.bad : QsStyle.textDim; font.family: Theme.font; font.pixelSize: 11 }
                            Icon { anchors.verticalCenter: parent.verticalCenter; visible: row.modelData.connected || !Wifi.isOpen(row.modelData)
                                name: row.modelData.connected ? "check" : "lock"; size: 15; color: row.modelData.connected ? QsStyle.accent : QsStyle.textDim }
                        }
                        MouseArea { id: rm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: wl.pick(row.modelData) }
                    }
                    Loader {   // the password field exists only while asked for
                        width: parent.width
                        active: row.asked
                        visible: active
                        sourceComponent: Rectangle {
                            implicitHeight: 38
                            radius: 19
                            color: QsStyle.trackFill
                            border.width: 1; border.color: pw.activeFocus ? QsStyle.accent : "transparent"
                            function join() {
                                if (pw.text.length < 8) return;     // WPA passwords are at least 8 characters
                                wl.error = "";
                                row.modelData.connectWithPsk(pw.text);
                                wl.asking = "";
                            }
                            TextInput {
                                id: pw
                                anchors { left: parent.left; leftMargin: 14; right: go.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                clip: true; echoMode: TextInput.Password
                                color: QsStyle.text; selectionColor: QsStyle.accent; selectedTextColor: QsStyle.onAccent
                                font.family: Theme.font; font.pixelSize: 13
                                Component.onCompleted: forceActiveFocus()
                                onAccepted: parent.join()
                                Keys.onEscapePressed: wl.asking = ""
                            }
                            Text { visible: pw.text === ""; anchors.fill: pw; verticalAlignment: Text.AlignVCenter; text: "Password"
                                color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 13 }
                            IconButton { id: go; anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                                width: 30; height: 30; radius: 15; icon: "arrow_forward"; active: pw.text.length >= 8; onClicked: parent.join() }
                        }
                    }
                }
            }
        }
    }
    Text { visible: Wifi.networks.length === 0; text: "Searching…"; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 12 }
}
