import QtQuick

// The power-mode switch (Saver / Balanced / Performance), filling its width.
Row {
    id: pm
    visible: Battery.hasModes
    height: 34
    spacing: 6
    Repeater {
        model: Battery.modes
        delegate: Rectangle {
            id: m
            required property var modelData
            readonly property bool sel: Battery.mode === modelData.v
            width: (pm.width - (Battery.modes.length - 1) * pm.spacing) / Battery.modes.length
            height: pm.height; radius: height / 2
            color: sel ? QsStyle.sliderFill : QsStyle.trackFill
            Behavior on color { ColorAnimation { duration: 140 } }
            Row {
                anchors.centerIn: parent; spacing: 5
                Icon { anchors.verticalCenter: parent.verticalCenter; name: m.modelData.i; size: 16; color: m.sel ? QsStyle.onAccent : QsStyle.text }
                Text { anchors.verticalCenter: parent.verticalCenter; text: m.modelData.l; color: m.sel ? QsStyle.onAccent : QsStyle.text
                    font.family: Theme.font; font.pixelSize: 11; font.weight: Font.Medium }
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Battery.setMode(m.modelData.v) }
        }
    }
}
