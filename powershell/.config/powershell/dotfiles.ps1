# dotfiles.ps1 - the shared PowerShell base, the counterpart of ~/.config/zsh/.
#
# Not a profile itself: $PROFILE dot-sources it, so the profile can stay
# machine-local (and private) while this part is the same everywhere:
#
#   $f = Join-Path $HOME '.config/powershell/dotfiles.ps1'; if (Test-Path $f) { . $f }
#
# bootstrap.ps1 links it into ~/.config/powershell/ next to alias.ps1, and
# writes a $PROFILE that does the above when no private one is linked. Works
# on Windows and on pwsh for macOS/Linux.

# A command (`pwsh -c`, `ssh host <cmd>`) gets PATH and env but nothing
# interactive: a prompt, completions or a greeting are wasted time there, and
# anything printed lands in the output a caller is trying to capture.
# -NoExit with a -Command is still a shell someone types into (VS Code's
# terminal starts pwsh that way to load its shell integration), and
# so is the PowerShell extension's terminal, which passes no -NoExit.
$DotfilesArgs = [Environment]::GetCommandLineArgs()
$DotfilesInteractive = ($DotfilesArgs -match '^-NoExit$') -or
                       ($Host.Name -eq 'Visual Studio Code Host') -or
                       -not ($DotfilesArgs -match '^-(c|Command|EncodedCommand|File|f)$')

# --- environment ------------------------------------------------------------
# The settings layers (dotconf), rendered for PowerShell by `dotfiles apply`
# (_scripts/apply.d/26-pwsh.sh). Loaded first: like ~/.zshenv, the layers win
# over inherited values. Change one with `dotfiles set KEY VALUE`.
$dotconfPs1 = Join-Path $PSScriptRoot 'dotconf.ps1'
if (Test-Path $dotconfPs1) { . $dotconfPs1 }

# bootstrap.ps1 persists these for the user; the fallbacks cover a box where
# it hasn't run yet. Forward slashes: the same value works for Windows tools,
# PowerShell and the Git Bash scripts.
if (-not $env:CODE_DIR) { $env:CODE_DIR = if ($IsWindows) { 'C:/code' } else { "$HOME/code" } }
if (-not $env:DOTFILES) { $env:DOTFILES = "$env:CODE_DIR/dotfiles" }
if (-not $env:BIN_DIR)  { $env:BIN_DIR  = (Join-Path $HOME '.local/bin') -replace '\\', '/' }
if (-not $env:VISUAL)   { $env:VISUAL   = 'nvim' }
if (-not $env:EDITOR)   { $env:EDITOR   = $env:VISUAL }

if (($env:PATH -split [IO.Path]::PathSeparator) -notcontains ($env:BIN_DIR -replace '/', [IO.Path]::DirectorySeparatorChar)) {
    $env:PATH = ($env:BIN_DIR -replace '/', [IO.Path]::DirectorySeparatorChar) + [IO.Path]::PathSeparator + $env:PATH
}

# --- tools ------------------------------------------------------------------
# fnm env always (a remote `node ...` needs it), completions only interactively.
if (Get-Command fnm -ErrorAction Ignore) {
    if (Test-Path Env:SHELL) { Remove-Item Env:SHELL }   # Git Bash leaves SHELL set; fnm would pick bash
    fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression
    if ($DotfilesInteractive) { fnm completions --shell powershell | Out-String | Invoke-Expression }
}

if ($DotfilesInteractive) {
    # The same starship.toml as zsh, read straight from the checkout.
    $starshipToml = Join-Path $env:DOTFILES 'zsh/.config/zsh/starship.toml'
    if ((Get-Command starship -ErrorAction Ignore) -and (Test-Path $starshipToml)) {
        $env:STARSHIP_CONFIG = $starshipToml
        Invoke-Expression (& starship init powershell --print-full-init | Out-String)
    } else {
        # Fallback with the same hostname prefix the starship prompt has.
        function global:prompt { "$([Environment]::MachineName.ToLower()) $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) " }
    }

    # zoxide as `j`: same muscle memory as autojump on the Mac.
    if (Get-Command zoxide -ErrorAction Ignore) {
        Invoke-Expression (& zoxide init powershell --cmd j | Out-String)
    }

    if (Get-Module -ListAvailable PSReadLine) {
        Set-PSReadLineOption -EditMode Emacs -BellStyle None -HistoryNoDuplicates
        try { Set-PSReadLineOption -PredictionSource History } catch {}   # throws when output is redirected
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    }
}

. (Join-Path $PSScriptRoot 'alias.ps1')
