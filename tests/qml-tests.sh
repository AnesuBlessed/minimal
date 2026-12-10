#!/usr/bin/env bash
# Static QML checks plus the PySide6 behavioral tests when available.
#
# A QML file missing from its directory's qmldir is "not a type" and stops the
# whole shell from loading, as does a syntax error. These checks need no
# compositor.
#
# A missing qmlformat or PySide6 is a loud skip locally and a failure under
# MINIMAL_TEST_STRICT=1 (CI).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"

section "qmldir registration"
python3 - "$ROOT" <<'PY'
import re, sys
from pathlib import Path

root = Path(sys.argv[1])
# Directories imported as modules: only types listed in qmldir exist. Derive
# them from the qmldir files so a new module cannot hide from this check; the
# vendored SDDM greeter in sddm/ and the repository root are not Minimal
# modules the shell imports.
modules = sorted(
    str(path.parent.relative_to(root))
    for path in root.rglob("qmldir")
    if path.parent != root and "sddm" not in path.parts
)
problems = []
for module in modules:
    directory = root / module
    entries = {}
    for line in (directory / "qmldir").read_text().splitlines():
        parts = line.split()
        if not parts or parts[0] in ("module", "#", "import", "depends", "plugin"):
            continue
        singleton = parts[0] == "singleton"
        if singleton:
            parts = parts[1:]
        name, file = parts[0], parts[-1]
        entries[file] = (name, singleton)
        if not (directory / file).is_file():
            problems.append(f"{module}/qmldir lists missing file {file}")
        if Path(file).stem != name:
            problems.append(f"{module}/qmldir: type {name} does not match {file}")
    for qml in sorted(directory.glob("*.qml")):
        is_singleton = re.search(r"^\s*pragma\s+Singleton\b", qml.read_text(), re.M) is not None
        if qml.name not in entries:
            problems.append(f"{module}/{qml.name} is not registered in {module}/qmldir")
            continue
        if entries[qml.name][1] != is_singleton:
            want = "singleton" if is_singleton else "non-singleton"
            problems.append(f"{module}/{qml.name}: qmldir entry must be {want}")
if problems:
    print("\n".join(problems), file=sys.stderr)
    sys.exit(1)
PY

section "grid picker decodes previews at panel size"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
# Compare on squashed whitespace: these are source-level invariants, and a run
# of `qmlformat` (which the suite also requires) must not turn them red.
text = re.sub(r"\s+", " ", (Path(sys.argv[1]) / "picker" / "layouts" / "shell-grid-view.qml").read_text())
assert "const previewPath = isVideoFile(fileName)" in text, "preview source not chosen"
assert "? getVideoPreviewSource(fileName) : getThumbnailSource(fileName)" in text, (
    "previews still use the full-resolution wallpaper"
)
assert text.count("sourceSize.width: Math.max(1, Math.round(width))") >= 3, (
    "panel-sized Images need sourceSize"
)
assert "currentImagePath = fullPath" in text, "apply path lost its full-quality source"
print("grid previews decode thumbnails, not 4K originals")
PY

section "pickers keep pictures and videos apart"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
root = Path(sys.argv[1])


def squash(path):
    return re.sub(r"\s+", " ", (root / path).read_text())


for layout in ("shell-floating", "shell-grid-view", "shell-coverflow"):
    text = squash(f"picker/layouts/{layout}.qml")
    # One kind at a time: the folder model lists only the shown kind.
    assert text.count("nameFilters:") == 1 and "nameFilters: Zn.shownFilters" in text, layout
    assert "KindSwitch {" in text, f"{layout}: no Pictures | Videos switch"
    assert "Zn.toggleKind()" in text and "Qt.Key_Backtab" in text, (
        f"{layout}: Tab must switch pictures and videos"
    )
    assert "function onShownKindChanged()" in text, f"{layout}: switching must reset the selection"
# The Tab shortcut explains itself: a keycap on the switch (every layout) and
# the key hints of the layouts that print them.
kind_switch = squash("picker/theme/KindSwitch.qml")
assert 'objectName: "picker-kind-tab"' in kind_switch and "Zn.toggleKind()" in kind_switch, "KindSwitch: Tab keycap"
for layout in ("shell-grid-view", "shell-coverflow"):
    assert "Tab for pictures / videos" in squash(f"picker/layouts/{layout}.qml"), f"{layout}: Tab hint"
zn = squash("picker/theme/Zn.qml")
assert 'shownFilters: globs(shownKind === "videos" ? videoExtensions : imageExtensions)' in zn


def extensions(name):
    found = re.search(name + r": \[([^]]*)\]", zn).group(1)
    return {part.strip().strip('"') for part in found.split(",") if part.strip()}


images, videos = extensions("imageExtensions"), extensions("videoExtensions")
assert images and videos and not images & videos, (images, videos)
print("each picker shows pictures or videos, never both")
PY

section "capture service"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
text = re.sub(r"\s+", " ", (Path(sys.argv[1]) / "services" / "CaptureService.qml").read_text())
# "default" is not an audio source name; system audio is the sink monitor.
assert '"--audio=default"' not in text
assert 'command.push(audioSource ? "--audio=" + audioSource : "--audio")' in text
# Controls never wait for the tool probe.
for tool in ("screenshot", "clipboard", "recording", "region"):
    assert f"property bool {tool}Available: true" in text, tool
