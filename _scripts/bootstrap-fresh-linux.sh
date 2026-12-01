#!/usr/bin/env bash
# bootstrap-fresh-linux.sh - first-boot setup for a fresh Debian/Ubuntu/WSL or Alpine box
#
# SKETCH / first pass - the Linux counterpart to bootstrap-fresh.sh. Where the
# mac script leans on Homebrew + `brew bundle`, this leans on apt + the
# per-language installers (fnm/rustup/pipx) that brew bundle would otherwise
# have provided. Steps that are macOS-only (Xcode CLT, TouchID, `defaults`,
# Dock, permissions checklist) are dropped; everything else reuses the same
# shared restore scripts under _scripts/.
#
# Usage after the repo is cloned (or clone it via step 3 below):
#   ~/code/dotfiles/_scripts/bootstrap-fresh-linux.sh
#
# Idempotent: every step checks state before acting.
#
# TODO before trusting this on a real box:
#   - Decide whether language managers should come from apt, official installers
#     (as below), or Homebrew-on-Linux. This uses official installers.
#   - secrets-restore.sh assumes the 1Password CLI (`op`) is present + signed in.

set -euo pipefail
if [ -z "${CODE_DIR:-}" ]; then
    _l="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/load.sh"
    if [ -r "$_l" ]; then
        # shellcheck source=../dotconf/.config/dotfiles/load.sh
        DOTFILES_KEEP_ENV=1 . "$_l"
    fi
fi

# HTTPS so a brand-new box with no SSH key yet can clone (the private repo will
# prompt for a GitHub PAT / use the gh credential helper). clone-repos.sh later
# pulls the personal repos over SSH once the agent is loaded.
DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/damsleth/dotfiles.git}"
DOTFILES_DIR="${DOTFILES_DIR:-${CODE_DIR:-$HOME/code}/dotfiles}"
DOTFILES_PRIVATE="${DOTFILES_PRIVATE:-$DOTFILES_DIR/private}"
# Leave empty to skip the hostname step (common on WSL / shared boxes).
HOSTNAME_DEFAULT="${HOSTNAME_DEFAULT:-}"

