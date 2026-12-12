import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"

// One list of the notes widget, Commands or Shortcuts, kept in a Markdown file that lists.py reads and edits (see its
// docstring for the format). NotesCore holds one of each per instance, so every bar's dropdown shows the same items.
// - items, sections: what the last read gave; reload() reads again (coalesced). It runs when `file` changes, when the
//   file changes on disk (FileView watch), after each edit, and when a view shows the list.
// - add / update / remove run one at a time and call cb(ok, code), code being lists.py's error ("changed": the item
//   was edited or removed elsewhere, nothing was written).
// - error: the last failure as the views show it. A user action (an edit, Terminal, Copy) clears it first; a read
//   that works clears only a read error, so "Changed elsewhere" stays while the list reloads.
// - terminal(command, cb): the command never goes in argv (the journal logs a scope's command line, ps shows it): it goes
//   to `lists.py stage` on stdin, which puts it in a private file, and the terminal starts through Dock.launch with
//   bash and that file's path (term-rc.sh types it in, unrun).
// - copy(command, cb): wl-copy with the text on stdin, as NoteEditor copies; cb() once wl-copy holds it.
Item {
    id: store
    property string kind: "commands"
    // expanded; "" until the core starts
    property string file: ""
    // the `terminal` option: the words that start a terminal running a command, "" to find one
    property string terminalOption: ""
    // where the terminal starts
    property string home: ""
    property var items: []
    property var sections: []
    property string error: ""
    property bool loaded: false
    readonly property string fileName: file.replace(/^.*\//, "")
    readonly property string readError: "Couldn't read " + fileName

    function reload() {
        if (store.file === "") {
            store.items = [];
            store.sections = [];
            store.loaded = false;
            return;
        }
        if (d.reading) {
            d.again = true;
            return;
        }
        d.reading = true;
        d.again = false;
        const f = store.file;
        d.run(["read", store.kind, f], null, o => {
            d.reading = false;
            if (f !== store.file || d.again) {
                Qt.callLater(store.reload);
                return;
            }
            if (o && o.ok) {
                store.items = o.items || [];
                store.sections = o.sections || [];
                store.loaded = true;
                if (store.error === store.readError) store.error = "";
            } else {
                store.items = [];
                store.sections = [];
                store.loaded = true;
                store.error = store.readError;
            }
        });
    }
    function add(item, cb) {
        d.edit("add", { item: item }, cb);
    }
    // old: an item as read (its raw and at find it again)
    function update(old, item, cb) {
        d.edit("update", { raw: old.raw, at: old.at, item: item }, cb);
    }
    function remove(old, cb) {
        d.edit("delete", { raw: old.raw, at: old.at }, cb);
    }
    // cb(ok) once the terminal was started, or not
    function terminal(command, cb) {
        store.error = "";
        d.run(["stage"], { command: String(command), terminal: store.terminalOption }, o => {
            const ok = !!o && o.ok === true && Array.isArray(o.argv) && o.argv.length > 0;
            if (ok) Dock.launch(o.argv, store.home);
            else store.error = o && o.error === "no-terminal" ? "No terminal found" : "Couldn't open a terminal";
            if (cb) cb(ok);
        });
    }
    function copy(command, cb) {
        store.error = "";
        copier.createObject(store, { input: String(command), done: cb || null });
    }

    onFileChanged: reload()

    QtObject {
        id: d
        property bool reading
        property bool again
        property bool busy
        property var ops: []
        readonly property string helper: String(Qt.resolvedUrl("lists.py")).replace("file://", "")

        function run(args, input, done) {
            return jobComp.createObject(store, {
                command: ["python3", "-I", d.helper].concat(args), input: input, done: done });
        }
        function edit(op, req, cb) {
            store.error = "";
            d.ops.push(finish => {
                const f = store.file;
                if (f === "") {
                    if (cb) cb(false, "io");
                    finish();
                    return;
                }
                d.run([op, store.kind, f], req, o => {
                    try {
                        const code = o && o.ok ? "" : o && o.error ? String(o.error) : "io";
                        if (code !== "")
                            store.error = code === "changed" ? "Changed elsewhere" : code === "read-only" ? "Read-only"
                                : "Couldn't save";
                        if (cb) cb(code === "", code);
                    } finally {
                        finish();
                        watch.reload();
                        store.reload();
                    }
                });
            });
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
    }

    // a change on disk (an editor, a sync) reads the list again; reload() here keeps the watch on a file that was
    // replaced (lists.py writes through os.replace, and so do most editors)
    FileView {
        id: watch
        path: store.file
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload();
            store.reload();
        }
    }
    Component { id: jobComp; Job {} }
    Component {
        id: copier
        Process {
            id: cp
            property string input
            property var done: null
            command: Dock.scoped(["wl-copy"])
            stdinEnabled: true
            onStarted: {
                write(input);
                stdinEnabled = false;
            }
            onExited: code => {
                if (code === 0 && cp.done) cp.done();
            }
            onRunningChanged: if (!running) Qt.callLater(() => cp.destroy())
            Component.onCompleted: running = true
        }
    }
}
