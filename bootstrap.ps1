#Requires -Version 7
<#
.SYNOPSIS
    Windows bootstrap: the counterpart of bootstrap.sh (links) and
    bootstrap-fresh-linux.sh (packages, environment). Idempotent; rerun any time.

.DESCRIPTION
    Steps, in order (pick with -Only, drop with -Skip):

    packages  winget-install every ID in _scripts/windows/winget-packages.txt (and the
              private overlay's _scripts/windows/winget-packages.txt, if any) not yet installed.
    env       persist CODE_DIR, DOTFILES, DOTFILES_PRIVATE, BIN_DIR, XDG_CONFIG_HOME and
              XDG_STATE_HOME for the user, put BIN_DIR on the user PATH, and set git
              core.symlinks. Copies gh's config to ~/.config/gh first, since XDG_CONFIG_HOME
              moves it there.
    links     stow without stow: symlink every file of each -Packages package into $HOME at
              the same relative path. File-level, and a real file is never replaced.
    profile   point $PROFILE at the private overlay's profile, or write a small one that
              dot-sources ~/.config/powershell/dotfiles.ps1.
    commands  `binlink FILE` the cross-platform scripts (pull-all, repo-sync, clone-repos,
              binlink): shell scripts run through Git Bash, Python through py.
    apply     run the Windows-safe renderers under Git Bash: `dotfiles apply pwsh nvim
              app-state` (PowerShell's ~/.config/powershell/dotconf.ps1, nvim's files).
              Not the full apply, so neither the `dotfiles` CLI nor the post-merge hook
              is set up here: the private renderers (Claude, Codex, ...) still assume
              macOS/Linux tooling. Rerun `bootstrap.ps1 -Only apply` after a pull or a
              change to the settings layers.

    Symlinks need Developer Mode (Settings > System > For developers) or an elevated shell.

.EXAMPLE
    ./bootstrap.ps1
.EXAMPLE
    ./bootstrap.ps1 -Only links,profile -DryRun
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    # packages, env, links, profile, commands, apply; a list or one comma-separated string
    # (pwsh -File passes "links,profile" through as a single string)
    [string[]] $Only = @(),
    [string[]] $Skip = @(),
    # Stow packages that mean something on Windows. nvim and glow read ~/.config once
    # XDG_CONFIG_HOME is set; dotconf is the settings layer the `dotfiles` CLI reads;
    # zsh-only, macOS-only and Linux-only packages are left out.
    [string[]] $Packages = @('dotconf', 'powershell', 'nvim', 'glow'),
    # Private overlay packages to link the same way: just its settings layer, since the
    # overlay's other configs still carry macOS paths.
    [string[]] $PrivatePackages = @('dotconf'),
    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Steps = 'packages', 'env', 'links', 'profile', 'commands', 'apply'
$Only, $Skip = foreach ($list in $Only, $Skip) {
    $names = @($list -split ',' | ForEach-Object Trim | Where-Object { $_ })
    $bad = $names | Where-Object { $_ -notin $Steps }
    if ($bad) { throw "unknown step(s): $($bad -join ', ') (steps: $($Steps -join ', '))" }
    , $names
}

$Dotfiles = $PSScriptRoot
$CodeDir  = Split-Path $Dotfiles
$Private  = @($env:DOTFILES_PRIVATE, (Join-Path $Dotfiles 'private'), (Join-Path $CodeDir 'dotfiles-private')) |
            Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
$BinDir   = Join-Path $HOME '.local\bin'
$Problems = 0

function Fwd([string] $p) { $p -replace '\\', '/' }
function Say([string] $tag, [string] $msg, [string] $color = 'Gray') {
    Write-Host ('[{0,-4}] ' -f $tag) -ForegroundColor $color -NoNewline; Write-Host $msg
}
function Ok([string] $m)   { Say ' ok ' $m DarkGray }
function Did([string] $m)  { Say ($DryRun ? 'dry' : 'did') $m Green }
function Warn([string] $m) { Say 'warn' $m Yellow; $script:Problems++ }
# Installers write PATH to the registry only; a shell opened before them (or before
# the last run's packages step) doesn't see the result.
function Update-Path {
    $env:PATH = ([Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User')) -join ';'
}
Update-Path

function Step([string] $name) {
    $run = (-not $Only -or $name -in $Only) -and $name -notin $Skip
    if ($run) { Write-Host "`n== $name" -ForegroundColor Cyan }
    $run
}

# ---------------------------------------------------------------- packages
function Read-WingetList([string] $file) {
    if (-not (Test-Path $file)) { return @() }
    Get-Content $file | ForEach-Object { ($_ -replace '#.*').Trim() } | Where-Object { $_ }
}

if (Step 'packages') {
    if (-not (Get-Command winget -ErrorAction Ignore)) { throw 'winget not found: install "App Installer" from the Store' }
    $ids = @(Read-WingetList (Join-Path $Dotfiles '_scripts/windows/winget-packages.txt'))
    if ($Private) { $ids += Read-WingetList (Join-Path $Private '_scripts/windows/winget-packages.txt') }
    foreach ($id in $ids | Select-Object -Unique) {
        winget list -e --id $id --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { Ok $id; continue }
        if ($DryRun) { Did "install $id"; continue }
        $common = @('-e', '--id', $id, '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        winget install @common --scope user *> $null            # per-user where the package offers it ...
        if ($LASTEXITCODE -ne 0) { winget install @common *> $null }   # ... machine-wide otherwise
        if ($LASTEXITCODE -eq 0) { Did "installed $id" } else { Warn "winget install $id failed ($LASTEXITCODE)" }
    }
    Update-Path
}

# ---------------------------------------------------------------- env
function Set-UserEnv([string] $name, [string] $value) {
    $cur = [Environment]::GetEnvironmentVariable($name, 'User')
    if ($cur -eq $value) { Ok "$name=$value" }
    else {
        if (-not $DryRun) { [Environment]::SetEnvironmentVariable($name, $value, 'User') }
        Did "$name=$value$($cur ? "  (was $cur)" : '')"
    }
    Set-Item "Env:$name" $value   # and for the rest of this run
}

if (Step 'env') {
    $xdgConfig = Fwd (Join-Path $HOME '.config')

    # gh reads $XDG_CONFIG_HOME/gh once that is set, and would come up logged out
    $ghOld, $ghNew = (Join-Path $env:APPDATA 'GitHub CLI'), (Join-Path $HOME '.config\gh')
    if ([Environment]::GetEnvironmentVariable('XDG_CONFIG_HOME', 'User') -ne $xdgConfig -and
        (Test-Path $ghOld) -and -not (Test-Path $ghNew)) {
        if (-not $DryRun) { Copy-Item $ghOld $ghNew -Recurse }
        Did "copied gh config $ghOld -> $ghNew (original left in place)"
    }

    Set-UserEnv CODE_DIR        (Fwd $CodeDir)
    Set-UserEnv DOTFILES        (Fwd $Dotfiles)
    if ($Private) { Set-UserEnv DOTFILES_PRIVATE (Fwd $Private) }
    Set-UserEnv BIN_DIR         (Fwd $BinDir)
    Set-UserEnv XDG_CONFIG_HOME $xdgConfig
    Set-UserEnv XDG_STATE_HOME  (Fwd (Join-Path $HOME '.local\state'))

    # The same value in the settings layer (local.env, this machine only), which is what
    # the bash scripts and `dotfiles list` read; its default, $HOME/code, isn't this box.
    $gitBash = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'bin\bash.exe'
    $dotfilesCli = Join-Path $Dotfiles '_scripts/dotfiles.sh'
    if ((Test-Path $gitBash) -and (Test-Path $dotfilesCli)) {
        $layered = & $gitBash -c "DOTFILES_PRIVATE='$(Fwd $Private)' '$(Fwd $dotfilesCli)' get CODE_DIR" 2>$null
        if ($layered -eq (Fwd $CodeDir)) { Ok "dotfiles get CODE_DIR = $layered" }
        else {
            if (-not $DryRun) { & $gitBash $dotfilesCli set CODE_DIR (Fwd $CodeDir) --no-apply | Out-Null }
            Did "dotfiles set CODE_DIR $(Fwd $CodeDir)  (local.env; was $layered)"
        }
    }

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User') -split ';' | Where-Object { $_ }
    if ($userPath -contains $BinDir) { Ok "$BinDir on user PATH" }
    else {
        if (-not $DryRun) { [Environment]::SetEnvironmentVariable('Path', (@($BinDir) + $userPath) -join ';', 'User') }
        Did "prepended $BinDir to user PATH"
    }

    if ((git config --global --get core.symlinks) -eq 'true') { Ok 'git core.symlinks=true' }
    else {
        if (-not $DryRun) { git config --global core.symlinks true }
        Did 'git config --global core.symlinks true'
    }
}

# ---------------------------------------------------------------- links
function Link-File([string] $target, [string] $dst) {
    $item = Get-Item -LiteralPath $dst -Force -ErrorAction Ignore
    if ($item -and $item.LinkType -eq 'SymbolicLink') {
        if ($item.Target -eq $target) { Ok "$dst"; return }
        $ours = @($Dotfiles, $Private) | Where-Object { $_ -and $item.Target -like "$_*" }
        if (-not $ours) { Warn "$dst -> $($item.Target): a link that isn't ours, left alone"; return }
        if (-not $DryRun) { Remove-Item -LiteralPath $dst -Force }
    } elseif ($item) {
        Warn "$dst exists and is not a link; move it aside (or into the package) and rerun"; return
    }
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
        New-Item -ItemType SymbolicLink -Path $dst -Target $target | Out-Null
    }
    Did "$dst -> $target"
}

# What stow leaves out (its built-in ignores plus bootstrap.sh's STOW_FLAGS), so a
# package links the same files here as on the zsh machines.
$StowIgnored = '^(README.*|LICENSE.*|COPYING|\.gitignore|\.gitmodules|\.cvsignore|\.DS_Store|.*~|.*\.lock)$'

function Link-Package([string] $root, [string] $pkg) {
    $src = Join-Path $root $pkg
    if (-not (Test-Path $src)) { Warn "no package $src"; return }
    # tracked files only, like apply.d/00-links: untracked app state in a package stays put
    git -C $root ls-files -- $pkg | Where-Object { (Split-Path $_ -Leaf) -notmatch $StowIgnored } | ForEach-Object {
        $rel = $_.Substring($pkg.Length + 1)
        if ($rel -match '^plugins(/|$)') { return }   # bootstrap.sh's --ignore=^plugins$
        Link-File (Join-Path $root $_) (Join-Path $HOME $rel)
    }
}

if (Step 'links') {
    foreach ($p in $Packages) { Link-Package $Dotfiles $p }
    if ($PrivatePackages -and -not $Private) { Warn 'no private overlay found for -PrivatePackages' }
    foreach ($p in $PrivatePackages) { if ($Private) { Link-Package $Private $p } }
}

# ---------------------------------------------------------------- profile
if (Step 'profile') {
    $profilePath = $PROFILE.CurrentUserCurrentHost
    $privateProfile = $Private ? (Join-Path $Private 'powershell/Microsoft.PowerShell_profile.ps1') : $null
    if ($privateProfile -and (Test-Path $privateProfile)) {
        Link-File $privateProfile $profilePath
    } elseif (-not (Test-Path $profilePath)) {
        $stub = "`$f = Join-Path `$HOME '.config/powershell/dotfiles.ps1'; if (Test-Path `$f) { . `$f }`n"
        if (-not $DryRun) {
            New-Item -ItemType Directory -Force (Split-Path $profilePath) | Out-Null
            Set-Content -LiteralPath $profilePath $stub -NoNewline
        }
        Did "wrote $profilePath (loads dotfiles.ps1)"
    } elseif (Select-String -LiteralPath $profilePath -SimpleMatch 'dotfiles.ps1' -Quiet) {
        Ok "$profilePath loads dotfiles.ps1"
    } else {
        Warn "$profilePath exists and doesn't load dotfiles.ps1; add: . ~/.config/powershell/dotfiles.ps1"
    }
}

# ---------------------------------------------------------------- commands
if (Step 'commands') {
    $scripts = 'pull-all.sh', 'repo-sync.sh', 'clone-repos.sh', 'binlink.py' |
               ForEach-Object { Join-Path $Dotfiles "_scripts/$_" }
    if (-not (Get-Command py -ErrorAction Ignore)) { Warn 'py launcher missing (Python.Python.3.13 in winget-packages.txt): skipped' }
    elseif ($DryRun) { $scripts | ForEach-Object { Did "binlink $_" } }
    else {
        $env:BIN_DIR = $BinDir
        foreach ($s in $scripts) {   # binlink FILE: one at a time, says "already linked" on a rerun
            py -3 (Join-Path $Dotfiles '_scripts/binlink.py') $s
            if ($LASTEXITCODE -ne 0) { Warn "binlink $s failed (see above)" }
        }
    }
}

# ---------------------------------------------------------------- apply
if (Step 'apply') {
    # Named renderers only (see the help above): each name matches 26-pwsh, 25-nvim,
    # 24-app-state and the private 54-nvim, all of which only touch files of their app.
    $gitBash = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'bin\bash.exe'
    if (-not (Test-Path $gitBash)) { Warn "Git Bash not found at ${gitBash}: skipped dotfiles apply" }
    elseif ($DryRun) { Did 'dotfiles apply pwsh nvim app-state' }
    else {
        $env:DOTFILES_PRIVATE = $Private ? (Fwd $Private) : $null
        & $gitBash (Join-Path $Dotfiles '_scripts/dotfiles.sh') apply pwsh nvim app-state
        if ($LASTEXITCODE -ne 0) { Warn 'dotfiles apply reported a problem (see above)' }
    }
}

Write-Host ''
if ($Problems) { Write-Host "$Problems thing(s) need a look (see warn above)." -ForegroundColor Yellow }
else { Write-Host ($DryRun ? 'Dry run: nothing changed.' : 'Done. Open a new terminal to pick up the environment.') -ForegroundColor Green }
