#!/usr/bin/env python3
"""Exercise the installer presentation in a pseudo-terminal without installing.

Uses mock commands only. No sudo, packages, configuration, or system services
are touched. This is a development test, not an installer runtime dependency.
"""
import fcntl
import os
import pty
import re
import select
import signal
import struct
import subprocess
import tempfile
import termios
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "install.sh"
# The presentation lives in scripts/installer-ui.sh (sourced by install.sh);
# read it from there. Never execute the real installer here.
installer = INSTALLER.read_text()
UI_FILE = ROOT / "scripts" / "installer-ui.sh"
assert UI_FILE.is_file(), "scripts/installer-ui.sh missing"
ui_text = UI_FILE.read_text()
UI_SOURCE = ui_text
assert "source \"$ROOT_DIR/scripts/install-ui.sh\"" not in installer
assert "bibata-cursor-theme-bin" in (ROOT / "scripts" / "installer-packages.sh").read_text()
assert 'Wallpapers: %bSUPER + W%b\\n' in installer
assert "(standalone picker)" not in ui_text
# The exit notice is armed before the first prompt and cleared only once the
# greeter is copied, so a cancelled [y/N] still warns about the login screen.
notice_trap = (
    "trap 'rc=$?; if (( rc != 0 && INSTALL_ATTEMPTED == 1 )); then "
    "minimal_sddm_notice >&2; fi' EXIT"
)
assert installer.count(notice_trap) == 1
assert installer.index(notice_trap) < installer.index('die "Run the installer as your desktop user')
# Armed before the first prompt, so a cancelled [y/N] still warns; and only
# after a real attempt, so a usage error does not.
assert installer.index("INSTALL_ATTEMPTED=1") < installer.index("Back up existing configuration and continue?")
assert installer.index(notice_trap) < installer.index("INSTALL_ATTEMPTED=1")
assert installer.index("<<'JSON'") > installer.index("INSTALL_ATTEMPTED=1")
assert installer.index("SDDM_DEPLOYED=1") > installer.index('sudo cp -r "$ROOT_DIR/sddm/silent/." /usr/share/sddm/themes/minimal/')
assert 'hl.env("XCURSOR_THEME", "Bibata-Modern-Ice")' in (ROOT / "hypr/hardware.lua").read_text()
look = (ROOT / "hypr/looknfeel.lua").read_text()
assert "enable_hyprcursor    = false" in look
assert "sync_gsettings_theme = true" in look
assert "border_size      = 1" in look
assert "gaps_in          = 4" in look and "gaps_out         = 8" in look
assert 'hl.env("XCURSOR_SIZE", "24")' in (ROOT / "hypr/hardware.lua").read_text()
# The session puts ~/.local/bin on PATH once, so user commands work in any shell.
assert 'hl.env("PATH", user_bin .. ":" .. path)' in (ROOT / "hypr/hardware.lua").read_text()
assert "Add ~/.local/bin to PATH" not in (ROOT / "install.sh").read_text()
assert "minimal-update, minimal-doctor, minimal-login-preview and minimal-fetch work in new terminals after you log back in to Hyprland" \
    in (ROOT / "install.sh").read_text()
assert "gsettings-desktop-schemas" in (ROOT / "scripts" / "installer-packages.sh").read_text()
assert "hyprctl setcursor Bibata-Modern-Ice 24" in (ROOT / "hypr/autostart.lua").read_text()