assert "queuedRequests" not in text
# A saved recording is checked before it is called saved.
assert '"check-recording"' in text and "function finishRecording(" in text
print("capture: real audio source, no probe wait, recordings verified")
PY

section "notification countdown accessibility cadence"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
text = re.sub(r"\s+", " ", (Path(sys.argv[1]) / "island" / "NotifyCard.qml").read_text())
assert "readonly property int announcedSeconds" in text, "no quantized a11y seconds"
assert "Accessible.name: announcedSeconds" in text, "a11y name still uses raw fraction"
assert "Math.ceil(fraction * root.timeoutMs / 1000)" in text, (
    "a11y seconds are not derived from the ring fraction"
)
print("notification a11y name updates once per second, not per ring tick")
PY

section "no QML declaration named after a JavaScript global"
# Quickshell refuses to compile a function, signal or property named after a
# JavaScript global ("Illegal method name") and then loads no shell at all.
# qmllint and qmlformat accept it: #111 shipped `function escape()` in
# PolkitService.qml and the Island did not load after the update. The list is
# every global of the Qt 6 QML engine (Object.getOwnPropertyNames(this)).
python3 - "$ROOT" <<'PY'
import re
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
illegal = set("""
Array ArrayBuffer Atomics Boolean DOMException DataView Date Error EvalError
Float32Array Float64Array Function Infinity Int16Array Int32Array Int8Array
JSON Map Math NaN Number Object Promise Proxy QT_TRANSLATE_NOOP QT_TRID_NOOP
QT_TR_NOOP Qt RangeError ReferenceError Reflect RegExp SQLException Set
SharedArrayBuffer String Symbol SyntaxError TypeError URIError URL
URLSearchParams Uint16Array Uint32Array Uint8Array Uint8ClampedArray WeakMap
WeakSet XMLHttpRequest console decodeURI decodeURIComponent encodeURI
encodeURIComponent escape eval gc isFinite isNaN parseFloat parseInt print
qsTr qsTrId qsTranslate undefined unescape
""".split())
declaration = re.compile(
    r"^\s*(?:function\s+(\w+)\s*\(|signal\s+(\w+)\b"
    r"|(?:(?:readonly|required|default)\s+)*property\s+[\w<>.]+\s+(\w+)\b)", re.M)
files = subprocess.run(["git", "-C", str(root), "ls-files", "*.qml"],
                       capture_output=True, text=True, check=True).stdout.split()
assert len(files) > 50, files
problems = []
for name in files:
    text = (root / name).read_text()
    for match in declaration.finditer(text):
        word = next(group for group in match.groups() if group)
        if word in illegal:
            line = text.count("\n", 0, match.start()) + 1
            problems.append(f"{name}:{line}: '{word}' is a JavaScript global; Quickshell will not load")
if problems:
    print("\n".join(problems), file=sys.stderr)
    sys.exit(1)
print(f"{len(files)} QML files: no declaration shadows a JavaScript global")
PY

section "QML syntax"
qmlformat=""
for candidate in qmlformat /usr/lib/qt6/bin/qmlformat pyside6-qmlformat; do
    if command -v "$candidate" >/dev/null 2>&1; then qmlformat=$(command -v "$candidate"); break; fi
done
if [[ -n $qmlformat ]]; then
    failures=0
    while IFS= read -r -d '' file; do
        if ! LC_ALL=C.UTF-8 "$qmlformat" "$file" >/dev/null 2>"${TMPDIR:-/tmp}/minimal-qmlformat.err"; then
            printf 'QML syntax error: %s\n' "${file#"$ROOT"/}" >&2
            grep -v 'locale' "${TMPDIR:-/tmp}/minimal-qmlformat.err" | head -n 5 >&2 || true
            failures=$((failures + 1))
        fi
    done < <(git -C "$ROOT" ls-files -z -- '*.qml' | sed -z "s|^|$ROOT/|")
    (( failures == 0 )) || fail "$failures QML file(s) failed to parse"
else
    skip "qmlformat not found: QML syntax check (pip install PySide6-Essentials)"
fi

section "PySide6 behavioral tests"
if python3 -c 'import PySide6.QtQml' >/dev/null 2>&1; then
    LC_ALL=C.UTF-8 python3 "$ROOT/tools/qml-settings-tests.py"
    if python3 -c 'import PySide6.QtGui' >/dev/null 2>&1; then
        LC_ALL=C.UTF-8 python3 "$ROOT/tools/qml-island-tests.py"
        LC_ALL=C.UTF-8 python3 "$ROOT/tools/qml-load-tests.py"
    else
        skip "PySide6.QtGui unavailable (libGL/libEGL missing): tools/qml-island-tests.py, tools/qml-load-tests.py"
    fi
else
    skip "PySide6 not installed: tools/qml-settings-tests.py, tools/qml-island-tests.py, tools/qml-load-tests.py"
fi

echo "QML tests passed."
