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
script = os.path.join(root, "scripts/zenith-fastfetch.sh")


def run(extra=None, width=100, height=50, redirected=False):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, width * 8, height * 14))
    env = os.environ.copy()
    env.update(TERM="foot", TERM_NAME="foot", COLUMNS=str(width),
               TERM_SIZE_JSON=json.dumps([{"result": {"columns": width, "rows": height,
                                                     "width": width * 8, "height": height * 14}}]))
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
    proc = subprocess.Popen(["bash", script], stdin=slave, stdout=output_file or slave,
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
    os.close(master)
    assert proc.wait() == 0
    if output_file:
        output_file.close()
        return open(os.path.join(tmp, "pty-redirect"), "rb").read()
    return b"".join(chunks)


sixel = b"\x1bP0;1;0q"
wide = run()
assert sixel in wide and b"System" in wide and b"Arch Linux" in wide
assert b"\x1b[32C" in wide  # do not overwrite image cells with spaces
assert b"\x1b[26A" in wide  # reserved info rows, then returned to the image top
assert "▀".encode() not in wide
narrow = run(width=45)
assert sixel in narrow and narrow.index(sixel) < narrow.index(b"System")
# Older installed Foot configs use xterm-256color; Fastfetch identifies Foot.
assert sixel in run({"TERM": "xterm-256color"})
for args in (
    {"TERM": "xterm-256color", "TERM_NAME": "xterm"},
    {"NO_COLOR": "1"}, {"TMUX": "session"}, {"STY": "session"},
    {"SSH_CONNECTION": "remote"}, {"TERM": "dumb"},
    {"FAIL_MAGICK": "1"}, {"FAIL_SIXEL": "1"},
    {"TERM_SIZE_JSON": '[{"result":{"rows":50,"columns":100,"width":0,"height":0}}]'},
):
    out = run(args)
    assert sixel not in out and b"Arch Linux" in out, args
short = run(height=20)
assert sixel in short and b"System" in short and b"Disk" in short
assert b"\x1b[19A" in short  # reserve only the available viewport
assert sixel not in run(height=4)
assert sixel not in run(redirected=True)
print("Terminal image PTY tests passed.")
