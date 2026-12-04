# Performance review

This is a source-level review, not a benchmark on a running desktop. Actual CPU,
GPU, memory and power usage depend on the machine, monitors, wallpaper and open
applications.

## Changes in this update

- **Media cover decoding:** `components/MediaArtwork.qml` limits foreground
  covers to 512 × 512 pixels and atmospheric covers to 128 × 128. The old
  foreground path decoded images at their full resolution, sometimes twice
  during a crossfade. This bounds decoded texture size for unusually large album
  art; no real-world memory saving has been measured.
- **Custom SDDM video:** selection converts the greeter's copy to a silent H.264
  video no larger than 1080p at 30 fps. This bounds the cost of decoding a
  high-resolution/high-frame-rate source at login. Conversion itself costs CPU
  and disk space and may take time; the bundled default is unchanged.

## Further opportunities to measure first

1. **Settings residency and multiple monitors.** Each Island preloads Settings
   and keeps it warm after closing (`island/IslandExpanded.qml`). Lazy-loading
   or sharing it could reduce startup work and memory, but would make the first
   open slower and require careful multi-monitor testing.
2. **Media progress updates.** `MediaService.qml` refreshes position while media
   is playing even when no progress view is visible. Tracking visible consumers
   could reduce wakeups, but must cover the dashboard, media page, transient
   Island and multiple monitors, and refresh immediately when shown.
3. **Wallpaper and effects.** Animated wallpapers, blur and translucent
   surfaces are likely GPU/power consumers. Compare solid versus glass and
   static versus video wallpaper on the actual hardware before changing visual
   defaults.
4. **NetworkManager recovery polling.** The shell checks the system-bus owner
   every 30 seconds to recover from a daemon restart. An event-based D-Bus owner
   change subscription, if supported by the deployed Quickshell version, could
   remove those periodic process launches without weakening recovery.

Before optimizing further, record idle/playing CPU, resident memory, compositor
GPU usage and power with one and multiple monitors. Preserve responsiveness,
notifications, sleep/lock and daemon-restart behavior in regression tests.
