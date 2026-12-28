#!/usr/bin/env bash
# Real local Git repositories, fake compilers: no network or desktop changes.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state" PATH="$tmp/bin:$PATH"
mkdir -p "$HOME" "$tmp/bin" "$tmp/seed/scripts" "$tmp/seed/native" "$tmp/seed/picker"
printf '{"number_of_pictures":7}\n' > "$tmp/seed/picker/config.json"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_COMMITTER_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_EMAIL=test@example.invalid
cat > "$tmp/bin/gcc" <<'MOCK'
#!/usr/bin/env bash
[[ ${MOCK_FAIL_BUILD:-} != 1 ]] || exit 1
[[ ${0##*/} != c++ || ${MOCK_FAIL_IMAGES:-} != 1 ]] || exit 1
while [[ $# -gt 0 ]]; do if [[ $1 == -o ]]; then printf 'new c binary\n' > "$2"; exit; fi; shift; done
exit 1
MOCK
ln -s gcc "$tmp/bin/c++"
ln -s gcc "$tmp/bin/moc"
cat > "$tmp/bin/pkg-config" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    '--variable=libexecdir Qt6Core') printf '%s\n' "${0%/*}" ;;
    '--cflags Qt6Quick'|'--libs Qt6Quick') ;;
    *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/cargo" <<'MOCK'
#!/usr/bin/env bash
if [[ ${MOCK_PICKER_CHANGE:-0} == 1 ]]; then printf 'changed during build\n' > picker/config.json; fi
while [[ $# -gt 0 ]]; do if [[ $1 == --target-dir ]]; then mkdir -p "$2/release"; printf 'new rust binary\n' > "$2/release/minimal-native"; exit; fi; shift; done
exit 1
MOCK
chmod +x "$tmp/bin/"*
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/update.sh" "$ROOT/scripts/build-native.sh" "$tmp/seed/scripts/"
printf 'build/\n' > "$tmp/seed/.gitignore"
touch "$tmp/seed/native/Cargo.toml" "$tmp/seed/native/Cargo.lock" "$tmp/seed/native/build.rs"
touch "$tmp/seed/native/managed-images.cpp"
git -C "$tmp/seed" init -q -b main
git -C "$tmp/seed" add .; git -C "$tmp/seed" commit -qm initial
git clone -q --bare "$tmp/seed" "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$tmp/client"
git clone -q "$tmp/remote.git" "$tmp/author"
mkdir -p "$tmp/client/build" "$tmp/config"
printf 'original\n' > "$tmp/client/build/minimal-native"
printf 'old plugin\n' > "$tmp/client/build/libminimalimages.so"
printf 'personal\n' > "$tmp/config/untouched"
printf 'upstream\n' > "$tmp/author/new-feature"
git -C "$tmp/author" add .; git -C "$tmp/author" commit -qm update; git -C "$tmp/author" push -q
cd "$tmp/client"
old=$(git rev-parse HEAD)
scripts/update.sh --check > "$tmp/check"
grep -q 'Preview only' "$tmp/check"
[[ $(git rev-parse HEAD) == "$old" && $(cat build/minimal-native) == original ]]
printf 'local work\n' > local-untracked
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'dirty tree updated' >&2; exit 1; fi
rm local-untracked
printf 'local edit\n' >> .gitignore
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'modified tracked file updated' >&2; exit 1; fi
git checkout -- .gitignore
if scripts/update.sh --apply > /dev/null 2>&1; then echo 'unconfirmed update accepted' >&2; exit 1; fi
if MOCK_FAIL_BUILD=1 scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'failed build updated' >&2; exit 1; fi
if MOCK_FAIL_IMAGES=1 scripts/update.sh --apply --yes > /dev/null 2>&1; then fail 'failed Qt build updated'; fi
[[ $(git rev-parse HEAD) == "$old" && $(cat build/minimal-native) == original ]]
[[ $(cat build/libminimalimages.so) == 'old plugin' ]]
mv build/libminimalimages.so build/original.so
ln -s "$tmp/config/untouched" build/libminimalimages.so
if scripts/update.sh --apply --yes > /dev/null 2>&1; then fail 'symlink plugin updated'; fi
[[ $(git rev-parse HEAD) == "$old" && $(cat "$tmp/config/untouched") == personal ]]
mv -fT build/original.so build/libminimalimages.so
rm -f build/minimal-native
ln -s "$tmp/config/untouched" build/minimal-native
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'symlink binary updated' >&2; exit 1; fi
[[ $(cat "$tmp/config/untouched") == personal ]]
rm build/minimal-native
printf 'original\n' > build/minimal-native
# Minimal itself edits this tracked setting. Preserve it when upstream does not
# change the file, but continue rejecting any other edit or staged change.
printf '{"number_of_pictures":9}\n' > picker/config.json
printf x > local-untracked
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'extra untracked file accepted'; fi
rm local-untracked
git add picker/config.json
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'staged picker change accepted'; fi
git reset -q HEAD -- picker/config.json
if MOCK_PICKER_CHANGE=1 scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'concurrent picker change accepted'; fi
[[ $(git rev-parse HEAD) == "$old" && $(cat picker/config.json) == 'changed during build' ]]
printf '{"number_of_pictures":9}\n' > picker/config.json
scripts/update.sh --apply --yes > "$tmp/applied"
grep -q 'Preserving your wallpaper picker configuration' "$tmp/applied"
[[ $(cat picker/config.json) == '{"number_of_pictures":9}' ]]
[[ $(git rev-parse HEAD) != "$old" && $(cat build/minimal-native) == 'new rust binary' ]]
[[ $(cat build/libminimalimages.so) == 'new c binary' ]]
[[ $(cat "$tmp/config/untouched") == personal ]]
backup=$(find "$XDG_STATE_HOME/minimal-backups" -name previous-commit -print | head -n1)
[[ $(cat "$backup") == "$old" && $(cat "$(dirname "$backup")/build/minimal-native") == original ]]
[[ $(cat "$(dirname "$backup")/build/libminimalimages.so") == 'old plugin' ]]
# Rebuild is a recovery path even without a reachable configured remote.
git remote set-url origin "$tmp/does-not-exist"
rm build/libminimalimages.so
scripts/update.sh --rebuild --yes > /dev/null
[[ $(cat build/libminimalimages.so) == 'new c binary' ]]
git remote set-url origin "$tmp/remote.git"
# Incoming changes to the same file must never be overwritten or merged.
printf '{"number_of_pictures":3}\n' > "$tmp/author/picker/config.json"
git -C "$tmp/author" add picker/config.json; git -C "$tmp/author" commit -qm picker; git -C "$tmp/author" push -q
picker_head=$(git rev-parse HEAD)
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'conflicting picker update accepted'; fi
[[ $(git rev-parse HEAD) == "$picker_head" && $(cat picker/config.json) == '{"number_of_pictures":9}' ]]
# A local commit and an upstream commit are never merged by the update tool.
git checkout -- picker/config.json
printf local > local-file; git add local-file; git commit -qm local
printf remote > "$tmp/author/remote-file"; git -C "$tmp/author" add .; git -C "$tmp/author" commit -qm remote; git -C "$tmp/author" push -q
local_head=$(git rev-parse HEAD)
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'diverged tree updated' >&2; exit 1; fi
[[ $(git rev-parse HEAD) == "$local_head" ]]

# minimal-update: the one-step update. A pre-rename checkout in ~/zenith
# moves to ~/minimal, local edits are stashed, the picker choice survives,
# install.sh gets the arguments, and a failed install moves the folder back.
mu="$tmp/mu"
mkdir -p "$mu/seed/scripts" "$mu/seed/picker" "$mu/home/.config/zenith"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/minimal-update.sh" "$ROOT/scripts/reboot-after.sh" "$mu/seed/scripts/"
printf '{"number_of_pictures":5}\n' > "$mu/seed/picker/config.json"
cat > "$mu/seed/install.sh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$PWD" "$*" "reboot-by-caller=${MINIMAL_REBOOT_BY_CALLER:-0}" > "$MU_LOG"
[[ ${MU_INSTALL_FAIL:-0} != 1 ]] || exit 3
[[ ${MU_INSTALL_DEPLOY:-1} != 1 ]] || { mkdir -p "$XDG_CONFIG_HOME/minimal"; printf '%s\n' "$PWD" > "$XDG_CONFIG_HOME/minimal/root"; }
MOCK
chmod +x "$mu/seed/install.sh" "$mu/seed/scripts/minimal-update.sh"
git -C "$mu/seed" init -q -b main
git -C "$mu/seed" add .; git -C "$mu/seed" commit -qm initial
git clone -q --bare "$mu/seed" "$mu/remote.git"
git clone -q "$mu/remote.git" "$mu/home/zenith"
git clone -q "$mu/remote.git" "$mu/author"
printf 'upstream\n' > "$mu/author/feature"
git -C "$mu/author" add .; git -C "$mu/author" commit -qm feature; git -C "$mu/author" push -q
printf '%s\n' "$mu/home/zenith" > "$mu/home/.config/zenith/root"
printf '{"number_of_pictures":9}\n' > "$mu/home/zenith/picker/config.json"
printf 'my notes\n' > "$mu/home/zenith/notes.txt"
run_update() {
    ( cd / && env -u HYPRLAND_INSTANCE_SIGNATURE HOME="$mu/home" XDG_CONFIG_HOME="$mu/home/.config" \
        MU_LOG="$mu/log" MINIMAL_NO_REBOOT=1 bash "$1" --yes --plain "${@:2}" )
}
# Fail before deploying: the checkout returns to ~/zenith, untouched otherwise.
if MU_INSTALL_FAIL=1 MU_INSTALL_DEPLOY=0 run_update "$mu/home/zenith/scripts/minimal-update.sh" > "$mu/fail-out" 2>&1; then
    fail "a failed install must fail the update"
fi
if grep -q 'Reboot' "$mu/fail-out"; then fail "a failed update must not reboot (its error stays readable)"; fi
[[ -d $mu/home/zenith/.git && ! -e $mu/home/minimal ]] || fail "failed install must move the checkout back"
[[ $(sed -n 1p "$mu/log") == "$mu/home/minimal" ]] || fail "install.sh must run from the moved checkout"
git -C "$mu/home/zenith" stash pop -q
[[ $(cat "$mu/home/zenith/notes.txt") == 'my notes' ]] || fail "stashed notes"
printf '{"number_of_pictures":9}\n' > "$mu/home/zenith/picker/config.json"
# A failed fetch must not rename a legacy checkout before the preflight has
# succeeded. Local changes remain recoverable from the updater's stash.
git -C "$mu/home/zenith" remote set-url origin "$mu/missing-remote.git"
if run_update "$mu/home/zenith/scripts/minimal-update.sh" > "$mu/fetch-out" 2>&1; then
    fail "a missing update remote must fail"
fi
grep -q 'could not reach origin' "$mu/fetch-out" || fail "no fetch failure explanation"
[[ -d $mu/home/zenith/.git && ! -e $mu/home/minimal ]] \
    || fail "fetch failure must leave the checkout at ~/zenith"
git -C "$mu/home/zenith" remote set-url origin "$mu/remote.git"
git -C "$mu/home/zenith" stash pop -q
[[ $(cat "$mu/home/zenith/notes.txt") == 'my notes' ]] || fail "fetch failure lost stashed notes"
# A successful update.
update_log=$(run_update "$mu/home/zenith/scripts/minimal-update.sh" 2>&1) || fail "update failed: $update_log"
[[ -d $mu/home/minimal/.git && ! -e $mu/home/zenith ]] || fail "checkout not moved to ~/minimal"
[[ $(git -C "$mu/home/minimal" rev-parse HEAD) == "$(git -C "$mu/author" rev-parse HEAD)" ]] || fail "not at origin/main"
[[ -f $mu/home/minimal/feature && ! -e $mu/home/minimal/notes.txt ]] || fail "worktree not updated"
[[ $(cat "$mu/home/minimal/picker/config.json") == '{"number_of_pictures":9}' ]] || fail "picker choice lost"
grep -q 'minimal-update' < <(git -C "$mu/home/minimal" stash list) || fail "local edits not stashed"
# The system upgrade is skipped by default (install.sh decides whether it is
# safe); the user's arguments follow.
[[ $(sed -n 2p "$mu/log") == '--skip-upgrade --yes --plain' ]] || fail "install.sh arguments not passed through"
# minimal-update reboots itself after its summary, so install.sh must not.
[[ $(sed -n 3p "$mu/log") == 'reboot-by-caller=1' ]] || fail "install.sh was not told that the update reboots"
grep -q 'Minimal is up to date' <<< "$update_log" || fail "no completion message"
grep -q 'The update is installed.*current session is unchanged' <<< "$update_log" \
    || fail "a noninteractive update must leave reboot to the user"
grep -q 'systemctl reboot' <<< "$update_log" || fail "no reboot-later instruction"
# Already renamed: runs in place from the new root file.
update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" 2>&1) || fail "second update failed: $update_log"
[[ $(sed -n 1p "$mu/log") == "$mu/home/minimal" ]] && ! grep -q 'moved the checkout' <<< "$update_log" \
    || fail "an already renamed checkout must stay put"
# --full asks for the whole system upgrade and is not passed on itself.
update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --full 2>&1) || fail "full update failed: $update_log"
[[ $(sed -n 2p "$mu/log") == '--yes --plain' ]] || fail "--full must drop --skip-upgrade: $(sed -n 2p "$mu/log")"
# install.sh options other than --full are passed through in order, including
# the space form of --reboot-delay.
update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --reboot-delay 25 2>&1) \
    || fail "delayed update failed: $update_log"
[[ $(sed -n 2p "$mu/log") == '--skip-upgrade --yes --plain --reboot-delay 25' ]] \
    || fail "--reboot-delay must be passed through: $(sed -n 2p "$mu/log")"
update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --full --reboot-delay=0 2>&1) \
    || fail "full delayed update failed: $update_log"
[[ $(sed -n 2p "$mu/log") == '--yes --plain --reboot-delay=0' ]] \
    || fail "--full with --reboot-delay must drop only --skip-upgrade: $(sed -n 2p "$mu/log")"
# A typo must fail before any git command, stash or checkout change: the quiet
# preflight also proves an unknown option reaches no install.sh at all.
git -C "$mu/home/minimal" stash list > "$mu/stash-before"
head_before=$(git -C "$mu/home/minimal" rev-parse HEAD)
update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --nope 2>&1) \
    && fail "unknown option accepted"
grep -q "unknown option '--nope'" <<< "$update_log" || fail "no unknown-option message: $update_log"
grep -q -- '--help' <<< "$update_log" || fail "no pointer to --help: $update_log"
[[ $(git -C "$mu/home/minimal" rev-parse HEAD) == "$head_before" ]] \
    || fail "an unknown option must not move the checkout"
git -C "$mu/home/minimal" stash list > "$mu/stash-after"
cmp -s "$mu/stash-before" "$mu/stash-after" || fail "an unknown option must not stash anything"
# --reboot-delay is validated before any work too.
if update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --reboot-delay abc 2>&1); then
    fail "invalid --reboot-delay accepted"
