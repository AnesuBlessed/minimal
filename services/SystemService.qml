pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../core"

QtObject {
    id: root

    property real cpuUsage: 0
    property real memoryUsage: 0
    property real temperature: 0
    property real gpuTemperature: 0
    property real gpuUsage: 0
    property real diskUsage: 0
    property real memoryTotalBytes: 0
    property real memoryUsedBytes: 0
    property real diskTotalBytes: 0
    property real diskUsedBytes: 0
    property real uptimeSeconds: 0
    property bool cpuAvailable: false
    property bool memoryAvailable: false
    property bool temperatureAvailable: false
    property bool storageAvailable: false
    property bool gpuAvailable: false
    property bool gpuTemperatureAvailable: false
    property bool gpuUsageAvailable: false
    // Wait for discovery. The first ACPI zone may measure the chassis.
    property string cpuTemperaturePath: ""
    property string gpuTemperaturePath: ""
    property string gpuLoadPath: ""
    property string cpuModel: "Processor unavailable"
    property string gpuModel: "Graphics unavailable"
    property string osName: "Linux"
    property string kernelRelease: ""
    readonly property string userName: String(Quickshell.env("USER") || "")
    property real previousCpuTotal: 0
    property real previousCpuIdle: 0

    // Network throughput in bytes per second, summed over physical-looking
    // interfaces (loopback, bridges and container veths would double count).
    property real networkDownRate: 0
    property real networkUpRate: 0
    property bool networkAvailable: false
    property string networkInterface: ""
    property real previousNetworkTime: 0
    property var previousInterfaceBytes: ({})
    // Interfaces whose traffic is already counted on a physical link:
    // loopback, bridges, container/VM links and VPN tunnels.
    readonly property var virtualInterfacePattern:
        /^(lo|br|veth|docker|virbr|vnet|tap|tun|wg|tailscale|zt|vmnet|vboxnet|podman|cni|flannel)/

    // Short rolling histories for the System page graphs: one sample per
    // metrics tick, oldest first. Recorded in the background (see
    // metricsTimer) so the graphs are already populated when the page opens.
    readonly property int historyLength: 60
    readonly property int historyWindowSeconds: Math.round(
        historyLength * Config.system.metricsInterval / 1000)
    readonly property string historyWindowLabel: historyWindowSeconds >= 60
        ? Math.round(historyWindowSeconds / 60) + " min"
        : historyWindowSeconds + " sec"
    property var cpuHistory: []
    property var downHistory: []
    property var upHistory: []

    readonly property int cpuPercent: Math.round(cpuUsage * 100)
    readonly property int memoryPercent: Math.round(memoryUsage * 100)
    readonly property int diskPercent: Math.round(diskUsage * 100)
    readonly property int temperatureInt: Math.round(temperature)
    readonly property int gpuTemperatureInt: Math.round(gpuTemperature)
    readonly property int gpuPercent: Math.round(gpuUsage * 100)
    readonly property string memoryLabel: formatBytes(memoryUsedBytes)
        + " / " + formatBytes(memoryTotalBytes)
    readonly property string diskLabel: storageAvailable
        ? formatBytes(diskUsedBytes) + " / " + formatBytes(diskTotalBytes) : "Unavailable"
    readonly property string uptimeLabel: formatUptime(uptimeSeconds)
    readonly property string downRateLabel: formatRate(networkDownRate)
    readonly property string upRateLabel: formatRate(networkUpRate)
    readonly property string summaryLabel: "CPU " + cpuPercent + "%"
    readonly property string summaryDetail: "RAM " + memoryPercent + "%"
        + (temperatureAvailable ? " · " + temperatureInt + "°C" : "")

    property IpcHandler metricsIpc: IpcHandler {
        target: "system-metrics"

        function status(): string {
            // Report the latest sample and start discovery on a direct
            // request even if no page has needed temperatures yet.
            root.probeSensors()
            return "CPU=" + root.cpuPercent
                + " CPU_TEMP=" + (root.temperatureAvailable
                    ? root.temperatureInt : "NA")
                + " GPU=" + (root.gpuUsageAvailable ? root.gpuPercent : "NA")
                + " GPU_TEMP=" + (root.gpuTemperatureAvailable
                    ? root.gpuTemperatureInt : "NA")
                + " GPU_TEMP_PATH=" + root.gpuTemperaturePath
                + " GPU_LOAD_PATH=" + root.gpuLoadPath
        }
    }

    function parseCpu(text): void {
        const line = text.split("\n", 1)[0].trim().split(/\s+/)
        if (line.length < 6 || line[0] !== "cpu") {
            cpuAvailable = false
            return
        }

        let total = 0
        // Linux already includes guest and guest_nice in user and nice.
        // Stop at steal so time running a VM isn't counted twice.
        for (let index = 1; index < Math.min(9, line.length); index++)
            total += Number(line[index]) || 0
        const idle = (Number(line[4]) || 0) + (Number(line[5]) || 0)

        if (previousCpuTotal > 0 && total > previousCpuTotal) {
            const totalDelta = total - previousCpuTotal
            const idleDelta = idle - previousCpuIdle
            cpuUsage = Math.max(0, Math.min(1, 1 - idleDelta / totalDelta))
            cpuAvailable = true
        }
        previousCpuTotal = total
        previousCpuIdle = idle
    }

    function parseNetwork(text, now): void {
        let rx = 0
        let tx = 0
        let found = false
        const perInterface = {}
        for (const raw of text.split("\n")) {
            const colon = raw.indexOf(":")
            if (colon < 0)
                continue
            const name = raw.substring(0, colon).trim()
            if (!name.length || virtualInterfacePattern.test(name))
                continue
            const fields = raw.substring(colon + 1).trim().split(/\s+/)
            if (fields.length < 9)
                continue
            const received = Number(fields[0])
            const sent = Number(fields[8])
            if (!Number.isFinite(received) || !Number.isFinite(sent) || received < 0 || sent < 0)
                continue
            perInterface[name] = {rx: received, tx: sent, total: received + sent}
            found = true
        }
        if (!found) {
            networkInterface = ""
            networkAvailable = false
            networkDownRate = 0
            networkUpRate = 0
            previousInterfaceBytes = {}
            return
        }
        // Name the interface moving the most bytes since the last sample.
        // While everything is idle keep the current name, or start with the
        // interface that has carried the most traffic overall.
        let busiest = (networkInterface in perInterface) ? networkInterface : ""
        let busiestDelta = 0
        let largest = ""
        let comparable = false
        for (const name in perInterface) {
            const current = perInterface[name]
            if (!largest.length || current.total > perInterface[largest].total)
                largest = name
            // A newly attached link can already have a lifetime of traffic.
            // Only add deltas for links with two comparable readings.
            const previous = previousInterfaceBytes[name]
            if (!previous || current.rx < previous.rx || current.tx < previous.tx)
                continue
            comparable = true
            rx += current.rx - previous.rx
            tx += current.tx - previous.tx
            const delta = current.total - previous.total
            if (delta > busiestDelta) {
                busiest = name
                busiestDelta = delta
            }
        }
        networkInterface = busiest.length ? busiest : largest
        previousInterfaceBytes = perInterface

        const elapsed = (now - previousNetworkTime) / 1000
        networkAvailable = comparable && elapsed > 0
        networkDownRate = networkAvailable ? rx / elapsed : 0
        networkUpRate = networkAvailable ? tx / elapsed : 0
        previousNetworkTime = now
    }

    // `count` copies: one reading taken while no graph was visible stands
    // for every interval it averaged (see historyTimer).
    function appendHistory(list, value, count): var {
        const copies = Math.max(1, Math.min(historyLength, Math.round(count || 1)))
        const next = list.concat(Array(copies).fill(value))
        return next.length > historyLength ? next.slice(next.length - historyLength) : next
    }

    // Unavailable readings record as zero once a history exists, so old
    // samples keep scrolling out instead of posing as recent ones.
    function recordHistory(count): void {
        if (cpuAvailable || cpuHistory.length)
            cpuHistory = appendHistory(cpuHistory, cpuAvailable ? cpuUsage : 0, count)
        if (networkAvailable || downHistory.length) {
            downHistory = appendHistory(downHistory, networkAvailable ? networkDownRate : 0, count)
            upHistory = appendHistory(upHistory, networkAvailable ? networkUpRate : 0, count)
        }
    }

    function formatRate(bytesPerSecond): string {
        if (!Number.isFinite(bytesPerSecond) || bytesPerSecond < 1)
            return "0 KB/s"
        if (bytesPerSecond < 1024)
            return Math.round(bytesPerSecond) + " B/s"
        if (bytesPerSecond < 1048576) {
            const kib = bytesPerSecond / 1024
            return (kib >= 100 ? Math.round(kib) : kib.toFixed(1)) + " KB/s"
        }
        const mib = bytesPerSecond / 1048576
        return (mib >= 100 ? Math.round(mib) : mib.toFixed(1)) + " MB/s"
    }

    function parseMemory(text): void {
        const totalMatch = text.match(/^MemTotal:\s+(\d+)\s+kB$/m)
        const availableMatch = text.match(/^MemAvailable:\s+(\d+)\s+kB$/m)
        if (!totalMatch || !availableMatch || Number(totalMatch[1]) <= 0) {
            memoryAvailable = false
            return
        }
        memoryAvailable = true

        memoryTotalBytes = Number(totalMatch[1]) * 1024
        memoryUsedBytes = Math.max(0,
            memoryTotalBytes - Number(availableMatch[1]) * 1024)
        memoryUsage = memoryTotalBytes > 0 ? memoryUsedBytes / memoryTotalBytes : 0
    }

    function parseUptime(text): void {
        const value = Number(text.trim().split(/\s+/)[0])
        if (Number.isFinite(value) && value >= 0)
            uptimeSeconds = value
    }

    function parseCpuModel(text): void {
        const match = text.match(/^model name\s*:\s*(.+)$/m)
        if (match && match[1].trim().length > 0)
            cpuModel = match[1].trim()
    }

    function parseOsRelease(text): void {
        const match = text.match(/^PRETTY_NAME=(?:"([^"]+)"|([^\n]+))$/m)
        const value = match ? (match[1] || match[2] || "").trim() : ""
        if (value.length > 0)
            osName = value
    }

    function parseGpuModels(text): void {
        const models = []
        for (const line of text.split("\n")) {
            if (!line.includes("VGA compatible controller")
                    && !line.includes("3D controller"))
                continue
            const fields = []
            const expression = /"([^"]*)"/g
            let match
            while ((match = expression.exec(line)) !== null)
                fields.push(match[1])
            if (fields.length < 3)
                continue
            const bracketed = fields[2].match(/\[([^\]]+)\]/)
            const model = (bracketed ? bracketed[1] : fields[2]).trim()
            if (model.length > 0 && !models.includes(model))
                models.push(model)
        }
        gpuAvailable = models.length > 0
        gpuModel = gpuAvailable ? models.join(" · ") : "Graphics unavailable"
    }

    function parseTemperature(text): void {
        const value = Number(text.trim() || NaN) / 1000
        temperatureAvailable = Number.isFinite(value) && value > -50 && value < 200
        if (temperatureAvailable)
            temperature = value
    }

    function parseGpuTemperature(text): void {
        const value = Number(text.trim() || NaN) / 1000
        gpuTemperatureAvailable = Number.isFinite(value)
            && value > -50 && value < 200
        if (gpuTemperatureAvailable)
            gpuTemperature = value
    }

    function parseGpuUsage(text): void {
        const value = Number(text.trim() || NaN)
        gpuUsageAvailable = Number.isFinite(value) && value >= 0 && value <= 100
        if (gpuUsageAvailable)
            gpuUsage = value / 100
    }

    function applySensorPaths(output: string): void {
        let paths
        try {
            paths = JSON.parse(output)
        } catch (error) {
            console.warn("Minimal: could not read sensor paths", error)
            return
        }
        // FileView preloads when its path changes. Avoid a second read here.
        cpuTemperaturePath = paths.thermal || ""
        gpuTemperaturePath = paths.gpuThermal || ""
        gpuLoadPath = paths.gpuLoad || ""
        if (!cpuTemperaturePath) temperatureAvailable = false
        if (!gpuTemperaturePath) gpuTemperatureAvailable = false
        if (!gpuLoadPath) gpuUsageAvailable = false
    }

    function parseDisk(text): bool {
        const lines = text.trim().split("\n")
        if (lines.length < 2)
            return false
        const fields = lines[lines.length - 1].trim().split(/\s+/)
        if (fields.length < 5)
            return false

        const total = Number(fields[0])
        const used = Number(fields[1])
        if (!Number.isFinite(total) || !Number.isFinite(used) || total <= 0)
            return false
        diskTotalBytes = total
        diskUsedBytes = used
        const reportedPercent = Number(fields[3].replace("%", "")) / 100
        diskUsage = Number.isFinite(reportedPercent)
            ? Math.max(0, Math.min(1, reportedPercent))
            : Math.max(0, Math.min(1, used / total))
        return true
    }

    function formatBytes(bytes): string {
        if (!Number.isFinite(bytes) || bytes <= 0)
            return "0 GiB"
        const gibibytes = bytes / 1073741824
        return (gibibytes >= 10 ? Math.round(gibibytes) : gibibytes.toFixed(1)) + " GiB"
    }

    function formatUptime(seconds): string {
        if (!Number.isFinite(seconds) || seconds < 0)
            return "Unavailable"
        const days = Math.floor(seconds / 86400)
        const hours = Math.floor((seconds % 86400) / 3600)
        const minutes = Math.floor((seconds % 3600) / 60)
        if (days > 0)
            return days + "d " + hours + "h"
        return hours > 0 ? hours + "h " + minutes + "m" : minutes + "m"
    }

    function refreshFastMetrics(): void {
        memoryStats.reload()
        uptimeStats.reload()
    }

    // FileView.reload() is asynchronous; record the previous tick's samples
    // first so each history entry pairs CPU and network from the same read.
    property real lastHistorySample: 0
    function sampleHistory(): void {
        const now = Date.now()
        const steps = lastHistorySample > 0
            ? Math.round((now - lastHistorySample) / Config.system.metricsInterval) : 1
        lastHistorySample = now
        recordHistory(Math.max(1, Math.min(historyHiddenFactor, steps)))
        cpuStats.reload()
        networkStats.reload()
    }

    property FileView cpuStats: FileView {
        id: cpuStats
        path: "/proc/stat"
        preload: true
        watchChanges: false
        printErrors: true
        onLoaded: root.parseCpu(text())
        onLoadFailed: root.cpuAvailable = false
    }

    property FileView networkStats: FileView {
        id: networkStats
        path: "/proc/net/dev"
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseNetwork(text(), Date.now())
        onLoadFailed: root.networkAvailable = false
    }

    property FileView memoryStats: FileView {
        id: memoryStats
        path: "/proc/meminfo"
        preload: true
        watchChanges: false
        printErrors: true
        onLoaded: root.parseMemory(text())
        onLoadFailed: root.memoryAvailable = false
    }

    property FileView uptimeStats: FileView {
        id: uptimeStats
        path: "/proc/uptime"
        preload: true
        watchChanges: false
        printErrors: true
        onLoaded: root.parseUptime(text())
    }

    property FileView cpuInfo: FileView {
        path: root.hardwareProbed ? "/proc/cpuinfo" : ""
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseCpuModel(text())
    }

    property FileView kernelInfo: FileView {
        path: root.systemProbed ? "/proc/sys/kernel/osrelease" : ""
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.kernelRelease = text().trim()
    }

    property FileView osRelease: FileView {
        path: root.systemProbed ? "/etc/os-release" : ""
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseOsRelease(text())
    }

    property FileView temperatureStats: FileView {
        id: temperatureStats
        path: root.cpuTemperaturePath
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseTemperature(text())
        onLoadFailed: root.temperatureAvailable = false
    }

    property FileView gpuTemperatureStats: FileView {
        id: gpuTemperatureStats
        path: root.gpuTemperaturePath
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseGpuTemperature(text())
        onLoadFailed: root.gpuTemperatureAvailable = false
    }

    property FileView gpuLoadStats: FileView {
        id: gpuLoadStats
        path: root.gpuLoadPath
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: root.parseGpuUsage(text())
        onLoadFailed: root.gpuUsageAvailable = false
    }

    // Keep one entry per Island. Home and System show disk usage, while
    // only System and the desktop Power page show a temperature.
    property var visibleConsumers: []
    readonly property bool consumerVisible: visibleConsumers.length > 0
    readonly property bool systemVisible: visibleConsumers.some(entry => entry.page === "system")
    readonly property bool storageVisible: systemVisible
        || visibleConsumers.some(entry => entry.page === "overview")
    readonly property bool temperatureVisible: systemVisible
        || visibleConsumers.some(entry => entry.page === "power")
    function setConsumerPage(consumer, page: string): void {
        const current = visibleConsumers.find(entry => entry.consumer === consumer)
        if ((current?.page ?? "") === page) return
        const next = visibleConsumers.filter(entry => entry.consumer !== consumer)
        if (page) next.push({ consumer, page })
        visibleConsumers = next
    }

    // The one metrics timer: when a graph is on screen it wakes every
    // metricsInterval and does both the fast /proc reads (memory, uptime)
    // and the history sample (CPU, network).
    // Only sample history while hidden. CPU and network rates are averages
    // over the elapsed interval. Fill the matching number of graph points.
    readonly property int historyHiddenFactor: BatteryService.onBattery ? 15 : 10
    property Timer metricsTimer: Timer {
        interval: root.consumerVisible ? Config.system.metricsInterval
            : Config.system.metricsInterval * root.historyHiddenFactor
        running: Config.system.backgroundHistory || root.consumerVisible
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (root.consumerVisible)
                root.refreshFastMetrics()
            root.sampleHistory()
        }
    }

    property Timer temperatureTimer: Timer {
        interval: Config.system.temperatureInterval
        running: root.temperatureVisible
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (root.cpuTemperaturePath.length > 0)
                temperatureStats.reload()
            if (root.gpuTemperaturePath.length > 0)
                gpuTemperatureStats.reload()
            if (root.gpuLoadPath.length > 0)
                gpuLoadStats.reload()
        }
    }

    // Reopening the Island should not launch df again for a fresh reading.
    // Keep the original deadline across close/open cycles and monitor changes.
    property real lastStorageRead: 0
    function scheduleStorage(): void {
        storageTimer.stop()
        if (!storageVisible || diskQuery.running)
            return
        const age = Date.now() - lastStorageRead
        if (lastStorageRead === 0 || age < 0 || age >= Config.system.storageInterval) {
            diskQuery.running = true
            return
        }
        storageTimer.interval = Config.system.storageInterval - age
        storageTimer.start()
    }

    property Timer storageTimer: Timer {
        id: storageTimer
        repeat: false
        onTriggered: root.scheduleStorage()
    }

    property Process diskQuery: Process {
        id: diskQuery
        command: ["df", "-B1", "--output=size,used,avail,pcent,target", Config.system.storagePath]
        running: false
        stdout: StdioCollector { id: diskOutput }
        onExited: (exitCode, exitStatus) => {
            root.storageAvailable = exitCode === 0 && root.parseDisk(diskOutput.text)
            root.lastStorageRead = Date.now()
            root.scheduleStorage()
        }
    }

    onStorageVisibleChanged: scheduleStorage()

    property bool hardwareProbed: false
    function probeSensors(): void {
        if (hardwareProbed) return
        hardwareProbed = true
        sensorPathQuery.running = true
    }
    onTemperatureVisibleChanged: if (temperatureVisible) probeSensors()

    // Only System shows the GPU model, OS and kernel release.
    property bool systemProbed: false
    onSystemVisibleChanged: {
        if (systemVisible && !systemProbed) {
            systemProbed = true
            gpuQuery.running = true
        }
    }

    property Process gpuQuery: Process {
        command: ["lspci", "-mm"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: root.parseGpuModels(text)
        }

        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                root.gpuAvailable = false
        }
    }

    property Process sensorPathQuery: Process {
        command: [Quickshell.shellDir + "/build/minimal-native", "sensors"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: root.applySensorPaths(text)
        }
    }
}
