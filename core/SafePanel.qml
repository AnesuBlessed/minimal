import QtQuick
import Quickshell
import Quickshell.Wayland

// Builds one top-level part of the shell (the Island, the power menu, the
// password dialog, ...) from its file instead of naming its type in
// shell.qml. A mistake in that file (a typo, a missing property, a function
// named after a JavaScript global) then costs only that part: Quickshell
// stops the whole shell when any file it compiles up front is broken, so
// before this one bad page took the Island, the power menu and the password
// prompt down together.
//
// The part that failed is named in a notification and in the shell's log
// (minimal-doctor collects both); everything else keeps working. A part that
// is always on screen (the Island, which also shows the notifications) sets
// `showOnScreen`: its place then holds a small notice saying what happened.
//
//   SafePanel {
//       label: "The power menu"
//       source: Qt.resolvedUrl("panels/PowerOverlay.qml")
//       properties: ({ screen: modelData })
//   }
//
// `object` is the built part (null until built, or when it failed).
QtObject {
    id: root

    property url source
    // Shown to people: "The Island", "The power menu".
    property string label: "Part of the shell"
    // Initial properties, set before the part completes (screen, ...).
    property var properties: ({})
    property QtObject object: null
    property string error: ""
    // Several screens build the same part; only one of them notifies.
    property bool notify: true
    // Put a notice where the part would be (needs properties.screen).
    property bool showOnScreen: false
    property QtObject notice: null

    Component.onCompleted: build()

    function build(): void {
        if (object || String(source) === "")
            return
        const component = Qt.createComponent(source, Component.PreferSynchronous)
        if (component.status === Component.Error) {
            fail(component.errorString())
            return
        }
        const made = component.createObject(root, properties)
        if (!made) {
            fail(component.errorString() || "it could not be created")
            return
        }
        error = ""
        object = made
    }

    function fail(message: string): void {
        error = message.trim()
        console.warn("Minimal: " + label + " could not load; the rest of the shell keeps running.\n"
            + error)
        if (showOnScreen && properties.screen && !notice)
            notice = noticeComponent.createObject(root, { screen: properties.screen })
        if (!notify)
            return
        Quickshell.execDetached(["notify-send", "-a", "Minimal", "-u", "critical",
            "-i", "dialog-warning", label + " could not load",
            "The rest of the shell keeps running. Run minimal-doctor for the details."])
    }

    property Component noticeComponent: Component {
        PanelWindow {
            id: noticeWindow
            anchors.top: true
            margins.top: Theme.space2
            implicitWidth: noticePill.width
            implicitHeight: noticePill.height
            exclusiveZone: 0
            color: "transparent"
            WlrLayershell.namespace: "minimal-safe-notice"
            WlrLayershell.layer: WlrLayer.Top

            Rectangle {
                id: noticePill
                width: noticeText.implicitWidth + Theme.space5 * 2
                height: noticeText.implicitHeight + Theme.space3 * 2
                radius: height / 2
                color: Theme.surfaceContainer
                border.width: 1
                border.color: Theme.hairline

                Text {
                    id: noticeText
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.PlainText
                    text: root.label + " could not load\nEverything else works. Run minimal-doctor for the details."
                    color: Theme.surfaceText
                    font.family: Typefaces.soft
                    font.pixelSize: Theme.textBody
                    lineHeight: 1.15
                }

                // A click puts it away; the next login tries again.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: noticeWindow.visible = false
                }
            }
        }
    }
}
