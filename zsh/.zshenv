# ~/.zshenv — read by EVERY zsh (login or not, interactive or not). Keep it minimal.

# Machine-local, gitignored env file for non-critical tokens (plain KEY=value
# lines, auto-exported). Lets you keep e.g. THINGS_AUTH_TOKEN out of every-shell
# `secret NAME` 1Password prompts. Raw values stay out of git; 1Password remains
# the source of truth — see _scripts/secrets-restore.sh to regenerate on a fresh
# machine. Sourced here so tokens reach non-interactive shells (tooling) too.
_env_local="${ZDOTDIR:-${XDG_CONFIG_HOME:-$HOME/.config}/zsh}/.env"
[[ -r "$_env_local" ]] && { set -a; source "$_env_local"; set +a; }
unset _env_local

# Layered settings (defaults.d → personal.env → local.env → derive.d; see
# `dotfiles list`). After .env so computed keys (PI_CONFIG_FILES) beat stale
# copies there; sh emulation so a missing layer or empty glob is no error.
_dc_load="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/load.sh"
[[ -r "$_dc_load" ]] && emulate sh -c '. "$_dc_load"'
unset _dc_load

# Unlike .zshrc/_main.zsh (interactive-only), this is the sole user file a
# non-interactive, non-login shell reads — e.g. the shells Claude Code / tooling
# spawn. Point SSH_AUTH_SOCK at the 1Password agent so its consumers work in
# those shells too — notably git's op-ssh-sign commit signing, which otherwise
# hits the empty launchd agent and dies with "1Password: failed to fill whole
# buffer". Interactive ssh already uses the IdentityAgent line in ssh_config.
[[ "$OSTYPE" == darwin* ]] && : "${OP_AGENT_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"}"
# Linux: the settings layers name the macOS path; the 1Password app there makes this one.
[[ "$OSTYPE" == linux* && ! -S "${OP_AGENT_SOCK:-}" ]] && OP_AGENT_SOCK="$HOME/.1password/agent.sock"
[[ -n "${OP_AGENT_SOCK:-}" && -S "$OP_AGENT_SOCK" ]] && export SSH_AUTH_SOCK="$OP_AGENT_SOCK"

# Non-interactive shells skip env.zsh, so `ssh host omp …` found neither omp nor
# the `bun` its `#!/usr/bin/env bun` shim needs. -U keeps env.zsh from duplicating.
typeset -U path
path=("$HOME/.local/bin" "${XDG_DATA_HOME:-$HOME/.local/share}/bun/bin" "$HOME/.blood/bin" $path)
