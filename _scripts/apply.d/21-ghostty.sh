#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${XDG_CONFIG_HOME:-$HOME/.config}/ghostty"
[[ -d $config ]] || exit 0
dc_write "$config/local.conf" "font-family = ${GHOSTTY_FONT_FAMILY:-${FONT_FAMILY:-Hack Nerd Font Mono}}
font-size = ${GHOSTTY_FONT_SIZE:-${FONT_SIZE:-18}}
background-opacity = ${GHOSTTY_TERM_OPACITY:-${TERM_OPACITY:-0.95}}
background-blur-radius = ${GHOSTTY_TERM_BLUR:-${TERM_BLUR:-10}}
theme = light:${THEME_LIGHT_GHOSTTY:-3024 Day},dark:${THEME_DARK_GHOSTTY:-Adwaita Dark}"
