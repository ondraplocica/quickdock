import QtQuick
import Quickshell
import "../../core"

// A field of the Commands and Shortcuts edit rows: one line (TextInput) or several (a TextEdit in a Flickable that
// keeps the cursor in view, growing up to maxLines), with a placeholder and an accent border while it has the keys.
// Tab goes to `next`; Ctrl+Enter is submit(), Esc cancel(), Enter in a one-line field accepted(). `value` is the text;
// setText() puts one in (the cursor at its end). Until the text is edited, `value` is exactly what setText() got: a
// TextEdit gives a no-break space back as a space and U+2028 as a line break, and an untouched field must not change
// the item.
Rectangle {
    id: f
    property string placeholder
    property bool multiline: false
    property bool mono: false
    property int maxLines: 5
    property color textColor: Theme.text
    property Item next: null
    readonly property string shown: f.multiline ? te.text : ti.text
    readonly property string value: f.shown === f.loadedAs ? f.loaded : f.shown
    // what setText() got, and what the editor made of it
    property string loaded: ""
    property string loadedAs: ""
    readonly property bool hasFocus: ti.activeFocus || te.activeFocus
    signal submit()
    signal cancel()
    signal accepted()

    function setText(t) {
        const s = String(t || "");
        f.loaded = s;
        f.loadedAs = s;
        ti.text = s;
        te.text = s;
        f.loadedAs = f.multiline ? te.text : ti.text;
        ti.cursorPosition = ti.length;
        te.cursorPosition = te.length;
    }
    function focusIn() {
        if (f.multiline) te.forceActiveFocus();
        else ti.forceActiveFocus();
    }

    readonly property real lineHeight: fm.height
    height: f.multiline ? Math.min(Math.max(te.contentHeight, f.lineHeight), f.lineHeight * f.maxLines) + 14 : 30
    radius: 8
    color: Theme.tileFill
    border.width: 1
    border.color: f.hasFocus ? Theme.accent : Theme.hairline
    Behavior on border.color { ColorAnimation { duration: Theme.fast } }

    FontMetrics {
        id: fm
        font: te.font
    }

    // keys both editors share
    function handleKey(event) {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && ctrl) {
            event.accepted = true;
            f.submit();
        } else if (event.key === Qt.Key_Tab && f.next) {
            event.accepted = true;
            f.next.focusIn();
        } else if (event.key === Qt.Key_Escape) {
            event.accepted = true;
            f.cancel();
        } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !f.multiline) {
            event.accepted = true;
            f.accepted();
        }
    }

    TextInput {
        id: ti
        visible: !f.multiline
        anchors { left: parent.left; leftMargin: 9; right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
        clip: true
        selectByMouse: true
        color: f.textColor
        selectionColor: Theme.accent
        selectedTextColor: Theme.onAccent
        font.family: f.mono ? "monospace" : Theme.font
        font.pixelSize: 13
        Keys.onPressed: event => f.handleKey(event)
    }
    Flickable {
        id: fl
        visible: f.multiline
        anchors { fill: parent; leftMargin: 9; rightMargin: 9; topMargin: 7; bottomMargin: 7 }
        clip: true
        contentWidth: width
        contentHeight: te.contentHeight
        boundsBehavior: Flickable.StopAtBounds
        function ensureVisible(r) {
            if (contentY >= r.y) contentY = r.y;
            else if (contentY + height <= r.y + r.height) contentY = r.y + r.height - height;
        }
        TextEdit {
            id: te
            width: fl.width
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            selectByMouse: true
            color: f.textColor
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: f.mono ? "monospace" : Theme.font
            font.pixelSize: 13
            onCursorRectangleChanged: fl.ensureVisible(cursorRectangle)
            Keys.onPressed: event => f.handleKey(event)
        }
    }
    Text {
        visible: f.shown === ""
        anchors { left: parent.left; leftMargin: 9; top: parent.top; topMargin: f.multiline ? 7 : (f.height - height) / 2 }
        text: f.placeholder
        color: Theme.textDim
        font: ti.font
    }
}