def run_fixture(mode, width=100, height=32, locale="C.UTF-8"):
    with tempfile.TemporaryDirectory(prefix="minimal-installer-test-") as tmp:
        tmp = Path(tmp)
        (tmp / "bin").mkdir()
        sudo = tmp / "bin/sudo"
        sudo.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$SUDO_TRACE"\nexit 0\n')
        sudo.chmod(0o755)
        # A silent "package manager". A script's process is named after the
        # script (pacman); copying sleep fails where coreutils is one
        # multi-call binary that picks its applet by name.
        (tmp / "bin/pacman").write_text('#!/bin/sh\nsleep "$1"\n:\n')
        (tmp / "bin/pacman").chmod(0o755)
        # Programs that cannot start while glibc is replaced: the view's own
        # tail must fail quietly, never into the log.
        real_tail = subprocess.run(["bash", "-c", "command -v tail"], capture_output=True,
                                   text=True, check=True).stdout.strip()
        (tmp / "bin/tail").write_text(
            '#!/bin/sh\nif [ -e "$BROKEN_FLAG" ]; then echo "tail: cannot execute: required file not found" >&2; exit 127; fi\n'
            'exec ' + real_tail + ' "$@"\n')
        (tmp / "bin/tail").chmod(0o755)
        env = os.environ.copy()
        env.update(HOME=str(tmp), XDG_STATE_HOME=str(tmp / "state"), TERM="xterm-256color",
                   LANG=locale, LC_ALL=locale, SUDO_TRACE=str(tmp / "sudo-trace"),
                   PATH=str(tmp / "bin") + ":" + env["PATH"], MINIMAL_UI_QUIET_AFTER="2", BROKEN_FLAG=str(tmp / "broken"))
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, 0, 0))
        before = termios.tcgetattr(slave)

        def session():
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        program = r'''
set -euo pipefail
eval "$UI_SOURCE"
minimal_ui_start
trap 'minimal_ui_finish "$?"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
minimal_ui_stage 3
echo 'fixture output only in private log'
printf '\033]0;unsafe-title\007\n'
sudo -v
sleep 1.3
if [[ $MODE == replaced ]]; then
    # sed -i swaps the log for a new file, as an old migration step did.
    sed -i 's/no-such-text/x/' "$MINIMAL_UI_LOG"
    echo 'output after the log was replaced'
    sleep 2.5
fi
if [[ $MODE == quiet ]]; then pacman 6; fi
if [[ $MODE == glibc ]]; then
    : > "$BROKEN_FLAG"; echo 'upgrading glibc...'; sleep 2; rm -f "$BROKEN_FLAG"
    echo 'glibc upgraded'; sleep 1
fi
minimal_ui_stage 7
FASTFETCH_NOTICE=1
if [[ $MODE != failure && $MODE != interrupt ]]; then SDDM_DEPLOYED=1; fi
echo '[WARN] fixture warning'
if [[ $MODE == failure ]]; then echo '[ERROR] fixture failure'; exit 23; fi
if [[ $MODE == interrupt ]]; then sleep 10; fi
sleep .4
'''
        env.update(UI_SOURCE=UI_SOURCE, MODE=mode)
        proc = subprocess.Popen(["bash", "-c", program], stdin=slave, stdout=slave,
                                stderr=slave, env=env, preexec_fn=session)
        output = bytearray()
        started = time.monotonic()
        toggled = interrupted = False
        try:
            while proc.poll() is None and time.monotonic() - started < 14:
                if select.select([master], [], [], .1)[0]:
                    output.extend(os.read(master, 65536))
                if not toggled and b"[L] Show log" in output:
                    os.write(master, b"l")
                    toggled = True
                if mode == "interrupt" and not interrupted and time.monotonic() - started > 2:
                    os.write(master, b"\x03")
                    interrupted = True
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
                raise AssertionError("installer UI did not terminate")
            while select.select([master], [], [], .05)[0]:
                output.extend(os.read(master, 65536))
            rc = proc.wait()
            assert termios.tcgetattr(slave) == before, "terminal settings not restored"
        finally:
            os.close(master)
            os.close(slave)
        text = output.decode("utf-8", errors="replace")
        assert "\x1b[?1049h" in text and "\x1b[?1049l" in text
        assert "Installing desktop packages" in text
        clean = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
        assert "#" not in clean, "hash progress bar returned"
        if locale == "C":
            assert "=" * 8 + "-" * 20 + "  2 / 7" in clean
        else:
            assert "━" * 8 + "─" * 20 + "  2 / 7" in clean
            assert height < 20 or "✓  Backing up your configuration" in clean
        assert toggled and "[L] Hide log" in text, "live log toggle did not respond"
        if height >= 30:
            assert "fixture output only in private log" in text, "log view did not show output"
        else:
            assert "Enlarge the terminal" in text
        assert (tmp / "sudo-trace").read_text().splitlines()[0] == "-n -v"
        logs = list((tmp / "state/minimal/install-logs").glob("*.log"))
        assert len(logs) == 1 and logs[0].stat().st_mode & 0o777 == 0o600
        assert "fixture output only in private log" in logs[0].read_text()
        # The newest output is always on screen, without pressing L.
        assert "Now: " in clean, "no live activity line"
        assert "[32m" not in clean and "[0m" not in clean, "colour remnants on screen"
        if mode == "replaced":
            assert "Now: output after the log was replaced" in clean, "view froze when the log file was replaced"
            assert "output after the log was replaced" in logs[0].read_text(), "full log lost later output"
        if mode == "glibc":
            assert "required file not found" not in logs[0].read_text(), "the view wrote its errors into the log"
            assert "Now: glibc upgraded" in clean, "the view stopped after commands failed to start"
        if mode == "quiet":
            assert "Still working (pacman); no new output for 0:" in clean, "quiet spell not explained"
            assert "Upgrades and downloads can take a while." in clean
        assert "Full log:" in text
        assert "\x1b]0;unsafe-title" not in text, "log injected terminal control sequence"
        assert "]0;unsafe-title" not in clean, "title sequence remnants on screen"
        if mode in ("success", "replaced", "quiet", "glibc"):
            assert rc == 0 and "Minimal is installed." in text and "1 warning(s)" in text
            assert "NOT UPDATED" not in text, "a deployed login screen must not be reported missing"
            assert "Fastfetch configuration was preserved" in text
        elif mode == "failure":
            assert rc == 23 and "Installation stopped (exit 23)" in text and "fixture failure" in text
            # Stopping before the SDDM copy is announced, never silent.
            assert "THE LOGIN SCREEN WAS NOT UPDATED" in text
            assert "Stage: Verifying installation" in text
        else:
            assert rc == 130 and "Installation stopped (exit 130)" in text, (rc, text[-1000:])


