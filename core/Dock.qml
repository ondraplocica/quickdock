pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "glass/glass.js" as Glass
import "scales.js" as Scales

// Live view of config/dock.json (falls back to config/dock.default.json). Read `Dock.cfg`; change with `Dock.save({...})`.
// The file is watched, so hand edits and saves both flow back into `cfg`.
Singleton {
    id: dock
    property var cfg: ({ monitor: "", marginBottom: 14, accent: "", widgets: [], widgetConfig: {} })

    // Layout options (all optional in dock.json)
    readonly property string position: cfg.position === "top" ? "top" : "bottom"
    readonly property bool atTop: position === "top"
    readonly property real uiScale: Scales.scaleFor(cfg, "")
    // dropdownScale is independent; until you set it, dropdowns follow the bar scale
    readonly property real dropScale: Scales.dropScaleFor(cfg, "")
    function scaleFor(name) { return Scales.scaleFor(cfg, name); }
    function dropScaleFor(name) { return Scales.dropScaleFor(cfg, name); }
    function popGapFor(name) { return Math.round(style === "pills" ? 0 : 8 * scaleFor(name)) + 8; }
    function hasScreenOverride(name, key) { return Scales.hasOverride(cfg, name, key); }
    readonly property real edgeMargin: cfg.margin !== undefined ? cfg.margin : (cfg.marginBottom !== undefined ? cfg.marginBottom : 14)
    // left / right gap; only used when the bar spans the screen (sections layout, not full width). Falls back to the edge gap.
    readonly property real sideMargin: cfg.sideMargin !== undefined ? cfg.sideMargin : edgeMargin
    readonly property bool hasSides: cfg.layout === "sections" && !fullWidth
    // extra space between the bar and app windows; only used with reserveSpace
    readonly property real appGap: typeof cfg.appGap === "number" ? Math.max(0, cfg.appGap) : 0
    readonly property bool fullWidth: !!cfg.fullWidth

    readonly property string style: ["bar", "segments", "pills"].indexOf(cfg.style) >= 0 ? cfg.style : "bar"
    readonly property real barOpacity: cfg.opacity !== undefined ? Math.max(0.1, Math.min(1, cfg.opacity)) : 0.62
    // dropdown background opacity (0.6 - 1); the bar/segment fill has its own `opacity`
    readonly property real popOpacity: cfg.popoverOpacity !== undefined ? Math.max(0.6, Math.min(1, cfg.popoverOpacity)) : 0.985
    // Glass look (off by default). The tints replace the opacities above while it is on; those keys stay untouched,
    // so turning Glass off gives back the old look.
    readonly property bool glass: cfg.glass === true
    readonly property bool glassLive: cfg.glassLive === true
    // Live glass runs only where it is safe (Glass.liveGlassAvailable: Hyprland's close animations on); the settings
    // hide its toggle otherwise. `hyprctl keyword` sends no event, so it is checked while Glass is on: when it turns
    // on, on configreloaded, when Settings -> General opens, every 10 s while live glass is on, and each time a live
    // backdrop is about to capture windows again (GlassBackdrop waits for the answer). Requests within 50 ms share one
    // hyprctl call. liveChecked() fires on each answer; liveCheckedAt is its time (ms).
    property bool liveGlassAvailable: false
    property real liveCheckedAt: 0
    signal liveChecked()
    readonly property bool liveGlass: glass && glassLive && liveGlassAvailable
    function checkLiveGlass() { if (glass) liveCheckT.start(); }
    onGlassChanged: checkLiveGlass()
    // a request while a call runs is served by that call's answer
    Timer { id: liveCheckT; interval: 50; onTriggered: if (!animProc.running) animProc.running = true }
    // an answer that is not JSON (Hyprland too busy to answer in time): ask again in a second
    Timer { id: liveRetryT; interval: 1000; onTriggered: dock.checkLiveGlass() }
    Process {
        id: animProc
        command: ["hyprctl", "-j", "--batch", "getoption animations:enabled; animations"]
        stdout: StdioCollector {
            onStreamFinished: {
                const ok = Glass.parseLiveCheck(text);
                if (ok === null) {
                    liveRetryT.restart();
                    return;
                }
                dock.liveGlassAvailable = ok;
                dock.liveCheckedAt = Date.now();
                dock.liveChecked();
            }
        }
    }
    Timer { running: dock.glass && dock.glassLive; interval: 10000; repeat: true; triggeredOnStart: true
        onTriggered: dock.checkLiveGlass() }
    Connections {
        target: Hyprland
        enabled: dock.glass
        function onRawEvent(event) { if (event.name === "configreloaded") dock.checkLiveGlass(); }
    }
    readonly property real glassTint: Glass.clamp01(cfg.glassTint, 0.10)
    readonly property real glassPopTint: Glass.clamp01(cfg.glassPopTint, 0.42)
    // edge lighting (rim, edge line, sheen) as a share of MacShell's strength; full strength looked too bright
    readonly property real glassEdge: Glass.clamp01(cfg.glassEdge, 0.4)
    readonly property bool square: !!cfg.squareCorners
    readonly property int segSpacing: cfg.spacing !== undefined ? cfg.spacing : 8
    readonly property string dropdownSide: ["below", "above", "auto"].indexOf(cfg.dropdownSide) >= 0 ? cfg.dropdownSide : "below"
    // Dropdowns always open away from the dock: below a top dock, above a bottom dock (the only side with room)
    readonly property bool popBelow: atTop

    // Space between an icon and the dock's outer edge (bar/segments pad their tiles by one gap; pills have none),
    // so dropdowns can start a clear 8 px beyond the dock itself instead of overlapping it.
    readonly property int popGap: Math.round(style === "pills" ? 0 : 8 * uiScale) + 8

    signal closeAll()      // popups listen and close themselves
    // A glass dropdown is about to take its screen snapshot: dropdowns that are still fading out vanish at once, so
    // they are not in it (Popover.qml).
    signal glassSnapshot(var from)
    // shell.qml shows the settings window on `page`: general | bar | quick | theme | extensions | accounts
    // ("" keeps the page it was on). `focus` selects something on that page (a widget id on the extensions page).
    signal openSettings(string page, string focus)
    function openBuilder() { openSettings("bar", ""); }
    function openQsBuilder() { openSettings("quick", ""); }

    function save(patch) {
        const next = Object.assign({}, cfg, patch);
        cfg = next;
        userConfig = true;                // from now on config/dock.json is the source, not the shipped defaults
        file.setText(JSON.stringify(next, null, 2) + "\n");
    }
    // Save a change that rebuilds widgets (the widget list, layout): tearing a widget down while its dropdown is mapped
    // can crash Hyprland 0.55, so close every popup first and save a moment later. Patches queued meanwhile are merged.
    property var _pending: null
    function saveSafely(patch) {
        _pending = Object.assign({}, _pending || {}, patch);
        closeAll();
        safeTimer.restart();
    }
    Timer { id: safeTimer; interval: 450; onTriggered: { const p = dock._pending; dock._pending = null; if (p) dock.save(p); } }
    // Restart the systemd service (scripts/install.sh) so new or customised widgets load: close every popup first, as a
    // restart with a dropdown mapped can crash Hyprland 0.55. `canRestart` is false when the dock runs without the service.
    property bool canRestart: false
    Process { running: true; command: ["systemctl", "--user", "is-active", "--quiet", "quickdock"]
        onExited: code => dock.canRestart = code === 0 }
    function restart() { closeAll(); restartTimer.restart(); }
    Timer { id: restartTimer; interval: 800; onTriggered: Quickshell.execDetached(["systemctl", "--user", "restart", "quickdock"]) }
    // Start what the user opens (an app, a file or URL, a user command, a clipboard owner like wl-copy) in its own systemd
    // scope. A plain Quickshell.execDetached child stays in quickdock.service, and restarting the service stops every
    // process in it, apps included. Short helper calls (hyprctl, notify-send, dms ipc) can stay on execDetached.
    // The shell decides at launch time, so there is no startup race and systems without systemd still work.
    readonly property string _scoped: 'if command -v systemd-run >/dev/null 2>&1 && [ -n "$XDG_RUNTIME_DIR" ]; then '
        + 'exec systemd-run --user --scope --collect --quiet -- "$@"; else exec "$@"; fi'
    // `cmd` wrapped to run in its own scope, for a Process the dock tracks (running, stdout) that may start an app
    // which should outlive a dock restart (a quick tile's toggle starting a VPN client, say). systemd-run --scope
    // runs the command in the foreground, so the Process still sees it finish and reads its output.
    function scoped(cmd) { return ["sh", "-c", _scoped, "sh"].concat(Array.prototype.map.call(cmd || [], String)); }
    function launch(cmd, workDir) {
        if (!cmd || !cmd.length) return;
        const c = scoped(cmd);   // cmd may be a QStringList
        Quickshell.execDetached(workDir ? { command: c, workingDirectory: workDir } : c);
    }
    // a DesktopEntry or DesktopAction (instead of entry.execute(), which starts it inside the service)
    function launchEntry(e) { if (e) launch(e.command, e.workingDirectory || ""); }
    // Save a per-screen override under `screens.<name>`; keys set to null/undefined are cleared.
    function saveScreen(name, patch) {
        if (!name) return;
        const next = Object.assign({}, cfg);
        const s = Scales.patchScreen(cfg, name, patch);
        if (Object.keys(s).length) next.screens = s; else delete next.screens;
        cfg = next;
        userConfig = true;
        file.setText(JSON.stringify(next, null, 2) + "\n");
    }
    // Merge into one widget's block of widgetConfig and save.
    function saveWidget(id, patch) {
        const wc = Object.assign({}, cfg.widgetConfig || {});
        wc[id] = Object.assign({}, wc[id] || {}, patch);
        save({ widgetConfig: wc });
    }
    // Replace one widget's whole block (the raw JSON editor); an empty object removes the block.
    function setWidgetConfig(id, obj) {
        const wc = Object.assign({}, cfg.widgetConfig || {});
        if (obj && typeof obj === "object" && Object.keys(obj).length) wc[id] = obj; else delete wc[id];
        save({ widgetConfig: wc });
    }

    // config/dock.json is YOUR config (git-ignored; created the first time you change a setting). Until it exists
    // the shipped defaults in config/dock.default.json are used.
    property bool userConfig: false
    readonly property string repoDir: String(Qt.resolvedUrl("..")).replace("file://", "").replace(/\/$/, "")
    readonly property string configPath: repoDir + "/config/dock.json"
    FileView {
        id: defaults
        path: Qt.resolvedUrl("../config/dock.default.json")
        onLoaded: { if (!dock.userConfig) { try { dock.cfg = JSON.parse(text()); } catch (e) { console.warn("dock.default.json:", e); } } }
    }
    FileView {
        id: file
        path: Qt.resolvedUrl("../config/dock.json")
        printErrors: false              // it does not exist on a fresh install (the defaults are used then)
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { dock.cfg = JSON.parse(text()); dock.userConfig = true; } catch (e) { console.warn("dock.json:", e); } }
    }

    // DankMaterialShell's session.json names the wallpaper the glass bar shows through. DMS rewrites it in place, so a
    // read can catch it half-written: keep the last good parse and stay quiet rather than drop the glass or spam the log.
    // Read and watched only while Glass is on: turning it on sets the path, which loads the file.
    property var dmsSession: null
    FileView {
        path: dock.glass ? Quickshell.env("HOME") + "/.local/state/DankMaterialShell/session.json" : ""
        printErrors: false              // only exists with DankMaterialShell
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const j = JSON.parse(text());
                if (j && typeof j === "object" && !Array.isArray(j)) dock.dmsSession = j;
            } catch (e) {}
        }
    }
    // Absolute path of the wallpaper behind the bar on that screen (Quickshell screen name), or "" for none.
    function wallpaperFor(screenName) {
        return Glass.wallpaperFor(dmsSession, screenName, cfg.glassWallpaper || "", Quickshell.env("HOME"));
    }
}
