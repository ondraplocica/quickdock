import QtQuick
import Quickshell
import "scales.js" as Scales

// Settings -> General: where the dock sits and how the bar and dropdowns look. Every change saves immediately.
Item {
    id: pg
    property var host: null
    // the Live glass row shows only where live glass can run; with it off, nothing else re-checks a runtime change
    Component.onCompleted: { Dock.checkLiveGlass(); refreshScreens(); }

    function save(patch) { Dock.save(patch); }
    // the sides used to follow the edge gap; pin them the first time the edge changes so the two stay independent
    function setEdge(v) { save(Dock.cfg.sideMargin === undefined ? { margin: v, sideMargin: Dock.sideMargin } : { margin: v }); }
    function round2(v) { return Math.round(v * 100) / 100; }

    // Split the current segments into left / centre / right zones (first segment left, latter half right).
    function toSections() {
        const list = (Dock.cfg.widgets || []).filter(x => x[0] !== "@");
        const segs = [[]];
        list.forEach(id => { if (id === "|") segs.push([]); else segs[segs.length - 1].push(id); });
        const S = segs.filter(a => a.length), n = S.length;
        const join = arr => arr.reduce((acc, g, i) => acc.concat(i ? ["|"] : [], g), []);
        let L = [], C = S, R = [];
        if (n >= 3) { L = S.slice(0, 1); R = S.slice(Math.ceil((n + 1) / 2)); C = S.slice(1, Math.ceil((n + 1) / 2)); }
        else if (n === 2) { L = S.slice(0, 1); C = []; R = S.slice(1); }
        return ["@left"].concat(join(L), ["@center"], join(C), ["@right"], join(R));
    }
    function hasMarkers() { return (Dock.cfg.widgets || []).some(x => x[0] === "@"); }

    // [-] value [+]
    component Step: Row {
        id: stp
        property string valueText: ""
        property bool dim: false
        signal minus()
        signal plus()
        spacing: 8
        IconButton { width: 30; height: 30; radius: 15; icon: "remove"; onClicked: stp.minus() }
        Text { anchors.verticalCenter: parent.verticalCenter; width: 56; horizontalAlignment: Text.AlignHCenter
            text: stp.valueText; color: stp.dim ? Theme.textDim : Theme.text; font.family: Theme.font; font.pixelSize: 13; font.features: { "tnum": 1 } }
        IconButton { width: 30; height: 30; radius: 15; icon: "add"; onClicked: stp.plus() }
    }
    property var screenRows: []
    property string _screenKey: ""
    function refreshScreens() {
        const list = Scales.screenList(
            Array.prototype.map.call(Quickshell.screens, s => ({ name: s.name, width: s.width, height: s.height })),
            Dock.cfg);
        const key = JSON.stringify(list);
        if (key === _screenKey) return;
        _screenKey = key;
        screenRows = list;
    }
    Connections { target: Quickshell; function onScreensChanged() { pg.refreshScreens(); } }
    Connections { target: Dock; function onCfgChanged() { pg.refreshScreens(); } }

    Flickable {
        id: fl
        anchors.fill: parent
        contentHeight: body.implicitHeight + 48
        clip: true; boundsBehavior: Flickable.StopAtBounds
        Column {
            id: body
            x: 28; y: 24; width: fl.width - 56
            spacing: 16

            Text { text: "General"; color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }

            SetCard {
                width: parent.width; title: "Placement"
                SetRow { label: "Monitor"
                    Segmented { itemWidth: 96; current: Dock.cfg.monitor || ""
                        options: [{ l: "All", v: "", i: "desktop_windows" }].concat(Quickshell.screens.map(s => ({ l: s.name, v: s.name })))
                        onPicked: v => Dock.saveSafely({ monitor: v }) } }   // widgets move bars: close dropdowns first
                SetRow { label: "Position"
                    Segmented { itemWidth: 96; current: Dock.position
                        options: [ { l: "Top", v: "top", i: "vertical_align_top" }, { l: "Bottom", v: "bottom", i: "vertical_align_bottom" } ]
                        onPicked: v => pg.save({ position: v }) } }
                SetRow { label: "Width"
                    Segmented { itemWidth: 110; current: Dock.fullWidth ? "full" : "fit"
                        options: [ { l: "Fit", v: "fit", i: "pill" }, { l: "Full width", v: "full", i: "width_full" } ]
                        onPicked: v => pg.save({ fullWidth: v === "full" }) } }
                SetRow { label: Dock.atTop ? "Top distance" : "Bottom distance"
                    Step { valueText: Dock.edgeMargin + " px"
                        onMinus: pg.setEdge(Math.max(0, Dock.edgeMargin - 2))
                        onPlus: pg.setEdge(Math.min(80, Dock.edgeMargin + 2)) } }
                SetRow { label: "Side distance"; visible: Dock.hasSides
                    Step { valueText: Dock.sideMargin + " px"
                        onMinus: pg.save({ sideMargin: Math.max(0, Dock.sideMargin - 2) })
                        onPlus: pg.save({ sideMargin: Math.min(400, Dock.sideMargin + 2) }) } }
                SetRow { label: "Reserve space"
                    Toggle { checked: !!Dock.cfg.reserveSpace; onToggled: v => pg.save({ reserveSpace: v }) } }
                SetRow { label: "Window distance"; visible: !!Dock.cfg.reserveSpace
                    Step { valueText: Dock.appGap + " px"
                        onMinus: pg.save({ appGap: Math.max(0, Dock.appGap - 2) })
                        onPlus: pg.save({ appGap: Math.min(200, Dock.appGap + 2) }) } }
            }

            SetCard {
                width: parent.width; title: "Bar"
                SetRow { label: "Layout"
                    Segmented { itemWidth: 164; current: Dock.cfg.layout === "sections" ? "sections" : "compact"
                        options: [ { l: "Compact", v: "compact", i: "pill" }, { l: "Left / centre / right", v: "sections", i: "view_week" } ]
                        onPicked: v => {
                            if (v === "sections" && !pg.hasMarkers()) Dock.saveSafely({ layout: v, widgets: pg.toSections() });
                            else Dock.saveSafely({ layout: v });
                        } } }
                SetRow { label: "Style"
                    Segmented { itemWidth: 110; current: Dock.style
                        options: [ { l: "Bar", v: "bar", i: "dock_to_bottom" }, { l: "Segments", v: "segments", i: "view_agenda" }, { l: "Pills", v: "pills", i: "pill" } ]
                        onPicked: v => pg.save({ style: v }) } }
                SetRow { label: "Corners"; visible: !Themes.square       // the theme sets square corners
                    Segmented { itemWidth: 110; current: Dock.square ? "square" : "round"
                        options: [ { l: "Rounded", v: "round", i: "rounded_corner" }, { l: "Square", v: "square", i: "crop_square" } ]
                        onPicked: v => pg.save({ squareCorners: v === "square" }) } }
                SetRow { label: "Bar scale"
                    Step { valueText: Math.round(Dock.uiScale * 100) + "%"
                        onMinus: pg.save({ scale: Math.max(0.5, pg.round2(Dock.uiScale - 0.05)) })
                        onPlus: pg.save({ scale: Math.min(1.6, pg.round2(Dock.uiScale + 0.05)) }) } }
                // with Glass on the glass tint (Theme page) replaces opacity, which stays as it was for when Glass goes off
                SetRow { label: "Bar opacity"; visible: !Dock.glass
                    Step { valueText: Math.round(Dock.barOpacity * 100) + "%"
                        onMinus: pg.save({ opacity: Math.max(0.1, pg.round2(Dock.barOpacity - 0.05)) })
                        onPlus: pg.save({ opacity: Math.min(1, pg.round2(Dock.barOpacity + 0.05)) }) } }
                SetRow { label: "Segment spacing"
                    Step { valueText: Dock.segSpacing + " px"
                        onMinus: pg.save({ spacing: Math.max(0, Dock.segSpacing - 2) })
                        onPlus: pg.save({ spacing: Math.min(40, Dock.segSpacing + 2) }) } }
            }

            SetCard {
                width: parent.width; title: "Dropdowns"
                SetRow { label: "Dropdown scale"
                    Step { valueText: Math.round(Dock.dropScale * 100) + "%"
                        onMinus: pg.save({ dropdownScale: Math.max(0.5, pg.round2(Dock.dropScale - 0.05)) })
                        onPlus: pg.save({ dropdownScale: Math.min(1.8, pg.round2(Dock.dropScale + 0.05)) }) } }
                // likewise for `panelOpacity`
                SetRow { label: "Dropdown opacity"; visible: !Dock.glass
                    Step { valueText: Math.round(QsStyle.alpha * 100) + "%"
                        onMinus: pg.save({ panelOpacity: Math.max(0.30, pg.round2(QsStyle.alpha - 0.05)) })
                        onPlus: pg.save({ panelOpacity: Math.min(1.0, pg.round2(QsStyle.alpha + 0.05)) }) } }
            }

            SetCard {
                width: parent.width; title: "Size per screen"; visible: pg.screenRows.length > 0
                Repeater {
                    model: pg.screenRows
                    delegate: SetRow {
                        id: sr
                        required property var modelData
                        readonly property string sname: modelData.name
                        readonly property bool barCustom: Scales.hasOverride(Dock.cfg, sname, "scale")
                        readonly property bool dropCustom: Scales.hasOverride(Dock.cfg, sname, "dropdownScale")
                        readonly property bool anyCustom: barCustom || dropCustom
                        readonly property real barScale: Scales.scaleFor(Dock.cfg, sname)
                        readonly property real dropScale: Scales.dropScaleFor(Dock.cfg, sname)
                        label: modelData.connected
                            ? (sname + "  (" + modelData.width + "×" + modelData.height + ")")
                            : (sname + "  (disconnected)")
                        Row {
                            spacing: 16
                            Row { spacing: 8
                                Text { anchors.verticalCenter: parent.verticalCenter; text: "Bar"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                                Step {
                                    valueText: Math.round(sr.barScale * 100) + "%"
                                    dim: !sr.barCustom
                                    onMinus: Dock.saveScreen(sr.sname, { scale: Math.max(0.5, pg.round2(sr.barScale - 0.05)) })
                                    onPlus: Dock.saveScreen(sr.sname, { scale: Math.min(1.6, pg.round2(sr.barScale + 0.05)) })
                                }
                            }
                            Row { spacing: 8
                                Text { anchors.verticalCenter: parent.verticalCenter; text: "Dropdowns"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                                Step {
                                    valueText: Math.round(sr.dropScale * 100) + "%"
                                    dim: !sr.dropCustom
                                    onMinus: Dock.saveScreen(sr.sname, { dropdownScale: Math.max(0.5, pg.round2(sr.dropScale - 0.05)) })
                                    onPlus: Dock.saveScreen(sr.sname, { dropdownScale: Math.min(1.8, pg.round2(sr.dropScale + 0.05)) })
                                }
                            }
                            IconButton {
                                width: 30; height: 30; radius: 15; icon: "restart_alt"
                                enabled: sr.anyCustom; opacity: sr.anyCustom ? 1 : 0.25
                                onClicked: Dock.saveScreen(sr.sname, { scale: null, dropdownScale: null })
                            }
                        }
                    }
                }
            }

            SetCard {
                width: parent.width; title: "Config"
                SetRow { label: Dock.userConfig ? "config/dock.json" : "config/dock.default.json"
                    Row { spacing: 8
                        PillButton { small: true; icon: "description"; text: "Open"; enabled: Dock.userConfig     // never hand-edit the tracked defaults
                            onClicked: Dock.launch(["xdg-open", Dock.configPath]) }
                        PillButton { small: true; icon: "folder_open"; text: "Folder"
                            onClicked: Dock.launch(["xdg-open", Dock.repoDir + "/config"]) } } }
            }
        }
    }
}
