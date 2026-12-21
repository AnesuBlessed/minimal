#!/usr/bin/env bash
# self-check.sh — check the recent fixes on this machine in one go.
#
#   bash ~/minimal/scripts/self-check.sh --passive  # health checks only
#   bash ~/minimal/scripts/self-check.sh            # include live tests and timings
#   QUICK=1 bash ~/minimal/scripts/self-check.sh    # skip only the timings
#
# Active tests send a notification, copy a temporary wallpaper, take
# screenshots and record short clips including system audio. The timing pass
# opens and closes the launcher, clipboard and wallpaper picker.
set -uo pipefail
passive=false
case "${1:-}" in
    --passive) passive=true ;;
    -h|--help) sed -n '4,10p' "$0" | sed 's/^# *//'; exit 0 ;;
    "") ;;
    *) echo 'Usage: self-check.sh [--passive]' >&2; exit 2 ;;
esac

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
STATE="$(state_home)/minimal"
CACHE="$(cache_home)"
RUNTIME="${XDG_RUNTIME_DIR:-}"
passed=0 failed=0 notes=0

pass() { printf '  \033[32mPASS\033[0m  %s\n' "$1"; passed=$((passed + 1)); }
fail() { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; failed=$((failed + 1)); }
note() { printf '  \033[33mNOTE\033[0m  %s\n' "$1"; notes=$((notes + 1)); }

if [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || ! have hyprctl; then
    echo 'self-check: run this inside your Hyprland session' >&2
    exit 2
fi

printf 'Minimal self-check: %s\n' "$(git -C "$ROOT_DIR" log -1 --format='%h %s' 2>/dev/null || echo unknown)"

printf '\nWallpaper daemon\n'
daemon=$(pgrep -ax awww-daemon || pgrep -ax swww-daemon || true)
if [[ -z $daemon ]]; then
    fail 'no wallpaper daemon is running'
elif [[ $daemon == *--quiet* ]]; then
    pass 'daemon runs in quiet mode'
else
    fail "daemon runs without --quiet (started before the update? log out and in): $daemon"
fi
log="$STATE/wallpaper-daemon.log"
if [[ -f $log ]]; then
    noise=$(awk '/^--- daemon started/ { n = 0; next } /\[(INFO|WARN|DEBUG)\]/ { n++ } END { print n + 0 }' "$log")
    if [[ $noise == 0 ]]; then
        pass 'daemon log has no INFO/WARN noise since the last start'
    else
        fail "daemon log has $noise INFO/WARN lines since the last start"
    fi
else
    note "no daemon log yet ($log)"
fi
if have coredumpctl; then
    # A past login's failures are useful history, but cannot tell us whether
    # a newly started session has crashed. Fall back to boot outside logind.
    started=""
    if [[ -n ${XDG_SESSION_ID:-} ]] && have loginctl; then
        started=$(loginctl show-session "$XDG_SESSION_ID" -p Timestamp --value 2>/dev/null) || started=""
    fi
    boot=$(date -d "$(uptime -s)" +%s)
    login=$boot
    if [[ -n $started ]]; then
        login=$(date -d "$started" +%s 2>/dev/null) || login=$boot
    fi
    updated=$(stat -c %Y "$ROOT_DIR/.git/logs/HEAD" 2>/dev/null || echo "$boot")
    since=$((login > updated ? login : updated))
    since_text=$(date -d "@$since" '+%H:%M %d %b')
    daemon_crashes() {
        coredumpctl list awww-daemon hypridle "COREDUMP_UID=$UID" "$@" --no-pager --no-legend 2>/dev/null \
            | awk 'NF { n++; k = split($(NF - 1), exe, "/"); last = $2 " " $3 " " exe[k] }
                   END { if (n) print n " (last " last ")" }'
    }
    recent=$(daemon_crashes --since="@$since")
    if [[ -n $recent ]]; then
        fail "awww-daemon or hypridle crashed since $since_text: $recent"
    else
        pass "no awww-daemon or hypridle crash since $since_text"
    fi
    if (( updated < since )); then
        earlier=$(daemon_crashes --since="@$updated" --until="@$((since - 1))")
        if [[ -n $earlier ]]; then
            note "earlier logins since checkout changed: $earlier"
        fi
    fi
fi

printf '\nSession daemons\n'
idle_daemons=$(pgrep -x hypridle | wc -l)
if (( idle_daemons == 0 )); then
    fail 'hypridle is not running: no idle lock, screen-off or sleep'
elif (( idle_daemons == 1 )); then
    pass 'one idle daemon is running'
else
    fail "$idle_daemons idle daemons are running: idle lock and sleep would fire more than once"
fi

printf '\nNotifications\n'
notifications_owned() {
    have busctl || return 1
    local reply
    reply=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus NameHasOwner s org.freedesktop.Notifications 2>/dev/null) || return 1
    [[ $reply == *'b true'* ]]
}
# The shell takes the notification service only once it has loaded, which on
# a slow CPU is several seconds after a restart (minimal-update restarts it).
# While a shell process exists, give it up to 20 s before calling it missing.
notify_ok=false
if notifications_owned; then
    notify_ok=true
