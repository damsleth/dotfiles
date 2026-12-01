#!/usr/bin/env bash
# verify-restore.sh - sanity-check that a fresh-machine restore actually worked.
# Exits non-zero if any check fails. Safe to re-run.

set -uo pipefail
if [ -z "${CODE_DIR:-}" ] || [ -z "${OP_AGENT_SOCK:-}" ]; then
    _l="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/load.sh"
    if [ -r "$_l" ]; then
        # shellcheck source=../dotconf/.config/dotfiles/load.sh
        DOTFILES_KEEP_ENV=1 . "$_l"
    fi
fi
CODE_DIR="${CODE_DIR:-$HOME/code}"

# Match the PATH a fresh zsh would build, so we can test that tools are reachable
# even when this script is invoked from non-login contexts (eg. bootstrap-fresh.sh).
brew_prefix="${HOMEBREW_PREFIX:-$(brew --prefix 2>/dev/null || :)}"
if [[ -z "$brew_prefix" ]]; then
    for candidate in /opt/homebrew /usr/local /home/linuxbrew/.linuxbrew; do
        [[ -x "$candidate/bin/brew" ]] && { brew_prefix="$candidate"; break; }
    done
fi
export PATH="$HOME/.local/bin${brew_prefix:+:$brew_prefix/bin:$brew_prefix/sbin}:/usr/local/bin:$PATH"

DOTFILES_DIR="${DOTFILES_DIR:-$CODE_DIR/dotfiles}"
DOTFILES_PRIVATE="${DOTFILES_PRIVATE:-$DOTFILES_DIR/private}"
FAIL=0

# Several checks below are macOS-specific (Homebrew, mas/App Store, the macOS
# 1Password SSH agent socket path). On Debian/Ubuntu those would always "fail"
# since packages come from apt + snap, so they are skipped there.
IS_MACOS=0
[[ "$(uname -s)" == "Darwin" ]] && IS_MACOS=1

