#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Audio Routing Helper
# =============================================================================
#  PipeWire's node graph (used directly by services/AudioService.qml) does not
#  say which jack is in use or which Bluetooth profiles a device offers. This
#  helper reads those through pactl (pipewire-pulse) and switches profiles.
#
#  Protocol:
#    state
#      -> sink<TAB>name<TAB>port label<TAB>headphones(0|1)
#         card<TAB>address<TAB>headset available(0|1)<TAB>headset active(0|1)
#         One line per sink and per Bluetooth card, then a final "end"
#         line. Without pactl/jq only "end" (nothing to report). A failed
#         query exits nonzero without "end", so the caller keeps its last state.
#    profile <address> headset|hifi
#      -> switches a Bluetooth card to its best call (microphone) profile or
#         its best music profile. Exit 3: the device has no such profile;
#         exit 4: no Bluetooth card for that address; exit 5: pactl missing.
# =============================================================================
set -euo pipefail

if [[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]]; then
    # shellcheck source=scripts/lib-common.sh
    source "${BASH_SOURCE[0]%/*}/lib-common.sh"
else
    # shellcheck source=scripts/lib-common.sh
    source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
fi


# Card profiles are an object keyed by name in pactl's JSON; accept arrays too.
# "available" is a boolean in current pactl and "yes"/"no" in older ones.
# shellcheck disable=SC2016 # jq variables are evaluated by jq.
profiles_jq='(.profiles // {}) | if type == "object"
    then to_entries | map(.value + {name: .key}) else . end
    | map(select(.available as $a | $a != false and $a != "no" and $a != "false"))'

case "${1:-}" in
    state)
        if ! have pactl || ! have jq; then echo end; exit 0; fi
        sinks=$(pactl -f json list sinks 2>/dev/null) || exit 1
        cards=$(pactl -f json list cards 2>/dev/null) || exit 1
        exec jq -rs "
            if length != 2 or any(.[]; type != \"array\") then error(\"invalid routing data\")
            else .[0] as \$sinks | .[1] as \$cards
                | (\$sinks[] | . as \$s
                    | ([.ports[]? | select(.name == \$s.active_port)][0] // {}) as \$p
                    | (((\$p.name // \"\") + \" \" + (\$p.type // \"\")) | test(\"head(phone|set)\"; \"i\")
                        and (\$p.availability // \"\") != \"not available\") as \$hp
                    | [\"sink\", \$s.name, (\$p.description // \"\"), (if \$hp then 1 else 0 end)]
                    | @tsv),
                  (\$cards[] | select(.name | startswith(\"bluez_card.\"))
                    | (.name | ltrimstr(\"bluez_card.\") | gsub(\"_\"; \":\")) as \$addr
                    | [$profiles_jq | .[] | select(.name | startswith(\"headset-head-unit\"))] as \$hs
                    | [\"card\", \$addr, (if (\$hs | length) > 0 then 1 else 0 end),
                        (if (.active_profile // \"\" | startswith(\"headset-head-unit\")) then 1 else 0 end)]
                    | @tsv),
                  \"end\"
            end" <<<"$sinks"$'\n'"$cards" 2>/dev/null
        ;;
    profile)
        address="${2:-}" mode="${3:-}"
        [[ $address =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || { echo "bad address" >&2; exit 2; }
        [[ $mode == headset || $mode == hifi ]] || { echo "bad mode" >&2; exit 2; }
        have pactl && have jq || exit 5
        upper=${address^^}
        card="bluez_card.${upper//:/_}"
        if [[ $mode == headset ]]; then
            filter='select(.name | startswith("headset-head-unit"))'
        else
            filter='select(.name | startswith("a2dp"))'
        fi
        best=$(pactl -f json list cards 2>/dev/null | jq -r --arg card "$card" "
            [.[]? | select(.name == \$card)] as \$c
            | if (\$c | length) == 0 then \"NO_CARD\" else
                ([\$c[0] | $profiles_jq | .[] | $filter]
                 | sort_by(.priority // 0) | last | .name // \"NONE\") end")
        case "$best" in
            NO_CARD) exit 4 ;;
            NONE|"") exit 3 ;;
        esac
        pactl set-card-profile "$card" "$best"
        ;;
    *)
        echo "usage: audioctl.sh state | profile <address> headset|hifi" >&2
        exit 2
        ;;
esac
