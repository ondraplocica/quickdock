import QtQuick
import Quickshell
import "../../core"

// The notes view the dropdown and the window share. Left: the search field over the note list (pinned first, then
// newest first; title and first words). Right: the open note's title, which renames it on Enter or when it loses
// focus, the buttons (+ new note, Pin / Unpin, Delete with a second click to confirm, pop-out unless inWindow) and the
// editor. It shows `buffer`'s note; picking a note asks the owner (openRequested), which decides which buffer takes it.
// The cursor of each note is kept in memory by title and put back when the note opens again.
Item {
    id: pane
    property NotesStore store: null
    property NoteBuffer buffer: null
    property bool inWindow: false
    signal openRequested(string title)
    signal popOutRequested()

    function focusEditor() {
        editor.focusText();
    }
    // the title, selected, for a new note's name
    function focusTitle() {
        titleInput.forceActiveFocus();
        titleInput.selectAll();
    }
    function search(q) {
        searchInput.text = q;
    }
    function open(title) {
        if (!pane.buffer || title !== pane.buffer.title) pane.openRequested(title);
        pane.focusEditor();
    }

    readonly property string title: buffer ? buffer.title : ""
    // the list: the search's matches while there is a query
    readonly property var items: !store ? [] : store.query.trim() !== "" ? store.found : store.notes
    readonly property bool pinned: !!store && Array.prototype.indexOf.call(store.pinned || [], title) >= 0
    readonly property string error: buffer && buffer.error !== "" ? buffer.error : store ? store.error : ""
    // a dropdown showing glass: lighter fills (WRITING_WIDGETS.md, "What you get for free")
    readonly property color fill: !!QsWindow.window && QsWindow.window.glassShown === true ? Theme.glassFill : Theme.tileFill

    onBufferChanged: d.follow()
    Component.onCompleted: d.follow()
    Connections {
        target: pane.buffer
        function onTitleChanged() { d.follow(); }
    }
    Connections {
        target: pane.store
        // one search per store: a pane hosted beside another shows the same query
        function onQueryChanged() {
            if (searchInput.text !== pane.store.query) searchInput.text = pane.store.query;
        }
        // the renamed note's cursor goes with it
        function onRenamed(from, to) {
            const c = from === d.shown ? editor.cursor : d.cursors[from];
            delete d.cursors[from];
            if (c !== undefined) d.cursors[to] = c;
        }
    }

    QtObject {
        id: d
        property var cursors: ({})         // title -> cursor
        property string shown              // the title the editor and the title field are on
        property string renaming           // the title a rename from the title field is running for

        // the buffer is on another note (or another buffer came): the cursor of the note before is kept, this one's
        // set (the editor keeps it until the note's text is in)
        function follow() {
            if (d.shown !== "") d.cursors[d.shown] = editor.cursor;
            d.shown = pane.title;
            editor.cursor = d.cursors[d.shown] !== undefined ? d.cursors[d.shown] : 0;
            titleInput.text = d.shown;
            del.armed = false;
        }

        function commitTitle() {
            const from = pane.title, to = titleInput.text.trim();
            if (from === "" || to === "" || to === from || !pane.store) {
                titleInput.text = from;
                return;
            }
            if (d.renaming === from) return;
            d.renaming = from;
            pane.store.rename(from, to, t => {
                d.renaming = "";
                // the buffer is on the new title by now; a refused rename shows the old one again
                if (!titleInput.activeFocus) titleInput.text = pane.title;
            });
        }
    }

    readonly property int pad: 12
    readonly property int listWidth: 180

    // --- left: search and list
    Rectangle {
        id: searchBox
        x: pane.pad
        y: pane.pad
        width: pane.listWidth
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
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: Theme.font
            font.pixelSize: 13
            onTextChanged: if (pane.store) pane.store.query = text
            // Enter opens the first match
            onAccepted: if (pane.items.length > 0) pane.open(pane.items[0].title)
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

    ListView {
        id: list
        x: pane.pad
        y: searchBox.y + searchBox.height + 8
        width: pane.listWidth
        height: pane.height - y - pane.pad
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: pane.items
        delegate: Rectangle {
            id: row
            required property var modelData
            readonly property bool current: modelData.title === pane.title
            readonly property bool pinned: !!pane.store && Array.prototype.indexOf.call(pane.store.pinned || [], modelData.title) >= 0
            width: list.width
            height: 40
            radius: 10
            color: current ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                : rma.containsMouse ? Theme.cardHover : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Row {
                x: 10
                y: row.modelData.snippet ? 4 : (row.height - height) / 2
                width: row.width - 20
                spacing: 4
                Icon {
                    visible: row.pinned
                    anchors.verticalCenter: parent.verticalCenter
                    name: "push_pin"
                    size: 12
                    color: Theme.textDim
                }
                Text {
                    width: parent.width - (row.pinned ? 16 : 0)
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: row.modelData.title
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 13
                    font.weight: Font.Medium
                }
            }
            Text {
                x: 10
                y: 21
                width: row.width - 20
                visible: text !== ""
                elide: Text.ElideRight
                maximumLineCount: 1
                textFormat: Text.PlainText
                text: String(row.modelData.snippet || "").replace(/\s+/g, " ")
                color: Theme.textDim
                font.family: Theme.font
                font.pixelSize: 11
            }
            MouseArea {
                id: rma
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: pane.open(row.modelData.title)
            }
        }
    }

    // --- right: title, buttons, editor
    Item {
        id: right
        x: pane.pad + pane.listWidth + 12
        y: pane.pad
        width: pane.width - x - pane.pad
        height: pane.height - y - pane.pad

        TextInput {
            id: titleInput
            anchors { left: parent.left; leftMargin: 4; right: buttons.left; rightMargin: 8 }
            height: 32
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            selectByMouse: true
            readOnly: pane.title === ""
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccent
            font.family: Theme.font
            font.pixelSize: 15
            font.weight: Font.DemiBold
            // Enter, or focus elsewhere
            onEditingFinished: d.commitTitle()
            onAccepted: pane.focusEditor()
            Keys.onEscapePressed: {
                text = pane.title;
                pane.focusEditor();
            }
        }

        Row {
            id: buttons
            anchors.right: parent.right
            height: 32
            spacing: 4
            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                radius: 15
                icon: "add"
                onClicked: {
                    if (!pane.store) return;
                    searchInput.text = "";
                    pane.store.create("", t => {
                        if (t === "") return;
                        pane.openRequested(t);
                        pane.focusTitle();
                    });
                }
            }
            PillButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: pane.title !== ""
                small: true
                text: pane.pinned ? "Unpin" : "Pin"
                onClicked: pane.store.setPinned(pane.title, !pane.pinned)
            }
            PillButton {
                id: del
                property bool armed: false
                anchors.verticalCenter: parent.verticalCenter
                visible: pane.title !== ""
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
                    pane.store.trash(pane.title, null);
                }
                Timer { id: disarm; interval: 3000; onTriggered: del.armed = false }
            }
            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: !pane.inWindow
                width: 30
                height: 30
                radius: 15
                icon: "open_in_new"
                onClicked: pane.popOutRequested()
            }
        }

        Text {
            id: errorLine
            x: 4
            y: 36
            width: parent.width - 8
            visible: pane.error !== ""
            elide: Text.ElideRight
            text: pane.error
            color: Theme.bad
            font.family: Theme.font
            font.pixelSize: 11
        }

        Rectangle {
            y: errorLine.visible ? 56 : 40
            width: parent.width
            height: parent.height - y
            radius: 12
            color: pane.fill
            border.width: 1
            border.color: Theme.hairline
            NoteEditor {
                id: editor
                anchors { fill: parent; margins: 10 }
                buffer: pane.buffer
            }
        }
    }
}
