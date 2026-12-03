# Zenith work roadmap

Work is being delivered one feature at a time. Automated or simulated checks do
not replace testing on the user's Hyprland desktop. The user plans to test the
changes together later; live checks are intentionally deferred until then.

## In progress: Zenith display manager

Inspired by Station's multi-monitor concept, but implemented in Zenith; the
Omarchy plugin is not installed or required.

- **Implemented, live testing pending:** active-output overview, Island
  selection, scale/mode/orientation/edge-placement previews, drag-to-suggest,
  manual presets, and opt-in automatic restoration for a single identifiable
  display at login. Confirmed changes update the automatic profile. A two-output
  extended layout supports guarded mirror/disable and session restoration.
  Display previews use an independent 20-second watchdog; external changes can
  prevent a stale rollback. Personal monitor configuration is not rewritten.
- **Still to do:** automatic persistence for multiple outputs, mirroring and
  disabled states; managing outputs already disabled or mirrored outside Zenith;
  hotplug restoration; free-form arrangement; and real Hyprland/QML hardware
  testing (including workspace movement and recovery). Mode previews require a reported
  8-bit format. No Station/Omarchy plugin is installed.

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
