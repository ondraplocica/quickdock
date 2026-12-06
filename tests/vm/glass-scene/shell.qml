import QtQuick
import Quickshell
import Quickshell.Wayland
import "core"

// Test scene for the glass components (test VM only): tests/vm/grid.png on the background layer, and one glass panel
// over it on an overlay window. Run: quickshell -p <repo>/tests/vm/glass-scene
//   QUICKDOCK_GLASS_NEUTRAL=1      no tint, blur, refraction, rim, grain or saturation: the panel must be invisible
//   QUICKDOCK_GLASS_MODE=snapshot  the backdrop takes a screen snapshot instead of loading the grid
// `core` here is a symlink to the repo's core: Quickshell does not load imports from outside the shell's folder.
ShellRoot {
    id: root
    readonly property bool neutral: Quickshell.env("QUICKDOCK_GLASS_NEUTRAL") === "1"
    readonly property string grid: Quickshell.shellDir.replace(/\/$/, "").replace(/\/[^\/]*$/, "") + "/grid.png"
    readonly property var scr: Quickshell.screens[0]

    PanelWindow {
        screen: root.scr
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "glass-scene-wall"
        Image {
            anchors.fill: parent
            source: "file://" + root.grid
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(root.scr.width, root.scr.height)
        }
    }

    PanelWindow {
        id: win
        screen: root.scr
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "glass-scene"
        mask: Region {}

        GlassBackdrop {
            id: bd
            screen: root.scr
            mode: Quickshell.env("QUICKDOCK_GLASS_MODE") || "wallpaper"
            wallpaper: root.grid
            region: Qt.rect(panel.screenX, panel.screenY, panel.width, panel.height)
            blur: root.neutral ? 0 : 22
        }
        // Snapshot mode: wait until the wallpaper layer is on screen.
        Timer { interval: 1500; running: bd.mode === "snapshot"; onTriggered: bd.capture() }

        GlassPanel {
            id: panel
            x: 400
            y: 300
            width: 600
            height: 120
            backdrop: bd
            screenX: x
            screenY: y
            radius: 24
            tint: root.neutral ? 0 : 0.10
            adaptive: root.neutral ? 0 : 0.25
            liquid: root.neutral ? 0 : 1
            rim: root.neutral ? 0 : 0.45
            grain: root.neutral ? 0 : 0.0045
            saturation: root.neutral ? 1 : 1.25
        }
    }
}
