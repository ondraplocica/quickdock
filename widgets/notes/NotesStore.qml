import QtQuick
import Quickshell
import "../../core"
import "notes.js" as N

// The notes folder for the views (dropdown, window): the list, search, pins, the to-do count for the tile's dot, and
// every change to the folder itself (new, rename, trash, the first-run import), all through notes.py.
// - The list is read on start, after each change made here, after a buffer's save, and every 60 s while a view is open
//   (viewOpen), and when one opens. A list that started before a change made here is dropped and read again.
// - Search: setting `query` runs `notes.py search` 300 ms later; until its answer, `found` holds the last answer, or
//   at first the notes whose title holds the query. Only the newest answer counts. Changes made here show in `found`
//   at once too, and the search runs again after the list that follows them.
// - Pending saves: the store owns the pending folders (pendingDir, and runtimeDir where a buffer's last-resort save on
//   destruction goes) and the owner passes them to each NoteBuffer. On start it commits whatever a crash left in them
//   (`notes.py commit` over all notes). While that reports failures or a buffer has a text it couldn't save, `error`
//   is "Couldn't save" and the commit runs again every 60 s, and after each buffer save.
// - Rename and trash of a note a buffer holds: the buffer is flushed, and the note's pending saves committed, before
//   the file moves. For a trash the buffer is frozen meanwhile (no edits, no saves of its own accord), then moves off
//   the note (title ""). For a rename it is paused with a pause id (edits taken; a flush writes them to a pending file
//   marked with the id, and nothing of the note is committed), then moved() along with the file, so keys typed right
//   after the rename land in the renamed note. notes.py rename gets the pending folders and the id, and records where
//   the note went before it moves the file; `notes.py settle`, run once the buffers moved along and before the pause
//   ends, sends the marked saves on to the new title (any commit of the old title would too, also on the next start
//   after a SIGTERM). Until settle succeeds the buffers stay paused, since a commit of the new title would write before
//   the saves sent on, and settle runs again: 1 s after it failed, then 2, 4 ... 30 s apart; later changes wait.
//   Nothing moves while a buffer has a text it couldn't save (`unsaved`): a later retry would write it under the old
//   title and bring the old file back. The buffers' `unsaved` counts every note they hold texts for, so that check
//   covers all notes, not only this one. Titles change through Qt.callLater, never inside a buffer's saved() or
//   reloaded().
// - A rename of a note that isn't on disk: a note the buffer never wrote (Scratch before anything was typed) becomes a
//   new note under the new title (notes.py rename with `create`); a note that was there (deleted or renamed elsewhere
//   meanwhile) is gone, like a trash. The new title is never one another buffer holds, written or not (`taken`).
// - Changes run one at a time, in order. `error`: "Couldn't save" while a change was refused or failed, until a later
//   change succeeds, the buffers' `unsaved` comes back to 0, a view opens or the folder changes, and while settle
//   fails; "Couldn't open" after a failed import, until an import succeeds or the folder changes.
// - Pins: widgetConfig.<instanceId>.pinned, a list of titles, saved with Dock.saveWidget. Rename and trash keep it in
//   step.
// - Anytype (notes.py at-*, which reads the key from its credential file): with a query, the search of Anytype's pages
//   runs beside the local one, one request at a time; a query typed meanwhile runs once the answer is in. `anytype`
//   holds its pages and `anytypeError` the text of its error row, both only while the answer in is for the query in the
//   field: none at all without a key (no Anytype section). `anytypeOn`: the last Anytype call got through.
//   checkAnytype() (on start, and by the views when one opens or comes forward) asks for Anytype's spaces; only the
//   newest check counts. `canSend`: Anytype takes the key and anytypeSpace is one of its spaces, so a note can be sent
//   there; a send that fails checks again. One send per note at a time (`sending`). Nothing here changes a page that is
//   there already.
Item {
    id: store
    // absolute, no trailing "/"; "" while the owner's config isn't in (nothing is read until then)
    property string folder
    property string instanceId
    property var pinned: []
    // the NoteBuffers of the views; the owner sets pendingDir and runtimeDir on each to the store's
    property var buffers: []
    // a view is open: the list is read every 60 s
    property bool viewOpen: false
    property string query: ""
    // pinned first, each group newest first
    readonly property var notes: N.sortNotes(d.raw, pinned)
    // the Anytype space new pages go to (widgetConfig.<instanceId>.anytypeSpace), "" for none
    property string anytypeSpace: ""
    // the Anytype pages that match query: [{ id, space, name, type, snippet }], newest change first ([] for none)
    readonly property var anytype: query.trim() !== "" && d.atFor === query.trim() ? d.atFound : []
    // the Anytype section's error row ("" for none)
    readonly property string anytypeError: query.trim() !== "" && d.atFor === query.trim() ? d.atError : ""
    readonly property bool anytypeOn: d.atState === "ok"
    // a note can go to anytypeSpace: Anytype takes the key, and had that space when last asked
    readonly property bool canSend: anytypeOn && anytypeSpace !== "" && d.atSpaces.indexOf(anytypeSpace) >= 0
    // the titles of the notes being sent to Anytype now
    readonly property var sending: d.sending
    // the local matches for query, in the same order ([] for an empty query)
    readonly property var found: {
        const q = query.trim();
        if (q === "") return [];
        if (d.foundFor !== "") return N.sortNotes(d.found, pinned);
        const l = q.toLowerCase();
        return N.sortNotes(d.raw.filter(n => n.title.toLowerCase().indexOf(l) >= 0), pinned);
    }
    readonly property int openTodos: d.raw.reduce((n, x) => n + (x.open || 0), 0)
    // notes the buffers hold texts for that aren't in the notes yet
    readonly property int unsaved: {
        let n = 0;
        for (const b of buffers)
            if (b) n += b.unsaved || 0;
        return n;
    }
    readonly property string error: d.failed > 0 || unsaved > 0 || d.refused || d.unsettled ? "Couldn't save"
        : d.importError !== "" ? d.importError : d.listError
    readonly property string pendingDir: {
        const s = Quickshell.env("XDG_STATE_HOME");
        const state = s && String(s).startsWith("/") ? s : Quickshell.env("HOME") + "/.local/state";
        return state + "/quickdock/notes-pending";
    }
    readonly property string runtimeDir: {
        const r = Quickshell.env("XDG_RUNTIME_DIR");
        return r && String(r).startsWith("/") ? r + "/quickdock/notes-pending" : "";
    }
    // a note was renamed; sent before the buffers holding it move
    signal renamed(string from, string to)
    // a note in the list before is not in it now (trashed, renamed or deleted elsewhere: another bar's store, a file
    // manager, Syncthing)
    signal gone(string title)

    // the most recently changed note's title not in `except` (a list of titles), "" for none
    function newestBut(except) {
        let best = null;
        for (const n of d.raw)
            if (except.indexOf(n.title) < 0 && (!best || n.mtime > best.mtime)) best = n;
        return best ? best.title : "";
    }
    // Reads the list again; cb() once a read that started after this call is in.
    function refresh(cb) {
        if (cb) d.listCbs.push(cb);
        if (store.folder === "") return;
        if (d.listing) d.listAgain = true;
        else d.list();
    }
    // A new empty note; cb(title) with its safe, unique title, or cb("") if it failed.
    function create(title, cb) {
        d.queue(done => {
            const folder = store.folder;
            d.run(["new", folder], { title: String(title) }, o => {
                if (!o || !o.ok) {
                    d.refused = true;
                } else if (folder === store.folder) {
                    d.refused = false;
                    d.add(o.title);
                }
                store.refresh();
                try { if (cb) cb(o && o.ok ? o.title : ""); } finally { done(); }
            });
        });
    }
    // cb(title) with the new title, or cb("") if it failed or was refused
    function rename(from, to, cb) {
        d.queue(done => d.move(String(from), String(to), cb, done));
    }
    // cb(true), or cb(false) if it failed or was refused
    function trash(title, cb) {
        d.queue(done => d.move(String(title), null, cb, done));
    }
    function setPinned(title, on) {
        const p = Array.prototype.slice.call(store.pinned || []).filter(t => t !== title);
        if (on) p.push(title);
        d.savePins(p);
    }
    // The old single notes file becomes Scratch while the folder has no notes (notes.py import); then the list is read
    // and cb() runs.
    function importOld(oldFile, cb) {
        d.queue(done => {
            const folder = store.folder;
            if (folder === "") {
                done();
                if (cb) cb();
                return;
            }
            d.run(["import", folder, String(oldFile)], null, o => {
                if (folder === store.folder) d.importError = o && o.ok ? "" : "Couldn't open";
                store.refresh(cb);
                done();
            });
        });
    }
    // Commits the pending saves of every note, in both pending folders.
    function commitAll() {
        if (d.committing) {
            d.commitAgain = true;
            return;
        }
        d.committing = true;
        d.run(d.commitArgs(""), null, o => {
            d.committing = false;
            d.failed = o && o.ok ? o.failed : 1;
            if (d.commitAgain) {
                d.commitAgain = false;
                store.commitAll();
            }
            store.refresh();
        });
    }
    // Whether Anytype takes the key now (anytypeOn), and its spaces (canSend). Only the newest check counts.
    function checkAnytype() {
        const n = ++d.atChecks;
        d.run(["at-spaces"], null, o => {
            if (n !== d.atChecks) return;
            if (o && o.ok && Array.isArray(o.spaces)) {
                d.atSpaces = o.spaces.map(x => String(x.id));
                d.atState = "ok";
            } else {
                d.atSeen(o);
            }
        });
    }
    // An Anytype page: cb({ name, markdown }), or cb({ error }) with the error's text.
    function openAnytype(space, id, cb) {
        d.run(["at-get"], { space: String(space), id: String(id) }, o => {
            d.atSeen(o);
            if (cb) cb(o && o.ok ? { name: String(o.name), markdown: String(o.markdown) } : { error: d.atText(o, true) });
        });
    }
    // A new Anytype page in anytypeSpace with the note's title and text (a buffer's, else the file's); the note stays.
    // cb("") once it is made, else cb(the error's text). While the note is being sent already: false, and no cb.
    function sendToAnytype(title, cb) {
        const folder = store.folder, space = store.anytypeSpace, t = String(title);
        if (d.sending.indexOf(t) >= 0) return false;
        if (folder === "" || t === "" || space === "") {
            if (cb) cb("Anytype error");
            return true;
        }
        // an array, never an object's keys: see NoteBuffer's saves
        d.sending = d.sending.concat([t]);
        // cb first: what the answer says about the key can hide the view's Send button, which shows the result
        const done = (e, o) => {
            d.sending = d.sending.filter(x => x !== t);
            if (cb) cb(e);
            if (o === undefined) return;
            d.atSeen(o);
            // the space may be gone, or Anytype stopped
            if (!o || !o.ok) store.checkAnytype();
        };
        const create = text => d.run(["at-create"], { space: space, name: t, body: text },
            o => done(d.atText(o, true), o));
        const b = store.buffers.find(x => x && x.title === t && d.norm(x.folder) === folder && x.ready);
        if (b) {
            create(b.text);
            return true;
        }
        d.run(["read", folder], { title: t }, o => {
            if (o && o.ok) create(String(o.text));
            else done("Couldn't open");
        });
        return true;
    }
    // every buffer saves now (Dock's closeAll, which a restart runs first)
    function flushAll() {
        for (const b of store.buffers)
            if (b) b.flush();
    }

    onFolderChanged: {
        d.refused = false;
        d.importError = "";
        d.raw = [];
        d.rawFolder = "";
        d.found = [];
        d.foundFor = "";
        d.searchSeq++;
        store.refresh();
    }
    onQueryChanged: {
        if (query.trim() !== "") {
            searchTimer.restart();
            return;
        }
        searchTimer.stop();
        d.searchSeq++;
        d.found = [];
        d.foundFor = "";
        d.atFound = [];
        d.atError = "";
        d.atFor = "";
    }
    onViewOpenChanged: {
        if (!viewOpen) return;
        d.refused = false;
        store.refresh();
    }
    // a refused change waited for this
    onUnsavedChanged: if (unsaved === 0) d.refused = false
    Component.onCompleted: {
        store.commitAll();
        store.checkAnytype();
    }

    QtObject {
        id: d
        property var raw: []                // the helper's list (newest first), changed here at once by our own changes
        property string rawFolder           // the folder raw is from
        property int changes                // bumped by each change of ours: a list that started before is dropped
        property bool listing
        property bool listAgain
        property var listCbs: []
        property var found: []
        property string foundFor            // the query `found` answers; "" = none yet
        property int searchSeq
        property int failed                 // notes the last commit of all left with an error
        property bool committing
        property bool commitAgain
        property bool refused               // a change was refused or failed: "Couldn't save"
        property bool unsettled             // settle failed, and runs again: "Couldn't save"
        property string importError         // "Couldn't open"
        property string listError
        property var atFound: []            // the Anytype pages of the newest answer
        property string atError             // its error row
        property string atFor               // the query it answers
        // what the last Anytype answer said about the key: "ok", "no-key", "not-running", "bad-key"; "" for none yet
        property string atState
        property var atSpaces: []           // the ids of Anytype's spaces, as the last check that got them said
        property int atChecks
        property var sending: []
        property bool atBusy                // an Anytype search runs
        property bool atAgain               // the query changed meanwhile
        property bool busy
        property var ops: []
        readonly property string helper: String(Qt.resolvedUrl("notes.py")).replace("file://", "")

        function run(args, input, done) {
            return jobComp.createObject(store, {
                command: ["python3", "-I", d.helper].concat(args), input: input, done: done });
        }

        function dirs() {
            return [store.pendingDir].concat(store.runtimeDir !== "" ? [store.runtimeDir] : []);
        }

        // `notes.py commit` over both pending folders, for one note (key) or all ("")
        function commitArgs(key) {
            return ["commit"].concat(d.dirs(), key !== "" ? [key] : []);
        }

        function norm(f) {
            return String(f).replace(/\/+$/, "");
        }

        // changes run one at a time: fn(done)
        function queue(fn) {
            d.ops.push(fn);
            d.next();
        }

        function next() {
            if (d.busy || d.ops.length === 0) return;
            d.busy = true;
            const fn = d.ops.shift();
            fn(() => {
                d.busy = false;
                Qt.callLater(d.next);
            });
        }

        function list() {
            if (store.folder === "") return;
            d.listing = true;
            d.listAgain = false;
            const cbs = d.listCbs, folder = store.folder, changes = d.changes;
            d.listCbs = [];
            d.run(["list", folder], null, o => {
                d.listing = false;
                if (folder !== store.folder || changes !== d.changes) {
                    // stale: read again, and its callbacks wait for that read
                    d.listCbs = cbs.concat(d.listCbs);
                    d.list();
                    return;
                }
                if (o && o.ok) {
                    d.take(folder, o.notes);
                    d.listError = "";
                } else {
                    d.listError = "Couldn't open";
                }
                if (d.listAgain) d.list();
                for (const cb of cbs) cb();
                if (store.query.trim() !== "") d.search();
            });
        }

        function take(folder, notes) {
            const was = d.rawFolder === folder ? d.raw : null;
            d.raw = notes;
            d.rawFolder = folder;
            if (!was) return;
            const now = {};
            for (const n of notes) now["t:" + n.title] = true;
            for (const n of was)
                if (!now["t:" + n.title]) store.gone(n.title);
        }

        function search() {
            const q = store.query.trim(), folder = store.folder;
            if (q === "" || folder === "") return;
            const seq = ++d.searchSeq;
            d.run(["search", folder], { query: q }, o => {
                if (seq !== d.searchSeq || !o || !o.ok) return;
                d.found = o.notes;
                d.foundFor = q;
            });
        }

        // the Anytype search for the query in the field
        function atSearch() {
            const q = store.query.trim();
            if (q === "") return;
            if (d.atBusy) {
                d.atAgain = true;
                return;
            }
            d.atBusy = true;
            d.atAgain = false;
            d.run(["at-search"], { query: q }, o => {
                d.atBusy = false;
                d.atSeen(o);
                d.atFound = o && o.ok && Array.isArray(o.results) ? o.results : [];
                d.atError = d.atText(o, false);
                d.atFor = q;
                if (d.atAgain) d.atSearch();
            });
        }

        // The text of an Anytype answer's error, "" for none. No key: "" for the search (no Anytype section), an
        // error for an open or a send.
        function atText(o, always) {
            if (o && o.ok) return "";
            const e = o ? o.error : "";
            if (e === "not-running") return "Anytype isn't running";
            if (e === "bad-key") return "Anytype key rejected";
            if (e === "rate-limit") return "Anytype is busy, try again";
            if (e === "too-big") return "Couldn't open";
            return e === "no-key" && !always ? "" : "Anytype error";
        }

        // what an answer says about the key; Anytype taking it again is asked for its spaces
        function atSeen(o) {
            if (o && o.ok) {
                if (d.atState !== "ok") store.checkAnytype();
                d.atState = "ok";
            } else if (o && ["no-key", "not-running", "bad-key"].indexOf(o.error) >= 0) {
                d.atState = o.error;
            }
        }

        // our own changes show in the list and the search's matches at once
        function add(title) {
            d.changes++;
            d.raw = [{ title: title, mtime: Math.floor(Date.now() / 1000), open: 0, snippet: "" }]
                .concat(d.raw.filter(n => n.title !== title));
        }

        function retitle(from, to) {
            d.changes++;
            const move = list => {
                const old = list.find(n => n.title === from);
                const rest = list.filter(n => n.title !== from && n.title !== to);
                return old ? [Object.assign({}, old, { title: to })].concat(rest) : rest;
            };
            d.raw = move(d.raw);
            d.found = move(d.found);
        }

        function drop(title) {
            d.changes++;
            d.raw = d.raw.filter(n => n.title !== title);
            d.found = d.found.filter(n => n.title !== title);
        }

        function savePins(p) {
            if (store.instanceId !== "") Dock.saveWidget(store.instanceId, { pinned: p });
        }

        // Renames `from` to `to`, or trashes it (to null). cb(new title) / cb(true) when done; cb("") / cb(false) when
        // it failed or was refused.
        function move(from, to, cb, done) {
            const folder = store.folder, trash = to === null, key = Qt.md5(folder + "/" + from);
            const holders = store.buffers.filter(b => b && b.title === from && d.norm(b.folder) === folder);
            // marks the saves the holders record while the rename runs
            const pause = trash ? "" : Qt.md5([folder, from, Date.now(), Math.random()].join("\n"));
            // a trash freezes the holders (no edits); a rename pauses them (edits kept for the new name)
            const hold = on => {
                for (const b of holders) {
                    if (trash) {
                        b.frozen = on;
                        continue;
                    }
                    if (on) b.pauseId = pause;
                    b.paused = on;
                    if (!on) b.pauseId = "";
                }
            };
            const finish = result => {
                try { if (cb) cb(result); } finally { done(); }
            };
            const refuse = () => {
                hold(false);
                d.refused = true;
                finish(trash ? false : "");
            };
            if (folder === "" || from === "" || store.unsaved > 0) {
                refuse();
                return;
            }
            hold(true);
            for (const b of holders) b.flush();
            // flush() puts a text the pending folder won't take in memory (unsaved)
            if (store.unsaved > 0) {
                refuse();
                return;
            }
            d.run(d.commitArgs(key), null, c => {
                if (!c || !c.ok || store.unsaved > 0 || folder !== store.folder) {
                    refuse();
                    return;
                }
                // the file moved (title: its new name; created: a new, empty file), or is gone (title "")
                const moved = (title, created) => {
                    d.refused = false;
                    if (title === "") d.drop(from);
                    else if (title !== from) d.retitle(from, title);
                    const pins = Array.prototype.slice.call(store.pinned || []);
                    if (trash && pins.indexOf(from) >= 0)
                        d.savePins(pins.filter(t => t !== from));
                    else if (title !== "" && title !== from && pins.indexOf(from) >= 0)
                        d.savePins(pins.filter(t => t !== from && t !== title).concat([title]));
                    if (title !== "" && title !== from) store.renamed(from, title);
                    Qt.callLater(() => {
                        for (const b of holders) {
                            if (title !== "") {
                                b.moved(folder, from, title, !!created);
                            } else if (b.title === from && d.norm(b.folder) === folder && (trash || !b.dirty)) {
                                // off the note. A frozen buffer took no keys (dirty only until its own commit of the
                                // flushed text reports); a paused one with keys typed during the rename keeps them,
                                // and its save writes the note again.
                                b.title = "";
                            }
                        }
                        const end = () => {
                            hold(false);
                            store.refresh();
                            finish(trash ? true : title);
                        };
                        if (title === "" || title === from) {
                            end();
                            return;
                        }
                        // the saves the holders recorded under the old title go on to the new one before they commit it
                        const settle = wait => {
                            d.run(["settle"].concat(d.dirs(), [key]), { pause: pause }, s => {
                                d.unsettled = !s || !s.ok;
                                if (!d.unsettled) {
                                    end();
                                    return;
                                }
                                settleTimer.retry = () => settle(Math.min(wait * 2, 30000));
                                settleTimer.interval = wait;
                                settleTimer.restart();
                            });
                        };
                        settle(1000);
                    });
                };
                if (trash) {
                    d.run(["trash", folder], { title: from }, o => {
                        // missing: never saved (a new note nobody typed in), or gone already
                        if (o && (o.ok || o.error === "missing")) moved("");
                        else refuse();
                    });
                    return;
                }
                // create: an open note that was never written; the new title is a new note
                const create = holders.length > 0 && !holders.some(b => b.existed);
                // the notes the other buffers hold, also ones never written (Scratch): the new title is none of them
                const taken = store.buffers.filter(b => b && b.title !== "" && b.title !== from
                    && d.norm(b.folder) === folder).map(b => b.title);
                const args = { from: from, to: to, pause: pause, create: create, taken: taken };
                d.run(["rename", folder].concat(d.dirs()), args, o => {
                    if (o && o.ok) {
                        moved(o.title, o.created);
                    } else if (o && o.error === "missing") {
                        // deleted or renamed elsewhere: gone
                        moved("");
                    } else {
                        refuse();
                    }
                });
            });
        }
    }

    Component { id: jobComp; Job {} }
    Timer {
        id: searchTimer
        interval: 300
        onTriggered: {
            d.search();
            d.atSearch();
        }
    }
    // the next try of a settle that failed (one at a time: changes run one at a time)
    Timer {
        id: settleTimer
        property var retry: null
        onTriggered: retry()
    }
    Timer {
        interval: 60000
        repeat: true
        running: store.folder !== "" && (store.viewOpen || d.failed > 0 || store.unsaved > 0)
        onTriggered: {
            if (d.failed > 0 || store.unsaved > 0) store.commitAll();
            else store.refresh();
        }
    }
    // each save of a buffer: the list again (open boxes, order), and the commit of all while one failed
    Repeater {
        model: store.buffers
        delegate: Item {
            required property var modelData
            Connections {
                target: modelData
                function onSaved() {
                    store.refresh();
                    if (d.failed > 0) store.commitAll();
                }
            }
        }
    }
}
