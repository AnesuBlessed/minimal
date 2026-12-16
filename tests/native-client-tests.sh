#!/usr/bin/env bash
# Behavior of the C clients (minimal-native ctl, minimal-native notifyctl) with fake rofi and
# a fake notification daemon. No desktop, compositor or real daemon needed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
cleanup() {
    local target
    for target in launcher clipboard; do
        [[ -f $tmp/runtime/minimal/$target.pid ]] && kill "$(cut -d' ' -f1 "$tmp/runtime/minimal/$target.pid")" 2>/dev/null || true
    done
    rm -rf "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/bin" "$tmp/runtime" "$tmp/root/build" "$tmp/root/rofi"
chmod 700 "$tmp/runtime"

CFLAGS=(-Wall -Wextra -Werror)
# The C main() functions were renamed (ctl_main, notifyctl_main) so they can
# be linked into the Rust binary. These wrappers restore a main() for testing.
cat > "$tmp/ctl_wrapper.c" <<'CW'
#include <stdlib.h>
extern int ctl_main(int argc, char **argv);
int main(int argc, char **argv) { return ctl_main(argc, argv); }
CW
cat > "$tmp/notifyctl_wrapper.c" <<'CW'
#include <stdlib.h>
extern int notifyctl_main(int argc, char **argv);
int main(int argc, char **argv) { return notifyctl_main(argc, argv); }
CW
gcc "${CFLAGS[@]}" "$ROOT/native/minimal-ctl.c" "$tmp/ctl_wrapper.c" -o "$tmp/root/build/minimal-native"
gcc "${CFLAGS[@]}" "$ROOT/native/minimal-notifyctl.c" "$tmp/notifyctl_wrapper.c" -o "$tmp/minimal-native-notifyctl"

# A fake rofi. Its process name must be `rofi` for the toggle to recognize
# it, so it is a compiled program (an `env` script would be named `bash`).
cat > "$tmp/fake-rofi.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
    FILE *log = fopen(getenv("MOCK_LOG"), "a");
    if (!log) return 1;
    for (int i = 1; i < argc; i++) fprintf(log, "%s%s", i > 1 ? " " : "", argv[i]);
    fputc('\n', log);
    fclose(log);
    sleep(30);
    return 0;
}
C
gcc "${CFLAGS[@]}" "$tmp/fake-rofi.c" -o "$tmp/bin/rofi"
export PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp/runtime" MOCK_LOG="$tmp/rofi.log"
mkdir -p "$tmp/cache" "$tmp/data/applications" "$tmp/sysdata/applications/sub"
export XDG_CACHE_HOME="$tmp/cache" XDG_DATA_HOME="$tmp/data" XDG_DATA_DIRS="$tmp/sysdata"
unset MINIMAL_ROOT

wait_for() {
    local _
    for _ in {1..50}; do eval "$1" && return 0; sleep 0.1; done
    return 1
}

section "minimal-native ctl toggle"
ctl="$tmp/root/build/minimal-native"
"$ctl" toggle launcher
wait_for '[[ -s $tmp/rofi.log ]]' || fail "launcher did not start"
grep -q -- "-theme $tmp/root/rofi/launcher.rasi" "$tmp/rofi.log" || fail "root not derived from the executable"
pid_file="$tmp/runtime/minimal/launcher.pid"
[[ -f $pid_file ]] || fail "pid file missing"
[[ $(stat -c %a "$tmp/runtime/minimal") == 700 ]] || fail "runtime directory is not private"
pid=$(cut -d' ' -f1 "$pid_file")
wait_for "[[ \$(cat /proc/$pid/comm 2>/dev/null) == rofi ]]" || fail "fake rofi not running"
"$ctl" toggle launcher
wait_for "! kill -0 $pid 2>/dev/null" || fail "second toggle did not close the launcher"
[[ ! -e $pid_file ]] || fail "pid file left behind after toggle-off"

section "standalone clipboard launch"
"$ctl" toggle clipboard
wait_for '[[ $(wc -l < "$tmp/rofi.log") -ge 2 ]]' || fail "clipboard did not start"
grep -Fq -- "-no-config -show clipboard" "$tmp/rofi.log" || fail "clipboard must use standalone Rofi"
grep -Fq -- "-theme $tmp/root/rofi/clipboard.rasi" "$tmp/rofi.log" || fail "clipboard theme not selected"
clipboard_pid=$(cut -d' ' -f1 "$tmp/runtime/minimal/clipboard.pid")
wait_for "[[ \$(cat /proc/$clipboard_pid/comm 2>/dev/null) == rofi ]]" || fail "clipboard process not running"
"$ctl" toggle clipboard
wait_for "! kill -0 $clipboard_pid 2>/dev/null" || fail "second clipboard toggle did not close it"
[[ ! -e $tmp/runtime/minimal/clipboard.pid ]] || fail "clipboard pid file left behind"
if grep -F -- "-theme-str" "$tmp/rofi.log" >/dev/null; then
    fail "rofi must keep its translucent theme while the blur is on"
