import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    readonly property bool failed: CaptureService.errorMessage.length > 0

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space4 + 2
        anchors.rightMargin: Theme.space4 + 2
        spacing: Theme.space3

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: parent.parent.failed ? Icons.circleX : Icons.check
            color: parent.parent.failed ? Theme.error : Theme.success
            font.family: Icons.family
            font.pixelSize: Theme.iconSmall + 1
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: CaptureService.statusMessage
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Theme.textBody - 1
            font.weight: Font.Medium
        }

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            visible: CaptureService.lastOutputPath.length > 0
            horizontalAlignment: Text.AlignRight
            text: CaptureService.fileName(CaptureService.lastOutputPath)
            color: Theme.surfaceVariantText
            elide: Text.ElideMiddle
            font.family: Config.appearance.fontFamily
            font.pixelSize: Theme.textCaption
        }
    }
}
