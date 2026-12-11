import QtQuick
import Quickshell.Io
import "../../core"
import "notes.js" as N

// A Markdown note in a plain-text TextEdit. With `buffer` it edits that note; with buffer null it shows `readOnlyText`
// (an Anytype page) with the same colours and Copy buttons, where boxes and Enter do nothing.
// - Colours: Highlight.qml (org.kde.syntaxhighlighting), through a Loader. Without that module the Loader logs one
//   error and the text stays plain.
// - The text is never bound to the buffer. The editor loads buffer.text on buffer.reloaded(), after a title or folder
//   change (unless the buffer still has the text on screen) and when the buffer itself changes (the undo history
//   starts over), and puts the cursor back where it was as far as the new text allows. Every change the user makes
//   goes to buffer.edit() at once, so a load never drops typing. Changes the editor makes itself while loading never
//   go to the buffer. Read-only until the buffer is ready.
// - The note's own characters: the TextEdit's `text` gives U+00A0 as a space and U+2028 / U+2029 as "\n". So the
//   editor keeps the text it loaded and puts only the part the user changed into it: a keystroke changes that
//   character and nothing else. "\r\n" and a lone "\r" are one line break in the TextEdit, so a note with them gets
//   "\n" line ends with its first edit.
// - A click on the [ ] or [x] of a list item, or Ctrl+Enter on its line, toggles the box with remove() + insert(), so
//   the TextEdit's own undo covers it. Those are two undo steps; Ctrl+Z (and Ctrl+Shift+Z) right after a toggle take
//   both at once.
// - Enter at the end of a list item starts the next one; Enter on an empty item ends the list (notes.js enterAction).
//   Shift+Enter is a plain line break.
// - Ctrl+click on an http(s) URL opens it. Each fenced code block has a Copy button at the right end of its opening
//   fence line. copyAll() copies the whole text (the pane's Copy all, for an Anytype page); copiedAll is true for a
//   moment once it is on the clipboard.
Item {
    id: ed
    property NoteBuffer buffer: null
    property string readOnlyText: ""
    // The cursor position. The pane keeps it per note and sets it back; a value past the end of the text is kept until
    // the note's text is in, then clamped.
    property int cursor: 0
    readonly property bool editable: !!buffer && buffer.ready
    readonly property bool copiedAll: d.copied === -2

    function focusText() {
        area.forceActiveFocus();
    }
    function copyAll() {
        copier.createObject(ed, { input: d.raw, line: -2 });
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
        // after the buffer has taken the new note: its text is "" until the read, or the same for the same file
        function onTitleChanged() { Qt.callLater(d.follow); }
        function onFolderChanged() { Qt.callLater(d.follow); }
    }

    QtObject {
        id: d
        property bool loading               // the editor replaces its text: not a change of the user's
        property bool batch                 // a toggle or its undo is half done: only the end result counts
        property bool syncing               // the cursor moves to ed.cursor
        // the text as the buffer has it from the editor, or gave it
        property string src
        // The note's text with "\n" line ends: as long as the TextEdit's text, which differs from it only where it
        // shows a character as another, so an offset into one is the same offset into the other.
        property string raw
        // the TextEdit's text when raw was last brought up to date
        property string shown
        // the last remove() + insert() pair, while the text is still what it left ({ before, after }); and the same
        // after Ctrl+Z
        property var undoPair: null
        property var redoPair: null
        // where the Copy buttons go: [{ line (of the opening fence, 0-based), y, h }]
        property var blocks: []
        property int copied: -1             // the line of the block whose button reads "Copied"; -2: copyAll()

        function clamp(p) {
            return Math.max(0, Math.min(p, area.length));
        }

        function load() {
            const t = ed.buffer ? ed.buffer.text : ed.readOnlyText;
            d.loading = true;
            // the text it already has is a no-op for the TextEdit, which would keep the undo history of the note before
            if (area.text === t) area.text = t === "" ? " " : "";
            area.text = t;
            area.cursorPosition = d.clamp(ed.cursor);
            d.src = t;
            d.shown = area.text;
            const lf = t.indexOf("\r") < 0 ? t : t.replace(/\r\n?/g, "\n");
            // anything else the TextEdit turns into more or fewer characters: its text from the first edit on
            d.raw = lf.length === d.shown.length ? lf : d.shown;
            d.undoPair = null;
            d.redoPair = null;
            d.loading = false;
            fl.ensureVisible(area.cursorRectangle);
            placeTimer.restart();
        }

        // a title or folder change: the buffer's text now, unless it is the one on screen (the same file)
        function follow() {
            if (ed.buffer && ed.buffer.text !== d.src) d.load();
        }

        // a change of the user's: into raw, and to the buffer
        function changed() {
            const t = area.text;
            if (t === d.shown) return;
            if (d.undoPair && t !== d.undoPair.after) d.undoPair = null;
            if (d.redoPair && t !== d.redoPair.before) d.redoPair = null;
            d.raw = d.splice(d.raw, d.shown, t);
            d.shown = t;
            if (!ed.editable) return;
            ed.buffer.edit(d.raw);
            d.src = d.raw;
        }

        // raw with the change from `was` to `now` (the TextEdit's text before and after) in it: the part between
        // their common start and their common end
        function splice(raw, was, now) {
            const n = Math.min(was.length, now.length);
            let p = 0;
            while (p < n && was.charCodeAt(p) === now.charCodeAt(p)) p++;
            let s = 0;
            while (s < n - p && was.charCodeAt(was.length - 1 - s) === now.charCodeAt(now.length - 1 - s)) s++;
            return raw.slice(0, p) + now.slice(p, now.length - s) + raw.slice(raw.length - s);
        }

        // [start, end) replaced with text as one change: remove() and insert() are two undo steps, which Ctrl+Z right
        // after takes at once (undo()). keep: the cursor stays where it was (a toggle); otherwise it ends after text.
        function replace(start, end, text, keep) {
            const before = area.text;
            const c = area.cursorPosition, sel = area.selectionStart !== area.selectionEnd;
            d.batch = true;
            area.remove(start, end);
            area.insert(start, text);
            if (keep && !sel) area.cursorPosition = c;
            d.batch = false;
            d.changed();
            d.undoPair = { before: before, after: area.text };
            d.redoPair = null;
        }

        // Ctrl+Z right after replace(): both of its steps. false: not right after, the TextEdit undoes as usual.
        function undo() {
            const r = d.undoPair;
            if (!r || area.text !== r.after) return false;
            d.batch = true;
            area.undo();
            if (area.text !== r.before && area.canUndo) area.undo();
            d.batch = false;
            d.changed();
            d.undoPair = null;
            d.redoPair = area.text === r.before ? r : null;
            return true;
        }

        function redo() {
            const r = d.redoPair;
            if (!r || area.text !== r.before) return false;
            d.batch = true;
            area.redo();
            if (area.text !== r.after && area.canRedo) area.redo();
            d.batch = false;
            d.changed();
            d.redoPair = null;
            d.undoPair = area.text === r.after ? r : null;
            return true;
        }

        // A tap toggles a box only when it lands on the box as drawn: positionAt() also gives the box's end for a tap
        // far right of an empty item such as "- [ ]".
        function tapBox(x, y) {
            if (!ed.editable) return;
            const b = N.checkboxHit(area.text, area.positionAt(x, y));
            if (!b) return;
            const r0 = area.positionToRectangle(b.start), r1 = area.positionToRectangle(b.end);
            if (r0.y === r1.y && x >= r0.x && x <= r1.x && y >= r0.y && y <= r0.y + r0.height)
                d.replace(b.start, b.end, b.replacement, true);
        }

        // Ctrl+click: the URL under the pointer, if the pointer is on the text (not right of the line's end)
        function openUrl(x, y) {
            const p = area.positionAt(x, y), r = area.positionToRectangle(p);
            if (Math.abs(x - r.x) > r.height || y < r.y || y > r.y + r.height) return;
            const u = N.urlAt(area.text, p);
            if (u !== "") Dock.launch(["xdg-open", u]);
        }

        // the code of the block whose opening fence is on `line`, as the note has it
        function copy(line) {
            const b = N.codeBlocks(area.text).find(x => x.line === line);
            if (b) copier.createObject(ed, { input: d.raw.slice(b.from, b.to), line: line });
        }

        function place() {
            const t = area.text;
            const out = N.codeBlocks(t).map(b => {
                // the opening fence's line ends right before `from`
                const r = area.positionToRectangle(t.lastIndexOf("\n", b.from - 2) + 1);
                return { line: b.line, y: r.y, h: r.height };
            });
            // a new model rebuilds every button
            if (JSON.stringify(out) !== JSON.stringify(d.blocks)) d.blocks = out;
        }
    }

    // The Copy buttons follow the text once typing pauses: codeBlocks() and positionToRectangle() over the whole note
    // on every keystroke cost more than the keystroke.
    Timer { id: placeTimer; interval: 150; onTriggered: d.place() }
    Timer { id: copiedTimer; interval: 1200; onTriggered: d.copied = -1 }

    // One wl-copy per copy, with the text on its stdin and never in argv: the journal logs a scope's command line, ps
    // shows it, and a long block is more than argv takes. Turning stdinEnabled off closes stdin once the text is
    // written; wl-copy then leaves a process of its own holding the clipboard and exits 0, and only then the button
    // reads "Copied".
    Component {
        id: copier
        Process {
            id: cp
            property string input
            property int line: -1
            command: Dock.scoped(["wl-copy"])
            stdinEnabled: true
            onStarted: {
                write(input);
                stdinEnabled = false;
            }
            onExited: code => {
                if (code !== 0) return;
                d.copied = line;
                copiedTimer.restart();
            }
            onRunningChanged: if (!running) Qt.callLater(() => cp.destroy())
            Component.onCompleted: running = true
        }
    }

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
                placeTimer.restart();
            }
            onWidthChanged: placeTimer.restart()
            onContentHeightChanged: placeTimer.restart()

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
                const sel = area.selectionStart !== area.selectionEnd;
                if (mods === Qt.ControlModifier) {
                    const b = ed.editable ? N.checkboxOnLine(area.text, area.cursorPosition) : null;
                    if (b) d.replace(b.start, b.end, b.replacement, true);
                    event.accepted = true;
                } else if (mods === Qt.ShiftModifier && ed.editable) {
                    // the TextEdit's own Shift+Enter puts a U+2028 line separator in the document
                    if (sel) d.replace(area.selectionStart, area.selectionEnd, "\n", false);
                    else area.insert(area.cursorPosition, "\n");
                    event.accepted = true;
                } else if (mods === Qt.NoModifier && ed.editable && !sel) {
                    const a = N.enterAction(area.text, area.cursorPosition);
                    if (!a) return;
                    if (a.kind === "insert") area.insert(area.cursorPosition, a.text);
                    else area.remove(a.start, a.end);
                    event.accepted = true;
                }
            }

            // Only the first tap of a double click: the second one selects a word and must not toggle the box back.
            TapHandler {
                id: boxTap
                acceptedButtons: Qt.LeftButton
                acceptedModifiers: Qt.NoModifier
                onTapped: (point, button) => {
                    if (boxTap.tapCount === 1) d.tapBox(point.position.x, point.position.y);
                }
            }
            TapHandler {
                id: linkTap
                acceptedButtons: Qt.LeftButton
                acceptedModifiers: Qt.ControlModifier
                onTapped: (point, button) => {
                    if (linkTap.tapCount === 1) d.openUrl(point.position.x, point.position.y);
                }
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
                    onClicked: d.copy(cb.modelData.line)
                }
            }
        }
    }

    Loader {
        source: "Highlight.qml"
        onLoaded: {
            item.attach(area);
            placeTimer.restart();
        }
    }
}
