#!/usr/bin/env bash
# Keep links current after a pull: stow the settings package (dotconf) from both
# repos, add links for files newly tracked in packages this machine already uses
# (stow --no-folding never picks those up by itself), link the CLIs, and point
# the private repo at its post-merge hook. Runs first, from every `dotfiles apply`.
set -euo pipefail
# shellcheck source=../lib/dotconf.sh
. "$DOTCONF_LIB"

mkdir -p "$HOME/.local/bin"
# Not on Windows (Git Bash): ln -s copies there, and the copy would go stale and
# take the name from the launcher pair bootstrap.ps1 links with binlink.
case ${OSTYPE:-} in msys* | cygwin*) ;; *)
  for cli in dotfiles appearance; do
    want="$DOTFILES_DIR/_scripts/$cli.sh"
    [[ "$(readlink "$HOME/.local/bin/$cli" 2>/dev/null)" == "$want" ]] || ln -sf "$want" "$HOME/.local/bin/$cli"
  done ;;
esac
# Set even before the private repo has pulled its hooks dir: the public repo
# usually pulls first, and the private pull must then run its post-merge.
if git -C "$DOTFILES_PRIVATE" rev-parse --git-dir >/dev/null 2>&1 \
   && [[ "$(git -C "$DOTFILES_PRIVATE" config --local core.hooksPath 2>/dev/null)" != _scripts/git-hooks ]]; then
  git -C "$DOTFILES_PRIVATE" config core.hooksPath _scripts/git-hooks
fi

command -v stow >/dev/null 2>&1 || { echo "links: stow not installed; skipped" >&2; exit 0; }

# Same ignores as bootstrap.sh's STOW_FLAGS / PUBLIC_ONLY_IGNORES / PRIVATE_SSH_IGNORES.
base=(--no-folding "--target=$HOME" '--ignore=\.DS_Store$' '--ignore=\.lock$' '--ignore=^plugins$')
public_extra=('--ignore=^\.config/zsh/local\.zsh$' '--ignore=^\.config/zsh/secrets\.zsh$' '--ignore=^\.config/zsh/\.env$')
ssh_extra=('--ignore=^\.ssh/config$' '--ignore=^\.ssh/(1Password|agent)(/|$)' '--ignore=^\.ssh/known_hosts(\.old)?$')

link_missing() {  # link_missing REPO: stow packages in use (or dotconf) that have unlinked tracked files
  local repo=$1 pkg f t used missing extra
  [[ -d $repo ]] || return 0
  for pkg in $(git -C "$repo" ls-files | awk -F/ 'NF > 1 && $1 !~ /^[._]/ {print $1}' | sort -u); do
    used=0; missing=0
    while IFS= read -r f; do
      case ${f##*/} in README*|LICENSE*|COPYING|.gitignore|.gitmodules|.cvsignore|*~) continue ;; esac  # stow's built-in ignores: never linked
      t="$HOME/${f#"$pkg"/}"
      if [[ -L $t ]]; then used=1; elif [[ ! -e $t ]]; then missing=1; fi
    done < <(git -C "$repo" ls-files -- "$pkg")
    [[ $missing == 1 && ( $used == 1 || $pkg == dotconf ) ]] || continue
    extra=()
    [[ $repo == "$DOTFILES_DIR" ]] && extra=("${public_extra[@]}")
    [[ $repo == "$DOTFILES_PRIVATE" && $pkg == ssh ]] && extra=("${ssh_extra[@]}")
    stow "${base[@]}" ${extra[@]+"${extra[@]}"} "--dir=$repo" "$pkg" 2>&1 \
      || echo "links: stow $pkg from ${repo##*/} reported a conflict; run bootstrap.sh" >&2
  done
}
link_missing "$DOTFILES_DIR"
link_missing "$DOTFILES_PRIVATE"
