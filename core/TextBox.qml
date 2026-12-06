import QtQuick

// Multi-line text input (JSON, pasted files, lists) with its own scrolling.
Rectangle {
    id: box
    property alias text: te.text
    property alias input: te
    property string hint: ""
    property bool mono: true
    property bool invalid: false
    implicitHeight: 120
    radius: 10
    color: Theme.control
    border.width: 1
    border.color: invalid ? Theme.bad : (te.activeFocus ? Theme.accent : Theme.hairline)

    Flickable {
        id: fl
        anchors.fill: parent; anchors.margins: 8
        contentWidth: width; contentHeight: te.implicitHeight
        clip: true; boundsBehavior: Flickable.StopAtBounds
        function ensureVisible(r) {
            if (contentY >= r.y) contentY = r.y;
            else if (contentY + height <= r.y + r.height) contentY = r.y + r.height - height;
        }
        TextEdit {
            id: te
            width: fl.width
            wrapMode: TextEdit.Wrap; selectByMouse: true
            color: Theme.text; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
            font.family: box.mono ? "monospace" : Theme.font; font.pixelSize: 12
            onCursorRectangleChanged: fl.ensureVisible(cursorRectangle)
        }
    }
    Text {
        visible: te.text === "" && !te.activeFocus
        x: 10; y: 8; width: parent.width - 20; wrapMode: Text.WordWrap
        text: box.hint; color: Theme.textDim; font.family: box.mono ? "monospace" : Theme.font; font.pixelSize: 12
    }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.NoButton; cursorShape: Qt.IBeamCursor }
}
