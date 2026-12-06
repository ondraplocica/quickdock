pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Look of the quick-settings panel and every dropdown: Material You, with an optional "blur behind".
// Colours come from the active theme (core/Themes.qml: DankMaterialShell's live palette, a preset or your own theme).
// `panelOpacity` (dock.json, 0.30..1.0, Settings -> General -> Dropdown opacity) makes the surfaces translucent; Hyprland
// blurs what is behind them (layerrule blur_popups, which needs alpha above ignore_alpha 0.1, so the floor is 30%).
Singleton {
    id: s

    function c(name, fallback) { const v = Themes.palette[name]; return (typeof v === "string" && v.length) ? v : fallback; }

    readonly property real alpha: (typeof Dock.cfg.panelOpacity === "number") ? Math.max(0.30, Math.min(1.0, Dock.cfg.panelOpacity)) : 0.80
    function withAlpha(col, a) { return Qt.rgba(col.r, col.g, col.b, Math.max(0, Math.min(1, a))); }

    function mix(a0, b0, t) { return Themes.mix(a0, b0, t); }
    readonly property color _prim: Theme.accent           // dock.json "accent" when set, else the theme's primary
    readonly property real _tint: Themes.tint             // how strongly the surfaces are washed with the primary

    // base colours (opaque). Pastel: the dark surfaces carry a soft wash of the primary, and "on" is a light pastel fill.
    readonly property color _panel: mix(c("surface_container", "#211f26"), _prim, 0.10 * _tint)
    readonly property color _card: mix(c("surface_container_high", "#2b2930"), _prim, 0.17 * _tint)
    readonly property color _cardOn: mix(_prim, "#ffffff", 0.06)
    readonly property color _icon: mix(c("surface_container_highest", "#36343b"), _prim, 0.24 * _tint)
    readonly property color _edge: c("outline_variant", "#49454f")

    // surfaces (carry the panel opacity; cards sit a little denser than the panel so they stay distinct)
    readonly property color panel: withAlpha(_panel, alpha)
    readonly property color panelEdge: withAlpha(_edge, 0.55)
    readonly property color card: withAlpha(_card, alpha + 0.10)
    readonly property color cardOn: withAlpha(_cardOn, alpha + 0.15)
    readonly property color iconBg: withAlpha(_icon, alpha + 0.20)
    readonly property color trackFill: withAlpha(_icon, alpha + 0.20)
    // the same surfaces on a glass dropdown: faint washes, so the glass shows through. Only for content of a popover
    // that shows glass right now: pick them with onGlass(QsWindow.window); everywhere else (the settings window, a
    // dropdown on its plain fallback) the surfaces above stay.
    function onGlass(win) { return !!win && win.glassShown === true; }
    readonly property color cardGlass: Theme.glassDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.05)
    readonly property color iconBgGlass: Theme.glassDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08)
    readonly property color trackFillGlass: Theme.glassDark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.10)

    // ink
    readonly property color accent: Theme.accent
    readonly property color onAccent: Theme.onAccent
    readonly property color sliderFill: c("secondary", "#b4befe")   // periwinkle next to the lavender tiles
    readonly property color dotOn: mix(Theme.onAccent, _prim, 0.12)   // dark disc on a pastel tile
    readonly property color onDot: _prim
    readonly property color text: c("on_surface", "#e6e1e9")
    readonly property color textDim: c("on_surface_variant", "#cac4d0")
    readonly property color onCardOn: Theme.onAccent
    function ink(on) { return on ? onCardOn : text; }
    function inkDim(on) { return on ? withAlpha(onCardOn, 0.68) : textDim; }

    readonly property int panelRadius: 28
    readonly property int cardRadius: 24
}
