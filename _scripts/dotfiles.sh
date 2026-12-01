#!/usr/bin/env bash
# dotfiles: one place to read and change settings across shells, terminals and apps.
#
#   dotfiles list                   every key, its value and the layer it comes from
#   dotfiles get KEY                print the effective value
#   dotfiles set KEY VALUE [--sync] write local.env (this machine) or personal.env
#                                   (--sync: dotfiles-private, all machines), then apply
#   dotfiles unset KEY [--sync]     remove the key from that layer, then apply
#   dotfiles edit [--sync]          open that layer in $EDITOR, then apply
#   dotfiles apply [NAME...]        run the renderers (all, or those matching NAME)
#   --no-apply                      with set/unset/edit: skip the apply (batch changes)
#
# Layers (later wins): ~/.config/dotfiles/defaults.d/*.env (public repo),
# personal.env (private repo), local.env (untracked). Renderers live in
# _scripts/apply.d/ of both repos and write each app's untracked overlay.
set -uo pipefail

self=$0
if [[ -L $self ]]; then t=$(readlink "$self"); [[ $t == /* ]] && self=$t || self="$(dirname "$self")/$t"; fi
self="$(cd "$(dirname "$self")" && pwd)/$(basename "$self")"
export DOTFILES_DIR="${DOTFILES_DIR:-$(cd "$(dirname "$self")/.." && pwd)}"
export DOTFILES_PRIVATE="${DOTFILES_PRIVATE:-$DOTFILES_DIR/private}"
export DOTCONF_LIB="$DOTFILES_DIR/_scripts/lib/dotconf.sh"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles"
LOCAL_ENV="$CONF_DIR/local.env"
PERSONAL_ENV="$DOTFILES_PRIVATE/dotconf/.config/dotfiles/personal.env"

die() { echo "dotfiles: $*" >&2; exit 2; }
load() {  # guarded: sourcing a missing file exits bash 3.2/sh even with `|| :`
  local f="$CONF_DIR/load.sh"
  [[ -r $f ]] || f="$DOTFILES_DIR/dotconf/.config/dotfiles/load.sh"
  # shellcheck source=../dotconf/.config/dotfiles/load.sh
  . "$f"
}
valid_key() { [[ $1 =~ ^[A-Z_][A-Z0-9_]*$ ]] || die "invalid key '$1' (use UPPER_SNAKE_CASE)"; }

pick_layer() {  # pick_layer SYNC(0|1): sets $layer (no subshell, so die exits)
  if [[ $1 == 1 ]]; then
    [[ -d $DOTFILES_PRIVATE ]] || die "--sync needs the private repo at $DOTFILES_PRIVATE"
    layer=$PERSONAL_ENV
  else
    layer=$LOCAL_ENV
  fi
}

# Replace FILE atomically with its content minus KEY, optionally plus
# KEY='VALUE' (single-quoted, so the value is literal: no $ expansion).
put_key() {  # put_key FILE KEY [VALUE]
  local file=$1 key=$2 tmp
  mkdir -p "$(dirname "$file")" && touch "$file" || die "cannot write $file"
  tmp=$(mktemp "$file.XXXXXX") || die "cannot write next to $file"
  { grep -v "^${key}=" "$file" || [[ $? == 1 ]]; } > "$tmp" || { rm -f "$tmp"; die "cannot read $file"; }
  if [[ $# -ge 3 ]]; then
    printf "%s='%s'\n" "$key" "$(printf '%s' "$3" | sed "s/'/'\\\\''/g")" >> "$tmp" \
      || { rm -f "$tmp"; die "cannot write $file"; }
  fi
  mv -f "$tmp" "$file" || { rm -f "$tmp"; die "cannot replace $file"; }
}

cmd_apply() {
  load
  local dir r name want hit rc=0 ran=0
  for dir in "$DOTFILES_DIR/_scripts/apply.d" "$DOTFILES_PRIVATE/_scripts/apply.d"; do
    for r in "$dir"/*.sh; do
      [[ -f $r ]] || continue
      name=$(basename "$r" .sh)
      if [[ $# -gt 0 ]]; then
        hit=0; for want in "$@"; do [[ $name == *"$want"* ]] && hit=1; done
        [[ $hit == 1 ]] || continue
      fi
      ran=$((ran + 1))
      if bash "$r"; then echo "  ok   $name"; else echo "  FAIL $name" >&2; rc=1; fi
    done
  done
  [[ $ran -gt 0 ]] || echo "dotfiles: no renderer matched" >&2
  return $rc
}

cmd_list() {  # bash 3.2 safe: no associative arrays
  local f key src
  load
  for f in "$CONF_DIR"/defaults.d/*.env "$CONF_DIR/personal.env" "$LOCAL_ENV"; do
    [[ -r $f ]] || continue  # absent optional layer must not fail the pipeline
    grep -oE '^[A-Z_][A-Z0-9_]*=' "$f" | sed "s|=\$|	${f#"$CONF_DIR"/}|"
  done | awk -F'\t' '{src[$1]=$2} END {for (k in src) print k "\t" src[k]}' | sort |
  while IFS=$'\t' read -r key src; do
    printf '%-28s %-40s %s\n' "$key" "${!key-}" "$src"
  done
}

sync=0; args=()
no_apply=0
for a in "$@"; do
  case $a in --sync) sync=1 ;; --no-apply) no_apply=1 ;; *) args+=("$a") ;; esac
done
maybe_apply() { [[ $no_apply == 1 ]] || cmd_apply; }
set -- ${args[@]+"${args[@]}"}

case "${1:-}" in
  list) cmd_list ;;
  get) [[ $# -eq 2 ]] || die "usage: dotfiles get KEY"; valid_key "$2"; load; printf '%s\n' "${!2-}" ;;
  set)
    [[ $# -eq 3 ]] || die "usage: dotfiles set KEY VALUE [--sync]"; valid_key "$2"
    pick_layer $sync; put_key "$layer" "$2" "$3"; echo "$2 -> ${layer/#$HOME/~}"; maybe_apply ;;
  unset)
    [[ $# -eq 2 ]] || die "usage: dotfiles unset KEY [--sync]"; valid_key "$2"
    pick_layer $sync; put_key "$layer" "$2"; maybe_apply ;;
  edit) pick_layer $sync; mkdir -p "$(dirname "$layer")"; touch "$layer"; "${EDITOR:-vi}" "$layer" && maybe_apply ;;
  apply) shift; cmd_apply "$@" ;;
  -h|--help|help|"") sed -n '2,15p' "$self" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command '$1' (see dotfiles --help)" ;;
esac
