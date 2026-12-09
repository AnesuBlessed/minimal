import QtQuick

// Pictures | Videos, shared by every picker layout. Each segment shows how
// many of that kind the wallpaper folder holds; a click (or Tab, handled by
// the layouts) switches. A kind with nothing in it is dimmed and inert, and
// the switch hides when the folder holds neither. While both kinds exist a
// small Tab keycap leads the pill, so the shortcut explains itself; the
// keycap flips the kind when clicked, too.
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
    readonly property bool switchable: Zn.pictureCount > 0 && Zn.videoCount > 0

    Row {
        id: row
        anchors.centerIn: parent
        spacing: root.pad

        // Tab keycap: an outlined key in the muted text colour, the same
        // language as a printed shortcut, sitting just inside the pill.
        Item {
            id: keycapSlot
            objectName: "picker-kind-tab"
            visible: root.switchable
            width: keycap.width + Math.round(6 * root.uiScale)
            height: root.height - root.pad * 2

            Rectangle {
                id: keycap
                anchors.centerIn: parent
                width: keyLabel.implicitWidth + Math.round(14 * root.uiScale)
                height: Math.round(parent.height * 0.62)
                radius: Math.round(5 * root.uiScale)
                color: keyHover.hovered ? Qt.alpha(Zn.text, 0.10) : "transparent"
                border.width: 1
                border.color: Qt.alpha(Zn.text, keyHover.hovered ? 0.42 : 0.26)

                // The key's lower lip, like a real keycap.
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 1
                    height: Math.max(1, Math.round(2 * root.uiScale))
                    radius: height / 2
                    color: Qt.alpha(Zn.text, 0.10)
                }

                Text {
                    id: keyLabel
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -Math.round(0.5 * root.uiScale)
                    text: "Tab"
                    color: Qt.alpha(Zn.text, keyHover.hovered ? 0.9 : 0.62)
                    font.family: Zn.fontSoft
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.5
                    font.pixelSize: Math.max(9, Math.round(11 * root.uiScale))
                }

                Behavior on color { ColorAnimation { duration: 140 } }
            }

            HoverHandler {
                id: keyHover
                cursorShape: Qt.PointingHandCursor
            }
            TapHandler {
                onTapped: Zn.toggleKind()
            }
        }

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
