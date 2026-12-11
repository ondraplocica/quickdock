import QtQuick
import "../../core"
import "notes.js" as N

// A Markdown note in a plain-text TextEdit. With `buffer` it edits that note; with buffer null it shows `readOnlyText`
// (an Anytype page) with the same colours and Copy buttons, where boxes and Enter do nothing.
// - Colours: Highlight.qml (org.kde.syntaxhighlighting), through a Loader. Without that module the Loader logs one
//   error and the text stays plain.
// - The text is never bound to the buffer. The editor loads buffer.text on buffer.reloaded(), after a title or folder
//   change and when the buffer itself changes (the undo history starts over), and puts the cursor back where it was as
//   far as the new text allows. Every change the user makes goes to buffer.edit() at once, so a load never drops
//   typing. Changes the editor makes itself while loading never go to the buffer. Read-only until the buffer is ready.
// - A click on the [ ] or [x] of a list item, or Ctrl+Enter on its line, toggles the box with remove() + insert(), so
//   the TextEdit's own undo covers it. Those are two undo steps; Ctrl+Z (and Ctrl+Shift+Z) right after a toggle take
//   both at once.
// - Enter at the end of a list item starts the next one; Enter on an empty item ends the list (notes.js enterAction).
//   Shift+Enter is a plain line break.
// - Ctrl+click on an http(s) URL opens it. Each fenced code block has a Copy button at the right end of its opening
//   fence line.
Item {
    id: ed
    property NoteBuffer buffer: null
    property string readOnlyText: ""
    // The cursor position. The pane keeps it per note and sets it back; a value past the end of the text is kept until
    // the note's text is in, then clamped.
    property int cursor: 0
    readonly property bool editable: !!buffer && buffer.ready

    function focusText() {
        area.forceActiveFocus();
    }

    onCursorChanged: {
        if (d.loading || cursor === area.cursorPosition) return;
        d.syncing = true;
        area.cursorPosition = d.clamp(cursor);
        d.syncing = false;
    }
    onBufferChanged: d.load()
    onReadOnlyTextChanged: if (!buffer) d.load()
    Component.onCompleted: d.load()

    Connections {
        target: ed.buffer
        function onReloaded() { d.load(); }
        // after the buffer has taken the new note (its text "" and not ready, or unchanged for the same file)
        function onTitleChanged() { Qt.callLater(d.load); }
        function onFolderChanged() { Qt.callLater(d.load); }
    }

    QtObject {
        id: d
        property bool loading               // the editor replaces its text: not a change of the user's
        property bool batch                 // a toggle or its undo is half done: only the end result counts
        property bool syncing               // the cursor moves to ed.cursor
        // The text as the buffer has it from the editor (or gave it): a change only counts when the text differs.
        // area.text can differ from buffer.text without an edit: the TextEdit turns "\r\n" into "\n".
        property string shown
        // the last box toggle, while the text is still what it left ({ before, after }); and the same after Ctrl+Z
        property var undoToggle: null
        property var redoToggle: null
        // fenced code blocks and where their Copy button goes: [{ line, from, to, y, h }]
        property var blocks: []
        property int copied: -1             // the line of the block whose button reads "Copied"

        function clamp(p) {
            return Math.max(0, Math.min(p, area.length));
        }

        function load() {
            const t = ed.buffer ? ed.buffer.text : ed.readOnlyText;
            d.loading = true;
            // the same text is a no-op for the TextEdit, which would keep the undo history of the note before
            if (area.text === t) area.text = t + " ";
            area.text = t;
            area.cursorPosition = d.clamp(ed.cursor);
            d.shown = area.text;
            d.undoToggle = null;
            d.redoToggle = null;
            d.loading = false;
            fl.ensureVisible(area.cursorRectangle);
            d.later();
        }

        // a change of the user's: to the buffer
        function changed() {
            const t = area.text;
            if (t === d.shown) return;
            if (d.undoToggle && t !== d.undoToggle.after) d.undoToggle = null;
            if (d.redoToggle && t !== d.redoToggle.before) d.redoToggle = null;
            d.shown = t;
            if (ed.editable) ed.buffer.edit(t);
        }

        function toggle(b) {
            const before = area.text;
            const c = area.cursorPosition, sel = area.selectionStart !== area.selectionEnd;
            d.batch = true;
            area.remove(b.start, b.end);
            area.insert(b.start, b.replacement);
            if (!sel) area.cursorPosition = c;
            d.batch = false;
            d.changed();
            d.undoToggle = { before: before, after: area.text };
            d.redoToggle = null;
        }

        // Ctrl+Z right after a toggle: both of its steps. false: not after a toggle, the TextEdit undoes as usual.
        function undo() {
            const r = d.undoToggle;
            if (!r || area.text !== r.after) return false;
            d.batch = true;
            area.undo();
            if (area.text !== r.before && area.canUndo) area.undo();
            d.batch = false;
            d.changed();
            d.undoToggle = null;
            d.redoToggle = area.text === r.before ? r : null;
            return true;
        }

        function redo() {
            const r = d.redoToggle;
            if (!r || area.text !== r.before) return false;
            d.batch = true;
            area.redo();
            if (area.text !== r.after && area.canRedo) area.redo();
            d.batch = false;
            d.changed();
            d.redoToggle = null;
            d.undoToggle = area.text === r.after ? r : null;
            return true;
        }

        // A tap toggles a box only when it lands on the box as drawn: positionAt() also gives the box's end for a tap
        // far right of an empty item such as "- [ ]".
        function tapBox(x, y) {
            if (!ed.editable) return;
            const b = N.checkboxHit(area.text, area.positionAt(x, y));
            if (!b) return;
            const r0 = area.positionToRectangle(b.start), r1 = area.positionToRectangle(b.end);
            if (r0.y === r1.y && x >= r0.x && x <= r1.x && y >= r0.y && y <= r0.y + r0.height) d.toggle(b);
        }

        // Ctrl+click: the URL under the pointer, if the pointer is on the text (not right of the line's end)
        function openUrl(x, y) {
            const p = area.positionAt(x, y), r = area.positionToRectangle(p);
            if (Math.abs(x - r.x) > r.height || y < r.y || y > r.y + r.height) return;
            const u = N.urlAt(area.text, p);
            if (u !== "") Dock.launch(["xdg-open", u]);
        }

        function copy(b) {
            // "--": a block can start with "-", which wl-copy would read as an option
            Dock.launch(["wl-copy", "--", area.text.slice(b.from, b.to)]);
            d.copied = b.line;
            copiedTimer.restart();
        }

        // Copy buttons follow the text a moment later: once per batch of changes, not on every keystroke
        function later() {
            Qt.callLater(d.place);
        }

        function place() {
            const t = area.text;
            const out = N.codeBlocks(t).map(b => {
                // the opening fence's line ends right before `from`
                const r = area.positionToRectangle(t.lastIndexOf("\n", b.from - 2) + 1);
                return { line: b.line, from: b.from, to: b.to, y: r.y, h: r.height };
            });
            if (JSON.stringify(out) !== JSON.stringify(d.blocks)) d.blocks = out;
        }
    }

    Timer { id: copiedTimer; interval: 1200; onTriggered: d.copied = -1 }

    Flickable {
        id: fl
        anchors.fill: parent
        contentWidth: width
        contentHeight: area.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        function ensureVisible(r) {
            if (contentY >= r.y) contentY = r.y;
            else if (contentY + height <= r.y + r.height) contentY = r.y + r.height - height;
        }

        TextEdit {
            id: area
            width: fl.width
            // a click below the last line still lands in the editor
            height: Math.max(implicitHeight, fl.height)
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            readOnly: !ed.editable
            selectByMouse: true
            selectByKeyboard: true
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: Theme.font
            font.pixelSize: 13
            onCursorRectangleChanged: fl.ensureVisible(cursorRectangle)
            onCursorPositionChanged: if (!d.loading && !d.syncing) ed.cursor = cursorPosition
            onTextChanged: {
                if (d.loading) return;
                if (!d.batch) d.changed();
                d.later();
            }
            onWidthChanged: d.later()
            onContentHeightChanged: d.later()

            Keys.onPressed: event => {
                // nothing to undo while not editable: a load cleared the history, and a note that isn't ready
                // must not change
                if (event.matches(StandardKey.Undo)) {
                    event.accepted = !ed.editable || d.undo();
                    return;
                }
                if (event.matches(StandardKey.Redo)) {
                    event.accepted = !ed.editable || d.redo();
                    return;
                }
                if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter) return;
                const mods = event.modifiers & ~Qt.KeypadModifier;
                const plain = ed.editable && area.selectionStart === area.selectionEnd;
                if (mods === Qt.ControlModifier) {
                    const b = ed.editable ? N.checkboxOnLine(area.text, area.cursorPosition) : null;
                    if (b) d.toggle(b);
                    event.accepted = true;
                } else if (mods === Qt.ShiftModifier && plain) {
                    // the TextEdit's own Shift+Enter puts a U+2028 line separator in the document
                    area.insert(area.cursorPosition, "\n");
                    event.accepted = true;
                } else if (mods === Qt.NoModifier && plain) {
                    const a = N.enterAction(area.text, area.cursorPosition);
                    if (!a) return;
                    if (a.kind === "insert") area.insert(area.cursorPosition, a.text);
                    else area.remove(a.start, a.end);
                    event.accepted = true;
                }
            }

            TapHandler {
                acceptedButtons: Qt.LeftButton
                acceptedModifiers: Qt.NoModifier
                onTapped: (point, button) => d.tapBox(point.position.x, point.position.y)
            }
            TapHandler {
                acceptedButtons: Qt.LeftButton
                acceptedModifiers: Qt.ControlModifier
                onTapped: (point, button) => d.openUrl(point.position.x, point.position.y)
            }
        }

        Repeater {
            model: d.blocks
            delegate: Rectangle {
                id: cb
                required property var modelData
                x: area.width - width - 4
                y: modelData.y + (modelData.h - height) / 2
                height: Math.min(20, modelData.h + 2)
                width: label.implicitWidth + 16
                radius: height / 2
                color: cma.containsMouse ? Theme.cardHover : Theme.control
                Text {
                    id: label
                    anchors.centerIn: parent
                    text: d.copied === cb.modelData.line ? "Copied" : "Copy"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 11
                }
                MouseArea {
                    id: cma
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: d.copy(cb.modelData)
                }
            }
        }
    }

    Loader {
        source: "Highlight.qml"
        onLoaded: {
            item.attach(area);
            d.later();
        }
    }
}
