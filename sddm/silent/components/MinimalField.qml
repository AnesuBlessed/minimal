import QtQuick
import QtQuick.Controls

// The lock screen's password field for the greeter: smoked glass with a
// faint hairline, a keyhole on the left and a Return keycap on the right.
// The accent only shows when something happens (Caps Lock, logging in) and
// red only after a wrong password, which also gives the field a short shake.
//
//   ┌──────────────────────────────────────┐
//   │ lock          Password          [ ↵ ] │
//   └──────────────────────────────────────┘
Item {
    id: field

    property real u: 1
    property string placeholder: "Password"
    property bool isPassword: true
    property bool capsLock: false
    property bool busy: false
    property bool failed: false
    property int inputMethodHints: Qt.ImhNone
    property alias text: textInput.text
    readonly property alias input: textInput

    signal accepted

    implicitWidth: 380 * u
    implicitHeight: 52 * u

    function shake(): void {
        if (Config.enableAnimations)
            shakeAnimation.restart()
    }

    readonly property color edgeColor: failed ? Minimal.critical
        : busy || capsLock ? Minimal.accent
        : textInput.activeFocus ? Qt.rgba(1, 1, 1, 0.3) : Minimal.hairline

    // A soft, wide shadow without a shader: two faint offset plates.
    Rectangle {
        anchors.fill: glass
        anchors.margins: -6 * field.u
        anchors.topMargin: -3 * field.u
        radius: glass.radius + 6 * field.u
        color: Qt.rgba(0, 0, 0, 0.12)
    }
    Rectangle {
        anchors.fill: glass
        anchors.margins: -2 * field.u
        anchors.topMargin: -1 * field.u
        radius: glass.radius + 2 * field.u
        color: Qt.rgba(0, 0, 0, 0.16)
    }

    Rectangle {
        id: glass
        width: parent.width
        height: parent.height
        radius: 8 * field.u
        color: Minimal.glass
        border.width: 1
        border.color: field.edgeColor
        Behavior on border.color {
            enabled: Config.enableAnimations
            ColorAnimation { duration: 180 }
        }
        transform: Translate { id: shakeOffset }

        // Keyhole, Caps Lock arrow or spinner
        Text {
            id: glyph
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 20 * field.u
            text: field.busy ? Minimal.iconSpinner : field.capsLock ? Minimal.iconCaps
                : field.isPassword ? Minimal.iconLock : Minimal.iconUser
            color: field.failed ? Minimal.critical : field.busy || field.capsLock ? Minimal.accent : Minimal.text
            opacity: field.busy || field.capsLock || field.failed ? 1 : 0.8
            font.family: Minimal.icons
            font.pixelSize: 17 * field.u
            RotationAnimation on rotation {
                running: field.busy && Config.enableAnimations
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
                onRunningChanged: if (!running) glyph.rotation = 0
            }
        }

        TextField {
            id: textInput
            anchors.fill: parent
            anchors.leftMargin: 52 * field.u
            anchors.rightMargin: 64 * field.u
            background: Item {}
            padding: 0
            verticalAlignment: TextInput.AlignVCenter
            horizontalAlignment: TextInput.AlignHCenter
            color: Minimal.text
            selectionColor: Qt.rgba(Minimal.accent.r, Minimal.accent.g, Minimal.accent.b, 0.35)
            selectedTextColor: Minimal.text
            placeholderText: ""
            echoMode: field.isPassword ? TextInput.Password : TextInput.Normal
            passwordCharacter: "•"
            inputMethodHints: field.inputMethodHints
            enabled: field.enabled && !field.busy
            font.family: field.isPassword && text.length > 0 ? Minimal.heading : Minimal.soft
            font.pixelSize: (field.isPassword && text.length > 0 ? 20 : 18) * field.u
            font.letterSpacing: field.isPassword && text.length > 0 ? 4 * field.u : 0
            // No caret: it would cut through the centred placeholder. The
            // placeholder breathes instead while the field waits for input.
            cursorDelegate: Item {}
            Accessible.name: field.placeholder
            onAccepted: field.accepted()
            onTextChanged: if (text.length > 0) field.failed = false
        }

        Text {
            anchors.centerIn: textInput
            visible: textInput.text.length === 0 && !textInput.preeditText
            text: field.placeholder
            color: Minimal.text
            opacity: 0.5
            font.family: Minimal.soft
            font.pixelSize: 18 * field.u
            SequentialAnimation on opacity {
                running: textInput.activeFocus && textInput.text.length === 0 && Config.enableAnimations
                loops: Animation.Infinite
                alwaysRunToEnd: true
                NumberAnimation { to: 0.28; duration: 1100; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0.5; duration: 1100; easing.type: Easing.InOutSine }
            }
        }

        // Return keycap; also a button, for mouse users.
        Rectangle {
            id: keycap
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: 12 * field.u
            width: 36 * field.u
            height: 28 * field.u
            radius: 5 * field.u
            color: keycapArea.containsMouse ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(1, 1, 1, 0.05)
            border.width: 1
            border.color: keycapArea.containsMouse ? Minimal.accent : Qt.rgba(1, 1, 1, 0.22)
            opacity: field.busy ? 0.4 : 1
            Accessible.role: Accessible.Button
            Accessible.name: "Log in"

            Text {
                anchors.centerIn: parent
                text: Minimal.iconEnter
                color: keycapArea.containsMouse ? Minimal.accent : Minimal.text
                font.family: Minimal.icons
                font.pixelSize: 13 * field.u
            }
            MouseArea {
                id: keycapArea
                anchors.fill: parent
                hoverEnabled: true
                enabled: !field.busy
                cursorShape: Qt.PointingHandCursor
                onClicked: field.accepted()
            }
        }
    }

    SequentialAnimation {
        id: shakeAnimation
        NumberAnimation { target: shakeOffset; property: "x"; to: -10 * field.u; duration: 60; easing.type: Easing.OutQuad }
        NumberAnimation { target: shakeOffset; property: "x"; to: 8 * field.u; duration: 80; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shakeOffset; property: "x"; to: -5 * field.u; duration: 70; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shakeOffset; property: "x"; to: 0; duration: 90; easing.type: Easing.OutQuad }
    }
}
