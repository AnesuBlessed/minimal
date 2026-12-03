# Zenith work roadmap

Work is being delivered one feature at a time. Automated or simulated checks do
not replace testing on the user's Hyprland desktop. The user plans to test the
changes together later; live checks are intentionally deferred until then.

## In progress: Zenith display manager

Inspired by Station's multi-monitor concept, but implemented in Zenith; the
Omarchy plugin is not installed or required.

- **Implemented, live testing pending:** active-output overview, Zenith Island
  primary selection, and session-only scale, resolution/refresh, orientation and
  relative placement previews with start, center and end edge alignment, and
  drag-to-suggest placement on the display map.
  Previews use a 20-second independent recovery
  watchdog, and refuse unsafe or conflicting layouts rather than overwrite them.
  One preset per connector can be saved in private Zenith state and manually
  previewed in a future session; it does not alter startup monitor rules.
  Mock display transactions and shell regressions, QML syntax parsing, and
  installer presentation tests pass; none substitute for a live desktop test.
- **Still to do:** safe automatic persistence of confirmed settings at login,
  free-form arrangement beyond edge snapping, mirrored and disabled output
  handling, and real multi-monitor testing. Arrangement does not silently
  reposition other outputs. Mode previews require a
  reported 8-bit output format. No feature here should install Station.

## Remaining requested work

1. **Lock-screen responsiveness — implemented for Zenith's marked layout,
   live testing pending:** a temporary layout scales to the smallest connected
   logical screen and follows reduced-motion settings. The original config is
   untouched and unrecognized layouts fall back to normal Hyprlock. Test real
   authentication, power actions, monitor hotplug, geometry and scaling on the
   user's desktop; non-Zenith layouts are not modified.
2. **Safe update tool — implemented, live testing pending:** preview and apply
   fast-forward updates with isolated native builds and binary backups, without
   rerunning the installer or replacing personal configuration. Copied Hyprland,
   foot and SDDM files still require manual review/deployment; automated config
   migration and on-device validation remain open.
3. **Responsiveness — in progress:** expanded Island pages fit the screen's
   logical dimensions, and Settings navigation scrolls and keeps keyboard focus
   visible. The marked Zenith lock layout now scales for smaller screens;
   resting/notification surfaces and very small or scaled displays still need
   adaptation and real desktop testing.
4. **Backup and restore — implemented for user configuration, live testing
   pending:** private snapshots, previews and selective restore, with existing
   items preserved on replacement. Installer config backups are supported;
   system files, packages, services and home files still require manual recovery.
5. **Visual polish — pending:** review transitions, spacing, typography and
   light/dark consistency across the desktop.
6. **Accessibility — in progress:** Settings navigation and shared toggle,
   slider, stepper, choice and connectivity controls expose names/actions and
   keyboard focus; media seeking and weather refresh are keyboard accessible.
   A complete screen-reader, keyboard, contrast and reduced-
   motion review across the desktop remains to be done on a live system.

Each completed step should update this file with what was implemented, how it
was checked and what still needs physical testing. No live result should be
claimed without actually performing it.