elif pgrep -x quickshell >/dev/null 2>&1 || pgrep -x qs >/dev/null 2>&1; then
    for ((i = 0; i < 100; i++)); do
        sleep 0.2
        if notifications_owned; then notify_ok=true; break; fi
        pgrep -x quickshell >/dev/null 2>&1 || pgrep -x qs >/dev/null 2>&1 || break
    done
fi
if $notify_ok; then
    pass 'the shell owns the notification service'
    if ! $passive && have notify-send; then
        notify-send -a Minimal 'Self-check' 'This card should also be listed under Alerts' \
            >/dev/null 2>&1 && note 'sent a test notification: check that it is under Alerts'
    fi
else
    if pgrep -x quickshell >/dev/null 2>&1 || pgrep -x qs >/dev/null 2>&1; then
        fail 'the shell is running but has not taken the notification service after 20 s'
        # Usually the configuration failed to load (Quickshell keeps running
        # and loads no shell at all): show why.
        if have quickshell; then
            reasons=$(timeout 5 quickshell log -p "$ROOT_DIR" -t 400 --no-color 2>/dev/null \
                | grep -E 'ERROR|Failed to load|failed to load|is not a type|Illegal|unavailable' \
                | tail -n 6 || true)
            if [[ -n $reasons ]]; then
                note 'the shell log says:'
                while IFS= read -r line; do printf '        %s\n' "$line"; done <<< "$reasons"
            fi
        fi
    else
        fail 'the shell is not running: start it with  setsid -f bash ~/minimal/scripts/shell-run.sh'
    fi
fi

printf '\nBlur and see-through surfaces\n'
blur=$(hyprctl -j getoption decoration:blur:enabled 2>/dev/null \
    | grep -oE '"(int|bool)": *(true|false|[01])' | grep -oE '(true|false|[01])$' || true)
marker=false
[[ -n $RUNTIME && -e $RUNTIME/minimal-blur-off ]] && marker=true
case $blur in
    1|true)
        pass 'Hyprland blur is on (frosted glass)'
        if [[ $marker == false ]]; then pass 'blur marker matches the compositor'
        else fail 'blur is on but the "blur off" marker is still set'; fi
        ;;
    0|false)
        note 'Hyprland blur is off (battery saver or weak-GPU profile)'
        if [[ $marker == true ]]; then pass 'surfaces, launcher and clipboard are near-opaque meanwhile'
        else fail 'blur is off but the shell has not switched surfaces to opaque'; fi
        ;;
    *) fail 'could not read decoration:blur:enabled' ;;
esac

printf '\nApp launcher\n'
if grep -q 'drun-use-desktop-cache: *true' "$ROOT_DIR/rofi/launcher.rasi"; then
    pass 'Rofi fallback has desktop caching enabled'
else
    fail 'launcher desktop cache is off'
fi
if [[ -n $RUNTIME && -S $RUNTIME/minimal-launcher.sock ]]; then
    pass 'app launcher is available in the shell'
elif [[ -f $CACHE/rofi-drun-desktop.cache ]]; then
    pass "desktop cache exists ($(date -r "$CACHE/rofi-drun-desktop.cache" '+%H:%M %d %b'))"
else
    note 'no desktop cache yet: open the launcher once (Super+A) to build it'
fi

printf '\nLogin screen\n'
video=/var/lib/minimal/login-background.mp4
if [[ ! -s $video ]]; then
    note 'no login video published (the greeter shows its still image)'
elif have ffprobe; then
    info=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,r_frame_rate:format_tags=comment \
        -of default=nw=1 -- "$video" 2>/dev/null | tr '\n' ' ')
    if [[ $info == *minimal-fit=* ]]; then
        pass "login video is sized for this screen (${info% })"
    else
        fail "login video is not fitted yet (${info% }); run minimal-update"
    fi
fi
# /usr/lib64 is a symlink to /usr/lib on Arch: list each driver once.
vaapi=$(find /usr/lib/dri /usr/lib64/dri -maxdepth 1 -name '*_drv_video.so' -printf '%f\n' 2>/dev/null \
    | sort -u | tr '\n' ' ' || true)
