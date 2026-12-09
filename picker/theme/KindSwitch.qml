import QtQuick

// Pictures | Videos, shared by every picker layout. Each segment shows how
// many of that kind the wallpaper folder holds; a click (or Tab, handled by
// the layouts) switches. A kind with nothing in it is dimmed and inert, and
// the switch hides when the folder holds neither.
Rectangle {
    id: root

    property real uiScale: 1

    visible: Zn.pictureCount + Zn.videoCount > 0
    width: row.implicitWidth + pad * 2
    height: Math.round(34 * uiScale) + pad
    radius: height / 2
    color: Qt.alpha(Zn.text, 0.08)
    border.width: 1
    border.color: Qt.alpha(Zn.text, 0.12)

    readonly property int pad: Math.max(3, Math.round(4 * uiScale))

    Row {
        id: row
        anchors.centerIn: parent
        spacing: root.pad

        Repeater {
            model: [
                { kind: "pictures", label: "Pictures", count: Zn.pictureCount },
                { kind: "videos", label: "Videos", count: Zn.videoCount }
            ]

            delegate: Rectangle {
                id: segment
                required property var modelData
                readonly property bool selected: Zn.shownKind === modelData.kind
                readonly property bool usable: modelData.count > 0
                objectName: "picker-kind-" + modelData.kind
                width: segmentLabel.implicitWidth + Math.round(28 * root.uiScale)
                height: root.height - root.pad * 2
                radius: height / 2
                color: selected ? Zn.accent : (hover.hovered && usable ? Qt.alpha(Zn.text, 0.10) : "transparent")
                opacity: usable ? 1 : 0.4

                Text {
                    id: segmentLabel
                    anchors.centerIn: parent
                    text: segment.modelData.label + "  " + segment.modelData.count
                    color: segment.selected ? Zn.accentText : Zn.text
                    font.family: Zn.fontSoft
                    font.weight: segment.selected ? Font.DemiBold : Font.Normal
                    font.pixelSize: Math.max(10, Math.round(14 * root.uiScale))
                }

                HoverHandler {
                    id: hover
                    cursorShape: segment.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
                }
                TapHandler {
                    enabled: segment.usable
                    onTapped: Zn.mediaKind = segment.modelData.kind
                }
                Behavior on color { ColorAnimation { duration: 140 } }
            }
        }
    }
}
