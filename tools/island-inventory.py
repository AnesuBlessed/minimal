#!/usr/bin/env python3
"""Island cost inventory: timers, processes and loaders per QML file.

Developer-only (tools/, like the other test harnesses); nothing here runs
on the installed desktop. The hardware numbers in
docs/island-handoff/OPTIMIZATION.md still need the owner's laptop, but the
*shape* of the cost -- which pages keep a timer or a subprocess alive, and
what gates it -- is visible from the source and tends to regress silently.

Usage:
    python3 tools/island-inventory.py              # markdown report
    python3 tools/island-inventory.py --json       # machine-readable
    python3 tools/island-inventory.py --check      # fail on ungated timers

A timer is "ungated" when it repeats forever from `running: true` with no
visibility/service gate and never stops itself. Such timers wake even while
their page is hidden; the check lists them so a new one is a deliberate
choice, not an accident. One-shot startup timers and self-stopping
reconnect loops (PolkitService) are legitimate and pass.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
AREAS = ("island", "panels", "services", "core", "components")

TIMER_RE = re.compile(r"\bTimer\s*\{")
PROCESS_RE = re.compile(r"\bProcess\s*\{")
LOADER_RE = re.compile(r"\bLoader\s*\{")
INTERVAL_RE = re.compile(r"interval\s*:\s*([^\n}]+)")


def block_lines(lines, start):
    """Yield the lines of the brace block that opens at `start` (0-based)."""
    depth = 0
    for i in range(start, len(lines)):
        depth += lines[i].count("{") - lines[i].count("}")
        yield lines[i]
        if depth <= 0 and i > start:
            break


def scan_file(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    timers, processes, loaders = [], [], []
    for idx, line in enumerate(lines):
        for kind, pattern, store in (
            ("timer", TIMER_RE, timers),
            ("process", PROCESS_RE, processes),
            ("loader", LOADER_RE, loaders),
        ):
            if not pattern.search(line):
                continue
            block = "\n".join(block_lines(lines, idx))
            entry = {"line": idx + 1}
            m = INTERVAL_RE.search(block)
            if m:
                entry["interval"] = m.group(1).strip()
            run = re.search(r"running\s*:\s*([^\n]+)", block)
            if run:
                entry["running"] = run.group(1).strip()
            rep = re.search(r"repeat\s*:\s*([^\n]+)", block)
            if rep:
                entry["repeat"] = rep.group(1).strip()
            # A timer that stops itself (a reconnect loop that backs off and
            # stops on success, say) is not a permanent wakeup.
            entry["self_stopping"] = "stop()" in block
            store.append(entry)
    return {
        "file": str(path.relative_to(ROOT)),
        "lines": len(lines),
        "timers": timers,
        "processes": len(processes),
        "loaders": len(loaders),
        # Images decoded without a sourceSize bound keep their full pixels.
        "unbounded_images": len(re.findall(r"\bImage\s*\{", text))
        - len(re.findall(r"sourceSize", text)),
    }


def inventory():
    rows = []
    for area in AREAS:
        for path in sorted((ROOT / area).glob("*.qml")):
            row = scan_file(path)
            if row["timers"] or row["processes"] or row["loaders"]:
                rows.append(row)
    shell = scan_file(ROOT / "shell.qml")
    if shell["timers"] or shell["processes"] or shell["loaders"]:
        rows.append(shell)
    return rows


def ungated_timers(rows):
    # One-shot timers (the default) fire once and stop; a repeating timer
    # that stops itself is a bounded retry. What must not slip in is a
    # repeating timer that runs forever with no visibility/service gate.
    bad = []
    for row in rows:
        for timer in row["timers"]:
            if (timer.get("running") == "true"
                    and timer.get("repeat") == "true"
                    and not timer.get("self_stopping")):
                bad.append(f"{row['file']}:{timer['line']} timer runs unconditionally")
    return bad


def main():
    rows = inventory()
    if "--json" in sys.argv:
        print(json.dumps(rows, indent=2))
    else:
        print("# Island cost inventory (static, from source)\n")
        print("| File | Lines | Timers | Processes | Loaders |")
        print("| --- | ---: | ---: | ---: | ---: |")
        for row in rows:
            print(f"| `{row['file']}` | {row['lines']} | {len(row['timers'])} "
                  f"| {row['processes']} | {row['loaders']} |")
        print("\nTimers and their gates:\n")
        for row in rows:
            for timer in row["timers"]:
                gate = timer.get("running", "(no running binding)")
                interval = timer.get("interval", "?")
                print(f"- `{row['file']}:{timer['line']}` interval `{interval}` "
                      f"running: `{gate}`")
        bad = ungated_timers(rows)
        print(f"\nUngated timers: {len(bad)}")
        for item in bad:
            print(f"- {item}")
    if "--check" in sys.argv:
        bad = ungated_timers(rows)
        if bad:
            print("FAIL: ungated timers found", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
