#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${XDG_CONFIG_HOME:-$HOME/.config}/herdr"
[[ -d $config ]] || exit 0
live="$config/config.toml"
dc_seed "$DOTFILES_DIR/_base/herdr/config.toml" "$live" "$DOTFILES_DIR" 'herdr/.config/herdr/config.toml'
content=$(awk -v dark="${THEME_DARK_HERDR:-catppuccin}" -v light="${THEME_LIGHT_HERDR:-catppuccin-latte}" '
  /^\[theme\]/ { in_theme=1; seen=1; print; print "dark_name = \"" dark "\""; print "light_name = \"" light "\""; next }
  /^\[/ { in_theme=0 }
  in_theme && /^[[:space:]]*(dark_name|light_name)[[:space:]]*=/ { next }
  { print }
  END { if (!seen) { print "[theme]"; print "dark_name = \"" dark "\""; print "light_name = \"" light "\"" } }
' "$live")
dc_write "$live" "$content"
