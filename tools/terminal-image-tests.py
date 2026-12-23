#!/usr/bin/env python3
"""Exercise the image renderer on a PTY without needing a graphical desktop."""
import fcntl
import json
import os
import pty
import select
import struct
import subprocess
import sys
import termios

root, tmp = sys.argv[1:]
script = os.path.join(root, "scripts/minimal-fastfetch.sh")


def run(extra=None, width=100, height=50, redirected=False, args=(), keys=None):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, width * 8, height * 14))
    env = os.environ.copy()
    env.update(TERM="foot", TERM_NAME="foot", COLUMNS=str(width),
               TERM_SIZE_JSON=json.dumps([{"type": "TerminalSize", "result": {"columns": width, "rows": height,
                                                     "width": width * 8, "height": height * 14}}]))
    env["XDG_CACHE_HOME"] = os.path.join(tmp, "cache")
    env.pop("NO_COLOR", None)
    env.pop("TMUX", None)
    env.pop("STY", None)
    env.pop("SSH_CONNECTION", None)
    env.pop("SSH_TTY", None)
    if extra:
        env.update(extra)

    def setup():
        os.setsid()
        fcntl.ioctl(0, termios.TIOCSCTTY, 0)

    output_file = open(os.path.join(tmp, "pty-redirect"), "wb") if redirected else None
    proc = subprocess.Popen(["bash", script, *args], stdin=slave, stdout=output_file or slave,
                            stderr=slave, env=env, preexec_fn=setup)
    os.close(slave)
    chunks = []
    while True:
        readable, _, _ = select.select([master], [], [], 20)
        if not readable:
            proc.kill()
            raise AssertionError("terminal renderer timed out")
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        chunks.append(chunk)
        # Live mode: once two refreshes were drawn, any key ends it.
        if keys and b"".join(chunks).count(b"SYSTEM") >= 3:
            os.write(master, keys)
            keys = None
    os.close(master)
    assert proc.wait() == 0
    if output_file:
        output_file.close()
        return open(os.path.join(tmp, "pty-redirect"), "rb").read()
    return b"".join(chunks)


sixel = b"\x1bP0;1;0q"
wide = run()
assert sixel in wide and b"SYSTEM" in wide and b"Arch Linux" in wide
assert b"\x1b[35C" in wide  # do not overwrite image cells with spaces
assert b"\x1b[19A" in wide  # reserved rows, then returned to the image top
# The portrait is as tall as the 18 information rows: 18 x 14 px.
assert b"252x252!" in open(os.path.join(tmp, "magick-args"), "rb").read()
assert "▀".encode() not in wide
assert sixel in run({"FAIL_MAGICK": "1"}), "warm portrait must skip encoding"
assert sixel in run(width=60, height=16), "short tiles must keep the picture"
narrow = run(width=45)
assert sixel in narrow and narrow.index(sixel) < narrow.index(b"SYSTEM")
# Older installed Foot configs use xterm-256color; Fastfetch identifies Foot.
assert sixel in run({"TERM": "xterm-256color"})
for args in (
    {"TERM": "xterm-256color", "TERM_NAME": "xterm"},
    {"NO_COLOR": "1"}, {"TMUX": "session"}, {"STY": "session"},
    {"SSH_CONNECTION": "remote"}, {"TERM": "dumb"},
    {"FAIL_MAGICK": "1", "XDG_CACHE_HOME": os.path.join(tmp,"uncached")},
    {"TERM_SIZE_JSON": '[{"result":{"rows":50,"columns":100,"width":0,"height":0}}]'},
):
    out = run(args)
    assert sixel not in out and b"Arch Linux" in out, args
short = run(height=20)
assert sixel in short and b"SYSTEM" in short and b"Disk" in short
assert b"\x1b[18A" in short  # reserve only the available viewport
assert sixel not in run(height=4)
assert sixel not in run(redirected=True)
# --live redraws the details in place (cursor up, erase to line end) until a
# key is pressed, then restores the cursor.
counter = os.path.join(tmp, "live-counter")
live = run({"TERM": "xterm-256color", "TERM_NAME": "xterm", "LIVE_COUNTER": counter},
           args=("--live",), keys=b"q")
assert live.count(b"SYSTEM") >= 3 and b"\x1b[K" in live and live.endswith(b"\x1b[?25h")
# Each refresh collects fresh readings: the first draw shows 2h 1m, a
# refresh a later uptime.
assert b"2h 1m" in live and (b"2h 2m" in live or b"2h 3m" in live), live[-600:]
print("Terminal image PTY tests passed.")
