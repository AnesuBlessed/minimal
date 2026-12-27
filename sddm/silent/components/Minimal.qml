pragma Singleton
import QtQuick

// The Minimal look for the greeter: the shell's poster typefaces, its Lucide
// icons, the wallpaper palette and the last weather the shell saw.
//
// The greeter runs as the sddm user and cannot read $HOME, so everything
// comes from two places it can read:
//   fonts/minimal/      Bebas Neue, Montserrat, Jost and lucide.ttf, copied
//                      into the installed theme by install.sh
//   /var/lib/minimal/   palette.qml (written by the native engine on every
//                      wallpaper change) and lock-status.qml (written by
//                      scripts/lock-status.sh snapshot at lock time; it holds
//                      only the weather block read below, one cached jq pass
//                      and no network/battery/media probes), both read as
//                      text, never executed
// Every value has a fallback, so a missing file only drops a detail.
QtObject {
    id: root

    readonly property string shared: "/var/lib/minimal"

    // Typefaces ------------------------------------------------------------
    readonly property FontLoader numeralLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/BebasNeue-Regular.ttf")
    }
    readonly property FontLoader headingLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/Montserrat-Bold.ttf")
    }
    readonly property FontLoader headingSemiBoldLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/Montserrat-SemiBold.ttf")
    }
    readonly property FontLoader softLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/Jost-Regular.ttf")
    }
    readonly property FontLoader softMediumLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/Jost-Medium.ttf")
    }
    readonly property FontLoader iconLoader: FontLoader {
        source: Qt.resolvedUrl("../fonts/minimal/lucide.ttf")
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

    // Shared files ---------------------------------------------------------
    // Both files are QML-shaped, but /var/lib/minimal belongs to the desktop
    // user, so the greeter never runs them: it reads them as text and picks
    // out literal `property <type> <name>: <value>` lines. Anything else in
    // the file is ignored. (File reads need QML_XHR_ALLOW_FILE_READ=1, which
    // install.sh sets in the greeter environment.)
    property var paletteValues: ({})
    property var statusValues: ({})

    function readValues(file: string, apply): void {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE)
                return
            apply(parseValues(request.responseText || ""))
        }
        try {
            request.open("GET", "file://" + shared + "/" + file)
            request.send()
        } catch (error) {
            apply({})
        }
    }

    function parseValues(text: string): var {
        const values = {}
        const pattern = /^\s*(?:readonly\s+)?property\s+(string|color|real|int)\s+([A-Za-z][A-Za-z0-9]*)\s*:\s*(.+?)\s*;?\s*$/
        for (const line of text.split("\n")) {
            const match = pattern.exec(line)
            if (!match)
                continue
            const raw = match[3]
            if (match[1] === "real" || match[1] === "int") {
                if (/^-?[0-9]+(\.[0-9]+)?$/.test(raw))
                    values[match[2]] = Number(raw)
            } else if (/^"(?:[^"\\]|\\.)*"$/.test(raw)) {
                try {
                    values[match[2]] = JSON.parse(raw)
                } catch (error) {
                }
            }
        }
        return values
    }

    function stringValue(values, name: string): string {
        return values && typeof values[name] === "string" ? values[name] : ""
    }

    function colorValue(values, name: string, fallback: color): color {
        const value = stringValue(values, name)
        return /^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value) ? value : fallback
    }

    Component.onCompleted: {
        readValues("palette.qml", values => root.paletteValues = values)
        readValues("lock-status.qml", values => root.statusValues = values)
    }

    // Palette --------------------------------------------------------------
    readonly property color accent: colorValue(paletteValues, "accent", "#c7c3ff")
    readonly property color text: "#f2f0f5"
    readonly property color muted: Qt.rgba(text.r, text.g, text.b, 0.62)
    readonly property color faint: Qt.rgba(text.r, text.g, text.b, 0.38)
    readonly property color critical: colorValue(paletteValues, "error", "#ffb4ab")
    readonly property color glass: Qt.rgba(0.04, 0.04, 0.055, 0.42)
    readonly property color hairline: Qt.rgba(1, 1, 1, 0.16)

    // Weather snapshot -----------------------------------------------------
    function statusValue(name: string): string {
        return stringValue(statusValues, name)
    }

    // A minute clock so an old reading drops out while the greeter is open.
    // No reading means no timer to wake for.
    property real nowSeconds: Date.now() / 1000
    readonly property Timer clock: Timer {
        interval: 60000
        repeat: true
        running: root.weatherUpdated > 0
        onTriggered: root.nowSeconds = Date.now() / 1000
    }

    // Only a recent reading is worth showing; after a night off it would be
    // yesterday's weather.
    readonly property real weatherUpdated: typeof statusValues.weatherUpdated === "number"
        ? statusValues.weatherUpdated : 0
    readonly property real weatherAge: weatherUpdated > 0 ? nowSeconds - weatherUpdated : Infinity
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
