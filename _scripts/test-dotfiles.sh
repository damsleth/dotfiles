#!/usr/bin/env bash
# Self-check for dotfiles.sh + lib/dotconf.sh: layer precedence, set/unset/--sync,
# literal quoting, derive.d, json base-merge, dangling-link recovery, .zshrc stub.
# ponytail: temp HOME + scratch git repo, no network. Run: ./test-dotfiles.sh
set -euo pipefail
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T" XDG_CONFIG_HOME="$T/.config" DOTFILES_DIR="$R" DOTFILES_PRIVATE="$T/priv"
mkdir -p "$XDG_CONFIG_HOME" "$DOTFILES_PRIVATE"
stow --no-folding --dir="$R" --target="$T" dotconf
D="$R/_scripts/dotfiles.sh"
eq() { [[ "$1" == "$2" ]] || { echo "FAIL: expected [$2] got [$1] ($3)" >&2; exit 1; }; }

eq "$("$D" get CODE_DIR)" "$T/code" "default layer, \$HOME expanded"
"$D" list >/dev/null || { echo "FAIL: list without local.env" >&2; exit 1; }
"$D" set EDITOR "hx it's \$HOME" --no-apply >/dev/null
eq "$("$D" get EDITOR)" "hx it's \$HOME" "set is literal (quotes, no expansion)"
eq "$("$D" list | awk '$1=="EDITOR"{print $NF}')" "local.env" "list shows winning layer"
"$D" unset EDITOR --no-apply
eq "$("$D" get EDITOR)" "nvim" "unset falls back to default"
"$D" set FOO bar --sync --no-apply >/dev/null
grep -qx "FOO='bar'" "$DOTFILES_PRIVATE/dotconf/.config/dotfiles/personal.env"
if DOTFILES_PRIVATE="$T/none" "$D" set FOO x --sync --no-apply >/dev/null 2>&1; then
  echo "FAIL: --sync without private repo succeeded" >&2; exit 1
fi

# derive.d runs after local.env and is recomputed even when a stale value is inherited
mkdir -p "$XDG_CONFIG_HOME/dotfiles/derive.d"
echo 'DERIVED="$BRAIN_DIR/x"' > "$XDG_CONFIG_HOME/dotfiles/derive.d/t.env"
"$D" set BRAIN_DIR /b --no-apply >/dev/null
eq "$(DERIVED=/stale/x "$D" get DERIVED)" "/b/x" "derive sees local.env, beats inherited env"

# DOTFILES_KEEP_ENV: the caller's exported values win, missing keys still filled
L="$XDG_CONFIG_HOME/dotfiles/load.sh"
eq "$(CODE_DIR=/keep bash -c '. "$1"; echo "$CODE_DIR"' _ "$L")" "$T/code" "layers win by default"
eq "$(CODE_DIR=/keep bash -c 'DOTFILES_KEEP_ENV=1 . "$1"; echo "$CODE_DIR:$BRAIN_DIR"' _ "$L")" "/keep:/b" "keep env"

# zsh: loader through .zshenv-style emulation, no errors with empty derive glob
rm -rf "$XDG_CONFIG_HOME/dotfiles/derive.d"
eq "$(zsh -fc 'emulate sh -c ". $XDG_CONFIG_HOME/dotfiles/load.sh"; print -r -- $BRAIN_DIR' 2>&1)" "/b" "zsh load"

