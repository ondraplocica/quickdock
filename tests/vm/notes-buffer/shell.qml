import QtQuick
import Quickshell
import Quickshell.Io
import "widgets/notes"

// Test scene for NoteBuffer (test VM only): two buffers on <NB_DIR>/T.md, driven over ipc by tests/vm/notes-buffer.sh.
// Run: NB_DIR=<notes folder> NB_PENDING=<pending folder> [NB_RUNTIME=<runtime pending folder>] \
//      quickshell -p <repo>/tests/vm/notes-buffer
// `core` and `widgets/notes` here are symlinks into the repo, laid out like the repo so that NoteBuffer's own import of
// ../../core and its path to notes.py resolve: Quickshell does not load imports from outside the shell's folder.
ShellRoot {
    id: root
    property var bufs: []
    // what the dock's Dock.launch does, minus the systemd scope
    function detach(cmd) { Quickshell.execDetached(cmd); }
    Item { id: holder }
    Component { id: bufComp; NoteBuffer {} }
    function make(title) {
        const props = { folder: Quickshell.env("NB_DIR"), title: title, pendingDir: Quickshell.env("NB_PENDING"),
            launch: root.detach };
        // not XDG_RUNTIME_DIR itself: quickshell keeps its ipc sockets there
        if (Quickshell.env("NB_RUNTIME")) props.runtimeDir = Quickshell.env("NB_RUNTIME");
        return bufComp.createObject(holder, props);
    }
    Component.onCompleted: bufs = [make("T"), make("T")]

    // tour(): opens the notes M01 ... in turn, each one as soon as the one before is ready
    property int touring: 0   // opens still to come
    property int tourNotes: 1
    property int tourStep: 0
    property var tourBuf: null
    function tourNext() {
        if (!touring) { tourBuf = null; return; }
        touring--;
        tourBuf.title = "M" + String(tourStep++ % tourNotes + 1).padStart(2, "0");
    }
    Connections {
        target: root.tourBuf
        // not from inside the buffer's own change
        function onReadyChanged() { if (root.tourBuf.ready) Qt.callLater(root.tourNext); }
    }

    IpcHandler {
        target: "nb"
        function edit(i: int, t: string): void { root.bufs[i].edit(t); }
        // n characters, more than an ipc argument may hold
        function fill(i: int, n: int): void { root.bufs[i].edit("x".repeat(n)); }
        function flush(i: int): void { root.bufs[i].flush(); }
        // destroys buffer i, as closing a view or rebuilding the bar does
        function drop(i: int): void { root.bufs[i].destroy(); }
        function open(i: int, title: string): void { root.bufs[i].title = title; }
        // what the store does around a trash of the note
        function freeze(i: int, on: bool): void { root.bufs[i].frozen = on; }
        // what the store does around a rename: pause with the id that marks the saves recorded meanwhile, and after
        // the file moved, moved()
        function pause(i: int, on: bool, id: string): void {
            if (on) root.bufs[i].pauseId = id;
            root.bufs[i].paused = on;
            if (!on) root.bufs[i].pauseId = "";
        }
        function moved(i: int, from: string, to: string, created: bool): void {
            root.bufs[i].moved(Quickshell.env("NB_DIR"), from, to, created);
        }
        // what a view does when it opens
        function recheck(i: int): void { root.bufs[i].recheck(); }
        // a new buffer i (after drop) on another note
        function make(i: int, title: string): void { root.bufs[i] = root.make(title); }
        // opens M01 to M<notes> in turn on buffer i (on M01 already), <rounds> times over; touring() is how many are left
        function tour(i: int, notes: int, rounds: int): void {
            root.tourNotes = notes; root.tourStep = 1; root.touring = notes * rounds - 1; root.tourBuf = root.bufs[i];
            root.tourNext();
        }
        function touring(): int { return root.touring; }
        function title(i: int): string { return root.bufs[i].title; }
        function text(i: int): string { return root.bufs[i].text; }
        function dirty(i: int): bool { return root.bufs[i].dirty; }
        function ready(i: int): bool { return root.bufs[i].ready; }
        function error(i: int): string { return root.bufs[i].error; }
        function unsaved(i: int): int { return root.bufs[i].unsaved; }
        function existed(i: int): bool { return root.bufs[i].existed; }
        function lost(i: int): bool { return root.bufs[i].lost; }
        function md5(t: string): string { return Qt.md5(t); }
    }
}
