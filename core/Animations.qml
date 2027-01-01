pragma Singleton
import QtQuick

QtObject {
    readonly property int fast: Config.animations.fast
    readonly property int normal: Config.animations.normal
    readonly property int large: Config.animations.large
    // Press feedback is quicker than a colour change: the control answers
    // before the finger lifts. Derived from `fast` so the user's motion
    // scale and reduced-motion setting still govern it.
    readonly property int press: Math.max(1, Math.round(fast * 0.6))
    // Slow ambient pulses (a charging battery) breathe rather than blink.
    readonly property int breathe: Config.appearance.reducedMotion ? 1
        : Math.round(1200 * Config.appearance.motionScale)
    // Emphasized surfaces (Island morph, dormant bar, cover art) land with
    // a long, soft settle: OutQuint's tail keeps decelerating gently right
    // to rest instead of stopping abruptly the way OutCubic does.
    readonly property int emphasizedEase: Easing.OutQuint
    readonly property int standardEase: Easing.OutQuart
}
