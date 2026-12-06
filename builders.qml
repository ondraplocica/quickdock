import QtQuick
import Quickshell
import Quickshell.Io
import "core"

// Stand-alone launcher for the settings window, independent of the running dock process:
//   BUILDER=<page> quickshell -p ~/quickdock/builders.qml        (or scripts/open-builder.sh [page])
//   page: general | bar | quick (or qs) | theme | extensions | accounts | a widget id (its settings)
// It reads and writes the same config/dock.json, so the live dock picks changes up through its file watch. Because
// this is a separate process, Dock.closeAll() here cannot reach the live dock's dropdowns: it asks the live dock
// to close them over IPC first (saves that rebuild widgets wait ~450 ms after closeAll). The process exits when
// the window is closed.
ShellRoot {
    id: root
    settings.watchFiles: false
    readonly property string repo: String(Qt.resolvedUrl(".")).replace("file://", "").replace(/\/$/, "")
    readonly property string want: Quickshell.env("BUILDER") || "general"
    readonly property var pages: ["general", "bar", "quick", "qs", "theme", "extensions", "accounts"]

    Settings {
        id: sw
        visible: true
        onVisibleChanged: if (!visible) Qt.quit()
        Component.onCompleted: { if (root.pages.indexOf(root.want) >= 0) go(root.want, ""); else go("extensions", root.want); }
    }
    Connections { target: Dock; function onOpenSettings(page, focus) { sw.go(page, focus); } }

    Connections { target: Dock; function onCloseAll() { closeLive.running = true; } }
    // the running dock is the quickshell instance whose config is this repo's shell.qml
    Process { id: closeLive; command: ["quickshell", "ipc", "-p", root.repo + "/shell.qml", "call", "dock", "closeAll"] }
}
