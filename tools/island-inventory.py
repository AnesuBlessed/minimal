#!/usr/bin/env python3
"""Island cost inventory: timers, processes and loaders per QML file.

Developer-only. See OPTIMIZATION.md for runtime measurements.
Inspect literal, repeating timers and explicit image size bindings.
The inventory cannot prove whether a conditional expression, dynamic
start or stop path actually runs. Verify those in the QML engine.

Usage:
    python3 tools/island-inventory.py              # markdown report
    python3 tools/island-inventory.py --json       # machine-readable
    python3 tools/island-inventory.py --check      # fail on ungated timers

One-shots and timers which call their own stop() in onTriggered pass.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
AREAS = ("island", "panels", "services", "core", "components")

# This is a source inventory, not an evaluator. Keep line breaks and offsets
# while excluding quoted data, comments and nested component bodies.
NON_CODE = re.compile(
    r"""//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\x60(?:\\.|[^\x60\\])*\x60""",
    re.DOTALL,
)
WIDGET = re.compile(r"\b(Timer|Process|Loader|Image)\s*\{")
FIELD = re.compile(
    r"\b(id|interval|running|repeat)\s*:\s*(.*?)"
    r"(?=;|\n\s*(?:\w+\s*:|(?:readonly\s+)?property\b|function\b)|\Z)",
    re.DOTALL,
)


def direct_body(code, start):
    """Return direct bindings and the trigger handler of a single object."""
    chunks = []
    trigger = ""
    depth = 0
    for brace in re.compile(r"[{}]").finditer(code, start):
        pos = brace.start()
        if brace[0] == "{":
            if depth == 0:
                chunks.append(code[start:pos])
                inner = pos + 1
            depth += 1
        elif depth == 0:
            chunks.append(code[start:pos])
            break
        else:
            depth -= 1
            if depth == 0:
                if re.search(r"\bonTriggered\s*:\s*$", chunks[-1]):
                    trigger = code[inner:pos]
                chunks.append("{};")
                start = pos + 1
    return "".join(chunks), trigger


def scan(text, filename):
    literals = {}

    def mask(match):
        part = match[0]
        if part.startswith("/"):
            return " " + "\n" * part.count("\n")
        token = f"@{len(literals)}@"
        literals[token] = part
        return token + "\n" * part.count("\n")

    code = NON_CODE.sub(mask, text)
    row = {"file": filename, "lines": len(text.splitlines()), "timers": [],
           "processes": 0, "loaders": 0, "unbounded_images": 0}
    for match in WIDGET.finditer(code):
        kind = match[1]
        if kind in ("Process", "Loader"):
            row["processes" if kind == "Process" else "loaders"] += 1
            continue
        body, trigger = direct_body(code, match.end())
        if kind == "Image":
            if not re.search(r"\bsourceSize(?:\.(?:width|height))?\s*[:{]", body):
                row["unbounded_images"] += 1
            continue

        timer = {"line": code.count("\n", 0, match.start()) + 1}
        for key, value in FIELD.findall(body):
            value = re.sub(r"@\d+@", lambda m: literals.get(m[0], m[0]), value)
            timer[key] = " ".join(value.split())
        # A stop call on a different timer does not stop this one.
        if handler := re.search(r"\bonTriggered\s*:\s*([^;\n]+)", body):
            trigger = trigger or handler[1]
        trigger = re.sub(r"\s*\.\s*", ".", trigger)
        own_id = timer.pop("id", "")
        owner = rf"(?:{re.escape(own_id)}\s*\.\s*)?" if own_id else ""
        timer["self_stopping"] = bool(re.search(rf"(?<![\w.]){owner}stop\s*\(\s*\)", trigger))
        row["timers"].append(timer)
    return row


def scan_file(path):
    return scan(path.read_text(encoding="utf-8", errors="replace"), str(path.relative_to(ROOT)))


def inventory():
    paths = [p for area in AREAS for p in sorted((ROOT / area).rglob("*.qml"))]
    rows = [scan_file(path) for path in [*paths, ROOT / "shell.qml"]]
    return [row for row in rows if any(row[k] for k in ("timers", "processes", "loaders", "unbounded_images"))]


def unbounded_images(rows):
    return [f"{row['file']} has {row['unbounded_images']} unbounded image "
            f"declaration(s) (no sourceSize)"
            for row in rows if row["unbounded_images"]]


def ungated_timers(rows):
    # Match the literal case only, including parenthesized true.
    bad = []
    for row in rows:
        for timer in row["timers"]:
            if (timer.get("running", "").strip(" ()") == "true"
                    and timer.get("repeat", "").strip(" ()") == "true"
                    and not timer.get("self_stopping")):
                bad.append(f"{row['file']}:{timer['line']} timer runs unconditionally")
    return bad


def main():
    rows = inventory()
    if "--json" in sys.argv:
        print(json.dumps(rows, indent=2))
    else:
        print("# Island cost inventory (static, from source)\n")
        print("Images count direct Image declarations without an explicit sourceSize binding.")
        print("Dynamic starts, stop paths and actual decoded sizes need runtime checks.\n")
        print("| File | Lines | Timers | Processes | Loaders | Images |")
        print("| --- | ---: | ---: | ---: | ---: | ---: |")
        for row in rows:
            print(f"| `{row['file']}` | {row['lines']} | {len(row['timers'])} "
                  f"| {row['processes']} | {row['loaders']} | {row['unbounded_images']} |")
        print("\n## Timer bindings\n")
        for row in rows:
            for timer in row["timers"]:
                gate = timer.get("running", "(no running binding)")
                interval = timer.get("interval", "?")
                stop = " with a stop call" if timer["self_stopping"] else ""
                print(f"- `{row['file']}:{timer['line']}` interval `{interval}` "
                      f"running `{gate}`{stop}")
        bad = ungated_timers(rows)
        print(f"\nFound {len(bad)} unconditional repeating timers without a stop call.")
        for item in bad:
            print(f"- {item}")
        loose = unbounded_images(rows)
        print(f"Found {len(loose)} file(s) with unbounded image declarations.")
        for item in loose:
            print(f"- {item}")
    if "--check" in sys.argv:
        bad = ungated_timers(rows) + unbounded_images(rows)
        if bad:
            print("\n".join(bad), file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
