import QtQuick
import Quickshell
import "../../core"
import "lists.js" as L

// The notes dropdown's Shortcuts view: the shortcuts of `store` (a ListStore of kind "shortcuts") under their
// sections' headers, each as keycaps (combinations joined by "or") and its action, and a search over keys and actions.
// Esc in the search clears it, and with the search empty the key is not taken. A hovered row shows Edit.
// Edit and + open an edit row (Keys, Action, Section), in place of the row or at the top, and it works as the
// Commands view's (see CommandsPane): the list stays as it was while it is open, Done with nothing changed writes
// nothing, and after "changed" Done adds. A new shortcut starts in the file's first section; another section moves it
// there (lists.py adds the section at the end when there is none of that name).
Item {
    id: pane
    property ListStore store: null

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
        function onSectionsChanged() { d.relist(); }
    }

    component Keycap: Rectangle {
        id: cap
        property string label
        width: capText.implicitWidth + 14
        height: 19
        radius: 5
        color: Theme.tileFill
        border.width: 1
        border.color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.22)
        // the bottom border is 2 px
        Rectangle {
            x: 2
            width: cap.width - 4
            height: 1
            anchors { bottom: parent.bottom; bottomMargin: 1 }
            color: cap.border.color
        }
        Text {
            id: capText
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -0.5
            textFormat: Text.PlainText
            text: cap.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 11
        }
    }

    QtObject {
        id: d
        property bool editing: false
        // the edit row's index in the list, its delegate, and the shortcut it edits as read (null for a new one)
        property int editIndex: -1
        property Item editRow: null
        property var target: null
        // what the edit row holds, kept here too: the ListView drops a row scrolled far out of view and makes it again
        property var draft: null
        // the shortcut was changed or removed elsewhere: Done adds, and there is nothing to delete
        property bool orphan: false
        // an add, update or delete is running
        property bool busy: false
        // counts the edit rows opened: the reply to an edit of an earlier row is dropped (the list still reloads)
        property int seq: 0
        property string listQuery: ""
        // the rows the list shows: { kind: "head", name }, a shortcut (kind "item"), or { kind: "new" }
        property var shown: []

        function rows() {
            if (!pane.store) return [];
            const out = [];
            for (const g of L.grouped(pane.store.items, pane.store.sections, searchInput.text)) {
                if (g.name !== "") out.push({ kind: "head", name: g.name });
                for (const it of g.items) out.push(Object.assign({ kind: "item" }, it));
            }
            return out;
        }
        // a new list; the same query keeps the scroll position (an open edit row keeps the old list)
        function relist() {
            if (d.editing) return;
            const same = d.listQuery === searchInput.text, y = list.contentY;
            d.listQuery = searchInput.text;
            d.shown = d.rows();
            list.model = d.shown;
            if (!same) {
                list.positionViewAtBeginning();
                return;
            }
            list.forceLayout();
            list.contentY = Math.max(0, Math.min(y, list.contentHeight - list.height));
        }
        function at(i) {
            const it = i >= 0 && i < d.shown.length ? d.shown[i] : null;
            return it && it.kind === "item" ? it : null;
        }

        function edit(i) {
            const it = d.at(i);
            if (!it || d.editing) return;
            d.seq++;
            d.target = it;
            d.draft = null;
            d.orphan = false;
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
        // an add, and a delete closes it (nothing was deleted, and the list shows the shortcut as it is now)
        function settle(n, op, ok, code) {
            d.busy = false;
            if (n !== d.seq || !d.editing) return;
            if (ok || (op === "delete" && code === "changed")) d.close();
            else if (code === "changed") d.orphan = true;
        }
        function done(item) {
            if (!pane.store || d.busy) return;
            const t = d.target;
            if (t && !d.orphan && item.keys === t.keys && item.action === t.action && item.section === t.section) {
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
        // keys lists.py takes: no ": ", and no combination ("a + b", split on ", ") with an empty key
        function keysOk(keys) {
            const k = String(keys).replace(/`/g, "").trim();
            if (k === "" || k.indexOf(": ") >= 0) return false;
            return k.split(", ").every(c => c.split("+").every(x => x.trim() !== ""));
        }
    }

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
            Keys.onEscapePressed: event => {
                event.accepted = text !== "";
                text = "";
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

    // --- the shortcuts
    ListView {
        id: list
        x: pane.pad
        y: errorLine.visible ? 64 : 50
        width: pane.width - 2 * pane.pad
        height: pane.height - y - pane.pad
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        delegate: Loader {
            id: row
            required property var modelData
            required property int index
            readonly property bool editing: d.editing && row.index === d.editIndex
            width: list.width
            sourceComponent: row.editing ? editComp : row.modelData.kind === "head" ? headComp : shortcutComp

            Component {
                id: headComp
                Item {
                    width: list.width
                    height: 26
                    Text {
                        x: 10
                        anchors { bottom: parent.bottom; bottomMargin: 4 }
                        width: parent.width - 20
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: String(row.modelData.name || "").toUpperCase()
                        color: Theme.textDim
                        font.family: Theme.font
                        font.pixelSize: 10
                        font.letterSpacing: 1.2
                        font.weight: Font.DemiBold
                    }
                }
            }

            Component {
                id: shortcutComp
                Rectangle {
                    id: sr
                    readonly property var it: row.modelData
                    readonly property bool tools: !d.editing && hov.hovered
                    width: list.width
                    height: 30
                    radius: 8
                    color: sr.tools ? Theme.cardHover : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.fast } }
                    HoverHandler { id: hov }
                    Row {
                        x: 10
                        width: 230
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true
                        spacing: 4
                        Repeater {
                            model: sr.it.combos || []
                            delegate: Row {
                                id: combo
                                required property var modelData
                                required property int index
                                spacing: 4
                                Text {
                                    visible: combo.index > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "or"
                                    color: Theme.textDim
                                    font.family: Theme.font
                                    font.pixelSize: 10
                                }
                                Repeater {
                                    model: combo.modelData
                                    delegate: Keycap {
                                        required property var modelData
                                        anchors.verticalCenter: parent.verticalCenter
                                        label: String(modelData)
                                    }
                                }
                            }
                        }
                    }
                    Text {
                        x: 250
                        width: sr.width - x - (sr.tools ? 40 : 10)
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: String(sr.it.action || "")
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 13
                    }
                    IconButton {
                        visible: sr.tools
                        anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
                        width: 26
                        height: 26
                        radius: 13
                        icon: "edit"
                        onClicked: d.edit(row.index)
                    }
                }
            }

            Component {
                id: editComp
                Rectangle {
                    id: er
                    readonly property bool canDone: d.keysOk(keysField.value) && actionField.value.trim() !== "" && !d.busy
                    function focusIn() {
                        keysField.focusIn();
                    }
                    function item() {
                        return { keys: keysField.value, action: actionField.value, section: sectionField.value };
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
                        const first = pane.store && pane.store.sections.length > 0 ? pane.store.sections[0] : "";
                        const t = d.draft || d.target || { section: first };
                        keysField.setText(t.keys || "");
                        actionField.setText(t.action || "");
                        sectionField.setText(t.section || "");
                        d.editRow = er;
                        keysField.focusIn();
                    }
                    Column {
                        id: col
                        x: 12
                        y: 8
                        width: er.width - 20
                        spacing: 6
                        Row {
                            width: parent.width
                            spacing: 6
                            ListField {
                                id: keysField
                                width: 200
                                placeholder: "Super + Shift + N"
                                next: actionField
                                onValueChanged: d.draft = er.item()
                                onAccepted: actionField.focusIn()
                                onSubmit: er.done()
                                onCancel: d.close()
                            }
                            ListField {
                                id: actionField
                                width: parent.width - 200 - 140 - 12
                                placeholder: "Action"
                                next: sectionField
                                onValueChanged: d.draft = er.item()
                                onAccepted: sectionField.focusIn()
                                onSubmit: er.done()
                                onCancel: d.close()
                            }
                            ListField {
                                id: sectionField
                                width: 140
                                placeholder: "Section"
                                next: keysField
                                onValueChanged: d.draft = er.item()
                                onAccepted: er.done()
                                onSubmit: er.done()
                                onCancel: d.close()
                            }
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
