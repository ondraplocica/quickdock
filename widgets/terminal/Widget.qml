import QtQuick
import Quickshell
import Quickshell.Io
import "../../core"
import "terminal.js" as T

// Terminal: a command line in a dropdown, for one-off commands. Enter runs what is typed; the output (stdout and
// stderr together) shows underneath, the last T.MAX_LINES lines. Not a terminal emulator: no TTY, stdin is /dev/null,
// no colours (TERM=dumb, NO_COLOR=1, and terminal.js strips what comes anyway). Each command starts in $HOME in a
// fresh `bash -c` without ~/.bashrc.
// - The command goes to `terminal.py run` on stdin, never in argv (the journal logs a scope's command line, ps shows it,
//   and a command may hold a token); see terminal.py for how it runs and stops.
// - Keys: Enter runs (not while a command runs), Up / Down the history, Ctrl+C (nothing selected) stops, Ctrl+L
//   clears, Esc closes. Closing the dropdown leaves the command running.
// - History: terminal.py history / add (~/.local/share/quickdock/terminal-history); a command that starts with a
//   space stays out of it.
// - The Terminal button opens the typed command (or the last one run), unrun, in a real terminal through the notes
//   widget's `lists.py stage` and term-rc.sh, as Notes' Commands view does. Option `terminal`: the words that start a
//   terminal running a command; empty finds one.
// - Keys and tests: `quickshell ipc -p <dock> call dock toggle terminal` opens it with the input focused, or closes it;
//   `... call dock action terminal "run <command>"`, `"stop"`, `"clear"`.
Tile {
    id: w
    implicitWidth: Theme.tileHeight
    onClicked: toggle()

    readonly property string helper: String(Qt.resolvedUrl("terminal.py")).replace("file://", "")
    readonly property string home: Quickshell.env("HOME") || "/"
    readonly property bool running: proc.running
    // what the dropdown shows: the command run last, its output, and the line under it ("" when it worked)
    property string ran: ""
    property var lines: []
    property string status: ""
    property bool statusBad: false
    property bool stopped: false
    // the history file couldn't be written for the command running now; shown once it ends, if it worked
    property bool saveFailed: false
    // oldest first; hIndex === history.length is the line being typed (draft)
    property var history: []
    property int hIndex: 0
    property string draft: ""
    readonly property bool hasBody: ran !== "" || lines.length > 0 || status !== ""

    function toggle() {
        pop.open = !pop.open;
        if (pop.open) Qt.callLater(() => field.forceActiveFocus());
    }
    function action(arg) {
        const a = String(arg || "");
        if (a.startsWith("run ")) {
            if (!pop.open) toggle();
            run(a.slice(4));
        } else if (a === "stop") {
            stop();
        } else if (a === "clear") {
            clear();
        }
    }
    function run(cmd) {
        const c = String(cmd);
        if (proc.running || c.trim() === "") return;
        lines = [];
        d.pending = [];
        status = "";
        statusBad = false;
        stopped = false;
        saveFailed = false;
        ran = c;
        field.text = "";
        if (T.shouldSave(c)) {
            if (history[history.length - 1] !== c) history = history.concat([c]).slice(-100);
            d.save(c);
        }
        hIndex = history.length;
        draft = "";
        out.follow = true;
        proc.cmdText = c;
        proc.stdinEnabled = true;
        proc.running = true;
    }
    function stop() {
        if (!proc.running) return;
        stopped = true;
        // TERM: terminal.py ends the command's whole process group
        proc.running = false;
    }
    function clear() {
        if (proc.running) {
            lines = [];
            d.pending = [];
            return;
        }
        lines = [];
        d.pending = [];
        ran = "";
        status = "";
    }
    function step(dir) {
        if (hIndex === history.length) draft = field.text;
        const r = T.historyStep(history, hIndex, draft, dir);
        hIndex = r.index;
        field.text = r.text;
        field.cursorPosition = field.text.length;
    }
    function openTerminal() {
        const c = field.text.trim() !== "" ? field.text : ran;
        if (c.trim() === "") return;
        status = "";
        jobComp.createObject(w, {
            command: ["python3", "-I", Dock.repoDir + "/widgets/notes/lists.py", "stage"],
            input: { command: c, terminal: String((w.config || {}).terminal || "") },
            done: o => {
                if (o && o.ok === true && Array.isArray(o.argv) && o.argv.length > 0) {
                    Dock.launch(o.argv, w.home);
                    // its focus grab would keep the keys from the new terminal
                    pop.open = false;
                } else {
                    w.status = o && o.error === "no-terminal" ? "No terminal found" : "Couldn't open a terminal";
                    w.statusBad = true;
                }
            }
        });
    }

    Component.onCompleted: jobComp.createObject(w, {
        command: ["python3", "-I", w.helper, "history"],
        done: o => {
            if (o && o.ok && Array.isArray(o.items)) {
                w.history = o.items.concat(w.history).slice(-100);
                w.hIndex = w.history.length;
            }
        }
    })

    QtObject {
        id: d
        // lines read since the last flush; the timer adds them in batches, so a flood of output doesn't rebuild the
        // text for every line
        property var pending: []
        function flush() {
            if (d.pending.length === 0) return;
            const p = d.pending;
            d.pending = [];
            w.lines = T.append(w.lines, p);
        }
        function save(c) {
            jobComp.createObject(w, {
                command: ["python3", "-I", w.helper, "add"],
                input: { command: c },
                done: o => {
                    if (o && o.ok) return;
                    if (w.running) {
                        w.saveFailed = true;
                    } else if (w.status === "") {
                        w.status = "Couldn't save history";
                        w.statusBad = true;
                    }
                }
            });
        }
    }
    Timer { id: flushTimer; interval: 50; onTriggered: d.flush() }
    Component { id: jobComp; Job {} }

    Process {
        id: proc
        // the command for stdin (not `input`: that name would find the field's id first)
        property string cmdText
        command: Dock.scoped(["python3", "-I", w.helper, "run"])
        workingDirectory: w.home
        environment: ({ TERM: "dumb", NO_COLOR: "1" })
        stdinEnabled: true
        onStarted: {
            write(proc.cmdText);
            stdinEnabled = false;
        }
        stdout: SplitParser {
            onRead: data => {
                d.pending.push(data);
                if (!flushTimer.running) flushTimer.start();
            }
        }
        onExited: code => {
            flushTimer.stop();
            d.flush();
            w.status = T.status(code, w.stopped);
            w.statusBad = !w.stopped && code !== 0;
            if (w.status === "" && w.saveFailed) {
                w.status = "Couldn't save history";
                w.statusBad = true;
            }
            w.saveFailed = false;
        }
    }

    Icon {
        anchors.centerIn: parent
        name: "terminal"
        size: 22
        color: w.running || pop.open ? Theme.accent : Theme.text
    }

    Popover {
        id: pop
        target: w
        panelWidth: 560
        panelHeight: 48 + (w.hasBody ? body.height + 8 : 0)

        Item {
            id: row
            width: parent.width
            height: 48
            Text {
                id: prompt
                anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                text: "$"
                color: Theme.textDim
                font.family: "monospace"
                font.pixelSize: 14
            }
            TextInput {
                id: field
                anchors { left: prompt.right; leftMargin: 8; right: tools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.onAccent
                font.family: "monospace"
                font.pixelSize: 14
                clip: true
                selectByMouse: true
                onAccepted: w.run(text)
                Keys.onPressed: e => {
                    const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
                    if (e.key === Qt.Key_Up) {
                        w.step(-1);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Down) {
                        w.step(1);
                        e.accepted = true;
                    } else if (ctrl && e.key === Qt.Key_C && field.selectedText === "" && w.running) {
                        w.stop();
                        e.accepted = true;
                    } else if (ctrl && e.key === Qt.Key_L) {
                        w.clear();
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Escape) {
                        pop.open = false;
                        e.accepted = true;
                    }
                }
            }
            Row {
                id: tools
                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                spacing: 6
                PillButton {
                    visible: w.running
                    small: true
                    danger: true
                    text: "Stop"
                    onClicked: w.stop()
                }
                PillButton {
                    visible: !w.running
                    enabled: field.text.trim() !== "" || w.ran.trim() !== ""
                    small: true
                    icon: "open_in_new"
                    text: "Terminal"
                    onClicked: w.openTerminal()
                }
            }
        }
        Rectangle {
            visible: w.hasBody
            anchors { left: parent.left; right: parent.right; top: row.bottom }
            height: 1
            color: Theme.hairline
        }
        Item {
            id: body
            visible: w.hasBody
            anchors { left: parent.left; right: parent.right; top: row.bottom; topMargin: 8 }
            height: out.height + (statusText.visible ? statusText.height + 4 : 0)
            Flickable {
                id: out
                // stays at the bottom while output comes, unless scrolled up
                property bool follow: true
                anchors { left: parent.left; right: parent.right; leftMargin: 16; rightMargin: 12 }
                height: Math.min(360, contentHeight)
                contentWidth: width
                contentHeight: outCol.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: if (follow) contentY = Math.max(0, contentHeight - height)
                onHeightChanged: if (follow) contentY = Math.max(0, contentHeight - height)
                onMovementEnded: follow = atYEnd
                Column {
                    id: outCol
                    width: out.width
                    Text {
                        visible: w.ran !== ""
                        width: parent.width
                        text: "$ " + w.ran
                        textFormat: Text.PlainText
                        wrapMode: Text.WrapAnywhere
                        color: Theme.textDim
                        font.family: "monospace"
                        font.pixelSize: 12
                    }
                    TextEdit {
                        visible: w.lines.length > 0
                        width: parent.width
                        text: w.lines.join("\n")
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.WrapAnywhere
                        readOnly: true
                        selectByMouse: true
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.onAccent
                        font.family: "monospace"
                        font.pixelSize: 12
                        // a click here (to select and copy) takes the keys: Ctrl+C and Ctrl+A stay here, Esc closes,
                        // anything else goes back to the input line
                        Keys.onPressed: e => {
                            const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
                            if (ctrl && (e.key === Qt.Key_C || e.key === Qt.Key_A)) return;
                            if (e.key === Qt.Key_Escape) {
                                pop.open = false;
                            } else {
                                field.forceActiveFocus();
                                if (!ctrl && e.text !== "" && e.text >= " ") field.insert(field.cursorPosition, e.text);
                            }
                            e.accepted = true;
                        }
                    }
                }
            }
            Text {
                id: statusText
                visible: w.status !== ""
                anchors { right: parent.right; rightMargin: 16; top: out.bottom; topMargin: 4 }
                text: w.status
                textFormat: Text.PlainText
                color: w.statusBad ? Theme.bad : Theme.textDim
                font.family: Theme.font
                font.pixelSize: 12
            }
        }
    }
}
