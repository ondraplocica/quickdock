import QtQuick
import Quickshell.Io

// One-shot command for the settings window: starts as soon as it is created, optionally sends `input` as ONE JSON line
// on stdin (how secrets reach the helper scripts: never in argv), calls done(parsedJsonOrNull, rawText), then destroys
// itself. Create it with Job.run(parent, command, input, done) -- see the function at the bottom.
Process {
    id: job
    property var input: null
    property var done: null
    stdinEnabled: input !== null
    onStarted: if (input !== null) write(JSON.stringify(input) + "\n")
    stdout: StdioCollector {
        onStreamFinished: {
            let o = null;
            try { o = JSON.parse(text); } catch (e) { o = null; }
            try { if (job.done) job.done(o, text); } catch (e) { console.warn("job callback:", e); }
            Qt.callLater(() => job.destroy());
        }
    }
    Component.onCompleted: running = true
}
