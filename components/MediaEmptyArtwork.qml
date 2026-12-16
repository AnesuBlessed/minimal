import QtQuick
import "../core"

Rectangle {
    id: root

    implicitWidth: 44
    implicitHeight: 44
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: 1
    border.color: Theme.hairline

    Text {
        anchors.centerIn: parent
        text: Icons.music
        color: Theme.surfaceVariantText
        font.family: Icons.family
        font.pixelSize: Config.island.expandedPixelSize(20, true)
    }
}
