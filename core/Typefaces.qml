pragma Singleton
import QtQuick

// Poster typefaces, used only where the date is shown as a poster (the
// Calendar card and the Dashboard date card; the lock screen uses the same
// fonts through fontconfig). Everyday UI text stays Inter.
//   numeral  Bebas Neue  tall condensed figures: the big day number
//   heading  Montserrat  wide geometric capitals: month, weekday, time
//   soft     Jost        round geometric text: greeting, weather lines
// All SIL OFL 1.1, subset to Latin; see assets/fonts/display/.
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
    readonly property FontLoader softLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/display/Jost-Regular.ttf")
    }
    readonly property FontLoader softMediumLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/display/Jost-Medium.ttf")
    }

    readonly property string numeral: numeralLoader.status === FontLoader.Ready
        ? numeralLoader.font.family : "Bebas Neue"
    readonly property string heading: headingBoldLoader.status === FontLoader.Ready
        ? headingBoldLoader.font.family : "Montserrat"
    readonly property string soft: softLoader.status === FontLoader.Ready
        ? softLoader.font.family : "Jost"
    // The lighter Montserrat and heavier Jost files may register under their
    // own style-named family ("Montserrat SemiBold"), depending on the Qt
    // version; use these with the matching font.weight.
    readonly property string headingSemiBold: headingSemiBoldLoader.status === FontLoader.Ready
        ? headingSemiBoldLoader.font.family : heading
    readonly property string softMedium: softMediumLoader.status === FontLoader.Ready
        ? softMediumLoader.font.family : soft
}
