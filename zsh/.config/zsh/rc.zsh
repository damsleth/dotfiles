# rc.zsh: interactive zsh entry point, sourced from the machine-local ~/.zshrc.
# ~/.zshrc itself is not stowed: installers (bun, codex, uv…) append to it, and
# those lines are per machine. `dotfiles apply` creates it when missing.
# ponytail: no OS-specific paths here. Homebrew prefix + shellenv are detected
# portably in $ZSH_CONFIG_DIR/env.zsh (ZSH_OS / HOMEBREW_PREFIX).
export ZSH_CONFIG_DIR="${ZSH_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/zsh}"
source "$ZSH_CONFIG_DIR/_main.zsh"
source "$ZSH_CONFIG_DIR/late.zsh"
