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

section "pickers keep pictures and videos apart"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
root = Path(sys.argv[1])


def squash(path):
    return re.sub(r"\s+", " ", (root / path).read_text())


for layout in ("shell-floating",):
    text = squash(f"picker/layouts/{layout}.qml")
    assert "folderModel: Zn.shownModel" in text and "model: main.cards.length" in text, layout
    assert "KindSwitch {" in text, f"{layout}: no Pictures | Videos switch"
    assert "Zn.toggleKind()" in text and "Qt.Key_Backtab" in text, (
        f"{layout}: Tab must switch pictures and videos"
    )
    assert "function onShownKindChanged()" in text, f"{layout}: switching must reset the selection"
# The Tab shortcut explains itself: a keycap on the switch (every layout) and
# the key hints of the layouts that print them.
kind_switch = squash("picker/theme/KindSwitch.qml")
assert 'objectName: "picker-kind-tab"' in kind_switch and "Zn.toggleKind()" in kind_switch, "KindSwitch: Tab keycap"

zn = squash("picker/theme/Zn.qml")
assert 'shownModel: shownKind === "videos" ? videoCounter.item : pictureCounter.item' in zn
for kind in ("image", "video"):
    assert f"nameFilters: root.globs(root.{kind}Extensions)" in zn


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

section "notification inline reply and image preview"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path
root = Path(sys.argv[1])


def squash(path):
    return re.sub(r"\s+", " ", (root / path).read_text())


service = squash("services/NotificationService.qml")
card = squash("panels/NotificationCard.qml")
for token in ("hasInlineReply", "inlineReplyPlaceholder", "sendInlineReply",
              "function canReply", "function sendReply"):
    assert token in service, f"missing {token}"
# Signals and calls the current quickshell lacks must not break delivery.
assert "if (notification.hasInlineReplyChanged)" in service
assert "if (notification.inlineReplyPlaceholderChanged)" in service
# The server must advertise the capability or clients never offer the action.
assert "inlineReplySupported: true" in service
assert "imageSupported: true" in service
# A restored row has no live D-Bus object, so it must never offer a dead field.
assert "hasInlineReply: false" in service
assert "typeof entry.source.sendInlineReply === \"function\"" in service
assert "NotificationService.canReply(root.entry)" in card
assert "NotificationService.sendReply(root.entry" in card
# Content images get a preview; bare icon names stay in the small tile.
assert "readonly property string previewSource" in card
assert "Image.PreserveAspectCrop" in card
assert "root.previewSource !== \"\" ? \"\" : (entry?.image" in card
print("inline replies and content-image previews are wired")
PY

section "fallback palette contrast"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path

text = Path(sys.argv[1], "core", "Theme.qml").read_text()


def palette(name):
    match = re.search(
        r"readonly property var " + name + r": \(\{(.*?)\}\)", text, re.S)
    assert match, f"no {name} palette"
    return dict(re.findall(r'(\w+):\s*"(#[0-9a-fA-F]{6})"', match.group(1)))


def luminance(color):
    channels = [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
              for c in channels]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def ratio(a, b):
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


pairs = [
    ("onPrimary", "primary"), ("onPrimaryContainer", "primaryContainer"),
    ("onSurface", "surface"), ("onSurface", "surfaceContainer"),
    ("onSurfaceVariant", "surfaceContainerHigh"),
]
for name in ("fallbackDark", "fallbackLight"):
    colors = palette(name)
    for fg, bg in pairs:
        value = ratio(colors[fg], colors[bg])
        assert value >= 4.5, f"{name}: {fg} on {bg} is {value:.2f}:1"
print("fallback text meets WCAG AA on every shipped surface")
PY

section "reduced motion gates every looping animation"
python3 - "$ROOT" <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
problems = []
for path in root.rglob("*.qml"):
    relative = path.relative_to(root)
    if relative.parts[0] in ("tests", "sddm"):
        continue
    text = path.read_text()
    loops = text.count("Animation.Infinite")
    if loops == 0:
        continue
    gated = len(re.findall(r"reducedMotion", text))
    if gated < loops:
        problems.append(f"{relative}: {loops} infinite animation(s), {gated} gate(s)")
assert not problems, "; ".join(problems)
print("spinners and pulses stop when reduced motion is on")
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
files = subprocess.run(["git", "-C", str(root), "ls-files", "-co", "--exclude-standard", "--", "*.qml"],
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
    done < <(git -C "$ROOT" ls-files -co --exclude-standard -z -- '*.qml' | sed -z "s|^|$ROOT/|")
    (( failures == 0 )) || fail "$failures QML file(s) failed to parse"
else
    skip "qmlformat not found: QML syntax check (pip install PySide6-Essentials)"
fi

section "no ungated repeating timers or unbounded images"
# A repeating timer that runs from `running: true` with no gate wakes the
# shell forever, hidden page or not, and an Image without sourceSize keeps
# full-size pixels for a small frame. tools/island-inventory.py lists every
# timer, process, loader and image bound per file; --check fails on both.
python3 "$ROOT/tools/island-inventory-tests.py"
python3 "$ROOT/tools/island-inventory.py" --check >/dev/null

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