fi

section "rofi without compositor blur"
# The shell keeps this marker while Hyprland does not blur; rofi's window is
# then nearly opaque so text behind it cannot be read.
touch "$tmp/runtime/minimal-blur-off"
"$ctl" toggle clipboard
wait_for '[[ $(wc -l < "$tmp/rofi.log") -ge 3 ]]' || fail "clipboard did not start without blur"
unblurred=$(tail -n 1 "$tmp/rofi.log")
[[ $unblurred == *"-theme-str window { background-color: @main-bg-unblurred; }" ]] \
    || fail "rofi must turn opaque while the blur is off"
[[ $unblurred == *"-kb-custom-2 Control+Shift+Delete -theme-str"* ]] \
    || fail "the opaque theme must come after the clipboard's own arguments"
clipboard_pid=$(cut -d' ' -f1 "$tmp/runtime/minimal/clipboard.pid")
wait_for "[[ \$(cat /proc/$clipboard_pid/comm 2>/dev/null) == rofi ]]" || fail "clipboard process not running"
"$ctl" toggle clipboard
wait_for "! kill -0 $clipboard_pid 2>/dev/null" || fail "clipboard did not close without blur"
rm -f "$tmp/runtime/minimal-blur-off"
grep -F 'main-bg-unblurred:' "$ROOT/rofi/theme.rasi" >/dev/null || fail "rofi fallback theme lacks main-bg-unblurred"

section "launcher desktop cache"
# Rofi's cache is used directly on Super+A. A shell-owned inotify watcher
# maintains this stamp off the launch path, so ctl never recursively stats
# every installed app before it starts Rofi.
launch_launcher() {
    local before
    before=$(wc -l < "$tmp/rofi.log")
    "$ctl" toggle launcher
    wait_for "[[ \$(wc -l < \"$tmp/rofi.log\") -gt $before ]]" || fail "launcher did not start"
    launcher_args=$(tail -n 1 "$tmp/rofi.log")
    local launcher_pid
    launcher_pid=$(cut -d' ' -f1 "$tmp/runtime/minimal/launcher.pid")
    wait_for "[[ \$(cat /proc/$launcher_pid/comm 2>/dev/null) == rofi ]]" || fail "launcher not running"
    "$ctl" toggle launcher
    wait_for "! kill -0 $launcher_pid 2>/dev/null" || fail "launcher did not close"
}
# A special file in place of the banner must never block Super+A.
export HOME="$tmp/home"
mkdir -p "$HOME/.cache/minimal"
mkfifo "$HOME/.cache/minimal/wall.launcher.png"
cache="$tmp/cache/rofi-drun-desktop.cache"
dirty="$cache.dirty"
launch_launcher
[[ $launcher_args == *-drun-reload-desktop-cache ]] || fail "a missing cache must be built"
# Apps only: every listed mode starts before rofi's first frame.
[[ $launcher_args == *'-show drun -modes drun '* ]] || fail "the launcher must start drun alone: $launcher_args"
if [[ ! -e /usr/share/icons/Tela-circle-dracula && ! -e /usr/share/icons/Papirus-Dark ]]; then
    [[ $launcher_args != *-icon-theme* ]] || fail "a missing icon theme must not be forced"
fi
mkdir -p "$tmp/data/icons/Papirus-Dark"
: > "$tmp/data/icons/Papirus-Dark/index.theme"
launch_launcher
[[ $launcher_args == *'-icon-theme Papirus-Dark'* ]] || fail "the installed icon theme must be used: $launcher_args"
rm -rf "$tmp/data/icons"
# The fake Rofi does not write its cache; model the cache it would publish,
# then fill a large, already-cached app tree. The launcher must stay on the
# cache path without walking all 3,000 entries on every open.
python3 - "$tmp/data/applications" "$tmp/sysdata/applications" "$cache" <<'PY'
import os, pathlib, sys
roots = [pathlib.Path(value) for value in sys.argv[1:3]]
old = 978307200  # 2001-01-01 UTC
for root in roots:
    for path in root.rglob('*'):
        if path.is_file(): os.utime(path, (old, old))
        elif path.is_dir(): os.utime(path, (old, old))
    os.utime(root, (old, old))
sub = roots[1] / 'sub'
for index in range(3000):
    path = sub / f'app-{index:04}.desktop'
    path.write_text('[Desktop Entry]\nName=App\nType=Application\nExec=true\n')
    os.utime(path, (old, old))
