pragma Singleton
import QtQuick

// Minimal's icon set: Lucide (ISC, see assets/fonts/LICENSE-lucide.txt),
// bundled so the shell never depends on a system icon font. Codepoints come
// from lucide-static 1.88.0 font/codepoints.json. Render with
// `font.family: Icons.family`; every name below is a single glyph.
QtObject {
    id: root

    readonly property FontLoader fontLoader: FontLoader {
        // A subset holding only the glyphs below (scripts/subset-icons.sh); the
        // full font stays the system-wide copy for hyprlock and the greeter.
        source: Qt.resolvedUrl("../assets/fonts/lucide-shell.ttf")
    }
    readonly property string family: fontLoader.status === FontLoader.Ready
        ? fontLoader.font.family : "lucide"

    readonly property string user: "\ue19f"
    readonly property string alert: "\ue193"  // triangle-alert
    readonly property string info: "\ue0f9"
    readonly property string circleAlert: "\ue077"
    readonly property string battery: "\ue053"
    readonly property string batteryWarning: "\ue3ac"
    readonly property string batteryLow: "\ue056"
    readonly property string batteryMedium: "\ue057"
    readonly property string batteryFull: "\ue055"
    readonly property string batteryCharging: "\ue054"
    readonly property string plugZap: "\ue45c"
    readonly property string bell: "\ue059"
    readonly property string bellOff: "\ue05a"
    readonly property string bellDot: "\ue42b"
    readonly property string bluetooth: "\ue05c"
    readonly property string bluetoothConnected: "\ue1b8"
    readonly property string bluetoothOff: "\ue1b9"
    readonly property string wifi: "\ue1ae"
    readonly property string wifiOff: "\ue1af"
    readonly property string wifiLow: "\ue5f8"
    readonly property string wifiHigh: "\ue5f7"
    readonly property string ethernet: "\ue620"  // ethernet-port
    readonly property string volume: "\ue1ab"  // volume-2
    readonly property string volumeLow: "\ue1aa"  // volume-1
    readonly property string volumeMute: "\ue1ac"  // volume-x
    readonly property string mic: "\ue118"
    readonly property string micOff: "\ue119"
    readonly property string headphones: "\ue0f1"
    readonly property string sun: "\ue178"
    readonly property string sunMedium: "\ue2b1"
    readonly property string moon: "\ue11e"
    readonly property string coffee: "\ue096"
    readonly property string leaf: "\ue2de"
    readonly property string gauge: "\ue1bf"
    readonly property string zap: "\ue1b4"
    readonly property string calendar: "\ue063"
    readonly property string clock: "\ue087"
    readonly property string timer: "\ue1e0"
    readonly property string camera: "\ue064"
    readonly property string video: "\ue1a5"
    readonly property string record: "\ue345"  // circle-dot
    readonly property string scan: "\ue1cb"  // square-dashed
    readonly property string appWindow: "\ue426"
    readonly property string monitor: "\ue11d"
    readonly property string layers: "\ue529"
    readonly property string music: "\ue122"
    readonly property string disc: "\ue494"  // disc-3
    readonly property string play: "\ue13c"
    readonly property string pause: "\ue12e"
    readonly property string stop: "\ue167"  // square
    readonly property string skipForward: "\ue160"
    readonly property string skipBack: "\ue15f"
    readonly property string cloud: "\ue088"
    readonly property string cloudFog: "\ue214"
    readonly property string cloudSun: "\ue216"
    readonly property string cloudMoon: "\ue215"
    readonly property string cloudRain: "\ue08e"
    readonly property string cloudRainWind: "\ue08f"
    readonly property string cloudLightning: "\ue08c"
    readonly property string cloudSnow: "\ue090"
    readonly property string cloudDrizzle: "\ue08a"
    readonly property string sunrise: "\ue179"
    readonly property string sunset: "\ue17a"
    readonly property string wind: "\ue1b0"
    readonly property string droplets: "\ue0b5"
    readonly property string eye: "\ue0ba"
    readonly property string thermometer: "\ue186"
    readonly property string cpu: "\ue0a9"
    readonly property string gpu: "\ue66a"
    readonly property string memory: "\ue445"  // memory-stick
    readonly property string hardDrive: "\ue0ed"
    readonly property string power: "\ue140"
    readonly property string lock: "\ue10b"
    readonly property string logOut: "\ue10e"
    readonly property string rotateCw: "\ue149"
    readonly property string rotateCcw: "\ue148"
    readonly property string snowflake: "\ue165"
    readonly property string panelTop: "\ue435"
    readonly property string puzzle: "\ue29c"
    readonly property string house: "\ue0f5"
    readonly property string sliders: "\ue29a"  // sliders-horizontal
    readonly property string settings: "\ue154"
    readonly property string search: "\ue151"
    readonly property string palette: "\ue1dd"
    readonly property string image: "\ue0f6"
    readonly property string folder: "\ue0d7"
    readonly property string folderOpen: "\ue247"
    readonly property string copy: "\ue09e"
    readonly property string externalLink: "\ue0b9"
    readonly property string keyboard: "\ue284"
    readonly property string mouse: "\ue28e"
    readonly property string smartphone: "\ue163"
    readonly property string layoutDashboard: "\ue1c1"
    readonly property string chart: "\ue2a3"  // chart-column
    readonly property string check: "\ue06c"
    readonly property string x: "\ue1b2"
    readonly property string plus: "\ue13d"
    readonly property string minus: "\ue11c"
    readonly property string trash: "\ue18e"  // trash-2
    readonly property string refresh: "\ue145"  // refresh-cw
    readonly property string spinner: "\ue10a"  // loader-circle
    readonly property string circleX: "\ue084"
    readonly property string chevronDown: "\ue06d"
    readonly property string chevronUp: "\ue070"
    readonly property string chevronLeft: "\ue06e"
    readonly property string chevronRight: "\ue06f"
    readonly property string arrowLeft: "\ue048"
    readonly property string gripVertical: "\ue0eb"
    readonly property string dot: "\ue44f"
}
