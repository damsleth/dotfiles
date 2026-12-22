# ~/.config/zsh/aliases.zsh
# General Aliases

alias vim="nvim" # default vim to neovim
alias vi="/usr/bin/vim" # vi opens the classic vim
# EDITOR=${vim}
alias ....="cd ../../.."
alias ...="cd ../.."
alias ..="cd .."
alias a="arch -arm64" # run command under ARM64 architecture
alias app="open -a" # open application by name
net_iface() {
  if [[ -n ${NET_IFACE:-} ]]; then print -r -- "$NET_IFACE"
  elif [[ $OSTYPE == darwin* ]]; then route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}'
  else ip route show default 2>/dev/null | awk '/default/{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}'
  fi
}
bandwidth() { sudo bandwhich -i "$(net_iface)"; }
alias bw="bandwidth" # alias for bandwidth
alias brewlist='brew desc $(brew list --installed-on-request) | fzf -e -i' # list installed Homebrew packages with descriptions
(( $+commands[ncal] )) && alias cal="ncal -w3" # calendar with week numbers
alias cat0="/bin/cat $*" # use system cat with all args
alias ch="code ." # open current dir in VS Code Insiders
alias cleanupds="find . -type f -name '*.DS_Store' -ls -delete" # remove .DS_Store files recursively
alias cloc="cloc --exclude-dir=node_modules,dist,build,coverage,lib,bin,docs ./" # count lines of code from ./ and down, exclude common dirs
alias cloneweek='thab "${CODE_DIR:-$HOME/code}/CLI/cloneweek/" cloneweek.zsh'

dark() {
  dark-mode on &&
  wallpaper "${WALLPAPER_DARK:-Black}" &&
  echo 'dark mode enabled'
}

alias decode-jwt="jwt-decode" # decode JWT tokens
alias dl="cd ~/Downloads" # go to Downloads
alias edge='open -na "Microsoft Edge"' # open Edge browser
alias edgecors='open -a Microsoft\ Edge --args --disable-web-security --user-data-dir=/tmp/edge-cors' # open Edge with CORS disabled
alias edgekill="ps ux | grep '[E]dge Helper --type=renderer' | grep -v extension-process | tr -s ' ' | cut -d ' ' -f2 | xargs kill" # kill Edge renderer processes
alias emptytrash="sudo rm -rfv /Volumes/*/.Trashes; sudo rm -rfv ~/.Trash; sudo rm -rfv /private/var/log/asl/*.asl; sqlite3 ~/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV* 'delete from LSQuarantineEvent'" # empty all trashes and quarantine
alias f="fzf -e" # fuzzy finder
alias g="git status" # git
alias gaa="git add ." # git add all

gca() {
  if [[ -z "$1" ]]; then
    echo "specify commit message"
    return 1
  fi

  git add . && git commit -m "$1"
}

gateway() { netstat -nr | awk -v iface="$(net_iface)" '$1 == "default" && $NF == iface {print $2; exit}'; }
alias gco="git checkout" # git checkout
alias gcob="git checkout -b" # git checkout new branch
alias gl="git pull --all" # git pull all remotes
alias gf="git fetch --all" # git fetch from all remotes
alias glo="git log --oneline --graph --all" # git log in a compact, visual format
alias globals="npm list -g --depth=0" # list global npm packages
alias hs="http-server ./" # serve current dir over HTTP
alias i="arch -x86_64" # run command under x86_64 architecture
(( $+commands[dig] )) && alias ip="dig +short myip.opendns.com @resolver1.opendns.com" # get public IP; without dig, Linux keeps its own ip
ipl() { ifconfig "$(net_iface)" | grep -Eo 'inet (addr:)?([0-9]*\.){3}[0-9]*' | grep -Eo '([0-9]*\.){3}[0-9]*' | grep -v '127.0.0.1'; }
alias karabiner="code ~/.config/karabiner/" # edit Karabiner config
alias kittyconf="code ~/.config/kitty/kitty.conf" # edit Kitty config
alias lfconfig="code ~/.config/lf" # edit lf config
alias li='ipl | rev | cut -d"." -f2- | rev' # get local subnet prefix

light() {
  dark-mode off &&
  wallpaper "${WALLPAPER_LIGHT:-Aerial 4}" &&
  echo 'light mode enabled'
}

