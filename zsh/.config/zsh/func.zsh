# ~/.config/zsh/functions.zsh

# Cool And Useful Functions™️ for ghostty/kitty+zsh
# Written by @damsleth and found around the web
# Most recent additions at the top
# Last updated 2026-09-12

# NOTE: personal/host-specific functions (kswon, serveDT, …) live
# in the private overlay's ~/.config/zsh/local.zsh, not here. See _main.zsh.

# torsh = subshell with proxy env vars pointed at Tor's SOCKS port (socks5h: DNS via Tor too).
# torsocks can't wrap SIP-protected binaries (/bin/zsh, /usr/bin/curl) on macOS.
# Only tools that honour *_PROXY are covered; others still connect directly.
torsh() {
  local p=socks5h://127.0.0.1:${TOR_SOCKS_PORT:-9050}
  ALL_PROXY=$p HTTPS_PROXY=$p HTTP_PROXY=$p all_proxy=$p https_proxy=$p http_proxy=$p \
    NO_PROXY=localhost,127.0.0.1 no_proxy=localhost,127.0.0.1 zsh "$@"
}

# kitty/ghostty set TERM=xterm-kitty / xterm-ghostty, which breaks PSReadLine's
# line redraw (ghost-typed suggestions, dead backspace). Force xterm-256color
# for pwsh only, since .NET's terminfo detection runs once at process start.
pwsh() { TERM=xterm-256color command pwsh "$@" }

# q = ask codex a question.
# uses the lightest gpt model with no reasoning effort to get fast responses
# e.g. codex -s read-only --skip-git-repo-check e "hello"
# approval_policy goes after `exec`: the top-level --ask-for-approval doesn't reach the exec thread and triggers a stderr warning
unalias q 2>/dev/null


# extremely minimalist q function for fast responses
  q() {
    setopt localoptions pipefail
    (( $+commands[codex] && $+commands[jq] )) || { echo 'q: codex and jq are required' >&2; return 1; }

    command codex \
      --model "${MODEL_CODEX:-gpt-6-luna}" \
      --config model_reasoning_effort=none \
      --config project_doc_max_bytes=0 \
      --config skills.max_context_tokens=1 \
      --config features.hooks=false \
      --disable plugins \
      --disable apps \
      --disable memories \
      --disable multi_agent \
      --disable personality \
      --disable browser_use \
      --disable in_app_browser \
      --disable computer_use \
      --disable image_generation \
      --disable goals \
      --disable shell_tool \
      --disable sleep_tool \
      --disable skill_search \
      --sandbox read-only \
      exec \
      --config 'approval_policy="never"' \
      --ephemeral \
      --ignore-user-config \
      --ignore-rules \
      --skip-git-repo-check \
      -C "${TMPDIR:-/tmp}" \
      --json \
      "$*" |
      command jq -r '
        select(
          .type == "item.completed"
          and .item.type == "agent_message"
        )
        | .item.text
      '
  }
alias q='noglob q' # prevent glob expansion to allow passing arguments with * and other special characters without quoting

toggle_low_power_mode() {
    case "$1" in
        1 | on)
            sudo pmset -a powermode 1
            echo "Low power mode on"
        ;;
        0 | off)
            sudo pmset -a powermode 0
            echo "Low power mode off"
        ;;
        *)
            if [ "$(pmset -g | grep 'powermode' | grep -o '[0-9]*')" -eq 1 ]; then
                sudo pmset -a powermode 0
                echo "Low power mode off"
            else
                sudo pmset -a powermode 1
                echo "Low power mode on"
            fi
        ;;
    esac
}

compresspdf() {
    gs -sDEVICE=pdfwrite -dNOPAUSE -dQUIET -dBATCH -dPDFSETTINGS=/${3:-"screen"} -dCompatibilityLevel=1.4 -sOutputFile="$2" "$1"
}

pruneLocal() {
    git fetch -p
    git worktree prune
    # for-each-ref, not `git branch -vv`: the latter prefixes worktree-held
    # branches with '+' (and the current one with '*'), which awk $1 would eat
    git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads |
        awk '$2 == "[gone]" { print $1 }' |
        while read -r branch; do
            git branch -D "$branch"
        done
}

mic() {
    [[ $OSTYPE == darwin* ]] || { echo 'mic: macOS only' >&2; return 1; }
    if [[ ! $@ ]]; then
        if [[ $(osascript -e "input volume of (get volume settings)") -gt 0 ]]; then
            echo "mic off"
            osascript -e "set volume input volume 0"
        else
            echo "mic on"
            osascript -e "set volume input volume 100"
        fi
    else
        if [[ $1 == "on" ]]; then
            echo "mic on"
            osascript -e "set volume input volume 100"
        elif [[ $1 == "off" ]]; then
            echo "mic off"
            osascript -e "set volume input volume 0"
        elif [[ $1 =~ ^[0-9]+$ ]]; then
            local v=$1
            (( v > 100 )) && v=100
            (( v < 0 )) && v=0
            osascript -e "set volume input volume $v"
            echo "mic set to $v%"
        else
            echo "specify either 'on', 'off', a number or nothing"
        fi
    fi
}

