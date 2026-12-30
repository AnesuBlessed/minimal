import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../core"
import "DisplayModel.js" as DisplayModel

// A single Minimal-owned preset per connector. Applying remains an explicit
// guarded preview; it does not edit the compositor's startup configuration.
Rectangle {
    id: root
    property bool active: false
    property bool initialized: false
    property var display: null
    property bool snapshotValid: false
    property bool previewing: false
    property bool controllerBusy: false
    property string selectedName: display?.name || ""
    property string requestName: ""
    property string operation: ""
    property string output: ""
    property string errorOutput: ""
    property string message: ""
    property string profileState: "loading"
    property var profile: null
    property string revision: ""
    property string pendingConfirmation: ""
    property bool inFlight: false
    property bool reloadAfter: false
    readonly property bool saved: profileState === "saved"
    readonly property bool profileValid: validProfile(profile)
    readonly property bool editableDisplay: display !== null && !display.mirrored
    readonly property string helperPath: Quickshell.shellDir + "/scripts/displayctl.sh"
    signal previewRequested(string outputName)

    function validProfile(value): bool {
        return value && typeof value === "object" && value.name === selectedName
            && typeof value.mode === "string"
            && /^\d{1,5}x\d{1,5}@\d{1,3}(?:\.\d{1,5})?Hz$/.test(value.mode)
            && [value.x, value.y, value.scale, value.transform].every(Number.isFinite)
            && value.scale >= 0.25 && value.scale <= 8
            && Number.isInteger(value.transform) && value.transform >= 0 && value.transform <= 7
    }
    function run(action: string): void {
        if (!active || !selectedName) return
        if ((action === "profile-save" || action === "preview-profile") && display?.mirrored) {
            message = action === "profile-save"
                ? "Stop mirroring before saving a display preset."
                : "Stop mirroring before applying a saved preset."
            return
        }
        if (profileQuery.running || inFlight) {
            if (action === "profile-get") reloadAfter = true
            return
        }
        if (action !== "profile-get" && (!snapshotValid || previewing || controllerBusy)) return
        operation = action
        requestName = selectedName
        output = ""
        errorOutput = ""
        message = ""
        inFlight = true
        profileQuery.command = action === "profile-get"
            ? [helperPath, action, requestName]
            : [helperPath, action, requestName, revision]
        profileQuery.running = true
    }
    function reload(): void {
        if (initialized && active && selectedName) run("profile-get")
    }
    function requestSave(): void {
        if (saved) pendingConfirmation = "profile-save"
        else run("profile-save")
    }
    function requestRemove(): void { pendingConfirmation = "profile-delete" }
    function confirm(): void {
        const action = pendingConfirmation
        pendingConfirmation = ""
        if (action === "profile-save" || action === "profile-delete") run(action)
    }
    onSelectedNameChanged: {
        profile = null
        revision = ""
        profileState = "loading"
        message = ""
        pendingConfirmation = ""
        reload()
    }
    onActiveChanged: reload()
    Component.onCompleted: {
        initialized = true
        reload()
    }

    Process {
        id: profileQuery
        stdout: StdioCollector { onStreamFinished: root.output = text }
        stderr: StdioCollector { onStreamFinished: root.errorOutput = text.trim() }
        onExited: code => {
            root.inFlight = false
            const completedName = root.requestName
            const completedOperation = root.operation
            if (completedName === root.selectedName) {
                if (code === 0) {
                    try {
                        const result = JSON.parse(root.output)
                        if ((result.state !== "saved" && result.state !== "absent")
                                || typeof result.revision !== "string"
                                || !/^(absent|[0-9a-f]{64})$/.test(result.revision))
                            throw new Error("unexpected state")
                        root.revision = result.revision
                        root.profile = result.profile || null
                        root.profileState = result.state
                        if (completedOperation === "profile-save")
                            root.message = "Saved. Apply it manually on a future session."
                        else if (completedOperation === "profile-delete")
                            root.message = "Saved preset removed."
                    } catch (error) {
                        root.profileState = "error"
                        root.message = "Could not read saved preset information."
                    }
                } else {
                    root.profileState = "error"
                    root.message = root.errorOutput || "Saved preset operation failed."
                }
            } else {
                root.reloadAfter = true
            }
            if (root.reloadAfter) {
                root.reloadAfter = false
                Qt.callLater(root.reload)
            }
        }
        onRunningChanged: {
            if (!running && root.inFlight) {
                root.inFlight = false
                root.profileState = "error"
                root.message = "Could not start the display control helper."
                if (root.reloadAfter || root.requestName !== root.selectedName) {
                    root.reloadAfter = false
                    Qt.callLater(root.reload)
                }
            }
        }
    }

    implicitHeight: body.implicitHeight + Theme.space3 * 2
    radius: Theme.radiusMedium
    color: Theme.fillSubtle
    border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
    border.color: Theme.hairline
    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: Theme.space3
        spacing: Theme.space2
        Text {
            text: "Saved display preset"
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textBody, false)
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: "One preset per connector. Preview after a restart."
            color: Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            Layout.fillWidth: true
            text: !root.selectedName ? "Select an active display above."
                : root.profileState === "loading" ? "Checking for a saved preset…"
                : root.profileState === "error" ? "Saved preset unavailable."
                : !root.saved ? "No preset saved for " + root.selectedName + "."
                : !root.profileValid ? "Saved data is invalid; replace or remove it."
                : root.profile.mode + " · " + root.profile.scale + "× · "
                    + DisplayModel.orientation(root.profile.transform) + " · "
                    + root.profile.x + ", " + root.profile.y
            textFormat: Text.PlainText
            color: Theme.surfaceText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: !!root.display?.mirrored
            Layout.fillWidth: true
            text: "Stop mirroring this display before saving or applying a preset."
            color: Theme.warning
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: root.message.length > 0
            Layout.fillWidth: true
            text: root.message
            textFormat: Text.PlainText
            color: root.profileState === "error" ? Theme.error : Theme.surfaceVariantText
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Text {
            visible: root.pendingConfirmation.length > 0
            Layout.fillWidth: true
            text: root.pendingConfirmation === "profile-save"
                ? "Replace this display's existing saved preset?"
                : "Remove this display's saved preset?"
            color: Theme.warning
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
            wrapMode: Text.WordWrap
        }
        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.space1
            ProfileButton {
                label: root.saved ? "Replace saved" : "Save current"
                visible: root.pendingConfirmation.length === 0
                enabled: root.active && root.selectedName.length > 0 && root.snapshotValid
                    && root.editableDisplay && !root.inFlight && !root.previewing && !root.controllerBusy
                    && root.profileState !== "loading" && root.profileState !== "error"
                onActivated: root.requestSave()
            }
            ProfileButton {
                label: "Preview saved"
                visible: root.pendingConfirmation.length === 0 && root.saved
                enabled: root.active && root.snapshotValid && root.profileValid
                    && root.editableDisplay && !root.inFlight && !root.previewing && !root.controllerBusy
                onActivated: root.previewRequested(root.selectedName)
            }
            ProfileButton {
                label: "Remove"
                visible: root.pendingConfirmation.length === 0 && root.saved
                enabled: root.active && !root.inFlight && !root.previewing && !root.controllerBusy
                onActivated: root.requestRemove()
            }
            ProfileButton {
                label: root.pendingConfirmation === "profile-save" ? "Confirm replace" : "Confirm remove"
                visible: root.pendingConfirmation.length > 0
                enabled: root.active && !root.inFlight && !root.previewing && !root.controllerBusy
                    && (root.pendingConfirmation !== "profile-save" || root.editableDisplay)
                onActivated: root.confirm()
            }
            ProfileButton {
                label: "Cancel"
                visible: root.pendingConfirmation.length > 0
                onActivated: root.pendingConfirmation = ""
            }
            ProfileButton {
                label: "Retry"
                visible: root.profileState === "error" && root.pendingConfirmation.length === 0
                enabled: root.active && !root.inFlight
                onActivated: root.reload()
            }
        }
    }

    component ProfileButton: Rectangle {
        id: button
        property string label: ""
        signal activated()
        width: buttonLabel.implicitWidth + Theme.space3 * 2
        height: 30
        radius: Theme.radiusSmall
        opacity: enabled ? 1 : 0.45
        color: buttonHover.hovered || activeFocus ? Theme.fillSelected
            : Theme.fillSubtle
        border.width: 1
        border.color: activeFocus ? Theme.primary : Theme.hairline
        activeFocusOnTab: enabled && visible
        Accessible.role: Accessible.Button
        Accessible.name: label
        Text { id: buttonLabel; anchors.centerIn: parent; text: button.label
            color: Theme.surfaceText; font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false) }
        HoverHandler { id: buttonHover }
        TapHandler { onTapped: { button.forceActiveFocus(); button.activated() } }
        Keys.onReturnPressed: button.activated()
        Keys.onEnterPressed: button.activated()
        Keys.onSpacePressed: button.activated()
    }
}
