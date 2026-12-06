import QtQuick

// On/off switch.  <Toggle checked: x; onToggled: v => …>   (it does not flip itself: bind `checked` to your state)
Rectangle {
    id: sw
    property bool checked: false
    signal toggled(bool value)
    width: 40; height: 22; radius: 11
    color: checked ? Theme.accent : Theme.control
    border.width: 1; border.color: checked ? Theme.accent : Theme.hairlineHover
    Behavior on color { ColorAnimation { duration: 140 } }
    Rectangle {
        width: 16; height: 16; radius: 8; y: 3
        x: sw.checked ? sw.width - width - 3 : 3
        color: sw.checked ? Theme.onAccent : Theme.text
        Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.toggled(!sw.checked) }
}
