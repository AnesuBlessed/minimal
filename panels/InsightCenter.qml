import QtQuick
import QtQuick.Layouts
import "../core"
import "../services"

Item {
    id: root

    property string selectedPage: "weather"
    signal pageRequested(string page)

    readonly property var pages: [
        { id: "weather", label: "Weather", icon: Icons.cloud },
        { id: "calendar", label: "Calendar", icon: Icons.calendar },
        { id: "media-center", label: "Media", icon: Icons.disc },
        { id: "system", label: "System", icon: Icons.memory },
        { id: "battery", label: "Battery", icon: Icons.battery }
    ]
    readonly property int pageIndex: Math.max(0,
        pages.findIndex(option => option.id === selectedPage))


    onSelectedPageChanged: pageReveal.restart()

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space2

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            radius: Theme.radiusMedium
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            RowLayout {
                anchors.fill: parent
                anchors.margins: 3
                spacing: 3

                Repeater {
                    model: root.pages
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool selected:
                            modelData.id === root.selectedPage
                        visible: modelData.id !== "battery"
                            || BatteryService.available
                        Layout.fillWidth: visible
                        Layout.fillHeight: true
                        radius: height / 2
                        color: selected ? Theme.fillSelected
                            : tabHover.hovered ? Theme.fillHover : "transparent"

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            // Keep both glyph and label inside small tabs at high text scales.
                            scale: Math.min(1, Math.max(0, parent.width - 8) / Math.max(1, implicitWidth),
                                Math.max(0, parent.height - 6) / Math.max(1, implicitHeight))
                            Text {
                                text: modelData.icon
                                color: selected ? Theme.surfaceText
                                    : Theme.surfaceVariantText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(12, true)
                            }
                            Text {
                                text: modelData.label
                                color: selected ? Theme.surfaceText
                                    : Theme.surfaceVariantText
                                font.family: Typefaces.headingSemiBold
                                font.pixelSize: Config.island.expandedPixelSize(9, false)
                                font.weight: Font.DemiBold
                                font.capitalization: Font.AllUppercase
                                font.letterSpacing: 1.2
                            }
                        }

                        activeFocusOnTab: visible
                        Accessible.role: Accessible.PageTab
                        Accessible.name: modelData.label
                        border.width: activeFocus ? 1 : 0
                        border.color: Theme.primary
                        Keys.onReturnPressed: root.pageRequested(modelData.id)
                        Keys.onEnterPressed: root.pageRequested(modelData.id)
                        Keys.onSpacePressed: root.pageRequested(modelData.id)
                        HoverHandler { id: tabHover }
                        TapHandler { onTapped: root.pageRequested(modelData.id) }
                        Behavior on color {
                            ColorAnimation { duration: Animations.fast }
                        }
                    }
                }
            }
        }

        Item {
            id: pageContent
            Layout.fillWidth: true
            Layout.fillHeight: true

            // One page is built per tab, and a page stays built for the rest
            // of the shell's life once visited, until its parent is evicted. The old StackLayout created
            // Weather, Calendar, Media, System and Battery together the first
            // time any insight opened — five pages of charts and lists for
            // one that is actually on screen, which is where the long stall
            // came from on low-end hardware.
            property var visited: ({})
            Component.onCompleted: markVisited(root.selectedPage)

            function markVisited(id: string): void {
                if (visited[id])
                    return
                const next = Object.assign({}, visited)
                next[id] = true
                visited = next
            }

            Connections {
                target: root
                function onSelectedPageChanged(): void {
                    pageContent.markVisited(root.selectedPage)
                }
            }

            Loader {
                anchors.fill: parent
                objectName: "page-weather"
                active: root.selectedPage === "weather" || pageContent.visited.weather === true
                visible: root.selectedPage === "weather"
                sourceComponent: WeatherPage {}
            }

            Loader {
                anchors.fill: parent
                objectName: "page-calendar"
                active: root.selectedPage === "calendar" || pageContent.visited.calendar === true
                visible: root.selectedPage === "calendar"
                sourceComponent: CalendarPage {}
            }

            Loader {
                anchors.fill: parent
                objectName: "page-media-center"
                active: root.selectedPage === "media-center" || pageContent.visited["media-center"] === true
                visible: root.selectedPage === "media-center"
                sourceComponent: MediaPage {}
            }

            Loader {
                anchors.fill: parent
                objectName: "page-system"
                active: root.selectedPage === "system" || pageContent.visited.system === true
                visible: root.selectedPage === "system"
                sourceComponent: SystemPage {}
            }

            Loader {
                anchors.fill: parent
                objectName: "page-battery"
                active: root.selectedPage === "battery" || pageContent.visited.battery === true
                visible: root.selectedPage === "battery"
                sourceComponent: BatteryPage {}
            }
        }
    }

    Connections {
        target: BatteryService
        function onAvailableChanged(): void {
            if (!BatteryService.available && root.selectedPage === "battery")
                root.pageRequested("weather")
        }
    }

    NumberAnimation {
        id: pageReveal
        target: pageContent
        property: "opacity"
        from: 0.42
        to: 1
        duration: Config.insights.pageTransition
        easing.type: Animations.emphasizedEase
    }
}
