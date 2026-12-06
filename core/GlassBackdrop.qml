import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "glass"
import "glass/CaptureGate.js" as Gate

// The live layer (the window list and its captures, the pause on failing captures) is adapted from MacShell
// (https://github.com/0-ss/MacShell), MIT License, Copyright (c) 2026 Rickky; licence text in glass/SafeCapture.qml.
//
// The blurred picture of what is behind the glass in one window. Put one in each window that has glass; every
// GlassPanel in that window samples this texture at its own offset, so the costly blur runs once per window.
//   wallpaper: the wallpaper image, laid out as the wallpaper layer shows it (crop to cover the screen)
//   snapshot:  one screen capture, taken on capture() (dropdowns, which float over windows)
//   live:      the wallpaper with the windows behind the glass drawn over it, each captured on its own at about
//              30 fps (see the live layer below). Never the whole screen: the glass would see itself. With
//              snapshotFirst (dropdowns) each opening starts on a snapshot, until every window behind has a frame.
// Only `region` plus a margin is kept (blur and refraction reach past the glass), clamped to the screen, so the
// textures stay small. All positions are screen (logical) pixels; the textures hold pxScale pixels per screen pixel.
Item {
    id: bd
    property ShellScreen screen: null
    property string mode: "wallpaper"
    property string wallpaper: ""
    property rect region: Qt.rect(0, 0, 0, 0)
    property real blur: 22
    // Live mode: whether anything that uses this backdrop is on screen. No window is captured while it is false.
    property bool shown: true
    // Live mode: capture() takes a screen snapshot that stands in until the live picture is warm (dropdowns).
    property bool snapshotFirst: false
    // for the QUICKDOCK_GLASS_DEBUG=1 log
    property string name: "glass"
    // Live mode: frames per second for windows under the region (the bar uses a low rate: it is looked at less, and
    // runs all the time). Windows only near the region (within `reach`) get 2 fps.
    property int liveFps: 30

    // While a new wallpaper loads, the old picture stays (retainWhileLoading), so the glass stays ready.
    readonly property bool wallReady: wall.status === Image.Ready || (wall.status === Image.Loading && wall.hadPicture)
    readonly property bool ready: mode === "snapshot" ? snapLoader.ready
        : mode === "live" && snapshotFirst ? snapLoader.ready || (liveTook && wallReady)
        : wallReady
    readonly property Item texture: blur > 0 ? blurred : sharp
    readonly property point origin: Qt.point(pic.x, pic.y)
    readonly property real pxScale: QsWindow.window && QsWindow.window.devicePixelRatio > 0
        ? QsWindow.window.devicePixelRatio : (screen ? screen.devicePixelRatio : 1)

    // true from capture() until its frame came or the capture stopped
    readonly property bool pending: snapLoader.pending

    signal captured()

    // Live mode: windows are being captured right now (shown, and no fullscreen window covers the dock).
    readonly property bool active: !!liveLoader.item && liveLoader.item.on
    // Live mode: how many window captures hold a source. 0 while nothing that uses this backdrop is visible.
    readonly property int captureCount: liveLoader.item ? liveLoader.item.holding : 0
    // Window captures are still letting go of their sources: the owner must not destroy this backdrop yet (a capture
    // destroyed with a frame in flight can crash the dock, see glass/SafeCapture.qml).
    readonly property bool busy: liveBusy
    // set by the live layer (a Loader whose `active` read its own item would loop)
    property bool liveBusy: false
    readonly property bool debug: Quickshell.env("QUICKDOCK_GLASS_DEBUG") === "1"
    onCaptureCountChanged: if (debug) console.info("glass captures: " + name + " " + captureCount)
    // snapshotFirst: the live picture took over from this opening's snapshot (the snapshot view is gone)
    property bool liveTook: false
    readonly property bool usesSnapshot: mode === "snapshot" || (mode === "live" && snapshotFirst)

    // Takes a new snapshot (snapshot mode, or live mode with snapshotFirst). `ready` goes false now and true once the
    // new frame is in; then captured() fires. A fresh ScreencopyView per call, because a reused one gives no sign that
    // a new frame arrived.
    // A view is never destroyed while its frame is pending: a call during that wait is served by the frame on its way
    // (it was asked for while nothing was shown).
    function capture() {
        snapLoader.dropOnSettle = false;
        liveTook = false;
        if (!usesSnapshot || !screen || snapLoader.pending) return;
        snapLoader.ready = false;
        snapLoader.pending = true;
        snapLoader.active = false;
        snapLoader.active = true;
    }

    // Drops the snapshot (a closed dropdown keeps no picture). A frame still on its way is dropped when it comes,
    // unless capture() is called before that.
    function release() {
        liveTook = false;
        if (snapLoader.pending) snapLoader.dropOnSettle = true;
        else snapLoader.drop();
    }

    readonly property real margin: 72
    readonly property real screenW: screen ? screen.width : 0
    readonly property real screenH: screen ? screen.height : 0
    readonly property rect area: region.width > 0 && region.height > 0 ? region : Qt.rect(0, 0, screenW, screenH)

    // A mode change drops the view, but only once a pending frame has come or the capture stopped.
    onModeChanged: {
        liveTook = false;
        if (!snapLoader.pending) snapLoader.drop();
    }

    // snapshotFirst: once the windows behind have frames, the live picture takes over and the snapshot view goes.
    // Without a wallpaper the snapshot stays for the whole opening.
    Timer {
        interval: 100
        repeat: true
        running: bd.mode === "live" && bd.snapshotFirst && snapLoader.ready && !bd.liveTook && bd.active
        onTriggered: {
            if (!bd.wallReady || !liveLoader.item || !liveLoader.item.warm()) return;
            bd.liveTook = true;
            Qt.callLater(bd.dropTaken);
        }
    }
    function dropTaken() {
        if (liveTook && !snapLoader.pending) snapLoader.drop();
    }

    // The picture, cropped to the area plus the margin. Not drawn itself (hideSource below); it only feeds the textures.
    Item {
        id: pic
        x: Math.max(0, Math.floor(bd.area.x - bd.margin))
        y: Math.max(0, Math.floor(bd.area.y - bd.margin))
        width: Math.max(1, Math.min(bd.screenW, Math.ceil(bd.area.x + bd.area.width + bd.margin)) - x)
        height: Math.max(1, Math.min(bd.screenH, Math.ceil(bd.area.y + bd.area.height + bd.margin)) - y)
        clip: true

        // Opaque base: the shader reads backdrop alpha as glass transparency, so a wallpaper with alpha must not
        // make the glass see-through.
        Rectangle { anchors.fill: parent; color: "black" }

        Image {
            id: wall
            x: -pic.x
            y: -pic.y
            width: bd.screenW
            height: bd.screenH
            visible: bd.mode !== "snapshot"
            source: bd.mode === "snapshot" || bd.wallpaper === "" ? ""
                : "file://" + bd.wallpaper.split("/").map(encodeURIComponent).join("/")
            sourceSize: Qt.size(Math.ceil(bd.screenW * bd.pxScale), Math.ceil(bd.screenH * bd.pxScale))
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            retainWhileLoading: true
            // A file that fails to load leaves `ready` false. Qt logs it once ("Cannot open ..."), so no log line here.
            property bool hadPicture: false
            onStatusChanged: {
                if (status === Image.Ready) hadPicture = true;
                else if (status === Image.Error || status === Image.Null) hadPicture = false;
            }
            onSourceChanged: if (source.toString() === "") hadPicture = false
        }

        // Live mode: one GlassCapture (glass/, from MacShell) per Hyprland window that is on this screen's active
        // (or special) workspace and overlaps the region, placed at the window's place on the screen, over the
        // wallpaper. Hyprland's window list is refreshed by polling (fast for a moment after something changed, twice
        // a second otherwise) and on its window events, and read when its answer lands. Frames are asked for at
        // liveFps, and only while `shown`; a dropdown capturing on the same screen stops the bar's frames.
        // A bad capture request ends the dock's Wayland connection, so: a new window is captured only once CaptureGate
        // admits it; a closing window stops asking for frames on Hyprland's closewindow event; small windows are never
        // captured (minSize); no frames are asked for while windows open and close (churn) or captures keep failing
        // (storm); a late timer waits one more event-loop pass (see the 30 fps timer); a capture lets go of its source
        // only after a grace period (SafeCapture), and an entry is removed only after that. Loaded while shown, and
        // after that until every capture let go (busy).
        Loader {
            id: liveLoader
            x: -pic.x
            y: -pic.y
            width: bd.screenW
            height: bd.screenH
            active: (bd.mode === "live" && bd.shown) || bd.liveBusy
            sourceComponent: Item {
                id: wins
                // wanted: live mode, shown, and somewhere to look
                readonly property bool polling: bd.mode === "live" && bd.shown && !!bd.screen
                    && bd.region.width > 0 && bd.region.height > 0
                // a fullscreen window on the active workspace covers the dock (Hyprland hides the top layer then)
                property bool covered: false
                readonly property bool on: polling && !covered
                // set one event later than the model changes, so the Loader never unloads this from inside its own
                // timer (the sweep below)
                property bool busy: false
                readonly property int entries: wm.count
                onEntriesChanged: Qt.callLater(updBusy)
                function updBusy() {
                    busy = wm.count > 0;
                    bd.liveBusy = busy;
                }
                property int holding: 0
                // addresses Hyprland announced as closing (closewindow); their captures stop asking for frames at once
                property var closing: ({})
                property bool hot: true
                property bool storm: false
                // windows are being laid out again (churnT), or a monitor came or went (monT): no frames, no new
                // captures
                property bool churn: false
                property bool monChange: false
                readonly property bool blocked: churn || storm || monChange
                // Live glass may have become unsafe since the last check (Dock.checkLiveGlass; `hyprctl keyword` sends
                // no event). Each time captures are about to run again (`on`, a dropdown on this screen closed, the end
                // of a pause) nothing is captured until an answer says it is still safe. After a pause an answer up to
                // 1 s old does, so windows opening and closing do not call hyprctl each time.
                property bool cleared: false
                readonly property bool paused: blocked || !cleared
                onBlockedChanged: recheck(false)
                function recheck(fresh) {
                    cleared = false;
                    if (!on || blocked) return;
                    if (!fresh && Date.now() - Dock.liveCheckedAt < 1000) cleared = Dock.liveGlass;
                    else Dock.checkLiveGlass();
                }
                Connections {
                    target: Dock
                    function onLiveChecked() { if (wins.on && !wins.blocked) wins.cleared = Dock.liveGlass; }
                }
                // a dropdown on this screen captured (the bar asked for no frames meanwhile)
                property bool dropWait: false
                readonly property int fastMs: Math.max(16, Math.round(1000 / Math.max(1, bd.liveFps)))
                readonly property int slowMs: 500
                // this is a dropdown backdrop: registered with CaptureGate while it captures, so the bar pauses
                readonly property string dropId: bd.snapshotFirst ? "d" + Math.random() : ""
                property string dropScreen: ""
                property real onSince: 0
                property int tick: 0
                property string lastKey: ""
                // How far past the region a window still counts as behind the glass. Small: a window that only comes
                // near the glass (the gap next to a bar that reserves space) is not worth capturing at 30 fps.
                readonly property real reach: 16
                // Smallest window that is captured. Hyprland gives a window squeezed by tiling (20 windows on one
                // screen) a size below its gaps, and its capture frame then reports a negative buffer size, on which
                // Quickshell 0.3.0 creates a buffer that kills the Wayland connection ("wl_shm_pool: error 1: Invalid
                // stride, w, h, or offset"). So small windows are never captured; they would not show anyway.
                readonly property real minSize: 32

                function norm(a) { return String(a).replace(/^0x/, ""); }

                function start() {
                    hot = true;
                    coolT.restart();
                    Hyprland.refreshMonitors();
                    Hyprland.refreshToplevels();
                }
                onPollingChanged: if (polling) start()
                onOnChanged: {
                    onSince = 0;
                    register();
                    recheck(true);
                }
                // warm() counts from the moment captures may start
                onClearedChanged: if (cleared && onSince === 0) onSince = Date.now()
                Component.onCompleted: {
                    if (polling) start();
                    register();
                    recheck(true);
                }
                Component.onDestruction: if (dropScreen !== "") Gate.setDrop(dropScreen, dropId, false)
                function register() {
                    if (dropId === "") return;
                    if (dropScreen !== "") Gate.setDrop(dropScreen, dropId, false);
                    dropScreen = on && bd.screen ? bd.screen.name : "";
                    if (dropScreen !== "") Gate.setDrop(dropScreen, dropId, true);
                }
                // Something in Hyprland's answer changed (lastIpcObject only notifies on a change): read it once
                // the answer is in. Also when the window list itself changes.
                property var revBox: ({ n: 0 })
                readonly property int ipcRev: {
                    if (!polling) return 0;
                    const ts = Hyprland.toplevels.values;
                    for (let i = 0; i < ts.length; i++) void ts[i].lastIpcObject;
                    const mon = bd.screen ? Hyprland.monitorFor(bd.screen) : null;
                    if (mon) void (mon.lastIpcObject && mon.activeWorkspace);
                    return ++revBox.n;
                }
                onIpcRevChanged: if (polling) Qt.callLater(sync)
                function relayout() {
                    churn = true;
                    churnT.restart();
                }

                // the picture is warm: every window behind has had a frame (or gave up), or a second went by
                function warm() {
                    if (onSince > 0 && Date.now() - onSince > 1000) return true;
                    for (let i = 0; i < rep.count; i++) {
                        const it = rep.itemAt(i);
                        if (it && it.visible && !it.cap.hasContent && !it.cap.keepValid && !it.cap.dead) return false;
                    }
                    return true;
                }

                function recount() {
                    let n = 0;
                    for (let i = 0; i < rep.count; i++) {
                        const it = rep.itemAt(i);
                        if (it && it.holds) n++;
                    }
                    holding = n;
                }

                // Hyprland's window list (lastIpcObject, from refreshToplevels) -> the model, in screen pixels.
                function sync() {
                    const mon = bd.screen ? Hyprland.monitorFor(bd.screen) : null;
                    if (!polling || !mon) return;
                    const mo = mon.lastIpcObject || {};
                    const activeWs = mon.activeWorkspace ? mon.activeWorkspace.id : -999;
                    const wsIds = [activeWs];
                    if (mo.specialWorkspace && mo.specialWorkspace.id) wsIds.push(mo.specialWorkspace.id);
                    const r = bd.region;
                    const x0 = r.x - reach, y0 = r.y - reach, x1 = r.x + r.width + reach, y1 = r.y + r.height + reach;
                    const ts = Hyprland.toplevels.values;
                    const want = {}, alive = {};
                    let cov = false, key = "";
                    for (let i = 0; i < ts.length; i++) {
                        const a = norm(ts[i].address);
                        alive[a] = true;
                        Gate.seen(a);
                        const o = ts[i].lastIpcObject;
                        if (!o || !o.at || !o.size || !o.workspace || closing[a] === true) continue;
                        if (o.mapped === false || o.hidden === true || o.monitor !== mon.id) continue;
                        if (wsIds.indexOf(o.workspace.id) < 0) continue;
                        if (o.workspace.id === activeWs && (o.fullscreen & 2)) cov = true;
                        const x = o.at[0] - bd.screen.x, y = o.at[1] - bd.screen.y, w = o.size[0], h = o.size[1];
                        if (w < minSize || h < minSize) continue;
                        if (x + w <= x0 || x >= x1 || y + h <= y0 || y >= y1) continue;
                        const z = o.fullscreen ? 200 : o.floating ? 100 - Math.min(o.focusHistoryID || 0, 90) : 0;
                        want[a] = { addr: a, wx: x, wy: y, ww: w, wh: h, wz: z, gone: false };
                        key += a + "," + x + "," + y + "," + w + "," + h + "," + z + ";";
                    }
                    let cl = false;
                    const keep = {};
                    for (const k in closing) {
                        if (alive[k]) keep[k] = true;
                        else cl = true;
                    }
                    if (cl) closing = keep;
                    Gate.forget(alive);
                    covered = cov;
                    if (cov) {
                        for (const k in want) delete want[k];
                        key = "covered";
                    }
                    if (key === lastKey) return;
                    lastKey = key;
                    hot = true;
                    coolT.restart();
                    for (let j = wm.count - 1; j >= 0; j--) {
                        const e = wm.get(j);
                        if (want[e.addr] === undefined) {
                            if (!e.gone) wm.setProperty(j, "gone", true);
                        } else {
                            if (e.gone) wm.setProperty(j, "gone", false);
                            const v = want[e.addr];
                            // a size changed without an event (a resize): it is being laid out
                            if (e.ww !== v.ww || e.wh !== v.wh) relayout();
                            if (e.wx !== v.wx || e.wy !== v.wy || e.ww !== v.ww || e.wh !== v.wh || e.wz !== v.wz)
                                wm.set(j, v);
                            delete want[e.addr];
                        }
                    }
                    for (const k in want) wm.append(want[k]);
                }

                Timer {
                    interval: wins.hot ? 50 : 500
                    repeat: true
                    triggeredOnStart: true
                    running: wins.polling
                    onTriggered: {
                        Hyprland.refreshToplevels();
                        if (++wins.tick % 10 === 0) Hyprland.refreshMonitors();
                    }
                }
                Timer { id: coolT; interval: 1500; onTriggered: wins.hot = false }
                // events that lay windows out again (pause, see churnT), and events that only need a fresh list
                readonly property var layoutEvents: ["openwindow", "closewindow", "movewindow", "movewindowv2",
                    "changefloatingmode", "fullscreen", "workspace", "workspacev2", "activespecial", "activespecialv2",
                    "moveworkspace", "moveworkspacev2"]
                readonly property var events: ["activewindowv2", "focusedmon", "focusedmonv2"]
                readonly property var monitorEvents: ["monitoradded", "monitoraddedv2", "monitorremoved",
                    "monitorremovedv2"]
                Connections {
                    target: Hyprland
                    enabled: wins.polling
                    function onRawEvent(event) {
                        const n = event.name;
                        if (n === "closewindow") {
                            const c = Object.assign({}, wins.closing);
                            c[wins.norm(event.data)] = true;
                            wins.closing = c;
                        }
                        // A monitor that goes away takes its bar window with it, captures and all: ask for nothing
                        // for a while.
                        if (wins.monitorEvents.indexOf(n) >= 0) {
                            wins.monChange = true;
                            monT.restart();
                            return;
                        }
                        if (wins.layoutEvents.indexOf(n) >= 0) wins.relayout();
                        else if (wins.events.indexOf(n) < 0) return;
                        if (n.indexOf("workspace") >= 0 || n.indexOf("special") >= 0 || n.indexOf("focusedmon") === 0)
                            Hyprland.refreshMonitors();
                        Hyprland.refreshToplevels();
                        wins.hot = true;
                        coolT.restart();
                    }
                }
                // Many captures failing within two seconds (windows re-tiling, opening and closing): no new frames
                // are asked for until it has been quiet for 1.2 s (MacShell's capture storm).
                Timer {
                    interval: 250
                    repeat: true
                    running: wins.on
                    onTriggered: {
                        if (Gate.recentFails(2000) < 5) return;
                        wins.storm = true;
                        stormEnd.restart();
                    }
                }
                Timer { id: stormEnd; interval: 1200; onTriggered: wins.storm = false }
                // While windows are laid out again (opened, closed, moved, floated, fullscreen, a workspace switch, a
                // size change seen in the list) no frame is asked for and no capture is created or rebuilt: a window
                // may already be smaller than minSize (see above) before the list has its new size.
                Timer { id: churnT; interval: 400; onTriggered: wins.churn = false }
                Timer { id: monT; interval: 1500; onTriggered: wins.monChange = false }
                // liveFps for windows under the region, 2 fps for windows only near it, asked for only when a capture
                // is ready for one (SafeCapture.snap); a window whose last frame has not come yet is skipped by
                // Quickshell. The bar asks for nothing while a dropdown on its screen captures.
                // A tick that comes late (the event loop was blocked) waits one more pass first. Hyprland drops a
                // closed window after its close animation, and a frame asked for after that is never created on its
                // side; the dock later destroys it and Hyprland ends the connection ("invalid object"). The `closed`
                // event that would have stopped the request is sent at once, but a dock blocked longer than the
                // animation has not read it yet. SafeCapture (glass/) defers new captures the same way.
                Timer {
                    interval: wins.fastMs
                    repeat: true
                    running: wins.on && wins.holding > 0 && !wins.paused
                    property real last: 0
                    onTriggered: {
                        const now = Date.now(), late = now - last > interval + 30;
                        last = now;
                        if (late) pulseLater.restart();
                        else wins.pulse();
                    }
                }
                Timer { id: pulseLater; interval: 1; onTriggered: wins.pulse() }
                function pulse() {
                    if (!on || paused) return;
                    if (dropId === "" && bd.screen && Gate.dropActive(bd.screen.name)) {
                        dropWait = true;
                        return;
                    }
                    if (dropWait) {
                        dropWait = false;
                        recheck(true);
                        return;
                    }
                    const now = Date.now();
                    for (let i = 0; i < rep.count; i++) {
                        const it = rep.itemAt(i);
                        if (!it || !it.tl || now - it.lastSnap < (it.under ? fastMs : slowMs) - 8) continue;
                        it.lastSnap = now;
                        it.cap.snap();
                    }
                }
                // Removes entries whose capture let go: windows that left, and every entry once nothing is shown.
                Timer {
                    interval: 300
                    repeat: true
                    running: wm.count > 0
                    onTriggered: {
                        for (let j = wm.count - 1; j >= 0; j--) {
                            const it = rep.itemAt(j);
                            if ((wm.get(j).gone || !wins.on) && (!it || !it.holds)) wm.remove(j);
                        }
                        if (!wins.on) wins.lastKey = "";
                    }
                }

                ListModel { id: wm }
                Repeater {
                    id: rep
                    model: wm
                    delegate: Item {
                        id: gw
                        required property string addr
                        required property real wx
                        required property real wy
                        required property real ww
                        required property real wh
                        required property real wz
                        required property bool gone
                        property alias cap: sv
                        x: wx
                        y: wy
                        width: ww
                        height: wh
                        z: wz
                        // a window that left drops out at once; while the backdrop stops (a dropdown fading out) the
                        // last frames stay
                        visible: !gone
                        property bool admitted: false
                        Timer { id: admitT; onTriggered: gw.admitted = true }
                        Component.onCompleted: {
                            const d = Gate.admitDelay(addr);
                            if (d <= 0) admitted = true;
                            else {
                                admitT.interval = d;
                                admitT.start();
                            }
                        }
                        readonly property bool closing: wins.closing[addr] === true
                        readonly property var tl: {
                            if (!wins.on || gone || closing || !admitted) return null;
                            if (ww < wins.minSize || wh < wins.minSize) return null;
                            const ts = Hyprland.toplevels.values;
                            for (let i = 0; i < ts.length; i++)
                                if (wins.norm(ts[i].address) === addr) return ts[i].wayland;
                            return null;
                        }
                        readonly property bool holds: sv.held !== null && sv.held !== undefined
                        onHoldsChanged: wins.recount()
                        // under the region itself, not only within `reach` of it
                        readonly property bool under: wx < bd.region.x + bd.region.width && wx + ww > bd.region.x
                            && wy < bd.region.y + bd.region.height && wy + wh > bd.region.y
                        property real lastSnap: 0
                        GlassCapture {
                            id: sv
                            anchors.fill: parent
                            want: gw.tl
                            paused: wins.paused
                            // the kept frame only covers a capture that is being rebuilt; refreshing it redraws the
                            // whole backdrop, so every 5 s rather than every second
                            keepMs: 5000
                            glassOn: wins.on
                            placeholder: Theme.glassDark ? "#1e1e20" : "#f2f2f7"
                        }
                    }
                }
            }
        }

        Loader {
            id: snapLoader
            property bool ready: false
            property bool pending: false
            property bool dropOnSettle: false
            function drop() {
                ready = false;
                active = false;
            }
            // deferred drop: skipped if a new capture started in the meantime
            function dropIdle() {
                if (!pending) drop();
            }
            // A frame came, or the capture stopped without one. No longer taking snapshots, or released by now: drop
            // the view (later, not from inside its own signal).
            function settle(gotFrame) {
                pending = false;
                if (!bd.usesSnapshot || !gotFrame || dropOnSettle) {
                    dropOnSettle = false;
                    Qt.callLater(dropIdle);
                    return;
                }
                ready = true;
                bd.captured();
            }
            active: false
            x: -pic.x
            y: -pic.y
            width: bd.screenW
            height: bd.screenH
            sourceComponent: ScreencopyView {
                captureSource: bd.screen
                live: false
                paintCursor: false
                onHasContentChanged: if (hasContent) snapLoader.settle(true)
                onStopped: snapLoader.settle(false)
            }
        }
    }

    ShaderEffectSource {
        id: sharp
        width: pic.width
        height: pic.height
        sourceItem: pic
        hideSource: true
        visible: false
        live: true
        textureSize: Qt.size(Math.ceil(pic.width * bd.pxScale), Math.ceil(pic.height * bd.pxScale))
    }
    MultiEffect {
        id: blurFx
        source: sharp
        width: pic.width
        height: pic.height
        visible: false
        blurEnabled: bd.blur > 0
        blurMax: 64
        blur: Math.min(1, bd.blur / 64)
        autoPaddingEnabled: false
    }
    ShaderEffectSource {
        id: blurred
        width: pic.width
        height: pic.height
        sourceItem: blurFx
        visible: false
        live: true
        textureSize: Qt.size(Math.ceil(pic.width * bd.pxScale), Math.ceil(pic.height * bd.pxScale))
    }
}