fi
grep -q 'whole number of seconds' <<< "$update_log" || fail "no delay error: $update_log"
if update_log=$(run_update "$mu/home/minimal/scripts/minimal-update.sh" --reboot-delay=9999 2>&1); then
    fail "out-of-range --reboot-delay accepted"
fi
# --help works from any directory, changes nothing and exits 0 without
# touching git; it used to reach install.sh after the checkout was reset.
help_log=$( cd / && env -u HYPRLAND_INSTANCE_SIGNATURE HOME="$mu/home" XDG_CONFIG_HOME="$mu/home/.config" \
    bash "$mu/home/minimal/scripts/minimal-update.sh" --help 2>&1 ) || fail "--help must exit 0"
[[ $help_log == *'Usage: minimal-update'* && $help_log == *'--reboot-delay N'* \
    && $help_log == *'--rollback'* ]] || fail "--help output: $help_log"
[[ $(git -C "$mu/home/minimal" rev-parse HEAD) == "$head_before" ]] || fail "--help must not move the checkout"
# Same for -h.
( cd / && env -u HYPRLAND_INSTANCE_SIGNATURE HOME="$mu/home" XDG_CONFIG_HOME="$mu/home/.config" \
    bash "$mu/home/minimal/scripts/minimal-update.sh" -h ) >/dev/null || fail "-h must exit 0"
