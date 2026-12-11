import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../components"
import "../core"
import "../services"

// Password dialog for polkit ("Authentication is required to mount
// SanDisk"). The agent is native/minimal-polkit.c; PolkitService carries its
// questions here. Same frosted backdrop as the power menu (layer namespace
// `minimal:polkit`, blurred in hypr/rules.lua); Enter confirms, Escape or a
// click outside cancels. Shown on the monitor the Island presents on.
PanelWindow {
    id: dialog

    readonly property var monitor: Hyprland.monitorFor(screen)
    readonly property bool presentationTarget: HyprlandService.shouldPresentOn(monitor, screen)
    readonly property bool open: PolkitService.active && presentationTarget
    property real reveal: open ? 1 : 0
    readonly property int padding: 28
    readonly property string promptLabel: {
        const text = String(PolkitService.prompt || "Password").trim().replace(/:$/, "")
        return text.length > 0 ? text : "Password"
    }

    function submit(): void {
        if (!PolkitService.responseRequired || PolkitService.waiting)
            return
        PolkitService.submit(field.text)
        field.text = ""
    }

    Behavior on reveal {
        NumberAnimation {
            duration: dialog.open ? 320 : 180
            easing.type: dialog.open ? Easing.OutCubic : Easing.InCubic
        }
    }

    onOpenChanged: {
        field.text = ""
        if (open)
            field.forceActiveFocus()
    }

    visible: open || reveal > 0.002
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "minimal:polkit"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Tint over the compositor blur; opaque enough without blur that the
    // windows behind are never readable (same rule as the power menu).
    Rectangle {
        anchors.fill: parent
        opacity: dialog.reveal
        color: Qt.alpha("#06060a", !SurfaceMaterial.backdropBlur ? SurfaceMaterial.unblurredOpacity
            : SurfaceMaterial.glass ? 0.42 : 0.84)
    }

    MouseArea {
        anchors.fill: parent
        enabled: dialog.open
        onClicked: PolkitService.cancel()
    }

    // The card: a centred column, like the lock screen's composition. The
    // lock badge, a small tracked kicker, polkit's sentence as the title,
    // whose password it wants, then the field and two equal buttons.
    Surface {
        id: card
        objectName: "polkit-card"
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: shake.offset
        width: Math.min(416, parent.width - Theme.space5 * 2)
        height: content.implicitHeight + dialog.padding * 2
        radius: Theme.radiusLarge + 6
        opacity: dialog.reveal
        scale: 0.96 + dialog.reveal * 0.04
        enabled: dialog.open

        // Clicks on the card stay on the card.
        MouseArea { anchors.fill: parent }

        QtObject {
            id: shake
            property real offset: 0
        }
        SequentialAnimation {
            id: shakeAnimation
            NumberAnimation { target: shake; property: "offset"; to: -9; duration: 50 }
            NumberAnimation { target: shake; property: "offset"; to: 8; duration: 70 }
            NumberAnimation { target: shake; property: "offset"; to: -5; duration: 60 }
            NumberAnimation { target: shake; property: "offset"; to: 0; duration: 60 }
        }
        Connections {
            target: PolkitService
            function onRejected(): void {
                if (!Config.appearance.reducedMotion && dialog.open)
                    shakeAnimation.restart()
                field.forceActiveFocus()
            }
            function onResponseRequiredChanged(): void {
                if (PolkitService.responseRequired && dialog.open)
                    field.forceActiveFocus()
            }
        }

        ColumnLayout {
            id: content
            anchors.fill: parent
            anchors.margins: dialog.padding
            spacing: 0

            // Lock badge.
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 52
                Layout.preferredHeight: 52
                radius: width / 2
                color: Qt.alpha(Theme.primary, 0.16)
                border.width: 1
                border.color: Qt.alpha(Theme.primary, 0.34)

                Text {
                    anchors.centerIn: parent
                    text: Icons.lock
                    color: Theme.primary
                    font.family: Icons.family
                    font.pixelSize: 22
                }
            }

            Text {
                objectName: "polkit-kicker"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 16
                // polkit's sentence already says what needs it; this says
                // what is asked.
                text: PolkitService.user === "root" ? "Administrator password" : "Password needed"
                color: Theme.surfaceVariantText
                font.family: Typefaces.headingSemiBold
                font.weight: Font.DemiBold
                font.pixelSize: 11
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.6
            }

            // polkit's own sentence; long ones wrap (centred), never clip.
            Text {
                objectName: "polkit-message"
                Layout.fillWidth: true
                Layout.topMargin: 8
                text: PolkitService.message
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                lineHeight: 1.12
                color: Theme.surfaceText
                font.family: Typefaces.softMedium
                font.weight: Font.Medium
                font.pixelSize: 18
            }

            Text {
                objectName: "polkit-user"
                Layout.fillWidth: true
                Layout.topMargin: 6
                visible: PolkitService.user.length > 0
                text: PolkitService.user === "root" ? "Enter the administrator (root) password"
                    : "Enter the password for " + PolkitService.user
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: 13
            }

            Rectangle {
                id: fieldFrame
                objectName: "polkit-field"
                Layout.fillWidth: true
                Layout.topMargin: 22
                Layout.preferredHeight: 46
                radius: height / 2
                color: Theme.fillSubtle
                border.width: 1
                border.color: PolkitService.errorText.length > 0 ? Qt.alpha(Theme.error, 0.7)
                    : field.activeFocus ? Qt.alpha(Theme.primary, 0.78) : Theme.hairline
                opacity: PolkitService.waiting ? 0.6 : 1

                Behavior on border.color { ColorAnimation { duration: Animations.fast } }

                Text {
                    id: fieldIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 17
                    anchors.verticalCenter: parent.verticalCenter
                    text: Icons.lock
                    color: field.activeFocus ? Theme.primary : Theme.surfaceVariantText
                    font.family: Icons.family
                    font.pixelSize: 15
                }

                TextInput {
                    id: field
                    anchors.left: fieldIcon.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: PolkitService.echo ? TextInput.Normal : TextInput.Password
                    passwordCharacter: "\u25cf"
                    clip: true
                    readOnly: !PolkitService.responseRequired || PolkitService.waiting
                    color: Theme.surfaceText
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: PolkitService.echo ? 15 : 12
                    font.letterSpacing: PolkitService.echo ? 0 : 3
                    focus: dialog.open
                    Accessible.role: Accessible.EditableText
                    Accessible.name: dialog.promptLabel
                    Accessible.passwordEdit: !PolkitService.echo
                    onTextChanged: if (text.length > 0) PolkitService.errorText = ""
                    Keys.onReturnPressed: dialog.submit()
                    Keys.onEnterPressed: dialog.submit()
                    Keys.onEscapePressed: PolkitService.cancel()
                }

                Text {
                    anchors.fill: field
                    verticalAlignment: Text.AlignVCenter
                    visible: field.text.length === 0
                    text: PolkitService.waiting ? "Checking\u2026" : dialog.promptLabel
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Qt.alpha(Theme.surfaceVariantText, 0.75)
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: 15
                }
            }

            // Reserved line, so a message does not make the card jump.
            Text {
                objectName: "polkit-status"
                Layout.fillWidth: true
                Layout.topMargin: 8
                Layout.preferredHeight: Math.max(implicitHeight, 17)
                text: PolkitService.errorText || PolkitService.infoText
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: PolkitService.errorText.length > 0 ? Theme.error : Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: 12
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 10
                spacing: 10

                Rectangle {
                    id: cancel
                    objectName: "polkit-cancel"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 42
                    radius: height / 2
                    color: cancelPointer.hovered ? Theme.fillHover : Theme.fillSubtle
                    border.width: 1
                    border.color: Theme.hairline
                    Accessible.role: Accessible.Button
                    Accessible.name: "Cancel"
                    Accessible.onPressAction: PolkitService.cancel()

                    Behavior on color { ColorAnimation { duration: Animations.fast } }

                    Text {
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: Theme.surfaceText
                        font.family: Typefaces.softMedium
                        font.weight: Font.Medium
                        font.pixelSize: 14
                    }

                    HoverHandler { id: cancelPointer; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: PolkitService.cancel() }
                }

                Rectangle {
                    id: confirm
                    objectName: "polkit-confirm"
                    readonly property bool ready: PolkitService.responseRequired && !PolkitService.waiting
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 42
                    radius: height / 2
                    color: confirmPointer.hovered && ready ? Qt.lighter(Theme.primary, 1.08) : Theme.primary
                    opacity: ready ? 1 : 0.55
                    Accessible.role: Accessible.Button
                    Accessible.name: "Authenticate"
                    Accessible.onPressAction: dialog.submit()

                    Behavior on color { ColorAnimation { duration: Animations.fast } }

                    Text {
                        anchors.centerIn: parent
                        text: PolkitService.waiting ? "Checking\u2026" : "Authenticate"
                        color: Theme.primaryText
                        font.family: Typefaces.softMedium
                        font.weight: Font.Medium
                        font.pixelSize: 14
                    }

                    HoverHandler { id: confirmPointer; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: dialog.submit() }
                }
            }
        }
    }
}
