import QtQuick
import Quickshell.Io
import "../../core"

// One open note, <folder>/<title>.md (title "" = no note). It saves 700 ms after the last edit, at once on flush(),
// before switching to another note and on destruction. It follows the file on disk: a change that holds the text of
// our last save is our own and is ignored; any other change is adopted when nothing is unsaved (reloaded()). With
// unsaved edits, `notes.py conflict` first copies the disk version to "<title> (conflict ...).md", then ours is saved.
// What FileView does (Quickshell 0.3.0, seen on the test VM): our own atomic save fires fileChanged before saved, and
// the reload it starts is dropped while our write is still running; an in-place write or a rename over the file from
// outside fires fileChanged once; a delete fires it too, and the reload then fails with FileNotFound. setText() of the
// text it already holds writes nothing; with blockWrites, saved or saveFailed fires before setText() returns.
Item {
    id: buf
    property string folder
    property string title
    readonly property string path: folder !== "" && title !== "" ? folder.replace(/\/+$/, "") + "/" + title + ".md" : ""
    readonly property string text: d.text
    readonly property bool dirty: d.dirty
    readonly property string error: d.error
    signal saved()
    // the text was replaced from disk (another note opened, or the file changed outside): the editor resets to it
    signal reloaded()

    // new text from the editor
    function edit(t: string) {
        if (!d.ready || t === d.text) return;
        d.text = t;
        d.dirty = true;
        saveTimer.restart();
    }
    // saves now, if anything is unsaved
    function flush() {
        if (d.dirty) d.write(true);
    }

    onPathChanged: d.open()
    Component.onCompleted: {
        d.live = true;
        d.open();
    }
    Component.onDestruction: flush()

    QtObject {
        id: d
        property bool live
        property string path                // the file open now
        property string folder
        property string title
        property string text
        property bool dirty
        property string error
        // the open file has been read, or found missing: edits count from now on
        property bool ready
        // the text of our last save (or of the last read): a change on disk that holds it is our own
        property string lastSaved
        property string prevSaved           // lastSaved before the write in flight, put back if it fails
        // FileView skips a write of the text it holds, and after a failed write it holds that text: read the file
        // again before the next write
        property bool stale
        property bool rereading
        // the file changed on disk under unsaved edits: the disk version is copied away before ours is written
        property bool conflict
        property bool resolving             // notes.py conflict is running
        property int gen                    // bumped by open(), so a conflict result for the note before is dropped
        readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")

        function open() {
            if (!d.live || d.path === buf.path) return;
            // a read or write of the note before still running finishes (and signals) now, while it is open
            fv.waitForJob();
            if (d.dirty) d.write(true);
            saveTimer.stop();
            d.gen++;
            d.path = buf.path;
            d.folder = buf.folder.replace(/\/+$/, "");
            d.title = buf.title;
            d.text = "";
            d.lastSaved = "";
            d.dirty = false;
            d.error = "";
            d.stale = false;
            d.conflict = false;
            d.resolving = false;
            d.ready = false;
            fv.path = d.path;
            if (d.path === "") buf.reloaded();
        }

        // what a read of the open file found: its text, or `missing`
        function fromDisk(disk, missing) {
            if (!d.ready) {
                d.text = disk;
                d.lastSaved = disk;
                d.error = "";
                d.ready = true;
                buf.reloaded();
            } else if (!missing && disk === d.lastSaved) {
                return;
            } else if (!d.dirty) {
                // deleted outside with nothing unsaved: keep showing the text; the next edit writes the file again
                if (missing) return;
                d.text = disk;
                d.lastSaved = disk;
                buf.reloaded();
            } else if (!missing && disk === d.text) {
                d.lastSaved = disk;
                d.dirty = false;
                saveTimer.stop();
            } else {
                d.conflict = true;
                if (!d.rereading) d.write(false);
            }
        }

        // Writes our text to the open file. A pending conflict copy goes first, except for a sync write (flush() on a
        // note switch or destruction can't wait for the helper): ours wins then, and a disk version not yet copied
        // away is lost.
        function write(sync) {
            if (!d.ready) return;
            saveTimer.stop();
            if (d.stale) {
                d.stale = false;
                d.rereading = true;
                fv.reload();
                fv.waitForJob();
                d.rereading = false;
            }
            if (d.conflict && !sync) {
                d.resolve();
                return;
            }
            d.conflict = false;
            d.prevSaved = d.lastSaved;
            d.lastSaved = d.text;
            d.dirty = false;
            fv.blockWrites = sync;
            fv.setText(d.text);
            fv.blockWrites = false;
        }

        function resolve() {
            if (d.resolving) return;
            d.resolving = true;
            const gen = d.gen;
            jobComp.createObject(buf, {
                command: ["python3", "-I", d.helper, "conflict", d.folder],
                input: { title: d.title },
                done: o => {
                    if (gen !== d.gen) return;
                    d.resolving = false;
                    // "missing": the file is gone (deleted elsewhere), so there is nothing of theirs to keep
                    if (o && (o.ok || o.error === "missing")) {
                        d.conflict = false;
                        if (d.dirty) d.write(false);
                    } else {
                        // theirs couldn't be copied: don't write over it; the next edit or flush() tries again
                        d.error = "Couldn't save";
                    }
                }
            });
        }
    }

    Component { id: jobComp; Job {} }
    Timer { id: saveTimer; interval: 700; onTriggered: d.write(false) }

    FileView {
        id: fv
        watchChanges: true
        atomicWrites: true
        printErrors: false
        // while the helper copies the disk version away, later changes wait: ours is written next anyway
        onFileChanged: if (!d.resolving) reload()
        onLoaded: d.fromDisk(text(), false)
        onLoadFailed: err => {
            if (err === FileViewError.FileNotFound) d.fromDisk("", true);
            // unreadable: never written over either, so edits don't count
            else if (!d.ready) d.error = "Couldn't save";
        }
        onSaved: {
            d.error = "";
            buf.saved();
        }
        onSaveFailed: {
            d.error = "Couldn't save";
            d.dirty = true;
            d.lastSaved = d.prevSaved;
            d.stale = true;
        }
    }
}