# A local checkout with an uncommitted "feature" is not affected by a rejected
# option either: the working tree stays exactly as it was.

# --rollback also defers the legacy rename until its rollback preflight has
# succeeded, and the EXIT cleanup restores ~/zenith after a failed redeploy.
mur="$tmp/mu-rollback"
mkdir -p "$mur/seed/scripts" "$mur/home/.config/zenith"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/minimal-update.sh" "$ROOT/scripts/reboot-after.sh" "$mur/seed/scripts/"
cat > "$mur/seed/scripts/rollback.sh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MU_ROLLBACK_LOG"
[[ ${1:-} == shell ]]
MOCK
cat > "$mur/seed/install.sh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$PWD" "$*" > "$MU_LOG"
[[ ${MU_INSTALL_FAIL:-0} != 1 ]] || exit 3
[[ ${MU_INSTALL_DEPLOY:-1} != 1 ]] || { mkdir -p "$XDG_CONFIG_HOME/minimal"; printf '%s\n' "$PWD" > "$XDG_CONFIG_HOME/minimal/root"; }
MOCK
chmod +x "$mur/seed/install.sh" "$mur/seed/scripts/minimal-update.sh"
git -C "$mur/seed" init -q -b main
git -C "$mur/seed" add .; git -C "$mur/seed" commit -qm initial
git clone -q "$mur/seed" "$mur/home/zenith"
printf '%s\n' "$mur/home/zenith" > "$mur/home/.config/zenith/root"
if ( cd / && env -u HYPRLAND_INSTANCE_SIGNATURE HOME="$mur/home" XDG_CONFIG_HOME="$mur/home/.config" \
        MU_LOG="$mur/install-log" MU_ROLLBACK_LOG="$mur/rollback-log" \
        MU_INSTALL_FAIL=1 MU_INSTALL_DEPLOY=0 MINIMAL_NO_REBOOT=1 \
        bash "$mur/home/zenith/scripts/minimal-update.sh" --rollback --yes --plain ) \
        > "$mur/rollback-out" 2>&1; then
    fail "a failed rollback redeploy must fail"
