import QtQuick
import Quickshell
import "../../core"
import "notes.js" as N

// What the bars of one notes instance share. The dock shows a bar on each screen (every screen while the `monitor`
// option is empty, else that one), and each shown bar builds its own Widget; NotesHub gives them one NotesCore per
// instanceId. It holds the store, the dropdown's NoteBuffer, the start, the saves on Dock's closeAll and the cursor of
// each note, and knows which bar's dropdown is the one in use (dropHost): opening one closes the others, so the buffer
// never has two editors.
// - Start: once a Widget passes its config, the old single notes file (option `file`, else
//   ~/.local/share/quickdock/notes.md) becomes Scratch while the folder has no notes, then the dropdown opens the
//   newest note. With no notes at all it opens "Scratch", which is written once something is typed, so a quick note
//   never needs a click on + first. The folder option can change while the dock runs: the dropdown starts over there.
// - A note that leaves the folder while the dropdown is on it with nothing typed (trashed here, renamed or deleted
//   elsewhere) gives way to the newest other note at once, before the editor takes keys meant for a note that's gone.
// - Saves: 700 ms after typing stops (NoteBuffer), when a dropdown closes, and on Dock's closeAll, which every restart
//   runs first: Component.onDestruction doesn't run when the dock gets SIGTERM. The last Widget's release saves too.
// - action(), for keys and tests: `new <title>`, `open <title>` (the dropdown's note, its title cleaned as `new` cleans
//   it; neither opens the dropdown), `pin <title>` (pins, or unpins a pinned note), `trash <title>` (no second click),
//   `search <query>` and `popout` (nothing yet: the window comes with NotesWindow).
Item {
    id: core
    property string instanceId
    // the Widgets' config (the same for all of them); nothing is read before the first one arrives
    property var config: ({})
    property bool started: false
    // the Widget whose dropdown has the pane in use: the one opened last
    property Item dropHost: null
    // title -> cursor, for every pane
    property var cursors: ({})
    readonly property alias store: notesStore
    readonly property alias dropBuf: dropBuffer
    readonly property string home: Quickshell.env("HOME")
    // "" until started
    readonly property string folder: started ? expand(config.folder || "~/.local/share/quickdock/notes") : ""
    readonly property string oldFile: config.file ? expand(config.file) : home + "/.local/share/quickdock/notes.md"

    function expand(p) {
        const s = String(p);
        return (s === "~" ? home : s.startsWith("~/") ? home + s.slice(1) : s).replace(/(.)\/+$/, "$1");
    }
    // a Widget's config, on start and whenever it changes
    function configure(cfg) {
        core.config = cfg || {};
        if (core.started) return;
        core.started = true;
        notesStore.importOld(core.oldFile, () => {
            if (dropBuffer.title === "") core.fallback();
        });
    }
    function open(title) {
        dropBuffer.title = title;
        if (core.dropHost && core.dropHost.dropOpen) core.dropHost.focusEditor();
    }
    function action(arg) {
        const s = String(arg || ""), i = s.indexOf(" ");
        const cmd = i < 0 ? s : s.slice(0, i), rest = i < 0 ? "" : s.slice(i + 1);
        if (cmd === "new") {
            notesStore.create(rest, t => {
                if (t !== "") core.open(t);
            });
        } else if (cmd === "open" && rest !== "") {
            core.open(N.safeTitle(rest));
        } else if (cmd === "pin" && rest !== "") {
            notesStore.setPinned(rest, Array.prototype.indexOf.call(notesStore.pinned, rest) < 0);
        } else if (cmd === "trash" && rest !== "") {
            notesStore.trash(rest, null);
        } else if (cmd === "search") {
            notesStore.query = rest;
        } else if (cmd === "popout") {
            core.popOut();
        }
    }
    // the pop-out window comes with NotesWindow (Task 6); until then nothing happens
    function popOut() {
    }
    // every buffer saves now
    function flush() {
        notesStore.flushAll();
    }
    // the dropdown is on no note: the newest one, once the list is read again
    function fallback() {
        notesStore.refresh(() => {
            if (dropBuffer.title !== "") return;
            const t = notesStore.newestBut("");
            dropBuffer.title = t !== "" ? t : "Scratch";
        });
    }
    // The dropdown's note left the folder: the newest other note takes its place at once, unless the buffer has keys
    // of its own for it (typed, or taken during a rename), whose save writes the note again.
    function leave(title) {
        Qt.callLater(() => {
            const b = dropBuffer;
            if (title === "" || b.title !== title || b.frozen || b.paused || b.dirty) return;
            // "": none left, fallback() reads the list again
            b.title = notesStore.newestBut(title);
        });
    }

    property string lastFolder
    onFolderChanged: {
        // the option changed: the dropdown starts over in the new folder
        if (lastFolder !== "" && folder !== lastFolder) dropBuffer.title = "";
        lastFolder = folder;
    }

    NotesStore {
        id: notesStore
        folder: core.folder
        instanceId: core.instanceId
        pinned: Array.isArray(core.config.pinned) ? core.config.pinned : []
        buffers: [dropBuffer]
        viewOpen: !!core.dropHost && core.dropHost.dropOpen
        onGone: title => core.leave(title)
    }
    NoteBuffer {
        id: dropBuffer
        folder: core.folder
        pendingDir: notesStore.pendingDir
        runtimeDir: notesStore.runtimeDir
        launch: Dock.launch
        onTitleChanged: if (title === "" && core.started) Qt.callLater(core.fallback)
        onLostChanged: if (lost) core.leave(title)
    }
    Connections {
        target: Dock
        function onCloseAll() { core.flush(); }
    }
}
