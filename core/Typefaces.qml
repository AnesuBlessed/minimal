pragma Singleton
import QtQuick

// Inter for the Island's text and controls. Reserve Montserrat for
// navigation and headings, and Bebas Neue for clocks and key figures.
QtObject {
    id: root

    readonly property FontLoader numeralLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/display/BebasNeue-Regular.ttf")
    }
    readonly property FontLoader headingBoldLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/display/Montserrat-Bold.ttf")
    }
    readonly property FontLoader headingSemiBoldLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/display/Montserrat-SemiBold.ttf")
    }
    readonly property string numeral: numeralLoader.status === FontLoader.Ready
        ? numeralLoader.font.family : "Bebas Neue"
    readonly property string heading: headingBoldLoader.status === FontLoader.Ready
        ? headingBoldLoader.font.family : "Montserrat"
    readonly property string soft: Config.appearance.fontFamily
    readonly property string softMedium: soft
    readonly property string headingSemiBold: headingSemiBoldLoader.status === FontLoader.Ready
        ? headingSemiBoldLoader.font.family : heading
}
