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
// - A rename or trash moves whichever view holds the note: the store moves its buffers, and a rename never takes the
//   title of the other view's note. While it holds one (paused or frozen), no note changes hands and no view picks a
//   note: the last open or pop-out asked for waits until it ends (a window's request goes if the window closes first).
// - A note that leaves the folder while a view is on it with nothing typed (trashed here, renamed or deleted
//   elsewhere) gives way at once, before the editor takes keys meant for a note that's gone, to the newest note the
//   other view isn't on.
// - Saves: 700 ms after typing stops (NoteBuffer), when a dropdown or the window closes, and on Dock's closeAll, which
//   every restart runs first: Component.onDestruction doesn't run when the dock gets SIGTERM. The last Widget's
//   release saves too, and the window goes with the core.
// - Anytype: each view can show an Anytype page read-only instead of its note (dropPage, winPage: the panes of that view
//   share it, as they share its buffer). Its buffer keeps the note meanwhile, untouched; the page goes when the view
//   picks a note (open, openInWindow, also the note it is on), when the dropdown picks the window's note (the window
//   comes forward on it) and when the window closes.
// - action(), for keys and tests: `new <title>`, `open <title>` (the dropdown's note, its title cleaned as `new` cleans
//   it; neither opens the dropdown), `pin <title>` (pins, or unpins a pinned note), `trash <title>` (no second click),
//   `search <query>` (both views show the same search), `popout` and `view <notes|commands|shortcuts>`.
// - Commands and Shortcuts: two more views of the dropdown (not the window), each a ListStore on a file of its own
//   (options `commandsFile`, `shortcutsFile`); `view` is the one the dropdown shows, kept across restarts.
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
    // the Anytype page a view shows instead of its note, { space, id, name, markdown }, or null
    property var dropPage: null
    property var winPage: null
    // the window is open (it unloads 50 ms after it closes, as the settings window does)
    property bool winOpen: false
    // a rename (paused) or trash (frozen) holds a buffer
    readonly property bool holding: dropBuffer.paused || dropBuffer.frozen || winBuffer.paused || winBuffer.frozen
    readonly property string home: Quickshell.env("HOME")
    // "" until started
    readonly property string folder: started ? expand(config.folder || "~/.local/share/quickdock/notes") : ""
    readonly property string oldFile: config.file ? expand(config.file) : home + "/.local/share/quickdock/notes.md"
    // the Commands and Shortcuts lists (ListStore), in files of their own outside the notes folder
    readonly property alias commands: commandsStore
    readonly property alias shortcuts: shortcutsStore
    // the `terminal` option: the words that start a terminal running a command ("" finds one)
    readonly property string terminalCmd: typeof config.terminal === "string" ? config.terminal : ""
    // The dropdown's view: "notes", "commands" or "shortcuts". setView() shows it at once (pickedView) and keeps it in
    // widgetConfig.<instanceId>.view, as pins are kept, so the dropdown opens on it after a restart too.
    property string pickedView: ""
    readonly property string view: d.isView(pickedView) ? pickedView : d.isView(config.view) ? config.view : "notes"

    function setView(v) {
        if (!d.isView(v) || v === core.view) return;
        core.pickedView = v;
        if (core.instanceId !== "") Dock.saveWidget(core.instanceId, { view: v });
    }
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
    // the dropdown's note; the window's note brings the window forward instead, showing the note
    function open(title) {
        if (title !== "" && title === winBuffer.title) {
            core.winPage = null;
            core.focusWindow();
            return;
        }
        core.dropPage = null;
        if (core.holding) {
            d.wait("open", title);
            return;
        }
        dropBuffer.title = title;
        if (core.dropHost && core.dropHost.dropOpen) core.dropHost.focusEditor();
    }
    // The open window's note (picked or made in the window); the dropdown's note moves to the window. Nothing while the
    // window is closed: a request that waited for a hold and outlived the window would put winBuf on a note no window
    // shows, and take it from the dropdown.
    function openInWindow(title) {
        if (!core.winOpen || title === "") return;
        core.winPage = null;
        if (title === winBuffer.title) return;
        if (core.holding) {
            d.wait("window", title);
            return;
        }
        if (title === dropBuffer.title) d.free();
        winBuffer.title = title;
    }
    // The dropdown closes, the window opens or comes forward, and the dropdown's note moves to it.
    function popOut() {
        if (!core.started) return;
        if (core.holding) {
            d.wait("popout", "");
            return;
        }
        const h = core.dropHost;
        if (h && h.dropOpen) h.flip();
        const t = dropBuffer.title, shown = core.winOpen;
        if (!shown) {
            core.winOpen = true;
            // closed less than 50 ms ago: a new window all the same
            if (winClose.running) {
                winClose.stop();
                winLoader.active = false;
            }
            winLoader.active = true;
        }
        core.openInWindow(t);
        if (shown) core.focusWindow();
        else if (winBuffer.title === "") core.winFallback();
    }
    // The window comes forward with its editor focused. An open dropdown closes: its focus grab would keep the keys.
    function focusWindow() {
        const h = core.dropHost;
        if (h && h.dropOpen) h.flip();
        if (!core.winOpen) return;
        Hyprland.dispatch("focuswindow title:^quickdock notes$");
        if (winLoader.item) winLoader.item.focusEditor();
    }
    // the window closed (NotesWindow): its note saves and is free again, and a request of the window's that waits for
    // a hold goes with it
    function windowClosed() {
        if (!core.winOpen) return;
        winBuffer.flush();
        if (d.waiting && d.waiting.kind === "window") d.waiting = null;
        core.winPage = null;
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
        } else if (cmd === "view") {
            core.setView(rest);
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
        // an open or pop-out asked for during a hold: { kind: "open" (the dropdown's), "window" or "popout", title }
        property var waiting: null
        // the notes trashes froze a buffer on since the last hold ended
        property var trashing: []

        function isView(v) {
            return v === "notes" || v === "commands" || v === "shortcuts";
        }
        function wait(kind, title) {
            d.waiting = { kind: kind, title: title };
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
            d.trashing = [];
            const trashed = !!w && w.title !== "" && gone.indexOf(w.title) >= 0 && dropBuffer.title !== w.title
                && winBuffer.title !== w.title;
            if (w && !trashed) {
                if (w.kind === "open") core.open(w.title);
                else if (w.kind === "window") core.openInWindow(w.title);
                else core.popOut();
            }
            if (core.started && dropBuffer.title === "") core.fallback();
            if (core.winOpen && winBuffer.title === "") core.winFallback();
        }
    }

    NotesStore {
        id: notesStore
        folder: core.folder
        instanceId: core.instanceId
        pinned: Array.isArray(core.config.pinned) ? core.config.pinned : []
        anytypeSpace: typeof core.config.anytypeSpace === "string" ? core.config.anytypeSpace : ""
        buffers: [dropBuffer, winBuffer]
        viewOpen: (!!core.dropHost && core.dropHost.dropOpen) || core.winOpen
        onGone: title => {
            core.leave(dropBuffer, title);
            core.leave(winBuffer, title);
        }
        // a request waiting for the rename follows it (the rename never takes a title a buffer holds: the store passes
        // them to notes.py as taken)
        onRenamed: (from, to) => {
            if (d.waiting && d.waiting.title === from) d.waiting.title = to;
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
        onFrozenChanged: if (frozen) d.trashing = d.trashing.concat([title])
    }
    NoteBuffer {
        id: winBuffer
        folder: core.folder
        pendingDir: notesStore.pendingDir
        runtimeDir: notesStore.runtimeDir
        launch: Dock.launch
        onTitleChanged: if (title === "" && core.winOpen) Qt.callLater(core.winFallback)
        onLostChanged: if (lost) core.leave(winBuffer, title)
        onFrozenChanged: if (frozen) d.trashing = d.trashing.concat([title])
    }
    ListStore {
        id: commandsStore
        kind: "commands"
        file: core.started ? core.expand(core.config.commandsFile || "~/.local/share/quickdock/commands.md") : ""
        terminalOption: core.terminalCmd
        home: core.home
    }
    ListStore {
        id: shortcutsStore
        kind: "shortcuts"
        file: core.started ? core.expand(core.config.shortcutsFile || "~/.local/share/quickdock/shortcuts.md") : ""
        terminalOption: core.terminalCmd
        home: core.home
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
