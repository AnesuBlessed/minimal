#!/usr/bin/env bash
# Resident app reaper: grouping, window checks, protections and grace state.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"

tmp=$(mktemp -d)
pids=()
cleanup() {
    local pid
    for pid in "${pids[@]}"; do
        kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT

mkdir -p "$tmp/home/Applications" "$tmp/bin" "$tmp/runtime" "$tmp/data" \
    "$tmp/config"
# A real binary whose only job is to sleep. Coreutils is a multicall binary on
# newer distros, so a copy of /bin/sleep named demoapp exits as "unknown
# program"; a copy of bash is also not guaranteed to keep the same behaviour.
command -v cc >/dev/null 2>&1 || fail 'cc is required for the reaper fixture'
cat > "$tmp/sleeper.c" <<'C'
#include <unistd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static volatile sig_atomic_t closing;
static void handle(int sig) { (void)sig; closing = 1; }
int main(int argc, char **argv) {
    if (argc > 1) signal(SIGTERM, handle);
    for (;;) {
        pause();
        if (closing && !strcmp(argv[1], "prompt")) {
            FILE *f = fopen(getenv("HYPR_MOCK_FILE"), "w");
            if (!f) return 2;
            fprintf(f, "[{\"pid\":%d}]", getpid());
            fclose(f);
        }
    }
}
C
cc -O0 -o "$tmp/sleeper" "$tmp/sleeper.c"
cp "$tmp/sleeper" "$tmp/home/Applications/demoapp"
cp "$tmp/sleeper" "$tmp/home/Applications/fdm"

cat > "$tmp/bin/hyprctl" <<'SH'
#!/bin/sh
if [ "$1" = clients ] && [ "$2" = -j ]; then
    if [ -n "${HYPR_MOCK_FILE:-}" ] && [ -f "$HYPR_MOCK_FILE" ]; then
        cat "$HYPR_MOCK_FILE"
    else
        printf '[]\n'
    fi
    exit 0
fi
exit 1
SH
chmod +x "$tmp/bin/hyprctl"
# Keep test app names out of the journal: the reaper logs every close.
printf '#!/bin/sh\ncat >/dev/null\n' > "$tmp/bin/logger"
chmod +x "$tmp/bin/logger"

export HYPR_MOCK_FILE="$tmp/windows.json"
printf '[]\n' > "$HYPR_MOCK_FILE"

reaper() {
    env HOME="$tmp/home" XDG_DATA_HOME="$tmp/user-data" XDG_DATA_DIRS="$tmp/data" \
        XDG_RUNTIME_DIR="$tmp/runtime" XDG_CONFIG_HOME="$tmp/config" \
        HYPRLAND_INSTANCE_SIGNATURE=test PATH="$tmp/bin:$PATH" \
        MINIMAL_APP_MIN_AGE=0 HYPR_MOCK_FILE="$HYPR_MOCK_FILE" \
        bash "$ROOT/scripts/resident-apps.sh" "$@"
}

start_app() { # path [arguments...]
    local path=$1
    shift
    env HOME="$tmp/home" XDG_DATA_HOME="$tmp/user-data" XDG_DATA_DIRS="$tmp/data" \
        XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=test \
        PATH="$tmp/bin:$PATH" "$path" "$@" &
    LAST_PID=$!
    pids+=("$LAST_PID")
}

wait_gone() { # pid
    wait "$1" 2>/dev/null || true
    ! kill -0 "$1" 2>/dev/null
}

section 'resident app is listed; protected and windowed apps are not'
start_app "$tmp/home/Applications/demoapp"
demo_pid=$LAST_PID
start_app "$tmp/home/Applications/fdm"
protected_pid=$LAST_PID
sleep 0.2

out=$(reaper list --grace 10)
[[ $(jq -r '.windows' <<< "$out") == true ]]
if ! jq -e '.apps[] | select(.group == "exe:demoapp")' <<< "$out" >/dev/null; then
    printf 'reaper scan: %s\n' "$out" >&2
    printf 'demoapp pid=%s comm=%s exe=%s\n' "$demo_pid" \
        "$(cat "/proc/$demo_pid/comm" 2>/dev/null)" \
        "$(readlink "/proc/$demo_pid/exe" 2>/dev/null)" >&2
    ps -o pid,ppid,stat,comm,args -p "$demo_pid" >&2 || true
    fail 'resident app was not listed'
fi
if jq -e '.apps[] | select(.group == "exe:fdm")' <<< "$out" >/dev/null; then
    fail 'protected fdm was listed as a candidate'
fi

printf '[{"pid":%s}]\n' "$demo_pid" > "$HYPR_MOCK_FILE"
out=$(reaper list --grace 10)
[[ $(jq -r '.apps | length' <<< "$out") == 0 ]]

section 'unmapped X11 windows pause reaping entirely'
printf '[{"pid":0}]\n' > "$HYPR_MOCK_FILE"
out=$(reaper reap --grace 0)
[[ $(jq -r '.reason' <<< "$out") == 'reaping paused' ]]
if ! kill -0 "$demo_pid" 2>/dev/null; then
    fail 'app was closed while a window lacked a PID'
fi

section 'manual terminate closes an app; a window refuses it'
printf '[]\n' > "$HYPR_MOCK_FILE"
out=$(reaper terminate exe:demoapp)
[[ $(jq -r '.closed | length' <<< "$out") == 1 ]]
[[ $(jq -r '.closed[0].closed' <<< "$out") == true ]]
wait_gone "$demo_pid" || fail 'manual terminate did not close the app'
kill -0 "$protected_pid" 2>/dev/null || fail 'protected app was closed'

section 'grace period delays closing'
start_app "$tmp/home/Applications/demoapp"
demo2=$LAST_PID
sleep 0.2
reaper list --grace 10 >/dev/null
reaper reap --grace 10 >/dev/null
if ! kill -0 "$demo2" 2>/dev/null; then
    fail 'app closed before the grace period elapsed'
fi
state_file="$tmp/runtime/minimal/app-reaper-state"
old=$(( $(date +%s) - 3600 ))
sed -i "s/^exe:demoapp\t[0-9]*/exe:demoapp\t$old/" "$state_file"
printf '[{"pid":%s}]\n' "$demo2" > "$HYPR_MOCK_FILE"
out=$(reaper terminate exe:demoapp)
[[ $(jq -r '.closed[0].closed' <<< "$out") == false ]]
kill -0 "$demo2" 2>/dev/null || fail 'terminate ignored an open window'

printf '[]\n' > "$HYPR_MOCK_FILE"
out=$(reaper reap --grace 10)
kill -0 "$demo2" || fail 'an open window did not reset the grace period'
sed -i "s/^exe:demoapp\t[0-9]*/exe:demoapp\t$old/" "$state_file"
out=$(reaper reap --grace 10)
[[ $(jq -r '.closed[0].group' <<< "$out") == exe:demoapp ]]
wait_gone "$demo2" || fail 'app was not closed after its grace period'
kill -0 "$protected_pid" 2>/dev/null || fail 'protected app was closed by reap'

section 'no window data means no reaping'
start_app "$tmp/home/Applications/demoapp"
demo3=$LAST_PID
sleep 0.2
out=$(env HOME="$tmp/home" XDG_DATA_HOME="$tmp/user-data" XDG_DATA_DIRS="$tmp/data" \
    XDG_RUNTIME_DIR="$tmp/runtime" XDG_CONFIG_HOME="$tmp/config" \
    HYPRLAND_INSTANCE_SIGNATURE=test PATH="/usr/bin:/bin" \
    MINIMAL_APP_MIN_AGE=0 bash "$ROOT/scripts/resident-apps.sh" reap --grace 0)
[[ $(jq -r '.windows' <<< "$out") == false ]]
kill -0 "$demo3" 2>/dev/null || fail 'app was closed without a window list'

echo '[{}]' > "$HYPR_MOCK_FILE"
out=$(reaper terminate exe:demoapp)
jq -e '.closed[0].closed == false or .windows == false' <<< "$out" >/dev/null
kill -0 "$demo3" || fail "app was closed with an unknown window PID"
status=0
timeout 2 bash "$ROOT/scripts/resident-apps.sh" list --grace 2>/dev/null || status=$?
[[ $status == 2 ]] || fail "missing grace argument did not return a usage error"

section 'Steam and LM Studio helpers share a stable identity'
# Steam's helper tree and LM Studio's relocated `node` helper are app-like by
# path, not by name; neither may be mistaken for a protected tray process.
printf '[]\n' > "$HYPR_MOCK_FILE"
mkdir -p "$tmp/home/.steam/steam/ubuntu12_32" \
    "$tmp/home/.lmstudio/apps/bionic/.internal/utils"
cp "$tmp/sleeper" "$tmp/home/.steam/steam/ubuntu12_32/steam"
cp "$tmp/sleeper" "$tmp/home/.lmstudio/apps/bionic/.internal/utils/node"
start_app "$tmp/home/.steam/steam/ubuntu12_32/steam"
start_app "$tmp/home/.lmstudio/apps/bionic/.internal/utils/node"
sleep 0.2
out=$(reaper list --grace 10)
jq -e '.apps[] | select(.group == "steam")' <<< "$out" >/dev/null \
    || fail 'Steam helper was not grouped under Steam'
jq -e '.apps[] | select(.group == "lmstudio" and .name == "LM Studio")' \
    <<< "$out" >/dev/null || fail 'LM Studio helper was not grouped as LM Studio'

section 'recent Steam content activity delays automatic cleanup'
mkdir -p "$tmp/home/.steam/steam/logs"
log_file="$tmp/home/.steam/steam/logs/content_log.txt"
touch "$log_file"
out=$(reaper reap --grace 0)
jq -e '.apps[] | select(.group == "steam")' <<< "$out" >/dev/null || fail 'active Steam closed'
touch -d '10 minutes ago' "$log_file"
out=$(reaper reap --grace 0)
jq -e '.closed[] | select(.group == "steam")' <<< "$out" >/dev/null || fail 'idle Steam kept'

section 'a save prompt during shutdown blocks forced termination'
start_app "$tmp/home/Applications/demoapp" prompt
prompt_pid=$LAST_PID
sleep .2
out=$(reaper terminate exe:demoapp)
kill -0 "$prompt_pid" || fail 'forced close ignored a new window'
jq -e '.closed[0].closed == false' <<< "$out" >/dev/null
kill -KILL "$prompt_pid"
wait_gone "$prompt_pid"
printf '[]\n' > "$HYPR_MOCK_FILE"

section 'an unresponsive windowless app can still be removed'
start_app "$tmp/home/Applications/demoapp" stubborn
stubborn=$LAST_PID
sleep .2
out=$(reaper reap --grace 0)
jq -e '.closed[] | select(.group == "exe:demoapp" and .closed)' <<< "$out" >/dev/null
wait_gone "$stubborn" || fail 'stubborn app survived cleanup'

section 'new app instances and active audio get a fresh grace period'
start_app "$tmp/home/Applications/demoapp"
fresh=$LAST_PID
sleep .2
printf 'exe:demoapp\t%s\t1\t0\n' "$old" > "$state_file"
out=$(reaper reap --grace 10)
kill -0 "$fresh" || fail 'new app inherited old grace period'
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$tmp/runtime/pipewire-0"
cat > "$tmp/bin/pw-dump" <<EOF
#!/bin/sh
echo '[{"type":"PipeWire:Interface:Node","info":{"state":"running","props":{"media.class":"Stream/Output/Audio","application.process.id":$fresh}}}]'
EOF
chmod +x "$tmp/bin/pw-dump"
out=$(reaper reap --grace 0)
jq -e '.apps[] | select(.group == "exe:demoapp" and .activity == "Audio active")' <<< "$out" >/dev/null
kill -0 "$fresh" || fail 'audio app closed'
section 'windowless apps registered in a custom user data directory'
mkdir -p "$tmp/user-data/applications"
cp "$tmp/sleeper" "$tmp/bin/fixture-resident"
printf '[Desktop Entry]\nName=Fixture\nExec=fixture-resident\n' > "$tmp/user-data/applications/fixture.desktop"
start_app "$tmp/bin/fixture-resident"
resident=$LAST_PID
sleep .2
out=$(reaper reap --grace 0)
jq -e '.closed[] | select(.group == "desktop:fixture-resident" and .closed)' <<< "$out" >/dev/null
wait_gone "$resident" || fail 'idle user app survived cleanup'
kill -0 "$fresh" || fail 'audio app closed during cleanup'
echo 'Resident app reaper tests passed.'
