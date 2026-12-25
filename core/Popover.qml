import QtQuick
import Quickshell
import Quickshell.Hyprland

// Glass panel that opens next to a Tile (above a bottom dock, below a top dock) and follows Dock.dropScale (see fitScale).
// Declare as a child of the widget:
//   Popover { id: pop; target: w; panelWidth: 320; panelHeight: 200; ...content... }
// Toggle with `pop.open = !pop.open`. Click-outside closes it (Hyprland focus grab).
PopupWindow {
    id: pop
    property Item target
    property bool open: false
    property int panelWidth: 320
    property int panelHeight: 220
    property bool fancy: false            // glass look: vertical gradient + top highlight + a touch of translucency
    property real glassAlpha: 0.84        // panel opacity in fancy mode (the compositor blurs what is behind)
    property bool bare: false             // no background of its own: the content draws the panel (quick settings styles)
    default property alias content: inner.data

    // Glass (Theme.glassOn): each opening takes a screen snapshot of the place the panel will cover, while the panel is
    // still hidden, and shows the panel only once the frame is in, as a GlassPanel over that snapshot. No frame within
    // 150 ms: the panel opens with today's plain fill instead. A `bare` popover gets the glass surface too.
    readonly property bool glassOn: Theme.glassOn
    // This opening shows glass. Content inside picks its glass fills by it (QsWindow.window.glassShown, see
    // QsStyle.onGlass); false while it waits for the snapshot, after the plain fallback, and if glass was turned off
    // and on again while open (the new backdrop has no picture), so the plain body comes back.
    readonly property bool glassShown: glassOn && phase === 2 && !!glassBackdrop && glassBackdrop.ready
    readonly property GlassBackdrop glassBackdrop: backdropLoader.item
    // 0 plain (closed, glass off, or the fallback), 1 waiting for the snapshot, 2 glass
    property int phase: 0
    // the body is hidden at once (no fade) while waiting for the snapshot
    property bool cut: false
    // the window is unmapped at once: another glass dropdown takes its snapshot (unmapping a popup is safe; only a
    // layer surface destroyed under an open dropdown can crash Hyprland 0.55)
    property bool gone: false
    // The panel's top-left relative to the bar window, worked out like Hyprland's positioner (layoutPanel); `place`
    // is that on the screen. (The popup's own backing window position is Qt's guess, which can be 1 px off.)
    property point offset: Qt.point(0, 0)
    // the anchor rect in bar window pixels, taken at opening: the popup does not follow the anchor's own moves (hover
    // lift, a compact bar's width animation)
    property rect anchorRect: Qt.rect(0, 0, 0, 0)
    readonly property point place: ghost.bar && ghost.bar.scrX !== undefined
        ? Qt.point(ghost.bar.scrX + offset.x, ghost.bar.scrY + offset.y) : offset
    // the snapshot area: the panel while it is open or waiting, a 1 px stub while closed
    property bool snapping: false
    readonly property rect snapRect: snapping ? Qt.rect(place.x, place.y, width, height) : Qt.rect(0, 0, 1, 1)
    // Something of this panel that must not be in the snapshot was on screen until now (reopened while fading out):
    // wait a moment before asking for the frame.
    property bool settleNeeded: false
    // The backdrop's frame on its way may show something that must not be in it (asked for before the fallback
    // opened the plain panel, or before a fading dropdown vanished): never show it, take a new one once it is in.
    property bool staleSnap: false
    property bool retake: false
    // mirrors glassBackdrop.pending, one event later, so the backdrop is not dropped from inside its own signal
    property bool snapBusy: false
    // the backdrop's window captures still let go of their sources (live glass)
    property bool liveBusy: false
    // QUICKDOCK_GLASS_NEUTRAL=1 (VM tests only): glass without tint, blur, refraction or rim, which must be invisible.
    // QUICKDOCK_GLASS_NO_SNAPSHOT=1 (VM tests only): never take the snapshot, so every opening shows the plain
    // fallback.
    readonly property bool glassNeutral: Quickshell.env("QUICKDOCK_GLASS_NEUTRAL") === "1"
    readonly property bool noSnapshot: Quickshell.env("QUICKDOCK_GLASS_NO_SNAPSHOT") === "1"
    // QUICKDOCK_GLASS_SNAPSHOT_WAIT=<ms> (VM tests only): how long to wait for the frame, at least 50 ms; software
    // rendering takes about a second
    readonly property int snapshotWait: Math.max(50, parseInt(Quickshell.env("QUICKDOCK_GLASS_SNAPSHOT_WAIT")) || 150)

    // Anchor to an invisible item that reaches past the dock edge, so the panel starts a clear gap
    // beyond the dock instead of overlapping it (anchor.margins only constrain screen-edge sliding).
    anchor.item: ghost
    // Preferred side comes from Dock.dropdownSide; if it doesn't fit (e.g. "below" on a bottom dock) it flips.
    anchor.edges: Dock.popBelow ? Edges.Bottom : Edges.Top
    anchor.gravity: Dock.popBelow ? Edges.Bottom : Edges.Top
    anchor.adjustment: PopupAdjustment.Slide | PopupAdjustment.Flip

    readonly property real barScale: ghost.bar && ghost.bar.uiScale ? ghost.bar.uiScale : Dock.uiScale
    readonly property real targetDropScale: ghost.bar && ghost.bar.dropScale ? ghost.bar.dropScale : Dock.dropScale
    readonly property int barPopGap: ghost.bar && ghost.bar.popGap !== undefined ? ghost.bar.popGap : Dock.popGap
    // targetDropScale, or less when the panel would be taller than the room beside the bar (small laptop screens)
    readonly property real fitScale: {
        const bar = ghost.bar;
        if (!bar || !bar.screen || winHeight <= 0) return targetDropScale;
        const room = bar.screen.height - bar.height - Dock.edgeMargin - barPopGap - 8;
        return Math.min(targetDropScale, Math.max(0.5, room / winHeight));
    }
    implicitWidth: Math.round(panelWidth * pop.fitScale)
    implicitHeight: Math.round(winHeight * pop.fitScale)
    // Height changes while open (a section that unfolds) roll the panel out and back instead of jumping. The window
    // resizes once, never per frame: it grows at once and the body's height follows (shownHeight); it shrinks after
    // the body has rolled up (shrinkTimer).
    property real shownHeight: panelHeight
    Behavior on shownHeight {
        enabled: pop.visible
        NumberAnimation { duration: Theme.medium; easing.type: Easing.OutCubic }
    }
    property int winHeight: panelHeight
    onPanelHeightChanged: {
        if (!visible || panelHeight >= winHeight) {
            shrinkTimer.stop();
            winHeight = panelHeight;
        } else {
            shrinkTimer.restart();
        }
    }
    Timer { id: shrinkTimer; interval: Theme.medium + 20; onTriggered: pop.winHeight = pop.panelHeight }
    color: "transparent"
    visible: (open || hideTimer.running) && !gone
    onOpenChanged: {
        if (open) {
            beginOpen();
            return;
        }
        settleTimer.stop();
        fallback.stop();
        hideTimer.restart();
    }

    Item {
        id: ghost
        parent: pop.target
        readonly property real extra: pop.barPopGap / pop.barScale
        // the bar window this popover hangs from (shell.qml: scrX, scrY, screen)
        readonly property var bar: QsWindow.window
        x: 0
        y: Dock.popBelow ? 0 : -extra
        width: pop.target ? pop.target.width : 0
        height: (pop.target ? pop.target.height : 0) + extra
    }
    Connections {
        target: Dock
        function onCloseAll() { pop.open = false; }
        // Another dropdown opens with glass. One still open would be closed by its focus grab a moment later, after
        // the snapshot, and leave a ghost in it: close it now. Either way it is unmapped at once instead of fading,
        // before the other one asks for its frame.
        function onGlassSnapshot(from) {
            if (from === pop || !pop.visible) return;
            pop.open = false;
            pop.gone = true;
        }
    }
    Timer {
        id: hideTimer
        interval: Theme.medium + 40
        onTriggered: {
            if (pop.open) return;
            pop.phase = 0;
            pop.cut = false;
            pop.gone = false;
            pop.retake = false;
            pop.snapping = false;
            if (pop.glassBackdrop) pop.glassBackdrop.release();
        }
    }
    HyprlandFocusGrab { windows: [pop]; active: pop.open; onCleared: pop.open = false }

    // The panel moves while open when its size changes (content that loads late, a module that opens) and the
    // compositor places it again. The snapshot already holds the whole screen as it was, so only the place and the
    // crop follow.
    readonly property string sizeKey: snapping ? width + "x" + height : ""
    onSizeKeyChanged: if (snapping) layoutPanel()

    function beginOpen() {
        hideTimer.stop();
        settleTimer.stop();
        fallback.stop();
        retake = false;
        gone = false;
        if (!glassOn || !placePanel()) {
            cut = false;
            phase = 0;
            return;
        }
        settleNeeded = body.visible && body.opacity > 0.01;
        cut = true;
        phase = 1;
        snapping = true;
        Dock.glassSnapshot(pop);
        if (!settleNeeded) {
            takeSnapshot();
            return;
        }
        if (glassBackdrop && glassBackdrop.pending) staleSnap = true;
        settleTimer.restart();
    }
    function takeSnapshot() {
        if (phase !== 1 || !open) return;
        fallback.restart();
        const bd = glassBackdrop;
        if (!bd || noSnapshot) return;
        if (bd.pending) {
            // A frame is on its way. Asked for while nothing was shown, it serves this opening (capture() keeps it,
            // even if the last closing released it); otherwise wait for it and take a new one.
            retake = staleSnap;
            if (!retake) bd.capture();
            return;
        }
        bd.capture();
        staleSnap = false;
        snapBusy = bd.pending;
    }
    function snapshotIn() {
        // a frame from before (staleSnap) is never shown; a fresh capture follows: takeSnapshot() after the settle
        // wait, or snapshotPendingChanged() with retake
        if (phase !== 1 || !open || retake || staleSnap) return;
        fallback.stop();
        cut = false;
        phase = 2;
    }
    function snapshotPendingChanged() {
        const bd = glassBackdrop;
        snapBusy = !!bd && bd.pending;
        if (snapBusy) return;
        staleSnap = false;
        if (!retake) return;
        retake = false;
        if (phase === 1 && open && bd) {
            bd.capture();
            snapBusy = bd.pending;
        }
    }
    // Takes the anchor rect for this opening and places the panel. False if this popover does not hang from a bar
    // window.
    function placePanel() {
        const bar = ghost.bar;
        if (!bar || bar.scrX === undefined || !bar.screen) return false;
        // Quickshell sends the anchor rect through QRectF::toRect(): edges rounded with qRound (halves away from 0)
        const qRound = v => v >= 0 ? Math.floor(v + 0.5) : -Math.floor(0.5 - v);
        const r = ghost.mapToItem(null, 0, 0, ghost.width, ghost.height);
        const ax = qRound(r.x), ay = qRound(r.y);
        anchorRect = Qt.rect(ax, ay, qRound(r.x + r.width) - ax, qRound(r.y + r.height) - ay);
        layoutPanel();
        return true;
    }
    // Where the panel opens, as Hyprland 0.55's positioner does it (XDGShell.cpp, CXDGPositionerRules::getPosition):
    // anchor edge and gravity, inside the screen shrunk by 4 px, flipped only if the other side has more room, then
    // slid inside on both axes.
    function layoutPanel() {
        const bar = ghost.bar;
        if (!bar || bar.scrX === undefined || !bar.screen) return;
        const ax = anchorRect.x + bar.scrX, ay = anchorRect.y + bar.scrY;
        const aw = anchorRect.width, ah = anchorRect.height;
        const left = 4, top = 4, right = bar.screen.width - 4, bottom = bar.screen.height - 4;
        const w = pop.width, h = pop.height;
        // Hyprland centres on the anchor and rounds
        let x = Math.round(ax + aw / 2 - w / 2);
        const above = ay - h, below = ay + ah;
        let y = Dock.popBelow ? below : above;
        if (y < top || y + h > bottom) {
            const roomAbove = ay - top, roomBelow = bottom - (ay + ah);
            if (Dock.popBelow && roomAbove > roomBelow) y = above;
            else if (!Dock.popBelow && roomBelow > roomAbove) y = below;
        }
        if (x < left) x = left;
        else if (x + w > right) x = right - w;
        if (y < top) y = top;
        else if (y + h > bottom) y = bottom - h;
        offset = Qt.point(x - bar.scrX, y - bar.scrY);
    }
    // Screen position and scale of `item`'s top-left corner, for a GlassPanel in this popover (the open animation
    // scales the body, the content is scaled by fitScale).
    function glassAt(item) {
        let s = 1;
        for (let p = item; p; p = p.parent) {
            s *= p.scale;
            void (p.x + p.y + p.width + p.height);
        }
        const m = item.mapToItem(null, 0, 0);
        return { x: place.x + m.x, y: place.y + m.y, s: s };
    }

    // this panel, reopened while fading out, needs a frame without it on screen before the snapshot
    Timer { id: settleTimer; interval: 50; onTriggered: pop.takeSnapshot() }
    Timer {
        id: fallback
        interval: pop.snapshotWait
        onTriggered: {
            if (pop.phase !== 1 || !pop.open) return;
            if (pop.glassBackdrop && pop.glassBackdrop.pending) pop.staleSnap = true;
            pop.retake = false;
            pop.cut = false;
            pop.phase = 0;
        }
    }

    // The snapshot (nothing is created while glass is off). Kept while a frame is on its way, even if glass goes off,
    // and in live mode until its window captures have let go (busy).
    // Live glass: each opening still starts on the snapshot, so the panel shows at once and without a hole where a
    // window has no frame yet; the live picture (the wallpaper and the windows behind, captured while the panel is
    // open) takes over once every window behind has a frame. The plain fallback stays as it is.
    Loader {
        id: backdropLoader
        active: pop.glassOn || pop.snapBusy || pop.liveBusy
        sourceComponent: GlassBackdrop {
            screen: ghost.bar ? ghost.bar.screen : null
            mode: Dock.liveGlass ? "live" : "snapshot"
            snapshotFirst: true
            shown: pop.glassOn && pop.open && pop.phase !== 0
            name: pop.target && pop.target.instanceId ? pop.target.instanceId : "dropdown"
            // loaded only for an opening (the image comes from the cache the bar's backdrop filled)
            wallpaper: Dock.liveGlass && pop.snapping && ghost.bar && ghost.bar.screen
                ? Dock.wallpaperFor(ghost.bar.screen.name) : ""
            region: pop.snapRect
            blur: pop.glassNeutral ? 0 : 22
        }
    }
    Connections {
        target: pop.glassBackdrop
        function onCaptured() { pop.snapshotIn(); }
        function onPendingChanged() { Qt.callLater(pop.snapshotPendingChanged); }
        function onBusyChanged() { pop.liveBusy = pop.glassBackdrop.busy; }
    }

    Rectangle {
        id: body
        // the panel's edge at the dock stays put; the far edge rolls
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: Dock.popBelow ? parent.top : undefined
        anchors.bottom: Dock.popBelow ? undefined : parent.bottom
        height: pop.shownHeight * pop.fitScale
        radius: Theme.dockRadius * pop.fitScale
        // every dropdown shares the quick-settings surface: tinted Material panel, opacity = Dock "Panel opacity"
        // (the compositor blurs what shows through). `fancy`/`glassAlpha` are kept only so old callers still load.
        color: pop.bare || pop.glassShown ? "transparent" : QsStyle.panel
        border.width: pop.bare || pop.glassShown ? 0 : 1
        border.color: QsStyle.panelEdge
        clip: true
        visible: !pop.cut
        opacity: pop.open && pop.phase !== 1 ? 1 : 0
        scale: pop.open && pop.phase !== 1 ? 1 : 0.94
        transformOrigin: Dock.popBelow ? Item.Top : Item.Bottom
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        Behavior on scale { NumberAnimation { duration: Theme.medium; easing.type: Easing.OutBack } }

        // the glass surface, below the content
        Loader {
            anchors.fill: parent
            active: !!pop.glassBackdrop
            sourceComponent: GlassPanel {
                id: glass
                readonly property var at: visible ? pop.glassAt(glass) : null
                visible: pop.glassShown
                backdrop: pop.glassBackdrop
                screenX: at ? at.x : 0
                screenY: at ? at.y : 0
                screenScale: at ? at.s : 1
                radius: pop.bare ? (Theme.square ? 12 : QsStyle.panelRadius) * pop.fitScale : body.radius
                tintColor: Theme.glassTintColor
                dark: Theme.glassDark
                tint: pop.glassNeutral ? 0 : Dock.glassPopTint
                adaptive: pop.glassNeutral ? 0 : 0.6
                liquid: pop.glassNeutral ? 0 : 1
                rim: pop.glassNeutral ? 0 : 0.45 * Dock.glassEdge
                grain: pop.glassNeutral ? 0 : 0.0045
                saturation: pop.glassNeutral ? 1 : 1.25
            }
        }

        // Content is laid out at 1x and scaled as a whole, so every widget gets sizing for free.
        Item {
            id: inner
            width: pop.panelWidth
            height: pop.panelHeight
            scale: pop.fitScale
            transformOrigin: Item.TopLeft
        }
    }
}