def test_preflight_feedback():
    # Run the real post-confirmation fragment with a fake sudo prompt and a
    # slow package resolver. No privileged or package command is invoked.
    fragment = installer.split('sudo -v || die "Administrator authentication is required to back up system configuration."', 1)[1]
    fragment = 'sudo -v || die "Administrator authentication is required to back up system configuration."' + fragment.split('if ! $packages_ready; then', 1)[0]
    # A fresh install (no --skip-upgrade) always resolves packages next.
    fragment += "\n$packages_ready || minimal_resolve_repo_packages\n"
    program = r'''
set -euo pipefail
sudo() { if [[ $1 == -v ]]; then read -r -p "Password: " answer; [[ $answer == ok ]]; else return 1; fi; }
die() { echo "$*"; exit 1; }
log_info() { echo "$*"; }
pacman() { :; }
skip_upgrade=false
minimal_resolve_repo_packages() { sleep 1; echo RESOLVED; }
minimal_intel_video_driver() { :; }
eval "$PREFLIGHT"
'''
    master, slave = pty.openpty()
    proc = subprocess.Popen(["bash", "-c", program], stdin=slave, stdout=slave, stderr=slave,
                            env={**os.environ, "PREFLIGHT": fragment})
    output = b""
    try:
        while b"Password: " not in output:
            assert select.select([master], [], [], 3)[0], "password prompt not visible"
            output += os.read(master, 4096)
        os.write(master, b"ok\n")
        deadline = time.monotonic() + .6
        while b"this can take a while" not in output and time.monotonic() < deadline:
            if select.select([master], [], [], .1)[0]:
                output += os.read(master, 4096)
        assert b"this can take a while" in output, "no immediate preflight feedback"
        assert b"RESOLVED" not in output, "feedback appeared after slow resolver"
        assert proc.wait(timeout=3) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)
        os.close(slave)


test_preflight_feedback()


for mode in ("success", "failure", "interrupt", "replaced", "quiet", "glibc"):
    run_fixture(mode)
run_fixture("success", 50, 20)
run_fixture("success", 40, 15)
run_fixture("success", 40, 15, "C")
# Non-terminal use must leave presentation and redirection disabled.
result = subprocess.run(["bash", "-c", 'eval "$UI_SOURCE"; minimal_ui_start || echo plain-fallback'],
                        env={**os.environ, "UI_SOURCE": UI_SOURCE}, capture_output=True, text=True)
assert result.returncode == 0 and result.stdout.strip() == "plain-fallback"
print("Installer presentation tests passed (success, failure, interrupt, replaced log, quiet step, glibc upgrade, compact and non-TTY).")
