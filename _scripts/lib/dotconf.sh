# shellcheck shell=bash
# dotconf.sh: helpers for `dotfiles apply` renderers (_scripts/apply.d/*.sh).
# Renderers run under bash with the settings layers exported, plus DOTFILES_DIR,
# DOTFILES_PRIVATE and DOTCONF_LIB (this file); they `. "$DOTCONF_LIB"`.

# dc_write FILE CONTENT: write only when the content differs (keeps mtimes and
# app file watchers quiet); creates parent dirs; replaces a symlink with a file;
# keeps the existing file's mode (app configs are often 0600).
dc_write() {
  local file=$1 content=$2 tmp
  mkdir -p "$(dirname "$file")"
  if [[ -f $file && ! -L $file ]] && [[ "$(cat "$file")" == "$content" ]]; then return 0; fi
  tmp=$(mktemp "$file.XXXXXX")  # unique: parallel applies (both repos' post-merge) can't collide
  [[ -e $file ]] && cp -pL "$file" "$tmp"
  printf '%s\n' "$content" > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

# dc_materialize FILE [REPO REL]: turn a stow symlink into a real file the app
# owns. If the link dangles because REPO stopped tracking REL, recover the last
# tracked content from git so pulling the untrack commit loses nothing.
dc_materialize() {
  local file=$1 repo=${2:-} rel=${3:-} rev tmp
  [[ -L $file ]] || return 0
  tmp=$(mktemp "$file.XXXXXX")
  if [[ -e $file ]]; then
    cp -pL "$file" "$tmp" && mv -f "$tmp" "$file" || rm -f "$tmp"
    return
  fi
  if [[ -n $repo && -n $rel ]] \
     && rev=$(git -C "$repo" log -n1 --diff-filter=D --format=%H -- "$rel" 2>/dev/null) && [[ -n $rev ]] \
     && git -C "$repo" show "$rev^:$rel" > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$file"
    return
  fi
  rm -f "$tmp" "$file"
  [[ -z $repo ]] || echo "dc_materialize: could not recover $file from $repo history; dropped the dangling link" >&2
}

# dc_json_merge BASE LIVE [REPO REL]: deep-merge the tracked BASE json into the
# app-owned LIVE file. BASE wins on the keys it sets (arrays are replaced, not
# unioned); every other key stays as the app wrote it. A missing LIVE is seeded
# from BASE; an unparsable LIVE is left alone and reported.
dc_json_merge() {
  local base=$1 live=$2 merged
  dc_materialize "$live" "${3:-}" "${4:-}"
  if [[ ! -s $live ]]; then mkdir -p "$(dirname "$live")"; cp "$base" "$live"; return; fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "dc_json_merge: jq not installed; $live kept as is (install jq, then: dotfiles apply)" >&2
    return 0
  fi
  if ! merged=$(jq -s '.[0] * .[1]' "$live" "$base"); then
    echo "dc_json_merge: $live is not valid JSON; left unchanged" >&2
    return 1
  fi
  dc_write "$live" "$merged"
}

# dc_seed SRC DST [REPO REL]: copy SRC to DST only when DST does not exist
# (after materializing/recovering it).
dc_seed() {
  dc_materialize "$2" "${3:-}" "${4:-}"
  [[ -e $2 ]] || { mkdir -p "$(dirname "$2")"; cp "$1" "$2"; }
}
