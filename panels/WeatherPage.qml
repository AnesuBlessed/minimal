import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

// Weather detail, set like a poster. The first screen answers "what is it
// like now and over the next hours": the temperature as a big Bebas Neue
// figure in the one accent colour, the condition and a one-line outlook in
// Jost, then the hours as a temperature line and the four readings people
// check. The week, the sun's path and the rest sit one scroll below.
// Labels are tracked Montserrat capitals; everything else stays monochrome.
Item {
    id: root

    readonly property var hours: WeatherService.hourlyForecast.slice(0,
        Config.insights.hourlyPreviewCount)
    readonly property var days: WeatherService.forecast.slice(0,
        Config.insights.dailyPreviewCount)
    // The week's range, so each day's bar sits on a shared scale.
    readonly property real weekLow: days.length > 0
        ? Math.min.apply(null, days.map(day => day.low)) : 0
    readonly property real weekHigh: days.length > 0
        ? Math.max.apply(null, days.map(day => day.high)) : 1

    readonly property var readings: [
        { label: "Wind", value: Math.round(WeatherService.windSpeed).toString(),
            unit: "km/h", icon: Icons.arrowLeft,
            // The arrow points where the wind blows to (lucide's points west).
            rotation: WeatherService.windDirection + 270,
            detail: "from " + WeatherService.compassDirection(WeatherService.windDirection),
            level: Math.min(1, WeatherService.windSpeed / 60) },
        { label: "Humidity", value: WeatherService.humidity.toString(), unit: "%",
            icon: Icons.droplets, rotation: 0,
            detail: WeatherService.humidity < 30 ? "Dry"
                : WeatherService.humidity < 65 ? "Comfortable" : "Humid",
            level: WeatherService.humidity / 100 },
        { label: "Rain", value: WeatherService.precipitationChance.toString(), unit: "%",
            icon: Icons.cloudRain, rotation: 0,
            detail: WeatherService.precipitationChance >= 60 ? "Likely"
                : WeatherService.precipitationChance >= 30 ? "Possible" : "Unlikely",
            level: WeatherService.precipitationChance / 100 },
        { label: "UV index", value: WeatherService.uvIndex.toString(), unit: "",
            icon: Icons.sun, rotation: 0,
            detail: WeatherService.uvIndex >= 11 ? "Extreme"
                : WeatherService.uvIndex >= 8 ? "Very high"
                : WeatherService.uvIndex >= 6 ? "High"
                : WeatherService.uvIndex >= 3 ? "Moderate" : "Low",
            level: Math.min(1, WeatherService.uvIndex / 11) }
    ]
    readonly property var details: [
        { label: "Precipitation", value: WeatherService.precipitation.toFixed(1), unit: "mm",
            icon: Icons.cloudDrizzle,
            detail: WeatherService.precipitation > 0 ? "Falling now" : "Dry right now" },
        { label: "Visibility",
            value: WeatherService.visibilityDistance > 0
                ? (WeatherService.visibilityDistance / 1000).toFixed(1) : "—",
            unit: WeatherService.visibilityDistance > 0 ? "km" : "",
            icon: Icons.eye,
            detail: WeatherService.visibilityDistance >= 10000 ? "Clear"
                : WeatherService.visibilityDistance >= 4000 ? "Hazy"
                : WeatherService.visibilityDistance > 0 ? "Poor" : "Unavailable" },
        { label: "Pressure", value: Math.round(WeatherService.pressure).toString(), unit: "hPa",
            icon: Icons.gauge,
            detail: WeatherService.pressure >= 1022 ? "High"
                : WeatherService.pressure > 0 && WeatherService.pressure <= 1005 ? "Low" : "Steady" }
    ]

    // A one-line outlook for the next hours, read from the hourly forecast.
    readonly property string outlook: {
        const ahead = hours.slice(0, 12)
        if (ahead.length === 0)
            return WeatherService.feelsLikeLabel
        const wet = ahead.find(hour => hour.precipitation >= 50)
        if (wet)
            return wet === ahead[0] ? "Rain likely now" : "Rain likely around " + wet.time
        const showers = ahead.find(hour => hour.precipitation >= 25)
        if (showers)
            return showers === ahead[0] ? "A chance of rain now"
                : "A chance of rain around " + showers.time
        const now = WeatherService.temperatureInt
        const peak = ahead.reduce((best, hour) => hour.temperature > best.temperature ? hour : best)
        if (peak.temperature >= now + 2)
            return "Dry, warming to " + peak.temperature + "° by " + peak.time
        const dip = ahead.reduce((best, hour) => hour.temperature < best.temperature ? hour : best)
        if (dip.temperature <= now - 3)
            return "Dry, cooling to " + dip.temperature + "° by " + dip.time
        return "Dry for the next " + ahead.length + " hours"
    }

    // Wall-clock time for the sun's path; ticks only while the page shows.
    property date now: new Date()
    Timer {
        interval: 60000
        repeat: true
        running: root.visible && WeatherService.available
        triggeredOnStart: true
        onTriggered: root.now = new Date()
    }

    function px(size: real): real {
        return Config.island.expandedPixelSize(size, false)
    }

    Flickable {
        id: weatherScroll
        anchors.fill: parent
        visible: WeatherService.available
        contentWidth: width
        contentHeight: weatherContent.implicitHeight + Theme.space3
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: weatherContent
            width: weatherScroll.width - Theme.space3
            spacing: Theme.space3

            // Now: the poster
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.space1
                Layout.leftMargin: Theme.space2
                Layout.rightMargin: Theme.space1
                spacing: Theme.space5

                ColumnLayout {
                    Layout.alignment: Qt.AlignBottom
                    spacing: Theme.space2
                    Kicker {
                        text: Config.weather.locationName
                        color: Theme.surfaceText
                        size: Theme.textCaption
                        tracking: 0.2
                        font.family: Typefaces.heading
                        font.weight: Font.Bold
                    }
                    Row {
                        spacing: 2
                        PosterNumber {
                            id: heroNumber
                            text: WeatherService.temperatureInt.toString()
                            pixelSize: root.px(118)
                            color: Theme.primary
                            fadeFrom: 0.42
                            fadeTo: 1
                            fadeOpacity: 0.18
                        }
                        Text {
                            // Bebas Neue's degree sign sits at cap height.
                            y: -heroNumber.pixelSize * 0.16
                            text: "°"
                            color: Theme.primary
                            font.family: Typefaces.numeral
                            font.pixelSize: heroNumber.pixelSize * 0.6
                        }
                    }
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Config.weather.locationName + ", "
                        + WeatherService.temperatureLabel
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignBottom
                    Layout.fillWidth: true
                    Layout.bottomMargin: 2
                    spacing: 3
                    Text {
                        Layout.fillWidth: true
                        text: WeatherService.condition
                        color: Theme.surfaceText
                        elide: Text.ElideRight
                        font.family: Typefaces.softMedium
                        font.weight: Font.Medium
                        font.pixelSize: root.px(28)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.outlook
                        color: Theme.surfaceText
                        opacity: 0.86
                        elide: Text.ElideRight
                        font.family: Typefaces.soft
                        font.pixelSize: root.px(Theme.textBody + 1)
                    }
                    RowLayout {
                        Layout.topMargin: Theme.space1
                        spacing: Theme.space3
                        HeroFigure { label: "High"; value: Math.round(WeatherService.highTemperature) + "°" }
                        HeroFigure { label: "Low"; value: Math.round(WeatherService.lowTemperature) + "°" }
                        HeroFigure { label: "Feels"; value: Math.round(WeatherService.apparentTemperature) + "°" }
                    }
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    Layout.fillHeight: true
                    spacing: Theme.space2

                    Rectangle {
                        id: refreshForecast
                        Layout.alignment: Qt.AlignRight
                        implicitWidth: refreshRow.implicitWidth + Theme.space3
                        implicitHeight: refreshRow.implicitHeight + Theme.space1 * 2
                        radius: Theme.radiusSmall
                        color: refreshHover.hovered || activeFocus ? Theme.fillHover : "transparent"
                        border.width: activeFocus ? 1 : 0
                        border.color: Theme.primary
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: "Refresh weather"
                        Accessible.onPressAction: WeatherService.refresh()
                        Keys.onReturnPressed: WeatherService.refresh()
                        Keys.onEnterPressed: WeatherService.refresh()
                        Keys.onSpacePressed: WeatherService.refresh()

                        RowLayout {
                            id: refreshRow
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            Kicker {
                                text: "Updated " + Qt.formatTime(WeatherService.lastUpdated, "HH:mm")
                                color: refreshHover.hovered || refreshForecast.activeFocus
                                    ? Theme.surfaceText : Theme.surfaceVariantText
                            }
                            Text {
                                text: WeatherService.loading ? Icons.spinner : Icons.refresh
                                color: refreshHover.hovered || refreshForecast.activeFocus
                                    ? Theme.surfaceText : Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, true)
                                RotationAnimation on rotation {
                                    running: WeatherService.loading
                                        && !Config.appearance.reducedMotion
                                    loops: Animation.Infinite
                                    from: 0; to: 360; duration: 900
                                }
                            }
                        }
                        HoverHandler { id: refreshHover }
                        TapHandler { onTapped: { refreshForecast.forceActiveFocus(); WeatherService.refresh() } }
                    }

                    Item { Layout.fillHeight: true }

                    Text {
                        Layout.alignment: Qt.AlignRight
                        Layout.rightMargin: Theme.space1
                        text: WeatherService.icon
                        color: Theme.surfaceText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(58, true)
                    }
                }
            }

            // Next hours
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: hourly.implicitHeight + Theme.space3 * 2 + 2
                visible: root.hours.length > 0
                radius: Theme.radiusLarge
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Theme.hairline

                WeatherHourly {
                    id: hourly
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Theme.space2
                    anchors.rightMargin: Theme.space2
                    height: implicitHeight
                    hours: root.hours
                }
            }

            // The four readings worth a glance
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2
                Repeater {
                    model: root.readings
                    delegate: WeatherMetric {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        label: modelData.label
                        value: modelData.value
                        unit: modelData.unit
                        detail: modelData.detail
                        icon: modelData.icon
                        iconRotation: modelData.rotation
                        level: modelData.level
                    }
                }
            }

            // More: the week, the sun and the remaining readings
            SectionLabel { text: "This week" }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: dailyColumn.implicitHeight + Theme.space2 * 2
                visible: root.days.length > 0
                radius: Theme.radiusLarge
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Theme.hairline

                ColumnLayout {
                    id: dailyColumn
                    anchors.fill: parent
                    anchors.margins: Theme.space2
                    spacing: 0

                    Repeater {
                        model: root.days
                        delegate: Item {
                            id: dailyRow
                            required property var modelData
                            required property int index
                            readonly property bool today: index === 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: Theme.space2
                                anchors.rightMargin: Theme.space2
                                height: 1
                                visible: dailyRow.index < root.days.length - 1
                                color: Theme.hairline
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.space2
                                anchors.rightMargin: Theme.space2
                                spacing: Theme.space3
                                Kicker {
                                    Layout.preferredWidth: 64
                                    text: dailyRow.modelData.day
                                    size: Theme.textCaption
                                    tracking: 0.16
                                    color: dailyRow.today ? Theme.surfaceText : Theme.surfaceVariantText
                                    font.family: dailyRow.today ? Typefaces.heading : Typefaces.headingSemiBold
                                    font.weight: dailyRow.today ? Font.Bold : Font.DemiBold
                                }
                                Text {
                                    Layout.preferredWidth: 22
                                    horizontalAlignment: Text.AlignHCenter
                                    text: dailyRow.modelData.icon
                                    color: Theme.surfaceText
                                    font.family: Icons.family
                                    font.pixelSize: Config.island.expandedPixelSize(16, true)
                                }
                                Row {
                                    Layout.preferredWidth: 48
                                    spacing: 3
                                    visible: dailyRow.modelData.precipitation > 0
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: Icons.droplets
                                        color: Theme.surfaceVariantText
                                        font.family: Icons.family
                                        font.pixelSize: Config.island.expandedPixelSize(10, true)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: dailyRow.modelData.precipitation + "%"
                                        color: Theme.surfaceVariantText
                                        font.family: Config.appearance.fontFamily
                                        font.pixelSize: root.px(Theme.textCaption)
                                        font.features: { "tnum": 1 }
                                    }
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    Layout.preferredWidth: 30
                                    horizontalAlignment: Text.AlignRight
                                    text: dailyRow.modelData.low + "°"
                                    color: Theme.surfaceVariantText
                                    font.family: Typefaces.soft
                                    font.pixelSize: root.px(Theme.textBody)
                                }
                                Item {
                                    id: rangeTrack
                                    readonly property real span: Math.max(1, root.weekHigh - root.weekLow)
                                    function at(value: real): real {
                                        return width * (value - root.weekLow) / span
                                    }
                                    Layout.preferredWidth: 180
                                    Layout.preferredHeight: 10

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 4
                                        radius: 2
                                        color: Theme.track
                                    }
                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: rangeTrack.at(dailyRow.modelData.low)
                                        width: Math.max(height, rangeTrack.at(dailyRow.modelData.high) - x)
                                        height: 4
                                        radius: 2
                                        gradient: Gradient {
                                            orientation: Gradient.Horizontal
                                            GradientStop { position: 0; color: Qt.alpha(Theme.surfaceText, 0.35) }
                                            GradientStop { position: 1; color: Qt.alpha(Theme.surfaceText, 0.92) }
                                        }
                                    }
                                    // Today: where the temperature is right now.
                                    Rectangle {
                                        visible: dailyRow.today
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: Math.max(0, Math.min(rangeTrack.width,
                                            rangeTrack.at(WeatherService.temperature))) - width / 2
                                        width: 10
                                        height: 10
                                        radius: 5
                                        color: Theme.surfaceText
                                        border.width: 2
                                        border.color: Theme.surfaceContainer
                                    }
                                }
                                Text {
                                    Layout.preferredWidth: 30
                                    text: dailyRow.modelData.high + "°"
                                    color: Theme.surfaceText
                                    font.family: Typefaces.softMedium
                                    font.weight: Font.Medium
                                    font.pixelSize: root.px(Theme.textBody)
                                }
                            }
                        }
                    }
                }
            }

            SectionLabel { text: "Sun" }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: daylight.implicitHeight + Theme.space3 * 2
                radius: Theme.radiusLarge
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Theme.hairline

                WeatherDaylight {
                    id: daylight
                    anchors.fill: parent
                    anchors.margins: Theme.space3
                    anchors.leftMargin: Theme.space4
                    anchors.rightMargin: Theme.space4
                    sunrise: WeatherService.sunrise
                    sunset: WeatherService.sunset
                    now: root.now
                }
            }

            SectionLabel { text: "Details" }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2
                Repeater {
                    model: root.details
                    delegate: WeatherMetric {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        label: modelData.label
                        value: modelData.value
                        unit: modelData.unit
                        detail: modelData.detail
                        icon: modelData.icon
                    }
                }
            }
        }

        Rectangle {
            visible: weatherScroll.contentHeight > weatherScroll.height
            anchors.right: parent.right
            width: 2
            height: Math.max(24, parent.height * weatherScroll.visibleArea.heightRatio)
            y: parent.height * weatherScroll.visibleArea.yPosition
            radius: 1
            color: Qt.alpha(Theme.surfaceVariantText, 0.4)
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        visible: !WeatherService.available
        spacing: Theme.space3

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: WeatherService.loading ? Icons.spinner : Icons.cloud
            color: Theme.surfaceVariantText
            font.family: Icons.family
            font.pixelSize: Config.island.expandedPixelSize(36, true)
            RotationAnimation on rotation {
                running: WeatherService.loading
                    && !Config.appearance.reducedMotion
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
            }
        }
        Kicker {
            Layout.alignment: Qt.AlignHCenter
            text: Config.weather.locationName.length > 0 ? Config.weather.locationName : "Weather"
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: WeatherService.statusLabel
            color: Theme.surfaceText
            font.family: Typefaces.softMedium
            font.weight: Font.Medium
            font.pixelSize: root.px(Theme.textTitle)
        }
        Text {
            visible: !WeatherService.loading
            Layout.alignment: Qt.AlignHCenter
            id: retryForecast
            activeFocusOnTab: visible && WeatherService.configured
            Accessible.role: Accessible.Button
            Accessible.name: "Retry weather forecast"
            Accessible.onPressAction: if (WeatherService.configured) WeatherService.refresh()
            Keys.onReturnPressed: if (WeatherService.configured) WeatherService.refresh()
            Keys.onEnterPressed: if (WeatherService.configured) WeatherService.refresh()
            Keys.onSpacePressed: if (WeatherService.configured) WeatherService.refresh()
            text: WeatherService.configured
                ? "Retry forecast" : "Configure a location in Dashboard settings"
            color: Theme.primary
            font.underline: activeFocus
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textSmall)
            TapHandler {
                enabled: WeatherService.configured
                onTapped: { retryForecast.forceActiveFocus(); WeatherService.refresh() }
            }
        }
    }

    component SectionLabel: Kicker {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space2
        Layout.leftMargin: Theme.space2
    }

    // A small figure under the condition: "HIGH 26°".
    component HeroFigure: Row {
        id: figure
        property string label: ""
        property string value: ""
        spacing: 5
        Kicker {
            anchors.baseline: figureValue.baseline
            text: figure.label
        }
        Text {
            id: figureValue
            text: figure.value
            color: Theme.surfaceText
            font.family: Typefaces.softMedium
            font.weight: Font.Medium
            font.pixelSize: root.px(Theme.textBody + 1)
        }
    }
}
