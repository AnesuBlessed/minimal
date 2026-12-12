import QtQuick
import "../core"

// A quiet, theme-aware placeholder for the media views. It reuses the music
// ring as a still motif so an idle player feels intentional without looking
// like a missing album cover.
Item {
    id: root

    property color accent: Theme.surfaceText
    readonly property real side: Math.max(0, Math.min(width, height))

    implicitWidth: 112
    implicitHeight: 112

    Rectangle {
        anchors.centerIn: parent
        width: root.side * 0.82
        height: width
        radius: width / 2
        color: Qt.alpha(root.accent, Theme.dark ? 0.055 : 0.04)
        border.width: 1
        border.color: Qt.alpha(Theme.outlineVariant, 0.52)
    }

    MediaRing {
        anchors.fill: parent
        coverSize: root.side * 0.61
        accent: Qt.alpha(root.accent, 0.82)
        active: false
    }

    Rectangle {
        anchors.centerIn: parent
        width: root.side * 0.60
        height: width
        radius: width / 2
        color: Theme.fillSubtle
        border.width: 1
        border.color: Qt.alpha(Theme.outlineVariant, 0.72)

        Rectangle {
            anchors.centerIn: parent
            width: parent.width * 0.72
            height: width
            radius: width / 2
            color: Qt.alpha(root.accent, Theme.dark ? 0.075 : 0.06)
            border.width: 1
            border.color: Qt.alpha(Theme.hairline, 0.85)
        }

        Rectangle {
            anchors.centerIn: parent
            width: parent.width * 0.27
            height: width
            radius: width / 2
            color: Qt.alpha(root.accent, 0.14)
            border.width: 1
            border.color: Qt.alpha(root.accent, 0.28)
        }

        Text {
            anchors.centerIn: parent
            text: Icons.music
            color: root.accent
            opacity: 0.82
            font.family: Icons.family
            font.pixelSize: Math.max(14, root.side * 0.15)
        }
    }
}
