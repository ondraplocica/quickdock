import QtQuick

// A titled group in the settings window. Children stack vertically.
// UI copy rule (see CLAUDE.md): a title, no subtitle. If a group needs explaining, change its layout.
Rectangle {
    id: card
    property string title: ""
    default property alias content: col.data
    property alias spacing: col.spacing
    implicitHeight: col.implicitHeight + (title !== "" ? 50 : 28)
    radius: 18
    color: Theme.card
    border.width: 1; border.color: Theme.hairline
    Text { visible: card.title !== ""; x: 18; y: 14; width: card.width - 36; elide: Text.ElideRight; text: card.title.toUpperCase()
        color: Theme.textDim; font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 1.2; font.weight: Font.DemiBold }
    Column {
        id: col
        x: 18; width: card.width - 36
        y: card.title !== "" ? 38 : 14
        spacing: 4
    }
}