fi
[[ $(cat "$mur/rollback-log") == shell ]] || fail "rollback preflight did not run"
[[ $(sed -n 1p "$mur/install-log") == "$mur/home/minimal" ]] \
    || fail "rollback install must run from the renamed checkout"
[[ -d $mur/home/zenith/.git && ! -e $mur/home/minimal ]] \
    || fail "failed rollback redeploy must restore ~/zenith"
grep -q 'moved the checkout back' "$mur/rollback-out" \
    || fail "rollback failure cleanup was not reported"

# Updates never reboot without an explicit choice. --reboot opts into the
# cancelable countdown; mocks stand in for systemctl, sudo and shell tools.
mkdir -p "$mu/hyprbin" "$mu/systemd"
for tool in pkill setsid systemctl sudo; do
    printf '#!/bin/sh\necho "%s $*" >> "$MU_ORDER_LOG"\nexit 0\n' "$tool" > "$mu/hyprbin/$tool"
done
printf '#!/bin/sh\nexit 0\n' > "$mu/hyprbin/quickshell"
chmod +x "$mu/hyprbin/"*
: > "$mu/order-log"
update_log=$( cd / && HYPRLAND_INSTANCE_SIGNATURE=test PATH="$mu/hyprbin:$PATH" \
    HOME="$mu/home" XDG_CONFIG_HOME="$mu/home/.config" MU_LOG="$mu/log" \
    MU_ORDER_LOG="$mu/order-log" MINIMAL_NO_REBOOT=0 MINIMAL_REBOOT_DELAY=0 \
    MINIMAL_TEST_SYSTEMD_DIR="$mu/systemd" \
    bash "$mu/home/minimal/scripts/minimal-update.sh" --yes --plain --no-reboot 2>&1 ) \
    || fail "update inside Hyprland failed: $update_log"
