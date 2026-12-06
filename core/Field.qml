import QtQuick

// One-line text input used by the settings window.  <Field text: "…"; hint: "placeholder"; secret: true>
// `edited` fires when you press Enter or leave the field and the text changed since it got focus.
Rectangle {
    id: fld
    property alias text: ti.text
    property alias input: ti
    property string hint: ""
    property int maxLen: 500
    property bool secret: false           // password-style dots (the eye button reveals)
    property bool revealed: false
    property bool mono: false
    property bool invalid: false
    signal accepted()
    signal edited(string text)
    property string _start: ""

    implicitWidth: 240
    height: 34; radius: 10
    color: Theme.control
    border.width: 1
    border.color: invalid ? Theme.bad : (ti.activeFocus ? Theme.accent : Theme.hairline)
    Behavior on border.color { ColorAnimation { duration: 120 } }

    TextInput {
        id: ti
        anchors { left: parent.left; right: eye.visible ? eye.left : parent.right; leftMargin: 10; rightMargin: 10; verticalCenter: parent.verticalCenter }
        clip: true; selectByMouse: true; maximumLength: fld.maxLen
        echoMode: fld.secret && !fld.revealed ? TextInput.Password : TextInput.Normal
        color: Theme.text; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
        font.family: fld.mono ? "monospace" : Theme.font; font.pixelSize: 12
        onActiveFocusChanged: { if (activeFocus) fld._start = text; else if (text !== fld._start) fld.edited(text); }
        onAccepted: { fld.accepted(); if (text !== fld._start) { fld._start = text; fld.edited(text); } }
    }
    Text {
        visible: ti.text === "" && !ti.activeFocus
        anchors { left: parent.left; right: parent.right; leftMargin: 10; rightMargin: 10; verticalCenter: parent.verticalCenter }
        elide: Text.ElideRight; text: fld.hint; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12
    }
    Item {
        id: eye
        visible: fld.secret
        width: 30; height: parent.height; anchors.right: parent.right
        Icon { anchors.centerIn: parent; name: fld.revealed ? "visibility_off" : "visibility"; size: 16; color: Theme.textDim }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: fld.revealed = !fld.revealed }
    }
}
