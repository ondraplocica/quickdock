import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"

// One open note, <folder>/<title>.md (title "" = no note). notes.py does every read and write of the note itself:
// FileView follows links, writes through them and can report a failed atomic commit as saved.
// A save first writes the text to a pending file, <pendingDir>/<key>.<seq>.json, synchronously, so it is on disk
// before anything else happens; then `notes.py commit <pendingDir> <key>` writes it to the note (keeping a version
// changed on disk meanwhile as a conflict copy) and deletes the pending file. Saves run 700 ms after the last edit, on
// flush(), before another note opens and on destruction, where the commit is started through `launch` so it outlives
// the dock. Opening a note commits whatever is pending for it (also from another view), then reads it.
// A FileView watches the note only to trigger a read: the same hash as ours is our own save; another version is
// adopted (reloaded()) while nothing is unsaved, and otherwise left to the next commit's conflict copy.
// One helper run at a time per note; an old note's runs go on after a switch, and their results are dropped.
Item {
    id: buf
    property string folder
    property string title
    property string pendingDir: Quickshell.statePath("notes-pending")
    // the owner passes Dock.launch; used only on destruction
    property var launch: null
    readonly property string text: d.text
    readonly property bool dirty: d.dirty
    // the first read is done and the note can be edited; the editor is read-only while false
    readonly property bool ready: d.ready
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
        d.save();
    }

    onFolderChanged: d.open()
    onTitleChanged: d.open()
    Component.onCompleted: {
        d.live = true;
        d.open();
    }
    // The jobs die with the buffer (a Process kills its child): their notes' commits start again detached.
    Component.onDestruction: {
        if (d.path !== "" && d.dirty) d.stash();
        if (typeof buf.launch !== "function") return;
        for (const key of Object.keys(d.unsettled))
            buf.launch(["python3", "-I", d.helper, "commit", buf.pendingDir, key]);
    }

    QtObject {
        id: d
        property bool live
        property int gen                    // bumped by open(): results of the runs for the note before are dropped
        // the open note; path "" = none
        property string folder
        property string title
        property string path
        property string key
        property string text
        property bool dirty
        property bool ready
        property string error
        property bool loaded                // its first read came back
        // hash of the version last read, or last handed to the helper (null: none); a pending save's `base`
        property var base: null
        property var stashed: null          // the text of the newest pending file written for it
        property var job: null              // the helper run for it now
        property bool wantSave
        property bool wantRead
        // key -> serial of our newest pending file for that note, until a commit run that started after it succeeds
        property var unsettled: ({})
        property int serial
        property real ms
        property int n: Math.floor(Math.random() * 900000)
        property bool stashOk
        readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")

        function run(args, input, done) {
            return jobComp.createObject(buf, {
                command: ["python3", "-I", d.helper].concat(args), input: input, done: done });
        }

        // {folder, title, path, key} of the note asked for; null for none; false for a title that isn't a plain name
        function target() {
            const f = buf.folder.replace(/\/+$/, ""), t = buf.title;
            if (t === "") return null;
            if (!f.startsWith("/") || f.includes("\0") || t.includes("/") || t.includes("\0") || t.startsWith("."))
                return false;
            return { folder: f, title: t, path: f + "/" + t + ".md", key: Qt.md5(f + "/" + t) };
        }

        function open() {
            if (!d.live) return;
            const t = d.target();
            const path = t ? t.path : "";
            if (path !== "" && path === d.path) return;
            // The note before: its text into a pending file, and a commit for it. Should that write fail (the pending
            // folder can't be written), the text is lost: the switch can't wait.
            if (d.path !== "" && d.dirty && d.stash()) d.commitAside(d.key);
            saveTimer.stop();
            d.gen++;
            d.job = null;
            d.wantSave = false;
            d.wantRead = false;
            d.folder = t ? t.folder : "";
            d.title = t ? t.title : "";
            d.path = path;
            d.key = t ? t.key : "";
            d.text = "";
            d.dirty = false;
            d.ready = false;
            d.loaded = false;
            d.base = null;
            d.stashed = null;
            d.error = t === false ? "Couldn't open" : "";
            watcher.path = path;
            if (path === "") {
                buf.reloaded();
                return;
            }
            // whatever is pending for it goes in first, then the read
            const gen = d.gen, key = d.key, serial = d.unsettled[key];
            d.job = d.run(["commit", buf.pendingDir, key], null, o => {
                d.settle(key, o, serial);
                if (gen !== d.gen) return;
                d.job = null;
                if (!o || !o.ok) d.error = "Couldn't save";
                d.wantRead = true;
                d.next();
            });
        }

        // Writes the open note's text to a new pending file, unless the newest one already holds it. False if that
        // failed. The text is then on disk, so `base` moves on to it: the next pending save builds on this one.
        function stash() {
            if (d.stashed === d.text) return true;
            d.ms = Math.max(Date.now(), d.ms);
            d.n = (d.n + 1) % 1000000;
            const name = buf.pendingDir + "/" + d.key + "." + String(d.ms).padStart(13, "0") + "-"
                + String(d.n).padStart(6, "0") + ".json";
            const json = JSON.stringify({ folder: d.folder, title: d.title, text: d.text, base: d.base });
            // pf.path is "" between writes, which clears what it holds, so setText() always writes
            pf.path = name;
            d.stashOk = false;
            pf.setText(json);
            pf.path = "";
            // FileView reports a failed atomic commit (a full disk) as saved: read the file back
            check.path = name;
            const ok = d.stashOk && check.text() === json;
            check.path = "";
            if (!ok) {
                d.error = "Couldn't save";
                return false;
            }
            d.stashed = d.text;
            d.base = Qt.md5(d.text);
            d.unsettled[d.key] = ++d.serial;
            return true;
        }

        function save() {
            saveTimer.stop();
            if (d.path === "" || !d.dirty || !d.stash()) return;
            d.wantSave = true;
            d.next();
        }

        // a commit run for key came back: if it succeeded and started after our newest pending file, key is settled
        function settle(key, o, serial) {
            if (o && o.ok && d.unsettled[key] === serial) delete d.unsettled[key];
        }

        function commitAside(key) {
            const serial = d.unsettled[key];
            d.run(["commit", buf.pendingDir, key], null, o => d.settle(key, o, serial));
        }

        // starts the next helper run for the open note unless one is running: a commit before a read
        function next() {
            if (d.job || d.path === "") return;
            const gen = d.gen, key = d.key;
            if (d.wantSave) {
                d.wantSave = false;
                const stashed = d.stashed, serial = d.unsettled[key];
                d.job = d.run(["commit", buf.pendingDir, key], null, o => {
                    d.settle(key, o, serial);
                    if (gen !== d.gen) return;
                    d.job = null;
                    if (o && o.ok) {
                        if (d.text === stashed) d.dirty = false;
                        if (d.error === "Couldn't save") d.error = "";
                        buf.saved();
                    } else {
                        // the pending file stays; the next save or flush() tries again
                        d.error = "Couldn't save";
                    }
                    if (gen === d.gen) d.next();
                });
            } else if (d.wantRead) {
                d.wantRead = false;
                d.job = d.run(["read", d.folder], { title: d.title }, o => {
                    if (gen !== d.gen) return;
                    d.job = null;
                    d.fromDisk(o);
                    if (gen === d.gen) d.next();
                });
            }
        }

        // a read came back: the first one opens the note, later ones follow changes made outside
        function fromDisk(o) {
            const first = !d.loaded;
            d.loaded = true;
            if (o && o.ok) {
                if (d.error === "Couldn't open") d.error = "";
                d.ready = true;
                if (first || (o.hash !== d.base && !d.dirty)) {
                    d.text = o.text;
                    d.base = o.hash;
                    d.stashed = null;
                    buf.reloaded();
                }
            } else if (o && o.error === "missing") {
                // a new note, or deleted outside: the next edit writes it (again)
                d.ready = true;
                if (first) buf.reloaded();
            } else {
                // a link or anything else that isn't a regular file, text that isn't UTF-8, or unreadable
                d.ready = false;
                d.error = "Couldn't open";
                if (first) buf.reloaded();
            }
        }

        function changed() {
            if (d.path === "") return;
            d.wantRead = true;
            d.next();
        }
    }

    Component { id: jobComp; Job {} }
    Timer { id: saveTimer; interval: 700; onTriggered: d.save() }

    // only tells us that the note changed; never reads or writes it
    FileView {
        id: watcher
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: d.changed()
    }
    // writes pending files
    FileView {
        id: pf
        preload: false
        blockWrites: true
        atomicWrites: true
        printErrors: false
        onSaved: d.stashOk = true
        onSaveFailed: d.stashOk = false
    }
    // reads a pending file back right after it was written
    FileView {
        id: check
        preload: false
        blockAllReads: true
        printErrors: false
    }
}
