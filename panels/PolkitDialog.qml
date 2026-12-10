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
    readonly property bool presentationTarget: HyprlandService.shouldPresentOn(monitor)
    readonly property bool open: PolkitService.active && presentationTarget
    property real reveal: open ? 1 : 0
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

    Surface {
        id: card
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: shake.offset
        width: Math.min(420, parent.width - Theme.space4 * 2)
        height: content.implicitHeight + Theme.space5 * 2
        radius: Theme.radiusLarge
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
            anchors.margins: Theme.space5
            spacing: Theme.space3

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space3

                Rectangle {
                    Layout.preferredWidth: 44
                    Layout.preferredHeight: 44
                    Layout.alignment: Qt.AlignTop
                    radius: Theme.radiusMedium
                    color: Qt.alpha(Theme.primary, 0.14)
                    border.width: 1
                    border.color: Qt.alpha(Theme.primary, 0.32)

                    Text {
                        anchors.centerIn: parent
                        text: Icons.lock
                        color: Theme.primary
                        font.family: Icons.family
                        font.pixelSize: Theme.iconMedium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        text: "AUTHENTICATION"
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.headingSemiBold
                        font.pixelSize: 9
                        font.letterSpacing: 1.3
                    }

                    // polkit's own sentence; long ones wrap, never clip.
                    Text {
                        Layout.fillWidth: true
                        text: PolkitService.message
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 4
                        elide: Text.ElideRight
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Theme.textBody
                        font.weight: Font.DemiBold
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: PolkitService.user.length > 0
                        text: PolkitService.user === "root"
                            ? "Enter the administrator (root) password"
                            : "Enter the password for " + PolkitService.user
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: Theme.textSmall
                    }
                }
            }

            Rectangle {
                id: fieldFrame
                Layout.fillWidth: true
                Layout.topMargin: Theme.space1
                Layout.preferredHeight: 40
                radius: height / 2
                color: Theme.fillSubtle
                border.width: 1
                border.color: PolkitService.errorText.length > 0 ? Qt.alpha(Theme.error, 0.7)
                    : field.activeFocus ? Qt.alpha(Theme.primary, 0.78) : Theme.hairline
                opacity: PolkitService.waiting ? 0.6 : 1

                Behavior on border.color { ColorAnimation { duration: Animations.fast } }

                TextInput {
                    id: field
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space4
                    anchors.rightMargin: Theme.space4
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: PolkitService.echo ? TextInput.Normal : TextInput.Password
                    passwordCharacter: "•"
                    readOnly: !PolkitService.responseRequired || PolkitService.waiting
                    color: Theme.surfaceText
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryText
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textBody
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
                    text: PolkitService.waiting ? "Checking…" : dialog.promptLabel
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Qt.alpha(Theme.surfaceVariantText, 0.7)
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textBody
                }
            }

            // Reserved line, so a message does not make the card jump.
            Text {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(implicitHeight, 16)
                text: PolkitService.errorText || PolkitService.infoText
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: PolkitService.errorText.length > 0 ? Theme.error : Theme.surfaceVariantText
                font.family: Config.appearance.fontFamily
                font.pixelSize: Theme.textSmall
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2

                Item { Layout.fillWidth: true }

                TextButton {
                    text: "Cancel"
                    implicitHeight: 34
                    onClicked: PolkitService.cancel()
                }

                Rectangle {
                    id: confirm
                    readonly property bool ready: PolkitService.responseRequired && !PolkitService.waiting
                    implicitWidth: confirmLabel.implicitWidth + Theme.space4 * 2
                    implicitHeight: 34
                    radius: height / 2
                    color: confirmPointer.hovered && ready ? Qt.lighter(Theme.primary, 1.08) : Theme.primary
                    opacity: ready ? 1 : 0.55
                    Accessible.role: Accessible.Button
                    Accessible.name: "Authenticate"
                    Accessible.onPressAction: dialog.submit()

                    Text {
                        id: confirmLabel
                        anchors.centerIn: parent
                        text: PolkitService.waiting ? "Checking…" : "Authenticate"
                        color: Theme.primaryText
                        font.family: Typefaces.softMedium
                        font.pixelSize: Theme.textSmall
                        font.weight: Font.Medium
                    }

                    HoverHandler { id: confirmPointer }
                    TapHandler { onTapped: dialog.submit() }
                }
            }
        }
    }
}
