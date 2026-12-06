pragma Singleton
import QtQuick

// The Zenith look for the greeter: the shell's poster typefaces, its Lucide
// icons, the wallpaper palette and the last weather the shell saw.
//
// The greeter runs as the sddm user and cannot read $HOME, so everything
// comes from two places it can read:
//   fonts/zenith/      Bebas Neue, Montserrat, Jost and lucide.ttf, copied
//                      into the installed theme by install.sh
//   /var/lib/zenith/   palette.qml (written by the native engine on every
//                      wallpaper change) and lock-status.qml (written by
//                      scripts/lock-status.sh snapshot whenever the shell
//                      refreshes the weather)
// Every value has a fallback, so a missing file only drops a detail.
QtObject {
    id: root

    readonly property string shared: "/var/lib/zenith"

    // Typefaces ------------------------------------------------------------
    readonly property FontLoader numeralLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/BebasNeue-Regular.ttf")
    }
    readonly property FontLoader headingLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/Montserrat-Bold.ttf")
    }
    readonly property FontLoader headingSemiBoldLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/Montserrat-SemiBold.ttf")
    }
    readonly property FontLoader softLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/Jost-Regular.ttf")
    }
    readonly property FontLoader softMediumLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/Jost-Medium.ttf")
    }
    readonly property FontLoader iconLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/zenith/lucide.ttf")
    }

    readonly property string numeral: numeralLoader.status === FontLoader.Ready
        ? numeralLoader.font.family : "Bebas Neue"
    readonly property string heading: headingLoader.status === FontLoader.Ready
        ? headingLoader.font.family : "Montserrat"
    readonly property string headingSemiBold: headingSemiBoldLoader.status === FontLoader.Ready
        ? headingSemiBoldLoader.font.family : heading
    readonly property string soft: softLoader.status === FontLoader.Ready
        ? softLoader.font.family : "Jost"
    readonly property string softMedium: softMediumLoader.status === FontLoader.Ready
        ? softMediumLoader.font.family : soft
    readonly property string icons: iconLoader.status === FontLoader.Ready
        ? iconLoader.font.family : "lucide"
    readonly property bool iconsReady: iconLoader.status === FontLoader.Ready

    // Lucide glyphs (the same codepoints the shell and hyprlock use)
    readonly property string iconLock: "\ue531"         // lock-keyhole
    readonly property string iconCaps: "\ue1e4"         // arrow-big-up
    readonly property string iconEnter: "\ue0a1"        // corner-down-left
    readonly property string iconSleep: "\ue11e"        // moon
    readonly property string iconRestart: "\ue148"      // rotate-ccw
    readonly property string iconPower: "\ue140"        // power
    readonly property string iconSpinner: "\ue10a"      // loader-circle
    readonly property string iconLeft: "\ue06e"         // chevron-left
    readonly property string iconRight: "\ue06f"        // chevron-right
    readonly property string iconUser: "\ue19f"         // user

    // Palette --------------------------------------------------------------
    readonly property Component paletteComponent: Qt.createComponent("file://" + shared + "/palette.qml")
    readonly property QtObject palette: paletteComponent.status === Component.Ready
        ? paletteComponent.createObject(root) : null

    readonly property color accent: palette ? palette.accent : "#c7c3ff"
    readonly property color text: "#f2f0f5"
    readonly property color muted: Qt.rgba(text.r, text.g, text.b, 0.62)
    readonly property color faint: Qt.rgba(text.r, text.g, text.b, 0.38)
    readonly property color critical: palette ? palette.error : "#ffb4ab"
    readonly property color glass: Qt.rgba(0.04, 0.04, 0.055, 0.42)
    readonly property color hairline: Qt.rgba(1, 1, 1, 0.16)

    // Weather snapshot -----------------------------------------------------
    readonly property Component statusComponent: Qt.createComponent("file://" + shared + "/lock-status.qml")
    readonly property QtObject status: statusComponent.status === Component.Ready
        ? statusComponent.createObject(root) : null

    function statusValue(name: string): string {
        return status && status[name] !== undefined ? String(status[name]) : ""
    }

    // Only a recent reading is worth showing; after a night off it would be
    // yesterday's weather.
    readonly property real weatherAge: status && Number(status.weatherUpdated) > 0
        ? Date.now() / 1000 - Number(status.weatherUpdated) : Infinity
    readonly property bool weatherFresh: weatherAge < 6 * 3600
        && statusValue("weatherTemperature").length > 0
    readonly property string weatherIcon: statusValue("weatherIcon")
    readonly property string weatherTemperature: statusValue("weatherTemperature")
    readonly property string weatherCondition: statusValue("weatherCondition")
    readonly property string weatherDetail: statusValue("weatherDetail")

    // Layout ---------------------------------------------------------------
    // One unit is a pixel on a 1080p screen; everything scales with height.
    function unit(height: real): real {
        return Math.max(0.6, height / 1080)
    }

    function greeting(date): string {
        const hour = date.getHours()
        return hour < 5 ? "Still up" : hour < 12 ? "Good morning"
            : hour < 17 ? "Good afternoon" : hour < 21 ? "Good evening" : "Good night"
    }
}
