import QtQuick
import Quickshell
import "../../core"

// Notes: Markdown notes in a folder (option `folder`, default ~/.local/share/quickdock/notes), one <title>.md each.
// The tile has a dot while any note has an unticked checkbox. The dropdown (NotesPane) shows one note at a time in its
// own NoteBuffer, with search, pins and the list; NotesStore reads and changes the folder.
// - Start: once the config is in, the old single notes file (option `file`, else ~/.local/share/quickdock/notes.md)
//   becomes Scratch while the folder has no notes, then the dropdown opens the newest note. With no notes at all it
//   opens "Scratch", which is written once something is typed, so a quick note never needs a click on + first.
// - A note that leaves the folder while the dropdown shows it with nothing unsaved (trashed here, or renamed or deleted
//   elsewhere) gives way to the newest note.
// - Saves: 700 ms after typing stops (NoteBuffer), when the dropdown closes, and on Dock's closeAll, which every
//   restart runs first: Component.onDestruction doesn't run when the dock gets SIGTERM.
// - Keys and tests: `quickshell ipc -p <dock> call dock toggle notes` opens the dropdown with the editor focused;
//   `... call dock action notes "<command>"` with `new <title>`, `open <title>` (the dropdown's note; neither opens the
//   dropdown), `pin <title>` (pins, or unpins a pinned note), `trash <title>` (no second click), `search <query>` and
//   `popout` (nothing yet: the window comes with NotesWindow).
Tile {
    id: w
    implicitWidth: Theme.tileHeight
    readonly property string home: Quickshell.env("HOME")
    // "" until the config is in (Loader.onLoaded sets it right after creation)
    readonly property string folder: started ? expand(config.folder || "~/.local/share/quickdock/notes") : ""
    readonly property string oldFile: config.file ? expand(config.file) : home + "/.local/share/quickdock/notes.md"
    property bool started: false
    onClicked: toggle()

    function expand(p) {
        const s = String(p);
        return (s === "~" ? home : s.startsWith("~/") ? home + s.slice(1) : s).replace(/(.)\/+$/, "$1");
    }
    function toggle() {
        pop.open = !pop.open;
        if (!pop.open) return;
        dropBuf.recheck();
        pane.focusEditor();
    }
    function open(title) {
        dropBuf.title = title;
        if (pop.open) pane.focusEditor();
    }
    function action(arg) {
        const s = String(arg || ""), i = s.indexOf(" ");
        const cmd = i < 0 ? s : s.slice(0, i), rest = i < 0 ? "" : s.slice(i + 1);
        if (cmd === "new") {
            store.create(rest, t => {
                if (t !== "") w.open(t);
            });
        } else if (cmd === "open" && rest !== "") {
            w.open(rest);
        } else if (cmd === "pin" && rest !== "") {
            store.setPinned(rest, Array.prototype.indexOf.call(store.pinned, rest) < 0);
        } else if (cmd === "trash" && rest !== "") {
            store.trash(rest, null);
        } else if (cmd === "search") {
            pane.search(rest);
        } else if (cmd === "popout") {
            w.popOut();
        }
    }
    // the pop-out window comes with NotesWindow (Task 6); until then nothing happens
    function popOut() {
    }
    // the dropdown is on no note: the newest one, once the list is read again
    function fallback() {
        store.refresh(() => {
            if (dropBuf.title !== "") return;
            dropBuf.title = store.newest !== "" ? store.newest : "Scratch";
        });
    }

    Component.onCompleted: Qt.callLater(() => {
        w.started = true;
        store.importOld(w.oldFile, () => {
            if (dropBuf.title === "") w.fallback();
        });
    })
    property string lastFolder
    onFolderChanged: {
        // the option changed: the dropdown starts over in the new folder
        if (lastFolder !== "" && folder !== lastFolder) dropBuf.title = "";
        lastFolder = folder;
    }

    NotesStore {
        id: store
        folder: w.folder
        instanceId: w.instanceId
        pinned: Array.isArray(w.config.pinned) ? w.config.pinned : []
        buffers: [dropBuf]
        viewOpen: pop.open
        onGone: title => {
            if (title === dropBuf.title && !dropBuf.frozen && !dropBuf.dirty && dropBuf.unsaved === 0)
                Qt.callLater(() => {
                    if (dropBuf.title === title) dropBuf.title = "";
                });
        }
    }
    NoteBuffer {
        id: dropBuf
        folder: w.folder
        pendingDir: store.pendingDir
        runtimeDir: store.runtimeDir
        launch: Dock.launch
        onTitleChanged: if (title === "" && w.started) Qt.callLater(w.fallback)
    }
    Connections {
        target: Dock
        function onCloseAll() { store.flushAll(); }
    }

    Icon { anchors.centerIn: parent; name: "sticky_note_2"; size: 24 }
    Rectangle {
        width: 7
        height: 7
        radius: 4
        color: Theme.accent
        anchors { right: parent.right; top: parent.top; margins: 9 }
        visible: store.openTodos > 0
    }

    Popover {
        id: pop
        target: w
        panelWidth: 640
        panelHeight: 440
        onOpenChanged: if (!open) dropBuf.flush()
        NotesPane {
            id: pane
            anchors.fill: parent
            store: store
            buffer: dropBuf
            onOpenRequested: title => w.open(title)
            onPopOutRequested: w.popOut()
        }
    }
}
