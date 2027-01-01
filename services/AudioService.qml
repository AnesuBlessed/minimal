pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "../core"

QtObject {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property bool available: Pipewire.ready && sink?.audio !== null && sink?.audio !== undefined
    readonly property bool microphoneAvailable: Pipewire.ready
        && source?.audio !== null && source?.audio !== undefined
    readonly property real volume: available ? sink.audio.volume : 0
    readonly property int volumePercent: Math.round(volume * 100)
    readonly property bool muted: available ? sink.audio.muted : false
    readonly property real microphoneVolume: microphoneAvailable ? source.audio.volume : 0
    readonly property int microphonePercent: Math.round(microphoneVolume * 100)
    readonly property bool microphoneMuted: microphoneAvailable ? source.audio.muted : false
    readonly property string outputName: deviceLabel(sink, "No output")
    readonly property string inputName: deviceLabel(source, "No microphone")
    readonly property var outputDevices: Pipewire.nodes.values.filter(node =>
        node?.audio && node.isSink && !node.isStream)
    readonly property var inputDevices: Pipewire.nodes.values.filter(node =>
        node?.audio && !node.isSink && !node.isStream)
    // What the Controls lists show: every device, current first, then
    // headphones-like devices, built-in, HDMI and virtual ones.
    readonly property var sortedOutputs: sortDevices(outputDevices, sink)
    // Inputs plus connected Bluetooth headsets whose microphone needs the
    // call profile (earbuds play music in A2DP, which has no microphone).
    readonly property var inputChoices: buildInputChoices(inputDevices, outputDevices,
        bluetoothCards, source)

    // ---- Routing state ------------------------------------------------------
    readonly property string helperPath: Quickshell.shellDir + "/scripts/audioctl.sh"
    // New devices are only switched to after the startup snapshot, so the
    // shell starting (or PipeWire restarting) never moves audio by itself.
    property bool devicesSettled: false
    property var knownOutputKeys: ({})
    property int settleAttempts: 0
    property var portLabels: ({})        // sink name -> active port label
    property var headphoneJacks: ({})    // sink name -> wired headphones in use
    property bool jackStateLoaded: false
    property var bluetoothCards: ({})    // address -> { headset, headsetActive }
    // The output in use and the one before the latest change. Removing a
    // personal device moves the default to the speakers first, so the
    // departed device is usually the previous one, within a few seconds.
    property string activeOutputKey: ""
    property string activeOutputKind: ""
    property string previousOutputKey: ""
    property string previousOutputKind: ""
    property real previousOutputAt: 0
    // Apps recording a microphone right now; the Island shows a dot.
    property var microphoneUsers: []
    readonly property bool microphoneInUse: microphoneUsers.length > 0
    property string pendingMicAddress: ""
    property string pendingInputKey: ""   // USB headset mic still appearing
    property var profileQueue: []         // [{ address, mode }], run in order
    property string pendingOutputAddress: ""
    property string profileSwitchAddress: ""
    property string mixerTab: "1"
    property string routingError: ""
    property string routingErrorAddress: ""
    property bool stateRefreshQueued: false

    property bool eventsEnabled: false
    property bool outputEventScheduled: false
    property bool microphoneEventScheduled: false
    property string pendingBluetoothAddress: ""
    property string pendingBluetoothName: ""
    property bool pendingBluetoothAutoSelect: false

    readonly property bool awaitingBluetoothOutput:
        pendingBluetoothAddress.length > 0

    signal outputLevelChanged(real level, bool muted, string deviceName)
    signal microphoneLevelChanged(real level, bool muted, string deviceName)
    signal bluetoothOutputReady(string address, var node, bool selected)
    signal bluetoothOutputUnavailable(string address)

    property IpcHandler audioIpc: IpcHandler {
        target: "audio"

        function increment(step: int): string {
            return root.adjustVolume(Math.abs(Number(step)))
        }

        function decrement(step: int): string {
            return root.adjustVolume(-Math.abs(Number(step)))
        }

        function mute(): string {
            if (!root.available)
                return "AUDIO_OUTPUT_UNAVAILABLE"
            root.toggleMute()
            return "AUDIO_MUTE_TOGGLE_SUCCESS"
        }

        function micmute(): string {
            if (!root.microphoneAvailable)
                return "AUDIO_INPUT_UNAVAILABLE"
            root.toggleMicrophoneMute()
            return "MICROPHONE_MUTE_TOGGLE_SUCCESS"
        }
    }

    // pavucontrol: per-app volume, card profiles and every device setting
    // the Controls page keeps out of the way. Opens on its per-app tab
    // (Playback for output, Recording for input); says so when it is not
    // installed instead of doing nothing.
    function openMixer(tab: string): void {
        root.mixerTab = tab === "input" ? "2" : "1"
        mixerCheck.command = ["command", "-v", "pavucontrol"]
        mixerCheck.running = false
        mixerCheck.running = true
    }

    function displayName(node, fallback): string {
        if (!node)
            return fallback
        return node.nickname || node.description || node.name || fallback
    }

    // ---- Device identity (pure; exercised by tests/shell-tests.sh) ----------
    function bluetoothAddress(node): string {
        const props = node?.properties || {}
        if (props["api.bluez5.address"])
            return String(props["api.bluez5.address"]).toUpperCase()
        const match = String(node?.name || "").match(
            /^bluez_(?:output|input|sink|source)\.([0-9A-Fa-f]{2}(?:_[0-9A-Fa-f]{2}){5})/)
        return match ? match[1].replace(/_/g, ":").toUpperCase() : ""
    }

    function deviceKind(node): string {
        if (!node)
            return "virtual"
        const props = node.properties || {}
        const name = String(node.name || "").toLowerCase()
        const text = (name + " " + (node.description || "") + " "
            + (node.nickname || "")).toLowerCase()
        if (bluetoothAddress(node) || props["device.api"] === "bluez5")
            return "bluetooth"
        if (/hdmi|displayport/.test(text))
            return "hdmi"
        if (name.startsWith("alsa_") && (name.includes(".usb-") || props["device.bus"] === "usb"))
            return "usb"
        const form = String(props["device.form-factor"] || "").toLowerCase()
        if (form === "headset" || form === "headphone" || form === "hands-free")
            return "headphones"
        if (name.startsWith("alsa_"))
            return "builtin"
        return "virtual"
    }

    // One key per physical device: a Bluetooth address, or the ALSA card part
    // of the node name, so a profile change (new node, same device) and the
    // HDMI outputs of the built-in card never count as a newly plugged device.
    function deviceKey(node): string {
        const address = bluetoothAddress(node)
        if (address)
            return "bt:" + address
        const name = String(node?.name || "")
        if (/^alsa_(?:output|input)\./.test(name))
            return "alsa:" + name.replace(/^alsa_(?:output|input)\./, "").replace(/\.[^.]*$/, "")
        return "node:" + name
    }

    function kindRank(node): var {
        return ["bluetooth", "usb", "headphones", "builtin", "hdmi", "virtual"]
            .indexOf(deviceKind(node))
    }

    function sortDevices(list, current): var {
        return (list || []).slice().sort((a, b) =>
            Number(b?.id === current?.id) - Number(a?.id === current?.id)
            || kindRank(a) - kindRank(b)
            || displayName(a, "").localeCompare(displayName(b, "")))
    }

    // Devices worth switching to on arrival: what you put on your head.
    // Bluetooth and USB speakers, soundbars and car kits report themselves
    // through their form factor or icon and never take over.
    function shouldAutoSelect(node): bool {
        const kind = deviceKind(node)
        if (kind !== "bluetooth" && kind !== "usb" && kind !== "headphones")
            return false
        const props = node?.properties || {}
        const hint = [props["device.form-factor"], props["device.icon-name"],
            props["media.icon-name"], node?.description, node?.nickname]
            .filter(Boolean).join(" ").toLowerCase()
        return !/speaker|soundbar|\bcar\b|\btv\b|television/.test(hint)
    }

    function keySet(nodes): var {
        const keys = ({})
        for (const node of nodes || []) {
            if (node && node.ready !== false)
                keys[deviceKey(node)] = true
        }
        return keys
    }

    // The newest arrival among nodes whose device was not known before.
    function newExternalDevice(nodes, known, ignoredKey): var {
        let best = null
        for (const node of nodes || []) {
            if (!node || node.ready === false || !shouldAutoSelect(node))
                continue
            const key = deviceKey(node)
            if (known[key] || key === ignoredKey)
                continue
            if (!best || (node.id || 0) > (best.id || 0))
                best = node
        }
        return best
    }

    function buildInputChoices(inputs, outputs, cards, current): var {
        const list = sortDevices(inputs, current)
        const withInput = ({})
        for (const node of inputs || []) {
            const address = bluetoothAddress(node)
            if (address)
                withInput[address] = true
        }
        for (const node of outputs || []) {
            const address = bluetoothAddress(node)
            if (!address || withInput[address] || !cards?.[address]?.headset)
                continue
            withInput[address] = true
            list.push({ virtualHeadset: true, address: address, id: "bt-mic:" + address,
                label: displayName(node, "Bluetooth headset") })
        }
        return list
    }

    // ---- Labels -------------------------------------------------------------
    function deviceLabel(node, fallback): string {
        if (!node)
            return fallback
        if (node.virtualHeadset)
            return node.label
        const port = portLabels[node.name] || ""
        if (port && deviceKind(node) === "builtin")
            return port
        return displayName(node, fallback)
    }

    function kindLabel(node): string {
        if (node?.virtualHeadset)
            return "Bluetooth"
        switch (deviceKind(node)) {
        case "bluetooth": return "Bluetooth"
        case "usb": return "USB"
        case "headphones": return "Headset"
        case "hdmi": return "HDMI / DisplayPort"
        case "builtin": return headphoneJacks[node?.name] ? "Wired headphones" : "Built-in"
        }
        return "Virtual device"
    }

    function deviceIcon(node, input: bool): string {
        if (node?.virtualHeadset)
            return Icons.headphones
        const kind = deviceKind(node)
        if (kind === "bluetooth" || kind === "headphones" || kind === "usb"
                || (kind === "builtin" && headphoneJacks[node?.name]))
            return Icons.headphones
        if (kind === "hdmi")
            return Icons.monitor
        return input ? Icons.mic : Icons.volume
    }

    // Above 100% PipeWire amplifies in software and small speakers clip, so
    // the output never stays past the configured maximum, whoever raised it
    // (volume keys, pavucontrol, an app). Each channel is capped on its own
    // so left/right balance survives. Returns whether anything changed.
    function enforceVolumeLimit(): bool {
        if (!available)
            return false
        const limit = Config.audio.maxVolumePercent / 100
        const current = sink.audio.volumes || []
        const capped = []
        let over = false
        for (let i = 0; i < current.length; i++) {
            over = over || current[i] > limit + 0.001
            capped.push(Math.min(current[i], limit))
        }
        if (over)
            sink.audio.volumes = capped
        return over
    }

    function setVolume(percent): void {
        if (!available)
            return
        const clamped = Math.max(0, Math.min(Config.audio.maxVolumePercent, percent))
        sink.audio.volume = clamped / 100
        if (clamped > 0 && sink.audio.muted)
            sink.audio.muted = false
    }

    function adjustVolume(delta): string {
        if (!available)
            return "AUDIO_OUTPUT_UNAVAILABLE"
        const numericDelta = Number(delta)
        if (!Number.isFinite(numericDelta) || numericDelta === 0)
            return "AUDIO_INVALID_STEP"
        setVolume(volumePercent + numericDelta)
        return "AUDIO_VOLUME_ADJUST_SUCCESS"
    }

    function toggleMute(): void {
        if (available)
            sink.audio.muted = !sink.audio.muted
    }

    function toggleMicrophoneMute(): void {
        if (microphoneAvailable)
            source.audio.muted = !source.audio.muted
    }

    function setOutputDevice(node): bool {
        if (!node || !outputDevices.includes(node))
            return false
        Pipewire.preferredDefaultAudioSink = node
        return true
    }

    // A choice made in Controls: it also settles every device present now, so
    // a just-connected device's pending automatic switch cannot override it.
    function chooseOutputDevice(node): bool {
        if (!setOutputDevice(node))
            return false
        knownOutputKeys = keySet(outputDevices)
        pendingOutputAddress = ""
        return true
    }

    function setInputDevice(node): bool {
        if (node?.virtualHeadset)
            return useBluetoothMicrophone(node.address)
        if (!node || !inputDevices.includes(node))
            return false
        // The user's choice wins over anything still on its way.
        pendingMicAddress = ""
        pendingInputKey = ""
        Pipewire.preferredDefaultAudioSource = node
        restoreMusicProfiles(bluetoothAddress(node))
        return true
    }

    // A headset left in call mode sounds poor; give every headset except
    // `keep` its music profile back.
    function restoreMusicProfiles(keep: string): void {
        for (const address of Object.keys(bluetoothCards)) {
            if (address !== keep && bluetoothCards[address].headsetActive)
                switchProfile(address, "hifi")
        }
    }

    function useBluetoothMicrophone(address: string): bool {
        if (!address)
            return false
        routingError = ""
        routingErrorAddress = ""
        pendingInputKey = ""
        pendingMicAddress = address
        restoreMusicProfiles(address)
        switchProfile(address, "headset")
        return true
    }

    // Requests are queued, never dropped; a newer request for the same card
    // replaces an older one that has not started yet.
    function switchProfile(address: string, mode: string): void {
        const queue = profileQueue.filter(item => item.address !== address)
        queue.push({ address: address, mode: mode })
        profileQueue = queue
        runNextProfile()
    }

    function runNextProfile(): void {
        if (profileProcess.running || profileQueue.length === 0)
            return
        const next = profileQueue[0]
        profileQueue = profileQueue.slice(1)
        // Keep the output on this headset across the profile change, and do
        // not treat its new node as a newly connected device.
        pendingOutputAddress = bluetoothAddress(sink) === next.address ? next.address : ""
        profileSwitchAddress = next.address
        profileGuard.restart()
        profileProcess.mode = next.mode
        profileProcess.address = next.address
        profileProcess.command = ["timeout", "10", helperPath, "profile", next.address, next.mode]
        profileProcess.running = true
    }

    function reconcileRouting(): void {
        if (pendingInputKey) {
            const usbMic = inputDevices.find(node => node.ready !== false
                && deviceKey(node) === pendingInputKey)
            if (usbMic) {
                Pipewire.preferredDefaultAudioSource = usbMic
                pendingInputKey = ""
            }
        }
        if (pendingMicAddress) {
            const mic = inputDevices.find(node => node.ready !== false
                && bluetoothAddress(node) === pendingMicAddress)
            if (mic) {
                Pipewire.preferredDefaultAudioSource = mic
                pendingMicAddress = ""
            }
        }
        if (pendingOutputAddress) {
            const out = outputDevices.find(node => node.ready !== false
                && bluetoothAddress(node) === pendingOutputAddress)
            if (out) {
                Pipewire.preferredDefaultAudioSink = out
                pendingOutputAddress = ""
            }
        }
    }

    function isPersonalKind(kind: string): bool {
        return kind === "bluetooth" || kind === "usb" || kind === "headphones"
    }

    function trackActiveOutput(): void {
        // A sink briefly missing (the default moving) keeps the last one.
        if (!sink)
            return
        const key = deviceKey(sink)
        if (key === activeOutputKey)
            return
        previousOutputKey = activeOutputKey
        previousOutputKind = activeOutputKind
        previousOutputAt = Date.now()
        activeOutputKey = key
        activeOutputKind = deviceKind(sink)
    }

    // Headphones, earbuds or a USB headset in use went away (unplugged, out
    // of range, battery dead): pause instead of playing on the speakers.
    function departedPersonalOutput(keys, ignored: string): bool {
        // Everything gone at once is PipeWire restarting, not an unplug.
        if (!devicesSettled || Object.keys(keys).length === 0)
            return false
        const gone = key => key && key !== ignored && knownOutputKeys[key] && !keys[key]
        if (gone(activeOutputKey) && isPersonalKind(activeOutputKind))
            return true
        return gone(previousOutputKey) && isPersonalKind(previousOutputKind)
            && Date.now() - previousOutputAt < 5000
    }

    function pauseForDisconnect(): void {
        if (Config.audio.pauseOnDisconnect)
            MediaService.pauseAll()
    }

    // Streams linked to a real input device. Recording system sound uses a
    // sink monitor (not counted; the recording indicator shows it), and
    // pavucontrol's level meters are not a recording.
    function refreshMicrophoneUsers(): void {
        const users = []
        const seen = ({})
        for (let i = 0; i < micLinkTrackers.count; i++) {
            const tracker = micLinkTrackers.objectAt(i)
            const groups = tracker?.linkGroups ?? []
            for (let j = 0; j < groups.length; j++) {
                const stream = groups[j]?.target
                if (!stream || stream === tracker.node || !stream.isStream || seen[stream.id])
                    continue
                const label = `${stream.name || ""} ${stream.description || ""} ${stream.nickname || ""}`
                if (/peak detect|pavucontrol|volume control/i.test(label))
                    continue
                seen[stream.id] = true
                users.push(stream.description || stream.nickname || stream.name || "An app")
            }
        }
        if (JSON.stringify(users) !== JSON.stringify(microphoneUsers))
            microphoneUsers = users
    }

    // Switch to a newly connected headset, Bluetooth or USB device, however
    // it connected (opening the earbud case reconnects without Minimal).
    function evaluateOutputs(): void {
        const keys = keySet(outputDevices)
        if (outputDevices.some(node => node.ready === false) && settleAttempts < 8) {
            settleAttempts += 1
            outputSettle.restart()
            return
        }
        settleAttempts = 0
        const ignored = profileSwitchAddress ? "bt:" + profileSwitchAddress : ""
        if (departedPersonalOutput(keys, ignored))
            pauseForDisconnect()
        if (devicesSettled && Config.audio.autoSwitchOutput) {
            const arrival = newExternalDevice(outputDevices, knownOutputKeys, ignored)
            if (arrival && arrival.id !== sink?.id) {
                setOutputDevice(arrival)
                // A USB headset brings its own microphone. Bluetooth earbuds
                // stay in music quality; their mic is chosen in Controls.
                if (deviceKind(arrival) !== "bluetooth") {
                    pendingInputKey = deviceKey(arrival)
                    inputKeyGuard.restart()
                    reconcileRouting()  // now, or when the mic node appears
                }
            }
        }
        if (ignored)
            keys[ignored] = true
        knownOutputKeys = keys
    }

    // The stream and audioctl.sh use the same jack and profile records.
    // Headphones plugged into another card can take over the output.
    function applyRoutingState(text: string): void {
        const lines = String(text || "").split("\n")
        // No "end" line: the query failed. Keep the last good state.
        if (!lines.includes("end"))
            return
        const labels = ({})
        const jacks = ({})
        const cards = ({})
        for (const line of lines) {
            const f = line.split("\t")
            if (f[0] === "sink" && f.length >= 4) {
                labels[f[1]] = f[2]
                // Only a jack whose output node exists counts as seen, so a
                // plug reported before PipeWire publishes the node still
                // switches once it appears (output changes refresh this).
                jacks[f[1]] = f[3] === "1" && !f[1].startsWith("bluez_")
                    && (outputDevices || []).some(node => node.name === f[1])
            } else if (f[0] === "card" && f.length >= 4) {
                cards[f[1].toUpperCase()] = { headset: f[2] === "1", headsetActive: f[3] === "1" }
            }
        }
        // Wired headphones pulled out of the output in use: the same card
        // carries on through the speakers, so pause first.
        const current = sink?.name || ""
        if (jackStateLoaded && devicesSettled && current && headphoneJacks[current]
                && jacks[current] === false
                && (outputDevices || []).some(node => node.name === current))
            pauseForDisconnect()
        if (jackStateLoaded && devicesSettled && Config.audio.autoSwitchOutput) {
            for (const name of Object.keys(jacks)) {
                if (!jacks[name] || headphoneJacks[name])
                    continue
                const node = outputDevices.find(candidate => candidate.name === name)
                if (node && node.id !== sink?.id)
                    setOutputDevice(node)
            }
        }
        portLabels = labels
        headphoneJacks = jacks
        bluetoothCards = cards
        jackStateLoaded = true
    }

    function scheduleStateRefresh(): void {
        const elapsed = Date.now() - lastStateRefreshMs
        stateDebounce.interval = lastStateRefreshMs > 0
            ? Math.max(250, stateMinInterval - elapsed) : 250
        stateDebounce.restart()
    }

    function refreshRoutingState(): void {
        // Ask again when PipeWire has published a new node or switched
        // profiles. An unchanged port can now have a matching node.
        if (nativeRouting) {
            if (routingWatcher.running)
                routingWatcher.write("refresh\n")
            return
        }
        if (stateProcess.running) {
            stateRefreshQueued = true
            return
        }
        const elapsed = Date.now() - lastStateRefreshMs
        if (lastStateRefreshMs > 0 && elapsed < stateMinInterval) {
            scheduleStateRefresh()
            return
        }
        lastStateRefreshMs = Date.now()
        stateProcess.running = true
    }

    function normalizedIdentity(value): string {
        return String(value || "").toLowerCase().replace(/[^0-9a-z]/g, "")
    }

    function isBluetoothOutput(node): bool {
        if (!node || !node.isSink || node.isStream)
            return false
        const identity = (node.name || "") + " " + (node.description || "")
            + " " + (node.nickname || "") + " "
            + JSON.stringify(node.properties || {})
        return identity.toLowerCase().includes("bluez")
    }

    function matchesBluetoothOutput(node, address: string,
            deviceName: string): bool {
        if (!isBluetoothOutput(node) || node.ready === false)
            return false
        const addressKey = normalizedIdentity(address)
        const nameKey = normalizedIdentity(deviceName)
        const identity = normalizedIdentity((node.name || "") + " "
            + (node.description || "") + " " + (node.nickname || "")
            + " " + JSON.stringify(node.properties || {}))
        return (addressKey && identity.includes(addressKey))
            || (nameKey && identity.includes(nameKey))
    }

    function bluetoothOutput(address: string, deviceName: string): var {
        for (const node of outputDevices) {
            if (matchesBluetoothOutput(node, address, deviceName))
                return node
        }
        return null
    }

    function requestBluetoothOutput(address: string, deviceName: string,
            autoSelect: bool): void {
        const normalized = String(address || "").toLowerCase()
        if (!normalized)
            return
        pendingBluetoothAddress = normalized
        pendingBluetoothName = deviceName || "Bluetooth audio"
        pendingBluetoothAutoSelect = autoSelect
        bluetoothOutputTimeout.restart()
        Qt.callLater(() => root.reconcileBluetoothOutput())
    }

    function cancelBluetoothOutputRequest(address: string): void {
        if (normalizedIdentity(address)
                !== normalizedIdentity(pendingBluetoothAddress))
            return
        bluetoothOutputTimeout.stop()
        pendingBluetoothAddress = ""
        pendingBluetoothName = ""
        pendingBluetoothAutoSelect = false
    }

    function reconcileBluetoothOutput(): void {
        if (!awaitingBluetoothOutput)
            return
        const address = pendingBluetoothAddress
        const node = bluetoothOutput(address, pendingBluetoothName)
        if (!node)
            return
        const shouldSelect = pendingBluetoothAutoSelect
        const selected = shouldSelect ? setOutputDevice(node) : false
        cancelBluetoothOutputRequest(address)
        bluetoothOutputReady(address, node, selected)
    }

    function scheduleOutputEvent(): void {
        if (!eventsEnabled || outputEventScheduled)
            return
        outputEventScheduled = true
        Qt.callLater(() => {
            root.outputEventScheduled = false
            root.outputLevelChanged(root.volume, root.muted, root.outputName)
        })
    }

    function scheduleMicrophoneEvent(): void {
        if (!eventsEnabled || microphoneEventScheduled)
            return
        microphoneEventScheduled = true
        Qt.callLater(() => {
            root.microphoneEventScheduled = false
            root.microphoneLevelChanged(root.microphoneVolume, root.microphoneMuted, root.inputName)
        })
    }

    property Instantiator micLinkTrackers: Instantiator {
        model: root.inputDevices
        delegate: PwNodeLinkTracker {
            required property var modelData
            node: modelData
            onLinkGroupsChanged: Qt.callLater(root.refreshMicrophoneUsers)
        }
        onObjectAdded: Qt.callLater(root.refreshMicrophoneUsers)
        onObjectRemoved: Qt.callLater(root.refreshMicrophoneUsers)
    }

    property PwObjectTracker nodeTracker: PwObjectTracker {
        objects: Pipewire.nodes.values.filter(node => node?.audio && !node.isStream)
    }

    onOutputDevicesChanged: {
        Qt.callLater(() => root.reconcileBluetoothOutput())
        Qt.callLater(() => root.reconcileRouting())
        outputSettle.restart()
        stateDebounce.restart()
    }
    onInputDevicesChanged: Qt.callLater(() => root.reconcileRouting())
    // Feedback on the island when the output changes (the OSD shows the level).
    onSinkChanged: {
        trackActiveOutput()
        scheduleOutputEvent()
        Qt.callLater(() => root.enforceVolumeLimit())
    }
    // A volume left above the limit before the shell started is fixed too.
    onAvailableChanged: if (available) Qt.callLater(() => root.enforceVolumeLimit())

    property Timer outputSettle: Timer {
        interval: 700
        onTriggered: root.evaluateOutputs()
    }

    property Timer profileGuard: Timer {
        interval: 15000
        onTriggered: {
            root.profileSwitchAddress = ""
            root.pendingOutputAddress = ""
            if (root.pendingMicAddress) {
                const address = root.pendingMicAddress
                root.routingErrorAddress = address
                root.routingError = "The microphone did not start"
                root.pendingMicAddress = ""
                // Do not leave the earbuds in call quality for nothing.
                root.switchProfile(address, "hifi")
            }
        }
    }

    property Timer inputKeyGuard: Timer {
        interval: 6000
        onTriggered: root.pendingInputKey = ""
    }

    property Process mixerCheck: Process {
        running: false
        onExited: code => {
            if (code === 0) {
                Quickshell.execDetached(["pavucontrol", "--tab=" + root.mixerTab])
            } else {
                Quickshell.execDetached(["notify-send", "-a", "Minimal", "-u", "critical",
                    "Sound mixer", "pavucontrol is not installed: run minimal-update"])
            }
        }
    }

    property Process profileProcess: Process {
        property string mode: ""
        property string address: ""
        onExited: code => {
            if (code !== 0 && mode === "headset") {
                root.routingErrorAddress = address
                root.routingError = code === 3 ? "This device has no microphone"
                    : "Could not switch to the microphone"
                root.pendingMicAddress = ""
            }
            if (code !== 0) {
                root.profileSwitchAddress = ""
                root.pendingOutputAddress = ""
            }
            root.refreshRoutingState()
            Qt.callLater(() => root.runNextProfile())
        }
    }

    property Process stateProcess: Process {
        command: ["timeout", "8", root.helperPath, "state"]
        stdout: StdioCollector {
            onStreamFinished: root.applyRoutingState(text)
        }
        onExited: {
            if (root.stateRefreshQueued) {
                root.stateRefreshQueued = false
                Qt.callLater(() => root.refreshRoutingState())
            }
        }
    }

    // The fallback helper forks bash, two pactl calls and jq. Coalesce
    // repeated sink/card events so a chatty Pulse server cannot start a
    // process storm when the native watcher is unavailable.
    readonly property int stateMinInterval: 1500
    property int lastStateRefreshMs: 0

    property Timer stateDebounce: Timer {
        interval: 250
        onTriggered: root.refreshRoutingState()
    }

    // Keep one Pulse connection. The native stream coalesces sink, card
    // and server events, then only publishes a changed routing snapshot.
    property bool nativeRouting: true
    property string routingRows: ""
    property int watcherRestarts: 0
    function readRoutingLine(line: string): void {
        if (!nativeRouting) {
            watcherRestarts = 0
            if (/ on (sink|card|server) /.test(line))
                root.scheduleStateRefresh()
            return
        }
        if (line === "unavailable") {
            nativeRouting = false
            root.scheduleStateRefresh()
        } else if (line === "end") {
            watcherRestarts = 0
            applyRoutingState(routingRows + "end\n")
            routingRows = ""
        } else if (line.startsWith("sink\t") || line.startsWith("card\t")) {
            routingRows += line + "\n"
        }
    }

    property Process routingWatcher: Process {
        command: root.nativeRouting
            ? [Quickshell.shellDir + "/build/minimal-native", "audio-watch"]
            : ["pactl", "subscribe"]
        running: Pipewire.ready && !watcherRestart.running
        stdinEnabled: root.nativeRouting
        environment: root.nativeRouting ? ({}) : ({ LC_ALL: "C" })
        stdout: SplitParser { onRead: line => root.readRoutingLine(line) }
        onExited: {
            root.routingRows = ""
            if (!Pipewire.ready || root.watcherRestarts >= 5)
                return
            watcherRestart.restart()
            // Retry a server restart. Repeated failures fall back to the
            // pactl subscription and the existing one-shot state helper.
            root.watcherRestarts += 1
            if (root.watcherRestarts >= 2 && root.nativeRouting) {
                root.nativeRouting = false
                root.stateDebounce.restart()
            }
        }
    }

    property Timer watcherRestart: Timer { interval: 3000 }

    property Timer bluetoothOutputTimeout: Timer {
        // BlueZ profile connection and WirePlumber node publication are
        // separate asynchronous steps; slower adapters can need several
        // seconds after ServicesResolved before the sink becomes ready.
        interval: 30000
        onTriggered: {
            const address = root.pendingBluetoothAddress
            root.pendingBluetoothAddress = ""
            root.pendingBluetoothName = ""
            root.pendingBluetoothAutoSelect = false
            if (address)
                root.bluetoothOutputUnavailable(address)
        }
    }

    property Connections sinkEvents: Connections {
        target: root.sink?.audio ?? null
        function onVolumesChanged(): void {
            if (!root.enforceVolumeLimit())
                root.scheduleOutputEvent()
        }
        function onMutedChanged(): void {
            root.scheduleOutputEvent()
        }
    }

    property Connections sourceEvents: Connections {
        target: root.source?.audio ?? null
        function onVolumesChanged(): void {
            root.scheduleMicrophoneEvent()
        }
        function onMutedChanged(): void {
            root.scheduleMicrophoneEvent()
        }
    }

    property Timer startupGuard: Timer {
        interval: 900
        running: Pipewire.ready
        onTriggered: root.eventsEnabled = true
    }

    property Timer settleGuard: Timer {
        interval: 2500
        running: Pipewire.ready && !root.devicesSettled
        onTriggered: {
            root.knownOutputKeys = root.keySet(root.outputDevices)
            root.trackActiveOutput()
            root.devicesSettled = true
            root.refreshRoutingState()
        }
    }
}