pass() { printf '\033[1;32m[ok]\033[0m   %s\n' "$*"; }
fail() { printf '\033[1;31m[fail]\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }
info() { printf '\033[1;34m[chk]\033[0m  %s\n' "$*"; }

check_cmd() {
    local cmd="$1"
    if command -v "$cmd" >/dev/null 2>&1; then pass "$cmd on PATH"
    else fail "$cmd missing from PATH"
    fi
}

if [[ $IS_MACOS -eq 1 ]]; then
    info "Homebrew packages match Brewfile"
    if [[ -f "$DOTFILES_DIR/Brewfile" ]] && command -v brew >/dev/null 2>&1; then
        if brew bundle check --file="$DOTFILES_DIR/Brewfile" >/dev/null 2>&1; then
            pass "brew bundle check clean"
        else
            fail "brew bundle check found missing items - run: brew bundle --file=$DOTFILES_DIR/Brewfile"
        fi
    else
        fail "Brewfile or brew not found"
    fi
else
    info "Homebrew/Brewfile check skipped (macOS only; Linux uses apt + snap)"
fi

info "Core CLIs on PATH"
for c in stow git gh op nvim jq fzf rg fd bat eza btop starship; do
    check_cmd "$c"
done

info "Secrets + accounts"
mas_signed_in() {
    # `mas account` was removed in v2 and `mas config`'s "store" field is the
    # ISO country code (NO = Norway, not "not signed in"). `mas list` proves
    # sign-in conclusively; fall back to the iTunes account plist for fresh
    # machines with no purchases yet.
    mas list 2>/dev/null | grep -q . && return 0
    defaults read ~/Library/Preferences/MobileMeAccounts.plist 2>/dev/null \
        | grep -q "AccountID =" && return 0
    return 1
}
# ~/.config/zsh/.env is restored on every platform.
if [[ -f "$HOME/.config/zsh/.env" ]]; then
    pass "$HOME/.config/zsh/.env present"
else
    fail "$HOME/.config/zsh/.env missing (run: _scripts/secrets-restore.sh)"
fi
if [[ $IS_MACOS -eq 1 ]]; then
    if command -v mas >/dev/null 2>&1 && mas_signed_in; then
        pass "mas signed in"
    else
        fail "mas is not signed in - App Store apps may be missing"
    fi
    if [[ -S "${OP_AGENT_SOCK:-$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock}" ]]; then
        pass "1Password SSH agent socket present"
    else
        fail "1Password SSH agent socket missing"
    fi
fi

info "Core CLIs on PATH"
for c in git stow zsh; do
    check_cmd "$c"
done

info "SSH config + GitHub auth"
if [[ -L "$HOME/.ssh/config" ]] || [[ -f "$HOME/.ssh/config" ]]; then
    pass "$HOME/.ssh/config present"
else
    fail "$HOME/.ssh/config missing"
fi
if [[ -f "$HOME/.ssh/id_ed25519" ]]; then
    pass "$HOME/.ssh/id_ed25519 present"
else
    fail "$HOME/.ssh/id_ed25519 missing (run: _scripts/secrets-restore.sh)"
fi
# BatchMode=yes refuses unknown hosts, so pre-seed github.com first.
if ! ssh-keygen -F github.com >/dev/null 2>&1; then
    ssh-keyscan -H github.com >> "$HOME/.ssh/known_hosts" 2>/dev/null || true
fi
if ssh -o BatchMode=yes -o ConnectTimeout=5 -T git@github.com 2>&1 | grep -q "successfully authenticated"; then
    pass "github SSH auth ok"
else
    fail "github SSH auth not working (load private key into 1Password agent)"
fi

info "pipx + npm global packages installed"
if command -v pipx >/dev/null 2>&1 && [[ -f "$DOTFILES_DIR/_scripts/pipx-packages.txt" ]]; then
    installed="$(pipx list --short 2>/dev/null | awk '{print $1}')"
    while IFS= read -r pkg; do
        pkg="${pkg%%#*}"; pkg="$(echo "$pkg" | xargs)"
        [[ -z "$pkg" ]] && continue
        if echo "$installed" | grep -qx "$pkg"; then
            pass "pipx $pkg"
        else
            fail "pipx $pkg missing"
        fi
    done < "$DOTFILES_DIR/_scripts/pipx-packages.txt"
fi
if command -v npm >/dev/null 2>&1 && [[ -f "$DOTFILES_DIR/_scripts/npm-globals.txt" ]]; then
    installed_npm="$(npm list -g --depth=0 --json 2>/dev/null | jq -r '.dependencies | keys[]' 2>/dev/null)"
    while IFS= read -r pkg; do
        pkg="${pkg%%#*}"; pkg="$(echo "$pkg" | xargs)"
        [[ -z "$pkg" ]] && continue
        if echo "$installed_npm" | grep -qx "$pkg"; then
            pass "npm $pkg"
        else
            fail "npm $pkg missing"
        fi
    done < "$DOTFILES_DIR/_scripts/npm-globals.txt"
fi

repos_file=""
for cand in "$DOTFILES_PRIVATE/_scripts/repos.txt" "$DOTFILES_DIR/_scripts/repos.txt"; do
    [[ -f "$cand" ]] && { repos_file="$cand"; break; }
done

if [[ -n "$repos_file" ]]; then
    info "Private repos cloned"
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(echo "$line" | xargs)"
        [[ -z "$line" ]] && continue
        spec="$(echo "$line" | awk '{print $1}')"
        override="$(echo "$line" | awk '{print $2}')"
        repo_name="${spec##*/}"
        target="$CODE_DIR/${override:-$repo_name}"
        if [[ -d "$target/.git" ]]; then pass "$target"
        else fail "$target missing (run: _scripts/clone-repos.sh)"
        fi
    done < "$repos_file"
else
    info "No private repos manifest found; skipping repo clone checks"
fi

echo
if [[ $FAIL -eq 0 ]]; then
    printf '\033[1;32m[done] all checks passed\033[0m\n'
    exit 0
else
    printf '\033[1;31m[done] %d check(s) failed\033[0m\n' "$FAIL"
    exit 1
fi
