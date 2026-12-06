import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import "core"

ShellRoot {
    id: root
    // Never hot-reload on file edits: tearing the dock down while one of its popups is mapped crashes
    // Hyprland 0.55.4. Restart explicitly (after `ipc call dock closeAll`) instead.
    settings.watchFiles: false
    readonly property var cfg: Dock.cfg            // live view of config/dock.json
    property var items: ({})                      // id -> loaded widget instance (for IPC)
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
    onCfgChanged: rebuild()
    Component.onCompleted: rebuild()

    // One segment: optional background, divider, and its widgets.
    Component {
        id: segComp
        Item {
            id: seg
            required property var modelData      // array of widget ids
            required property int index
            width: segRow.implicitWidth + (Dock.style === "segments" ? 2 * Theme.gap : 0)
            height: Theme.tileHeight + 2 * Theme.gap

            BarGlass {    // segment background on a glass bar ("segments" style only)
                anchors.fill: parent
                visible: Dock.style === "segments" && barReady
                radius: Theme.dockRadius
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
                width: 1 / Dock.uiScale; height: 28; color: Theme.hairlineHover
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
            const it = root.items[id];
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
            const it = root.items[id];
            if (it && it.action) it.action(arg);
        }
        // a widget's own settings action (e.g. the Home entity picker): ... ipc call dock settings home
        function settings(id: string): void {
            const it = root.items[id];
            if (it && it.openSettings) it.openSettings();
        }
    }

    Variants {
        model: Quickshell.screens   // windows are never rebuilt on config changes; `visible` selects the monitor
        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            visible: !root.cfg.monitor || modelData.name === root.cfg.monitor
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

            readonly property real contentW: row.implicitWidth + (Dock.style === "bar" ? 2 * Theme.gap : 0)
            property real animW: contentW
            Behavior on animW { NumberAnimation { duration: Theme.medium; easing.type: Easing.OutCubic } }

            implicitWidth: (Dock.fullWidth || root.sections) ? modelData.width : Math.ceil(animW * Dock.uiScale)
            implicitHeight: Math.ceil((Theme.tileHeight + 2 * Theme.gap) * Dock.uiScale)
            WlrLayershell.namespace: "quickdock"
            WlrLayershell.layer: WlrLayer.Top

            // Glass: the bar's shapes (BarGlass) bend a blurred crop of the wallpaper behind the bar. Turning it on or
            // off only switches what is drawn; the bar is not rebuilt.
            // Where Hyprland puts this bar, in screen pixels, from the layer anchors and margins (a Wayland client is
            // not told its position; Hyprland rounds a centred half pixel up). Assumes no other layer's exclusive zone
            // on this edge moves the bar.
            readonly property real scrX: root.sections ? (Dock.fullWidth ? 0 : Dock.sideMargin)
                : Math.round((modelData.width - width) / 2)
            readonly property real scrY: Dock.atTop ? Dock.edgeMargin : modelData.height - height - Dock.edgeMargin
            readonly property alias barBackdrop: backdrop
            readonly property bool glassReady: Dock.glass && backdrop.ready
            // GLASS_NEUTRAL=1 (VM tests only): glass without tint, blur, refraction or rim, which must be invisible
            readonly property bool glassNeutral: Quickshell.env("GLASS_NEUTRAL") === "1"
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
            GlassBackdrop {
                id: backdrop
                screen: win.modelData
                mode: Dock.glassLive ? "live" : "wallpaper"
                // nothing is loaded while glass is off or this screen shows no bar
                wallpaper: Dock.glass && win.visible ? Dock.wallpaperFor(win.modelData.name) : ""
                // the whole strip along the bar, so a compact bar that grows or shrinks keeps the same texture
                region: Qt.rect(0, win.scrY, win.modelData.width, win.height)
                blur: win.glassNeutral ? 0 : 22
            }

            // Everything is laid out at 1x inside `holder`, then scaled as one piece.
            Item {
                id: holder
                anchors.centerIn: parent
                width: (Dock.fullWidth || root.sections) ? win.width / Dock.uiScale : win.animW
                height: Theme.tileHeight + 2 * Theme.gap
                scale: Dock.uiScale

                BarGlass {
                    anchors.fill: parent
                    visible: Dock.style === "bar" && barReady
                    radius: dock.radius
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
                        Repeater { model: root.sections ? [] : root.segsAll; delegate: segComp }
                    }
                    // sections layout: left / centre / right zones
                    Row {
                        id: leftRow
                        anchors.left: parent.left
                        anchors.leftMargin: Dock.style === "bar" ? Theme.gap : 0
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.segGap
                        Repeater { model: root.sections ? root.zones.left : []; delegate: segComp }
                    }
                    Row {
                        id: centerRow
                        anchors.centerIn: parent
                        spacing: root.segGap
                        Repeater { model: root.sections ? root.zones.center : []; delegate: segComp }
                    }
                    Row {
                        id: rightRow
                        anchors.right: parent.right
                        anchors.rightMargin: Dock.style === "bar" ? Theme.gap : 0
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.segGap
                        Repeater { model: root.sections ? root.zones.right : []; delegate: segComp }
                    }
                }
            }
        }
    }
}
