import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"

// One quiet row: icon, a thin level track and the value. Power profiles have
// no meaningful level, so they show the profile name and three position marks.
Item {
    id: root

    property string kind: "volume"
    property real level: 0
    property bool muted: false
    property string deviceName: ""

    readonly property bool microphone: kind === "microphone"
    readonly property bool brightness: kind === "brightness"
    readonly property bool powerProfile: kind === "powerProfile"
    readonly property bool silenced: muted && !brightness
    readonly property int profileIndex: level < 0.4 ? 0 : level > 0.85 ? 2 : 1
    readonly property string icon: powerProfile
        ? [Icons.leaf, Icons.gauge, Icons.zap][profileIndex]
        : brightness ? Icons.sun : microphone
        ? (muted ? Icons.micOff : Icons.mic)
        : (muted || level <= 0 ? Icons.volumeMute : level < 0.5 ? Icons.volumeLow : Icons.volume)
    readonly property string accessibleTitle: powerProfile ? deviceName + " power profile"
        : brightness ? "Brightness" : microphone ? "Microphone" : "Volume"

    Accessible.role: Accessible.Indicator
    Accessible.name: accessibleTitle
    Accessible.description: powerProfile ? "" : silenced ? "Muted"
        : Math.round(level * 100) + "%"

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space4 + 2
        anchors.rightMargin: Theme.space4 + 2
        spacing: Theme.space3

        Text {
            objectName: "osd-icon"
            Layout.alignment: Qt.AlignVCenter
            text: root.icon
            color: root.silenced ? Theme.error : Theme.surfaceText
            font.family: Icons.family
            font.pixelSize: Theme.iconSmall + 1
        }

        LevelTrack {
            visible: !root.powerProfile
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            implicitHeight: 4
            value: root.silenced ? 0 : root.level
            accent: Theme.surfaceText
        }

        Text {
            visible: root.powerProfile
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: root.deviceName
            color: Theme.surfaceText
            elide: Text.ElideRight
            font.family: Typefaces.softMedium
            font.pixelSize: Theme.textBody - 1
            font.weight: Font.Medium
        }

        Row {
            visible: root.powerProfile
            Layout.alignment: Qt.AlignVCenter
            spacing: 4
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    width: index === root.profileIndex ? 14 : 5
                    height: 5
                    radius: 2.5
                    color: index === root.profileIndex ? Theme.surfaceText
                        : Qt.alpha(Theme.surfaceVariantText, 0.3)
                }
            }
        }

        Text {
            visible: !root.powerProfile
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 30
            horizontalAlignment: Text.AlignRight
            text: root.silenced ? "Off" : Math.round(root.level * 100)
            font.features: { "tnum": 1 }
            color: Theme.surfaceVariantText
            font.family: Typefaces.numeral
            font.pixelSize: Theme.textSmall + 4
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 0.8
        }
    }
}
