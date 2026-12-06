import QtQuick
import Quickshell

// Base card every widget builds on: dark fill, hairline border, hover lift.
Rectangle {
    id: tile
    property alias hovered: hh.hovered
    property string instanceId: ""       // full widget id from dock.json, e.g. "folder:work" (several instances of one widget)
    property var config: ({})            // per-widget block from dock.json "widgetConfig"
    property bool interactive: true
    property bool active: false          // e.g. playing / running -> accent tint
    signal clicked()

    // On a bar whose glass is ready (shell.qml), the tile gets a faint wash so the glass shows through, and in "pills"
    // style the pill itself is glass (no fill, no border); hover and active still tint it. Elsewhere: today's fill.
    readonly property bool onGlass: !!QsWindow.window && QsWindow.window.glassReady === true
    readonly property bool glassPill: Dock.style === "pills" && onGlass

    implicitHeight: Theme.tileHeight
    radius: Theme.tileRadius
    color: active ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
        : interactive && hovered ? (onGlass ? Theme.glassFillHover : Theme.tileFillHover)
        : glassPill ? "transparent" : onGlass ? Theme.glassFill : Theme.tileBg
    border.width: glassPill && !active ? 0 : 1
    border.color: active ? Theme.accent : (interactive && hovered ? Theme.hairlineHover : Theme.hairline)
    scale: interactive && hovered ? 1.025 : 1

    Behavior on color { ColorAnimation { duration: Theme.fast } }
    Behavior on border.color { ColorAnimation { duration: Theme.fast } }
    Behavior on scale { NumberAnimation { duration: Theme.medium; easing.type: Easing.OutBack } }
    Behavior on implicitWidth { NumberAnimation { duration: Theme.medium; easing.type: Easing.OutCubic } }

    // z -1: below the tile's own fill (hover / active tint) and below the widget's content
    Loader {
        anchors.fill: parent
        z: -1
        active: tile.glassPill
        sourceComponent: BarGlass { radius: tile.radius }
    }

    HoverHandler { id: hh }
    TapHandler { onTapped: tile.clicked() }
}
