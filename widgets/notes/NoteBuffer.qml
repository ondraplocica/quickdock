import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"

// One open note, <folder>/<title>.md (title "" = no note). notes.py does every read and write of the note itself:
// FileView follows links, writes through them and can report a failed atomic commit as saved.
// A save first writes the text to a pending file, <pendingDir>/<key>.<seq>.json, synchronously, so it is on disk
// before anything else happens; then `notes.py commit` writes it to the note (keeping a version changed on disk
// meanwhile as a conflict copy) and deletes the pending file. Saves run 700 ms after the last edit, on flush(), before
// another note opens and on destruction, where the commit is started through `launch` so it outlives the dock.
// Opening a note commits whatever is pending for it (also from another view), then reads it.
// The buffer never drops a text it couldn't get to disk. A text the pending folder won't take (a full disk) is held in
// memory and written by `notes.py commit-stdin` instead; on destruction it goes to a pending file in runtimeDir (tmpfs)
// if the pending folder still won't take it. Held texts and failed commits, also of notes no longer open, are tried
// again on every save and every 5 s; `unsaved` counts those notes, and while there are any, `error` is "Couldn't
// save". Reopening such a note shows that text rather than the one on disk.
// A FileView watches the note only to trigger a read: the same hash as ours is our own save; another version is
// adopted (reloaded()) while nothing is unsaved, and otherwise left to the next commit's conflict copy.
// One helper run at a time per note; an old note's runs go on after a switch.
Item {
    id: buf
    property string folder
    property string title
    // The store passes its own; neither default depends on the checkout the dock runs from.
    property string pendingDir: {
        const s = Quickshell.env("XDG_STATE_HOME");
        const state = s && String(s).startsWith("/") ? s : Quickshell.env("HOME") + "/.local/state";
        return state + "/quickdock/notes-pending";
    }
    property string runtimeDir: {
        const r = Quickshell.env("XDG_RUNTIME_DIR");
        return r && String(r).startsWith("/") ? r + "/quickdock/notes-pending" : "";
    }
    // the owner passes Dock.launch; used only on destruction
    property var launch: null
    readonly property string text: d.text
    readonly property bool dirty: d.dirty
    // the first read is done and the note can be edited; the editor is read-only while false
    readonly property bool ready: d.ready
    readonly property string error: d.unsaved > 0 ? "Couldn't save" : d.error
    // notes whose newest text is held in memory or whose last commit failed
    readonly property int unsaved: d.unsaved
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
    // saves now, and tries again whatever couldn't be saved
    function flush() {
        d.save();
    }

    onFolderChanged: d.open()
    onTitleChanged: d.open()
    Component.onCompleted: {
        d.live = true;
        d.open();
    }
    // The jobs die with the buffer (a Process kills its child): the commits start again detached. A held text goes
    // to a pending file, in runtimeDir if the pending folder won't take it.
    Component.onDestruction: {
        const just = d.path !== "" && d.dirty ? d.record() : "";
        for (const key of Object.keys(d.saves)) {
            const e = d.saves[key];
            if (e.held && !(key !== just && d.stash(e, buf.pendingDir))
                    && !(buf.runtimeDir !== "" && d.stash(e, buf.runtimeDir)))
                console.warn("NoteBuffer: nowhere to save", e.folder + "/" + e.title + ".md");
        }
        if (typeof buf.launch !== "function") return;
        for (const key of Object.keys(d.saves))
            buf.launch(["python3", "-I", d.helper].concat(d.commitArgs(key)));
    }

    QtObject {
        id: d
        property bool live
        property int gen                    // bumped by open(): reads for the note before are dropped
        // the open note; path "" = none
        property string folder
        property string title
        property string path
        property string key
        property string text
        property bool dirty
        property bool ready
        property string error               // "Couldn't open"; `unsaved` decides "Couldn't save"
        property bool loaded                // its first read came back
        // hash of the version the open note's next save builds on: a pending save's `base` (null: none)
        property var base: null
        property bool wantOpen              // the commit before its first read
        property bool wantRead
        property var opened: null           // the newest pending text, when the commit on open failed
        // key -> {key, folder, title, text, base, serial, held, failed, again} for each note this buffer saved whose
        // newest text (null: only pending files from before) isn't known to be in the note. held: that text is only
        // in memory; failed: the last helper run for it failed; again: it wants a helper run
        property var saves: ({})
        property int unsaved                // saves held or failed
        property var busy: ({})             // key -> true while a helper run for that note goes on
        property int serial
        property real ms
        property int n: Math.floor(Math.random() * 900000)
        property bool stashOk
        readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")

        function run(args, input, done) {
            return jobComp.createObject(buf, {
                command: ["python3", "-I", d.helper].concat(args), input: input, done: done });
        }

        function commitArgs(key) {
            return ["commit", buf.pendingDir].concat(buf.runtimeDir !== "" ? [buf.runtimeDir] : [], [key]);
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
            // the note before: its text as a save, committed after the switch
            const old = d.path !== "" && d.dirty ? d.record() : "";
            saveTimer.stop();
            d.gen++;
            d.wantOpen = false;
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
            d.opened = null;
            d.error = t === false ? "Couldn't open" : "";
            watcher.path = path;
            if (old !== "") d.step(old);
            if (path === "") {
                buf.reloaded();
                return;
            }
            // whatever is pending for it goes in first, then a held text, then the read
            const e = d.saves[d.key];
            if (e && (e.held || e.failed)) e.again = true;
            d.wantOpen = true;
            d.step(d.key);
        }

        // The open note's text becomes its newest save: into a pending file, or held. Returns the note's key.
        function record() {
            let e = d.saves[d.key];
            if (!e)
                e = d.saves[d.key] = { key: d.key, folder: d.folder, title: d.title, text: null, base: null,
                    serial: 0, held: false, failed: false, again: false };
            if (e.text !== d.text) {
                // a held text never reached the note, so the next one builds on what it built on
                e.text = d.text;
                e.base = d.base;
                e.serial = ++d.serial;
                d.put(e);
            } else if (e.held) {
                d.put(e);
            } else if (e.failed) {
                e.again = true;
            }
            return d.key;
        }

        // e's text into a pending file, else held in memory; either way a helper run follows
        function put(e) {
            e.held = !d.stash(e, buf.pendingDir);
            e.again = true;
            if (!e.held && e.key === d.key) d.base = Qt.md5(e.text);
            d.count();
        }

        function count() {
            let n = 0;
            for (const key in d.saves)
                if (d.saves[key].held || d.saves[key].failed) n++;
            d.unsaved = n;
        }

        // Writes e as a new pending file in dir, synchronously; false if that failed.
        function stash(e, dir) {
            d.ms = Math.max(Date.now(), d.ms);
            d.n = (d.n + 1) % 1000000;
            const name = dir + "/" + e.key + "." + String(d.ms).padStart(13, "0") + "-"
                + String(d.n).padStart(6, "0") + ".json";
            const json = JSON.stringify({ folder: e.folder, title: e.title, text: e.text, base: e.base });
            // pf.path is "" between writes, which clears what it holds, so setText() always writes
            pf.path = name;
            d.stashOk = false;
            pf.setText(json);
            pf.path = "";
            // FileView reports a failed atomic commit (a full disk) as saved: read the file back
            check.path = name;
            const ok = d.stashOk && check.text() === json;
            check.path = "";
            return ok;
        }

        function save() {
            saveTimer.stop();
            d.retry(d.path !== "" && d.dirty ? d.record() : "");
        }

        // held texts into the pending folder if it takes them now, failed commits again (`skip`: just recorded)
        function retry(skip) {
            for (const key of Object.keys(d.saves)) {
                const e = d.saves[key];
                if (key !== skip && e.held) d.put(e);
                else if (key !== skip && e.failed) e.again = true;
                d.step(key);
            }
        }

        // starts the next helper run for a note unless one is running: the commit on open, a save, then a read
        function step(key) {
            if (d.busy[key]) return;
            const open = key === d.key && d.path !== "";
            const e = d.saves[key];
            if (open && d.wantOpen) {
                d.wantOpen = false;
                const gen = d.gen;
                d.commit(key, o => {
                    if (gen !== d.gen) return;
                    d.opened = o && !o.ok && typeof o.text === "string" ? o.text : null;
                    d.wantRead = true;
                });
            } else if (e && e.again) {
                e.again = false;
                if (e.held) d.direct(e);
                else d.commit(key, null);
            } else if (open && d.wantRead) {
                d.wantRead = false;
                const gen = d.gen;
                d.busy[key] = true;
                d.run(["read", d.folder], { title: d.title }, o => {
                    delete d.busy[key];
                    if (gen === d.gen) d.fromDisk(o);
                    d.step(key);
                });
            }
        }

        // `notes.py commit` for one note, then then(o). A save is settled once a run that started after it succeeds.
        function commit(key, then) {
            const e = d.saves[key], serial = e ? e.serial : 0;
            const folder = e ? e.folder : d.folder, title = e ? e.title : d.title;
            d.busy[key] = true;
            d.run(d.commitArgs(key), null, o => {
                delete d.busy[key];
                const c = d.saves[key];
                if (!o || !o.ok) {
                    if (c) c.failed = true;
                    else d.saves[key] = { key: key, folder: folder, title: title, text: null, base: null,
                        serial: 0, held: false, failed: true, again: false };
                } else if (c && !c.held && c.serial === serial) {
                    delete d.saves[key];
                    d.landed(key, c.text);
                } else if (c) {
                    c.failed = false;
                }
                d.count();
                if (then) then(o);
                d.step(key);
            });
        }

        // A held text: the note's pending files go in first (they are older), then the text through commit-stdin.
        function direct(e) {
            const key = e.key;
            d.busy[key] = true;
            d.run(d.commitArgs(key), null, o => {
                const c = d.saves[key];
                if (!o || !o.ok || !c || !c.held) {
                    delete d.busy[key];
                    if (c && (!o || !o.ok)) c.failed = true;
                    d.count();
                    d.step(key);
                    return;
                }
                const serial = c.serial, text = c.text;
                d.run(["commit-stdin", c.folder], { folder: c.folder, title: c.title, text: text, base: c.base }, r => {
                    delete d.busy[key];
                    const now = d.saves[key];
                    if (r && r.ok && now && now.held && now.serial === serial) {
                        delete d.saves[key];
                        d.landed(key, text);
                    } else if (r && r.ok && now) {
                        // a newer text came meanwhile: it builds on this one, which is in the note now
                        now.failed = false;
                        if (now.held) {
                            now.base = Qt.md5(text);
                            if (key === d.key) d.base = now.base;
                        }
                    } else if (now) {
                        now.failed = true;
                    }
                    d.count();
                    d.step(key);
                });
            });
        }

        // text is in the note now: the open note is no longer dirty if it still holds it
        function landed(key, text) {
            if (key !== d.key || d.path === "" || !d.loaded) return;
            if (text !== null) {
                d.base = Qt.md5(text);
                if (d.text === text) d.dirty = false;
                else if (d.dirty && !saveTimer.running) saveTimer.restart();
            }
            buf.saved();
        }

        // a read came back: the first one opens the note, later ones follow changes made outside
        function fromDisk(o) {
            const first = !d.loaded;
            d.loaded = true;
            const ok = !!(o && o.ok);
            if (ok || (o && o.error === "missing")) {
                // missing: a new note, or deleted outside; the next save writes it (again)
                if (d.error === "Couldn't open") d.error = "";
                d.ready = true;
            } else {
                // a link or anything else that isn't a regular file, text that isn't UTF-8, too big, or unreadable
                d.ready = false;
                d.error = "Couldn't open";
            }
            if (first) {
                // a text of ours that isn't in the note comes first: held, or pending after a failed commit
                const e = d.saves[d.key];
                const mine = e && e.held ? e.text : d.opened !== null ? d.opened : e ? e.text : null;
                if (mine !== null) {
                    if (e && !e.held) e.text = mine;
                    d.text = mine;
                    d.base = e && e.held ? e.base : Qt.md5(mine);
                    d.dirty = true;
                } else if (ok) {
                    d.text = o.text;
                    d.base = o.hash;
                }
                buf.reloaded();
            } else if (ok && o.hash !== d.base && !d.dirty) {
                d.text = o.text;
                d.base = o.hash;
                buf.reloaded();
            }
        }

        function changed() {
            if (d.path === "") return;
            d.wantRead = true;
            d.step(d.key);
        }
    }

    Component { id: jobComp; Job {} }
    Timer { id: saveTimer; interval: 700; onTriggered: d.save() }
    Timer { id: retryTimer; interval: 5000; repeat: true; running: d.unsaved > 0; onTriggered: d.retry("") }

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
