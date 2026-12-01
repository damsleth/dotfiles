#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${XDG_CONFIG_HOME:-$HOME/.config}/btop"
[[ -d $config ]] || exit 0
if [[ $(uname -s) == Darwin ]]; then os=macos; else os=linux; fi
live="$config/btop.conf"
dc_seed "$DOTFILES_DIR/_base/btop/$os.conf" "$live" "$DOTFILES_DIR" "btop-$os/.config/btop/btop.conf"
mode=$(appearance 2>/dev/null || "$DOTFILES_DIR/_scripts/appearance.sh")
if [[ $mode == light ]]; then theme=${THEME_LIGHT_BTOP:-flat-remix-light}; else theme=${THEME_DARK_BTOP:-adwaita}; fi
content=$(awk -v theme="$theme" -v iface="${NET_IFACE:-}" '
  /^[[:space:]]*color_theme[[:space:]]*=/ { print "color_theme = \"" theme "\""; seen_theme=1; next }
  /^[[:space:]]*net_iface[[:space:]]*=/ { print "net_iface = \"" iface "\""; seen_iface=1; next }
  { print }
  END { if (!seen_theme) print "color_theme = \"" theme "\""; if (!seen_iface) print "net_iface = \"" iface "\"" }
' "$live")
dc_write "$live" "$content"
