import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

// The battery charge limit where you look at the battery (the Battery page),
// in the same pill style as the power mode chooser: Off and the levels this
// laptop's firmware takes (90, 80, 60 or a vendor mode's On). One row, as the
// card has no room to spare: where there is nothing to choose, the row says
// why, and a failed change shows its reason there for a few seconds. The
// gauge marks the level and the status line says "Charging to 80%".
// Settings, Power & Idle has the same choice plus "Charge to 100% once".
RowLayout {
    id: root

    // Pixel size helper of the page this sits on (Island text scaling).
    property var px: size => Config.island.expandedPixelSize(size, false)

    readonly property bool choosable: BatteryCareService.supported
        && BatteryCareService.options.length > 1
    readonly property string current: BatteryCareService.busy && BatteryCareService.pendingLimit.length > 0
        && BatteryCareService.pendingLimit !== "full"
        ? BatteryCareService.pendingLimit : BatteryCareService.limit
    // A failed change is told in place of the choices for a few seconds.
    property bool showingError: false
    readonly property bool showChoices: choosable && !showingError

    spacing: Theme.space2
    // A nested layout would otherwise take any spare height in the card.
    Layout.fillHeight: false
    Layout.preferredHeight: Math.round(root.px(Theme.textSmall) * 2.1)
    Layout.minimumHeight: Math.round(root.px(Theme.textSmall) * 1.7)

    onVisibleChanged: if (visible) BatteryCareService.refreshStatus(false)
    Component.onCompleted: if (visible) BatteryCareService.refreshStatus(false)

    Connections {
        target: BatteryCareService
        function onErrorChanged() {
            root.showingError = BatteryCareService.error.length > 0
            if (root.showingError)
                errorTimer.restart()
        }
    }
    Timer {
        id: errorTimer
        interval: 6000
        onTriggered: root.showingError = false
    }

    Kicker {
        text: "Limit"
        Layout.alignment: Qt.AlignVCenter
    }

    Rectangle {
        objectName: "charge-limit-chooser"
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.showChoices
        radius: height / 2
        color: Theme.fillSubtle
        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
        border.color: Theme.hairline
        opacity: BatteryCareService.busy ? 0.6 : 1

        Behavior on opacity { NumberAnimation { duration: Animations.fast } }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 2
            spacing: 2

            Repeater {
                model: BatteryCareService.options

                delegate: Rectangle {
                    id: option
                    required property var modelData
                    readonly property bool active: root.current === modelData.id

                    objectName: "charge-limit-" + modelData.id
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: height / 2
                    color: active ? Theme.fillSelected
                        : optionHover.hovered && !BatteryCareService.busy ? Theme.fillHover : "transparent"
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: "Charge limit " + modelData.label
                    Accessible.checked: active

                    Behavior on color { ColorAnimation { duration: Animations.fast } }

                    Text {
                        anchors.centerIn: parent
                        text: option.modelData.label
                        color: option.active ? Theme.surfaceText : Theme.surfaceVariantText
                        font.family: Typefaces.softMedium
                        font.weight: Font.Medium
                        font.pixelSize: root.px(Theme.textCaption)
                        font.features: { "tnum": 1 }
                    }

                    HoverHandler {
                        id: optionHover
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        enabled: !BatteryCareService.busy
                        onTapped: BatteryCareService.setLimit(option.modelData.id)
                    }
                }
            }
        }
    }

    // Why there is nothing to choose, or what went wrong.
    Text {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        objectName: "charge-limit-summary"
        visible: !root.showChoices
        text: BatteryCareService.summary
        color: BatteryCareService.error.length > 0 ? Theme.error : Theme.surfaceVariantText
        elide: Text.ElideRight
        font.family: Config.appearance.fontFamily
        font.pixelSize: root.px(Theme.textCaption)
    }
}
