#!/usr/bin/env python3
"""Exercise the Fish prompt in a real interactive shell, if Fish is installed."""
import fcntl
import os
import pty
import select
import shutil
import subprocess
import tempfile
import termios
from pathlib import Path

fish = shutil.which('fish')
if not fish:
    print('SKIP: fish not installed: Fish prompt tests')
    if os.environ.get('MINIMAL_TEST_STRICT') == '1':
        raise SystemExit(1)
    raise SystemExit(0)
root = Path(__file__).resolve().parent.parent
prompt = root / 'scripts/prompt.fish'
subprocess.run([fish, '-n', str(prompt)], check=True)
with tempfile.TemporaryDirectory() as directory:
    home = Path(directory)
    work = home / '$(touch injected)\x1b[31m'
    work.mkdir()
    config = home / 'config'
    functions = config / 'fish/functions'
    functions.mkdir(parents=True)
    (functions / 'fish_prompt.fish').symlink_to(prompt)
    state = home / 'state/minimal'
    state.mkdir(parents=True)
    (state / 'palette.json').write_text('{"mode":"light","dark":{"primary":"#123456"},"light":{"primary":"#abcdef"}}')
    env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(config),
               XDG_STATE_HOME=str(home / 'state'), XDG_DATA_HOME=str(home / 'data'),
               XDG_CACHE_HOME=str(home / 'cache'), TERM='xterm-256color', NO_COLOR='1')
    master, slave = pty.openpty()
    def attach_tty():
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

    # Fish 4.9 probes the terminal (OSC 11, kitty keyboard, DA1) at startup
    # and waits for replies that a bare pty never sends, so `fish -i` hangs
    # before drawing the prompt. This check is about prompt content and
    # command safety, not terminal capability detection; TERM=dumb skips the
    # probes. Colour is exercised separately below.
    tty_env = dict(env, TERM='dumb')
    process = subprocess.Popen([fish, '-i'], cwd=work, env=tty_env,
                               stdin=slave, stdout=slave, stderr=slave,
                               preexec_fn=attach_tty)
    os.close(slave)
    output = b''
    try:
        while '╰─➜'.encode() not in output:
            ready, _, _ = select.select([master], [], [], 10)
            if not ready:
                raise AssertionError(f'Fish prompt did not render: {output!r}')
            output += os.read(master, 4096)
        assert '╭─'.encode() in output and b'injected' in output, output
        os.write(master, b'exit\n')
        assert process.wait(timeout=5) == 0
        assert not (work / 'injected').exists()
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
    safe_path = subprocess.run([fish, '-c', 'source $argv[1]; fish_prompt', str(prompt)],
                               cwd=work, env=env, check=True, stdout=subprocess.PIPE).stdout
    assert b'\x1b' not in safe_path, safe_path
    color_env = dict(env)
    color_env['COLORTERM'] = 'truecolor'
    color_env.pop('NO_COLOR')
    code = 'source $argv[1]; false; fish_prompt'
    result = subprocess.run([fish, '-c', code, str(prompt)], cwd=home, env=color_env,
                            check=True, stdout=subprocess.PIPE).stdout
    assert b'\x1b[38;2;18;52;86m' in result, result
    assert b'\x1b[31m' in result, result
    (state / 'app-theme').mkdir()
    (state / 'app-theme/disabled').touch()
    result = subprocess.run([fish, '-c', code, str(prompt)], cwd=home, env=color_env,
                            check=True, stdout=subprocess.PIPE).stdout
    assert b'\x1b[38;2;171;205;239m' in result, result
    plain = subprocess.run([fish, '-c', code, str(prompt)], cwd=home, env=env,
                           check=True, stdout=subprocess.PIPE).stdout
    assert b'\x1b' not in plain and b'~' in plain, plain
print('Fish prompt interactive and palette tests passed.')

integration = root / 'scripts/foot.fish'
subprocess.run([fish, '-n', str(integration)], check=True)
for snippet, expected, status in [
    ('[[ -d /tmp ]] && echo ok', 'bash', 0),
    ('echo $((3+4))', 'bash', 0),
    ('items=(one two)', 'bash', 0),
    ('#!/usr/bin/env python3\nprint(42)', 'python3', 0),
    ('#!/bin/sh\necho hello', 'sh', 0),
    ('#!/usr/bin/env unknown\necho hello', '', 2),
    ('echo "[[ -d /tmp ]]"', '', 1),
    ('set -l n 1', '', 1),
    ('[[ -d /tmp', '', 1),
]:
    check = subprocess.run([fish, '--no-config', '-c', 'source $argv[1]; __minimal_interpreter "$argv[2]"',
                            str(integration), snippet], text=True, stdout=subprocess.PIPE)
    assert (check.stdout.strip(), check.returncode) == (expected, status), (snippet, check)
print('Fish interpreter selection tests passed.')
