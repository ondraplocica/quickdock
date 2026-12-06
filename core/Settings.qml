import QtQuick
import Quickshell
import Quickshell.Io

// The settings window: one place for everything. A normal floating window (NOT a layer surface).
//   General      where the dock sits, bar / dropdown look                  (saves immediately)
//   Bar          drag-and-drop bar builder                                 (draft + Apply)
//   Quick        quick-settings panel builder                              (draft + Apply)
//   Theme        presets, Material You, your own themes, accent            (saves immediately)
//   Extensions   every widget: settings, customise, create, open files     (saves immediately)
//   Accounts     Google / Home Assistant / GitHub sign-ins, your own credentials
// Open with:  quickshell ipc -p ~/quickdock call dock config [page]   or   scripts/open-builder.sh [page]
FloatingWindow {
    id: win
    title: "quickdock settings"
    implicitWidth: 1320; implicitHeight: 860
    minimumSize: Qt.size(1320, 860); maximumSize: Qt.size(1320, 860)    // fixed size => Hyprland floats + centres it
    color: Theme.windowBg

    readonly property var pages: [
        { k: "general",    l: "General",        i: "tune" },
        { k: "bar",        l: "Bar",            i: "view_week" },
        { k: "quick",      l: "Quick settings", i: "toggle_on" },
        { k: "theme",      l: "Theme",          i: "palette" },
        { k: "extensions", l: "Extensions",     i: "extension" },
        { k: "accounts",   l: "Accounts",       i: "key" }
    ]
    property string page: "general"
    property var visited: ({ general: true })
    property string pendingFocus: ""

    function go(p, focus) {
        if (p === "qs") p = "quick";
        if (pages.some(x => x.k === p)) {
            const v = Object.assign({}, visited); v[p] = true; visited = v;
            page = p;
        }
        if (focus && page === "extensions") {
            if (extLoader.item) extLoader.item.focusOn(focus); else pendingFocus = focus;
        }
    }

    // ---- extensions (shared by the Bar and Extensions pages) ----
    property var extList: []                 // manifests + source / dir / hasSettingsFile, sorted by name
    property var manifests: ({})             // id -> the same objects
    function reloadExtensions() { extProc.running = true; }
    Process {
        id: extProc
        running: true
        command: ["python3", "-I", Dock.repoDir + "/scripts/extensions.py", "list"]
        stdout: StdioCollector { onStreamFinished: {
            try {
                const l = JSON.parse(text), m = {};
                l.forEach(x => { if (x && x.id) m[x.id] = x; });
                win.extList = l; win.manifests = m;
            } catch (e) { console.warn("settings: extensions", e); }
        } }
    }

    // ---- sidebar ----
    Rectangle {
        id: side
        width: 232; height: parent.height
        color: Theme.sidebarBg
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.hairline }

        Row { x: 22; y: 24; spacing: 10
            Rectangle { width: 34; height: 34; radius: 11; color: Theme.accent
                Icon { anchors.centerIn: parent; name: "dock_to_bottom"; size: 20; color: Theme.onAccent } }
            Text { anchors.verticalCenter: parent.verticalCenter; text: "quickdock"; color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold } }

        Column {
            x: 12; y: 86; width: parent.width - 24; spacing: 2
            Repeater {
                model: win.pages
                delegate: Rectangle {
                    id: nav
                    required property var modelData
                    readonly property bool sel: win.page === modelData.k
                    readonly property bool dirty: (modelData.k === "bar" && barLoader.item && barLoader.item.dirty)
                                               || (modelData.k === "quick" && quickLoader.item && quickLoader.item.dirty)
                    width: parent.width; height: 40; radius: 12
                    color: sel ? Themes.withAlpha(Theme.accent, 0.18) : (nma.containsMouse ? Theme.cardHover : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; name: nav.modelData.i; size: 20; filled: nav.sel; color: nav.sel ? Theme.accent : Theme.text }
                    Text { x: 44; anchors.verticalCenter: parent.verticalCenter; text: nav.modelData.l
                        color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: nav.sel ? Font.DemiBold : Font.Normal }
                    Rectangle { visible: nav.dirty; anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                        width: 8; height: 8; radius: 4; color: Theme.warn }
                    MouseArea { id: nma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.go(nav.modelData.k, "") }
                }
            }
        }

        // new or customised widgets load on a restart; only offered when the dock runs as the systemd service
        PillButton { visible: Dock.canRestart; x: 12; anchors.bottom: parent.bottom; anchors.bottomMargin: 16
            icon: "restart_alt"; text: "Restart dock"; onClicked: Dock.restart() }
    }

    // ---- pages (each created the first time you open it, then kept, so drafts survive switching) ----
    component PageSlot: Loader {
        property string key: ""
        x: side.width; width: win.width - side.width; height: win.height
        active: !!win.visited[key]
        visible: win.page === key
        onLoaded: item.host = win
    }
    PageSlot { key: "general"; sourceComponent: Component { PageGeneral {} } }
    PageSlot { id: barLoader; key: "bar"; sourceComponent: Component { PageBar {} } }
    PageSlot { id: quickLoader; key: "quick"; sourceComponent: Component { PageQuick {} } }
    PageSlot { key: "theme"; sourceComponent: Component { PageTheme {} } }
    PageSlot { id: extLoader; key: "extensions"; sourceComponent: Component { PageExtensions {} }
        onLoaded: { item.host = win; if (win.pendingFocus) { item.focusOn(win.pendingFocus); win.pendingFocus = ""; } } }
    PageSlot { key: "accounts"; sourceComponent: Component { PageAccounts {} } }
}