info()    { printf '\033[1;34m[boot]\033[0m %s\n' "$*"; }
success() { printf '\033[1;32m[ok]\033[0m   %s\n' "$*"; }
warn()    { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
err()     { printf '\033[1;31m[err]\033[0m  %s\n' "$*" >&2; }

find_restore_script() {
    local name="$1" candidate
    for candidate in "$DOTFILES_DIR/_scripts/$name" "$DOTFILES_PRIVATE/_scripts/$name"; do
        [[ -x "$candidate" ]] && { printf '%s\n' "$candidate"; return 0; }
    done
    return 1
}

# ----------------------------------------------------------------------------
# Sanity check
# ----------------------------------------------------------------------------
if [[ "$(uname -s)" != "Linux" ]]; then
    err "This script is Linux-only. For macOS, run bootstrap-fresh.sh."
    exit 1
fi
if command -v apk >/dev/null 2>&1; then
    PKG=apk     # Alpine (musl). Fresh Alpine has no bash: `apk add bash` first.
elif command -v apt-get >/dev/null 2>&1; then
    PKG=apt
else
    err "This script targets Debian/Ubuntu/WSL (apt) or Alpine (apk)."
    exit 1
fi

# Run as root directly when we already are (Alpine is often root-only, no sudo).
as_root() { if [[ $EUID -eq 0 ]]; then "$@"; else sudo "$@"; fi; }

# Keep sudo warm for the duration (same trick as the mac script).
if [[ $EUID -ne 0 ]]; then
    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
fi

# ----------------------------------------------------------------------------
# 1. Hostname (optional)
# ----------------------------------------------------------------------------
if [[ -n "$HOSTNAME_DEFAULT" ]] && command -v hostnamectl >/dev/null 2>&1; then
    current_hostname="$(hostnamectl --static 2>/dev/null || echo "")"
    if [[ "$current_hostname" != "$HOSTNAME_DEFAULT" ]]; then
        info "Setting hostname to $HOSTNAME_DEFAULT (was: ${current_hostname:-unset})"
        sudo hostnamectl set-hostname "$HOSTNAME_DEFAULT" || warn "hostnamectl failed (WSL?)"
    else
        success "Hostname already $HOSTNAME_DEFAULT"
    fi
else
    info "Skipping hostname step (HOSTNAME_DEFAULT unset or no hostnamectl)"
fi

# ----------------------------------------------------------------------------
# 2. Base apt prerequisites (what Xcode CLT + brew give you on mac)
# ----------------------------------------------------------------------------
info "Installing base prerequisites via $PKG"
if [[ $PKG == apk ]]; then
    as_root apk add --no-progress \
        git curl ca-certificates gnupg \
        stow build-base unzip \
        || warn "apk prerequisites reported an issue"
else
    as_root apt-get update
    as_root apt-get install -y \
        git curl ca-certificates gnupg \
        stow build-essential unzip \
        || warn "apt prerequisites reported an issue"
fi
success "Base prerequisites installed"

# ----------------------------------------------------------------------------
# 3. Clone dotfiles
# ----------------------------------------------------------------------------
if [[ ! -d "$DOTFILES_DIR/.git" ]]; then
    info "Cloning dotfiles to $DOTFILES_DIR"
    mkdir -p "$(dirname "$DOTFILES_DIR")"
    git clone "$DOTFILES_REPO" "$DOTFILES_DIR"
else
    info "dotfiles repo already present at $DOTFILES_DIR - pulling latest"
    git -C "$DOTFILES_DIR" pull --ff-only || warn "git pull failed - continuing"
fi

# ----------------------------------------------------------------------------
# 4. Stow symlinks + Linux apt/snap packages (shared bootstrap.sh)
# ----------------------------------------------------------------------------
# bootstrap.sh auto-detects Linux and runs the apt (bat, snapd) + snap
# (core, msedit) blocks plus the bat->batcat symlink (or, on Alpine, the apk
# block), then stows everything.
if [[ -x "$DOTFILES_DIR/bootstrap.sh" ]]; then
    info "Running bootstrap.sh (stow + Linux packages)"
    "$DOTFILES_DIR/bootstrap.sh"
else
    warn "bootstrap.sh not found or not executable"
fi

# ----------------------------------------------------------------------------
# 4a. Terminfo (xterm-kitty etc.)
# ----------------------------------------------------------------------------
# Compile bundled terminfo entries into ~/.terminfo so TERM=xterm-kitty resolves
# when you SSH in from kitty (otherwise `reset`, clear, tmux, less all fail with
# "unknown terminal type"). No-ops cleanly if the distro's ncurses already has it.
if [[ -x "$DOTFILES_DIR/_scripts/terminfo-restore.sh" ]]; then
    info "Restoring terminfo entries"
    "$DOTFILES_DIR/_scripts/terminfo-restore.sh" || warn "terminfo-restore.sh exited non-zero"
fi

# ----------------------------------------------------------------------------
# 5. Prime PATH for the remaining steps
# ----------------------------------------------------------------------------
# Stow just linked ~/.zshrc, but we're in bash - replicate the parts later
# steps need. No /opt/homebrew here (that's the mac path).
info "Priming PATH and version managers for the remaining steps"
export PATH="$HOME/bin:$HOME/.local/bin:$HOME/.cargo/bin:$HOME/.npm-packages/bin:$HOME/go/bin:/usr/local/bin:$PATH"
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"

# ----------------------------------------------------------------------------
# 6. Language runtime managers (brew bundle's job on mac)
# ----------------------------------------------------------------------------
# toolchains-restore.sh / lang-restore.sh expect fnm, rustup and pipx to exist.
# Install them here so those scripts aren't no-ops on a fresh box.
if ! command -v pipx >/dev/null 2>&1; then
    info "Installing pipx via $PKG"
    pipx_cmd=(apt-get install -y pipx); [[ $PKG == apk ]] && pipx_cmd=(apk add --no-progress pipx)
    if as_root "${pipx_cmd[@]}"; then
        pipx ensurepath || warn "pipx ensurepath failed"
    else
        warn "pipx install failed"
    fi
fi

# Alpine is musl: fnm's Node builds are glibc and will not run, so Node comes
# from apk instead (toolchains-restore.sh then warn-skips its fnm block).
if [[ $PKG == apk ]]; then
    command -v node >/dev/null 2>&1 || { info "Installing Node via apk (musl)"; as_root apk add --no-progress nodejs npm || warn "nodejs install failed"; }
elif ! command -v fnm >/dev/null 2>&1; then
    info "Installing fnm (official installer, --skip-shell so it won't edit stowed rc)"
    curl -fsSL https://fnm.vercel.app/install | bash -s -- --skip-shell || warn "fnm install failed"
    # The installer drops the binary in ~/.local/share/fnm but, with
    # --skip-shell, never puts it on PATH. The zsh fnm integration only loads
    # when `command -v fnm` succeeds, so symlink fnm into ~/.local/bin (already
    # exported by the dotfiles) - otherwise Node is unreachable in the user's
    # interactive shell on Linux. Mirrors the bat->batcat link.
    if [[ -x "$HOME/.local/share/fnm/fnm" ]]; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$HOME/.local/share/fnm/fnm" "$HOME/.local/bin/fnm"
    fi
    export PATH="$HOME/.local/bin:$HOME/.local/share/fnm:$PATH"
fi
if command -v fnm >/dev/null 2>&1; then
    eval "$(fnm env --shell bash)"
fi

if ! command -v rustup >/dev/null 2>&1; then
    info "Installing rustup (--no-modify-path so it won't edit stowed rc)"
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path || warn "rustup install failed"
    [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi

if ! command -v herdr >/dev/null 2>&1; then
    info "Installing herdr (official installer -> ~/.local/bin; brew provides it on mac)"
    curl -fsSL https://herdr.dev/install.sh | sh || warn "herdr install failed"
fi

# ----------------------------------------------------------------------------
# 7. Language toolchains (fnm LTS, rustup default, GOPATH)
# ----------------------------------------------------------------------------
if [[ -x "$DOTFILES_DIR/_scripts/toolchains-restore.sh" ]]; then
    info "Restoring language toolchains"
    "$DOTFILES_DIR/_scripts/toolchains-restore.sh" || warn "toolchains-restore.sh exited non-zero"
    if command -v fnm >/dev/null 2>&1; then
        eval "$(fnm env --shell bash)"   # re-eval now that a default Node exists
    fi
fi

# ----------------------------------------------------------------------------
# 8. pipx + npm global packages
# ----------------------------------------------------------------------------
if [[ -x "$DOTFILES_DIR/_scripts/lang-restore.sh" ]]; then
    info "Restoring pipx + npm globals"
    "$DOTFILES_DIR/_scripts/lang-restore.sh" || warn "lang-restore.sh exited non-zero"
fi

# ----------------------------------------------------------------------------
# 9. Secrets from 1Password (if op is installed + signed in)
# ----------------------------------------------------------------------------
secrets_restore="$(find_restore_script secrets-restore.sh || true)"
if [[ -n "$secrets_restore" ]]; then
    info "Restoring machine-local secrets from 1Password"
    "$secrets_restore" || warn "secrets-restore.sh exited non-zero"
fi

# ----------------------------------------------------------------------------
# 10. Clone personal repos referenced by ~/.local/bin symlinks
# ----------------------------------------------------------------------------
if [[ -x "$DOTFILES_DIR/_scripts/clone-repos.sh" ]]; then
    info "Cloning personal repos from overlay manifest"
    "$DOTFILES_DIR/_scripts/clone-repos.sh" || warn "clone-repos.sh exited non-zero (SSH agent loaded?)"
fi

# ----------------------------------------------------------------------------
# 11. Editable-install self-written tools from their ~/code clones
# ----------------------------------------------------------------------------
# Must run AFTER clone-repos.sh (needs the checkouts) and after pipx exists.
tools_restore="$(find_restore_script tools-restore.sh || true)"
if [[ -n "$tools_restore" ]]; then
    info "Editable-installing local tools"
    "$tools_restore" || warn "tools-restore.sh exited non-zero"
fi

# ----------------------------------------------------------------------------
# 12. Short-lived local-tool auth - intentionally NOT run here
# ----------------------------------------------------------------------------
# Auth tokens for private tools are deliberately left out of the orchestrator.
# Authenticate manually after bootstrap once private tools are installed.

# ----------------------------------------------------------------------------
# 13. Sanity-check the restore
# ----------------------------------------------------------------------------
if [[ -x "$DOTFILES_DIR/_scripts/verify-restore.sh" ]]; then
    echo
    info "Running verify-restore.sh..."
    "$DOTFILES_DIR/_scripts/verify-restore.sh" || warn "verify-restore reported failures - see above"
fi

# ----------------------------------------------------------------------------
# Done
# ----------------------------------------------------------------------------
cat <<EOF

$(success "Fresh Linux bootstrap complete.")

Remaining manual checks:
  1. Restart your shell or: exec zsh
  2. If on WSL, confirm systemd is enabled so snap packages (core, msedit) work.
  3. Ensure your SSH key / 1Password SSH agent is loaded if clone-repos.sh skipped repos.
  4. If anything failed in verify-restore.sh above, re-run: _scripts/verify-restore.sh
EOF
