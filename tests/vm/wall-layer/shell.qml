import QtQuick
import Quickshell
import Quickshell.Wayland

// Test VM only: the image in $WALL (default ~/wallpaper.png) on the background layer of every screen, as a wallpaper
// tool would draw it (crop to cover). tests/vm/drop-shot.sh starts it with WALL=<path>:
//   WALL=<path> quickshell -p <repo>/tests/vm/wall-layer
ShellRoot {
    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.namespace: "test-wall"
            Image {
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                source: "file://" + (Quickshell.env("WALL") || (Quickshell.env("HOME") + "/wallpaper.png"))
            }
        }
    }
}
