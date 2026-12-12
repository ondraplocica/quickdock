import QtQuick
import Quickshell
import "../../core"

// The notes view the dropdown and the window share. Left: the search field over the note list (pinned first, then
// newest first; title and first words). Right: the open note's title, which renames it on Enter or when it loses
// focus, the buttons (+ new note, Pin / Unpin, Delete with a second click to confirm, pop-out unless inWindow) and the
// editor. It shows `buffer`'s note; picking a note asks the owner (openRequested), which decides which buffer takes it.
// The cursor of each note is kept in `cursors` by title and put back when the note opens again; panes that pass the same
// map share it. A rename keeps the cursor where it is (the buffer moves along with the file, text and all).
// Only an `active` pane gives its editor the buffer. Each bar has its own dropdown and pane on the same buffer, and the
// one in use is active: an editor without the buffer can't send it a stale text, and one that gets it loads the
// buffer's text as it is now.
// Anytype: with a query, the list ends in an ANYTYPE section with the store's Anytype matches, or its one error row.
// Picking one reads the page and asks the owner to show it (pageOpened); while `page` is set, the editor shows it
// read-only with no buffer, the title field holds its name, and the header has Open in Anytype and Copy all. The buffer
// keeps its note meanwhile. Picking a note, also the one the buffer is on, asks the owner for it, which ends the page.
// A note's header has Send to Anytype while the store can send (Anytype takes the key and has the space for new pages),
// and while a send of the note runs or shows how it went.
Item {
    id: pane
    property NotesStore store: null
    property NoteBuffer buffer: null
    property bool inWindow: false
    // room above the search field (the dropdown's view switch sits there); the list follows the field
    property int listTop: 0
    property bool active: true
    // title -> cursor
    property var cursors: ({})
    // the Anytype page shown instead of the buffer's note, { space, id, name, markdown }, or null
    property var page: null
    signal openRequested(string title)
    signal popOutRequested()
    signal pageOpened(var page)

    function focusEditor() {
        editor.focusText();
    }
    // the title, selected, for a new note's name
    function focusTitle() {
        titleInput.forceActiveFocus();
        titleInput.selectAll();
    }
    function open(title) {
        d.opening = "";
        d.pageError = "";
        if (!pane.buffer || title !== pane.buffer.title || pane.page) pane.openRequested(title);
        pane.focusEditor();
    }
    // an Anytype match ({ space, id, name }): read, then shown read-only
    function openPage(r) {
        if (!pane.store) return;
        const key = r.space + "/" + r.id;
        d.opening = key;
        d.pageError = "";
        pane.store.openAnytype(r.space, r.id, o => {
            // the pane is gone (the window closed), or another pick came since
            if (!d || d.opening !== key) return;
            d.opening = "";
            if (o.error) {
                d.pageError = o.error;
                return;
            }
            // a new title typed for the note goes in first
            if (titleInput.activeFocus && !pane.page) d.commitTitle();
            pane.pageOpened({ space: r.space, id: r.id, name: o.name || r.name || "", markdown: o.markdown });
            pane.focusEditor();
        });
    }

    readonly property string title: buffer ? buffer.title : ""
    // the list: the search's matches while there is a query
    readonly property var items: !store ? [] : store.query.trim() !== "" ? store.found : store.notes
    // then the Anytype section: its header and matches, or its error
    readonly property var rows: {
        if (!store || store.query.trim() === "") return items;
        const head = [{ kind: "head" }];
        if (store.anytypeError !== "") return items.concat(head, [{ kind: "error", text: store.anytypeError }]);
        if (store.anytype.length === 0) return items;
        return items.concat(head, store.anytype.map(r => Object.assign({ kind: "page" }, r)));
    }
    readonly property bool pinned: !!store && Array.prototype.indexOf.call(store.pinned || [], title) >= 0
    // a note that couldn't be saved comes first, from this view's buffer or from another one (the store)
    readonly property string error: {
        const b = buffer ? buffer.error : "", s = store ? store.error : "";
        if (b === "Couldn't save" || s === "Couldn't save") return "Couldn't save";
        return b || s || d.pageError;
    }
    // a dropdown showing glass: lighter fills (WRITING_WIDGETS.md, "What you get for free")
    readonly property color fill: !!QsWindow.window && QsWindow.window.glassShown === true ? Theme.glassFill : Theme.tileFill

    onBufferChanged: {
        d.follow();
        d.attach();
    }
    // one search per store: a pane made later (a bar for a screen plugged in) shows the query the others filter by
    onStoreChanged: searchInput.text = store ? store.query : ""
    onActiveChanged: d.attach()
    onRowsChanged: d.relist()
    onPageChanged: {
        d.attach();
        titleInput.text = pane.page ? pane.page.name || "Untitled" : pane.title;
        // the page from its top; a note gets its own cursor back (attach)
        if (pane.page) editor.cursor = 0;
        del.armed = false;
    }
    Component.onCompleted: {
        searchInput.text = store ? store.query : "";
        d.follow();
        d.attach();
        d.relist();
    }
    Connections {
        target: pane.buffer
        function onTitleChanged() { d.follow(); }
    }
    Connections {
        target: pane.store
        // one search per store: a pane hosted beside another shows the same query
        function onQueryChanged() {
            if (searchInput.text !== pane.store.query) searchInput.text = pane.store.query;
            d.pageError = "";
        }
        // the renamed note's cursor goes with it; the buffer on it moves in place, so its cursor stays. The old title's
        // key stays, undefined: a delete could crash Qt 6.10's JS engine after many renames (see NoteBuffer's saves).
        function onRenamed(from, to) {
            if (pane.cursors[from] !== undefined) {
                pane.cursors[to] = pane.cursors[from];
                pane.cursors[from] = undefined;
            }
            if (from === d.shown) d.renamedTo = to;
        }
    }
    // the cursor of the shown note, as it moves
    Connections {
        target: editor
        function onCursorChanged() {
            if (pane.active && editor.buffer && d.shown !== "") pane.cursors[d.shown] = editor.cursor;
        }
    }

    QtObject {
        id: d
        property string shown              // the title the editor and the title field are on
        property string renaming           // the title a rename from the title field is running for
        property string renamedTo          // the shown note was renamed to this; the buffer follows
        property string listQuery          // the query the list was last filled for
        property string opening            // "<space>/<id>" of the Anytype page being read
        property string pageError          // reading it failed

        // the buffer is on another note (or another buffer came): this note's cursor is set (the editor keeps it until
        // the note's text is in); after a rename the editor keeps its text and its cursor. A page still being read is
        // dropped: its answer would take the title field from this note.
        function follow() {
            const t = pane.title, kept = d.renamedTo !== "" && t === d.renamedTo;
            d.renamedTo = "";
            d.shown = t;
            d.opening = "";
            d.pageError = "";
            del.armed = false;
            send.phase = "";
            // an Anytype page stays on screen; the note's cursor comes with the buffer when the page goes (attach)
            if (pane.page) return;
            if (!kept) editor.cursor = pane.cursors[t] !== undefined ? pane.cursors[t] : 0;
            else if (pane.active) pane.cursors[t] = editor.cursor;
            titleInput.text = t;
        }

        // the editor gets the buffer while the pane is active and shows no Anytype page, with the note's cursor; the
        // page's text goes in before the buffer goes, and goes after the buffer came
        function attach() {
            const b = pane.active && !pane.page ? pane.buffer : null;
            if (pane.page) editor.readOnlyText = pane.page.markdown;
            if (editor.buffer !== b) {
                if (b) editor.cursor = pane.cursors[d.shown] !== undefined ? pane.cursors[d.shown] : 0;
                editor.buffer = b;
            }
            if (!pane.page) editor.readOnlyText = "";
        }

        // a new list: one read again for the same query keeps its scroll position
        function relist() {
            const same = !!pane.store && d.listQuery === pane.store.query, y = list.contentY;
            d.listQuery = pane.store ? pane.store.query : "";
            list.model = pane.rows;
            if (!same) return;
            list.forceLayout();
            list.contentY = Math.max(0, Math.min(y, list.contentHeight - list.height));
        }

        function commitTitle() {
            // the field holds an Anytype page's name
            if (pane.page) return;
            const from = pane.title, to = titleInput.text.trim();
            if (from === "" || to === "" || to === from || !pane.store) {
                titleInput.text = from;
                return;
            }
            if (d.renaming === from) return;
            d.renaming = from;
            pane.store.rename(from, to, t => {
                // the pane is gone: the window closed while the rename ran (a settle that failed keeps it running)
                if (!d) return;
                d.renaming = "";
                // the buffer is on the new title by now; a refused rename shows the old one again
                if (!titleInput.activeFocus && !pane.page) titleInput.text = pane.title;
            });
        }
    }

    readonly property int pad: 12
    readonly property int listWidth: 180

    // --- left: search and list
    Rectangle {
        id: searchBox
        x: pane.pad
        y: pane.pad + pane.listTop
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
        // a note, the ANYTYPE header ("head"), an Anytype match ("page") or the section's error ("error")
        delegate: Rectangle {
            id: row
            required property var modelData
            readonly property string kind: row.modelData.kind || "note"
            readonly property bool pick: row.kind === "note" || row.kind === "page"
            readonly property bool current: row.kind === "note" ? !pane.page && row.modelData.title === pane.title
                : row.kind === "page" && !!pane.page && pane.page.id === row.modelData.id
                    && pane.page.space === row.modelData.space
            readonly property bool pinned: row.kind === "note" && !!pane.store
                && Array.prototype.indexOf.call(pane.store.pinned || [], row.modelData.title) >= 0
            width: list.width
            height: row.kind === "head" ? 26 : 40
            radius: 10
            color: current ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                : pick && rma.containsMouse ? Theme.cardHover : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Text {
                visible: row.kind === "head"
                x: 10
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                text: "ANYTYPE"
                color: Theme.textDim
                font.family: Theme.font
                font.pixelSize: 10
                font.letterSpacing: 1.2
                font.weight: Font.DemiBold
            }
            Text {
                visible: row.kind === "error"
                x: 10
                width: row.width - 20
                anchors.verticalCenter: parent.verticalCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: row.kind === "error" ? row.modelData.text : ""
                color: Theme.bad
                font.family: Theme.font
                font.pixelSize: 11
            }
            Row {
                visible: row.pick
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
                    text: row.kind === "page" ? row.modelData.name || "Untitled" : row.modelData.title || ""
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
                visible: row.pick && text !== ""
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
                enabled: row.pick
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (row.kind === "page") pane.openPage(row.modelData);
                    else pane.open(row.modelData.title);
                }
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
            readOnly: pane.title === "" || !!pane.page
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
                text = pane.page ? pane.page.name || "Untitled" : pane.title;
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
                visible: !pane.page
                width: 30
                height: 30
                radius: 15
                icon: "add"
                onClicked: {
                    if (!pane.store) return;
                    // a page still being read would open over the new note
                    d.opening = "";
                    d.pageError = "";
                    searchInput.text = "";
                    pane.store.create("", t => {
                        // "": it failed; no pane: the window closed meanwhile
                        if (t === "" || !pane) return;
                        pane.openRequested(t);
                        pane.focusTitle();
                    });
                }
            }
            PillButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: pane.title !== "" && !pane.page
                small: true
                text: pane.pinned ? "Unpin" : "Pin"
                onClicked: pane.store.setPinned(pane.title, !pane.pinned)
            }
            PillButton {
                id: del
                property bool armed: false
                anchors.verticalCenter: parent.verticalCenter
                visible: pane.title !== "" && !pane.page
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
            PillButton {
                id: send
                // "": ready; "sent": reads Sent for a moment; else the error's text, for a while
                property string phase: ""
                // the store is sending this note (also a send from before the pane went to another note and back)
                readonly property bool busy: !!pane.store && pane.store.sending.indexOf(pane.title) >= 0
                anchors.verticalCenter: parent.verticalCenter
                visible: pane.title !== "" && !pane.page && !!pane.store && (pane.store.canSend || busy || phase !== "")
                enabled: !busy
                small: true
                danger: phase !== "" && phase !== "sent"
                text: phase === "sent" ? "Sent" : danger ? phase : "Send to Anytype"
                onClicked: {
                    const title = pane.title;
                    phase = "";
                    sendDone.stop();
                    pane.store.sendToAnytype(title, e => {
                        // the pane is gone, or on another note now
                        if (!d || pane.title !== title) return;
                        send.phase = e === "" ? "sent" : e;
                        sendDone.interval = e === "" ? 1200 : 4000;
                        sendDone.restart();
                    });
                }
                Timer { id: sendDone; onTriggered: send.phase = "" }
            }
            PillButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: !!pane.page
                small: true
                text: "Open in Anytype"
                // The deep link is an argument of the script, never part of it. gio first: xdg-open can't open it on an
                // AppImage install under Hyprland (the desktop file quotes the program's path).
                onClicked: {
                    const p = pane.page;
                    const link = "anytype://object?objectId=" + encodeURIComponent(p.id) + "&spaceId="
                        + encodeURIComponent(p.space);
                    Dock.launch(["sh", "-c", "gio open \"$1\" || xdg-open \"$1\"", "sh", link]);
                }
            }
            PillButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: !!pane.page
                small: true
                text: editor.copiedAll ? "Copied" : "Copy all"
                onClicked: editor.copyAll()
            }
            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                visible: !pane.inWindow && !pane.page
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
            }
        }
    }
}
