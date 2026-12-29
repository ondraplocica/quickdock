import QtQuick

// The place of a live widget in a quick settings card: PanelWidgets puts the widget in here while the panel is open.
// `live` is false while the widget has nothing to show (an idle indicator); the card shows its icon then.
Item {
    id: lt
    property string widgetId: ""
    property real maxWidth: 100
    readonly property var slot: Quick.hosted[widgetId] || null
    readonly property bool live: !!slot && slot.natural >= 16
    readonly property bool plain: !!slot && slot.plain
    readonly property bool lit: live && slot.item.active === true
    readonly property real fit: live ? Math.min(0.85, maxWidth / slot.natural) : 0.85
    implicitWidth: live ? slot.natural * fit : 0
    implicitHeight: Theme.tileHeight * 0.85

    property var joined: null
    function join() {
        if (joined === slot) return;
        leave();
        joined = slot;
        if (slot) slot.place = holder;
    }
    function leave() { if (joined && joined.place === holder) joined.place = null; joined = null; }
    onSlotChanged: join()
    Component.onCompleted: join()
    Component.onDestruction: leave()

    Item {
        id: holder
        anchors.centerIn: parent
        width: lt.live ? lt.slot.natural : 0; height: Theme.tileHeight
        scale: lt.fit
        enabled: lt.plain
    }
}
