import QtQuick
import QtQuick.Layouts
import Quickshell
import "../core"
import "../services"

// One native-driven notification card. The engine owns motion; this component
// owns only the Quickshell-side rendering and click behaviour.
Item {
    id: root
    required property var modelData
    // Plain copies of the snapshot fields. While anything moves, the engine
    // publishes a new snapshot object up to 30 times a second, and a binding
    // on the object re-runs on every one (icon theme lookups, the history
    // search, rebuilding the action buttons). A string, number or bool
    // property only notifies when its value really changes, so those
    // bindings now re-run only when the card's content changes.
    readonly property real cardId: Number(modelData?.id || 0)
    readonly property real cardTimestamp: Number(modelData?.timestamp || 0)
    readonly property string cardApp: String(modelData?.app || "Application")
    readonly property string cardTitle: String(modelData?.title || "Notification")
    readonly property string cardBody: String(modelData?.body || "")
    readonly property string cardIconName: String(modelData?.icon || "")
    readonly property string cardImage: String(modelData?.image || "")
    readonly property bool cardCritical: !!modelData?.critical
    readonly property bool cardExiting: !!modelData?.exiting
    readonly property string actionLabelsKey: JSON.stringify(
        (modelData?.actionLabels || []).slice(0, 3))
    readonly property var actionLabels: JSON.parse(actionLabelsKey)
    // Buttons share what the title and body do not need (160 px kept for
    // them), so a label like "Browse directory" is not cut to "Browse di…"
    // while the text beside it still reads.
    readonly property real actionMaxWidth: actionLabels.length === 0 ? 0
        : Math.max(56, Math.min(112, (width - Theme.space3 * 3 - (showsIcon ? 44 + Theme.space3 : 0)
            - 160) / actionLabels.length - Theme.space1))
    Accessible.role: Accessible.Button
    Accessible.name: root.cardApp + ": " + root.cardTitle
    property bool hostHasDrip: false
    // Auto hide presents notifications as free-floating cards. There is no
    // resting pill to attach to, so no connector and no head offset.
    property bool detached: false

    // Guard action buttons while a card is changing identity or moving into
    // place, so an accidental click cannot answer the next notification.
    readonly property string cardKey: String(modelData?.key || "")
    property bool actionReady: false
    property real lastGateY: 0
    function delayActions(): void {
        actionReady = false
        actionGate.restart()
    }
    function admitAction(): bool {
        if (!actionReady) {
            actionGate.restart()
            return false
        }
        delayActions()
        return true
    }
    function activateCard(): void {
        if (!root.entry || !root.admitAction()) return
        if (!NotificationService.activate(root.entry))
            NotificationBridge.dismiss(root.entry.id, root.entry.timestamp)
    }
    function dismissCard(): void {
        if (root.entry && root.admitAction())
            NotificationBridge.dismiss(root.entry.id, root.entry.timestamp)
    }
    onCardKeyChanged: delayActions()
    readonly property real cardVersion: root.cardTimestamp
    onCardVersionChanged: delayActions()
    onYChanged: {
        if (Math.abs(y - lastGateY) >= 0.5) {
            lastGateY = y
            delayActions()
        }
    }
    Component.onCompleted: delayActions()
    Timer {
        id: actionGate
        interval: 400
        repeat: false
        onTriggered: root.actionReady = true
    }

    readonly property var entry: {
        const id = root.cardId
        const timestamp = root.cardTimestamp
        const history = NotificationService.history || []
        return history.find(candidate => candidate.id === id
            && candidate.timestamp === timestamp) || null
    }
    readonly property color accent: root.cardCritical
        ? Theme.error : Theme.primary
    readonly property var iconCandidates: NotificationService.iconCandidates(
        root.cardImage, root.cardIconName)
    property int iconAttempt: 0
    onIconCandidatesChanged: iconAttempt = 0
    readonly property string iconSource: iconCandidates[iconAttempt] || ""
    // No placeholder bell when the app sent no usable picture; critical
    // alerts keep their warning glyph.
    readonly property bool showsIcon: root.cardCritical
        || (iconSource.length > 0 && cardIcon.status !== Image.Error)

    // A small bead grows from the preceding surface, pinches free and
    // expands into a softly rounded card. The same path runs backward on dismissal/expiry.
    readonly property real morph: Math.max(0, Math.min(1, Number(modelData?.morph ?? 0)))
    readonly property real fall: smoothStep(0.02, 0.60, morph)
    readonly property real expansion: smoothStep(0.32, 0.88, morph)
    readonly property real contentOpacity: smoothStep(0.63, 0.92, morph)
    readonly property real remaining: Math.max(0, Math.min(1,
        Number(modelData?.remaining ?? 1)))
    // Countdown ring: the engine republishes `remaining` only when something
    // else changes (movement, a hold, an expiry), so a steady stack costs no
    // snapshot parsing. The card runs the clock itself from the last
    // published value and stops it while the stack is frozen (hover, lock)
    // or the card is still dropping in or leaving.
    //
    // Every ring step repaints the whole Island surface and makes the
    // compositor blur it again, so step about once per pixel of arc (a
    // 7 px radius is ~44 px round) and never more than 4 times a second:
    // 4 Hz for the default 5 s card instead of 10 Hz. Reduced motion steps
    // once a second.
    readonly property real timeoutMs: Number(modelData?.timeoutMs || 0)
    readonly property bool countdownRunning: timeoutMs > 0 && morph >= 1
        && !root.cardExiting && !NotificationBridge.frozen
    property real countdownBase: remaining
    property real countdownSince: 0
    property real shownRemaining: remaining
    function syncCountdown(): void {
        countdownBase = remaining
        countdownSince = Date.now()
        shownRemaining = remaining
    }
    onRemainingChanged: syncCountdown()
    onCountdownRunningChanged: syncCountdown()
    readonly property int countdownInterval: Config.appearance?.reducedMotion
        ? 1000 : Math.max(250, Math.min(1000, Math.round(timeoutMs / 44)))
    Timer {
        interval: root.countdownInterval
        repeat: true
        running: root.countdownRunning && root.visible
        onTriggered: root.shownRemaining = Math.max(0, root.countdownBase
            - (Date.now() - root.countdownSince) / root.timeoutMs)
    }
    readonly property real pillY: (root.detached
        ? -4 : (-Config.notifications.cardGap - 8)) * (1 - fall)
    readonly property color liquidColor: Qt.alpha(Theme.surfaceContainerHigh, 0.98)
    function smoothStep(start: real, end: real, value: real): real {
        const t = Math.max(0, Math.min(1, (value - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    x: Math.round((parent.width - width) / 2)
    y: (root.detached ? Config.notifications.cardGap
        : Config.island.dormantHeight + Config.island.restHeightIncrease
            + Config.notifications.cardGap) + Number(modelData?.y ?? 0)
    z: 100 - Number(modelData?.depth || 0)
    width: Number(modelData?.width ?? parent.width)
    height: Number(modelData?.height ?? 74)

    // Only the narrow connector is repainted; the pill is an antialiased
    // rectangle. This avoids redrawing a full-window liquid texture.
    Canvas {
        id: neck
        x: (root.width - width) / 2
        y: -Config.notifications.cardGap - 8
        width: 80
        height: Config.notifications.cardGap + 34
        visible: !root.detached && root.morph > 0 && root.morph < 0.62
        antialiasing: true
        property real progress: root.morph
        property real dropY: root.pillY
        property color ink: root.liquidColor
        onProgressChanged: requestPaint()
        onDropYChanged: requestPaint()
        onInkChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            const center = width / 2
            const sourceY = 8
            const endY = Math.max(sourceY + 1,
                Config.notifications.cardGap + 8 + dropY + 12)
            const pinch = Math.max(0, Math.min(1, (0.62 - progress) / 0.42))
            if (pinch <= 0) return
            const topWidth = 5 + 13 * pinch
            const endWidth = 3 + 9 * pinch
            const mid = (sourceY + endY) / 2
            ctx.fillStyle = ink
            ctx.beginPath()
            ctx.moveTo(center - topWidth, sourceY)
            ctx.bezierCurveTo(center - topWidth * 0.45, mid,
                center - endWidth * 0.45, mid, center - endWidth, endY)
            ctx.lineTo(center + endWidth, endY)
            ctx.bezierCurveTo(center + endWidth * 0.45, mid,
                center + topWidth * 0.45, mid, center + topWidth, sourceY)
            ctx.closePath()
            ctx.fill()
        }
    }

    Rectangle {
        id: card
        x: (root.width - width) / 2
        y: root.pillY
        width: 24 + (root.width - 24) * root.expansion
        height: 24 + (root.height - 24) * root.expansion
        // Start as a round bead, then settle into the shared surface radius.
        radius: (1 - root.expansion) * Math.min(width, height) / 2
            + root.expansion * Math.min(Theme.radiusLarge, height / 2)
        visible: root.morph > 0
        antialiasing: true
        color: root.liquidColor
        border.width: root.morph >= 0.8 && !root.hostHasDrip ? 1 : 0
        // A hairline, not an accent ring; only critical alerts carry colour.
        border.color: root.cardCritical ? Qt.alpha(Theme.error, 0.55)
            : Theme.hairline

        // Soft top sheen, matching the glass surfaces.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 1
            height: parent.height * 0.5
            radius: Math.max(0, parent.radius - 1)
            visible: root.expansion > 0.9
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.alpha("#ffffff", Theme.dark ? 0.05 : 0.18) }
                GradientStop { position: 1; color: "transparent" }
            }
        }
    }

    RowLayout {
            id: cardContent
            opacity: root.contentOpacity
            enabled: root.morph >= 0.92 && !root.cardExiting
            anchors.fill: parent
            anchors.margins: Theme.space3
            spacing: Theme.space3

            Rectangle {
                visible: root.showsIcon
                Layout.preferredWidth: 44
                Layout.preferredHeight: 44
                radius: Theme.radiusMedium
                color: root.cardCritical
                    ? Qt.alpha(Theme.error, 0.14) : Theme.fillSubtle
                border.width: 1
                border.color: root.cardCritical
                    ? Qt.alpha(Theme.error, 0.35) : Theme.hairline
                clip: true
                TapHandler { onTapped: root.activateCard() }

                Image {
                    id: cardIcon
                    anchors.fill: parent
                    anchors.margins: Theme.space2
                    source: root.iconSource
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                    // Apps send full-size pictures (a screenshot, a photo); decode them
                    // at twice the tile size rather than keeping every pixel.
                    sourceSize.width: 96
                    sourceSize.height: 96
                    // A broken picture falls through to the next candidate.
                    onStatusChanged: if (status === Image.Error) root.iconAttempt += 1
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.iconSource.length === 0
                        || cardIcon.status === Image.Error
                    text: Icons.alert
                    color: root.accent
                    font.family: Icons.family
                    font.pixelSize: Theme.iconMedium
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                TapHandler { onTapped: root.activateCard() }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space2

                    // App name as a quiet poster kicker.
                    Text {
                        Layout.fillWidth: true
                        text: root.cardApp.toUpperCase()
                        textFormat: Text.PlainText
                        color: Theme.surfaceVariantText
                        elide: Text.ElideRight
                        font.family: Typefaces.headingSemiBold
                        font.pixelSize: 9
                        font.letterSpacing: 1.3
                    }

                    Text {
                        visible: root.cardCritical
                        text: "CRITICAL"
                        color: Theme.error
                        font.family: Typefaces.heading
                        font.pixelSize: 9
                        font.letterSpacing: 1.3
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: root.cardTitle
                    textFormat: Text.PlainText
                    color: Theme.surfaceText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textBody
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.cardBody
                    textFormat: Text.PlainText
                    color: Theme.surfaceVariantText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.family: Config.appearance.fontFamily
                    font.pixelSize: Theme.textSmall
                }
            }

            // The engine carries up to three labeled actions.
            Row {
                visible: root.actionLabels.length > 0
                spacing: Theme.space1

                Repeater {
                    model: root.actionLabels

                    delegate: Rectangle {
                        required property string modelData
                        required property int index
                        Layout.alignment: Qt.AlignVCenter
                        width: Math.min(root.actionMaxWidth, actionText.implicitWidth + Theme.space4)
                        height: 28
                        radius: height / 2
                        Accessible.role: Accessible.Button
                        Accessible.name: modelData
                        color: actionPointer.hovered ? Theme.fillHover : Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline

                        Text {
                            id: actionText
                            anchors.fill: parent
                            anchors.margins: Theme.space1
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            text: parent.modelData
                            textFormat: Text.PlainText
                            color: Theme.surfaceText
                            font.family: Config.appearance.fontFamily
                            font.pixelSize: Theme.textSmall
                            font.weight: Font.Medium
                        }

                        HoverHandler { id: actionPointer }
                        TapHandler {
                            onTapped: {
                                if (root.entry && root.admitAction())
                                    NotificationService.invokeAction(root.entry,
                                        parent.index)
                            }
                        }
                    }
                }
            }

            Canvas {
                id: countdown
                Layout.preferredWidth: 18
                Layout.preferredHeight: 18
                property real fraction: root.shownRemaining
                property color ringColor: root.accent
                property bool paused: NotificationBridge.frozen
                Accessible.role: Accessible.StaticText
                // The ring itself steps at 4 Hz; accessibility clients do not
                // need every step. Announce whole seconds only, so a settled
                // card does not push four D-Bus property changes per second.
                readonly property int announcedSeconds: Math.ceil(fraction
                    * root.timeoutMs / 1000)
                Accessible.name: announcedSeconds + "s notification time remaining"
                    + (NotificationBridge.frozen ? ", paused" : "")
                onFractionChanged: requestPaint()
                onRingColorChanged: requestPaint()
                onPausedChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    const radius = Math.min(width, height) / 2 - 2
                    ctx.lineWidth = 2
                    ctx.lineCap = "round"
                    ctx.strokeStyle = Theme.track
                    ctx.beginPath()
                    ctx.arc(width / 2, height / 2, radius, 0, Math.PI * 2)
                    ctx.stroke()
                    if (fraction > 0) {
                        ctx.strokeStyle = ringColor
                        ctx.beginPath()
                        ctx.arc(width / 2, height / 2, radius, -Math.PI / 2,
                            -Math.PI / 2 + 2 * Math.PI * fraction, false)
                        ctx.stroke()
                    }
                    if (paused) {
                        ctx.fillStyle = ringColor
                        ctx.fillRect(width / 2 - 2.5, height / 2 - 2.5, 1.5, 5)
                        ctx.fillRect(width / 2 + 1, height / 2 - 2.5, 1.5, 5)
                    }
                }
            }

            Text {
                Layout.preferredWidth: 18
                text: Icons.x
                color: closePointer.hovered ? Theme.surfaceText : Theme.surfaceVariantText
                font.family: Icons.family
                font.pixelSize: 14
                horizontalAlignment: Text.AlignHCenter
                Accessible.role: Accessible.Button
                Accessible.name: "Dismiss notification"

                HoverHandler { id: closePointer }
                TapHandler {
                    onTapped: root.dismissCard()
                }
            }
    }

}
