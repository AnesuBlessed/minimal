#!/usr/bin/env bash
# The C client sends one command to the shell's control socket; the QML side
# must recognise open/close as well as toggle and trim each line.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/runtime" "$tmp/build"
chmod 700 "$tmp/runtime"
# minimal-ctl.c is linked into the Rust binary, so its main() is renamed.
# Restore one here, exactly as native-client-tests.sh does.
cat > "$tmp/ctl_wrapper.c" <<'CW'
#include <stdlib.h>
extern int ctl_main(int argc, char **argv);
int main(int argc, char **argv) { return ctl_main(argc, argv); }
CW
gcc -Wall -Wextra -Werror "$ROOT/native/minimal-ctl.c" "$tmp/ctl_wrapper.c" \
    -o "$tmp/build/minimal-native"

section "minimal-native ctl writes the picker toggle command to the shell socket"
cat > "$tmp/server.py" <<'PY'
import os, socket, sys
path = os.environ["SOCKET_PATH"]
line = open(os.environ["RECEIVED"], "w")
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(path)
srv.listen(1)
conn, _ = srv.accept()
data = conn.recv(4096)
line.write(data.decode())
line.close()
conn.close()
srv.close()
PY
export SOCKET_PATH="$tmp/runtime/minimal-shell.sock" RECEIVED="$tmp/received"
python3 "$tmp/server.py" &
server=$!
for _ in {1..50}; do [[ -S $SOCKET_PATH ]] && break; sleep 0.1; done
XDG_RUNTIME_DIR="$tmp/runtime" "$tmp/build/minimal-native" toggle picker
wait "$server"
[[ $(cat "$tmp/received") == 'picker toggle' ]] || fail "wrong control command"

section "QML control protocol accepts open/close and trims lines"
python3 - "$ROOT" <<'PY'
import sys
from pathlib import Path
s = (Path(sys.argv[1]) / "core" / "ShellActions.qml").read_text()
for command in ("picker toggle", "picker open", "picker close"):
    assert command in s, f"missing {command!r} handler"
assert "SplitParser" in s and "trim" in s.lower(), "controls are not trimmed"
print("picker control protocol covered")
PY

echo "Picker protocol tests passed."
