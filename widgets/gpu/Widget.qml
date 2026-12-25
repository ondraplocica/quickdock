import QtQuick
import Quickshell.Io
import "../../core"

Tile {
    id: w
    interactive: false
    implicitWidth: 92
    property real temp: 0
    property real util: 0
    // Nvidia: one long-running nvidia-smi. AMD/DRM fallback: read sysfs without spawning per poll.
    Process { id: p; running: true
        command: ["sh", "-c",
            "if command -v nvidia-smi >/dev/null 2>&1; then " +
            "exec nvidia-smi --query-gpu=temperature.gpu,utilization.gpu --format=csv,noheader,nounits -l 2; fi; " +
            "for d in /sys/class/drm/card*/device; do " +
            "[ -r \"$d/gpu_busy_percent\" ] || continue; " +
            "t=\"\"; for f in \"$d\"/hwmon/hwmon*/temp1_input; do [ -r \"$f\" ] && { t=\"$f\"; break; }; done; " +
            "while :; do " +
            "u=0; read u < \"$d/gpu_busy_percent\" 2>/dev/null; " +
            "c=0; [ -n \"$t\" ] && read c < \"$t\" 2>/dev/null && c=$((c / 1000)); " +
            "printf '%s, %s\\n' \"$c\" \"$u\"; sleep 2; done; done"]
        stdout: SplitParser { onRead: data => { const f = data.trim().split(/,\s*/); if (f.length >= 2) { w.temp = parseFloat(f[0]); w.util = parseFloat(f[1]); } } }
        onExited: code => { if (code !== 0) again.restart(); } }
    Timer { id: again; interval: 10000; onTriggered: p.running = true }
    property color tint: temp > 85 ? Theme.bad : (temp > 75 ? Theme.warn : Theme.good)
    Behavior on tint { ColorAnimation { duration: 500 } }
    Column { anchors.centerIn: parent
        Row { spacing: 5; anchors.horizontalCenter: parent.horizontalCenter
            Text { text: "GPU"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10; anchors.baseline: t1.baseline }
            Text { id: t1; text: Math.round(w.temp) + "°"; color: w.tint; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.Bold } }
        Rectangle { width: 56; height: 4; radius: 2; color: Theme.tileFill; anchors.horizontalCenter: parent.horizontalCenter
            Rectangle { height: 4; radius: 2; color: w.tint; width: Math.max(4, Math.round(parent.width * w.util / 100)) } }   // not animated: it changes every 2 s
    }
}
