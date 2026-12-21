#!/usr/bin/env bash
# lowmem.sh - free as much RAM as possible before a big model load (macOS)
#
#   lowmem                 dry run: memory in use + what would be stopped
#   lowmem run             stop it, wait, show before/after and what respawned
#   lowmem restore         bring back what `run` stopped
#
# Never touches anything matching $PROTECT, nor a parent of such a process
# (so the terminal hosting an agent session is safe too).
# Edit the lists below to taste; they are the whole configuration.

set -euo pipefail
[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS only"; exit 0; }

# Case-insensitive regex over full command lines.
PROTECT='tailscale|1password|claude|codex|agy|antigravity|(^|[/ ])t3([ /]|$)|t3 ?code|draw ?things|grpcservercli|kitty|iterm|terminal\.app|ghostty|wezterm|alacritty|tmux'
# Visible apps that stay open (input tools, keep-awake). Everything else visible is quit.
KEEP_APPS='^(Finder|Amphetamine|Rectangle|Karabiner.*)$'
# Menu-bar apps: quit, reopened by `restore`. To keep one, add it to PROTECT.
APPS=("Speakd" "Maccy" "Ollama")
# Plain kill: on-demand helpers and leftovers. Whatever respawns is reported.
# Measured 2026-12 and left out on purpose, they respawn at once, same size or bigger:
# Spotlight, ControlCenter, NotificationCenter, studentd, talagentd, chronod, suggestd,
# and the video wallpaper pair (Aerial extension + VTDecoderXPCService, ~1 GB:
# the lever there is a static wallpaper). TGOnDeviceInferenceProviderService
# (Apple Intelligence, ~250 MB) is not ours to kill without sudo.
KILL=("Activity Monitor" "ibtoold" "TextThumbnailExtension")
# Kill so launchd restarts them lean (Finder: ~370 MB -> ~55 MB).
RESTART=("Finder")
# brew services: stopped, started again by `restore`.
BREW=("tor")
SETTLE=${LOWMEM_SETTLE:-20}   # seconds to wait before re-measuring

STATE="${XDG_STATE_HOME:-$HOME/.local/state}/lowmem/restore"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

cmd=dry
for a in "$@"; do
    case "$a" in
        run|restore) cmd=$a ;;
        *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
    esac
done

# App + wired + compressed, in MB: what Activity Monitor calls "Memory Used".
# File cache is left out, the kernel gives it up on demand.
used_mb() {
    vm_stat | awk '
        /page size of/           { ps = $8 }
        /^Anonymous pages/       { a = $3 }
        /^Pages purgeable/       { p = $3 }
        /^Pages wired down/      { w = $4 }
        /occupied by compressor/ { c = $5 }
        END { printf "%d\n", (a - p + w + c) * ps / 1048576 }'
}

snapshot() {
    # phys footprint per pid (includes compressed pages; RSS does not)
    top -l 1 -stats pid,mem | awk '$1 ~ /^[0-9]+$/ {
        m = $2; sub(/[+-]$/, "", m); u = substr(m, length(m)); v = m + 0
        if (u == "G") v *= 1024; else if (u == "K") v /= 1024; else if (u == "B") v = 0
        printf "%s %d\n", $1, v }' > "$tmp/mem"
    ps -axo pid=,comm= > "$tmp/comm"
    # protected = every pid whose args match, plus all its ancestors
    ps -axo pid=,ppid=,args= | awk -v re="$PROTECT" '
        { par[$1] = $2; a = $0; sub(/^ *[0-9]+ +[0-9]+ +/, "", a)
          if (tolower(a) ~ re) hit[$1] = 1 }
        END { for (p in hit) { q = p; while (q > 1 && !(q in out)) { out[q] = 1; q = par[q] } }
              for (p in out) print p }' > "$tmp/protected"
}

