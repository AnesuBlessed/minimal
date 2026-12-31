import QtQuick
import QtQuick.Layouts
import Quickshell
import "../core"
import "../services"

Rectangle {
    id: root

    required property var entry
    // The same app again, right below its previous card: the app name is
    // not repeated, so a burst from one app reads as a stack.
    property bool continued: false
    property int groupSize: 1
    readonly property color accent: entry?.critical ? Theme.error : Theme.surfaceVariantText
    readonly property var visibleActions: NotificationService.visibleActions(entry)
    // Only path-like images are content (album art, screenshots); bare names
    // are icon-theme lookups and belong in the small tile.
    readonly property string previewSource: {
        const image = String(root.entry?.image || "")
        return image.startsWith("/") || image.startsWith("file://")
            || image.startsWith("image://qsimage/") ? image : ""
    }
    readonly property var iconCandidates: NotificationService.iconCandidates(
        root.previewSource !== "" ? "" : (entry?.image || ""), entry?.appIcon || "")
    property int iconAttempt: 0
    onIconCandidatesChanged: iconAttempt = 0
    readonly property string iconSource: iconCandidates[iconAttempt] || ""
    // No placeholder bell: a card without a real picture simply starts with
    // its text. Critical alerts keep their warning glyph.
    readonly property bool showsIcon: entry?.critical
        || (iconSource.length > 0 && cardIcon.status !== Image.Error)

    readonly property int inset: Theme.space2 + 2
    implicitHeight: Math.max(60, contentRow.implicitHeight + inset * 2)
    radius: Theme.radiusMedium
    color: cardHover.hovered && NotificationService.canActivate(entry)
        ? Theme.fillHover : Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled || entry?.critical ? 1 : 0
    border.color: entry?.critical ? Qt.alpha(Theme.error, 0.4) : Theme.hairline

    RowLayout {
        id: contentRow
        anchors.fill: parent
        anchors.margins: root.inset
        spacing: Theme.space2

        Rectangle {
            visible: root.showsIcon
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 34
            Layout.preferredHeight: 34
            radius: width / 2
            color: entry?.critical ? Qt.alpha(Theme.error, 0.16) : Theme.fillHover
            clip: true

            Image {
                id: cardIcon
                anchors.fill: parent
                anchors.margins: 7
                source: root.iconSource
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                smooth: true
                // Apps send full-size pictures (a screenshot, a photo); decode them
                // at twice the tile size rather than keeping every pixel.
                sourceSize.width: 96
                sourceSize.height: 96
                // A broken picture falls through to the next candidate.
                onStatusChanged: if (status === Image.Error) root.iconAttempt += 1
            }

            Text {
                anchors.centerIn: parent
                visible: root.iconSource.length === 0 || cardIcon.status === Image.Error
                text: Icons.alert
                color: root.accent
                font.family: Icons.family
                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 3

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2

                Text {
                    Layout.fillWidth: true
                    text: root.continued ? "" : (root.entry?.appName || "Application")
                        + (root.groupSize > 1 ? "  ·  " + root.groupSize : "")
                    textFormat: Text.PlainText
                    color: entry?.critical ? Theme.error : Theme.surfaceVariantText
                    elide: root.groupSize > 1 ? Text.ElideMiddle : Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.letterSpacing: 0.2
                }

                Text {
                    text: Qt.formatTime(new Date(root.entry?.timestamp || 0), "HH:mm")
                    color: Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.letterSpacing: 0.2
                    font.features: { "tnum": 1 }
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.entry?.title || "Notification"
                textFormat: Text.PlainText
                color: Theme.surfaceText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
                font.weight: Font.DemiBold
            }

            Text {
                Layout.fillWidth: true
                visible: text.length > 0
                text: root.entry?.body || ""
                textFormat: Text.PlainText
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                wrapMode: Text.Wrap
                maximumLineCount: 3
                font.family: Config.appearance.fontFamily
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall, false)
            }

            // Chat and mail senders that support inline replies get a field
            // here; Enter or Send answers without opening the app.
            Rectangle {
                id: replyRow
                Layout.fillWidth: true
                Layout.topMargin: Theme.space1 + 2
                Layout.preferredHeight: 32
                visible: NotificationService.canReply(root.entry)
                radius: height / 2
                color: Theme.fillSubtle
                border.width: 1
                border.color: replyField.activeFocus
                    ? Qt.alpha(Theme.accent, 0.55) : Theme.hairline

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.space3
                    anchors.right: replySend.left
                    anchors.rightMargin: Theme.space2
                    visible: replyField.text.length === 0
                    text: root.entry?.inlineReplyPlaceholder || "Reply…"
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                }

                TextInput {
                    id: replyField
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space3
                    anchors.rightMargin: replySend.width + Theme.space3 * 2
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.surfaceText
                    selectionColor: Theme.fillSelected
                    selectedTextColor: Theme.surfaceText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    clip: true
                    Accessible.role: Accessible.EditableText
                    Accessible.name: root.entry?.inlineReplyPlaceholder || "Reply"
                    onAccepted: {
                        const reply = text
                        text = ""
                        NotificationService.sendReply(root.entry, reply)
                    }
                    Keys.onEscapePressed: {
                        text = ""
                        focus = false
                    }
                }

                Text {
                    id: replySend
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.space3
                    text: "Send"
                    color: replyField.text.trim().length > 0
                        ? Theme.surfaceText : Theme.surfaceVariantText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Config.island.expandedPixelSize(11, false)
                    font.weight: Font.Medium

                    TapHandler {
                        onTapped: {
                            const reply = replyField.text
                            if (reply.trim().length === 0)
                                return
                            replyField.text = ""
                            NotificationService.sendReply(root.entry, reply)
                        }
                    }
                }

                HoverHandler { id: replyHover }
            }

            // Actions get their own line under the text, sized to their
            // labels, so "Show in folder" is never cut to "Show in fol…".
            Flow {
                Layout.fillWidth: true
                Layout.topMargin: Theme.space1 + 2
                visible: root.visibleActions.length > 0
                spacing: Theme.space1
                Repeater {
                    model: root.visibleActions.slice(0, 3)
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: Math.min(200, cardAction.implicitWidth + Theme.space3 * 2)
                        height: 26
                        radius: height / 2
                        color: actionHover.hovered ? Theme.fillSelected : Theme.fillHover
                        border.width: 1
                        border.color: Theme.hairline
                        Accessible.role: Accessible.Button
                        Accessible.name: cardAction.text
                        Text {
                            id: cardAction
                            anchors.centerIn: parent
                            width: Math.min(implicitWidth, 200 - Theme.space3 * 2)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: NotificationService.plainText(parent.modelData.text)
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Config.island.expandedPixelSize(11, false)
                            font.weight: Font.Medium
                        }
                        HoverHandler { id: actionHover }
                        TapHandler { onTapped: NotificationService.invokeAction(root.entry, parent.index) }
                    }
                }
            }
        }

        // Reserve space only after a preview has decoded successfully.
        Image {
            Layout.preferredWidth: 84
            Layout.preferredHeight: 54
            Layout.alignment: Qt.AlignVCenter
            visible: status === Image.Ready
            cache: false
            source: root.previewSource
            sourceSize: Qt.size(168, 108)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            clip: true
        }

        Text {
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: 2
            text: Icons.trash
            color: removeHover.hovered ? Theme.error : Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)

            HoverHandler { id: removeHover }
            TapHandler { onTapped: NotificationService.remove(root.entry) }
        }
    }

    HoverHandler { id: cardHover }
    TapHandler {
        enabled: NotificationService.canActivate(root.entry)
            && !replyField.activeFocus && !replyHover.hovered
        onTapped: NotificationService.activate(root.entry)
    }

    Behavior on color { ColorAnimation { duration: Animations.fast } }
}
