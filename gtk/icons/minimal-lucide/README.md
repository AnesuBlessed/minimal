# minimal-lucide

A deliberately small icon theme: Lucide line icons for the places,
file types and actions Thunar shows, inheriting Tela-circle-dracula /
Papirus-Dark for everything else. Installed by `scripts/app-theme.sh`
as a symlink in `~/.local/share/icons`.

Icons are from [Lucide](https://lucide.dev) (ISC License), taken from
the `lucide-static` 1.98.0 package and renamed to freedesktop icon
names. Stroke icons ship in a neutral light tone; `scripts/app-theme.sh`
generates a copy tinted from the wallpaper palette (neutral lines for
places/devices, the wallpaper accent for file types, with a small
uniform pad in the viewBox so glyphs scale evenly) and links that copy,
so the icons follow the wallpaper like the rest of the desktop. Drive
and archive aliases cover the icon names Thunar/GVfs request for
mounts and specific archive formats.
