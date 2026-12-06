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
printf '{"active_layout":"default"}\n' > "$tmp/seed/picker/config.json"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_COMMITTER_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_EMAIL=test@example.invalid
cat > "$tmp/bin/gcc" <<'MOCK'
#!/usr/bin/env bash
[[ ${MOCK_FAIL_BUILD:-} != 1 ]] || exit 1
while [[ $# -gt 0 ]]; do if [[ $1 == -o ]]; then printf 'new c binary\n' > "$2"; exit; fi; shift; done
exit 1
MOCK
cat > "$tmp/bin/cargo" <<'MOCK'
#!/usr/bin/env bash
if [[ ${MOCK_PICKER_CHANGE:-0} == 1 ]]; then printf 'changed during build\n' > picker/config.json; fi
while [[ $# -gt 0 ]]; do if [[ $1 == --target-dir ]]; then mkdir -p "$2/release"; printf 'new rust binary\n' > "$2/release/minimal-native"; exit; fi; shift; done
exit 1
MOCK
chmod +x "$tmp/bin/"*
cp "$ROOT/scripts/update.sh" "$tmp/seed/scripts/"
printf 'build/\n' > "$tmp/seed/.gitignore"
touch "$tmp/seed/native/Cargo.toml" "$tmp/seed/native/Cargo.lock" "$tmp/seed/native/minimal-ctl.c" "$tmp/seed/native/minimal-notifyctl.c"
git -C "$tmp/seed" init -q -b main
git -C "$tmp/seed" add .; git -C "$tmp/seed" commit -qm initial
git clone -q --bare "$tmp/seed" "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$tmp/client"
git clone -q "$tmp/remote.git" "$tmp/author"
mkdir -p "$tmp/client/build" "$tmp/config"
printf 'original\n' > "$tmp/client/build/minimal-native"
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
[[ $(git rev-parse HEAD) == "$old" && $(cat build/minimal-native) == original ]]
ln -s "$tmp/config/untouched" build/minimal-ctl
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'symlink binary updated' >&2; exit 1; fi
[[ $(cat "$tmp/config/untouched") == personal ]]
rm build/minimal-ctl
# Minimal itself edits this tracked setting. Preserve it when upstream does not
# change the file, but continue rejecting any other edit or staged change.
printf '{"active_layout":"chosen"}\n' > picker/config.json
printf x > local-untracked
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'extra untracked file accepted'; fi
rm local-untracked
git add picker/config.json
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'staged picker change accepted'; fi
git reset -q HEAD -- picker/config.json
if MOCK_PICKER_CHANGE=1 scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'concurrent picker change accepted'; fi
[[ $(git rev-parse HEAD) == "$old" && $(cat picker/config.json) == 'changed during build' ]]
printf '{"active_layout":"chosen"}\n' > picker/config.json
scripts/update.sh --apply --yes > "$tmp/applied"
grep -q 'Preserving your wallpaper picker configuration' "$tmp/applied"
[[ $(cat picker/config.json) == '{"active_layout":"chosen"}' ]]
[[ $(git rev-parse HEAD) != "$old" && $(cat build/minimal-native) == 'new rust binary' ]]
[[ $(cat build/minimal-ctl) == 'new c binary' && $(cat "$tmp/config/untouched") == personal ]]
backup=$(find "$XDG_STATE_HOME/minimal-backups" -name previous-commit -print | head -n1)
[[ $(cat "$backup") == "$old" && $(cat "$(dirname "$backup")/build/minimal-native") == original ]]
# Rebuild is a recovery path even without a reachable configured remote.
git remote set-url origin "$tmp/does-not-exist"
scripts/update.sh --rebuild --yes > /dev/null
git remote set-url origin "$tmp/remote.git"
# Incoming changes to the same file must never be overwritten or merged.
printf '{"active_layout":"upstream"}\n' > "$tmp/author/picker/config.json"
git -C "$tmp/author" add picker/config.json; git -C "$tmp/author" commit -qm picker; git -C "$tmp/author" push -q
picker_head=$(git rev-parse HEAD)
if scripts/update.sh --apply --yes >/dev/null 2>&1; then fail 'conflicting picker update accepted'; fi
[[ $(git rev-parse HEAD) == "$picker_head" && $(cat picker/config.json) == '{"active_layout":"chosen"}' ]]
# A local commit and an upstream commit are never merged by the update tool.
git checkout -- picker/config.json
printf local > local-file; git add local-file; git commit -qm local
printf remote > "$tmp/author/remote-file"; git -C "$tmp/author" add .; git -C "$tmp/author" commit -qm remote; git -C "$tmp/author" push -q
local_head=$(git rev-parse HEAD)
if scripts/update.sh --apply --yes > /dev/null 2>&1; then echo 'diverged tree updated' >&2; exit 1; fi
[[ $(git rev-parse HEAD) == "$local_head" ]]
echo 'Update tool tests passed.'
