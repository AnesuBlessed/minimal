import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

// Weather detail, Quiet style. The first screen answers "what is it like
// now and over the next hours" — big temperature, the hourly strip and the
// three stats people actually check. The week and the remaining readings
// sit below under "More", one scroll away.
Item {
    id: root

    readonly property var keyMetrics: [
        { label: "Wind", value: WeatherService.windLabel, icon: Icons.wind },
        { label: "Humidity", value: WeatherService.humidity + "%", icon: Icons.droplets },
        { label: "Rain", value: WeatherService.precipitationChance + "%", icon: Icons.cloudRain }
    ]
    readonly property var moreMetrics: [
        { label: "Precipitation", value: WeatherService.precipitation.toFixed(1) + " mm",
            detail: "Falling now", icon: Icons.cloudDrizzle },
        { label: "UV index", value: WeatherService.uvIndex.toString(),
            detail: WeatherService.uvIndex >= 6 ? "Use sun protection"
                : WeatherService.uvIndex >= 3 ? "Moderate exposure" : "Low exposure",
            icon: Icons.sun },
        { label: "Visibility", value: WeatherService.visibilityLabel,
            detail: "Horizontal range", icon: Icons.eye },
        { label: "Pressure", value: WeatherService.pressureLabel,
            detail: "Surface pressure", icon: Icons.gauge },
        { label: "Sunrise", value: WeatherService.sunrise,
            detail: "Local time", icon: Icons.sunrise },
        { label: "Sunset", value: WeatherService.sunset,
            detail: "Local time", icon: Icons.sunset }
    ]
    readonly property var days: WeatherService.forecast.slice(0,
        Config.insights.dailyPreviewCount)
    // The week's range, so each day's bar sits on a shared scale.
    readonly property real weekLow: days.length > 0
        ? Math.min.apply(null, days.map(day => day.low)) : 0
    readonly property real weekHigh: days.length > 0
        ? Math.max.apply(null, days.map(day => day.high)) : 1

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

            // Now
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.space1
                Layout.leftMargin: Theme.space2
                spacing: Theme.space4

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: WeatherService.icon
                    color: Theme.surfaceText
                    font.family: Icons.family
                    font.pixelSize: Config.island.expandedPixelSize(44, true)
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 0
                    Text {
                        text: WeatherService.temperatureLabel
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(48)
                        font.weight: Font.Light
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        Layout.topMargin: -2
                        text: WeatherService.condition
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textBody)
                        font.weight: Font.Medium
                    }
                    Text {
                        text: WeatherService.feelsLikeLabel + "  ·  "
                            + WeatherService.highLowLabel
                        color: Theme.surfaceVariantText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textCaption)
                        font.features: { "tnum": 1 }
                    }
                }

                Item { Layout.fillWidth: true }

                ColumnLayout {
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    Layout.topMargin: Theme.space1
                    spacing: 2
                    Text {
                        Layout.alignment: Qt.AlignRight
                        text: Config.weather.locationName
                        color: Theme.surfaceText
                        font.family: Config.appearance.fontFamily
                        font.pixelSize: root.px(Theme.textBody)
                        font.weight: Font.Medium
                    }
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
                            Text {
                                text: "Updated " + Qt.formatTime(WeatherService.lastUpdated, "HH:mm")
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: root.px(Theme.textCaption)
                                font.features: { "tnum": 1 }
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
                }
            }

            // Next hours
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: hourlyColumn.implicitHeight + Theme.space3 * 2
                radius: Theme.radiusLarge
                color: Theme.fillSubtle
                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: Theme.hairline

                ColumnLayout {
                    id: hourlyColumn
                    anchors.fill: parent
                    anchors.margins: Theme.space3
                    spacing: Theme.space2

                    RowLayout {
                        Layout.fillWidth: true
                        Repeater {
                            model: WeatherService.hourlyForecast.slice(0,
                                Config.insights.hourlyPreviewCount)
                            delegate: ColumnLayout {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                spacing: 3
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.time
                                    color: index === 0 ? Theme.surfaceText : Theme.surfaceVariantText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textCaption)
                                    font.weight: index === 0 ? Font.Medium : Font.Normal
                                    font.features: { "tnum": 1 }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.icon
                                    color: Theme.surfaceText
                                    font.family: Icons.family
                                    font.pixelSize: Config.island.expandedPixelSize(16, true)
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.temperature + "°"
                                    color: Theme.surfaceText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textSmall)
                                    font.weight: Font.Medium
                                    font.features: { "tnum": 1 }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    // Keep the row height stable whether or not rain is due.
                                    opacity: modelData.precipitation > 0 ? 1 : 0
                                    text: modelData.precipitation + "%"
                                    color: Theme.primary
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textCaption - 1)
                                    font.features: { "tnum": 1 }
                                }
                            }
                        }
                    }
                }
            }

            // The three readings worth a glance
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space2
                Repeater {
                    model: root.keyMetrics
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        radius: Theme.radiusMedium
                        color: Theme.fillSubtle
                        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                        border.color: Theme.hairline
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.space3
                            anchors.rightMargin: Theme.space3
                            spacing: Theme.space2
                            Text {
                                text: modelData.icon
                                color: Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(Theme.iconSmall, true)
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: Theme.surfaceVariantText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: root.px(Theme.textSmall)
                            }
                            Text {
                                text: modelData.value
                                color: Theme.surfaceText
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: root.px(Theme.textSmall)
                                font.weight: Font.Medium
                                font.features: { "tnum": 1 }
                            }
                        }
                    }
                }
            }

            // More: the week and the remaining readings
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
                            Layout.fillWidth: true
                            Layout.preferredHeight: 30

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
                                Text {
                                    Layout.preferredWidth: 56
                                    text: dailyRow.modelData.day
                                    color: Theme.surfaceText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textSmall)
                                    font.weight: dailyRow.index === 0 ? Font.DemiBold : Font.Medium
                                }
                                Text {
                                    Layout.preferredWidth: 22
                                    horizontalAlignment: Text.AlignHCenter
                                    text: dailyRow.modelData.icon
                                    color: Theme.surfaceText
                                    font.family: Icons.family
                                    font.pixelSize: Config.island.expandedPixelSize(15, true)
                                }
                                Text {
                                    Layout.preferredWidth: 40
                                    text: dailyRow.modelData.precipitation > 0
                                        ? dailyRow.modelData.precipitation + "%" : ""
                                    color: Theme.primary
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textCaption)
                                    font.features: { "tnum": 1 }
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    Layout.preferredWidth: 30
                                    horizontalAlignment: Text.AlignRight
                                    text: dailyRow.modelData.low + "°"
                                    color: Theme.surfaceVariantText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textSmall)
                                    font.features: { "tnum": 1 }
                                }
                                Rectangle {
                                    id: rangeTrack
                                    readonly property real span: Math.max(1, root.weekHigh - root.weekLow)
                                    Layout.preferredWidth: 150
                                    Layout.preferredHeight: 4
                                    radius: 2
                                    color: Theme.track
                                    Rectangle {
                                        x: parent.width * (dailyRow.modelData.low - root.weekLow) / rangeTrack.span
                                        width: Math.max(parent.height, parent.width
                                            * (dailyRow.modelData.high - dailyRow.modelData.low) / rangeTrack.span)
                                        height: parent.height
                                        radius: 2
                                        color: Theme.surfaceText
                                        opacity: 0.8
                                    }
                                }
                                Text {
                                    Layout.preferredWidth: 30
                                    text: dailyRow.modelData.high + "°"
                                    color: Theme.surfaceText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: root.px(Theme.textSmall)
                                    font.weight: Font.Medium
                                    font.features: { "tnum": 1 }
                                }
                            }
                        }
                    }
                }
            }

            SectionLabel { text: "Details" }

            GridLayout {
                Layout.fillWidth: true
                columns: 3
                columnSpacing: Theme.space2
                rowSpacing: Theme.space2

                Repeater {
                    model: root.moreMetrics
                    delegate: WeatherMetric {
                        required property var modelData
                        Layout.fillWidth: true
                        label: modelData.label
                        value: modelData.value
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
            font.pixelSize: Config.island.expandedPixelSize(32, true)
            RotationAnimation on rotation {
                running: WeatherService.loading
                    && !Config.appearance.reducedMotion
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
            }
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: WeatherService.statusLabel
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: root.px(Theme.textBody)
            font.weight: Font.Medium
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

    component SectionLabel: Text {
        Layout.fillWidth: true
        Layout.topMargin: Theme.space1
        Layout.leftMargin: Theme.space1
        color: Theme.surfaceVariantText
        font.family: Config.appearance.fontFamily
        font.pixelSize: root.px(Theme.textCaption)
        font.weight: Font.Medium
    }
}