os.utime(sub, (old, old)); os.utime(roots[1], (old, old))
pathlib.Path(sys.argv[3]).write_text('cached')
PY
launch_launcher
[[ $launcher_args != *-drun-reload-desktop-cache* ]] || fail "a clean cache must not scan the app tree"
# A watcher event invalidates the cache once; Rofi's rewrite is newer than
# the stamp, so later opens go back to the quick cached path.
touch "$tmp/sysdata/applications/sub/new.desktop" "$dirty"
launch_launcher
[[ $launcher_args == *-drun-reload-desktop-cache ]] || fail "a new app must reload the cache"
touch "$cache"
launch_launcher
[[ $launcher_args != *-drun-reload-desktop-cache* ]] || fail "a rewritten cache must be used"
rm "$tmp/sysdata/applications/sub/new.desktop"
touch "$dirty"
launch_launcher
[[ $launcher_args == *-drun-reload-desktop-cache ]] || fail "a removed app must reload the cache"
touch "$cache"
launch_launcher
[[ $launcher_args != *-drun-reload-desktop-cache* ]] || fail "cache rewrite must acknowledge the removal"

section "launcher during wallpaper updates"
export XDG_STATE_HOME="$tmp/state"
mkdir -p "$XDG_STATE_HOME/minimal"
exec {wallpaper_lock}>"$XDG_STATE_HOME/minimal/mutation.lock"
flock -x "$wallpaper_lock"
launch_launcher
[[ $launcher_args == *'background-image: none;'* ]] || fail "a pending wallpaper should use the live backdrop"
[[ $launcher_args != *-drun-reload-desktop-cache* ]] || fail "the live backdrop should keep the desktop cache"
flock -u "$wallpaper_lock"
exec {wallpaper_lock}>&-
launch_launcher
[[ $launcher_args != *'background-image: none;'* ]] || fail "an idle wallpaper should use the cached banner"

section "minimal-native ctl stale pid"
# A recycled PID that belongs to an unrelated process must never be signalled.
launches=$(wc -l < "$tmp/rofi.log")
sleep 30 &
unrelated=$!
printf '%s 1\n' "$unrelated" > "$pid_file"
"$ctl" toggle launcher
kill -0 "$unrelated" || fail "unrelated process was signalled"
kill "$unrelated"
wait_for "[[ \$(wc -l < \"$tmp/rofi.log\") -gt $launches ]]" || fail "launcher did not start after stale pid"
"$ctl" toggle launcher

section "minimal-native ctl unsafe runtime directory"
mkdir -p "$tmp/evil"
mkdir -p "$tmp/runtime2"
ln -s "$tmp/evil" "$tmp/runtime2/minimal"
if XDG_RUNTIME_DIR="$tmp/runtime2" "$ctl" toggle launcher 2>"$tmp/err"; then
    fail "symlinked runtime directory was accepted"
fi
grep -q 'unsafe or unavailable runtime directory' "$tmp/err" || fail "missing unsafe-directory message"
[[ -z $(ls -A "$tmp/evil") ]] || fail "wrote through a symlinked runtime directory"
"$ctl" toggle bogus 2>/dev/null && fail "unknown target accepted"

section "minimal-native ctl capture"
# Capture keys go to the shell's socket. Without a shell, screenshots run
# capturectl.sh directly (here a fake that records its arguments); a
# recording needs the shell (exit 3). Only known words are ever sent.
mkdir -p "$tmp/root/scripts"
cat > "$tmp/root/scripts/capturectl.sh" <<'SH'
printf '%s|' "$@" >> "$CAPTURE_LOG"; printf '\n' >> "$CAPTURE_LOG"
SH
export CAPTURE_LOG="$tmp/capture.log"
"$ctl" capture region copy || fail "capture without a shell must fall back"
"$ctl" capture screen || fail "screen capture fallback"
"$ctl" capture ocr || fail "ocr fallback"
[[ $(cat "$CAPTURE_LOG") == $'screenshot|region||copy|\nscreenshot|monitor||both|\nocr|' ]] \
    || fail "capture fallback arguments: $(cat "$CAPTURE_LOG")"
rc=0; "$ctl" capture record 2>/dev/null || rc=$?
[[ $rc == 3 ]] || fail "recording without a shell must exit 3, got $rc"
rc=0; "$ctl" capture 'region; rm -rf ~' 2>/dev/null || rc=$?
[[ $rc == 1 ]] || fail "unknown capture action accepted"
rc=0; "$ctl" capture region bogus 2>/dev/null || rc=$?
[[ $rc == 1 ]] || fail "unknown capture output accepted"
: > "$CAPTURE_LOG"
python3 - "$tmp/runtime/minimal-shell.sock" "$tmp/shell-lines" <<'PY' &
import socket, sys
server = socket.socket(socket.AF_UNIX)
server.bind(sys.argv[1]); server.listen(4)
with open(sys.argv[2], "w") as out:
    for _ in range(2):
        conn, _ = server.accept()
        out.write(conn.recv(256).decode()); out.flush()
        conn.close()