[[ ! -s $mu/order-log ]] || fail "--no-reboot must never reboot"
[[ $update_log != *'Reboot now to load the update?'* ]] || fail "--no-reboot must skip the prompt"
grep -q 'Reboot when ready with: systemctl reboot' <<< "$update_log" \
    || fail "--no-reboot needs a reboot-later instruction"
: > "$mu/order-log"
update_log=$( cd / && HYPRLAND_INSTANCE_SIGNATURE=test PATH="$mu/hyprbin:$PATH" \
    HOME="$mu/home" XDG_CONFIG_HOME="$mu/home/.config" MU_LOG="$mu/log" \
    MU_ORDER_LOG="$mu/order-log" MINIMAL_NO_REBOOT=0 MINIMAL_REBOOT_DELAY=0 \
    MINIMAL_TEST_SYSTEMD_DIR="$mu/systemd" \
    bash "$mu/home/minimal/scripts/minimal-update.sh" --yes --plain --reboot 2>&1 ) \
    || fail "explicit reboot update failed: $update_log"
[[ $(cat "$mu/order-log") == 'systemctl reboot --no-block' ]] \
    || fail "--reboot must request only a system reboot: $(tr '\n' ' ' < "$mu/order-log")"
grep -q 'Rebooting to load the update' <<< "$update_log" || fail "no opted-in reboot notice: $update_log"
# Without the logind permission it falls back to sudo.
: > "$mu/order-log"
printf '#!/bin/sh\necho "systemctl $*" >> "$MU_ORDER_LOG"\nexit 1\n' > "$mu/hyprbin/systemctl"
( PATH="$mu/hyprbin:$PATH" MU_ORDER_LOG="$mu/order-log" MINIMAL_NO_REBOOT=0 MINIMAL_REBOOT_DELAY=0 \
    MINIMAL_TEST_SYSTEMD_DIR="$mu/systemd" bash "$ROOT/scripts/reboot-after.sh" install ) > /dev/null \
    || fail "reboot via sudo failed"
