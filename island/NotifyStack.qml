import QtQuick
import "../components"
import "../core"
import "../services"

// The head stays in place while liquid cards grow out of it and each other.
// With auto hide on there is no resting head: cards float on their own.
// The native engine owns the morph, countdown and queue clock.
Item {
    id: root
    signal openHistory()
    readonly property alias overflowItem: overflowBadge
    // Auto hide leaves no resting Island behind, so cards must not use a
    // leftover pill as their connector or border. Keep the Island body whenever
    // this stack would otherwise have nothing visible to replace it.
    readonly property bool detached: Config.island.autoHide
    readonly property bool hasVisibleContent: !root.detached
        || (NotificationBridge.cards || []).length > 0
        || NotificationBridge.overflow > 0
    readonly property int topInset: detached
        ? Config.notifications.cardGap
        : Config.island.dormantHeight + Config.island.restHeightIncrease
            + Config.notifications.cardGap

    // Match short-lived states (charger connected or music just paused)
    // even when the notification arrives partway through one.
    required property string restSlot
    Loader {
        id: notificationHead
        anchors.horizontalCenter: parent.horizontalCenter
        visible: !root.detached
        active: visible
        sourceComponent: IslandSurface {
            bodyWidth: Math.min(root.width, Math.max(Config.island.dormantWidth,
                Config.island.restMinimumWidth))
            height: Config.island.dormantHeight + Config.island.restHeightIncrease
            attached: Config.appearance.islandAttached
            radius: Theme.radiusLarge
            fillColor: Qt.alpha(Theme.surfaceContainerHigh, 0.98)
            plainMaterial: true
            outlineWidth: Config.island.borderEnabled
                && !(NotificationBridge.cards.length > 0
                    && Number(NotificationBridge.cards[0]?.morph || 0) < 0.62)
                ? Config.island.borderThickness : 0
            // Keep the familiar resting content visible above the drip instead of
            // replacing it with an empty bar. The head itself opens history.
            IslandDormant {
                id: restingContent
                slotKind: root.restSlot
                anchors.centerIn: parent
                width: parent.bodyWidth
                height: parent.height
                enabled: false
            }
            Accessible.role: Accessible.Button
            Accessible.name: "Open notification history"
            TapHandler { onTapped: root.openHistory() }
        }
    }

    Repeater {
        // Index, not the card array itself: the daemon rewrites the snapshot
        // while a card is animating, and assigning a JS array as the model
        // resets every delegate on each rewrite. Binding through the index
        // keeps the delegates alive; only card
        // add/remove changes the count.
        model: NotificationBridge.cards.length

        delegate: NotifyCard {
            required property int index
            modelData: NotificationBridge.cards[index]
            detached: root.detached
            hostHasDrip: !root.detached
                && index + 1 < NotificationBridge.cards.length
                && Number(NotificationBridge.cards[index + 1]?.morph || 0) < 0.62
        }
    }

    Rectangle {
        id: overflowBadge
        visible: NotificationBridge.overflow > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.topInset
            + (Config.notifications.cardHeight + Config.notifications.cardGap)
                * Config.notifications.stackMax
        width: overflowText.implicitWidth + 24
        height: 24
        radius: height / 2
        color: Qt.tint(Qt.alpha(Theme.surfaceContainerHigh, 0.96),
            overflowHover.hovered ? Theme.fillHover : "transparent")
        border.width: 1
        border.color: Theme.hairline
        Accessible.role: Accessible.Button
        Accessible.name: "Open notification history"
        Text {
            id: overflowText
            anchors.centerIn: parent
            text: "+" + NotificationBridge.overflow + " waiting"
            color: overflowHover.hovered ? Theme.surfaceText : Theme.surfaceVariantText
            font.family: Typefaces.softMedium
            font.pixelSize: Theme.textSmall
        }
        HoverHandler { id: overflowHover }
        TapHandler { onTapped: root.openHistory() }
    }
}
