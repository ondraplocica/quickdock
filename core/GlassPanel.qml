import QtQuick

// The shader inputs follow MacShell (https://github.com/0-ss/MacShell), MIT License, Copyright (c) 2026 Rickky;
// licence text in glass/liquidglass.frag.
//
// One Liquid Glass surface (shader from MacShell, see glass/liquidglass.frag). It bends the blurred picture its
// GlassBackdrop holds, sampled at this panel's place on the screen. Draws nothing until the backdrop is ready.
// screenX / screenY: screen (logical) pixels of the top-left corner. screenScale: screen pixels per unit of this item,
// for a panel inside a scaled parent (the bar's uiScale, a dropdown's dropScale).
Item {
    id: g
    property GlassBackdrop backdrop: null
    property real screenX: 0
    property real screenY: 0
    property real screenScale: 1
    property real radius: 22
    property real tint: 0.10
    property color tintColor: "#1b1b22"
    property bool dark: true
    property real liquid: 1
    property real rim: 0.45
    property real adaptive: 0.25
    property real saturation: 1.25
    property real grain: 0.0045

    ShaderEffect {
        readonly property real unit: Math.max(0.0001, g.screenScale)
        // rim sets all the lighting: the rim itself, the edge line and the sheen (0.45 = MacShell's look, 0 = none)
        readonly property real light: Math.min(1, g.rim / 0.45)
        anchors.fill: parent
        visible: g.backdrop !== null && g.backdrop.ready
        // The shader is costly (many backdrop samples per pixel). Rendered into a layer, a redraw of the window around
        // it (a clock tick, an animated icon) reuses the result; the shader runs again only when one of its inputs or
        // the backdrop texture changes. The layer has one texel per device pixel. Only where the panel covers whole
        // device pixels: elsewhere (a bar scale such as 0.8, a scale animation) the layer would be resampled and the
        // glass would move by a fraction of a pixel, so the shader draws straight to the window as before.
        layer.enabled: aligned
        layer.smooth: false
        layer.textureSize: Qt.size(Math.max(1, Math.round(width * unit * px)),
            Math.max(1, Math.round(height * unit * px)))
        readonly property real px: g.backdrop && g.backdrop.pxScale > 0 ? g.backdrop.pxScale : 1
        readonly property bool aligned: whole(width * unit * px) && whole(height * unit * px) && whole(g.screenX * px)
            && whole(g.screenY * px)
        function whole(v) { return Math.abs(v - Math.round(v)) < 0.01; }
        fragmentShader: Qt.resolvedUrl("glass/liquidglass.frag.qsb")
        property variant src: g.backdrop ? g.backdrop.texture : null
        property vector2d itemSize: Qt.vector2d(width, height)
        property vector2d glassSize: Qt.vector2d(width, height)
        // The shader works in this item's units: the backdrop's size and the panel's offset into it, both converted.
        property vector2d srcSize: g.backdrop
            ? Qt.vector2d(g.backdrop.texture.width / unit, g.backdrop.texture.height / unit) : Qt.vector2d(1, 1)
        property vector2d srcOffset: g.backdrop
            ? Qt.vector2d((g.screenX - g.backdrop.origin.x) / unit, (g.screenY - g.backdrop.origin.y) / unit)
            : Qt.vector2d(0, 0)
        property real pad: 0
        property real radius: g.radius
        property real bezel: Math.min(Math.min(width, height) * 0.36, 26)
        property real thickness: 30 * g.liquid
        property real dispersion: 0.06 * g.liquid
        property real magnify: 0.08 * g.liquid * Math.min(1, 90 / Math.max(1, height))
        property real rim: g.rim
        property real grain: g.grain
        // The shader's own fine blur goes with the backdrop blur, so an unblurred backdrop stays sharp.
        property real blurPx: g.backdrop && g.backdrop.blur > 0 ? 1.0 : 0.0
        property real tintMix: g.tint
        property real saturation: g.saturation
        property real dark: g.dark ? 1 : 0
        property real debug: 0
        property real shadowAmt: 0
        property real flatInner: 1
        property real rimTint: 0
        property real ringW: 0.8 * light
        // Passed as a vector, not a color: Qt premultiplies color properties, which would darken the tint.
        property vector4d tintColor: Qt.vector4d(g.tintColor.r, g.tintColor.g, g.tintColor.b, 1)
        property real adaptive: g.adaptive
        property real sheen: light
    }
}
