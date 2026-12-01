#!/usr/bin/env sh
# appearance: print `dark` or `light`, the one answer every theme-aware script
# uses. APPEARANCE=dark|light (dotfiles settings) pins it; auto asks the OS.
case "${APPEARANCE:-auto}" in
  dark|light) echo "$APPEARANCE"; exit 0 ;;
esac
case "$(uname -s)" in
  Darwin)
    [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ] && echo dark || echo light ;;
  *)
    if command -v gsettings >/dev/null 2>&1; then
      case "$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null)" in
        *dark*) echo dark ;; *light*|*default*) echo light ;; *) echo dark ;;
      esac
    else
      echo dark  # headless/SSH hosts: terminals here are dark unless pinned
    fi ;;
esac
