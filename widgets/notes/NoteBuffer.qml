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
// memory and sent to `notes.py commit-stdin`, which writes it in the same locked run as the pending files, by its seq;
// while that run is on its way, newer texts of the note are held too and follow it. On destruction a held text goes to
// a pending file in runtimeDir (tmpfs) if the pending folder still won't take it. Held texts and failed commits, also
// of notes no longer open, are tried again on every save and every 5 s (failures that won't go away by themselves,
// such as a link in the note's place, after 5, 10, 20 s ... up to 2 min); `unsaved` counts those notes, and while
// there are any, `error` is "Couldn't save". Reopening such a note shows that text rather than the one on disk.
// A text over 2 MB is held and not saved (notes.py would not read the note back) until it is trimmed; destruction
// still writes it. A note without write permission opens read-only (ready false, "Couldn't open").
// A FileView watches the note only to trigger a read: the same hash as ours is our own save; another version is
// adopted (reloaded()) while nothing is unsaved, and otherwise left to the next commit's conflict copy. It follows a
// link renamed over the note and then watches the link's target, so every read points it at the note again, and while
// the note is a link or missing it is read again after 5, 10, 20 s ... up to 2 min (recheck(): at once).
// frozen (the owner trashes the note): edits are refused and the buffer saves nothing of its own accord; flush() still
// saves what was typed before, and runs already started finish.
// paused (the owner renames the note): edits are taken, so keys typed right after a rename aren't lost, but the buffer
// saves nothing of its own accord, and a new title or folder waits until the pause ends. flush() still writes the text
// to a pending file, marked with pauseId, but nothing of the note is committed under its old title, even then: the file
// may have moved already. notes.py sends those saves on to the new title (see "A rename" there). Once the file has
// moved, moved() takes the buffer along in place: the text, what it builds on and `ready` stay, its saves go to the new
// title, and the watcher follows the new file. Text typed meanwhile is saved into the new file when the pause ends.
// existed: the open note was on disk while open (a read found it or a save wrote it); lost: it was, and a read found it
// missing since (deleted or renamed elsewhere), until a save writes it again. A note never written is neither.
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
    // set by the owner while it trashes this note
    property bool frozen: false
    // set by the owner while it renames this note, with the id that marks the saves recorded meanwhile
    property bool paused: false
    property string pauseId: ""
    readonly property string text: d.text
    readonly property bool dirty: d.dirty
    // the first read is done, the note can be edited and isn't frozen; the editor is read-only while false
    readonly property bool ready: d.ready && !frozen
    readonly property string error: d.unsaved > 0 ? "Couldn't save" : d.error
    // notes whose newest text is held in memory or whose last commit failed
    readonly property int unsaved: d.unsaved
    readonly property bool existed: d.existed
    readonly property bool lost: d.lost
    signal saved()
    // the text was replaced from disk (another note opened, or the file changed outside): the editor resets to it
    signal reloaded()

    // new text from the editor
    function edit(t: string) {
        if (!buf.ready || t === d.text) return;
        d.text = t;
        d.dirty = true;
        if (!buf.paused) saveTimer.restart();
    }
    // saves now, and tries again at once whatever couldn't be saved (while paused, the note into a pending file only)
    function flush() {
        d.save(true);
    }
    // points the watcher at the note again and reads it now (when a view opens)
    function recheck() {
        d.readDelay = 0;
        d.changed();
    }
    // The owner renamed note `from` in `folder` to `to`, while it paused the buffer. If the buffer is on that note it
    // moves along in place; if its title is `from` (not changed meanwhile) the title follows. `created`: `from` was
    // never written and `to` is a new, empty file, which the next save builds on.
    function moved(folder: string, from: string, to: string, created: bool) {
        const f = folder.replace(/\/+$/, "");
        const follow = buf.title === from && buf.folder.replace(/\/+$/, "") === f;
        const t = d.target(f, to);
        const on = t && d.path !== "" && d.loaded && d.folder === f && d.title === from;
        if (on && t.path !== d.path) {
            // what the buffer holds for the note goes to the new title, and is committed there once the pause ends
            const e = d.saves.get(d.key);
            if (e) {
                d.saves.delete(d.key);
                e.key = t.key;
                e.title = t.title;
                if (created && e.base === null) e.base = Qt.md5("");
                e.again = !e.big;
                d.saves.set(t.key, e);
            }
            // reads of the old name are dropped; one of the new name follows
            d.gen++;
            d.title = t.title;
            d.path = t.path;
            d.key = t.key;
            d.lost = false;
            if (created && d.base === null) d.base = Qt.md5("");
            d.readDelay = 0;
            readTimer.stop();
            watcher.path = t.path;
            d.changed();
        } else if (on && created) {
            // the empty note was made under the same title (a new title that cleans to it): the next save builds on it
            if (d.base === null) d.base = Qt.md5("");
            const e = d.saves.get(d.key);
            if (e && e.base === null) e.base = Qt.md5("");
        }
        // open() finds the buffer on the note already, unless it wasn't read yet
        if (follow) buf.title = to;
    }

    onFrozenChanged: {
        if (frozen) saveTimer.stop();
        else if (d.path !== "" && d.dirty && !paused) saveTimer.restart();
    }
    onPausedChanged: {
        if (paused) {
            saveTimer.stop();
            return;
        }
        // a title or folder asked for meanwhile
        d.open();
        if (d.path === "") return;
        if (d.dirty && !frozen) saveTimer.restart();
        // what was held back meanwhile
        d.step(d.key);
    }
    onFolderChanged: if (!paused) d.open()
    onTitleChanged: if (!paused) d.open()
    Component.onCompleted: {
        d.live = true;
        d.open();
    }
    // The jobs die with the buffer (a Process kills its child): the commits start again detached. A held text goes
    // to a pending file, in runtimeDir if the pending folder won't take it.
    Component.onDestruction: {
        if (d.path !== "" && d.dirty) d.take();
        for (const e of d.saves.values()) {
            if (e.held && !d.stash(e, buf.pendingDir) && !(buf.runtimeDir !== "" && d.stash(e, buf.runtimeDir)))
                console.warn("NoteBuffer: nowhere to save", e.folder + "/" + e.title + ".md");
        }
        if (typeof buf.launch !== "function") return;
        for (const key of d.saves.keys())
            buf.launch(["python3", "-I", d.helper].concat(d.commitArgs("commit", key)));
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
        property bool existed
        property bool lost
        // hash of the version the open note's next save builds on: a pending save's `base` (null: none)
        property var base: null
        property bool wantOpen              // the commit before its first read
        property bool wantRead
        property int readDelay              // the wait before reading again a note that is a link or missing
        property var opened: null           // the newest pending text, when the commit on open failed
        // A Map and a Set, not objects: Qt 6.10's JS engine crashes (insertMember) on an object that has had keys added
        // and deleted about 130 times, taking turns among 14 or more keys (13 never crashed), as a buffer used for
        // that many notes did within a session.
        // key -> entry for each note this buffer saved whose newest text isn't known to be in the note:
        //   text, base, seq: that text (null: only pending files from before), what it builds on, and when it came
        //   serial: bumped whenever the text changes or goes into a pending file; a commit run that started before
        //     doesn't settle it
        //   held: the text is only in memory; sending: a commit-stdin run for it is on its way; big: over 2 MB
        //   failed: the last helper run for it failed; delay, next: when to try again (backing off); again: wants a run
        property var saves: new Map()
        property int unsaved                // saves held or failed
        property var busy: new Set()        // the keys of the notes a helper run goes on for
        property int serial
        property real ms
        property int n: Math.floor(Math.random() * 900000)
        property bool stashOk
        readonly property int readMax: 2097152          // notes.py READ_MAX: read refuses longer notes
        readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")

        function run(args, input, done) {
            return jobComp.createObject(buf, {
                command: ["python3", "-I", d.helper].concat(args), input: input, done: done });
        }

        function commitArgs(cmd, key) {
            return [cmd, buf.pendingDir].concat(buf.runtimeDir !== "" ? [buf.runtimeDir] : [], [key]);
        }

        // {folder, title, path, key} of note t in folder f; null for none; false for a title that isn't a plain name
        function target(f, t) {
            if (t === "") return null;
            if (!f.startsWith("/") || f.includes("\0") || t.includes("/") || t.includes("\0") || t.startsWith("."))
                return false;
            return { folder: f, title: t, path: f + "/" + t + ".md", key: Qt.md5(f + "/" + t) };
        }

        function entry(key, folder, title) {
            return { key: key, folder: folder, title: title, text: null, base: null, seq: "", serial: 0, held: false,
                sending: false, big: false, failed: false, delay: 0, next: 0, again: false };
        }

        // a new seq: <13-digit ms>-<6-digit counter>, rising
        function nextSeq() {
            d.ms = Math.max(Date.now(), d.ms);
            d.n = (d.n + 1) % 1000000;
            if (d.n === 0) d.ms++;
            return String(d.ms).padStart(13, "0") + "-" + String(d.n).padStart(6, "0");
        }

        // whether t is longer than readMax bytes as UTF-8
        function tooBig(t) {
            if (t.length > d.readMax) return true;
            if (t.length * 3 <= d.readMax) return false;
            let n = 0;
            for (let i = 0; i < t.length; i++) {
                const c = t.charCodeAt(i);
                if (c >= 0xD800 && c < 0xDC00) {
                    n += 4;
                    i++;
                } else {
                    n += c < 0x80 ? 1 : c < 0x800 ? 2 : 3;
                }
            }
            return n > d.readMax;
        }

        function open() {
            if (!d.live) return;
            const t = d.target(buf.folder.replace(/\/+$/, ""), buf.title);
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
            d.existed = false;
            d.lost = false;
            d.base = null;
            d.opened = null;
            d.readDelay = 0;
            readTimer.stop();
            d.error = t === false ? "Couldn't open" : "";
            watcher.path = path;
            if (old !== "") d.step(old);
            if (path === "") {
                buf.reloaded();
                return;
            }
            // whatever is pending for it goes in first, then a held text, then the read
            const e = d.saves.get(d.key);
            if (e && (e.held || e.failed)) e.again = true;
            d.wantOpen = true;
            d.step(d.key);
        }

        // The open note's text into its entry, held in memory until put() writes it. Returns the entry.
        function take() {
            let e = d.saves.get(d.key);
            if (!e) {
                e = d.entry(d.key, d.folder, d.title);
                d.saves.set(d.key, e);
            }
            if (e.text !== d.text) {
                // a held text never reached the note, so the next one builds on what it built on
                e.text = d.text;
                e.base = d.base;
                e.seq = d.nextSeq();
                e.serial = ++d.serial;
                e.held = true;
                e.delay = 0;
                e.next = 0;
            }
            return e;
        }

        // The open note's text becomes its newest save: into a pending file, or held. Returns the note's key.
        function record() {
            const e = d.take();
            if (e.held) d.put(e);
            else if (e.failed) e.again = true;
            return e.key;
        }

        // A held text into a pending file if the pending folder takes it, else into runtimeDir (tmpfs): the text must
        // be on disk before a restart's SIGTERM, which skips onDestruction. Either way a helper run follows. Not while
        // a commit-stdin run for the note is on its way: the text follows that run the same way, so a commit by
        // someone else can't write it before the older one.
        function put(e) {
            e.big = d.tooBig(e.text);
            e.again = !e.big;
            if (!e.big && !e.sending && (d.stash(e, buf.pendingDir)
                                         || (buf.runtimeDir !== "" && d.stash(e, buf.runtimeDir)))) {
                e.held = false;
                e.serial = ++d.serial;
                if (e.key === d.key) d.base = Qt.md5(e.text);
            }
            d.count();
        }

        function count() {
            let n = 0;
            for (const e of d.saves.values())
                if (e.held || e.failed) n++;
            d.unsaved = n;
        }

        // Writes e as a new pending file in dir, synchronously; false if that failed. While paused the note's saves
        // carry the pause, so notes.py sends them on if the file moved meanwhile.
        function stash(e, dir) {
            const name = dir + "/" + e.key + "." + d.nextSeq() + ".json";
            const save = { folder: e.folder, title: e.title, text: e.text, base: e.base };
            if (buf.paused && buf.pauseId !== "" && e.key === d.key) save.pause = buf.pauseId;
            const json = JSON.stringify(save);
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

        function save(now) {
            saveTimer.stop();
            d.retry(d.path !== "" && d.dirty ? d.record() : "", now);
        }

        // held texts into the pending folder if it takes them now, failed commits again, once their wait is over
        // (`now`: at once; the open note while frozen or paused only then); `skip`: just recorded
        function retry(skip, now) {
            const t = Date.now();
            for (const key of Array.from(d.saves.keys())) {
                const e = d.saves.get(key);
                if (!e) continue;
                const waits = (buf.frozen || buf.paused) && key === d.key;
                if (key !== skip && (e.held || e.failed) && (now || (t >= e.next && !waits))) {
                    if (e.held) d.put(e);
                    else e.again = true;
                }
                d.step(key);
            }
        }

        // a helper run for c failed: try again in 5 s, or later and later for a failure that won't go away by itself
        function failed(c, o) {
            c.failed = true;
            const err = o ? o.error : "";
            c.delay = err === "not-a-note" || err === "missing" || err === "read-only"
                ? (c.delay ? Math.min(c.delay * 2, 120000) : 5000) : 0;
            c.next = Date.now() + c.delay;
            // a read tells whether the note is still editable (no write permission: read-only)
            if (c.key === d.key && d.path !== "" && d.loaded) d.wantRead = true;
        }

        function succeeded(c) {
            c.failed = false;
            c.delay = 0;
            c.next = 0;
        }

        // starts the next helper run for a note unless one is running: the commit on open, a save, then a read. While
        // paused, nothing of the open note is committed: under its old title it could bring back a file that moved.
        function step(key) {
            if (d.busy.has(key)) return;
            const open = key === d.key && d.path !== "";
            const held = open && buf.paused;
            const e = d.saves.get(key);
            if (open && d.wantOpen && !held) {
                d.wantOpen = false;
                const gen = d.gen;
                d.commit(key, o => {
                    if (gen !== d.gen) return;
                    d.opened = o && !o.ok && typeof o.text === "string" ? o.text : null;
                    d.wantRead = true;
                });
            } else if (e && e.again && !held) {
                e.again = false;
                if (e.held) d.send(e);
                else d.commit(key, null);
            } else if (open && d.wantRead) {
                d.wantRead = false;
                const gen = d.gen;
                d.busy.add(key);
                // the watcher may be on the target of a link that was in the note's place
                watcher.path = "";
                watcher.path = d.path;
                d.run(["read", d.folder], { title: d.title }, o => {
                    d.busy.delete(key);
                    if (gen === d.gen) d.fromDisk(o);
                    d.step(key);
                });
            }
        }

        // `notes.py commit` for one note, then then(o). A save is settled once a run that started after it succeeds.
        function commit(key, then) {
            const e = d.saves.get(key), serial = e ? e.serial : 0;
            const folder = e ? e.folder : d.folder, title = e ? e.title : d.title;
            d.busy.add(key);
            d.run(d.commitArgs("commit", key), null, o => {
                d.busy.delete(key);
                let c = d.saves.get(key);
                if (!o || !o.ok) {
                    if (!c) {
                        c = d.entry(key, folder, title);
                        d.saves.set(key, c);
                    }
                    d.failed(c, o);
                } else if (c && !c.held && c.serial === serial) {
                    d.saves.delete(key);
                    d.landed(key, c.text);
                } else if (c) {
                    d.succeeded(c);
                }
                d.count();
                if (then) then(o);
                d.step(key);
            });
        }

        // A held text to `notes.py commit-stdin`: written after the note's older pending files, in the same locked run.
        function send(e) {
            const key = e.key, serial = e.serial, text = e.text;
            e.sending = true;
            d.busy.add(key);
            const save = { folder: e.folder, title: e.title, text: text, base: e.base, seq: e.seq };
            d.run(d.commitArgs("commit-stdin", key), save, o => {
                d.busy.delete(key);
                const c = d.saves.get(key);
                if (c) c.sending = false;
                if (o && o.ok && c && c.held && c.serial === serial) {
                    d.saves.delete(key);
                    d.landed(key, text);
                } else if (o && o.ok && c) {
                    // a newer text came meanwhile, held: it builds on this one, which is in the note now
                    d.succeeded(c);
                    if (c.held) {
                        c.base = Qt.md5(text);
                        if (key === d.key) d.base = c.base;
                    }
                } else if (c) {
                    d.failed(c, o);
                }
                d.count();
                d.step(key);
            });
        }

        // text is in the note now: the open note is no longer dirty if it still holds it. Before the first read, the
        // text a failed commit on open handed back (d.opened) is in the note too, or older than what is.
        function landed(key, text) {
            if (key === d.key) d.opened = null;
            if (key !== d.key || d.path === "" || !d.loaded) return;
            d.existed = true;
            d.lost = false;
            if (text !== null) {
                d.base = Qt.md5(text);
                if (d.text === text) d.dirty = false;
                else if (d.dirty && !saveTimer.running && !buf.frozen && !buf.paused) saveTimer.restart();
            }
            buf.saved();
        }

        // a read came back: the first one opens the note, later ones follow changes made outside
        function fromDisk(o) {
            const first = !d.loaded;
            d.loaded = true;
            const ok = !!(o && o.ok);
            if (o && (o.error === "not-a-note" || o.error === "missing")) {
                // the watcher may miss the note coming back (a link's target is watched; see the read)
                d.readDelay = d.readDelay ? Math.min(d.readDelay * 2, 120000) : 5000;
                readTimer.interval = d.readDelay;
                readTimer.restart();
            } else {
                d.readDelay = 0;
                readTimer.stop();
            }
            if (ok) {
                d.existed = true;
                d.lost = false;
            } else if (o && o.error === "missing") {
                d.lost = d.existed;
            }
            if ((ok && !o.readonly) || (o && o.error === "missing")) {
                // missing: a new note, or deleted outside; the next save writes it (again)
                if (d.error === "Couldn't open") d.error = "";
                d.ready = true;
            } else {
                // no write permission, a link or anything else that isn't a regular file, text that isn't UTF-8, too
                // big, or unreadable
                d.ready = false;
                d.error = "Couldn't open";
            }
            if (first) {
                // a text of ours that isn't in the note comes first: held, or pending after a failed commit
                const e = d.saves.get(d.key);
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
    Timer { id: saveTimer; interval: 700; onTriggered: d.save(false) }
    Timer { id: retryTimer; interval: 5000; repeat: true; running: d.unsaved > 0; onTriggered: d.retry("", false) }
    Timer { id: readTimer; onTriggered: d.changed() }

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
