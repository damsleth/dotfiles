# alias.ps1 - the portable part of zsh's alias.zsh/func.zsh/agents.zsh, same
# names, so the fingers don't need to know which OS they're on. macOS-only
# entries (open -a, arch, en0, brew, Messages, ...) are deliberately absent.
# Dot-sourced by dotfiles.ps1.

# PowerShell ships aliases that shadow some of these names.
foreach ($a in 'gl') { if (Test-Path "Alias:$a") { Remove-Item "Alias:$a" -Force } }

# --- navigation -------------------------------------------------------------
function ..   { Set-Location .. }
function ...  { Set-Location ../.. }
function .... { Set-Location ../../.. }
function tmp  { Set-Location (Join-Path $env:CODE_DIR 'tmp') }
function dl {
    $dir = if ($IsWindows) { (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path }
    Set-Location ($dir ?? (Join-Path $HOME 'Downloads'))
}
function mkd { param([Parameter(Mandatory)][string] $Path) New-Item -ItemType Directory -Force $Path | Out-Null; Set-Location $Path }
function oh  { if ($IsWindows) { explorer.exe . } else { open . } }   # open here
function ch  { code . }

# --- listing / finding ------------------------------------------------------
if (Get-Command eza -ErrorAction Ignore) {
    function l  { eza -la1 --icons --git --group-directories-first @args }
    function ll { eza -a --icons --git --group-directories-first --grid @args }
}
function f { fzf -e @args }
function which { param([Parameter(Mandatory)][string] $Name) (Get-Command $Name -All -ErrorAction Stop).ForEach({ $_.Source ?? $_.Definition }) }
Set-Alias vim nvim
Set-Alias sloc cloc

# --- git --------------------------------------------------------------------
function g    { git status @args }
function gaa  { git add . }
function gca  { param([Parameter(Mandatory)][string] $Message) git add . ; if ($?) { git commit -m $Message } }
function gco  { git checkout @args }
function gcob { git checkout -b @args }
function gl   { git pull --all @args }
function gf   { git fetch --all @args }
function glo  { git log --oneline --graph --all @args }
function pruneRemote { git remote prune origin }
function pruneLocal {
    git fetch -p
    git worktree prune
    # for-each-ref, not `git branch -vv`, for the same reason as func.zsh: worktree-held branches get a '+'
    git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads |
        Where-Object { $_ -match '^(\S+) \[gone\]$' } |
        ForEach-Object { git branch -D ($_ -split ' ')[0] }
}
function pruneall { pruneRemote; pruneLocal }

# --- shell ------------------------------------------------------------------
function reload  { . $PROFILE }
function psconfig { code (Join-Path $env:DOTFILES 'powershell') }
function timing  { '{0:N3}' -f (Measure-Command { pwsh -NoLogo -NoExit -Command exit }).TotalSeconds }   # startup time, s
function today   { Get-Date -Format 'yyyy-MM-dd' }
function week    { [Globalization.ISOWeek]::GetWeekOfYear((Get-Date)) }
function globals { npm list -g --depth=0 }
function hs      { http-server ./ @args }
function wttr    { curl.exe -s wttr.in @args }
Set-Alias vær wttr

# --- network ----------------------------------------------------------------
function ip { (Resolve-DnsName myip.opendns.com -Server resolver1.opendns.com -Type A -ErrorAction Stop).IPAddress }
if ($IsWindows) {
    function ipl { (Get-NetIPConfiguration | Where-Object IPv4DefaultGateway | Select-Object -First 1).IPv4Address.IPAddress }
    function lsoft {
        Get-NetTCPConnection -State Listen | Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess,
                          @{ n = 'Process'; e = { (Get-Process -Id $_.OwningProcess -ErrorAction Ignore).ProcessName } }
    }
}

# --- processes ----------------------------------------------------------------
# kp: fuzzy-pick processes to kill, again until nothing is picked (as in func.zsh)
function kp {
    while ($true) {
        $picked = Get-Process | Sort-Object ProcessName |
                  ForEach-Object { '{0,8}  {1}' -f $_.Id, $_.ProcessName } |
                  fzf -e -m --header='[kill:process]'
        if (-not $picked) { return }
        $picked | ForEach-Object { Stop-Process -Id ([int] ($_.Trim() -split '\s+')[0]) -Force -ErrorAction Continue }
    }
}

# --- misc -------------------------------------------------------------------
function jwt-decode {
    param([Parameter(Mandatory)][string] $Token)
    $parts = $Token.Split('.')
    foreach ($i in 0, 1) {
        if ($i -ge $parts.Count) { break }
        $p = $parts[$i].Replace('-', '+').Replace('_', '/')
        $p += '=' * ((4 - $p.Length % 4) % 4)
        "=== $(('Header', 'Payload')[$i]) ==="
        [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json | ConvertTo-Json -Depth 20
    }
}
Set-Alias decode-jwt jwt-decode

# --- agents (agents.zsh) ------------------------------------------------------
function clauded { claude --allow-dangerously-skip-permissions @args }
function codexd  { codex --dangerously-bypass-approvals-and-sandbox @args }