# Intel needs the driver for its generation (the installer's own rule):
# iHD for Broadwell and newer, i965 for Haswell and older. The rule lives in
# scripts/installer-packages.sh, which only defines functions and changes
# nothing, so call the same function install.sh uses instead of copying it.
intel_driver=""
if have lspci; then
    # shellcheck source=scripts/installer-packages.sh
    [[ -r "$ROOT_DIR/scripts/installer-packages.sh" ]] \
        && source "$ROOT_DIR/scripts/installer-packages.sh"
    if declare -F minimal_intel_video_driver >/dev/null; then
        intel_driver=$(minimal_intel_video_driver "$(lspci -nn 2>/dev/null)")
    fi
fi
case $intel_driver in
    libva-intel-driver) intel_file=i965_drv_video.so ;;
    intel-media-driver) intel_file=iHD_drv_video.so ;;
    *) intel_file="" ;;
esac
if [[ -n $intel_file && " $vaapi" != *" $intel_file "* ]]; then
    note "this Intel GPU needs $intel_driver for hardware video decoding: the login video is decoded on the CPU (run minimal-update)"
elif [[ -n $vaapi ]]; then
    pass "hardware video decoding available${intel_file:+ ($intel_file for this Intel GPU)}"
else
    note 'no VA-API driver: the login video is decoded on the CPU'
fi

printf '\nPower modes and battery history\n'
profiles=$(bash "$ROOT_DIR/scripts/power-profiles.sh" status 2>/dev/null)
field() { sed -n "s/^$1=//p" <<< "$profiles"; }
if [[ $(field service) != yes ]]; then
    fail "no power mode service answers: $(field reason)"
elif [[ ,$(field profiles), == *,performance,* ]]; then
    pass "power modes from $(field backend): $(field profiles) (driver: $(field driver))"
else
    fail "Performance is not offered: $(field reason) [backend $(field backend), drivers '$(field driver)', profiles $(field profiles)]"
