#!/usr/bin/env python3
"""Render the Bash prompt in a pty and ensure path text is not executed."""
import os
import pty
import select
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory() as directory:
    home = Path(directory)
    work = home / '$(touch injected)'
    work.mkdir()
    rc = home / 'testrc'
    rc.write_text('source "$MINIMAL_TEST_ROOT/scripts/prompt.sh"\n')
    master, slave = pty.openpty()
    env = dict(os.environ, HOME=str(home), MINIMAL_TEST_ROOT=str(root),
               TERM='xterm-256color', NO_COLOR='1')
    process = subprocess.Popen(['bash', '--noprofile', '--rcfile', str(rc), '-i'],
                               cwd=work, env=env, stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    output = b''
    try:
        while b'\xe2\x9e\x9c' not in output:
            ready, _, _ = select.select([master], [], [], 5)
            if not ready:
                raise AssertionError(f'prompt did not render: {output!r}')
            output += os.read(master, 4096)
        os.write(master, b'exit\n')
        assert process.wait(timeout=5) == 0
        assert not (work / 'injected').exists(), 'prompt executed a directory name'
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
print('Interactive prompt safety test passed.')
