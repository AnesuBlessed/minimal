# Zenith work roadmap

Work is being delivered one feature at a time. Automated or simulated checks do
not replace testing on the user's Hyprland desktop. The user plans to test the
changes together later; live checks are intentionally deferred until then.

## In progress: Zenith display manager

Inspired by Station's multi-monitor concept, but implemented in Zenith; the
Omarchy plugin is not installed or required.

- **Implemented, live testing pending:** active-output overview, Zenith Island
  primary selection, and session-only scale, resolution/refresh, orientation and
  relative placement previews with start, center and end edge alignment.
  Previews use a 20-second independent recovery
  watchdog, and refuse unsafe or conflicting layouts rather than overwrite them.
  One preset per connector can be saved in private Zenith state and manually
  previewed in a future session; it does not alter startup monitor rules.
  Mock display transactions and shell regressions, QML syntax parsing, and
  installer presentation tests pass; none substitute for a live desktop test.
- **Still to do:** safe automatic persistence of confirmed settings at login,
  richer arrangement (including drag-and-drop if feasible), mirrored and disabled
  output handling, and real multi-monitor testing. Arrangement does not silently
  reposition other outputs. Mode previews require a
  reported 8-bit output format. No feature here should install Station.

## Remaining requested work

1. **Lock-screen live test and refinement — deferred:** test authentication,
   power actions, geometry and scaling on the user's actual desktop. The code
   has isolated tests but no live Hyprland verification in this environment.
2. **Safe update tool — implemented, live testing pending:** preview and apply
   fast-forward updates with isolated native builds and binary backups, without
   rerunning the installer or replacing personal configuration. Copied Hyprland,
   foot and SDDM files still require manual review/deployment; automated config
   migration and on-device validation remain open.
3. **Responsiveness — pending:** adapt the Island, panels and lock screen to
   smaller displays and different scales.
4. **Backup and restore — pending:** make it easier to recover an earlier setup
   with clear previews and safe handling of existing files.
5. **Visual polish — pending:** review transitions, spacing, typography and
   light/dark consistency across the desktop.
6. **Accessibility — pending:** improve keyboard navigation, focus indicators,
   contrast and reduced-motion behavior. Some individual controls already have
   keyboard support, but a complete review has not been performed.

Each completed step should update this file with what was implemented, how it
was checked and what still needs physical testing. No live result should be
claimed without actually performing it.
