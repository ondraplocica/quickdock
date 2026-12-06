import QtQuick

// One setting: its label on the left, its control on the right.   SetRow { label: "Reserve space"; Toggle { … } }
// UI copy rule (see CLAUDE.md): one label, no description line. If the label is not enough, pick a better label or control.
Item {
    id: row
    property string label: ""
    default property alias control: slot.data
    width: parent ? parent.width : 400
    implicitHeight: Math.max(46, slot.childrenRect.height + 12)
    Text {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - slot.childrenRect.width - 24; elide: Text.ElideRight
        text: row.label; color: Theme.text; font.family: Theme.font; font.pixelSize: 13
    }
    Item {
        id: slot
        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
        width: childrenRect.width; height: childrenRect.height
    }
}
