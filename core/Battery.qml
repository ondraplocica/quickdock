pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

// The laptop battery (UPower) and the power mode (power-profiles-daemon, or tuned-ppd on Fedora), shared by the
// `battery` widget and the quick settings. Machines without a battery have `present: false`.
// The level and times come from UPower's DisplayDevice, which already adds up the two batteries some ThinkPads have.
Singleton {
    id: bat

    readonly property UPowerDevice dev: UPower.displayDevice
    readonly property var cells: UPower.devices.values.filter(d => d.isLaptopBattery)
    readonly property bool present: cells.length > 0 && !!dev && dev.ready
    readonly property real level: present ? Math.max(0, Math.min(1, dev.percentage)) : 0      // 0..1
    readonly property int percent: Math.round(level * 100)
    readonly property bool plugged: !UPower.onBattery
    readonly property bool charging: present && dev.state === UPowerDeviceState.Charging
    readonly property bool full: present && dev.state === UPowerDeviceState.FullyCharged
    readonly property bool low: present && !plugged && percent <= 15
    readonly property real watts: present ? Math.abs(dev.changeRate) : 0
    readonly property color tint: low ? Theme.bad : (present && !plugged && percent <= 30 ? Theme.warn : Theme.good)

    // wear, weighted by size when there are two batteries; 0 = unknown
    readonly property int health: {
        const c = cells.filter(d => d.healthSupported && d.healthPercentage > 0);
        const size = c.reduce((a, d) => a + d.energyCapacity, 0);
        return size > 0 ? Math.round(c.reduce((a, d) => a + d.healthPercentage * d.energyCapacity, 0) / size) : 0;
    }

    readonly property string icon: plugged ? "battery_charging_full"
        : (low ? "battery_alert" : (level > 0.95 ? "battery_full" : "battery_" + Math.min(6, Math.floor(level * 7)) + "_bar"))

    function duration(sec) {
        const m = Math.round(sec / 60), h = Math.floor(m / 60);
        return h ? h + " h " + (m % 60) + " min" : m + " min";
    }
    // seconds until full or empty; 0 while UPower is still working it out
    readonly property real remaining: !present ? 0 : (charging ? dev.timeToFull : (plugged ? 0 : dev.timeToEmpty))
    // Plugged in but neither charging nor full: a charge limit (ThinkPads) or a weak charger.
    readonly property string status: full ? "Full"
        : charging ? (remaining > 0 ? duration(remaining) + " to full" : "Charging")
        : plugged ? "Plugged in"
        : (remaining > 0 ? duration(remaining) + " left" : "On battery")

    // ---- power mode ----
    // PowerProfiles reads as Balanced when no daemon answers, so ask once whether there is one.
    property bool hasModes: false
    Process {
        running: true
        command: ["busctl", "--system", "get-property", "org.freedesktop.UPower.PowerProfiles",
            "/org/freedesktop/UPower/PowerProfiles", "org.freedesktop.UPower.PowerProfiles", "ActiveProfile"]
        onExited: code => bat.hasModes = code === 0
    }
    readonly property var modes: [
        { l: "Saver", v: "saver", i: "energy_savings_leaf" }, { l: "Balanced", v: "balanced", i: "balance" }
    ].concat(PowerProfiles.hasPerformanceProfile ? [{ l: "Performance", v: "performance", i: "speed" }] : [])
    readonly property string mode: PowerProfiles.profile === PowerProfile.PowerSaver ? "saver"
        : (PowerProfiles.profile === PowerProfile.Performance ? "performance" : "balanced")
    function setMode(v) {
        PowerProfiles.profile = v === "saver" ? PowerProfile.PowerSaver
            : (v === "performance" ? PowerProfile.Performance : PowerProfile.Balanced);
    }
}
