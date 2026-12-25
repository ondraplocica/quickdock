pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Networking

// Network state for the quick settings (NetworkManager through Quickshell.Networking): the wired link and Wi-Fi.
Singleton {
    id: net

    readonly property var devices: Networking.devices.values
    readonly property var wifi: devices.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property bool hasWifi: wifi !== null
    readonly property bool wired: devices.some(d => d.type === DeviceType.Wired && d.connected)
    readonly property bool enabled: Networking.wifiEnabled && Networking.wifiHardwareEnabled
    readonly property var current: wifi ? (wifi.networks.values.find(n => n.connected) ?? null) : null
    readonly property var joining: wifi ? (wifi.networks.values.find(n => n.state === ConnectionState.Connecting) ?? null) : null
    // the connected one first, then saved ones, then by signal
    readonly property var networks: !wifi ? [] : wifi.networks.values.filter(n => n.name !== "").sort((a, b) =>
        (b.connected - a.connected) || (b.known - a.known) || (b.signalStrength - a.signalStrength))

    readonly property string status: !Networking.wifiHardwareEnabled ? "Blocked by switch"
        : !enabled ? "Off" : current ? current.name : joining ? "Connecting…" : "Not connected"
    readonly property string icon: wired ? "lan" : !enabled || !current ? "wifi_off" : signalIcon(current.signalStrength)
    readonly property bool online: wired || current !== null

    function signalIcon(s) { return s > 0.75 ? "signal_wifi_4_bar" : s > 0.5 ? "network_wifi_3_bar" : s > 0.25 ? "network_wifi_2_bar" : "network_wifi_1_bar"; }
    function toggle() { Networking.wifiEnabled = !Networking.wifiEnabled; }
    function isOpen(n) { return n.security === WifiSecurityType.Open || n.security === WifiSecurityType.Owe; }
    function takesPassword(n) { return [WifiSecurityType.Sae, WifiSecurityType.Wpa2Psk, WifiSecurityType.WpaPsk].indexOf(n.security) >= 0; }
}
