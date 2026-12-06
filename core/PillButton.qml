import QtQuick

// Rounded text button.  <PillButton text: "Apply"; primary: true; onClicked: …>
Rectangle {
    id: pb
    property string text: ""
    property string icon: ""
    property bool primary: false
    property bool danger: false
    property bool small: false
    signal clicked()
    height: small ? 28 : 34
    width: row.implicitWidth + (small ? 20 : 28)
    radius: height / 2
    opacity: enabled ? 1 : 0.45
    color: primary ? (pma.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent)
         : (danger ? (pma.containsMouse ? Theme.bad : Qt.rgba(0.94, 0.33, 0.31, 0.22))
         : (pma.containsMouse ? Theme.cardHover : Theme.control))
    Behavior on color { ColorAnimation { duration: 120 } }
    Row {
        id: row
        anchors.centerIn: parent; spacing: 6
        Icon { visible: pb.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: pb.icon; size: pb.small ? 15 : 17
            color: pb.primary ? Theme.onAccent : Theme.text }
        Text { anchors.verticalCenter: parent.verticalCenter; text: pb.text; visible: pb.text !== ""
            color: pb.primary ? Theme.onAccent : Theme.text; font.family: Theme.font; font.pixelSize: pb.small ? 11 : 12
            font.weight: pb.primary ? Font.DemiBold : Font.Normal }
    }
    MouseArea { id: pma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pb.clicked() }
}
