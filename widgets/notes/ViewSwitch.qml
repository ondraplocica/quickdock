import QtQuick
import Quickshell
import "../../core"

// The notes dropdown's switch between its three views, at its top left. The view shown is wider, on the accent colour,
// with its icon and name; the others show their icon only. picked(v) asks the owner to show view v.
Rectangle {
    id: sw
    property string current: "notes"
    signal picked(string v)
    readonly property var views: [
        { v: "notes", l: "Notes", i: "sticky_note_2" },
        { v: "commands", l: "Commands", i: "terminal" },
        { v: "shortcuts", l: "Shortcuts", i: "keyboard" }
    ]
    // a dropdown showing glass: lighter fills (WRITING_WIDGETS.md, "What you get for free")
    readonly property color fill: !!QsWindow.window && QsWindow.window.glassShown === true ? Theme.glassFill : Theme.tileFill
    width: 180
    height: 30
    radius: 15
    color: fill

    Row {
        anchors.fill: parent
        Repeater {
            model: sw.views
            delegate: Rectangle {
                id: seg
                required property var modelData
                readonly property bool sel: seg.modelData.v === sw.current
                // the shown view takes 2.3 parts of 4.3
                width: sw.width * (seg.sel ? 2.3 : 1) / 4.3
                height: sw.height
                radius: sw.radius
                color: seg.sel ? Theme.accent : ma.containsMouse ? Theme.cardHover : "transparent"
                Behavior on width { NumberAnimation { duration: Theme.fast } }
                Behavior on color { ColorAnimation { duration: Theme.fast } }
                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: seg.modelData.i
                        size: 15
                        color: seg.sel ? Theme.onAccent : Theme.textDim
                    }
                    Text {
                        visible: seg.sel
                        anchors.verticalCenter: parent.verticalCenter
                        text: seg.modelData.l
                        color: Theme.onAccent
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: ma
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: sw.picked(seg.modelData.v)
                }
            }
        }
    }
}