[[ $(tr '\n' ' ' < "$mu/order-log") == 'systemctl reboot --no-block sudo -n systemctl reboot --no-block ' ]] \
    || fail "sudo fallback: $(tr '\n' ' ' < "$mu/order-log")"
# After an update C cancels the countdown (the update stays installed),
# Enter reboots at once; without keys it counts down and reboots. After an
# install a key changes nothing.
reboot_with_keys() { # what, keys, delay
    printf '%b' "$2" > "$mu/keys"
    : > "$mu/order-log"
    ( PATH="$mu/hyprbin:$PATH" MU_ORDER_LOG="$mu/order-log" MINIMAL_NO_REBOOT=0 MINIMAL_REBOOT_DELAY=$3 \
        MINIMAL_REBOOT_TTY="$mu/keys" MINIMAL_TEST_SYSTEMD_DIR="$mu/systemd" \
        bash "$ROOT/scripts/reboot-after.sh" "$1" 2>&1 )
}
started=$SECONDS
out=$(reboot_with_keys update 'c' 30) || fail "cancelled reboot must succeed: $out"
[[ ! -s $mu/order-log && $out == *'Reboot cancelled'*'systemctl reboot'* ]] || fail "C must cancel: $out"
(( SECONDS - started < 5 )) || fail "cancelling must not wait for the countdown"
[[ $(reboot_with_keys update 'C' 30) == *'Reboot cancelled'* ]] || fail "capital C must cancel"
reboot_with_keys update '\n' 30 > /dev/null
grep -q 'reboot' "$mu/order-log" || fail "Enter must reboot now"
(( SECONDS - started < 8 )) || fail "Enter must not wait for the countdown"
reboot_with_keys update '' 1 > /dev/null
grep -q 'reboot' "$mu/order-log" || fail "no key: the countdown must end in a reboot"
out=$(reboot_with_keys install 'c' 1)
grep -q 'reboot' "$mu/order-log" && [[ $out != *cancelled* ]] || fail "an install reboot cannot be cancelled: $out"
# No systemd (a chroot): nothing is run, and the step still succeeds.
: > "$mu/order-log"
( PATH="$mu/hyprbin:$PATH" MU_ORDER_LOG="$mu/order-log" MINIMAL_NO_REBOOT=0 MINIMAL_REBOOT_DELAY=0 \
    MINIMAL_TEST_SYSTEMD_DIR="$mu/no-systemd" bash "$ROOT/scripts/reboot-after.sh" install ) > /dev/null \
    || fail "chroot reboot step failed"
[[ ! -s $mu/order-log ]] || fail "rebooted without systemd"
# A local commit on main is not protected by `git stash`. The updater must
# refuse instead of deleting it with `git reset --hard`.
printf 'my own commit\n' > "$mu/home/minimal/local-only.txt"
git -C "$mu/home/minimal" add local-only.txt
git -C "$mu/home/minimal" commit -qm 'local work'
local_commit=$(git -C "$mu/home/minimal" rev-parse HEAD)
: > "$mu/log"
if run_update "$mu/home/minimal/scripts/minimal-update.sh" > "$mu/ahead-out" 2>&1; then
    fail "update accepted a branch with local commits"
fi
grep -q 'local commits' "$mu/ahead-out" || fail "no explanation for refusing the update"
[[ $(git -C "$mu/home/minimal" rev-parse HEAD) == "$local_commit" ]] \
    || fail "local commit was reset away"
[[ -f "$mu/home/minimal/local-only.txt" ]] || fail "local file was deleted"

echo 'Update tool tests passed.'
