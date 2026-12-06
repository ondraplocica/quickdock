import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland

// The blurred picture of what is behind the glass in one window. Put one in each window that has glass; every
// GlassPanel in that window samples this texture at its own offset, so the costly blur runs once per window.
//   wallpaper: the wallpaper image, laid out as the wallpaper layer shows it (crop to cover the screen)
//   snapshot:  one screen capture, taken on capture() (dropdowns, which float over windows)
//   live:      for now the same as wallpaper (live window capture comes later)
// Only `region` plus a margin is kept (blur and refraction reach past the glass), clamped to the screen, so the
// textures stay small. All positions are screen (logical) pixels; the textures hold pxScale pixels per screen pixel.
Item {
    id: bd
    property ShellScreen screen: null
    property string mode: "wallpaper"
    property string wallpaper: ""
    property rect region: Qt.rect(0, 0, 0, 0)
    property real blur: 22

    // While a new wallpaper loads, the old picture stays (retainWhileLoading), so the glass stays ready.
    readonly property bool ready: mode === "snapshot" ? snapLoader.ready
        : wall.status === Image.Ready || (wall.status === Image.Loading && wall.hadPicture)
    readonly property Item texture: blur > 0 ? blurred : sharp
    readonly property point origin: Qt.point(pic.x, pic.y)
    readonly property real pxScale: QsWindow.window && QsWindow.window.devicePixelRatio > 0
        ? QsWindow.window.devicePixelRatio : (screen ? screen.devicePixelRatio : 1)

    // true from capture() until its frame came or the capture stopped
    readonly property bool pending: snapLoader.pending

    signal captured()

    // Takes a new snapshot (snapshot mode only). `ready` goes false now and true once the new frame is in; then
    // captured() fires. A fresh ScreencopyView per call, because a reused one gives no sign that a new frame arrived.
    // A view is never destroyed while its frame is pending: a call during that wait is served by the frame on its way
    // (it was asked for while nothing was shown).
    function capture() {
        snapLoader.dropOnSettle = false;
        if (mode !== "snapshot" || !screen || snapLoader.pending) return;
        snapLoader.ready = false;
        snapLoader.pending = true;
        snapLoader.active = false;
        snapLoader.active = true;
    }

    // Drops the snapshot (a closed dropdown keeps no picture). A frame still on its way is dropped when it comes,
    // unless capture() is called before that.
    function release() {
        if (snapLoader.pending) snapLoader.dropOnSettle = true;
        else snapLoader.drop();
    }

    readonly property real margin: 72
    readonly property real screenW: screen ? screen.width : 0
    readonly property real screenH: screen ? screen.height : 0
    readonly property rect area: region.width > 0 && region.height > 0 ? region : Qt.rect(0, 0, screenW, screenH)

    // Leaving snapshot mode drops the view, but only once a pending frame has come or the capture stopped.
    onModeChanged: if (!snapLoader.pending) snapLoader.drop()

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
            // A frame came, or the capture stopped without one. Out of snapshot mode or released by now: drop the
            // view (later, not from inside its own signal).
            function settle(gotFrame) {
                pending = false;
                if (bd.mode !== "snapshot" || !gotFrame || dropOnSettle) {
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
