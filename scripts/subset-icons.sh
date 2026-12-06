#!/usr/bin/env bash
# Rebuild assets/fonts/lucide-shell.ttf, the icon font the shell loads.
#
# Quickshell keeps every font it loads in memory for its whole lifetime. The
# full Lucide font is about 1 MB and ~1,600 glyphs; the shell uses about a
# hundred. This script cuts the font down to exactly the codepoints named in
# core/Icons.qml.
#
# The full assets/fonts/lucide.ttf stays the source and is still the copy
# install.sh installs system-wide (hyprlock, lock-status.sh and the SDDM
# greeter use it), so only the shell's own copy is trimmed.
#
# Run it after adding an entry to core/Icons.qml. It needs fontTools
# (`pip install fonttools`, or the python-fonttools package).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT_DIR/assets/fonts/lucide.ttf"
TARGET="$ROOT_DIR/assets/fonts/lucide-shell.ttf"
ICONS="$ROOT_DIR/core/Icons.qml"
PYTHON="${PYTHON:-python3}"

if ! "$PYTHON" -c 'import fontTools' >/dev/null 2>&1; then
    echo "subset-icons: fontTools is required (pip install fonttools)" >&2
    exit 1
fi

# Every "\uXXXX" escape in Icons.qml, as a hex codepoint, one per line.
mapfile -t codepoints < <(grep -oE '\\u[0-9a-fA-F]{4}' "$ICONS" \
    | cut -c3- | tr '[:upper:]' '[:lower:]' | sort -u)
if [[ ${#codepoints[@]} -eq 0 ]]; then
    echo "subset-icons: no codepoints found in $ICONS" >&2
    exit 1
fi

# The shell selects icons by codepoint, never by ligature name, so the
# layout tables are dropped before subsetting (Lucide's ligature table also
# fails to parse in fontTools).
"$PYTHON" - "$SOURCE" "$TARGET" "${codepoints[@]}" <<'SUBSET'
import sys
from fontTools import subset
from fontTools.ttLib import TTFont

source, target, *codepoints = sys.argv[1:]
wanted = [int(cp, 16) for cp in codepoints]
font = TTFont(source)
missing = [f"U+{cp:04X}" for cp in wanted if cp not in font.getBestCmap()]
if missing:
    sys.exit("subset-icons: not in the Lucide font: " + " ".join(missing))
for table in ("GSUB", "GPOS", "GDEF"):
    if table in font:
        del font[table]
options = subset.Options()
options.layout_features = []
options.name_IDs = ["*"]
options.notdef_outline = True
options.hinting = False
subsetter = subset.Subsetter(options)
subsetter.populate(unicodes=wanted)
subsetter.subset(font)
font.save(target)
SUBSET

printf 'subset-icons: %d glyphs, %s -> %s bytes\n' "${#codepoints[@]}" \
    "$(wc -c < "$SOURCE" | tr -d ' ')" "$(wc -c < "$TARGET" | tr -d ' ')"
