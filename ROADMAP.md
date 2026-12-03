# Zenith work roadmap

Work is being delivered one feature at a time. Automated or simulated checks do
not replace testing on the user's Hyprland desktop. The user plans to test the
changes together later; live checks are intentionally deferred until then.

## Zenith display manager

Zenith implements its own display controls without an Omarchy plugin. Active
output overview, scale/mode/orientation and relative or exact-coordinate
placement use timed previews. Mirror and disable controls support multiple
outputs and can restore externally disabled or mirrored outputs using a guarded
fallback. Opt-in saved layouts support extended, mirrored and disabled outputs,
identity-checked startup and hotplug restore, and confirmed-change updates.
Recovery is best effort: unsafe, stale or individually unreachable layouts are
not forced, and a multi-step restore can stop partway. Output identity fields
must be present; resolution changes require an 8-bit format. Personal monitor
configuration is not rewritten.

Automated mocked display transactions and QML syntax checks cover these paths,
including token-bound confirmation and interrupted-commit recovery.
Live Hyprland/QML testing, hardware behavior and workspace movement remain for
the user's desktop.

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
