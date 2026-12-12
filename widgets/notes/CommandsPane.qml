import QtQuick
import Quickshell
import "../../core"
import "lists.js" as L

// The notes dropdown's Commands view: the commands of `store` (a ListStore of kind "commands"), each with its name, its
// command in a chip and its explanation, and a search over all three. The selected row (Up and Down in the search, or
// a click) and the hovered row show Terminal, Copy and Edit. In the search, Enter is Terminal for the selected row and
// Ctrl+Enter is Copy; Esc clears the search, and with the search empty the key is not taken.
// Terminal opens a new terminal with the command typed in, not run, and asks the owner to close the dropdown
// (launched()): its focus grab would keep the keys from the terminal.
// Edit and + open an edit row, in place of the row or at the top. While it is open the list stays as it was, so a
// reload (a hand edit, a sync) neither moves nor drops it, and the search takes no typing; the list is filled again
// when it closes. Done with nothing changed closes it without a write. When lists.py finds the command changed or
// gone (code "changed"), the row stays open with what was typed and Done then adds it as a new command; a delete that
// finds it so deletes nothing, and the row closes on the list as it is now.
Item {
    id: pane
    property ListStore store: null
    signal launched()

    // the keys go to the search, or to the open edit row
    function focusSearch() {
        if (d.editing && d.editRow) d.editRow.focusIn();
        else searchInput.forceActiveFocus();
    }

    // a dropdown showing glass: lighter fills (WRITING_WIDGETS.md, "What you get for free")
    readonly property color fill: !!QsWindow.window && QsWindow.window.glassShown === true ? Theme.glassFill : Theme.tileFill
    readonly property int pad: 12

    onStoreChanged: d.relist()
    Component.onCompleted: d.relist()
    Connections {
        target: pane.store
        function onItemsChanged() { d.relist(); }
    }

    QtObject {
        id: d
        property bool editing: false
        // the edit row's index in the list, its delegate, and the command it edits as read (null for a new one)
        property int editIndex: -1
        property Item editRow: null
        property var target: null
        // what the edit row holds, kept here too: the ListView drops a row scrolled far out of view and makes it again
        property var draft: null
        // the command was changed or removed elsewhere: Done adds, and there is nothing to delete
        property bool orphan: false
        // an add, update or delete is running
        property bool busy: false
        // counts the edit rows opened: the reply to an edit of an earlier row is dropped (the list still reloads)
        property int seq: 0
        property int sel: 0
        // the row whose Copy shows a check: "<at>:<raw>"
        property string copied: ""
        // a terminal is being started: Enter held down starts one
        property bool launching: false
        property string listQuery: ""
        // the rows the list shows
        property var shown: []

        function key(it) {
            return it ? it.at + ":" + it.raw : "";
        }
        function rows() {
            return pane.store ? L.filtered(pane.store.items, searchInput.text, "commands") : [];
        }
        // a new list; the same query keeps the scroll position and the selection (an open edit row keeps the old one)
        function relist() {
            if (d.editing) return;
            const same = d.listQuery === searchInput.text, y = list.contentY, r = d.rows();
            d.listQuery = searchInput.text;
            d.shown = r;
            list.model = r;
            d.sel = same ? Math.max(0, Math.min(d.sel, r.length - 1)) : 0;
            if (!same) {
                list.positionViewAtBeginning();
                return;
            }
            list.forceLayout();
            list.contentY = Math.max(0, Math.min(y, list.contentHeight - list.height));
        }
        function move(by) {
            const n = d.shown.length;
            if (n === 0) return;
            d.sel = Math.max(0, Math.min(d.sel + by, n - 1));
            list.positionViewAtIndex(d.sel, ListView.Contain);
        }
        function at(i) {
            const it = i >= 0 && i < d.shown.length ? d.shown[i] : null;
            return it && it.kind !== "new" ? it : null;
        }

        function terminal(i) {
            const it = d.at(i);
            if (!it || !pane.store || d.launching) return;
            d.launching = true;
            pane.store.terminal(it.command, ok => {
                d.launching = false;
                if (ok) pane.launched();
            });
        }
        function copy(i) {
            const it = d.at(i);
            if (!it || !pane.store) return;
            const k = d.key(it);
            pane.store.copy(it.command, () => {
                d.copied = k;
                copiedTimer.restart();
            });
        }

        function edit(i) {
            const it = d.at(i);
            if (!it || d.editing) return;
            d.seq++;
            d.target = it;
            d.draft = null;
            d.orphan = false;
            d.sel = i;
            d.editIndex = i;
            d.editing = true;
            list.positionViewAtIndex(i, ListView.Contain);
        }
        function add() {
            if (d.editing) {
                pane.focusSearch();
                return;
            }
            searchInput.text = "";
            d.seq++;
            d.target = null;
            d.draft = null;
            d.orphan = false;
            d.editIndex = 0;
            d.editing = true;
            d.shown = [{ kind: "new" }].concat(d.rows());
            list.model = d.shown;
            d.sel = 0;
            list.positionViewAtBeginning();
        }
        function close() {
            d.editing = false;
            d.editRow = null;
            d.target = null;
            d.draft = null;
            d.orphan = false;
            d.editIndex = -1;
            d.relist();
            searchInput.forceActiveFocus();
        }
        // the reply to an edit of row n: the row closes when it worked; after "changed" an update leaves it open for
        // an add, and a delete closes it (nothing was deleted, and the list shows the command as it is now)
        function settle(n, op, ok, code) {
            d.busy = false;
            if (n !== d.seq || !d.editing) return;
            if (ok || (op === "delete" && code === "changed")) d.close();
            else if (code === "changed") d.orphan = true;
        }
        function done(item) {
            if (!pane.store || d.busy || String(item.command).trim() === "") return;
            const t = d.target;
            if (t && !d.orphan && item.name === t.name && item.command === t.command
                    && item.explanation === t.explanation) {
                d.close();
                return;
            }
            d.busy = true;
            const n = d.seq;
            if (!t || d.orphan) pane.store.add(item, (ok, code) => d.settle(n, "add", ok, code));
            else pane.store.update(t, item, (ok, code) => d.settle(n, "update", ok, code));
        }
        function remove() {
            if (!pane.store || d.busy || !d.target || d.orphan) return;
            d.busy = true;
            const n = d.seq;
            pane.store.remove(d.target, (ok, code) => d.settle(n, "delete", ok, code));
        }
    }
    Timer { id: copiedTimer; interval: 1200; onTriggered: d.copied = "" }

    // --- top row: the search and +
    Rectangle {
        id: searchBox
        x: 204
        y: pane.pad
        width: 386
        height: 32
        radius: 10
        color: pane.fill
        border.width: 1
        border.color: searchInput.activeFocus ? Theme.accent : Theme.hairline
        Behavior on border.color { ColorAnimation { duration: Theme.fast } }
        Icon {
            x: 9
            anchors.verticalCenter: parent.verticalCenter
            name: "search"
            size: 16
            color: Theme.textDim
        }
        TextInput {
            id: searchInput
            anchors { left: parent.left; leftMargin: 31; right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
            clip: true
            selectByMouse: true
            readOnly: d.editing
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: Theme.font
            font.pixelSize: 13
            onTextChanged: d.relist()
            Keys.onPressed: event => {
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
                // an open edit row: only Esc, below
                if (d.editing && event.key !== Qt.Key_Escape) return;
                if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                    event.accepted = true;
                    d.move(event.key === Qt.Key_Down ? 1 : -1);
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (ctrl) d.copy(d.sel);
                    else d.terminal(d.sel);
                } else if (event.key === Qt.Key_Escape) {
                    event.accepted = text !== "";
                    text = "";
                }
            }
            Text {
                visible: searchInput.text === ""
                anchors.verticalCenter: parent.verticalCenter
                text: "Search"
                color: Theme.textDim
                font: searchInput.font
            }
        }
    }
    IconButton {
        x: pane.width - pane.pad - width
        y: pane.pad + 1
        width: 30
        height: 30
        radius: 15
        icon: "add"
        onClicked: d.add()
    }

    Text {
        id: errorLine
        x: pane.pad + 4
        y: 48
        width: pane.width - 2 * pane.pad - 8
        visible: !!pane.store && pane.store.error !== ""
        elide: Text.ElideRight
        text: pane.store ? pane.store.error : ""
        color: Theme.bad
        font.family: Theme.font
        font.pixelSize: 11
    }

    // --- the commands
    ListView {
        id: list
        x: pane.pad
        y: errorLine.visible ? 66 : 54
        width: pane.width - 2 * pane.pad
        height: pane.height - y - pane.pad
        clip: true
        spacing: 4
        boundsBehavior: Flickable.StopAtBounds
        delegate: Loader {
            id: row
            required property var modelData
            required property int index
            readonly property bool editing: d.editing && row.index === d.editIndex
            width: list.width
            sourceComponent: row.editing ? editComp : commandComp

            Component {
                id: commandComp
                Rectangle {
                    id: cr
                    readonly property var it: row.modelData
                    readonly property bool sel: !d.editing && row.index === d.sel
                    readonly property bool tools: !d.editing && (cr.sel || hov.hovered)
                    readonly property string command: String(cr.it.command || "")
                    readonly property var lines: cr.command.split("\n")
                    readonly property string explanation: String(cr.it.explanation || "").replace(/\s+/g, " ").trim()
                    readonly property real textWidth: cr.width - 20 - (cr.tools ? tools.width + 10 : 0)
                    width: list.width
                    height: cr.explanation !== "" ? 72 : 56
                    radius: 10
                    color: cr.sel ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                        : hov.hovered && !d.editing ? Theme.cardHover : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.fast } }
                    HoverHandler { id: hov }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !d.editing
                        onClicked: {
                            d.sel = row.index;
                            searchInput.forceActiveFocus();
                        }
                    }
                    // a command without a name shows its first line
                    Text {
                        x: 12
                        y: 7
                        width: cr.textWidth
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: String(cr.it.name || "") || cr.lines[0]
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    Rectangle {
                        x: 12
                        y: 28
                        width: Math.min(chip.implicitWidth + 14, cr.textWidth)
                        height: 22
                        radius: 6
                        color: Theme.tileFill
                        border.width: 1
                        border.color: Theme.hairline
                        Row {
                            id: chip
                            x: 7
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                id: dollar
                                text: "$ "
                                color: Theme.textDim
                                font: cmdText.font
                            }
                            // the first line, and an ellipsis for more
                            Text {
                                id: cmdText
                                width: Math.min(implicitWidth, cr.textWidth - 14 - dollar.width)
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: cr.lines[0] + (cr.lines.length > 1 ? " …" : "")
                                color: Theme.accent
                                font.family: "monospace"
                                font.pixelSize: 12
                            }
                        }
                    }
                    Text {
                        x: 12
                        y: 54
                        width: cr.textWidth
                        visible: cr.explanation !== ""
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        textFormat: Text.PlainText
                        text: cr.explanation
                        color: Theme.textDim
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                    Row {
                        id: tools
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 4
                        visible: cr.tools
                        PillButton {
                            anchors.verticalCenter: parent.verticalCenter
                            small: true
                            primary: cr.sel
                            icon: "terminal"
                            text: "Terminal"
                            onClicked: d.terminal(row.index)
                        }
                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: 15
                            icon: d.copied !== "" && d.copied === d.key(cr.it) ? "check" : "content_copy"
                            onClicked: d.copy(row.index)
                        }
                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: 15
                            icon: "edit"
                            onClicked: d.edit(row.index)
                        }
                    }
                }
            }

            Component {
                id: editComp
                Rectangle {
                    id: er
                    readonly property bool canDone: cmdField.value.trim() !== "" && !d.busy
                    function focusIn() {
                        nameField.focusIn();
                    }
                    function item() {
                        return { name: nameField.value, command: cmdField.value, explanation: explField.value };
                    }
                    function done() {
                        if (er.canDone) d.done(er.item());
                    }
                    width: list.width
                    height: col.height + 16
                    radius: 10
                    color: Theme.cardHover
                    border.width: 1
                    border.color: Theme.accent
                    Component.onCompleted: {
                        const t = d.draft || d.target || {};
                        nameField.setText(t.name || "");
                        cmdField.setText(t.command || "");
                        explField.setText(t.explanation || "");
                        d.editRow = er;
                        nameField.focusIn();
                    }
                    Column {
                        id: col
                        x: 12
                        y: 8
                        width: er.width - 20
                        spacing: 6
                        ListField {
                            id: nameField
                            width: parent.width
                            placeholder: "Name"
                            next: cmdField
                            onValueChanged: d.draft = er.item()
                            onAccepted: cmdField.focusIn()
                            onSubmit: er.done()
                            onCancel: d.close()
                        }
                        ListField {
                            id: cmdField
                            width: parent.width
                            multiline: true
                            mono: true
                            textColor: Theme.accent
                            placeholder: "Command"
                            next: explField
                            onValueChanged: d.draft = er.item()
                            onSubmit: er.done()
                            onCancel: d.close()
                        }
                        ListField {
                            id: explField
                            width: parent.width
                            multiline: true
                            maxLines: 3
                            placeholder: "Explanation"
                            next: nameField
                            onValueChanged: d.draft = er.item()
                            onSubmit: er.done()
                            onCancel: d.close()
                        }
                        Item {
                            width: parent.width
                            height: 28
                            Row {
                                anchors.right: parent.right
                                spacing: 6
                                PillButton {
                                    id: del
                                    property bool armed: false
                                    visible: !!d.target && !d.orphan
                                    enabled: !d.busy
                                    small: true
                                    danger: armed
                                    text: armed ? "Delete?" : "Delete"
                                    onClicked: {
                                        if (!armed) {
                                            armed = true;
                                            disarm.restart();
                                            return;
                                        }
                                        armed = false;
                                        d.remove();
                                    }
                                    Timer { id: disarm; interval: 3000; onTriggered: del.armed = false }
                                }
                                PillButton {
                                    small: true
                                    primary: true
                                    enabled: er.canDone
                                    text: "Done"
                                    onClicked: er.done()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