countdown() {
    local OLD_IFS="${IFS}"
    IFS=":"
    local ARR=( $1 )
    local SECONDS=$((  (ARR[0] * 60 * 60) + (ARR[1] * 60) + ARR[2]  ))
    local START=$(date +%s)
    local END=$((START + SECONDS))
    local CUR=$START
    while [[ $CUR -lt $END ]]
    do
        CUR=$(date +%s)
        LEFT=$((END-CUR))
        printf "\r%02d:%02d:%02d" \
        $((LEFT/3600)) $(( (LEFT/60)%60)) $((LEFT%60))
        sleep 1
    done
    IFS="${OLD_IFS}"
    osascript -e 'display notification "'"$3"'" with title "'$2'"'
}

serve(){
    hostname="${1:=$(whoami)}"
    port="${2:=${SERVE_PORT:-8081}}"
    (trap 'kill 0' SIGINT; hs -p $port -s & lt -p $port -s $hostname -l "127.0.0.1" -o --print-requests)
}

serve-node(){
    hostname="${1:=$(whoami)}"
    port="${2:=${SERVE_PORT:-8081}}"
    (trap 'kill 0' SIGINT; node -p ${2} -s & lt -p ${2} -s ${1} -l "127.0.0.1" -o --print-requests)
}

serve-npm(){
    echo "this command runs 'npm start' and localtunnel with the specified hostname (default '$(whoami)')"
    echo "make sure your npm start script runs node on ${SERVE_NPM_PORT:-8082}"
    hostname="${1:=$(whoami)}"
    (trap 'kill 0' SIGINT; npm start & lt -p "${SERVE_NPM_PORT:-8082}" -s ${1} -l "127.0.0.1" -o --print-requests)
}

pipe(){
    stuff="${1:=./index.html}"
    hostname="${2:=$(whoami)}"
    port="${3:=${PIPE_PORT:-8000}}"
    (trap 'kill 0' SIGINT; ncat -lkp ${3} 127.0.0.1 --sh-exec "printf 'HTTP/1.1 200\n\n<h1>';cat ${1}" & lt -p ${3} -s ${2} -l "127.0.0.1" -o)
}

kp(){
    local pid=$(ps -ef | sed 1d | eval "fzf -e ${FZF_DEFAULT_OPTS} -m --header='[kill:process]'" | awk '{print $2}')
    if [ "x$pid" != "x" ]
    then
        echo $pid | xargs kill -${1:-9}
        kp
    fi
}

sms(){
    [[ $OSTYPE == darwin* ]] || { echo 'sms: macOS only' >&2; return 1; }
    recipient="${1}"
    message="${2}"
cat<<EOF | osascript - "${recipient}" "${message}"
on run {targetBuddyPhone, targetMessage}
    tell application "Messages"
        set targetService to 1st service whose service type = iMessage
        set targetBuddy to buddy targetBuddyPhone of targetService
        send targetMessage to targetBuddy
    end tell
end run
EOF
}

msg(){
    limit=20
    if [ ! -z $1 ]; then limit=$1; fi;
    sqlite3 -line ~/Library/Messages/chat.db "SELECT m.ROWID, text, MAX(date) lastMessageDate, is_from_me, h.id FROM message m INNER JOIN handle h ON h.ROWID=m.handle_id WHERE is_from_me = 0 GROUP BY h.ROWID LIMIT $limit " | sed -E -n '/ROWID = |is_from_me = |lastMessageDate = /'\!p | sed -e 's/text = /----\n\n/g' -e 's/id = //g' -e 's/^ *//g' -e 's/^\n//g'
}

allmsg(){
    sqlite3 -line ~/Library/Messages/chat.db "SELECT m.ROWID, text, MAX(date) lastMessageDate, is_from_me, h.id FROM message m INNER JOIN handle h ON h.ROWID=m.handle_id WHERE is_from_me = 0 GROUP BY h.ROWID" | sed -E -n '/ROWID = |is_from_me = |lastMessageDate = /'\!p | sed -e 's/text = //g' -e 's/id = //g' -e 's/^ *//g' -e 's/^\n//g'
}

