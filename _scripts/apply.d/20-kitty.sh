#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"
config="${KITTY_CONFIG_DIRECTORY:-${XDG_CONFIG_HOME:-$HOME/.config}/kitty}"
[[ -d "$config" ]] || exit 0
dc_materialize "$config/resize-window.json" "$DOTFILES_DIR" 'kitty/.config/kitty/resize-window.json'
dc_write "$config/local.conf" "font_family family=\"${KITTY_FONT_FAMILY:-${FONT_FAMILY:-Hack Nerd Font Mono}}\"
font_size ${KITTY_FONT_SIZE:-${FONT_SIZE:-18}}
background_opacity ${KITTY_TERM_OPACITY:-${TERM_OPACITY:-0.95}}
background_blur ${KITTY_TERM_BLUR:-${TERM_BLUR:-10}}"
for slot in dark light; do
  if [[ $slot == dark ]]; then theme=${THEME_DARK_KITTY:-Adwaita darker}; else theme=${THEME_LIGHT_KITTY:-1984_light}; fi
  file=""
  if [[ -f $theme ]]; then file=$theme
  elif [[ -f $config/themes/$theme.conf ]]; then file="$config/themes/$theme.conf"
  elif [[ -f $config/themes/$theme ]]; then file="$config/themes/$theme"
  elif [[ -f $DOTFILES_DIR/_base/kitty/$theme.conf ]]; then file="$DOTFILES_DIR/_base/kitty/$theme.conf"
  elif [[ -f ${XDG_CACHE_HOME:-$HOME/.cache}/kitty-pick-theme/index.tsv ]]; then
    file=$(awk -F '\t' -v n="$theme" '$1 == n {print $2; exit}' "${XDG_CACHE_HOME:-$HOME/.cache}/kitty-pick-theme/index.tsv")
  fi
  if [[ -n $file && -f $file ]]; then
    dc_write "$config/$slot-theme.auto.conf" "$(cat "$file")"
  else
    echo "kitty: theme not found: $theme (existing theme retained)" >&2
  fi
done