alias b='cd "${BRAIN_DIR:-$HOME/brain}"'
alias notes='cd "${BRAIN_DIR:-$HOME/brain}/vault"'
alias light-mode="dark-mode off" # disable dark mode
alias lsoft="lsof -nPi tcp" # list open TCP ports
alias l="eza -la1 --icons --git --group-directories-first" # enhanced ls
alias ll="eza -a --icons --git --group-directories-first --grid" # enhanced ls with grid view
# DISABLE EZA LS ALIAS (makes agentic ai work a lot harder)
# alias ls="eza -a --icons --git --group-directories-first --grid" # enhanced ls
alias mark="op run --no-masking mark" # run 1Password op mark
alias mdl="mdless" # markdown pager
alias nc="ncat" # netcat alternative
alias oh="open ." # open current dir in Finder - mnemonic: open here
alias pdfjoin="/System/Library/Automator/Combine PDF Pages.action/Contents/Resources/join.py" # join PDFs
alias phonebook="sqlite3 -line ~/Library/Messages/chat.db 'select id from handle' | sed '/^$/d' | sed 's/id = //' | fzf" # fuzzy search iMessage contacts
alias poshtheme="code ~/.config/powershell/ktheme_rainbow.omp.json" # edit PowerShell theme
alias power="watt" # watt CLI
alias powershell="pwsh" # PowerShell
alias pruneall="pruneRemote && pruneLocal" # prune all git remotes and locals
alias pruneRemote="git remote prune origin" # prune git remotes
alias psconfig="code ~/.config/powershell/" # edit PowerShell config
alias reload="source ~/.zshrc" # reload zsh config
alias scan="sudo nmap -T5 -v -sV -Pn" # aggressive nmap scan
alias sloc="cloc" # count lines of code
# Never let the terminal inject anything into a remote login: kitten ssh's
# bootstrap is a POSIX script and Windows shells choke on it. xterm-256color
# exists on every host, so nothing needs copying over.
# ssh_config Host patterns are case-sensitive but hostnames aren't, so the host
# part of the destination is lowercased: `ssh KAZURE` hits `Host kazure`. The
# loop skips options; a cluster ending in an arg-taking letter (-p, -vi) eats
# the next word too.
ssh() {
	local -a args=("$@"); local i=1 d
	while (( i <= $#args )); do
		[[ $args[i] == -- ]] && { (( i++ )); break }
		[[ $args[i] == -?* ]] || break
		[[ ${args[i][2,-1]} =~ '^[^BbcDEeFIiJLlmOoPpQRSWw]*[BbcDEeFIiJLlmOoPpQRSWw]$' ]] && (( i++ ))
		(( i++ ))
	done
	if (( i <= $#args )); then
		d=$args[i]
		[[ $d == *@* ]] && args[i]="${d%@*}@${(L)d##*@}" || args[i]=${(L)d}
	fi
	TERM=xterm-256color command ssh "${args[@]}"
}
alias subnetinfo='sudo nmap -sn "$(li).*" -oG - | awk "/Up$/{print \$2}" | xargs -I{} arp -a {} | awk "{print \$1, \$2, \$3, \$4, \$5}"' # scan subnet and show MAC/vendor info
alias subnet='sudo nmap -sn "$(li).*" -oG -' # scan subnet for live hosts
alias subnetf='arp -a | grep -v "(incomplete)" | grep "$(ipl | rev | cut -c5- | rev)" | grep -Eo "\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b"' # filter ARP for subnet
alias fsubnet="subnetf" # alias for subnetf
alias tb="nc termbin.com 9999" # paste to termbin
alias thab='(){cd $1 && $2 && cd -;}' # run command in dir and return. - mnemonic: There and Back Again
alias timing="/usr/bin/time -p zsh -i -c 'exit' 2>&1 | grep '^real' | cut -d' ' -f2" # measure zsh startup time
alias tmp='cd "${CODE_DIR:-$HOME/code}/tmp"'
alias today="date '+%Y-%m-%d'" # today's date
alias traceroute="sudo mtr --report-wide --report-cycles=1" # traceroute with mtr
alias updatemac='sudo softwareupdate -i -a' # update macOS software
alias updateall='brew update; brew upgrade; brew cleanup; npm install npm -g; npm update -g; sudo gem update --system; sudo gem update; sudo gem cleanup' # update all system and dev tools excluding macOS software
alias vær="curl wttr.in" # weather in Norwegian
alias week="date +%V" # ISO week number
alias wttr="curl wttr.in" # weather
alias zshconfig='code "${CODE_DIR:-$HOME/code}/dotfiles/zsh/"'
