# GITBASH profile -- pwsh 7 and Windows PowerShell 5.1.
# Recreates the classic Git-for-Windows MinTTY prompt:
#   <user>@<host> MINGW64 <~-relative path> (<branch>)
#   $
# Matches the colors closely: green user@host, yellow MINGW64, cyan path,
# magenta branch. Branch is detected by shelling out to git; if the cwd
# isn't a git repo, the (branch) part is omitted.
#
# No startup banner -- Git Bash itself is silent on launch.

$Host.UI.RawUI.WindowTitle = 'GITBASH // MINGW64'

function global:prompt {
    $Esc     = [char]27
    $Green   = "$Esc[38;2;0;128;0m"
    $Yellow  = "$Esc[38;2;155;150;29m"
    $Cyan    = "$Esc[38;2;0;119;119m"
    $Magenta = "$Esc[38;2;187;0;187m"
    $Gray    = "$Esc[38;2;56;56;56m"
    $X       = "$Esc[0m"

    # $env:USERNAME and $env:COMPUTERNAME are Windows-only; pwsh on macOS and
    # Linux sets neither, so this rendered as "@ MINGW64 <path>" with the
    # identity blank -- on the one style whose entire point is that line. The
    # zsh/bash half uses {USER}/{HOST}, which resolve correctly everywhere.
    $user     = if ($env:USERNAME) { $env:USERNAME } else { [Environment]::UserName }
    $hostname = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { [Environment]::MachineName }

    # Path: substitute $HOME prefix with '~', then convert backslashes to
    # forward slashes for the authentic Git-Bash look.
    #
    # The abbreviation must stop at a path boundary, which is why this is the
    # same lookahead-guarded expression the other fifteen styles use rather
    # than a bare StartsWith: a plain prefix test also matches a SIBLING of
    # $HOME, so with a home of ~/user the directory ~/userXtra rendered as
    # "~Xtra" and ~/user-old as "~-old" -- while {CWD} in the zsh/bash half
    # maps to %~ / \w, which abbreviate on components and print both in full.
    $path = ($PWD.Path -replace ('^' + [regex]::Escape($HOME) + '(?=$|[\\/])'), '~') -replace '\\', '/'

    # Branch detection. Save/restore $LASTEXITCODE so calling git here
    # doesn't pollute the user's subsequent error checks.
    $branchPart = ''
    $savedExit  = $LASTEXITCODE
    try {
        $b = & git rev-parse --abbrev-ref HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $b) {
            $branchPart = " ${Magenta}($b)${X}"
        }
    } catch { }
    $global:LASTEXITCODE = $savedExit

    "${Green}${user}@${hostname}${X} ${Yellow}MINGW64${X} ${Cyan}${path}${X}${branchPart}`n${Gray}`$${X} "
}

# PSReadLine -- colors keyed to the gitbash scheme. Light-bg means we
# need DARK syntax colors instead of the bright ones the cinematic themes use.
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
        Command   = '#383838'
        # Blue is #0101BB: PSReadLine reads any #0000xx as a 256-colour palette index.
        Parameter = '#0101BB'
        String    = '#A31515'
        Number    = '#098658'
        Comment   = '#008000'
        Operator  = '#383838'
        Variable  = '#007777'
        Type      = '#BB00BB'
        Keyword   = '#0101BB'
        Member    = '#383838'
        Default   = '#383838'
        Error     = '#CD3131'
        Selection = "$([char]27)[48;2;170;201;212m"
    }
    try {
        Set-PSReadLineOption -Colors @{ InlinePrediction = '#999999' } -ErrorAction Stop
    } catch { }
}