# pids whose executable basename is exactly $1, minus protected ones
pids_of() {
    awk -v n="$1" '{ pid = $1; c = $0; sub(/^ *[0-9]+ +/, "", c); sub(/.*\//, "", c)
                     if (c == n) print pid }' "$tmp/comm" | grep -vxFf "$tmp/protected" || true
}

mb_of() {  # total footprint of the pids on stdin
    awk 'NR == FNR { m[$1] = $2; next } { s += m[$1] } END { print s + 0 }' "$tmp/mem" -
}

protected_name() { grep -qiE "$PROTECT|$KEEP_APPS" <<< "$1"; }

# rows: action<TAB>name<TAB>MB<TAB>pids
plan() {
    local n pids
    row() { pids=$(pids_of "$2"); [[ -n "$pids" ]] || return 0
            printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$(echo "$pids" | mb_of)" "$(echo $pids)"; }
    osascript -e 'tell application "System Events" to get name of (processes where background only is false)' 2>/dev/null |
        tr ',' '\n' | sed 's/^ *//' > "$tmp/visible" || true
    while IFS= read -r n; do
        [[ -n "$n" ]] || continue
        protected_name "$n" && continue
        grep -qxF "$n" < <(printf '%s\n' "${KILL[@]}") && continue
        row quit "$n"
    done < "$tmp/visible"
    for n in "${APPS[@]}";    do protected_name "$n" || row quit "$n"; done
    for n in "${KILL[@]}";    do row kill "$n"; done
    for n in "${RESTART[@]}"; do row restart "$n"; done
    if command -v brew >/dev/null; then
        for n in "${BREW[@]}"; do
            brew services list 2>/dev/null | awk -v n="$n" '$1 == n && $2 == "started" { f = 1 } END { exit !f }' || continue
            pids=$(pids_of "$n"); printf 'brew\t%s\t%s\t%s\n' "$n" "$(echo "$pids" | mb_of)" "$(echo $pids)"
        done
    fi
}

show() { sort -t$'\t' -k3,3nr "$1" | awk -F'\t' '{ printf "  %-8s %6d MB  %s\n", $1, $3, $2; s += $3 }
                                               END { printf "  %-8s %6d MB\n", "total", s }'; }

case "$cmd" in
restore)
    [[ -f "$STATE" ]] || { echo "nothing to restore"; exit 0; }
    sort -u "$STATE" | while IFS=$'\t' read -r kind name; do
        echo "start $name"
        case "$kind" in
            app)  open -ga "$name" || true ;;
            brew) brew services start "$name" >/dev/null || true ;;
        esac
    done
    rm -f "$STATE"
    ;;
dry|run)
    snapshot; plan > "$tmp/plan"
    before=$(used_mb)
    echo "in use: $before MB of $(( $(sysctl -n hw.memsize) / 1048576 )) MB"
    show "$tmp/plan"
    [[ "$cmd" == run ]] || { echo "dry run. 'lowmem run' to do it."; exit 0; }

    mkdir -p "$(dirname "$STATE")"
    while IFS=$'\t' read -r action name _ pids; do
        case "$action" in
            quit) printf 'app\t%s\n' "$name" >> "$STATE"
                  osascript -e "tell application \"$name\" to quit" >/dev/null 2>&1 || kill $pids 2>/dev/null || true ;;
            brew) printf 'brew\t%s\n' "$name" >> "$STATE"
                  brew services stop "$name" >/dev/null || true ;;
            *)    kill $pids 2>/dev/null || true ;;   # TERM; root-owned ones are skipped
        esac
    done < "$tmp/plan"

    echo "waiting ${SETTLE}s for things to settle (and respawn)"
    sleep "$SETTLE"
    after=$(used_mb)
    snapshot; plan > "$tmp/after"
    echo "in use: $after MB  (freed $(( before - after )) MB)"
    if [[ -s "$tmp/after" ]]; then echo "still running or respawned:"; show "$tmp/after"; fi
    [[ -f "$STATE" ]] && echo "'lowmem restore' brings back: $(sort -u "$STATE" | cut -f2 | paste -sd, -)"
    ;;
esac
