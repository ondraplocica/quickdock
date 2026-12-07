pragma Singleton
import QtQuick
import "glass/glass.js" as Glass

// Design tokens for the whole dock. Widgets never hard-code colours or radii.
// Colours come from the active theme (core/Themes.qml); `accent` is dock.json "accent" if set, else the theme's primary.
QtObject {
    readonly property color text: Themes.c("on_surface")
    readonly property color textDim: Themes.withAlpha(Themes.c("on_surface"), 0.58)
    readonly property color accent: Themes.isHex(Dock.cfg.accent) ? Dock.cfg.accent : Themes.c("primary")
    readonly property color onAccent: Themes.isHex(Dock.cfg.accent) ? "#101218" : Themes.c("on_primary")
    readonly property color good: "#66d98b"
    readonly property color warn: "#ffb74d"
    readonly property color bad: "#ef5350"

    readonly property color dockFill: Themes.withAlpha(Themes.c("bar"), Dock.barOpacity)
    // Glass look (Dock.glass): the glass carries a wash of the theme's bar colour, and is light glass when that
    // colour is light
    readonly property bool glassOn: Dock.glass
    readonly property color glassTintColor: Themes.c("bar")
    readonly property bool glassDark: Glass.isDark(glassTintColor.r, glassTintColor.g, glassTintColor.b)
    // fills on glass: faint washes so the glass shows through (today's dark fills look heavy on it); only for things
    // that really sit on glass (Tile.qml picks them on a bar whose glass is ready)
    readonly property color glassFill: glassDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(0, 0, 0, 0.05)
    readonly property color glassFillHover: glassDark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.10)
    // base fill of a Tile: in "pills" style every tile is its own floating pill, so it needs the bar fill
    // (on a bar whose glass is ready, Tile.qml uses glassFill or a glass pill instead)
    readonly property color tileBg: Dock.style === "pills" ? dockFill : Qt.rgba(0, 0, 0, 0.30)
    readonly property color popFill: Themes.withAlpha(Themes.mix(Themes.c("bar"), Themes.c("surface_container"), 0.5), Dock.popOpacity)
    readonly property color tileFill: Qt.rgba(0, 0, 0, 0.30)
    readonly property color tileFillHover: Themes.withAlpha(Themes.c("on_surface"), 0.10)
    readonly property color hairline: Themes.withAlpha(Themes.c("on_surface"), 0.08)
    readonly property color hairlineHover: Themes.withAlpha(Themes.c("on_surface"), 0.18)
    // settings window
    readonly property color windowBg: Themes.mix(Themes.c("bar"), Themes.c("surface_container"), 0.45)
    readonly property color sidebarBg: Themes.mix(Themes.c("bar"), Themes.c("surface_container"), 0.2)
    readonly property color card: Themes.withAlpha(Themes.c("on_surface"), 0.045)
    readonly property color cardHover: Themes.withAlpha(Themes.c("on_surface"), 0.09)
    readonly property color control: Themes.withAlpha(Themes.c("on_surface"), 0.07)

    readonly property bool square: Dock.square || Themes.square    // a theme can ask for square corners (Terminal)
    readonly property int dockRadius: square ? 6 : 22
    readonly property int tileRadius: square ? 6 : 16
    readonly property int tileHeight: 52
    readonly property int gap: 8

    readonly property int fast: 160
    readonly property int medium: 280
    readonly property string font: Themes.font || "Inter"

    function load(v) { return v > 80 ? bad : (v > 55 ? warn : good); }
}
