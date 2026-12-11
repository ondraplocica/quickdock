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
    minimumSize: Qt.size(520, 320)
    color: Theme.windowBg
    visible: true
    onVisibleChanged: if (!visible && owner) owner.windowClosed()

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
        onOpenRequested: title => win.owner.openInWindow(title)
    }
    Component.onCompleted: pane.focusEditor()
}
