# CHRISTMAS profile -- pwsh 7 and Windows PowerShell 5.1.
# A halftone Christmas tree on a night sky. No banner -- the background
# GIF is the show, same vein as snowday / forest. function global:prompt
# is required so the binding sticks when this script is dot-sourced
# from inside tstyles.ps1's Invoke-TerminalStyle.

$Host.UI.RawUI.WindowTitle = 'CHRISTMAS'

function global:prompt {
    # ~-abbreviated to match the zsh/bash half, where {CWD} maps to %~ / \w.
    $cwd = $PWD.Path -replace ('^' + [regex]::Escape($HOME) + '(?=$|[\\/])'), '~'
    "PS $cwd> "
}

if (Get-Module -ListAvailable PSReadLine) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    try {
        Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
        Set-PSReadLineOption -PredictionViewStyle InlineView -ErrorAction Stop
    } catch { }
    # No edit mode is set here, on any platform. Supplying -EditMode at all
    # makes PSReadLine throw away its dispatch tables and rebuild them from
    # that mode's defaults, even when the mode does not change -- so every key
    # the user had bound in this session is deleted. On Windows, where Windows
    # mode is already the default, that erasure was the statement's only
    # effect. This file is dot-sourced from the END of $PROFILE, after the
    # user's own bindings, so they always lost. A style is a colour theme; the
    # line editor belongs to the user.
    Set-PSReadLineOption -Colors @{
        Command   = '#E6EDF3'
        Parameter = '#FFD23A'
        String    = '#4AE06A'
        Number    = '#FFF4B0'
        Comment   = '#5A7096'
        Operator  = '#E6EDF3'
        Variable  = '#9DB2D4'
        Type      = '#FF6FD0'
        Keyword   = '#3BA0FF'
        Member    = '#E6EDF3'
        Default   = '#E6EDF3'
        Error     = '#FF3B3B'
        Selection = "$([char]27)[48;2;26;47;90m"
    }
    try {
        Set-PSReadLineOption -Colors @{ InlinePrediction = '#5A7096' } -ErrorAction Stop
    } catch { }
}
