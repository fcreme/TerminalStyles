# OCTOPUS profile -- pwsh 7 and Windows PowerShell 5.1.
# A halftone octopus over the reef. No banner -- the background
# GIF is the show, same vein as christmas / snowday. function global:prompt
# is required so the binding sticks when this script is dot-sourced
# from inside tstyles.ps1's Invoke-TerminalStyle.

$Host.UI.RawUI.WindowTitle = 'OCTOPUS'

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
        Command   = '#FFE0CC'
        Parameter = '#F8A060'
        String    = '#5AA84E'
        Number    = '#FFC890'
        Comment   = '#4A7894'
        Operator  = '#FFE0CC'
        Variable  = '#8AD0E4'
        Type      = '#C84AA0'
        Keyword   = '#2A90C0'
        Member    = '#FFE0CC'
        Default   = '#FFE0CC'
        Error     = '#E8503A'
        Selection = "$([char]27)[48;2;16;74;112m"
    }
    try {
        Set-PSReadLineOption -Colors @{ InlinePrediction = '#4A7894' } -ErrorAction Stop
    } catch { }
}