# lib: base-merge keeps app keys, base wins; dangling stow link recovered from git
. "$R/_scripts/lib/dotconf.sh"
G="$T/repo"; git init -q "$G"; mkdir -p "$G/pkg"
echo '{"ui":"x","hooks":{"h":1}}' > "$G/pkg/s.json"
git -C "$G" add -A; git -C "$G" -c user.email=t@example.com -c user.name=t commit -qm add
ln -s "$G/pkg/s.json" "$T/live.json"
git -C "$G" rm -q pkg/s.json; git -C "$G" -c user.email=t@example.com -c user.name=t commit -qm untrack
echo '{"hooks":{"h":2}}' > "$T/base.json"
dc_json_merge "$T/base.json" "$T/live.json" "$G" pkg/s.json
[[ -f "$T/live.json" && ! -L "$T/live.json" ]]
eq "$(jq -c . "$T/live.json")" '{"ui":"x","hooks":{"h":2}}' "merge"
before=$(stat -f %m "$T/live.json" 2>/dev/null || stat -c %Y "$T/live.json")
sleep 1; dc_json_merge "$T/base.json" "$T/live.json"
eq "$(stat -f %m "$T/live.json" 2>/dev/null || stat -c %Y "$T/live.json")" "$before" "idempotent merge"
chmod 600 "$T/live.json"; echo '{"hooks":{"h":3}}' > "$T/base.json"; dc_json_merge "$T/base.json" "$T/live.json"
eq "$(stat -f %Lp "$T/live.json" 2>/dev/null || stat -c %a "$T/live.json")" "600" "mode kept on rewrite"

# .zshrc renderer: nothing without the zsh package; stub when missing; installer lines kept
DOTCONF_LIB="$R/_scripts/lib/dotconf.sh" bash "$R/_scripts/apply.d/00-zshrc.sh"
[[ ! -e "$T/.zshrc" ]] || { echo "FAIL: .zshrc stub without zsh package" >&2; exit 1; }
mkdir -p "$XDG_CONFIG_HOME/zsh"; touch "$XDG_CONFIG_HOME/zsh/rc.zsh"
DOTCONF_LIB="$R/_scripts/lib/dotconf.sh" bash "$R/_scripts/apply.d/00-zshrc.sh"
grep -q 'zsh/rc.zsh' "$T/.zshrc"
echo '# installer line' >> "$T/.zshrc"
DOTCONF_LIB="$R/_scripts/lib/dotconf.sh" bash "$R/_scripts/apply.d/00-zshrc.sh"
eq "$(grep -c 'rc.zsh' "$T/.zshrc")" "1" "stub not duplicated"
grep -q '# installer line' "$T/.zshrc"
# migrating the old stowed .zshrc (sources _main.zsh directly) must not add rc.zsh
git -C "$R" show "$(git -C "$R" log -n1 --format=%H -- zsh/.zshrc)":zsh/.zshrc > "$T/.zshrc" 2>/dev/null \
  || printf 'source "$ZSH_CONFIG_DIR/_main.zsh"\n' > "$T/.zshrc"
DOTCONF_LIB="$R/_scripts/lib/dotconf.sh" bash "$R/_scripts/apply.d/00-zshrc.sh"
eq "$(grep -c 'rc.zsh' "$T/.zshrc")" "0" "old .zshrc not double-sourced"

# PowerShell renderer: nothing without ~/.config/powershell; then every layer key with
# its effective value, single quotes doubled for PowerShell
PS1="$XDG_CONFIG_HOME/powershell/dotconf.ps1"
"$D" apply pwsh >/dev/null
[[ ! -e $PS1 ]] || { echo "FAIL: dotconf.ps1 without ~/.config/powershell" >&2; exit 1; }
mkdir -p "$XDG_CONFIG_HOME/powershell"
"$D" set EDITOR "it's" --no-apply >/dev/null
"$D" apply pwsh >/dev/null
grep -qxF "\$env:EDITOR = 'it''s'" "$PS1" || { echo "FAIL: pwsh quoting" >&2; cat "$PS1" >&2; exit 1; }
grep -qxF "\$env:BRAIN_DIR = '/b'" "$PS1" || { echo "FAIL: pwsh local.env value" >&2; exit 1; }
grep -qxF "\$env:NET_IFACE = ''" "$PS1" || { echo "FAIL: pwsh empty default" >&2; exit 1; }

echo "test-dotfiles: ok"
