import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import "core"

ShellRoot {
    id: root
    // Never hot-reload on file edits: tearing the dock down while one of its popups is mapped crashes
    // Hyprland 0.55.4. Restart explicitly (after `ipc call dock closeAll`) instead.
    settings.watchFiles: false
    readonly property var cfg: Dock.cfg            // live view of config/dock.json
    property var items: ({})                      // id -> loaded widget instance (for IPC)
    function widget(id) { return items[id] || Quick.hostedItem(id); }      // on the bar, or behind a quick settings tile
    // Always run the StatusNotifier host/watcher, even when the `tray` widget isn't on the dock. Apps (and
    // scripts such as app toggles) look tray icons up through org.kde.StatusNotifierWatcher, which
    // otherwise has no owner when no other bar provides a tray.
    readonly property int trayHost: SystemTray.items.values.length
    // Instantiate the quick-tile singleton at startup: it owns the shared tile state and the Quick Share / Proton Pass focus hooks
    readonly property int quickInit: Quick.ids.length
    // Start the notification history listener at startup so it collects even before the bell is clicked
    readonly property int notifInit: Notifs.items.length

    // "widgets" is a flat list: ids, "|" (segment break) and "@left" / "@center" / "@right" (start of a zone).
    // Compact layout: one centred dock, markers act like breaks. Sections layout: full-width bar with
    // left / centre / right zones. Only rebuilt when the list or layout really changes, so saving other
    // settings never tears down and recreates every widget.
    readonly property bool sections: cfg.layout === "sections"
    property var zones: ({ left: [], center: [], right: [] })   // zone -> array of segments (arrays of ids)
    property var segsAll: []                                     // all segments in order (compact layout)
    property string _key: ""
    readonly property real segGap: Dock.style === "bar" ? Theme.gap * 2 + 1 : Dock.segSpacing
    function rebuild() {
        const list = cfg.widgets || [];
        const key = JSON.stringify(list);
        if (key === _key) return;
        _key = key;
        const z = { left: [[]], center: [[]], right: [[]] };
        const all = [[]];
        const last = a => a[a.length - 1];
        let zone = "left";                                       // items before any marker
        list.forEach(id => {
            if (id === "@left" || id === "@center" || id === "@right") {
                zone = id.slice(1);
                if (last(z[zone]).length) z[zone].push([]);
                if (last(all).length) all.push([]);
            } else if (id === "|") {
                if (last(z[zone]).length) z[zone].push([]);
                if (last(all).length) all.push([]);
            } else { last(z[zone]).push(id); last(all).push(id); }
        });
        const clean = arr => arr.filter(g => g.length > 0);
        zones = { left: clean(z.left), center: clean(z.center), right: clean(z.right) };
        segsAll = clean(all);
    }
    onCfgChanged: { checkMonitor(); rebuild(); }
    Component.onCompleted: { checkMonitor(); rebuild(); }

    // One segment: optional background, divider, and its widgets.
    Component {
        id: segComp
        Item {
            id: seg
            required property var modelData      // array of widget ids
            required property int index
            width: segRow.implicitWidth + (Dock.style === "segments" ? 2 * Theme.gap : 0)
            height: Theme.tileHeight + 2 * Theme.gap

            Loader {      // segment background on a glass bar ("segments" style only; shows once the glass is ready)
                anchors.fill: parent
                active: Dock.glass && Dock.style === "segments"
                sourceComponent: BarGlass { radius: Theme.dockRadius }
            }
            Rectangle {   // segment background ("segments" style only)
                anchors.fill: parent
                visible: Dock.style === "segments" && !(QsWindow.window && QsWindow.window.glassReady === true)
                radius: Theme.dockRadius
                color: Theme.dockFill
                border.width: 1; border.color: Theme.hairline
            }
            Rectangle {   // divider between segments in "bar" style
                visible: Dock.style === "bar" && seg.index > 0
                // exactly one DEVICE pixel wide at any bar scale: a shape thinner than a pixel is only drawn when it
                // happens to cover a pixel centre, so at scale 0.8 a 1 px line could vanish whenever the centred row shifted
                width: 1 / (QsWindow.window && QsWindow.window.uiScale ? QsWindow.window.uiScale : Dock.uiScale); height: 28; color: Theme.hairlineHover
                x: -(root.segGap + width) / 2
                anchors.verticalCenter: parent.verticalCenter
            }
            Row {
                id: segRow
                anchors.centerIn: parent
                spacing: Theme.gap
                Repeater {
                    model: seg.modelData
                    // Widget contract: widgets/<id>/Widget.qml (or ~/.config/quickdock/widgets/<id>/, see core/UserWidgets.qml), root type = Tile
                    delegate: Loader {
                        required property string modelData
                        source: UserWidgets.settled ? UserWidgets.source(modelData.split(":")[0]) : ""
                        // `config` follows dock.json live (settings window), but is only re-assigned when THIS widget's
                        // block really changed, so saving another widget's settings does not poke every widget
                        readonly property string cfgJson: JSON.stringify((root.cfg.widgetConfig || {})[modelData] || {})
                        onCfgJsonChanged: if (item) item.config = JSON.parse(cfgJson)
                        onLoaded: {
                            item.instanceId = modelData;
                            item.config = JSON.parse(cfgJson);
                            root.items[modelData] = item;
                        }
                        Component.onDestruction: if (item && root.items[modelData] === item) delete root.items[modelData]
                        onStatusChanged: if (status === Loader.Error) console.warn("widget failed:", modelData)
                    }
                }
            }
        }
    }

    // The settings window. A Quickshell window that was closed once cannot be shown again, so it lives in a
    // LazyLoader: opening activates it (fresh window), closing destroys it (next open creates a new one).
    property string setPage: "general"
    property string setFocus: ""
    LazyLoader { id: setLoader; active: false
        Settings { visible: true; onVisibleChanged: if (!visible) setClose.restart()
            Component.onCompleted: go(root.setPage, root.setFocus) } }
    Timer { id: setClose; interval: 50; onTriggered: setLoader.active = false }
    Connections { target: Dock
        function onOpenSettings(page, focus) {
            root.setPage = page || "general"; root.setFocus = focus || "";
            if (setLoader.active && setLoader.item) setLoader.item.go(root.setPage, root.setFocus);
            else setLoader.active = true;
        } }

    // quickshell -p ~/quickdock ipc call dock toggle weather   (handy for testing popovers)
    IpcHandler {
        target: "dock"
        function toggle(id: string): void {
            const it = root.widget(id);
            if (it && it.toggle) it.toggle();
        }
        // open the settings window: ... ipc call dock config [general|bar|quick|theme|extensions|accounts|<widget id>]
        function config(page: string): void {
            const pages = ["general", "bar", "quick", "qs", "theme", "extensions", "accounts"];
            if (!page || pages.indexOf(page) >= 0) Dock.openSettings(page || "general", "");
            else Dock.openSettings("extensions", page);            // a widget id: its settings on the Extensions page
        }
        // the settings window on the Bar / Quick settings page (the old builder commands)
        function builder(): void { Dock.openSettings("bar", ""); }
        function qsbuilder(): void { Dock.openSettings("quick", ""); }
        // close every popup (dropdowns, tooltips, menus) -- run this, wait ~1 s, THEN restart the dock
        function closeAll(): void { Dock.closeAll(); }
        // run a widget's own test/quick action: ... ipc call dock action quicksettings out
        function action(id: string, arg: string): void {
            const it = root.widget(id);
            if (it && it.action) it.action(arg);
        }
        // a widget's own settings action (e.g. the Home entity picker): ... ipc call dock settings home
        function settings(id: string): void {
            const it = root.widget(id);
            if (it && it.openSettings) it.openSettings();
        }
    }

    // The chosen monitor is not connected (an undocked laptop): the first screen shows the bar instead. Follows a plugged
    // or unplugged monitor after a moment, with the dropdowns closed first (Hyprland 0.55 can crash if a bar goes away
    // under an open one).
    property bool monitorGone: false
    function checkMonitor() { monitorGone = !!cfg.monitor && !Quickshell.screens.some(s => s.name === cfg.monitor); }
    Connections { target: Quickshell; function onScreensChanged() { Dock.closeAll(); monitorTimer.restart(); } }
    Timer { id: monitorTimer; interval: 600; onTriggered: root.checkMonitor() }

    Variants {
        model: Quickshell.screens   // windows are never rebuilt on config changes; `visible` selects the monitor
        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            visible: !root.cfg.monitor || modelData.name === root.cfg.monitor
                || (root.monitorGone && modelData === Quickshell.screens[0])
            anchors.bottom: !Dock.atTop
            anchors.top: Dock.atTop
            anchors.left: root.sections          // sections layout stretches across the screen
            anchors.right: root.sections
            margins.left: root.sections && !Dock.fullWidth ? Dock.sideMargin : 0
            margins.right: root.sections && !Dock.fullWidth ? Dock.sideMargin : 0
            margins.bottom: Dock.atTop ? 0 : Dock.edgeMargin
            margins.top: Dock.atTop ? Dock.edgeMargin : 0
            // reserveSpace: true keeps windows from sitting under the dock (like a bar).
            // The layer-shell margin is added by the compositor, so the zone is just the height.
            exclusiveZone: root.cfg.reserveSpace ? implicitHeight + Dock.appGap : 0     // appGap: space left before app windows
            color: "transparent"

            readonly property real uiScale: (root.cfg, Dock.scaleFor(modelData.name))
            readonly property real dropScale: (root.cfg, Dock.dropScaleFor(modelData.name))
            readonly property int popGap: (root.cfg, Dock.popGapFor(modelData.name))

            readonly property real contentW: row.implicitWidth + (Dock.style === "bar" ? 2 * Theme.gap : 0)
            property real animW: contentW
            Behavior on animW { NumberAnimation { duration: Theme.medium; easing.type: Easing.OutCubic } }

            implicitWidth: (Dock.fullWidth || root.sections) ? modelData.width : Math.ceil(animW * win.uiScale)
            implicitHeight: Math.ceil((Theme.tileHeight + 2 * Theme.gap) * win.uiScale)
            WlrLayershell.namespace: "quickdock"
            WlrLayershell.layer: WlrLayer.Top

            // Glass: the bar's shapes (BarGlass) bend a blurred crop of the wallpaper behind the bar. Turning it on or
            // off only creates or drops the glass objects (Loaders); the bar is not rebuilt.
            // Where this bar sits on its screen, in screen pixels (a Wayland client is not told its position): worked
            // out from the layer anchors and margins (Hyprland rounds a centred half pixel up), plus `placeFix`, what
            // `hyprctl layers` says on top of that, since another bar's exclusive zone or `addreserved` moves the dock.
            // An offset rather than a position, so it stays right while a compact bar's width animates.
            function placeAt(w, h) {
                const x = root.sections ? (Dock.fullWidth ? 0 : Dock.sideMargin)
                    : Math.round((modelData.width - w) / 2);
                return Qt.point(x, Dock.atTop ? Dock.edgeMargin : modelData.height - h - Dock.edgeMargin);
            }
            property point placeFix: Qt.point(0, 0)
            readonly property real scrX: placeAt(width, height).x + placeFix.x
            readonly property real scrY: placeAt(width, height).y + placeFix.y
            readonly property GlassBackdrop barBackdrop: backdropLoader.item
            property bool backdropBusy: false
            Connections {
                target: win.barBackdrop
                function onBusyChanged() { win.backdropBusy = win.barBackdrop.busy; }
            }
            readonly property bool glassReady: Dock.glass && !!barBackdrop && barBackdrop.ready
            // QUICKDOCK_GLASS_NEUTRAL=1 (VM tests only): glass without tint, blur, refraction or rim, which must be
            // invisible
            readonly property bool glassNeutral: Quickshell.env("QUICKDOCK_GLASS_NEUTRAL") === "1"
            // Screen position and scale of `item`'s top-left corner, for a BarGlass in this window. It reads every
            // ancestor's geometry and scale, so a binding that calls it follows layout changes and the hover lift.
            function glassAt(item) {
                let s = 1;
                for (let p = item; p; p = p.parent) {
                    s *= p.scale;
                    void (p.x + p.y + p.width + p.height);
                }
                const m = item.mapToItem(null, 0, 0);
                return { x: scrX + m.x, y: scrY + m.y, s: s };
            }
            // Nothing is created or loaded while glass is off or this screen shows no bar. Live glass: kept a moment
            // longer, until its window captures have let go (busy).
            Loader {
                id: backdropLoader
                active: (Dock.glass && win.visible) || win.backdropBusy
                sourceComponent: GlassBackdrop {
                    screen: win.modelData
                    mode: Dock.liveGlass ? "live" : "wallpaper"
                    shown: Dock.glass && win.visible
                    name: "bar " + win.modelData.name
                    liveFps: 5
                    wallpaper: Dock.wallpaperFor(win.modelData.name)
                    // the whole strip along the bar, so a compact bar that grows or shrinks keeps the same texture
                    region: Qt.rect(0, win.scrY, win.modelData.width, win.height)
                    blur: win.glassNeutral ? 0 : 22
                }
            }

            // Ask Hyprland where the bar really is (while glass is on): on start, when anything that places the bar
            // changes, and when a layer opens or closes or the monitors change. Debounced, as a compact bar's width
            // animates.
            readonly property string placeKey: [Dock.glass, visible, width, height, win.uiScale, Dock.position, Dock.edgeMargin,
                Dock.sideMargin, Dock.fullWidth, root.sections].join()
            onPlaceKeyChanged: if (Dock.glass) placeTimer.restart()
            Connections {
                target: Hyprland
                enabled: Dock.glass && win.visible
                function onRawEvent(event) {
                    if (["openlayer", "closelayer", "monitoradded", "monitorremoved", "configreloaded"]
                            .indexOf(event.name) >= 0) placeTimer.restart();
                }
            }
            Timer {
                id: placeTimer
                interval: 200
                onTriggered: {
                    if (!Dock.glass || !win.visible) return;
                    if (placeProc.running) restart();
                    else placeProc.running = true;
                }
            }
            Process {
                id: placeProc
                command: ["hyprctl", "layers", "-j"]
                stdout: StdioCollector { onStreamFinished: win.readPlace(text) }
            }
            // `hyprctl layers -j`: { <monitor>: { levels: { <n>: [ { namespace, x, y, w, h }, ... ] } } }, positions in
            // global layout pixels. Picks this bar by namespace on its monitor, preferring the one of its own size.
            function readPlace(text) {
                let mon = null;
                try { mon = JSON.parse(text)[modelData.name]; } catch (e) { return; }
                if (!mon || !mon.levels) return;
                let best = null;
                for (const k in mon.levels) {
                    for (const l of mon.levels[k]) {
                        if (l.namespace !== "quickdock") continue;
                        if (!best || (l.w === Math.round(width) && l.h === Math.round(height))) best = l;
                    }
                }
                if (!best) return;
                const c = placeAt(best.w, best.h);
                placeFix = Qt.point(best.x - modelData.x - c.x, best.y - modelData.y - c.y);
            }

            // Everything is laid out at 1x inside `holder`, then scaled as one piece.
            Item {
                id: holder
                anchors.centerIn: parent
                width: (Dock.fullWidth || root.sections) ? win.width / win.uiScale : win.animW
                height: Theme.tileHeight + 2 * Theme.gap
                scale: win.uiScale

                Loader {      // the "bar" style background on a glass bar (shows once the glass is ready)
                    anchors.fill: parent
                    active: Dock.glass && Dock.style === "bar"
                    sourceComponent: BarGlass { radius: dock.radius }
                }
                Rectangle {
                    id: dock
                    anchors.fill: parent
                    // "bar" = one shared background; "segments"/"pills" draw their own backgrounds below
                    color: Dock.style === "bar" && !win.glassReady ? Theme.dockFill : "transparent"
                    radius: Dock.fullWidth && Dock.style === "bar" ? 0 : Theme.dockRadius
                    border.width: Dock.style === "bar" && !win.glassReady ? 1 : 0
                    border.color: Theme.hairline

                    Row {   // compact layout: everything in one centred row
                        id: row
                        anchors.centerIn: parent
                        spacing: root.segGap
                        // widgets exist only on a shown bar: a hidden one (another monitor) would poll and spend memory for nothing
                        Repeater { model: root.sections || !win.visible ? [] : root.segsAll; delegate: segComp }
                    }
                    // sections layout: left / centre / right zones
                    Row {
                        id: leftRow
                        anchors.left: parent.left
                        anchors.leftMargin: Dock.style === "bar" ? Theme.gap : 0
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.segGap
                        Repeater { model: root.sections && win.visible ? root.zones.left : []; delegate: segComp }
                    }
                    Row {
                        id: centerRow
                        anchors.centerIn: parent
                        spacing: root.segGap
                        Repeater { model: root.sections && win.visible ? root.zones.center : []; delegate: segComp }
                    }
                    Row {
                        id: rightRow
                        anchors.right: parent.right
                        anchors.rightMargin: Dock.style === "bar" ? Theme.gap : 0
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.segGap
                        Repeater { model: root.sections && win.visible ? root.zones.right : []; delegate: segComp }
                    }
                }
            }
        }
    }
}
