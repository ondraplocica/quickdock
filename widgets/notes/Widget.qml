import QtQuick
import Quickshell
import "../../core"

// Notes: Markdown notes in a folder (option `folder`, default ~/.local/share/quickdock/notes), one <title>.md each.
// The tile has a dot while any note has an unticked checkbox. The dropdown (NotesPane) shows one note at a time, with
// search, pins and the list; its pop-out button moves the note to the instance's window. Each bar has its own Widget;
// the bars of one instance share a NotesCore (NotesHub), which holds the notes, the note of the dropdown and of the
// window, and what happens on start (see there). Opening this dropdown closes another bar's.
// - Keys and tests: `quickshell ipc -p <dock> call dock toggle notes` closes the instance's open dropdown, on whichever
//   bar, or else opens this one with the editor focused (the call reaches only the Widget loaded last);
//   `... call dock action notes "<command>"` runs NotesCore.action(): `new <title>`, `open <title>`, `pin <title>`,
//   `trash <title>`, `search <query>`, `popout`.
Tile {
    id: w
    implicitWidth: Theme.tileHeight
    // null until the Loader has set instanceId and config (right after creation)
    property NotesCore core: null
    property string coreId
    readonly property bool dropOpen: pop.open
    onClicked: flip()

    // the key: the open dropdown closes, on whichever bar; with none open, this one opens
    function toggle() {
        if (!core) return;
        const h = core.dropHost;
        if (h && h.dropOpen) h.flip();
        else w.flip();
    }
    // this bar's dropdown
    function flip() {
        if (!core) return;
        pop.open = !pop.open;
        if (!pop.open) return;
        core.dropHost = w;
        core.dropBuf.recheck();
        // a key or space set while it was closed
        core.store.checkAnytype();
        pane.focusEditor();
    }
    function focusEditor() {
        pane.focusEditor();
    }
    function action(arg) {
        if (core) core.action(arg);
    }

    Component.onCompleted: Qt.callLater(() => {
        w.coreId = w.instanceId !== "" ? w.instanceId : "notes";
        w.core = NotesHub.acquire(w.coreId);
        w.core.configure(w.config);
    })
    onConfigChanged: if (core) core.configure(config)
    Component.onDestruction: {
        if (!core) return;
        if (core.dropHost === w) core.dropHost = null;
        NotesHub.release(coreId);
    }
    Connections {
        target: w.core
        // another bar's dropdown opened
        function onDropHostChanged() {
            if (w.core.dropHost !== w) pop.open = false;
        }
    }

    Icon { anchors.centerIn: parent; name: "sticky_note_2"; size: 24 }
    Rectangle {
        width: 7
        height: 7
        radius: 4
        // red while a note couldn't be saved, so a failed save after the dropdown closed shows on the tile
        readonly property bool failed: !!w.core && w.core.store.error === "Couldn't save"
        color: failed ? Theme.bad : Theme.accent
        anchors { right: parent.right; top: parent.top; margins: 9 }
        visible: failed || (!!w.core && w.core.store.openTodos > 0)
    }

    Popover {
        id: pop
        target: w
        panelWidth: 640
        panelHeight: 440
        onOpenChanged: if (!open && w.core) w.core.dropBuf.flush()
        NotesPane {
            id: pane
            anchors.fill: parent
            store: w.core ? w.core.store : null
            buffer: w.core ? w.core.dropBuf : null
            cursors: w.core ? w.core.cursors : ({})
            active: !!w.core && w.core.dropHost === w
            page: w.core ? w.core.dropPage : null
            onOpenRequested: title => w.core.open(title)
            onPageOpened: p => w.core.dropPage = p
            onPopOutRequested: w.core.popOut()
        }
    }
}
