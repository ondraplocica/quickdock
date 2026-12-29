import QtQuick
import Quickshell

// Widgets that are not on the bar but have a tile in the quick settings panel ("w:<id>", see Quick.qml).
// A child of the quick settings tile. There is one instance of each widget: while the panel is open it sits in its card
// there (LiveTile), live; otherwise it waits invisibly at the quick settings tile, so its dropdown opens where the panel was.
Item {
    id: pw
    property bool panelOpen: false       // the panel is on screen
    property var ids: []                 // widget ids to keep loaded
    anchors.fill: parent

    Repeater {
        model: ScriptModel { values: pw.ids }
        delegate: Item {
            id: slot
            required property string modelData
            readonly property Item item: ld.item
            // no dropdown of its own: used right in its card (tray icons, player); others open their dropdown on click
            readonly property bool plain: !!item && typeof item.toggle !== "function"
            readonly property real natural: item ? item.implicitWidth : 0
            property Item place: null            // the card's holder (LiveTile)
            // its own dropdown is still on screen: a mapped popup must not change windows
            property var pops: []                // its Popovers
            readonly property bool busy: pops.some(p => p.visible)
            readonly property bool inPanel: pw.panelOpen && !!place && !busy && Quick.opening !== modelData
            readonly property string cfgJson: JSON.stringify((Dock.cfg.widgetConfig || {})[modelData] || {})
            onCfgJsonChanged: if (item) item.config = JSON.parse(cfgJson)
            anchors.fill: parent

            Item { id: hidden; anchors.fill: parent; opacity: 0; enabled: false }
            Loader {
                id: ld
                parent: slot.inPanel ? slot.place : hidden
                width: slot.inPanel ? slot.natural : hidden.width
                height: slot.inPanel ? Theme.tileHeight : hidden.height
                source: UserWidgets.settled ? UserWidgets.url(slot.modelData) : ""
                onLoaded: {
                    slot.pops = Array.from(item.data).filter(c => c && c.fitScale !== undefined);
                    item.instanceId = slot.modelData;
                    item.config = JSON.parse(slot.cfgJson);
                    item.color = "transparent";          // the card is its background
                    item.border.width = 0;
                }
                onStatusChanged: if (status === Loader.Error) console.warn("widget failed:", slot.modelData)
            }
            Component.onCompleted: Quick.host(modelData, slot)
            Component.onDestruction: Quick.unhost(modelData, slot)
        }
    }
}