fi
if grep -qsx Battery /sys/class/power_supply/*/type; then
    readings=$(bash "$ROOT_DIR/scripts/battery-history.sh" 2>/dev/null | grep -vc $'\tunknown$')
    if (( readings > 0 )); then
        pass "battery history: $readings readings from UPower"
    else
        fail 'UPower returns no battery history (is upower running?)'
    fi
    care=$(bash "$ROOT_DIR/scripts/battery-care.sh" status 2>/dev/null)
    care_field() { sed -n "s/^$1=//p" <<< "$care"; }
    if [[ $(care_field supported) == yes && -z $(care_field reason) ]]; then
        pass "battery charge limit: $(care_field limit) (TLP plugin $(care_field plugin); choices $(care_field options))"
    else
        note "battery charge limit: $(care_field reason)"
    fi
else
    note 'no battery: the Battery tab is the Power page'
fi

printf '\nNew wallpapers\n'
if pgrep -f 'minimal-native wallpaper library-watch' >/dev/null; then
    pass 'library watcher is running'
    if ! $passive; then
        library=""
        [[ -d $HOME/Pictures/Wallpapers && -w $HOME/Pictures/Wallpapers ]] && library=$HOME/Pictures/Wallpapers
        sample=$(find "$library" "$ROOT_DIR/wallpapers" -maxdepth 2 -type f \
            \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) 2>/dev/null | head -n 1)
        if [[ -n $library && -n $sample ]]; then
            ext=${sample##*.}
            name="minimal-self-check-$$"
            start=$(date +%s%N)
            cp -- "$sample" "$library/.$name.$ext.part" && mv -- "$library/.$name.$ext.part" "$library/$name.$ext"
            thumb=""
            for _ in $(seq 1 60); do
                thumb=$(find "$CACHE/minimal/thumbs" -maxdepth 1 -name "*$name*" 2>/dev/null | head -n 1)
                [[ -n $thumb ]] && break
                sleep 0.1
            done
            if [[ -n $thumb ]]; then
                pass "a new picture was ready for the picker in $(( ($(date +%s%N) - start) / 1000000 )) ms"
            else
                fail 'a new picture got no picker thumbnail within 6 s'
            fi
            rm -f -- "$library/$name.$ext"
            sleep 1.2   # let the watcher drop it from the index
            find "$CACHE/minimal/thumbs" -maxdepth 1 -name "*$name*" -delete 2>/dev/null
        else
            note 'no writable wallpaper folder with a picture to copy; skipped the live test'
        fi
    fi
else
    fail 'library watcher is not running (restart the shell or log out and in)'
fi

printf '\nSound\n'
while IFS= read -r line; do
    case $line in
        OK\ *) pass "${line#OK }" ;;
        FAIL\ *) fail "${line#FAIL }" ;;
        NOTE\ *) note "${line#NOTE }" ;;
    esac
done < <(bash "$ROOT_DIR/scripts/audio-setup.sh" check 2>&1; sh "$ROOT_DIR/scripts/sound.sh" --check 2>&1)

printf '\nLock and sleep\n'
while IFS= read -r line; do
    case $line in
        OK\ *) pass "${line#OK }" ;;
        FAIL\ *) fail "${line#FAIL }" ;;
        NOTE\ *) note "${line#NOTE }" ;;
    esac
done < <(bash "$ROOT_DIR/scripts/awayctl.sh" check 2>&1)

# Disk, package cache, clock, memory guard, keyring/Secret Service, desktop
# portals, the apps behind every "Open" button, and session helpers.
printf '\nEveryday care\n'
while IFS= read -r line; do
    case $line in
        OK\ *) pass "${line#OK }" ;;
        FAIL\ *) fail "${line#FAIL }" ;;
        NOTE\ *) note "${line#NOTE }" ;;
    esac
done < <(bash "$ROOT_DIR/scripts/system-care.sh" check 2>&1; bash "$ROOT_DIR/scripts/default-apps.sh" check 2>&1)
if pgrep -f 'scripts/shell-run\.sh' >/dev/null 2>&1; then
    pass 'the shell comes back by itself if it stops'
else
    note 'the shell restarts itself after a crash from the next login (or minimal-update)'
fi
if pgrep -f "minimal-native usbd" >/dev/null 2>&1; then
    pass 'USB drives mount on plug-in, with an Open/Eject card'
elif [[ ! -x $ROOT_DIR/build/minimal-native ]]; then
    fail 'USB drives do not mount on plug-in: build/minimal-native is missing (run minimal-update)'
else
    note 'USB drives mount on plug-in from the next login'
fi
# The session helpers run as systemd user services (session-services.sh).
while IFS= read -r line; do
    case $line in
        OK\ *) pass "${line#OK }" ;;
        FAIL\ *) fail "${line#FAIL }" ;;
        NOTE\ *) note "${line#NOTE }" ;;
    esac
done < <(bash "$ROOT_DIR/scripts/session-services.sh" status 2>/dev/null)
# polkitd takes one agent per session: another one running beside ours
# gets every password prompt (or ours never registers).
other_polkit=$(pgrep -l -x 'hyprpolkitagent|polkit-kde-auth|polkit-gnome-au|lxpolkit|mate-polkit' 2>/dev/null \
    | awk '{ print $2 }' | sort -u | paste -sd, -) || true
if pgrep -f "minimal-native polkit" >/dev/null 2>&1 && [[ -n $other_polkit ]]; then
    fail "password prompts (polkit) may go to another agent ($other_polkit); it stops at the next login"
elif pgrep -f "minimal-native polkit" >/dev/null 2>&1; then
    pass 'password prompts (polkit) appear in the shell'
elif [[ ! -x $ROOT_DIR/build/minimal-native ]]; then
    fail 'password prompts (polkit) use the fallback agent: build/minimal-native is missing (run minimal-update)'
else
    note 'password prompts (polkit) move into the shell from the next login'
fi
if command -v hyprsunset >/dev/null 2>&1; then
    pass 'night light available (Control Center chip, Settings > Displays)'
else
    fail 'night light unavailable: hyprsunset is missing (run minimal-update)'
fi

if ! $passive; then
    printf '\nScreen capture (temporary screenshots and three short recordings, including system audio)\n'
    while IFS= read -r line; do
        case $line in
            OK\ *) pass "${line#OK }" ;;
            FAIL\ *) fail "${line#FAIL }" ;;
            INFO\ *installed) ;;
            INFO\ *) note "${line#INFO }" ;;
        esac
    done < <(bash "$ROOT_DIR/scripts/capturectl.sh" doctor 2>&1)
fi
# The pickers list ~/Pictures/Wallpapers only.
# (Listed paths are resolved, so compare against the resolved folder.)
library_root=$(realpath -- "$HOME/Pictures/Wallpapers" 2>/dev/null || echo "$HOME/Pictures/Wallpapers")
outside=$("$ROOT_DIR/build/minimal-native" wallpaper list 2>/dev/null \
    | cut -f1 | grep -vF "$library_root/" | head -n 1)
if [[ -z $outside ]]; then pass 'the pickers list ~/Pictures/Wallpapers only'
else fail "the picker lists a file outside ~/Pictures/Wallpapers: $outside"; fi

if ! $passive && [[ -z ${QUICK:-} ]]; then
    printf '\nLaunch timings (opens and closes each surface)\n'
    RUNS=${RUNS:-3} bash "$ROOT_DIR/scripts/bench.sh" latency || fail 'timing pass failed'
fi

printf '\n%d passed, %d failed, %d notes\n' "$passed" "$failed" "$notes"
printf 'By hand: copy something from Super+V: a "Clipboard" card should pop up and stay under Alerts.\n'
[[ $failed == 0 ]]
