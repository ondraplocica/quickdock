import QtQuick
import Quickshell
import "../../core"

// The pop-out window: the notes pane over the whole window, on the core's window buffer (winBuf), for longer writing
// beside other apps. NotesCore loads it, one per notes instance, and decides which note it shows; closing it saves the
// note and frees it (NotesCore.windowClosed()). NotesCore brings the window forward by its title, so keep the title.
FloatingWindow {
    id: win
    // the NotesCore that loads the window (not typed as one: NotesCore names this type, and QML won't load a cycle)
    property var owner: null
    title: "quickdock notes"
    implicitWidth: 900
    implicitHeight: 640
    // Hyprland floats and centres a window whose minimum and maximum sizes are the same when it maps (as the settings
    // window does). Both are 900x640 until the window has been up a moment; then they make room, so it can be resized.
    property bool mapped: false
    minimumSize: mapped ? Qt.size(520, 320) : Qt.size(900, 640)
    maximumSize: mapped ? Qt.size(16777215, 16777215) : Qt.size(900, 640)
    color: Theme.windowBg
    visible: true
    onVisibleChanged: if (!visible && owner) owner.windowClosed()

    Timer {
        running: win.backingWindowVisible && !win.mapped
        interval: 500
        onTriggered: win.mapped = true
    }

    function focusEditor() {
        pane.focusEditor();
    }

    NotesPane {
        id: pane
        anchors.fill: parent
        inWindow: true
        store: win.owner ? win.owner.store : null
        buffer: win.owner ? win.owner.winBuf : null
        cursors: win.owner ? win.owner.cursors : ({})
        page: win.owner ? win.owner.winPage : null
        onOpenRequested: title => win.owner.openInWindow(title)
        onPageOpened: p => win.owner.winPage = p
        // Anytype is asked again each time the window comes forward: a key or space set meanwhile shows at once
        Window.onActiveChanged: if (Window.active && win.owner) win.owner.store.checkAnytype()
    }
    Component.onCompleted: pane.focusEditor()
}
