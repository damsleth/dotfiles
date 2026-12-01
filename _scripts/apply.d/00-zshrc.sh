#!/usr/bin/env bash
# ~/.zshrc is machine-local: installers append to it, so it is not stowed.
# Recover it if the old stow link now dangles, create it if missing, and make
# sure it loads the tracked rc.zsh.
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"

rc="$HOME/.zshrc"
dc_materialize "$rc" "$DOTFILES_DIR" zsh/.zshrc
# Only point at rc.zsh when the zsh package is stowed (a vim-only bootstrap
# must not leave a ~/.zshrc that sources a missing file).
[[ -r ${XDG_CONFIG_HOME:-$HOME/.config}/zsh/rc.zsh ]] || exit 0
line='source "${XDG_CONFIG_HOME:-$HOME/.config}/zsh/rc.zsh"'
if [[ ! -e $rc ]]; then
  dc_write "$rc" "# ~/.zshrc: machine-local, not managed by stow. Installers may append below.
$line"
elif ! grep -qE '(rc|_main)\.zsh' "$rc"; then
  printf '\n%s\n' "$line" >> "$rc"
fi
