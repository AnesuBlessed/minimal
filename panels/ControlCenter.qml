import QtQuick
import QtQuick.Layouts
import "../components"
import "../core"
import "../services"

Item {
    id: root

    property string expandedSection: ""
    property string displayedSection: ""
    property string pendingSection: ""
    property real detailProgress: 0
    property bool detailTransitionActive: false
    property real detailContentOpacity: 0
    property var wifiCredentialNetwork: null
    property string wifiPassword: ""
    property bool wifiPasswordRejected: false
    property var informationOption: null
    property bool wifiAutomatic: true
    property bool wifiModeStaged: false
    property string automaticWifiDnsServers: ""
    property string manualWifiDnsServers: ""
    property string manualWifiAddress: ""
    property string manualWifiGateway: ""
    readonly property bool detailOpen: expandedSection !== ""
    readonly property bool wifiCredentialsActive: displayedSection === "wifi"
        && wifiCredentialNetwork !== null
    readonly property bool informationViewActive: informationOption !== null
    readonly property bool detailSubviewActive: informationViewActive
    readonly property var detailModel: {
        // Every device, current first: a short cap used to hide newly
        // connected earbuds behind the built-in and HDMI outputs.
        if (displayedSection === "output")
            return AudioService.sortedOutputs
        if (displayedSection === "input")
            return AudioService.inputChoices
        if (displayedSection === "wifi") {
            const networks = NetworkService.wifiNetworks.slice()
            networks.sort((a, b) => Number(b.connected) - Number(a.connected)
                || Number(b.known) - Number(a.known)
                || (b.signalStrength || 0) - (a.signalStrength || 0))
            return networks
        }
        if (displayedSection === "bluetooth")
            return BluetoothService.discoverableDevices
        return []
    }

    function toggleSection(section: string): void {
        if (expandedSection === section) {
            closeExpandedSection()
            return
        }
        detailMotionDone.stop()
        if (detailOpen) {
            pendingSection = section
            detailSwap.restart()
            return
        }
        detailSwap.stop()
        displayedSection = section
        clearWifiCredentials()
        clearInformationView()
        expandedSection = section
        detailContentOpacity = 1
        detailTransitionActive = true
        detailProgress = 1
        detailMotionDone.restart()
    }

    function closeExpandedSection(): bool {
        if (detailSubviewActive) {
            closeDetailSubview()
            return true
        }
        if (!detailOpen)
            return false
        detailSwap.stop()
        pendingSection = ""
        clearWifiCredentials()
        clearInformationView()
        expandedSection = ""
        detailContentOpacity = 0
        detailTransitionActive = true
        detailProgress = 0
        detailMotionDone.restart()
        return true
    }

    function resetDetails(): void {
        detailSwap.stop()
        detailMotionDone.stop()
        pendingSection = ""
        clearWifiCredentials()
        clearInformationView()
        expandedSection = ""
        displayedSection = ""
        detailContentOpacity = 0
        detailProgress = 0
        detailTransitionActive = false
    }

    function detailTitle(): string {
        if (displayedSection === "output")
            return "Audio output"
        if (displayedSection === "input")
            return "Microphone input"
        if (displayedSection === "wifi")
            return "Wi-Fi networks"
        if (displayedSection === "bluetooth")
            return "Bluetooth devices"
        return ""
    }

    function optionTitle(option): string {
        if (displayedSection === "output" || displayedSection === "input")
            return AudioService.deviceLabel(option, "Audio device")
        if (displayedSection === "wifi")
            return option?.name || "Unnamed network"
        return BluetoothService.deviceName(option)
    }

    function optionDetail(option): string {
        if (displayedSection === "output")
            return option?.id === AudioService.sink?.id
                ? "Playing here · " + AudioService.kindLabel(option)
                : AudioService.kindLabel(option)
        if (displayedSection === "input") {
            if (option?.virtualHeadset) {
                if (AudioService.pendingMicAddress === option.address)
                    return "Switching to headset mode…"
                if (AudioService.routingErrorAddress === option.address)
                    return AudioService.routingError
                return "Bluetooth · use its microphone (call quality)"
            }
            return option?.id === AudioService.source?.id
                ? "Listening here · " + AudioService.kindLabel(option)
                : AudioService.kindLabel(option)
        }
        if (displayedSection === "wifi") {
            if (option?.connected)
                return "Connected"
            if (option?.stateChanging || NetworkService.savedWifiAttempt === option)
                return "Connecting…"
            if (NetworkService.wifiConnectionErrorName === option?.name
                    && NetworkService.wifiConnectionError)
                return NetworkService.wifiConnectionError
            const strength = Math.round((option?.signalStrength || 0) * 100) + "%"
            if (option?.known)
                return "Saved · " + strength
            return NetworkService.securityLabel(option) + " · " + strength
        }
        const bluetoothStatus = BluetoothService.deviceStatusLabel(option)
        if (option?.connected && option.batteryAvailable)
            return bluetoothStatus + " · "
                + Math.round(option.battery * 100) + "%"
        return bluetoothStatus
    }

    function optionSelected(option): bool {
        if (displayedSection === "output")
            return option?.id === AudioService.sink?.id
        if (displayedSection === "input")
            return option?.id === AudioService.source?.id
        if (displayedSection === "bluetooth")
            return BluetoothService.deviceReady(option)
        return option?.connected ?? false
    }

    function optionAvailable(option): bool {
        if (displayedSection === "wifi")
            return NetworkService.canSelectNetwork(option)
                || (NetworkService.supportsPassword(option) && !option.connected)
        if (displayedSection === "bluetooth")
            return BluetoothService.canActivateDevice(option)
        return option !== null && option !== undefined
    }

    function activateOption(option): void {
        if (displayedSection === "output")
            AudioService.chooseOutputDevice(option)
        else if (displayedSection === "input")
            AudioService.setInputDevice(option)
        else if (displayedSection === "wifi") {
            if (NetworkService.requiresPassword(option)) {
                NetworkService.clearSavedWifiAttempt()
                if (NetworkService.passwordAttemptNetwork !== option)
                    NetworkService.cancelPasswordConnection()
                if (wifiCredentialNetwork === option) {
                    clearWifiCredentials()
                    return
                }
                clearWifiCredentials()
                wifiCredentialNetwork = option
                wifiPassword = ""
                wifiPasswordRejected = false
            } else {
                clearWifiCredentials()
                NetworkService.selectWifiNetwork(option)
            }
        }
        else if (displayedSection === "bluetooth")
            BluetoothService.activateDevice(option)
    }

    function clearWifiCredentials(): void {
        wifiCredentialNetwork = null
        wifiPassword = ""
        wifiPasswordRejected = false
        wifiPasswordFlash.stop()
    }

    function clearInformationView(): void {
        informationOption = null
        NetworkService.closeActiveWifiProfile()
    }

    function closeDetailSubview(): void {
        clearWifiCredentials()
        clearInformationView()
    }

    function showInformation(option): void {
        if (!option || (displayedSection !== "wifi" && displayedSection !== "bluetooth"))
            return
        clearWifiCredentials()
        if (displayedSection === "wifi" && !NetworkService.openActiveWifiProfile(option))
            return
        informationOption = option
        if (displayedSection === "wifi") {
            wifiModeStaged = false
            syncWifiDnsProfile()
        }
    }

    function forgetInformationWifi(): void {
        if (NetworkService.forgetWifiNetwork(informationOption))
            clearInformationView()
    }

    function forgetInformationBluetooth(): void {
        if (BluetoothService.forgetDevice(informationOption))
            clearInformationView()
    }

    function informationTitle(): string {
        return informationOption ? optionTitle(informationOption) : detailTitle()
    }

    function informationRows(): var {
        const option = informationOption
        if (!option)
            return []
        if (displayedSection === "wifi") {
            return [
                { label: "Status", value: option.connected ? "Connected"
                    : option.known ? "Saved" : "Available" },
                { label: "Signal", value: Math.round((option.signalStrength || 0) * 100) + "%" },
                { label: "Security", value: NetworkService.securityLabel(option) },
                { label: "Profile", value: option.known ? "Remembered" : "Not saved" }
            ]
        }
        return [
            { label: "Status", value: option.connected ? "Connected"
                : option.paired || option.bonded ? "Paired" : "Nearby",
                accent: option.connected ? Theme.success : Theme.primary },
            { label: "Address", value: option.address || "Unavailable",
                accent: Theme.primary },
            { label: "Trusted", value: option.trusted ? "Yes" : "No",
                accent: Theme.tertiary },
            { label: "Battery", value: option.batteryAvailable
                ? Math.round(option.battery * 100) + "%" : "Unavailable",
                accent: Theme.tertiary }
        ]
    }

    function submitWifiPassword(): void {
        if (!wifiCredentialNetwork || NetworkService.passwordAttemptPending
                || wifiPassword.length < 8)
            return
        wifiPasswordRejected = false
        wifiPasswordFlash.stop()
        NetworkService.connectWithPassword(wifiCredentialNetwork, wifiPassword)
    }

    function rejectWifiPassword(): void {
        wifiPasswordRejected = true
        wifiPasswordFlash.restart()
    }

    function syncWifiDnsProfile(): void {
        const profileAutomatic = NetworkService.wifiProfile.automaticAddress
            && NetworkService.wifiProfile.automaticDns
        if (!wifiModeStaged)
            wifiAutomatic = profileAutomatic
        automaticWifiDnsServers = NetworkService.wifiRuntime.dnsServers
            || NetworkService.wifiProfile.automaticDnsServers
            || NetworkService.wifiProfile.manualDnsServers || "Unavailable"
        if (wifiAutomatic || manualWifiDnsServers.length === 0)
            manualWifiDnsServers = NetworkService.wifiProfile.manualDnsServers || ""
        if (wifiAutomatic || manualWifiAddress.length === 0)
            manualWifiAddress = NetworkService.wifiRuntime.address
                || (NetworkService.wifiProfile.address === "Unavailable"
                    ? "" : NetworkService.wifiProfile.address || "")
        if (wifiAutomatic || manualWifiGateway.length === 0)
            manualWifiGateway = NetworkService.wifiRuntime.gateway
                || (NetworkService.wifiProfile.gateway === "Unavailable"
                    ? "" : NetworkService.wifiProfile.gateway || "")
    }

    function toggleWifiMode(): void {
        if (NetworkService.wifiProfileSaving)
            return
        if (wifiAutomatic) {
            if (manualWifiDnsServers.length === 0)
                manualWifiDnsServers = automaticWifiDnsServers === "Unavailable"
                    ? "" : automaticWifiDnsServers
            manualWifiAddress = NetworkService.wifiRuntime.address
                || manualWifiAddress
            manualWifiGateway = NetworkService.wifiRuntime.gateway
                || manualWifiGateway
            wifiAutomatic = false
            wifiModeStaged = true
            return
        }
        manualAddressSave.stop()
        if (NetworkService.applyActiveWifiAutomatic()) {
            wifiAutomatic = true
            wifiModeStaged = false
        }
    }

    function saveManualWifiDns(): void {
        if (!wifiAutomatic
                && NetworkService.applyActiveWifiDns(
                    false, manualWifiDnsServers))
            wifiModeStaged = false
    }

    function saveManualWifiAddress(): void {
        if (!wifiAutomatic)
            manualAddressSave.restart()
    }

    function validIpv4(value: string): bool {
        return NetworkService.ipv4Number(value) >= 0
    }

    function setDiscoveryForSection(section: string): void {
        NetworkService.setScanning(section === "wifi")
        BluetoothService.setDiscovering(section === "bluetooth")
    }

    function toggleDiscovery(): void {
        if (displayedSection === "wifi")
            NetworkService.setScanning(!NetworkService.scanning)
        else if (displayedSection === "bluetooth")
            BluetoothService.setDiscovering(!BluetoothService.discovering)
    }

    onExpandedSectionChanged: setDiscoveryForSection(expandedSection)

    Timer {
        id: wifiPasswordFlash
        interval: 900
        onTriggered: root.wifiPasswordRejected = false
    }

    Connections {
        target: NetworkService
        function onSavedWifiNeedsPassword(network) {
            if (root.displayedSection !== "wifi" || !network) return
            root.clearWifiCredentials()
            root.wifiCredentialNetwork = network
            root.wifiPassword = ""
            root.wifiPasswordRejected = false
        }
        function onPasswordConnectionSucceeded(network) {
            if (root.wifiCredentialNetwork?.name === network?.name)
                root.clearWifiCredentials()
        }
        function onPasswordConnectionFailed(network) {
            if (root.wifiCredentialNetwork?.name === network?.name)
                root.rejectWifiPassword()
        }
    }

    Timer {
        id: manualAddressSave
        interval: 140
        onTriggered: {
            if (!root.wifiAutomatic
                    && NetworkService.applyActiveWifiAddress(
                        root.manualWifiAddress, root.manualWifiGateway))
                root.wifiModeStaged = false
        }
    }

    Connections {
        target: NetworkService
        function onWifiProfileChanged() {
            if (root.informationViewActive && root.displayedSection === "wifi") {
                root.syncWifiDnsProfile()
            }
        }
        function onWifiRuntimeChanged() {
            if (root.informationViewActive && root.displayedSection === "wifi")
                root.syncWifiDnsProfile()
        }
    }

    onVisibleChanged: {
        if (!visible) {
            setDiscoveryForSection("")
            resetDetails()
        }
    }

    Component.onDestruction: setDiscoveryForSection("")

    Timer {
        id: detailMotionDone
        interval: Config.controlCenter.detailAnimation
        onTriggered: {
            if (!root.detailOpen)
                root.displayedSection = ""
            root.detailTransitionActive = false
        }
    }

    Behavior on detailProgress {
        NumberAnimation {
            duration: Config.controlCenter.detailAnimation
            easing.type: Animations.emphasizedEase
        }
    }

    Behavior on detailContentOpacity {
        NumberAnimation {
            duration: Animations.fast
            easing.type: Animations.standardEase
        }
    }

    SequentialAnimation {
        id: detailSwap
        NumberAnimation {
            target: root
            property: "detailContentOpacity"
            to: 0
            duration: Animations.fast
            easing.type: Animations.standardEase
        }
        ScriptAction {
            script: {
                root.displayedSection = root.pendingSection
                root.clearWifiCredentials()
                root.clearInformationView()
                root.expandedSection = root.pendingSection
                root.pendingSection = ""
            }
        }
        NumberAnimation {
            target: root
            property: "detailContentOpacity"
            to: 1
            duration: Animations.normal
            easing.type: Animations.emphasizedEase
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.space2

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space2

            // The nav tab already says "Controls"; the header only names the
            // open detail list, and otherwise summarises the connection.
            Text {
                Layout.fillWidth: true
                text: root.detailOpen ? root.detailTitle()
                    : NetworkService.connected ? "Connected · " + NetworkService.statusLabel
                    : NetworkService.statusLabel
                color: Theme.surfaceVariantText
                elide: Text.ElideRight
                font.family: Typefaces.softMedium
                font.pixelSize: Config.island.expandedPixelSize(Theme.textSmall + 1, false)
                font.weight: Font.Medium
            }

            // Keep awake is a header chip rather than a fifth grid tile: a
            // third tile row was shorter than the 34px icon plus its margins,
            // which squeezed every tile in the grid.
            Rectangle {
                id: keepAwakeChip
                Layout.preferredHeight: 28
                Layout.preferredWidth: keepAwakeLabel.implicitWidth + 24
                radius: height / 2
                color: IdleService.inhibited ? Theme.surfaceText
                    : keepAwakeHover.hovered || activeFocus ? Theme.fillHover
                    : Theme.fillSubtle
                border.width: activeFocus || Config.island.expandedItemBordersEnabled ? 1 : 0
                border.color: activeFocus ? Theme.primary : Theme.hairline

                activeFocusOnTab: true

                RowLayout {
                    id: keepAwakeLabel
                    anchors.centerIn: parent
                    spacing: Theme.space1

                    Text {
                        text: Icons.coffee
                        color: IdleService.inhibited
                            ? Theme.surface : Theme.surfaceVariantText
                        font.family: Icons.family
                        font.pixelSize: Config.island.expandedPixelSize(
                            Theme.iconSmall, true)
                    }
                    Text {
                        text: "Keep awake"
                        color: IdleService.inhibited
                            ? Theme.surface : Theme.surfaceText
                        font.family: Typefaces.headingSemiBold
                        font.weight: Font.DemiBold
                        font.pixelSize: Config.island.expandedPixelSize(8, false)
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.1
                    }
                }

                HoverHandler { id: keepAwakeHover }
                TapHandler {
                    onTapped: {
                        keepAwakeChip.forceActiveFocus()
                        IdleService.toggleInhibition()
                    }
                }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Space || event.key === Qt.Key_Return
                            || event.key === Qt.Key_Enter) {
                        IdleService.toggleInhibition()
                        event.accepted = true
                    }
                }
                Behavior on color { ColorAnimation { duration: Animations.fast } }
            }
        }

        Item {
            id: controlsBody
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Math.floor((parent.width - Theme.space2) * 0.52)
                spacing: Theme.space2

                LevelControl {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: AudioService.muted ? "Audio muted" : "Output volume"
                    detail: AudioService.outputName
                    icon: AudioService.muted ? Icons.volumeMute : Icons.volume
                    level: AudioService.volume
                    available: AudioService.available
                    actionActive: AudioService.muted
                    expandable: AudioService.outputDevices.length > 0
                    expanded: root.expandedSection === "output"
                    onLevelRequested: level =>
                        AudioService.setVolume(Math.round(level * 100))
                    onActionRequested: AudioService.toggleMute()
                    onDetailsRequested: root.toggleSection("output")
                }

                LevelControl {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: "Display brightness"
                    detail: BrightnessService.deviceName
                    icon: Icons.sunMedium
                    level: BrightnessService.level
                    available: BrightnessService.available
                    onLevelRequested: level =>
                        BrightnessService.setBrightness(Math.round(level * 100))
                }
            }

            GridLayout {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Math.floor((parent.width - Theme.space2) * 0.48)
                columns: 2
                rowSpacing: Theme.space2
                columnSpacing: Theme.space2

                ControlTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: "Wi-Fi"
                    detail: NetworkService.wifiConnected
                        ? NetworkService.ssid : NetworkService.wifiEnabled ? "On" : "Off"
                    icon: NetworkService.icon
                    checked: NetworkService.wifiEnabled
                    available: NetworkService.wifiAvailable
                    // Keep the icon action available while the radio is off:
                    // the same icon enables it again.  The detail affordance is
                    // tied to adapter presence, not its current enabled state.
                    expandable: NetworkService.wifiAvailable
                    expanded: root.expandedSection === "wifi"
                    onActivated: root.toggleSection("wifi")
                    onToggleRequested: NetworkService.toggleWifi()
                }

                ControlTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: "Bluetooth"
                    detail: BluetoothService.detailLabel
                    icon: BluetoothService.icon
                    checked: BluetoothService.enabled
                    available: BluetoothService.available && !BluetoothService.blocked
                    // Keep the icon action available while Bluetooth is off:
                    // the same icon enables it again. The detail affordance is
                    // tied to adapter availability, not its current enabled state.
                    expandable: BluetoothService.available && !BluetoothService.blocked
                    expanded: root.expandedSection === "bluetooth"
                    onActivated: root.toggleSection("bluetooth")
                    onToggleRequested: BluetoothService.toggleEnabled()
                }

                ControlTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: "Microphone"
                    detail: AudioService.microphoneMuted ? "Muted"
                        : AudioService.inputName
                    icon: AudioService.microphoneMuted ? Icons.micOff : Icons.mic
                    checked: !AudioService.microphoneMuted
                    // Earbuds in music mode are the only microphone some
                    // laptops have: their entry must stay reachable.
                    available: AudioService.microphoneAvailable
                        || AudioService.inputChoices.length > 0
                    expandable: AudioService.inputChoices.length > 0
                    expanded: root.expandedSection === "input"
                    onActivated: root.toggleSection("input")
                    onToggleRequested: AudioService.toggleMicrophoneMute()
                }

                ControlTile {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    title: "Do Not Disturb"
                    detail: NotificationService.doNotDisturb ? "Active" : "Off"
                    icon: NotificationService.doNotDisturb ? Icons.moon : Icons.bell
                    checked: NotificationService.doNotDisturb
                    onActivated: NotificationService.toggleDoNotDisturb()
                }
            }
        }

        Rectangle {
            id: detailPanel
            Layout.fillWidth: true
            Layout.preferredHeight: Config.controlCenter.detailHeight
                * root.detailProgress
            opacity: root.detailOpen ? 1 : 0
            clip: true
            radius: Theme.radiusMedium
            color: Theme.fillSubtle
            border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
            border.color: Theme.hairline

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.space2
                spacing: Theme.space1
                opacity: root.detailContentOpacity

                RowLayout {
                    Layout.fillWidth: true
                    Rectangle {
                        visible: root.detailSubviewActive
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        radius: Theme.radiusSmall
                        color: detailBackHover.hovered
                            ? Theme.fillHover : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: Icons.chevronLeft
                            color: Theme.surfaceVariantText
                            font.family: Icons.family
                            font.pixelSize: Config.island.expandedPixelSize(14, true)
                        }
                        HoverHandler { id: detailBackHover }
                        TapHandler { onTapped: root.closeDetailSubview() }
                    }
                    Text {
                        text: root.informationViewActive ? root.informationTitle()
                            : root.detailTitle()
                        color: Theme.surfaceText
                        font.family: Typefaces.headingSemiBold
                        font.weight: Font.DemiBold
                        font.pixelSize: Config.island.expandedPixelSize(9, false)
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.1
                    }
                    Item { Layout.fillWidth: true }
                    RowLayout {
                        visible: root.informationViewActive
                            && root.displayedSection === "wifi"
                        spacing: Theme.space1

                        Repeater {
                            model: [
                                { label: "Automatic", automatic: true },
                                { label: "Manual", automatic: false }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                Layout.preferredWidth: 78
                                Layout.preferredHeight: 25
                                radius: height / 2
                                opacity: NetworkService.wifiProfileSaving ? 0.55 : 1
                                color: root.wifiAutomatic === modelData.automatic
                                    ? Theme.fillSelected : "transparent"
                                border.width: root.wifiAutomatic === modelData.automatic ? 1 : 0
                                border.color: Theme.hairline

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: root.wifiAutomatic === modelData.automatic
                                        ? Theme.surfaceText
                                        : Theme.surfaceVariantText
                                    font.family: Typefaces.softMedium
                                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                                    font.weight: Font.Medium
                                }
                                TapHandler {
                                    enabled: !NetworkService.wifiProfileSaving
                                        && root.wifiAutomatic
                                            !== modelData.automatic
                                    onTapped: root.toggleWifiMode()
                                }
                            }
                        }
                    }
                    Rectangle {
                        visible: !root.detailSubviewActive
                            && (root.displayedSection === "wifi"
                                || root.displayedSection === "bluetooth")
                        Layout.preferredWidth: 76
                        Layout.preferredHeight: 24
                        radius: height / 2
                        color: scanHover.hovered ? Theme.fillHover : Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline

                        Row {
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            Text {
                                id: scanIcon
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.displayedSection === "wifi"
                                    ? (NetworkService.scanning ? Icons.rotateCw : Icons.wifi)
                                    : (BluetoothService.discovering ? Icons.rotateCw : Icons.bluetooth)
                                color: Theme.surfaceText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                                RotationAnimation on rotation {
                                    running: !Config.appearance.reducedMotion
                                        && (root.displayedSection === "wifi"
                                            ? NetworkService.scanning
                                            : BluetoothService.discovering)
                                    loops: Animation.Infinite
                                    from: 0
                                    to: 360
                                    duration: 1100
                                    onStopped: scanIcon.rotation = 0
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: (root.displayedSection === "wifi"
                                    ? NetworkService.scanning : BluetoothService.discovering)
                                        ? "Searching" : "Search"
                                color: Theme.surfaceText
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(9, false)
                                font.weight: Font.Medium
                            }
                        }
                        HoverHandler { id: scanHover }
                        TapHandler { onTapped: root.toggleDiscovery() }
                        Behavior on color { ColorAnimation { duration: Animations.fast } }
                    }
                    // The full mixer: per-app volume, device profiles.
                    Rectangle {
                        objectName: "control-center-mixer"
                        visible: !root.detailSubviewActive
                            && (root.displayedSection === "output"
                                || root.displayedSection === "input")
                        Layout.preferredWidth: mixerRow.implicitWidth + Theme.space3 * 2
                        Layout.preferredHeight: 24
                        radius: height / 2
                        color: mixerHover.hovered ? Theme.fillHover : Theme.fillSubtle
                        border.width: 1
                        border.color: Theme.hairline
                        Accessible.role: Accessible.Button
                        Accessible.name: "Open the sound mixer"
                        Accessible.onPressAction: AudioService.openMixer(root.displayedSection)

                        Row {
                            id: mixerRow
                            anchors.centerIn: parent
                            spacing: Theme.space1
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Icons.sliders
                                color: Theme.surfaceText
                                font.family: Icons.family
                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Mixer"
                                color: Theme.surfaceText
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(9, false)
                                font.weight: Font.Medium
                            }
                        }
                        HoverHandler { id: mixerHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: AudioService.openMixer(root.displayedSection) }
                        Behavior on color { ColorAnimation { duration: Animations.fast } }
                    }
                    Text {
                        visible: !root.detailSubviewActive
                        text: root.detailModel.length + (root.detailModel.length === 1 ? " option" : " options")
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.headingSemiBold
                        font.weight: Font.DemiBold
                        font.pixelSize: Config.island.expandedPixelSize(7, false)
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.1
                    }
                }

                ListView {
                    id: detailList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    orientation: ListView.Vertical
                    spacing: 0
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.detailModel

                    delegate: Item {
                        required property var modelData
                        readonly property bool passwordExpanded: root.wifiCredentialsActive
                            && root.wifiCredentialNetwork?.name === modelData?.name
                        width: detailList.width
                        height: 46 + (passwordExpanded ? 42 : 0)
                        clip: true
                        onPasswordExpandedChanged: {
                            if (passwordExpanded)
                                Qt.callLater(() => wifiPasswordInput.forceActiveFocus())
                        }
                        Behavior on height {
                            NumberAnimation {
                                duration: Config.appearance.reducedMotion ? 0 : Animations.normal
                                easing.type: Easing.OutCubic
                            }
                        }

                        ConnectivityRow {
                            width: parent.width
                            height: 46
                            title: root.optionTitle(modelData)
                            detail: root.optionDetail(modelData)
                            icon: root.displayedSection === "wifi" ? Icons.wifi
                                : root.displayedSection === "bluetooth"
                                    ? BluetoothService.deviceIcon(modelData)
                                : AudioService.deviceIcon(modelData,
                                    root.displayedSection === "input")
                            selected: root.optionSelected(modelData)
                            available: root.optionAvailable(modelData)
                            busy: modelData?.stateChanging || modelData?.pairing
                                || (modelData?.virtualHeadset
                                    && AudioService.pendingMicAddress === modelData.address)
                                || false
                                || (root.displayedSection === "bluetooth"
                                    && BluetoothService.deviceBusy(modelData))
                            informationAvailable: (root.displayedSection === "wifi"
                                && modelData?.connected) || root.displayedSection === "bluetooth"
                            secured: root.displayedSection === "wifi"
                                && NetworkService.isPasswordProtected(modelData)
                            onActivated: root.activateOption(modelData)
                            onInformationRequested: root.showInformation(modelData)
                        }

                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.topMargin: 51
                            anchors.leftMargin: 46
                            anchors.rightMargin: Theme.space4
                            height: 32
                            spacing: Theme.space1
                            visible: passwordExpanded

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: Theme.radiusSmall
                                color: root.wifiPasswordRejected
                                    ? Qt.alpha(Theme.error, 0.20)
                                    : Theme.fillSubtle
                                border.width: Config.island.expandedItemBordersEnabled
                                    && (root.wifiPasswordRejected
                                        || wifiPasswordInput.activeFocus) ? 1 : 0
                                border.color: root.wifiPasswordRejected
                                    ? Theme.error : Qt.alpha(Theme.primary, 0.72)

                                TextInput {
                                    id: wifiPasswordInput
                                    anchors.fill: parent
                                    anchors.margins: Theme.space2
                                    text: root.wifiPassword
                                    onTextChanged: {
                                        root.wifiPassword = text
                                        root.wifiPasswordRejected = false
                                    }
                                    color: Theme.surfaceText
                                    selectionColor: Theme.primary
                                    selectedTextColor: Theme.primaryText
                                    echoMode: TextInput.Password
                                    passwordCharacter: "•"
                                    verticalAlignment: TextInput.AlignVCenter
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: Config.island.expandedPixelSize(10, false)
                                    Keys.onReturnPressed: root.submitWifiPassword()
                                    Keys.onEnterPressed: root.submitWifiPassword()
                                    Keys.onEscapePressed: root.clearWifiCredentials()
                                }
                            }

                            Rectangle {
                                Layout.preferredWidth: 78
                                Layout.fillHeight: true
                                radius: Theme.radiusSmall
                                opacity: root.wifiPassword.length >= 8
                                    && !NetworkService.passwordAttemptPending ? 1 : 0.42
                                color: Theme.primary
                                Text {
                                    anchors.centerIn: parent
                                    text: NetworkService.passwordAttemptPending
                                        ? "Connecting" : "Connect"
                                    color: Theme.primaryText
                                    font.family: Config.appearance.fontFamily
                                    font.pixelSize: Config.island.expandedPixelSize(9, false)
                                    font.weight: Font.DemiBold
                                }
                                TapHandler {
                                    enabled: root.wifiPassword.length >= 8
                                        && !NetworkService.passwordAttemptPending
                                    onTapped: root.submitWifiPassword()
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: detailList.count === 0 && !root.detailSubviewActive
                        text: root.displayedSection === "bluetooth"
                            ? (BluetoothService.discovering
                                ? "Searching for nearby devices…" : "No devices found")
                            : (NetworkService.scanning
                                ? "Searching for networks…" : "No networks found")
                        color: Theme.surfaceVariantText
                        font.family: Typefaces.soft
                        font.pixelSize: Config.island.expandedPixelSize(11, false)
                    }

                    Rectangle {
                        anchors.fill: parent
                        visible: root.informationViewActive
                        z: 4
                        radius: Theme.radiusSmall
                        color: Theme.surfaceContainer

                        ColumnLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.space2
                            visible: root.displayedSection === "wifi"
                            spacing: Theme.space2

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 58
                                spacing: Theme.space2

                                Repeater {
                                    model: [
                                        { label: "Connection", key: "status", value: root.informationOption?.connected ? "Connected" : "Disconnected", accent: Theme.success, editable: false },
                                        { label: "Signal", key: "signal", value: Math.round((root.informationOption?.signalStrength || 0) * 100) + "%", accent: Theme.primary, editable: false },
                                        { label: "IPv4 address", key: "address", value: NetworkService.wifiRuntime.address || "Not assigned", accent: Theme.primary, editable: true },
                                        { label: "Gateway", key: "gateway", value: NetworkService.wifiRuntime.gateway || "Not assigned", accent: Theme.tertiary, editable: true }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true
                                        radius: Theme.radiusSmall
                                        color: Theme.fillSubtle
                                        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                        border.color: Theme.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: Theme.space2
                                            spacing: 2

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                color: Theme.surfaceVariantText
                                                elide: Text.ElideRight
                                                font.family: Typefaces.headingSemiBold
                                                font.weight: Font.DemiBold
                                                font.pixelSize: Config.island.expandedPixelSize(7, false)
                                                font.capitalization: Font.AllUppercase
                                                font.letterSpacing: 1.1
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                visible: root.wifiAutomatic
                                                    || !modelData.editable
                                                text: modelData.value
                                                color: Theme.surfaceText
                                                elide: Text.ElideRight
                                                font.family: Typefaces.softMedium
                                                font.pixelSize: Config.island.expandedPixelSize(12, false)
                                                font.weight: Font.Medium
                                            }
                                            TextInput {
                                                Layout.fillWidth: true
                                                property bool userEdited: false
                                                visible: !root.wifiAutomatic
                                                    && modelData.editable
                                                text: modelData.key === "address"
                                                    ? root.manualWifiAddress
                                                    : root.manualWifiGateway
                                                color: root.validIpv4(text)
                                                    ? Theme.surfaceText : Theme.error
                                                selectionColor: Theme.primary
                                                selectedTextColor: Theme.primaryText
                                                selectByMouse: true
                                                font.family: Config.appearance.monoFontFamily
                                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                                                onTextEdited: {
                                                    userEdited = true
                                                    if (modelData.key === "address")
                                                        root.manualWifiAddress = text
                                                    else
                                                        root.manualWifiGateway = text
                                                    root.wifiModeStaged = true
                                                }
                                                onEditingFinished: {
                                                    if (!userEdited)
                                                        return
                                                    userEdited = false
                                                    root.saveManualWifiAddress()
                                                }
                                                Keys.onReturnPressed: {
                                                    userEdited = false
                                                    root.saveManualWifiAddress()
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 82
                                radius: Theme.radiusSmall
                                color: Theme.fillSubtle
                                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                border.color: Theme.hairline

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: Theme.space2
                                    spacing: Theme.space1

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 25
                                        spacing: 0

                                        Text {
                                            text: "DNS servers"
                                            color: Theme.surfaceVariantText
                                            font.family: Typefaces.headingSemiBold
                                            font.weight: Font.DemiBold
                                            font.pixelSize: Config.island.expandedPixelSize(7, false)
                                            font.capitalization: Font.AllUppercase
                                            font.letterSpacing: 1.1
                                        }
                                        Text {
                                            text: root.wifiAutomatic
                                                ? "Provided by this network"
                                                : "Use a custom IPv4 resolver"
                                            color: Theme.surfaceText
                                            font.family: Typefaces.soft
                                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                                        }
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 27
                                        visible: root.wifiAutomatic
                                        spacing: Theme.space1

                                        Repeater {
                                            model: root.automaticWifiDnsServers
                                                .split(",").map(value => value.trim())
                                                .filter(value => value.length > 0)
                                            delegate: Rectangle {
                                                required property string modelData
                                                width: Math.min(150,
                                                    automaticDnsLabel.implicitWidth
                                                        + Theme.space3 * 2)
                                                height: 27
                                                radius: Theme.radiusSmall
                                                color: Qt.alpha(Theme.surfaceContainer, 0.66)
                                                border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                                border.color: Qt.alpha(
                                                    Theme.outlineVariant, 0.32)

                                                Text {
                                                    id: automaticDnsLabel
                                                    anchors.centerIn: parent
                                                    width: Math.min(126, implicitWidth)
                                                    text: modelData
                                                    color: Theme.surfaceVariantText
                                                    elide: Text.ElideRight
                                                    horizontalAlignment: Text.AlignHCenter
                                                    font.family: Config.appearance.monoFontFamily
                                                    font.pixelSize: Config.island.expandedPixelSize(9, false)
                                                }
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 27
                                        visible: !root.wifiAutomatic
                                        clip: true
                                        radius: Theme.radiusSmall
                                        color: Qt.alpha(Theme.surfaceContainer, 0.92)
                                        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                        border.color: wifiDnsInput.activeFocus
                                            ? Qt.alpha(Theme.primary, 0.72)
                                            : Qt.alpha(Theme.outlineVariant, 0.32)

                                        TextInput {
                                            id: wifiDnsInput
                                            property bool userEdited: false
                                            anchors.fill: parent
                                            anchors.leftMargin: Theme.space2
                                            anchors.rightMargin: Theme.space2
                                            text: root.manualWifiDnsServers
                                            verticalAlignment: TextInput.AlignVCenter
                                            color: Theme.surfaceText
                                            selectionColor: Theme.primary
                                            selectedTextColor: Theme.primaryText
                                            font.family: Config.appearance.monoFontFamily
                                            font.pixelSize: Config.island.expandedPixelSize(10, false)
                                            onTextEdited: {
                                                userEdited = true
                                                root.manualWifiDnsServers = text
                                            }
                                            onEditingFinished: {
                                                if (!userEdited)
                                                    return
                                                userEdited = false
                                                root.saveManualWifiDns()
                                            }
                                            Keys.onReturnPressed: {
                                                userEdited = false
                                                root.saveManualWifiDns()
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: NetworkService.wifiProfileError.length > 0 || NetworkService.wifiProfileStatus.length > 0
                                text: NetworkService.wifiProfileError || NetworkService.wifiProfileStatus
                                color: NetworkService.wifiProfileError.length > 0 ? Theme.error : Theme.success
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(8, false)
                                wrapMode: Text.WordWrap
                            }
                        }

                        Rectangle {
                            visible: root.displayedSection === "wifi"
                                && !!root.informationOption?.known
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Theme.space2
                            width: 112
                            height: 27
                            radius: height / 2
                            color: forgetWifiHover.hovered
                                ? Qt.alpha(Theme.error, 0.14) : Theme.fillSubtle
                            border.width: 1
                            border.color: activeFocus ? Theme.primary
                                : forgetWifiHover.hovered ? Qt.alpha(Theme.error, 0.38) : Theme.hairline
                            activeFocusOnTab: true

                            Text {
                                anchors.centerIn: parent
                                text: "Forget network"
                                color: forgetWifiHover.hovered ? Theme.error : Theme.surfaceText
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                                font.weight: Font.Medium
                            }
                            HoverHandler { id: forgetWifiHover }
                            TapHandler { onTapped: root.forgetInformationWifi() }
                            Keys.onReturnPressed: root.forgetInformationWifi()
                            Keys.onEnterPressed: root.forgetInformationWifi()
                            Behavior on color { ColorAnimation { duration: Animations.fast } }
                        }

                        Rectangle {
                            visible: root.displayedSection === "bluetooth"
                                && (!!root.informationOption?.paired
                                    || !!root.informationOption?.bonded
                                    || !!root.informationOption?.trusted)
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Theme.space2
                            width: 112
                            height: 27
                            radius: height / 2
                            color: forgetBluetoothHover.hovered
                                ? Qt.alpha(Theme.error, 0.14) : Theme.fillSubtle
                            border.width: 1
                            border.color: activeFocus ? Theme.primary
                                : forgetBluetoothHover.hovered ? Qt.alpha(Theme.error, 0.38) : Theme.hairline
                            activeFocusOnTab: true

                            Text {
                                anchors.centerIn: parent
                                text: "Forget device"
                                color: forgetBluetoothHover.hovered ? Theme.error : Theme.surfaceText
                                font.family: Typefaces.softMedium
                                font.pixelSize: Config.island.expandedPixelSize(10, false)
                                font.weight: Font.Medium
                            }
                            HoverHandler { id: forgetBluetoothHover }
                            TapHandler { onTapped: root.forgetInformationBluetooth() }
                            Keys.onReturnPressed: root.forgetInformationBluetooth()
                            Keys.onEnterPressed: root.forgetInformationBluetooth()
                            Behavior on color { ColorAnimation { duration: Animations.fast } }
                        }

                        ColumnLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.space2
                            visible: root.displayedSection === "bluetooth"
                            spacing: Theme.space2

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 58
                                spacing: Theme.space2

                                Repeater {
                                    model: root.informationRows()
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true
                                        radius: Theme.radiusSmall
                                        color: Theme.fillSubtle
                                        border.width: Config.island.expandedItemBordersEnabled ? 1 : 0
                                        border.color: Theme.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: Theme.space2
                                            spacing: 2

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                color: Theme.surfaceVariantText
                                                elide: Text.ElideRight
                                                font.family: Typefaces.headingSemiBold
                                                font.weight: Font.DemiBold
                                                font.pixelSize: Config.island.expandedPixelSize(7, false)
                                                font.capitalization: Font.AllUppercase
                                                font.letterSpacing: 1.1
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.value
                                                color: Theme.surfaceText
                                                elide: Text.ElideRight
                                                font.family: Typefaces.softMedium
                                                font.pixelSize: Config.island.expandedPixelSize(12, false)
                                                font.weight: Font.Medium
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: BluetoothService.deviceError(
                                    root.informationOption).length > 0
                                text: BluetoothService.deviceError(
                                    root.informationOption)
                                color: Theme.error
                                font.family: Config.appearance.fontFamily
                                font.pixelSize: Config.island.expandedPixelSize(8, false)
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }

            Behavior on opacity { NumberAnimation { duration: Animations.normal } }
        }

        PowerProfileChooser {
            Layout.fillWidth: true
            Layout.preferredHeight: 44
        }
        // Why a mode is greyed out (no service, or no Performance mode).
        Text {
            Layout.fillWidth: true
            objectName: "power-profile-hint"
            visible: PowerProfileService.hint.length > 0
            text: PowerProfileService.hint
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Config.appearance.fontFamily
            font.pixelSize: Config.island.expandedPixelSize(Theme.textCaption, false)
        }
    }
}
