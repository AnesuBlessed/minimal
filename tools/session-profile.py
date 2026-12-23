#!/usr/bin/env python3
"""One-shot Linux desktop audit. No daemon, privileges or clipboard access.

Reports stable processes only. PSS apportions shared pages between processes.
Switches are voluntary context switches across surviving threads, a proxy for
wakeups. Child CPU includes children reaped during the interval. QML services
share the Quickshell process. Run outside a build for a useful baseline.
"""

import argparse
import os
import time
from pathlib import Path

NAMES = {"quickshell", "Hyprland", "minimal-native", "awww-daemon", "hypridle",
         "wl-paste", "foot", "fish", "wireplumber", "pipewire", "pipewire-pulse"}


def snapshot(all_user):
    result = {}
    for directory in Path("/proc").glob("[0-9]*"):
        try:
            if directory.stat().st_uid != os.getuid():
                continue
            name = directory.joinpath("comm").read_text().strip()
            if not all_user and name not in NAMES:
                continue
            if name == "minimal-native":
                with (directory / "cmdline").open("rb") as stream:
                    args = stream.read(1024).split(b"\0")
                if len(args) > 1 and args[1] in {
                    b"notify", b"notifyctl", b"wallpaper", b"rofi", b"polkit", b"usbd"
                }:
                    name += " " + args[1].decode()
            stat = (directory / "stat").read_text().rsplit(")", 1)[1].split()
            switches = {}
            for thread in directory.glob("task/*/status"):
                try:
                    line = next(s for s in thread.read_text().splitlines()
                                if s.startswith("voluntary_ctxt_switches:"))
                    switches[thread.parent.name] = int(line.split()[1])
                except (OSError, StopIteration):
                    continue
            rollup = (directory / "smaps_rollup").read_text().splitlines()
            pss = int(next(s for s in rollup if s.startswith("Pss:")).split()[1])
            label = "".join(c if c.isprintable() else "?" for c in name)
            result[int(directory.name), stat[19]] = (
                label, pss, int(stat[11])+int(stat[12]), int(stat[13])+int(stat[14]), switches
            )
        except (OSError, UnicodeError, StopIteration, IndexError, ValueError):
            continue  # A process exited or is not readable.
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=65)
    parser.add_argument("--all-user", action="store_true", help="include unrelated user processes")
    args = parser.parse_args()
    if args.seconds < 1:
        parser.error("--seconds must be positive")
    start = time.monotonic()
    before = snapshot(args.all_user)
    time.sleep(args.seconds)
    after = snapshot(args.all_user)
    scale = 1000 / os.sysconf("SC_CLK_TCK")
    print(f"Sample {time.monotonic()-start:.1f}s. CPU and child time in milliseconds.")
    print("   PID  Process                    PSS MiB     CPU   Child   Switches")
    for key, (name, pss, cpu, child, switches) in sorted(after.items()):
        if key not in before:
            continue
        _, _, old_cpu, old_child, old_switches = before[key]
        delta = sum(max(0, value-old_switches.get(tid, value)) for tid, value in switches.items())
        print(f"{key[0]:6}  {name:25.25} {pss/1024:7.1f} {(cpu-old_cpu)*scale:7.0f}"
              f" {(child-old_child)*scale:7.0f} {delta:10}")


if __name__ == "__main__":
    main()