PY
shell_pid=$!
wait_for "[[ -S $tmp/runtime/minimal-shell.sock ]]" || fail "fake shell socket"
"$ctl" capture region copy || fail "capture region copy was not delivered"
"$ctl" capture record || fail "capture record was not delivered"
wait "$shell_pid"
[[ $(cat "$tmp/shell-lines") == $'capture region copy\ncapture record' ]] \
    || fail "capture lines: $(cat "$tmp/shell-lines")"
[[ ! -s $CAPTURE_LOG ]] || fail "a running shell must not fall back"
rm -f "$tmp/runtime/minimal-shell.sock"

section "minimal-native notifyctl"
nctl="$tmp/minimal-native-notifyctl"
"$nctl" bogus 2>/dev/null && fail "unknown command accepted"
"$nctl" ping '[1]' 2>/dev/null && fail "non-object payload accepted"
mkdir -p "$tmp/notify/minimal"
python3 - "$tmp/notify/minimal/notify.sock" "$tmp/requests" <<'PY' &
import json, socket, sys, time
server = socket.socket(socket.AF_UNIX)
server.bind(sys.argv[1]); server.listen(4)
with open(sys.argv[2], "w") as log:
    for _ in range(3):
        client, _ = server.accept()
        data = b""
        while not data.endswith(b"\n"):
            data += client.recv(65536)
        request = json.loads(data)
        log.write(json.dumps(request) + "\n"); log.flush()
        ok = request["cmd"] != "dismiss"
        reply = json.dumps({"ok": ok, "pad": "x" * 10000}, separators=(",", ":")).encode() + b"\n"
        # Deliver the reply in fragments, as a real socket may.
        for i in range(0, len(reply), 999):
            client.sendall(reply[i:i + 999]); time.sleep(0.005)
        client.close()
PY
server=$!
wait_for '[[ -S $tmp/notify/minimal/notify.sock ]]' || fail "fake daemon did not start"
reply=$(XDG_RUNTIME_DIR="$tmp/notify" "$nctl" ping '  {  }  ')
[[ ${#reply} -gt 10000 && $reply == *'"ok":true'* ]] || fail "fragmented reply was truncated"
printf '{"cards":[{"id":7}]}\n' | XDG_RUNTIME_DIR="$tmp/notify" "$nctl" sync - >/dev/null
if XDG_RUNTIME_DIR="$tmp/notify" "$nctl" dismiss '{"id":1}' >/dev/null; then
    fail "an ok:false reply must exit nonzero"
fi
wait "$server"
python3 - "$tmp/requests" <<'PY'
import json, sys
requests = [json.loads(line) for line in open(sys.argv[1])]
assert requests[0] == {"cmd": "ping"}, requests
assert requests[1] == {"cmd": "sync", "cards": [{"id": 7}]}, requests
assert requests[2] == {"cmd": "dismiss", "id": 1}, requests
PY

section "persistent notification client"
python3 - "$tmp" "$nctl" <<'PY'
import json, os, pathlib, socket, subprocess, sys, threading
root, binary = pathlib.Path(sys.argv[1]), sys.argv[2]
runtime = root / "stream-runtime"
endpoint = runtime / "minimal/notify.sock"
endpoint.parent.mkdir(parents=True)
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(str(endpoint)); server.listen(4); server.settimeout(5)
requests = []
def serve():
    for _ in range(2):
        client, _ = server.accept()
        with client:
            data = b""
            while not data.endswith(b"\n"):
                part = client.recv(65536)
                if not part: break
                data += part
            requests.append(json.loads(data))
            client.sendall(b'{"ok":true}\n')
thread = threading.Thread(target=serve, daemon=True); thread.start()
result = subprocess.run([binary, "--stream"],
    input='ping\t{}\nhold\t{"source":"surface"}\n',
    text=True, capture_output=True,
    env=dict(os.environ, XDG_RUNTIME_DIR=str(runtime)), timeout=5)
thread.join(2); server.close()
assert not thread.is_alive(), "fake daemon did not receive both stream requests"
assert result.returncode == 0, result.stderr
assert [request["cmd"] for request in requests] == ["ping", "hold"], requests
assert requests[1]["source"] == "surface", requests
assert result.stdout.count('"ok":true') == 2, result.stdout
print("Persistent notification client test passed.")
PY

bash "$ROOT/tests/picker-protocol-tests.sh"

echo "Native client tests passed."
