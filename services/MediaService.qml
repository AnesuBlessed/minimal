pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import "../core"

QtObject {
    id: root

    readonly property list<MprisPlayer> players: Mpris.players.values
    property MprisPlayer activePlayer: null
    property bool selectionPinned: false
    property real position: 0
    property bool eventsEnabled: false

    // Interpolated playback head for progress views. Authoritative reads
    // arrive about once a second (Config.media.positionInterval); between
    // them this value extrapolates from the last read at the wall clock,
    // so bars and rings glide instead of stepping every second. It is
    // re-anchored on every authoritative read, so it can never drift more
    // than one interval from the player, and it snaps back to `position`
    // whenever playback is not advancing (paused, stopped, seek jump).
    // Units match `position`: Quickshell reports MPRIS position/length
    // in seconds (qreal), not the microseconds MPRIS uses on the wire.
    property real displayPosition: 0
    property real positionAnchor: 0
    property real anchorTimeMs: 0

    onPositionChanged: {
        if (!playing || Math.abs(position - displayPosition) > 2)
            anchorDisplayPosition()
    }

    readonly property bool available: activePlayer !== null
    readonly property var selectablePlayers: players.filter(player =>
        player && player.canControl && !isIdle(player))
    readonly property int playerCount: selectablePlayers.length
    readonly property string identity: activePlayer?.identity || "Media"
    readonly property string title: activePlayer?.trackTitle || "Unknown track"
    readonly property string artist: activePlayer?.trackArtist || identity
    readonly property string album: activePlayer?.trackAlbum || ""
    readonly property url artwork: activePlayer?.trackArtUrl || ""
    readonly property real duration: activePlayer?.lengthSupported
        ? Math.max(0, activePlayer.length) : 0
    readonly property real progress: duration > 0
        ? Math.max(0, Math.min(1, displayPosition / duration)) : 0
    readonly property bool playing: activePlayer?.playbackState
        === MprisPlaybackState.Playing
    readonly property bool paused: activePlayer?.playbackState
        === MprisPlaybackState.Paused
    readonly property bool canToggle: activePlayer?.canTogglePlaying
        || (playing ? activePlayer?.canPause : activePlayer?.canPlay) || false
    readonly property bool canPrevious: activePlayer?.canGoPrevious ?? false
    readonly property bool canNext: activePlayer?.canGoNext ?? false
    readonly property bool canSeek: activePlayer?.canSeek ?? false
    readonly property bool hoverVisible: Config.media.hoverMode === "available"
        ? available : Config.media.hoverMode === "playing" ? playing : false

    signal presentationRequested()
    signal presentationDismissRequested()

    function isIdle(player: MprisPlayer): bool {
        return player !== null
            && player.playbackState === MprisPlaybackState.Stopped
            && !player.trackTitle && !player.trackArtist
    }

    function resolveActivePlayer(): void {
        const candidates = selectablePlayers
        const detailed = candidates.filter(player => player.trackArtist
            || player.trackAlbum)
        // Keep the selected track through pause. A browser tab can report
        // Playing at the same time and must not silently take over the controls.
        if (activePlayer && candidates.includes(activePlayer)) {
            // MPRIS metadata often arrives after the player list. Promote a
            // richer track unless the user explicitly selected this player.
            if (!selectionPinned && !activePlayer.trackArtist
                    && !activePlayer.trackAlbum && detailed.length > 0) {
                activePlayer = (Config.media.preferPlaying
                    ? detailed.find(player => player.isPlaying) : null)
                    || detailed[0]
            }
            return
        }

        selectionPinned = false
        // Prefer an actual track's metadata over a browser tab's page title.
        const pool = detailed.length > 0 ? detailed : candidates
        activePlayer = (Config.media.preferPlaying
            ? pool.find(player => player.isPlaying) : null) || pool[0] || null
    }

    function selectNextPlayer(): void {
        if (playerCount < 2)
            return
        const index = selectablePlayers.indexOf(activePlayer)
        selectionPinned = true
        activePlayer = selectablePlayers[(index + 1) % playerCount]
    }

    function setPresentationsEnabled(enabled: bool): void {
        SettingsStore.setMediaToggle("enabled", enabled)
        if (!enabled)
            presentationDismissRequested()
    }

    function setPreferPlaying(enabled: bool): void {
        if (SettingsStore.setMediaToggle("preferPlaying", enabled))
            resolveActivePlayer()
    }

    function setPresentationTimeout(milliseconds: real): void {
        SettingsStore.setMediaPresentationTimeout(milliseconds)
    }

    function setHoverMode(mode: string): void {
        SettingsStore.setMediaHoverMode(mode)
    }

    function resetPreferences(): void {
        SettingsStore.resetMedia()
        resolveActivePlayer()
    }

    function togglePlaying(): void {
        if (playing) {
            if (activePlayer?.canPause)
                activePlayer.pause()
            else if (activePlayer?.canTogglePlaying)
                activePlayer.togglePlaying()
        } else if (activePlayer?.canPlay) {
            activePlayer.play()
        } else if (activePlayer?.canTogglePlaying) {
            activePlayer.togglePlaying()
        }
    }

    // Pause every player that is playing, not only the one shown: when
    // headphones go away, playback stops instead of moving to the speakers.
    // Returns how many were paused.
    function pauseAll(): int {
        let paused = 0
        for (const player of players) {
            if (player?.playbackState !== MprisPlaybackState.Playing)
                continue
            if (player.canPause)
                player.pause()
            else if (player.canTogglePlaying)
                player.togglePlaying()
            else
                continue
            paused += 1
        }
        return paused
    }

    function previous(): void {
        if (canPrevious)
            activePlayer.previous()
    }

    function next(): void {
        if (canNext)
            activePlayer.next()
    }

    function seekTo(fraction: real): void {
        if (canSeek && duration > 0)
            activePlayer.position = Math.max(0, Math.min(1, fraction)) * duration
    }

    function refreshPosition(): void {
        // A browser can withdraw its player during a burst of signals.
        // Resolve membership after the burst and read once per event loop.
        if (positionUsers > 0)
            Qt.callLater(root.readVisiblePosition)
    }

    function anchorDisplayPosition(): void {
        positionAnchor = position
        anchorTimeMs = Date.now()
        displayPosition = position
    }

    function extrapolateDisplayPosition(): void {
        // Seconds, at the player's own rate (podcasts at 1.5x and the
        // like); Quickshell's `rate` defaults to 1 when unsupported.
        const playerRate = activePlayer?.rate
        const rate = Number.isFinite(playerRate) && playerRate !== 0 ? playerRate : 1
        const elapsed = Math.max(0, Date.now() - anchorTimeMs) / 1000
        const extrapolated = positionAnchor + elapsed * rate
        displayPosition = duration > 0
            ? Math.max(0, Math.min(duration, extrapolated)) : Math.max(0, extrapolated)
    }

    function readVisiblePosition(): void {
        const player = activePlayer
        if (positionUsers > 0 && player && selectablePlayers.includes(player)
                && player.positionSupported) {
            position = Math.max(0, player.position)
            anchorDisplayPosition()
        }
    }

    function queuePresentation(): void {
        const player = activePlayer
        if (eventsEnabled && player && player.trackTitle)
            presentationDebounce.restart()
    }

    onSelectablePlayersChanged: resolveActivePlayer()
    onActivePlayerChanged: {
        position = 0
        refreshPosition()
        if (eventsEnabled)
            queuePresentation()
    }

    property Instantiator playerWatcher: Instantiator {
        model: root.players
        delegate: Connections {
            required property MprisPlayer modelData
            target: modelData

            // Metadata can arrive after a browser has published its title.
            // Resolve once after the player's burst of property changes.
            function onMetadataChanged(): void {
                Qt.callLater(root.resolveActivePlayer)
            }

            function onIsPlayingChanged(): void {
                Qt.callLater(root.resolveActivePlayer)
            }

            function onTrackChanged(): void {
                if (modelData === root.activePlayer) {
                    root.position = 0
                    root.refreshPosition()
                }
                Qt.callLater(root.resolveActivePlayer)
                if (modelData === root.activePlayer)
                    root.queuePresentation()
            }
        }
    }

    property Connections activePlayerConnections: Connections {
        target: root.activePlayer

        function onPlaybackStateChanged(): void {
            root.refreshPosition()
            root.queuePresentation()
        }

        function onPositionChanged(): void {
            root.refreshPosition()
        }

        function onLengthChanged(): void {
            root.refreshPosition()
        }
    }

    // Only the progress views need periodic position reads. Track and
    // playback changes continue to arrive through MPRIS signals.
    property int positionUsers: 0
    property Timer positionTimer: Timer {
        id: positionTimer
        interval: Config.media.positionInterval
        repeat: true
        running: root.positionUsers > 0 && root.playing && !!root.activePlayer?.positionSupported
        triggeredOnStart: true
        onTriggered: root.refreshPosition()
    }

    // 10 Hz extrapolation tick, gated exactly like positionTimer: only
    // while a progress view is counting and the player is advancing.
    property Timer displayTimer: Timer {
        interval: 100
        repeat: true
        running: root.positionUsers > 0 && root.playing && root.duration > 0
        onTriggered: root.extrapolateDisplayPosition()
    }

    property Timer presentationDebounce: Timer {
        id: presentationDebounce
        interval: 180
        onTriggered: root.presentationRequested()
    }

    // Suppress presentations for tracks already playing at shell startup.
    // List, control capability, playback and metadata changes drive selection.
    property Timer startupCheck: Timer {
        interval: 1000
        running: true
        repeat: false
        onTriggered: {
            root.resolveActivePlayer()
            root.eventsEnabled = true
        }
    }
}
