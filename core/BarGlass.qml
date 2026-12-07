import QtQuick
import Quickshell

// A glass shape on the bar: the bar background, a segment or a pill. It samples its bar window's backdrop at its own
// place on the screen, and shows only while that bar's glass is ready (shell.qml: glassReady, barBackdrop, glassAt).
GlassPanel {
    id: bg
    readonly property var bar: QsWindow.window
    readonly property bool barReady: !!bar && bar.glassReady === true
    // { x, y, s }: screen position and scale; re-read whenever the layout around this shape moves
    readonly property var at: visible ? bar.glassAt(bg) : null
    // QUICKDOCK_GLASS_NEUTRAL=1 (VM tests): no tint, refraction, rim, grain or saturation, and the backdrop has no
    // blur, so the glass must match the wallpaper behind it
    readonly property bool neutral: !!bar && bar.glassNeutral === true

    visible: barReady
    backdrop: barReady ? bar.barBackdrop : null
    screenX: at ? at.x : 0
    screenY: at ? at.y : 0
    screenScale: at ? at.s : 1
    tintColor: Theme.glassTintColor
    dark: Theme.glassDark
    tint: neutral ? 0 : Dock.glassTint
    // more than GlassPanel's default: white text must stay readable over a bright wallpaper
    adaptive: neutral ? 0 : 0.6
    liquid: neutral ? 0 : 1
    rim: neutral ? 0 : 0.45 * Dock.glassEdge
    grain: neutral ? 0 : 0.0045
    saturation: neutral ? 1 : 1.25
}
