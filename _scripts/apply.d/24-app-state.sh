#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${XDG_CONFIG_HOME:-$HOME/.config}"
if [[ -d $config/karabiner ]]; then
  dc_seed "$DOTFILES_DIR/_base/karabiner/karabiner.json" "$config/karabiner/karabiner.json" "$DOTFILES_DIR" 'karabiner/.config/karabiner/karabiner.json'
  dc_materialize "$config/karabiner/karabiner.json.bak-cycle" "$DOTFILES_DIR" 'karabiner/.config/karabiner/karabiner.json.bak-cycle'
fi
if [[ -d $config/cmux ]]; then
  base=$(mktemp)
  trap 'rm -f "$base"' EXIT
  jq --arg brain "${BRAIN_DIR:-$HOME/brain}" '.actions.workspace.workspace.cwd = ($brain + "/notes") | .actions.workspace.workspace.layout.pane.surfaces[1].cwd = $brain' "$DOTFILES_DIR/_base/cmux/cmux.json" > "$base"
  dc_json_merge "$base" "$config/cmux/cmux.json" "$DOTFILES_DIR" 'cmux/.config/cmux/cmux.json'
fi
if [[ -d $config/nvim ]]; then
  dc_seed "$DOTFILES_DIR/_base/nvim/lazyvim.json" "$config/nvim/lazyvim.json" "$DOTFILES_DIR" 'nvim/.config/nvim/lazyvim.json'
fi
vscode="$HOME/Library/Application Support/Code/User"
if [[ -d $vscode ]]; then
  dc_seed "$DOTFILES_DIR/_base/vscode/settings.json" "$vscode/settings.json" "$DOTFILES_DIR" 'vscode/Library/Application Support/Code/User/settings.json'
fi
