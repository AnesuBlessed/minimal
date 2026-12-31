import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

ColumnLayout {
    required property SettingsPage page

    spacing: Theme.space2

    SettingsPage.SettingsGroup {
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Theme.space3
            spacing: Theme.space3
            Rectangle {
                Layout.preferredWidth: 48
                Layout.preferredHeight: 48
                radius: Theme.radiusMedium
                color: Theme.fillHover
                clip: true
                Image {
                    anchors.fill: parent
                    source: AvatarService.imageUrl
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    // A 48 px avatar; never decode the full photo.
                    sourceSize.width: 128
                    sourceSize.height: 128
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: "Profile picture"
                    color: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    text: "Lock screen, login, and account icons · PNG, JPEG, or WebP, cropped to a square"
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
                }
            }
            TextButton {
                compact: true
                text: AvatarService.selecting ? "Choosing…" : "Change picture"
                busy: AvatarService.selecting
                onClicked: AvatarService.choose()
            }
        }
    }
    Text {
        visible: AvatarService.message.length > 0
        Layout.fillWidth: true
        Layout.leftMargin: Theme.space1
        text: AvatarService.message
        color: AvatarService.error || text.indexOf("could not") >= 0
            ? Theme.error : Theme.surfaceVariantText
        wrapMode: Text.WordWrap
        font.family: Config.appearance.fontFamily
        font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
    }
}
