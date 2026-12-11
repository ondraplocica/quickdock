import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../../core"
import "notes.js" as N

// What the bars of one notes instance share. The dock shows a bar on each screen (every screen while the `monitor`
// option is empty, else that one), and each shown bar builds its own Widget; NotesHub gives them one NotesCore per
// instanceId. It holds the store, the start, the saves on Dock's closeAll, the cursor of each note and the two views:
// the dropdown, on dropBuf (dropHost is the bar whose dropdown is in use: opening one closes the others, so the buffer
// never has two editors), and the pop-out window, NotesWindow on winBuf (one per instance, however many bars).
// - Start: once a Widget passes its config, the old single notes file (option `file`, else
//   ~/.local/share/quickdock/notes.md) becomes Scratch while the folder has no notes, then the dropdown opens the
//   newest note. With no notes at all it opens "Scratch", which is written once something is typed, so a quick note
//   never needs a click on + first. The folder option can change while the dock runs: both views start over there.
// - Each view keeps its own note, never the same one (dropTitle, winTitle). Pop-out moves the dropdown's note to the
//   window and closes the dropdown; the dropdown asked for the window's note brings the window forward instead; the
//   window asked for the dropdown's note takes it. The buffer a note leaves saves first, and the dropdown then opens the
//   newest note the window isn't on (with none, an empty pane with +). Closing the window saves its note and frees it.
// - A rename or trash moves whichever view holds the note: the store moves its buffers. While it holds one (paused or
//   frozen), no note changes hands and no view picks a note: the last open or pop-out asked for waits until it ends.
// - A note that leaves the folder while a view is on it with nothing typed (trashed here, renamed or deleted
//   elsewhere) gives way at once, before the editor takes keys meant for a note that's gone, to the newest note the
//   other view isn't on.
// - Saves: 700 ms after typing stops (NoteBuffer), when a dropdown or the window closes, and on Dock's closeAll, which
//   every restart runs first: Component.onDestruction doesn't run when the dock gets SIGTERM. The last Widget's
//   release saves too, and the window goes with the core.
// - action(), for keys and tests: `new <title>`, `open <title>` (the dropdown's note, its title cleaned as `new` cleans
//   it; neither opens the dropdown), `pin <title>` (pins, or unpins a pinned note), `trash <title>` (no second click),
//   `search <query>` (both views show the same search) and `popout`.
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
    readonly property alias winBuf: winBuffer
    // the views' notes, "" for none
    readonly property string dropTitle: dropBuffer.title
    readonly property string winTitle: winBuffer.title
    // the window is open (it unloads 50 ms after it closes, as the settings window does)
    property bool winOpen: false
    // a rename (paused) or trash (frozen) holds a buffer
    readonly property bool holding: dropBuffer.paused || dropBuffer.frozen || winBuffer.paused || winBuffer.frozen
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
    // the dropdown's note; the window's note brings the window forward instead
    function open(title) {
        if (title !== "" && title === winBuffer.title) {
            core.focusWindow();
            return;
        }
        if (core.holding) {
            d.wait(core.open, title);
            return;
        }
        dropBuffer.title = title;
        if (core.dropHost && core.dropHost.dropOpen) core.dropHost.focusEditor();
    }
    // the window's note (picked or made in the window); the dropdown's note moves to the window
    function openInWindow(title) {
        if (title === "" || title === winBuffer.title) return;
        if (core.holding) {
            d.wait(core.openInWindow, title);
            return;
        }
        if (title === dropBuffer.title) d.free();
        winBuffer.title = title;
    }
    // The dropdown closes and its note moves to the window, which opens or comes forward.
    function popOut() {
        if (!core.started) return;
        if (core.holding) {
            d.wait(core.popOut, "");
            return;
        }
        const h = core.dropHost;
        if (h && h.dropOpen) h.flip();
        const t = dropBuffer.title;
        if (t !== "") {
            d.free();
            winBuffer.title = t;
        }
        if (core.winOpen) {
            core.focusWindow();
            return;
        }
        core.winOpen = true;
        // closed less than 50 ms ago: a new window all the same
        if (winClose.running) {
            winClose.stop();
            winLoader.active = false;
        }
        winLoader.active = true;
        winBuffer.recheck();
        if (winBuffer.title === "") core.winFallback();
    }
    // The window comes forward with its editor focused. An open dropdown closes: its focus grab would keep the keys.
    function focusWindow() {
        const h = core.dropHost;
        if (h && h.dropOpen) h.flip();
        if (!core.winOpen) return;
        Hyprland.dispatch("focuswindow title:^quickdock notes$");
        if (winLoader.item) winLoader.item.focusEditor();
    }
    // the window closed (NotesWindow): its note saves and is free again
    function windowClosed() {
        if (!core.winOpen) return;
        winBuffer.flush();
        core.winOpen = false;
        winBuffer.title = "";
        winClose.restart();
        if (dropBuffer.title === "") Qt.callLater(core.fallback);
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
    // every buffer saves now
    function flush() {
        notesStore.flushAll();
    }
    // The dropdown is on no note: the newest one the window isn't on, once the list is read again. With none, Scratch
    // while the window is on no note either, else an empty pane (with +).
    function fallback() {
        if (core.holding) return;
        notesStore.refresh(() => {
            if (dropBuffer.title !== "" || core.holding) return;
            const t = notesStore.newestBut([winBuffer.title]);
            if (t !== "") dropBuffer.title = t;
            else if (winBuffer.title === "") dropBuffer.title = "Scratch";
        });
    }
    // the open window is on no note: the newest one the dropdown isn't on, else an empty pane
    function winFallback() {
        if (core.holding || !core.winOpen) return;
        notesStore.refresh(() => {
            if (!core.winOpen || winBuffer.title !== "" || core.holding) return;
            winBuffer.title = notesStore.newestBut([dropBuffer.title]);
        });
    }
    // A view's note left the folder: the newest note the other view isn't on takes its place at once, unless the buffer
    // has keys of its own for it (typed, or taken during a rename), whose save writes the note again.
    function leave(b, title) {
        Qt.callLater(() => {
            if (title === "" || b.title !== title || b.frozen || b.paused || b.dirty) return;
            const other = b === dropBuffer ? winBuffer : dropBuffer;
            // "": none left, or a hold to wait for; the fallback reads the list again
            b.title = core.holding ? "" : notesStore.newestBut([title, other.title]);
        });
    }

    property string lastFolder
    onFolderChanged: {
        // the option changed: both views start over in the new folder
        if (lastFolder !== "" && folder !== lastFolder) {
            dropBuffer.title = "";
            winBuffer.title = "";
        }
        lastFolder = folder;
    }
    onHoldingChanged: if (!holding) Qt.callLater(d.resume)

    QtObject {
        id: d
        // an open or pop-out asked for during a hold: { run, title }
        property var waiting: null
        // the note a trash froze a buffer on
        property string trashing

        function wait(run, title) {
            d.waiting = { run: run, title: title };
        }
        // the dropdown lets its note go: saved first; the fallback then picks another
        function free() {
            dropBuffer.flush();
            dropBuffer.title = "";
        }
        // the hold ended: what waited for it runs, unless it was for a note trashed meanwhile
        function resume() {
            if (core.holding) return;
            const w = d.waiting, gone = d.trashing;
            d.waiting = null;
            d.trashing = "";
            const trashed = w && w.title !== "" && w.title === gone && dropBuffer.title !== gone && winBuffer.title !== gone;
            if (w && !trashed) w.run(w.title);
            if (core.started && dropBuffer.title === "") core.fallback();
            if (core.winOpen && winBuffer.title === "") core.winFallback();
        }
    }

    NotesStore {
        id: notesStore
        folder: core.folder
        instanceId: core.instanceId
        pinned: Array.isArray(core.config.pinned) ? core.config.pinned : []
        buffers: [dropBuffer, winBuffer]
        viewOpen: (!!core.dropHost && core.dropHost.dropOpen) || core.winOpen
        onGone: title => {
            core.leave(dropBuffer, title);
            core.leave(winBuffer, title);
        }
        // Sent before the buffers on `from` move. A request waiting for the rename follows it, and a view on a note
        // named `to` that was never written (so the rename took its name) gives way.
        onRenamed: (from, to) => {
            if (d.waiting && d.waiting.title === from) d.waiting.title = to;
            for (const b of [dropBuffer, winBuffer]) {
                if (b.title !== to || b.paused) continue;
                b.flush();
                b.title = "";
            }
        }
    }
    NoteBuffer {
        id: dropBuffer
        folder: core.folder
        pendingDir: notesStore.pendingDir
        runtimeDir: notesStore.runtimeDir
        launch: Dock.launch
        onTitleChanged: if (title === "" && core.started) Qt.callLater(core.fallback)
        onLostChanged: if (lost) core.leave(dropBuffer, title)
        onFrozenChanged: if (frozen) d.trashing = title
    }
    NoteBuffer {
        id: winBuffer
        folder: core.folder
        pendingDir: notesStore.pendingDir
        runtimeDir: notesStore.runtimeDir
        launch: Dock.launch
        onTitleChanged: if (title === "" && core.winOpen) Qt.callLater(core.winFallback)
        onLostChanged: if (lost) core.leave(winBuffer, title)
        onFrozenChanged: if (frozen) d.trashing = title
    }
    LazyLoader {
        id: winLoader
        active: false
        NotesWindow { owner: core }
    }
    Timer { id: winClose; interval: 50; onTriggered: winLoader.active = false }
    Connections {
        target: Dock
        function onCloseAll() { core.flush(); }
    }
}
