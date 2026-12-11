import QtQuick
import Quickshell
import Quickshell.Io
import "widgets/notes"

// Test scene for NoteBuffer (test VM only): two buffers on <NB_DIR>/T.md, driven over ipc by tests/vm/notes-buffer.sh.
// Run: NB_DIR=<folder> quickshell -p <repo>/tests/vm/notes-buffer
// `core` and `widgets/notes` here are symlinks into the repo, laid out like the repo so that NoteBuffer's own import of
// ../../core and its path to notes.py resolve: Quickshell does not load imports from outside the shell's folder.
ShellRoot {
    id: root
    property var bufs: []
    Item { id: holder }
    Component { id: bufComp; NoteBuffer {} }
    Component.onCompleted: bufs = [0, 1].map(() => bufComp.createObject(holder, { folder: Quickshell.env("NB_DIR"), title: "T" }))

    IpcHandler {
        target: "nb"
        function edit(i: int, t: string): void { root.bufs[i].edit(t); }
        function flush(i: int): void { root.bufs[i].flush(); }
        // destroys buffer i, as closing a view or rebuilding the bar does
        function drop(i: int): void { root.bufs[i].destroy(); }
        function open(i: int, title: string): void { root.bufs[i].title = title; }
        function text(i: int): string { return root.bufs[i].text; }
        function dirty(i: int): bool { return root.bufs[i].dirty; }
        function error(i: int): string { return root.bufs[i].error; }
    }
}
