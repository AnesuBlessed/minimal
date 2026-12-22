#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — resident app reaper
# =============================================================================
#  Desktop apps such as Steam and LM Studio keep a background client alive
#  after their last window closes (tray icon, helper server, renderer). This
#  helper finds those process groups, waits a grace period and closes them.
#
#  Commands (consumed by services/AppLifecycleService.qml):
#    list [--grace MIN]        JSON snapshot of resident groups; no killing
#    reap [--grace MIN]        same snapshot, then close groups past grace
#    terminate <group>         close one group now, unless it has a window
#
#  Safety:
#    * nothing is touched unless `hyprctl clients` answers;
#    * if any window does not expose a PID (some X11 clients), reaping waits;
#    * session-critical processes and systemd user services are protected;
#    * an app running inside a terminal (a windowed ancestor) is protected;
#    * a group is only closed when none of its processes has a window;
#    * the window list is fetched again immediately before every kill.
#
#  Groups are stable identities: AppImage mount, install directory, desktop
#  entry name, or Steam/LM Studio. The grace timer is keyed by that identity,
#  so a helper process restarting does not reset it.
# =============================================================================
set -uo pipefail

ROOT=$(cd -- "${BASH_SOURCE[0]%/*}/.." && pwd -P)
# shellcheck source=scripts/lib-common.sh
source "$ROOT/scripts/lib-common.sh"

RUNTIME_DIR=${XDG_RUNTIME_DIR:-/tmp}
STATE_DIR="$RUNTIME_DIR/minimal"
STATE_FILE="$STATE_DIR/app-reaper-state"
LOCK_FILE="$STATE_DIR/app-reaper.lock"
PAUSE_FILE="$STATE_DIR/app-reaper-paused"
DEFAULT_GRACE=10
# An app gets a minute to produce its first window before it can be counted.
MIN_AGE=${MINIMAL_APP_MIN_AGE:-60}
# Read a file into the variable named by $1 without forking. Returns non-zero
# when it cannot be opened.
read_file_into() { # varname path
    local _fd
    # The group redirect keeps `exec`'s 2>/dev/null from leaking into the
    # shell's own stderr for the rest of the run.
    { exec {_fd}<"$2"; } 2>/dev/null || return 1
    IFS= read -r -d '' "$1" <&"$_fd" || true
    exec {_fd}<&-
    return 0
}

# Never even consider these as an app root. Descendants of a real app are
# still closed with it; this list keeps a session service or a tray utility
# from being mistaken for a closed app.
PROTECTED_NAMES="
systemd systemd-logind systemd-journald systemd-udevd dbus-daemon dbus-broker
dbus-broker-launch pipewire pipewire-pulse wireplumber pulseaudio rtkit-daemon
gnome-keyring-daemon gvfsd gvfsd-fuse gvfs-afc-volume-monitor
gvfs-gphoto2-volume-monitor gvfs-mtp-volume-monitor
gvfs-udisks2-volume-monitor gvfs-metadata xdg-desktop-portal
xdg-desktop-portal-gtk xdg-desktop-portal-hyprland xdg-document-portal
xdg-permission-store at-spi-bus-launcher at-spi2-registryd dconf-service
hyprland Hyprland Xwayland Xorg quickshell hypridle hyprlock hyprpaper
awww-daemon swww-daemon mpvpaper fdm syncthing nextcloud dropbox insync
opencode keepassxc keepass keepassx
kwalletd5 kwalletd6 swaync dunst mako fnott nm-applet blueman-applet
pasystray volumeicon cbatticon hyprsunset redshift gammastep wl-paste
cliphist udiskie udisksd snapperd
mpv vlc celluloid totem parole spotify elisa strawberry audacious
rhythmbox cmus mpd mpc obs obs-studio easyeffects
"

# Diagnostics go to stderr: stdout is the JSON contract with the shell.
log() {
    printf '%s\n' "$*" >&2
    have logger && logger -t minimal-app-reaper -- "$*" 2>/dev/null || true
}

usage() {
    cat >&2 <<'USAGE'
usage: resident-apps.sh list [--grace MIN]
       resident-apps.sh reap [--grace MIN]
       resident-apps.sh terminate <group>
USAGE
    exit 2
}

valid_uint() { [[ ${1:-} =~ ^[0-9]+$ ]]; }

