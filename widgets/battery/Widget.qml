import QtQuick
import "../../core"

// Laptop battery. A machine without one gets no tile (zero width: the bar's Row skips it), so a config can be shared
// between a laptop and a desktop.
Tile {
    id: w
    visible: Battery.present
    implicitWidth: Battery.present ? row.implicitWidth + 24 : 0
    function toggle() { if (Battery.present) pop.open = !pop.open; }
    onClicked: toggle()

    Row {
        id: row
        anchors.centerIn: parent; spacing: 6
        Icon { anchors.verticalCenter: parent.verticalCenter; name: Battery.icon; size: 22; color: Battery.tint }
        Text { anchors.verticalCenter: parent.verticalCenter; text: Battery.percent + "%"; color: Battery.low ? Theme.bad : Theme.text
            font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Bold }
    }

    Popover {
        id: pop
        target: w
        panelWidth: 344
        panelHeight: col.implicitHeight + 32
        Column {
            id: col
            x: 16; y: 16; width: parent.width - 32
            spacing: 14
            Row {
                spacing: 14
                Item {
                    width: 64; height: 64
                    Ring { anchors.centerIn: parent; size: 64; thickness: 6; value: Battery.level; fill: Battery.tint; endDot: true }
                    Icon { anchors.centerIn: parent; name: Battery.plugged ? "bolt" : "battery_android_full"; size: 24; color: Battery.tint }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    Text { text: Battery.percent + "%"; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 26; font.weight: Font.Bold }
                    Text { text: Battery.status; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 13 }
                }
            }
            Row {
                id: stats
                width: parent.width; spacing: 8
                Repeater {
                    model: [ { l: Battery.charging ? "Charging at" : "Power draw", v: Battery.watts > 0.05 ? Battery.watts.toFixed(1) + " W" : "–" },
                             { l: "Battery health", v: Battery.health > 0 ? Battery.health + "%" : "–" } ]
                    delegate: Rectangle {
                        required property var modelData
                        width: (stats.width - stats.spacing) / 2; height: 52; radius: 14; color: Theme.tileFill
                        Column {
                            anchors.centerIn: parent
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.v; color: QsStyle.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.l; color: QsStyle.textDim; font.family: Theme.font; font.pixelSize: 10 }
                        }
                    }
                }
            }
            PowerModes { width: parent.width }
        }
    }
}