otp() {
    if [[ -z "$1" ]]; then provider="microsoft"; else provider=$1; fi
    otp=$(sqlite3 -line ~/Library/Messages/chat.db "SELECT m.ROWID, text, MAX(date) lastMessageDate, h.id FROM message m INNER JOIN handle h ON h.ROWID=m.handle_id WHERE id = '$provider'" | grep text | grep -oE '[0-9]{6}')
    echo $otp | pbcopy
    echo "$otp"
    echo "otp copied to clipboard"
}

watt() {
    [[ $OSTYPE == darwin* ]] || { echo 'watt: macOS only' >&2; return 1; }
    info=$(ioreg -w 0 -f -r -c AppleSmartBattery)
    voltage=$(echo $info | grep '"Voltage" = ' | grep -oE '[0-9]+')
    amp=$(echo $info | grep '"Amperage" = ' | grep -oE '[0-9]+')
    amp=$(bc <<< "if ($amp >= 2^63) $amp - 2^64 else $amp")
    watts="$(( (voltage / 1000.0) * (amp / 1000.0) ))"
    printf "%.3f\n" $watts
}

logpower(){
  while true;
  do
    output=$(power);
    if [ "$output" != "$prev_output" ];
    then
        if [ "$1" = "-t" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') - $output";
        else
            echo "$output";
        fi
        prev_output="$output";
    fi;
    sleep 60;
done
}

# fzf function to find executable files in the PATH and run them
fp(){
local loc=$(echo $PATH | sed -e $'s/:/\\\n/g' | eval "fzf ${FZF_DEFAULT_OPTS} --header='[find:path]'")
if [[ -d $loc ]]; then
    echo "$(rg --files $loc | rev | cut -d"/" -f1 | rev)" | eval "fzf ${FZF_DEFAULT_OPTS} --header='[find:exe] => ${loc}' >/dev/null"
    fp
fi
}

# make directory and change into it
mkd() {
mkdir -p "$@" && cd "$_";
}

# print all 256 colors with their codes
allcolors(){
for i in {0..255}; do print -Pn "%K{$i}  %k%F{$i}${(l:3::0:)i}%f " ${${(M)$((i%6)):#3}:+$'\n'}; done
}

randfile() {
  # Usage: randfile <directory>
  # if no directory is specified, it defaults to the current directory
  # non recursive, only files directly in the specified directory are considere
  dir="${1:-.}" && echo $(find "$dir" -maxdepth 1 -type f | shuf -n 1)
}

# wallpaper function that accepts color names or file paths
wallpaper(){
[[ $OSTYPE == darwin* ]] || { echo 'wallpaper: macOS only' >&2; return 1; }
# show help if -h or --help is passed
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  echo "wallpaper function that accepts color names or file paths"
  return 0
fi
# normalize input to lowercase for matching
input="${1:-$(if (( $+commands[appearance] )); then appearance; else echo light; fi)}"
case "$input" in dark) input="${WALLPAPER_DARK:-Black}" ;; light) input="${WALLPAPER_LIGHT:-Aerial 4}" ;; esac
input_lc=$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')
colors="black|cyan|silver|teal|stone|plum|ocher|gold|electric blue"

# Aerial 4 is an app extension, not a file, so osascript can't set it:
# copy each screen's Idle (screensaver) choice into its Desktop slot instead.
if [[ "$input_lc" == "aerial 4" ]]; then
    python3 -I - "$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist" <<'PY' && killall WallpaperAgent
import plistlib, sys
f = sys.argv[1]
p = plistlib.load(open(f, "rb"))
def walk(d):
    for v in d.values():
        if isinstance(v, dict):
            if "Desktop" in v and "Idle" in v:
                v["Desktop"]["Content"] = v["Idle"]["Content"]
            walk(v)
walk(p)
plistlib.dump(p, open(f, "wb"), fmt=plistlib.FMT_BINARY)
PY
    return
fi

if [[ "$input_lc" =~ ^($colors)$ ]]; then
    # capitalize only the first letter of the normalized color (e.g. "electric blue" -> "Electric blue")
    first_char=$(printf '%s' "${input_lc:0:1}" | tr '[:lower:]' '[:upper:]')
    rest="${input_lc:1}"
    cap="${first_char}${rest}"
    wp="/System/Library/Desktop Pictures/Solid Colors/${cap}.png"
else
    wp="$input"
fi

osascript -e 'tell application "System Events" to set picture of every desktop to "'$wp'"'
}

jwt-decode() {
  printf '%s' "$1" | python3 -c '
import sys, base64, json

token = sys.stdin.read()
parts = token.split(".")

for i, label in enumerate(["Header", "Payload"]):
    if i >= len(parts):
        break
    part = parts[i]
    part += "=" * (4 - len(part) % 4)
    try:
        decoded = base64.urlsafe_b64decode(part)
        print(f"=== {label} ===")
        print(json.dumps(json.loads(decoded), indent=2))
    except Exception as e:
        print(f"Error decoding {label}: {e}", file=sys.stderr)
'
}

# ULTRATHINK
ut(){
python3 - <<'PY'
s="ultrathink"
colors=[31,33,32,36,34,35]
for i,ch in enumerate(s):
    c=colors[i%len(colors)]
    print(f"\033[{c}m{ch}\033[0m", end="")
print()
PY
}

edgeProfiles(){
  [[ -r "$HOME/Library/Application Support/Microsoft Edge/Local State" ]] || { echo 'edgeProfiles: Edge profile data not found' >&2; return 1; }
  jq -r '.profile.info_cache | to_entries[] |
    "\(.key)\t\(.value.user_name // "-")\t\(.value.name // "-")"' \
    "$HOME/Library/Application Support/Microsoft Edge/Local State"
}

transfer(){
if [ $# -eq 0 ];
  then echo "No arguments specified.\nUsage:\n transfer <file|directory>\n ... | transfer <file_name>" >&2;
  return 1;
fi;
if tty -s;
  then file="$1";file_name=$(basename "$file");
  if [ ! -e "$file" ];
    then echo "$file: No such file or directory" >&2;
    return 1;
  fi;
    if [ -d "$file" ];
      then file_name="$file_name.zip" ,;(cd "$file"&&zip -r -q - .)|curl --progress-bar --upload-file "-" "https://transfer.sh/$file_name"|tee /dev/null,;
    else cat "$file"|curl --progress-bar --upload-file "-" "https://transfer.sh/$file_name"|tee /dev/null;
    fi;
  else file_name=$1;curl --progress-bar --upload-file "-" "https://transfer.sh/$file_name"|tee /dev/null;
fi;
}

# Resolve appearance before starting lf; its previewer cannot query the terminal.
term_bg () {
    case ${APPEARANCE:-auto} in
        dark|light) print -r -- "$APPEARANCE"; return ;;
    esac
    local r ch
    local -a c
    if [[ -t 0 ]]; then
        printf '\e]11;?\a' > /dev/tty
        while read -rs -k1 -t 0.2 ch < /dev/tty; do
            [[ $ch == $'\a' || $ch == '\' ]] && break
            r+=$ch
        done
        if [[ $r == *rgb:* ]]; then
            c=(${(s:/:)${r#*rgb:}})
            if (( ${#c} == 3 )) && [[ $c[1] == [[:xdigit:]][[:xdigit:]](|[[:xdigit:]][[:xdigit:]]) && $c[2] == [[:xdigit:]][[:xdigit:]](|[[:xdigit:]][[:xdigit:]]) && $c[3] == [[:xdigit:]][[:xdigit:]](|[[:xdigit:]][[:xdigit:]]) ]]; then
                local -i R=16#${c[1][1,2]} G=16#${c[2][1,2]} B=16#${c[3][1,2]}
                (( 299*R + 587*G + 114*B > 127500 )) && print light || print dark
                return
            fi
        fi
    fi
    if (( $+commands[appearance] )); then
        appearance
    elif [[ $OSTYPE == darwin* ]] && [[ $(defaults read -g AppleInterfaceStyle 2>/dev/null) == Dark ]]; then
        print dark
    else
        print light
    fi
}

# change directory to the last directory visited in lf. Has to be a shell
# function: a child process can't change its parent shell's cwd. Output that
# isn't a directory (lf -version, -doc) is printed instead of cd'd into.
# LF_BG tells lf's previewer whether the terminal is light or dark.
lf () {
    local out
    out="$(LF_BG=$(term_bg) command lf -print-last-dir "$@")" || return
    if [[ -d $out ]]; then
        cd -- "$out"
    elif [[ -n $out ]]; then
        print -r -- "$out"
    fi
}

# get the current working directory of a process by its PID (Linux has a pwdx of its own; keep it where lsof is missing)
(( $+commands[lsof] )) && pwdx() {
  # note: NF is the number of columns, so $NF gives us the last column
  lsof -a -p $1 -d cwd -n | tail -1 | awk '{print $1, "\t", $NF}'
}

# get the current working directory of a process listening to a port
portpwdx() {
  # pid=$(lsof -i :5858 | tail -1 | perl -pe 's/[^\s]+\s+([^\s]+)\s.*/$1/')
  pid=$(lsof -i :$1 | tail -1 | perl -pe 's/[^\s]+\s+([^\s]+)\s.*/$1/')
  if [[ ! -z $pid ]]; then
    echo $pid
    pwdx $pid
    return 0
  else
    echo "No process listening to port $1"
    return -1
  fi
}