# The executable path of a process without forking `readlink`: the first
# path-bearing line of /proc/<pid>/maps is the binary itself (the same target
# `readlink /proc/<pid>/exe` reports). Sets PROC_EXE_PATH rather than printing
# so scanning a process costs no subshell; falls back to readlink(1) only when
# no mapping has a path, which does not happen for real user processes.
proc_exe() { # path-to-proc-dir
    local line exe=""
    while IFS= read -r line; do
        exe=$line
        for _ in 1 2 3 4 5; do exe=${exe#*[[:space:]]}; done
        exe=${exe#"${exe%%[![:space:]]*}"}
        exe=${exe% (deleted)}
        [[ $exe == /* ]] && break
        exe=""
    done 2>/dev/null < "$1/maps"
    if [[ -z $exe ]]; then
        exe=$(readlink "$1/exe" 2>/dev/null) || exe=""
        exe=${exe% (deleted)}
    fi
    PROC_EXE_PATH=$exe
}

# --- process and window snapshots -------------------------------------------

declare -A PROC_PPID=() PROC_START=() PROC_COMM=() PROC_EXE=()
declare -A PROC_CMD=() PROC_RSS=() PROC_CGROUP=()
declare -A DESKTOP_EXE=() DESKTOP_NAME=()
declare -A GROUP_PIDS=() GROUP_RSS=() GROUP_START=() GROUP_ACTIVE=()
declare -A LAST_START=() LAST_IO=() GROUP_IO=() HOLD=() AUDIO_PIDS=()
declare -A GROUP_PROTECTED=() EFFECTIVE=() WINDOW_SET=() SINCE=()
WINDOWS_AVAILABLE=0
WINDOWS_UNMAPPED=0
WINDOW_PIDS=()

load_desktop_index() {
    local dir file line base word words dirs=() search
    dirs+=("$HOME/.local/share/applications")
    IFS=: read -r -a search <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    for dir in "${search[@]}"; do dirs+=("$dir/applications"); done
    for dir in "${dirs[@]}"; do
        [[ -d $dir ]] || continue
        for file in "$dir"/*.desktop; do
            [[ -f $file ]] || continue
            local name="" exec_line=""
            # Read the file once in bash instead of forking sed twice per
            # entry; desktop entries are re-read on every scan.
            while IFS= read -r line; do
                case $line in
                    Exec=*) [[ -n $exec_line ]] || exec_line=${line#Exec=} ;;
                    Name=*) [[ -n $name ]] || name=${line#Name=} ;;
                esac
                # Later translations and desktop actions cannot change either value.
                [[ -n $name && -n $exec_line ]] && break
            done < "$file"
            line=$exec_line
            [[ -n $line ]] || continue
            read -r -a words <<< "$line"
            local index=0
            [[ ${words[0]:-} == flatpak ]] && index=2
            for (( ; index < ${#words[@]}; index++ )); do
                word=${words[$index]//[\"\']/}
                [[ -z $word || $word == %* || $word == *=* ]] && continue
                base=${word##*/}
                case $base in
                    env|sh|bash|flatpak|systemd-run|gtk-launch|gio) continue ;;
                esac
                DESKTOP_EXE[$base]=1
                [[ -n $name ]] && DESKTOP_NAME[$base]=$name
                break
            done
        done
    done
}

scan_processes() {
    local dir pid line rest rss_pages cgroup cmd fields=() args=()
    HZ=$(getconf CLK_TCK 2>/dev/null || echo 100)
    PAGE_KB=$(($(getconf PAGESIZE 2>/dev/null || echo 4096) / 1024))
    # Apps may inherit the shell's service cgroup. Only a separate service is protected.
    SELF_CGROUP=""
    read_file_into SELF_CGROUP "/proc/$$/cgroup" || SELF_CGROUP=""
    PROC_PPID=(); PROC_START=(); PROC_COMM=(); PROC_EXE=()
    PROC_CMD=(); PROC_RSS=(); PROC_CGROUP=()
    # /proc/uptime is read once here so process ages need no `date` fork.
    read -r UPTIME _ 2>/dev/null < /proc/uptime || UPTIME=0
    UPTIME=${UPTIME%.*}
    for dir in /proc/[0-9]*; do
        pid=${dir##*/}
        # /proc/<pid> is owned by the process UID; -O is a builtin, so this
        # does not fork `stat` once per process on a two-core machine.
        [[ -O $dir ]] || continue
        line=$(<"$dir/stat") || continue
        rest=${line##*) }
        read -r -a fields <<< "$rest"
        [[ ${fields[0]:-} != Z && ${fields[0]:-} != X && -n ${fields[19]:-} ]] || continue
        PROC_PPID[$pid]=${fields[1]:-0}
        PROC_START[$pid]=${fields[19]}
        local comm=""
        read -r comm 2>/dev/null < "$dir/comm" || comm=""
        PROC_COMM[$pid]=$comm
        proc_exe "$dir"
        PROC_EXE[$pid]=$PROC_EXE_PATH
        args=()
        mapfile -d '' -t args 2>/dev/null < "$dir/cmdline" || true
        cmd=${args[*]}
        PROC_CMD[$pid]=${cmd:0:2048}
        rss_pages=0
        read -r _ rss_pages _ 2>/dev/null < "$dir/statm" || true
        PROC_RSS[$pid]=$(( ${rss_pages:-0} * PAGE_KB ))
        cgroup=""
        read_file_into cgroup "$dir/cgroup" && PROC_CGROUP[$pid]=$cgroup
    done
}

# Normalize any window with an unavailable or invalid PID to 0. Both
# snapshots use the same conservative definition of an unknown window.
window_pids() {
    local raw
    [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && have hyprctl || return 1
    raw=$(hyprctl clients -j 2>/dev/null) || return 1
    jq -sr '
        if length == 1 and (.[0] | type) == "array" then
            .[0][] | (if type == "object" then .pid else null end)
            | if type == "number" and . > 0 and . <= 2147483647 and floor == .
                then . else 0 end
        else error("invalid window list") end' <<<"$raw" 2>/dev/null
}

fetch_windows() {
    local pids pid
    WINDOW_PIDS=(); WINDOW_SET=(); WINDOWS_AVAILABLE=0; WINDOWS_UNMAPPED=0
    pids=$(window_pids) || return 0
    while IFS= read -r pid; do
        [[ -n $pid ]] || continue
        if [[ $pid == 0 ]]; then
            WINDOWS_UNMAPPED=1
            continue
        fi
        WINDOW_PIDS+=("$pid")
        WINDOW_SET[$pid]=1
    done <<<"$pids"
    WINDOWS_AVAILABLE=1
}

# --- classification ----------------------------------------------------------

app_like() {
    local pid=$1 exe=${PROC_EXE[$1]:-} cmd=${PROC_CMD[$1]:-} comm=${PROC_COMM[$1]:-}
    local token base
    [[ -n $exe ]] || return 1
    case $exe in
        /tmp/.mount_*|/var/lib/flatpak/*|"$HOME"/.local/share/flatpak/*|\
        "$HOME"/Applications/*|"$HOME"/AppImages/*|"$HOME"/.local/opt/*|\
        "$HOME"/.steam/*|"$HOME"/.local/share/Steam/*|"$HOME"/.lmstudio/*)
            return 0 ;;
    esac
    # Arguments may be arbitrary file names, including another app’s name.
    for token in "$comm" "$exe" "${cmd%% *}"; do
        base=${token##*/}
        [[ -n $base && -n ${DESKTOP_EXE[$base]:-} ]] && return 0
    done
    return 1
}

group_key() {
    local pid=$1 exe=${PROC_EXE[$1]:-} cmd=${PROC_CMD[$1]:-} comm=${PROC_COMM[$1]:-}
    local rest base token
    # LM Studio's AppImage is named `bionic` and its workers live in
    # ~/.lmstudio; name the package the way its window does.
    case "$exe ${cmd%% *} $comm" in
        *bionic*|*lmstudio*|*"LM Studio"*)
            REPLY=lmstudio; return ;;
        */.steam/*|*/Steam/*|*steamapps*|*steamwebhelper*|*'/steam'*)
            REPLY=steam; return ;;
    esac
    if [[ $exe == /tmp/.mount_* ]]; then
        rest=${exe#/tmp/}
        REPLY="appimage:${rest%%/*}"
        return
    fi
    if [[ $exe =~ /flatpak/([^/]+)/ ]]; then
        REPLY="flatpak:${BASH_REMATCH[1]}"
        return
    fi
    for token in "$comm" "$exe" "${cmd%% *}"; do
        base=${token##*/}
        if [[ -n $base && -n ${DESKTOP_EXE[$base]:-} ]]; then
            REPLY="desktop:$base"
            return
        fi
    done
    REPLY="exe:${exe##*/}"
}

display_name() {
    local group=$1 pid=$2 name=""
    case $group in
        steam) name="Steam" ;;
        lmstudio) name="LM Studio" ;;
        appimage:*)
            name=${PROC_COMM[$pid]:-}
            ;;
        desktop:*)
            local base=${group#desktop:}
            name=${DESKTOP_NAME[$base]:-$base}
            ;;
        exe:*) name=${group#exe:} ;;
        flatpak:*) name=${group#flatpak:} ;;
    esac
    name=${name//[-_.]/ }
    REPLY=${name:-$group}
}

protected_name() {
    local name=$1 candidate
    [[ $name == minimal-* ]] && return 0
    for candidate in $PROTECTED_NAMES; do
        [[ $name == "$candidate" ]] && return 0
    done
    return 1
}

ancestor_has_window() {
    local pid=$1 parent guard=0
    parent=${PROC_PPID[$pid]:-0}
    while (( parent > 1 && guard++ < 48 )); do
        [[ -n ${WINDOW_SET[$parent]:-} ]] && return 0
        parent=${PROC_PPID[$parent]:-0}
    done
    return 1
}

build_groups() {
    local pid group parent guard
    GROUP_PIDS=(); GROUP_RSS=(); GROUP_START=(); GROUP_ACTIVE=()
    GROUP_PROTECTED=(); EFFECTIVE=()

    # Only the top of an app tree owns the identity. An Electron helper or a
    # Steam game is app-like too, but it must join its launcher's group rather
    # than become a separate candidate.
    for pid in "${!PROC_PPID[@]}"; do
        if app_like "$pid" && ! app_like "${PROC_PPID[$pid]:-0}"; then
            group_key "$pid"
            EFFECTIVE[$pid]=$REPLY
        fi
    done
    # Everything else inherits the identity of the nearest app ancestor.
    for pid in "${!PROC_PPID[@]}"; do
        [[ -n ${EFFECTIVE[$pid]:-} ]] && continue
        parent=${PROC_PPID[$pid]:-0}
        guard=0
        while (( parent > 1 && guard++ < 48 )); do
            if [[ -n ${EFFECTIVE[$parent]:-} ]]; then
                EFFECTIVE[$pid]=${EFFECTIVE[$parent]}
                break
            fi
            parent=${PROC_PPID[$parent]:-0}
        done
    done

    for pid in "${!EFFECTIVE[@]}"; do
        group=${EFFECTIVE[$pid]}
        GROUP_PIDS[$group]+=" $pid"
        GROUP_RSS[$group]=$(( ${GROUP_RSS[$group]:-0} + ${PROC_RSS[$pid]:-0} ))
        if [[ -z ${GROUP_START[$group]:-} ]] \
            || (( ${PROC_START[$pid]:-0} < GROUP_START[$group] )); then
            GROUP_START[$group]=${PROC_START[$pid]:-0}
        fi
        if [[ -n ${WINDOW_SET[$pid]:-} ]] || ancestor_has_window "$pid"; then
            GROUP_ACTIVE[$group]=1
        fi
    done

    # A group built around a supervised service or a protected root is never
    # a candidate. Only the root's name counts, so an Electron helper called
    # `node` inside Bionic does not make Bionic look protected.
    for group in "${!GROUP_PIDS[@]}"; do
        local root="" members=${GROUP_PIDS[$group]}
        for pid in $members; do
            parent=${PROC_PPID[$pid]:-1}
            if ! app_like "$parent"; then
                root=$pid
                break
            fi
        done
        [[ -n $root ]] || continue
        if protected_name "${PROC_COMM[$root]:-}"; then
            GROUP_PROTECTED[$group]=1
            continue
        fi
        for pid in $members; do
            local cgroup=${PROC_CGROUP[$pid]:-}
            if [[ $cgroup == *.service* ]] \
                && { [[ -z $SELF_CGROUP ]] || [[ $cgroup != "$SELF_CGROUP" ]]; }; then
                GROUP_PROTECTED[$group]=1
                break
            fi
        done
    done
}

# --- grace state -------------------------------------------------------------

load_state() {
    local group since start bytes
    SINCE=()
    [[ -f $STATE_FILE ]] || return 0
    while IFS=$'\t' read -r group since start bytes; do
        if [[ -z $group ]] || ! valid_uint "$since" || ! valid_uint "$start" || ! valid_uint "$bytes"; then
            continue
        fi
        SINCE[$group]=$since
        LAST_START[$group]=$start
        LAST_IO[$group]=$bytes
    done < "$STATE_FILE"
}

save_state() { # groups passed as arguments
    local group tmp content="" existing=""
    (( $# == 0 )) && [[ ! -f $STATE_FILE ]] && return 0
    for group in "$@"; do
        printf -v content '%s%s\t%s\t%s\t%s\n' "$content" "$group" "${SINCE[$group]:-0}" \
            "${GROUP_START[$group]}" "${GROUP_IO[$group]:-0}"
    done
    if [[ -f $STATE_FILE ]] && read_file_into existing "$STATE_FILE" \
        && [[ $existing == "$content" ]]; then
        return 0
    fi
    tmp=$(mktemp "$STATE_DIR/.app-reaper-state.XXXXXXXX") || return 1
    printf '%s' "$content" > "$tmp"
    mv -f -- "$tmp" "$STATE_FILE"
}

# --- termination -------------------------------------------------------------

process_alive() { # pid, starttime
    local pid=$1 start=$2 line rest fields=()
    [[ -r /proc/$pid/stat ]] || return 1
    line=$(<"/proc/$pid/stat") || return 1
    rest=${line##*) }
    read -r -a fields <<< "$rest"
    [[ ${fields[0]:-} != Z && ${fields[0]:-} != X && ${fields[19]:-} == "$start" ]]
}

group_has_window_now() {
    local group=$1 pids pid parent guard members
    members=" ${GROUP_PIDS[$group]:-} "
    [[ -n ${members// /} ]] || return 0
    pids=$(window_pids) || return 0
    while IFS= read -r pid; do
        [[ -n $pid ]] || continue
        [[ $pid == 0 ]] && return 0
        [[ $members == *" $pid "* ]] && return 0
        # A new window can belong to a helper spawned after our snapshot.
        [[ -n ${PROC_PPID[$pid]:-} ]] || return 0
        parent=${PROC_PPID[$pid]:-0}
        guard=0
        while (( parent > 1 && guard++ < 48 )); do
            [[ $members == *" $parent "* ]] && return 0
            parent=${PROC_PPID[$parent]:-0}
        done
    done <<<"$pids"
    return 1
}

terminate_group() {
    local group=$1 name=$2 pid start pids=() survivors=()
    local members=${GROUP_PIDS[$group]:-}
    [[ -n ${members// /} ]] || return 1
    for pid in $members; do
        start=${PROC_START[$pid]:-}
        process_alive "$pid" "$start" && pids+=("$pid")
    done
    (( ${#pids[@]} )) || return 0
    kill -TERM "${pids[@]}" 2>/dev/null || true
    for _ in {1..20}; do
        survivors=()
        for pid in "${pids[@]}"; do
            process_alive "$pid" "${PROC_START[$pid]}" && survivors+=("$pid")
        done
        (( ${#survivors[@]} == 0 )) && break
        sleep 0.1
    done
    if (( ${#survivors[@]} )); then
        # TERM can open a save prompt. Check the compositor and PID identities
        # again after the grace interval, before escalating to a forced close.
        if group_has_window_now "$group"; then
            log "kept $name: window state changed during shutdown"
            return 1
        fi
        for pid in "${survivors[@]}"; do
            if process_alive "$pid" "${PROC_START[$pid]}"; then
                kill -KILL "$pid" 2>/dev/null || true
            fi
        done
        for _ in {1..10}; do
            sleep 0.05
            survivors=()
            for pid in "${pids[@]}"; do
                process_alive "$pid" "${PROC_START[$pid]}" && survivors+=("$pid")
            done
            (( ${#survivors[@]} )) || break
        done
        if (( ${#survivors[@]} )); then
            log "could not close $name (${#survivors[@]} remaining)"
            return 1
        fi
    fi
    log "closed $name (${#pids[@]} process(es))"
    return 0
}

# Only query PipeWire when a windowless group actually needs checking. One
# snapshot covers both playback and capture, including browser subprocesses.
audio_state=unknown
read_audio() {
    local streams pid
    [[ $audio_state == unknown ]] || return 0
    audio_state=ready
    [[ -S $RUNTIME_DIR/pipewire-0 ]] || return 0
    if ! streams=$(timeout 2 pw-dump 2>/dev/null | jq -r '
        .[] | select(.type == "PipeWire:Interface:Node" and .info.state == "running")
        | .info.props | select(."media.class" == "Stream/Output/Audio" or
                                ."media.class" == "Stream/Input/Audio")
        | ."application.process.id" // empty'); then
        audio_state=unavailable
        return 0
    fi
    while read -r pid; do
        valid_uint "$pid" && AUDIO_PIDS[$pid]=1
    done <<< "$streams"
    return 0
}

# Compare cumulative physical I/O across scans, without polling or waking
# each process. A busy group gets a new grace period after transfers stop.
check_activity() {
    local group=$1 pid field value total=0 file modified
    read_audio
    for pid in ${GROUP_PIDS[$group]}; do
        if [[ -n ${AUDIO_PIDS[$pid]:-} ]]; then HOLD[$group]="Audio active"; fi
        [[ -r /proc/$pid/io ]] || continue
        while read -r field value; do
            case $field in
                read_bytes:|write_bytes:) (( total += value )) ;;
            esac
        done 2>/dev/null < "/proc/$pid/io"
    done
    GROUP_IO[$group]=$total
    if [[ ${LAST_START[$group]:-} != "${GROUP_START[$group]}" ]] || (( SINCE[$group] > now )); then
        SINCE[$group]=$now
    elif (( total - LAST_IO[$group] >= 1048576 )); then
        HOLD[$group]="Disk activity"
    fi
    if [[ $group == steam ]]; then
        for file in "$HOME/.steam/steam/logs/content_log.txt" "$HOME/.local/share/Steam/logs/content_log.txt"; do
            [[ -f $file ]] || continue
            modified=$(stat -Lc %Y -- "$file") || { HOLD[$group]="Checking downloads"; break; }
            if (( now - modified < 300 )); then
                HOLD[$group]="Recent Steam activity"
                break
            fi
        done
    fi
    [[ $audio_state != unavailable ]] || HOLD[$group]="Audio status unavailable"
    if (( WINDOWS_UNMAPPED )); then HOLD[$group]="Unidentified window"; fi
    if [[ -n ${HOLD[$group]:-} ]]; then SINCE[$group]=$now; fi
}

# --- main --------------------------------------------------------------------

command=${1:-list}
shift || true
case $command in
    list|reap|terminate) ;;
    *) usage ;;
esac
grace=$DEFAULT_GRACE
group_arg=""
if [[ $command == terminate ]]; then
    group_arg=${1:-}
    [[ -n $group_arg ]] || usage
    shift || true
fi
while (( $# )); do
    case $1 in
        --grace) (( $# >= 2 )) || usage; grace=$2; shift 2 ;;
        --grace=*) grace=${1#--grace=}; shift ;;
        *) usage ;;
    esac
done
valid_uint "$grace" || usage
# JSON and Bash arithmetic both need decimal input, including values like 08.
grace=${grace#"${grace%%[!0]*}"}
grace=${grace:-0}
have jq || { echo "resident-apps: jq is required" >&2; exit 1; }

fetch_windows
# No useful scan is possible without the compositor's window list.
if (( WINDOWS_AVAILABLE != 1 )); then
    exec jq -n '{ok:true, windows:false, reason:"window list unavailable",
        graceMinutes:0, apps:[], closed:[]}'
fi

if [[ ! -d $STATE_DIR ]]; then
    mkdir -p -- "$STATE_DIR" || exit 1
    chmod 700 "$STATE_DIR" 2>/dev/null || true
fi
if have flock; then
    exec 9>"$LOCK_FILE" || exit 1
    flock -n 9 || { printf 'Resident app scan is already running\n' >&2; exit 1; }
fi

load_desktop_index
scan_processes
build_groups

reap_enabled=1
if [[ ${MINIMAL_APP_REAPER:-} == off || -f $PAUSE_FILE ]]; then
    reap_enabled=0
fi
if (( WINDOWS_UNMAPPED )); then
    reap_enabled=0
fi

now=${EPOCHSECONDS:-$(date +%s)}
uptime=${UPTIME:-0}
load_state
resident_groups=()
app_lines=()
closed_lines=()

for group in "${!GROUP_PIDS[@]}"; do
    root=""
    for pid in ${GROUP_PIDS[$group]}; do
        parent=${PROC_PPID[$pid]:-1}
        if ! app_like "$parent"; then root=$pid; break; fi
    done
    display_name "$group" "${root:-0}"
    name=$REPLY

    # An explicit terminate gets an answer even when the app is refused:
    # protected, or still holding a window. Automatic reaping simply skips it.
    if [[ $command == terminate && $group == "$group_arg" ]]; then
        if [[ -n ${GROUP_PROTECTED[$group]:-} ]]; then
            log "kept $name: protected"
            closed_lines+=("$group"$'\t'"$name"$'\t'"0")
        elif [[ -n ${GROUP_ACTIVE[$group]:-} ]] || group_has_window_now "$group"; then
            log "kept $name: a window is open"
            closed_lines+=("$group"$'\t'"$name"$'\t'"0")
        elif terminate_group "$group" "$name"; then
            closed_lines+=("$group"$'\t'"$name"$'\t'"1")
            continue
        else
            closed_lines+=("$group"$'\t'"$name"$'\t'"0")
        fi
        # A window or protected group must never inherit an expired timer.
        if [[ -n ${GROUP_PROTECTED[$group]:-} || -n ${GROUP_ACTIVE[$group]:-} ]]; then
            continue
        fi
        SINCE[$group]=$now
        resident_seconds=0
        resident_groups+=("$group")
        rss_mb=$(( ${GROUP_RSS[$group]:-0} / 1024 ))
        app_lines+=("$group"$'\t'"$name"$'\t'"$rss_mb"$'\t'"$resident_seconds"$'\t'"${GROUP_PIDS[$group]# }"$'\t'"${HOLD[$group]:-}")
        continue
    fi

    [[ -n ${GROUP_PROTECTED[$group]:-} ]] && continue
    [[ -n ${GROUP_ACTIVE[$group]:-} ]] && continue
    age=$(( uptime - ${GROUP_START[$group]:-0} / HZ ))
    (( age >= MIN_AGE )) || continue
    check_activity "$group"
    resident_seconds=$(( now - SINCE[$group] ))
    rss_mb=$(( ${GROUP_RSS[$group]:-0} / 1024 ))
    if [[ $command == reap && $reap_enabled == 1 && -z ${HOLD[$group]:-} ]] \
        && (( resident_seconds >= grace * 60 )); then
        if group_has_window_now "$group"; then
            SINCE[$group]=$now
            resident_seconds=0
        elif terminate_group "$group" "$name"; then
            closed_lines+=("$group"$'\t'"$name"$'\t'"1")
            continue
        else
            HOLD[$group]="Close deferred"
            SINCE[$group]=$now
            resident_seconds=0
        fi
    fi
    resident_groups+=("$group")
    app_lines+=("$group"$'\t'"$name"$'\t'"$rss_mb"$'\t'"$resident_seconds"$'\t'"${GROUP_PIDS[$group]# }"$'\t'"${HOLD[$group]:-}")
done

save_state "${resident_groups[@]}"

app_text=""
closed_text=""
(( ${#app_lines[@]} )) && printf -v app_text '%s\n' "${app_lines[@]}"
(( ${#closed_lines[@]} )) && printf -v closed_text '%s\n' "${closed_lines[@]}"
exec jq -n --arg apps "$app_text" --arg closed "$closed_text" \
    --argjson grace "$grace" --argjson reap "$reap_enabled" '
    def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
    {ok:true, windows:true, reason:(if $reap == 0 then "reaping paused" else "" end),
     graceMinutes:$grace,
     apps: (rows($apps) | map(
         {group: .[0], name: .[1], rssMb: (.[2] | tonumber),
          residentSeconds: (.[3] | tonumber), activity: (.[5] // ""),
          pids: (.[4] | split(" ") | map(select(length > 0) | tonumber))})
         | sort_by(-.rssMb)),
     closed: (rows($closed) | map(
         {group: .[0], name: .[1], closed: (.[2] == "1")}))}'
