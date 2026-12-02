import QtQuick
import "../core"
import "../services"

// Drip-style presentation of the native notification stack. The Rust engine
// supplies already-spring-sampled positions and opacities, so QML only places
// the cards on the existing island surface.
Item {
    id: root

    HoverHandler {
        onHoveredChanged: hovered ? NotificationBridge.hold()
            : NotificationBridge.release()
    }

    Repeater {
        // Index, not the card array itself: the daemon rewrites the snapshot
        // while a card is animating, and assigning a JS array as the model
        // resets every delegate on each rewrite. Binding through the index
        // keeps the delegates (and their countdown rings) alive; only card
        // add/remove changes the count.
        model: NotificationBridge.cards.length

        delegate: NotifyCard {
            required property int index
            modelData: NotificationBridge.cards[index]
        }
    }

    Text {
        visible: NotificationBridge.overflow > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: Config.notifications.cardHeight * Config.notifications.stackMax
            + Config.notifications.cardGap
        text: "+" + NotificationBridge.overflow + " more"
        color: Theme.surfaceVariantText
        font.family: Config.appearance.fontFamily
        font.pixelSize: Theme.textSmall
    }
}
