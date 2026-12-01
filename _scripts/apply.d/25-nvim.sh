#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
[[ -d $config ]] || exit 0
command -v jq >/dev/null 2>&1 || { echo 'nvim: jq not installed; skipping theme' >&2; exit 0; }
dark=$(jq -rn --arg value "${THEME_DARK_NVIM:-vim}" '$value | @json')
light=$(jq -rn --arg value "${THEME_LIGHT_NVIM:-morning}" '$value | @json')
dc_write "$config/lua/dotfiles-theme.lua" "return { dark = $dark, light = $light }"
