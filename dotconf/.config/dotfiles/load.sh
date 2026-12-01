# shellcheck shell=sh disable=SC1090
# load.sh: export the layered dotfiles settings into the current shell.
# Sourced by ~/.zshenv, `dotfiles apply` and hook scripts (POSIX sh; zsh callers
# wrap it in `emulate sh -c`). Later layers win:
#   defaults.d/*.env  public, generic defaults        (dotfiles repo)
#   personal.env      your synced values              (dotfiles-private repo)
#   local.env         this machine only, never tracked (`dotfiles set`)
#   derive.d/*.env    keys computed from the above, after every layer, so a
#                     local MODEL_FAST still reaches e.g. LEDGER_SYNTH_MODEL;
#                     always recomputed (never ${KEY:-…}: an inherited value goes stale)
# Shells (~/.zshenv) let the layers win, so every new shell sees the files'
# current values. Scripts that honour caller overrides (`CODE_DIR=/x pull-all`)
# source this with DOTFILES_KEEP_ENV=1: already-exported variables keep their value.
_dc_dir="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles"
_dc_saved=
[ -n "${DOTFILES_KEEP_ENV:-}" ] && _dc_saved=$(export -p)
set -a
for _dc_f in "$_dc_dir"/defaults.d/*.env "$_dc_dir/personal.env" "$_dc_dir/local.env" "$_dc_dir"/derive.d/*.env; do
  [ -r "$_dc_f" ] && . "$_dc_f"
done
set +a
[ -n "$_dc_saved" ] && eval "$_dc_saved" 2>/dev/null
unset _dc_dir _dc_f _dc_saved DOTFILES_KEEP_ENV
