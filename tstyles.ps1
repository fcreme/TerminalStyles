# tstyles.ps1 -- TerminalStyles loader + interactive picker.
#
# Dot-sourced from $PROFILE by install.ps1. Provides:
#   * `tstyles` (alias of Invoke-TerminalStyle) -- arrow-key live-preview picker.
#   * Auto-loads the currently selected style's profile.ps1 on shell startup.
#
# All write operations restore on Escape; the original settings.json bytes are
# snapshotted on entry so a cancel is byte-exact -- unless settings.json cannot
# be written at that moment, which the cancel then says in place of "Reverted.".

#Requires -Version 5.1

$script:TStylesModuleRoot = $PSScriptRoot
if (-not $script:TStylesModuleRoot) {
    $script:TStylesModuleRoot = Split-Path $MyInvocation.MyCommand.Path -Parent
}
function Get-TStylesPlatform {
    # 'Windows' | 'MacOS' | 'Linux'. The automatic $IsWindows/$IsMacOS/$IsLinux
    # variables only exist on PowerShell 6+; Windows PowerShell 5.1 predates
    # them and is Windows by definition, so branch on the major version first.
    # (Referencing $IsWindows under 5.1 would silently yield $null, not $true.)
    if ($PSVersionTable.PSVersion.Major -lt 6) { return 'Windows' }
    if ($IsWindows) { return 'Windows' }
    if ($IsMacOS)   { return 'MacOS' }
    return 'Linux'
}

function Get-PowerShellEngineCandidate {
    # The PowerShell engines to look for when registering or removing the
    # $PROFILE loader, in probe order.
    #
    # Windows ships .exe names and has two engines. Everywhere else the binary
    # is `pwsh` with no extension, and Windows PowerShell does not exist at all.
    # Probing only the .exe names made `tstyles register` and `tstyles uninstall`
    # silent no-ops on macOS and Linux -- "Neither pwsh.exe nor powershell.exe
    # was found on PATH. Nothing to do." -- on the very platforms 0.8.0 added
    # support for, and while the README tells those users to run register.
    #
    # -Platform is a test seam; real callers omit it.
    param([string]$Platform = (Get-TStylesPlatform))

    if ($Platform -eq 'Windows') {
        return @(
            [pscustomobject]@{ Exe = 'pwsh.exe';       Label = 'PowerShell 7' },
            [pscustomobject]@{ Exe = 'powershell.exe'; Label = 'Windows PowerShell 5.1' }
        )
    }

    # pwsh-preview is listed because it is what some macOS machines have INSTEAD
    # of pwsh, not merely alongside it -- Homebrew's stable cask went away.
    return @(
        [pscustomobject]@{ Exe = 'pwsh';         Label = 'PowerShell 7' },
        [pscustomobject]@{ Exe = 'pwsh-preview'; Label = 'PowerShell 7 (preview)' }
    )
}

function Resolve-PowerShellEnginePath {
    # The program's full path, or nothing. -CommandType Application, ExternalScript
    # because an alias or function named `pwsh` otherwise comes first and has
    # no path to launch; ExternalScript is for the tests' stand-ins.
    param([Parameter(Mandatory)][string]$Exe)
    $cmd = Get-Command -Name $Exe -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
}

function Invoke-FreshPowerShell {
    # Runs a command in another engine as a NEW window would start it. A child
    # inherits this session's PSExecutionPolicyPreference (what `-ExecutionPolicy
    # Bypass` sets) and PSModulePath, so it would answer for this session and
    # not for the window the user opens next. Both are put back afterwards.
    #
    # PSModulePath is only rebuilt on Windows, from the registry values a new
    # window starts with. Elsewhere there is no such source to rebuild from.
    #
    # Continue, because on Windows PowerShell 5.1 a redirected stderr line is an
    # error record, and under the caller's Stop it would end the caller.
    #
    # -Platform is a test seam; real callers omit it.
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Command,
        [string]$Platform = (Get-TStylesPlatform)
    )
    $ErrorActionPreference = 'Continue'
    $savedPolicy  = $env:PSExecutionPolicyPreference
    $savedModules = $env:PSModulePath
    try {
        # Through Env:, not SetEnvironmentVariable($null): .NET 9 stores the
        # empty string that arrives as an empty variable instead of removing it.
        Remove-Item -Path 'Env:PSExecutionPolicyPreference' -ErrorAction SilentlyContinue
        if ($Platform -eq 'Windows') {
            $fresh = [Environment]::GetEnvironmentVariable('PSModulePath', 'User')
            if (-not $fresh) { $fresh = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine') }
            if ($fresh) { Set-Item -Path 'Env:PSModulePath' -Value $fresh }
            else        { Remove-Item -Path 'Env:PSModulePath' -ErrorAction SilentlyContinue }
        }
        & $Path -NoProfile -NonInteractive -Command $Command
    } finally {
        if ($null -ne $savedPolicy)  { Set-Item -Path 'Env:PSExecutionPolicyPreference' -Value $savedPolicy }
        else                         { Remove-Item -Path 'Env:PSExecutionPolicyPreference' -ErrorAction SilentlyContinue }
        if ($null -ne $savedModules) { Set-Item -Path 'Env:PSModulePath' -Value $savedModules }
        else                         { Remove-Item -Path 'Env:PSModulePath' -ErrorAction SilentlyContinue }
    }
}

function Test-PolicyResolved {
    # Does this EFFECTIVE policy let the loader run? 'Undefined' is what a single
    # scope reads back when nothing was written there: no answer, not "allowed".
    # NOTE: duplicated from install.ps1 -- keep in sync.
    param([string]$Policy)
    return (-not [string]::IsNullOrWhiteSpace($Policy)) -and
           ($Policy.Trim() -notin @('Restricted', 'AllSigned', 'Undefined'))
}

function Test-InteractiveConsole {
    <#
    .SYNOPSIS
    Is there a real human at a real console on both ends of this session?

    .DESCRIPTION
    One spelling of a question the project had been asking four different ways:
    IsInputRedirected alone (the tuner), IsInput -or IsOutput (the picker),
    UserInteractive -and neither (the font offer), and UserInteractive alone
    (install.ps1) -- which tests nothing about redirection at all and is why
    `iwr | iex` with stdin detached still reached a prompt.

    All three inputs are parameters so the predicate is testable. The .NET
    statics cannot be mocked, which is exactly why the guards that used them
    directly could only be pinned by AST assertions -- and why the picker's
    first such test passed while its guard sat below the prompt it was meant
    to protect. This function CAN be mocked, so the gates above it get real
    behavioural tests.

    KEEP IN SYNC with the copy in install.ps1 (bootstrap has no module).
    tests/Bootstrap-ModuleSync.Tests.ps1 enforces token-identity.
    #>
    [CmdletBinding()]
    param(
        [bool]$UserInteractive  = [Environment]::UserInteractive,
        [bool]$InputRedirected  = [Console]::IsInputRedirected,
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )
    return ($UserInteractive -and -not $InputRedirected -and -not $OutputRedirected)
}

function Confirm-Action {
    <#
    .SYNOPSIS
    Ask a yes/no question, and REFUSE rather than assume when nobody can answer.

    .DESCRIPTION
    The one definition of consent in this project, because the hand-rolled
    versions were unsafe in a way that reads as safe.

    Read-Host at EOF does not return $null -- it returns AutomationNull, which
    PowerShell treats as an EMPTY COLLECTION in a binary operator. So
    `$ans -notmatch '^(?i)y'` and `$ans -match '^(?i)n'` BOTH evaluate to an
    empty Object[], which is falsy. Measured:

        $ans -notmatch '^(?i)y'  ->  Object[] {}  ->  False
        $ans -match    '^(?i)n'  ->  Object[] {}  ->  False

    Both polarities therefore took the ACT branch with nobody having answered.
    A "[y/N]" prompt looks like it fails safe and does not: `tstyles uninstall`
    with stdin at EOF ran a complete uninstall unattended, and with -DeleteData
    would have deleted the data root including the user's own tuned styles.

    Two defences, deliberately belt and braces. The guard refuses when there is
    no console to answer at -- covering a redirected STDOUT too, where stdin is
    a console and the question would be asked where nobody can read it. And the
    answer is compared as a STRING, so an EOF answer still fails safe if the
    gate is ever reached another way.

    -Yes is the escape hatch for automation that genuinely means it, which is
    what makes refusing here acceptable rather than merely obstructive.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Question,
        # What the user is about to lose or change, printed when refusing so a
        # scripted run says why it stopped rather than just stopping.
        [string]$Consequence,
        # Pre-granted consent: skip the prompt and proceed.
        [switch]$Yes
    )

    if ($Yes) { return $true }

    if (-not (Test-InteractiveConsole)) {
        Write-Host ""
        Write-Host "  Refusing to continue without confirmation." -ForegroundColor Yellow
        Write-Host "  This session has no interactive console, so the question below could not be asked:"
        Write-Host "    $Question"
        if ($Consequence) { Write-Host "    ($Consequence)" -ForegroundColor DarkGray }
        Write-Host ""
        Write-Host "  Pass -Yes to confirm without being asked." -ForegroundColor DarkGray
        Write-Host ""
        return $false
    }

    $ans = Read-Host $Question
    # Cast first. See the AutomationNull note above: an uncast comparison here
    # is falsy in BOTH directions, so neither polarity can be trusted.
    return ("$ans" -match '^(?i)y')
}

function Get-TStylesDataRoot {
    # Stable per-user data dir. Survives module version upgrades (PSResourceGet
    # installs a new version to a sibling dir; state stays here). For bootstrap-
    # installed Windows users this happens to equal $script:TStylesModuleRoot --
    # backward-compatible by design, which is why Windows keeps %LOCALAPPDATA%
    # verbatim rather than moving to a new cross-platform location.
    #
    # -Platform / -HomeDir are test seams; real callers omit them.
    param(
        [string]$Platform = (Get-TStylesPlatform),
        [string]$HomeDir  = $HOME
    )
    switch ($Platform) {
        'Windows' {
            # $env:LOCALAPPDATA is the historical location. Fall back to the
            # profile-relative path if the var is somehow unset (bare service
            # accounts, stripped environments) so we never Join-Path a $null.
            $base = $env:LOCALAPPDATA
            if (-not $base) { $base = Join-Path $HomeDir 'AppData\Local' }
            return Join-Path $base 'TerminalStyles'
        }
        'MacOS' {
            return Join-Path (Join-Path $HomeDir 'Library/Application Support') 'TerminalStyles'
        }
        default {
            # XDG Base Directory spec: honour $XDG_DATA_HOME, else ~/.local/share.
            $base = $env:XDG_DATA_HOME
            if (-not $base) { $base = Join-Path (Join-Path $HomeDir '.local') 'share' }
            return Join-Path $base 'TerminalStyles'
        }
    }
}

function Get-TStylesFontDir {
    # Per-user font directory -- the one a font can be dropped into WITHOUT
    # admin/root. Platform differences run deeper than the path:
    #   Windows: copy + an HKCU registry value + a GDI AddFontResource broadcast
    #   macOS:   copy alone is enough; CoreText picks up ~/Library/Fonts live
    #   Linux:   copy alone, though fontconfig may need `fc-cache` to notice
    # Install-Font branches on Get-TStylesPlatform for those extra steps.
    #
    # -Platform / -HomeDir are test seams; real callers omit them.
    param(
        [string]$Platform = (Get-TStylesPlatform),
        [string]$HomeDir  = $HOME
    )
    switch ($Platform) {
        'Windows' {
            $base = $env:LOCALAPPDATA
            if (-not $base) { $base = Join-Path $HomeDir 'AppData\Local' }
            return Join-Path $base 'Microsoft\Windows\Fonts'
        }
        'MacOS' { return Join-Path (Join-Path $HomeDir 'Library') 'Fonts' }
        default {
            $base = $env:XDG_DATA_HOME
            if (-not $base) { $base = Join-Path (Join-Path $HomeDir '.local') 'share' }
            return Join-Path $base 'fonts'
        }
    }
}

# Terminal detection + capability model. Dot-sourced (not a nested module) so
# it shares $script: scope with everything below -- Get-TerminalCapability reads
# $script:TStylesCapabilityNames, and the adapters need $script:TStylesDataRoot.
. (Join-Path $script:TStylesModuleRoot 'terminals.ps1')

# The rest of the library, split by subsystem under lib/. Dot-sourced for the
# same reason as terminals.ps1: one shared $script: scope, so a function moved
# out of this file behaves exactly as it did in it.
#
# Enumerated rather than listed by name on purpose. A hardcoded list is one more
# place to forget when a file is added -- and the same mistake in
# scripts/publish.ps1's allowlist would ship a package that cannot import. The
# allowlist has a single 'lib' entry for that reason, so a new file here is
# picked up by both without being registered anywhere.
#
# Nothing under lib/ runs at load time, only defines, so alphabetical order is
# safe; the $script: initialisation below is the first thing to actually call
# any of it.
$script:TStylesLibDir = Join-Path $script:TStylesModuleRoot 'lib'
if (Test-Path -LiteralPath $script:TStylesLibDir) {
    foreach ($libFile in (Get-ChildItem -LiteralPath $script:TStylesLibDir -Filter '*.ps1' | Sort-Object Name)) {
        . $libFile.FullName
    }
}

$script:TStylesPlatform = Get-TStylesPlatform
$script:TStylesDataRoot = Get-TStylesDataRoot
if (-not (Test-Path -LiteralPath $script:TStylesDataRoot)) {
    New-Item -ItemType Directory -Path $script:TStylesDataRoot -Force | Out-Null
}
$script:TStylesCurrent = Join-Path $script:TStylesDataRoot 'current-style.ps1'
# Set by Invoke-StagedCopiesRefresh when it fails, so that an apply in the same
# session does not stamp the running release over copies the refresh left old
# (Update-StagedStamp reads it). Lives here because lib/ files only define functions.
$script:TStylesStagedRefreshFailed = $false

# Profile fields TerminalStyles writes onto a Windows Terminal profile entry.
# Single source of truth shared by Merge-StyleIntoSettings (apply) and
# Reset-StyleDirect (reset), so the two can't drift. Verified as the union of
# keys across all 16 bundled styles/*/theme.json files.
$script:TStylesBgFields    = @('backgroundImage', 'backgroundImageOpacity',
                               'backgroundImageStretchMode', 'backgroundImageAlignment')
$script:TStylesThemeFields = @('colorScheme', 'tabTitle', 'tabColor', 'cursorShape',
                               'useAcrylic', 'opacity', 'experimental.retroTerminalEffect',
                               'font', 'padding') + $script:TStylesBgFields

# === Internals ===

function Find-WTSettingsPath {
    # The settings.json every Windows Terminal write goes to -- or $null, and $null
    # only after saying why, once, so callers add nothing.
    #
    # Windows Terminal does not tell a tab which build it is. The shell gets
    # WT_SESSION and WT_PROFILE_ID, and the profile GUIDs match in every build (the
    # inbox ones are fixed in defaults.json, generated ones are v5 UUIDs of the
    # profile name, and Preview and Canary seed their file from Stable's), so the
    # session's profile is found in any build's file and nothing stops a write to
    # the wrong one. WT_SETTINGS_DIR is set in WT's own process, and a tab's
    # environment is rebuilt from the registry unless the profile turns
    # compatibility.reloadEnvironmentVariables off, or `wt` was given a command
    # line; in those cases it inherits the environment of whatever ran `wt`. So a
    # tab sees WT_SETTINGS_DIR only then, and it can be another build's.
    #
    # So the build is read off the process tree (Find-WTHostExePath) and mapped the
    # way WT's FileUtils.cpp places the file:
    #   ...\WindowsApps\<Name>_<Ver>_<Arch>_<Res>_<Pub>\ -> %LOCALAPPDATA%\Packages\<Name>_<Pub>\LocalState
    #   .portable beside the exe                       -> <exe dir>\settings
    #   anything else                                  -> %LOCALAPPDATA%\Microsoft\Windows Terminal
    # A host whose file is not there is refused, never swapped for another build's:
    # 0.6.2 to 0.9.2 trusted a WT_SETTINGS_PATH no Windows Terminal has ever set,
    # fell through to a Stable-first list, and so wrote Stable's file from Preview
    # and Canary tabs. WT_SETTINGS_DIR answers only when the tree names no host;
    # then the list answers only when exactly one build has a file.
    #
    # Misread: a package registered from a folder (Add-AppxPackage -Register, as
    # Visual Studio deploys a Dev build) is not under WindowsApps and maps as
    # unpackaged -- refused when that file is absent, used when a leftover one is
    # there. TSTYLES_WT_SETTINGS names the file outright and wins over all of this.
    #
    # Whether the session is a tab at all is Get-TerminalKind's question. It is
    # asked here only to word the last refusal, and no terminal marker is read
    # here directly: two readers of one rule would drift (CLAUDE.md).
    #
    # Nested two-argument Join-Path, so the decision runs, and is tested, on macOS
    # and Linux. -EnvTable stands in for $env:. A BOUND -HostExePath, even '',
    # replaces the walk. Named-only binding: a splat of an undefined variable then
    # fails instead of binding '' (CLAUDE.md).
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [hashtable]$EnvTable,
        [AllowEmptyString()][string]$HostExePath
    )

    $get = {
        param([string]$Name)
        if ($null -ne $EnvTable) { return $EnvTable[$Name] }
        return [System.Environment]::GetEnvironmentVariable($Name)
    }
    # Every file check goes through here. An empty value never reaches Test-Path,
    # which Windows PowerShell 5.1 rejects at binding, and a value it cannot parse
    # as a path is not a file.
    $isFile = {
        param($Path)
        if (-not $Path) { return $false }
        try { return [bool](Test-Path -LiteralPath $Path -PathType Leaf) } catch { return $false }
    }
    # The two LOCALAPPDATA layouts, or $null when it is not set, so nothing is
    # joined onto an empty base.
    $lad = & $get 'LOCALAPPDATA'
    $packaged = {
        param([string]$Family)
        if (-not $lad) { return $null }
        Join-Path (Join-Path (Join-Path (Join-Path $lad 'Packages') $Family) 'LocalState') 'settings.json'
    }
    $unpackaged = {
        if (-not $lad) { return $null }
        Join-Path (Join-Path (Join-Path $lad 'Microsoft') 'Windows Terminal') 'settings.json'
    }
    $setOverride = 'Set $env:TSTYLES_WT_SETTINGS to the file that build''s Settings > Open JSON file opens, for this session (not in $PROFILE, which every build''s tabs load).'

    # 1. The user named the file. No fallback: it is the file they meant or none.
    $override = & $get 'TSTYLES_WT_SETTINGS'
    if ($override) {
        if (& $isFile $override) { return (Convert-Path -LiteralPath $override) }
        Write-Error ('TSTYLES_WT_SETTINGS is set to ''{0}'', which is not a file, so tstyles edits nothing rather than look elsewhere. Point it at a settings.json, or remove it.' -f $override)
        return
    }

    # 2. The build the session runs under. Once it is known, nothing else answers:
    # falling through to WT_SETTINGS_DIR or the list from here is the bug above.
    if ($PSBoundParameters.ContainsKey('HostExePath')) { $exe = $HostExePath } else { $exe = Find-WTHostExePath }
    $exeDir = $null
    if ($exe) {
        # A path with no folder (never what Windows reports) names no build.
        try { $exeDir = [System.IO.Path]::GetDirectoryName($exe) } catch { $exeDir = $null }
    }
    if ($exeDir) {
        $folder = [System.IO.Path]::GetFileName($exeDir)
        $parent = $null
        $up = [System.IO.Path]::GetDirectoryName($exeDir)
        if ($up) { $parent = [System.IO.Path]::GetFileName($up) }

        # <Name>_<Ver>_<Arch>_<Res>_<PublisherId>, and only under WindowsApps: an
        # extracted copy in a folder named like a package is not the Store build.
        # Portable mode is checked second because upstream honours .portable only
        # for unpackaged builds -- as any item, the way std::filesystem::exists does.
        if ($folder -match '^([^_]+)_[^_]+_[^_]*_[^_]*_([a-z0-9]{13})$' -and $parent -eq 'WindowsApps') {
            $expected = & $packaged ('{0}_{1}' -f $Matches[1], $Matches[2])
        } else {
            $isPortable = $false
            try { $isPortable = [bool](Test-Path -LiteralPath (Join-Path $exeDir '.portable' -ErrorAction Stop)) } catch { $isPortable = $false }
            if ($isPortable) {
                $expected = Join-Path (Join-Path $exeDir 'settings') 'settings.json'
            } else {
                $expected = & $unpackaged
            }
        }

        if (-not $expected) {
            Write-Error (('This session runs under the Windows Terminal at {0}, which keeps its settings.json under LOCALAPPDATA, and LOCALAPPDATA is not set here, so tstyles edits no other build''s file instead. ' -f $exe) + $setOverride)
            return
        }
        if (& $isFile $expected) { return $expected }
        Write-Error (('This session runs under the Windows Terminal at {0}. tstyles expected its settings.json at {1} and found none there, so it edits no other build''s file instead. ' -f $exe, $expected) + $setOverride)
        return
    }

    # 3. No host: WT_SETTINGS_DIR. Only here, because when the tree names a host
    # the two can disagree, and an inherited one belongs to another build.
    $settingsDir = & $get 'WT_SETTINGS_DIR'
    if ($settingsDir) {
        $fromDir = $null
        try { $fromDir = Join-Path $settingsDir 'settings.json' -ErrorAction Stop } catch { $fromDir = $null }
        if (& $isFile $fromDir) { return $fromDir }
    }

    # 4. Still nothing: the one settings.json there is, if there is one. Never one
    # chosen from several -- that guess is what wrote Stable's file.
    $found = @()
    foreach ($candidate in @(
            (& $packaged 'Microsoft.WindowsTerminal_8wekyb3d8bbwe'),
            (& $packaged 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe'),
            (& $packaged 'Microsoft.WindowsTerminalCanary_8wekyb3d8bbwe'),
            (& $unpackaged))) {
        if (& $isFile $candidate) { $found += $candidate }
    }
    if ($found.Count -eq 1) { return $found[0] }
    if ($found.Count -eq 0) {
        Write-Error 'Could not locate Windows Terminal settings.json.'
        return
    }

    $lines = @('Could not tell which Windows Terminal''s settings.json to edit, and will not guess between:')
    foreach ($f in $found) { $lines += ('  ' + $f) }
    # The -EnvTable only when one was bound, so a real call asks about the live
    # environment, as every other caller of Get-TerminalKind does.
    $kindSplat = @{}
    if ($PSBoundParameters.ContainsKey('EnvTable')) { $kindSplat['EnvTable'] = $EnvTable }
    if ((Get-TerminalKind @kindSplat) -eq 'WindowsTerminal') {
        $lines += 'This session carries a Windows Terminal tab''s WT_SESSION, but its process does not lead back to a running WindowsTerminal.exe that tstyles can read. Set $env:TSTYLES_WT_SETTINGS to the settings.json of the Windows Terminal this runs in (its Settings > Open JSON file opens it), for this session (not in $PROFILE, which every build''s tabs load).'
    } else {
        $lines += 'Open a new tab in the Windows Terminal you want styled and run it there, or set $env:TSTYLES_WT_SETTINGS to that build''s settings.json for this session (not in $PROFILE, which every build''s tabs load). apply.ps1 also takes the file as -SettingsPath.'
    }
    Write-Error ($lines -join [Environment]::NewLine)
}

function Find-WTHostExePath {
    # The WindowsTerminal.exe this session runs under: the nearest ancestor of that
    # name, or $null. A tab's shell is WT's own child -- WT creates the ConPTY client
    # itself (ConptyConnection.cpp) -- and shells started in the tab add levels.
    # It says which Windows Terminal started this process tree, not whether the
    # session is that terminal's tab: that is Get-TerminalKind's question.
    #
    # One Get-ProcessRecord per level. It stops at a lookup that finds nothing, PID
    # 0 or 4, an ID it has seen, 32 levels, or a parent created after its child
    # (that ID was reused). Off Windows it looks nothing up. Paid only by the
    # commands that write settings.json; no cache.
    #
    # -StartId / -Platform are test seams; real callers omit them. -Platform
    # defaults to Get-TStylesPlatform, never $IsWindows, which is $null on 5.1.
    [CmdletBinding()]
    param(
        [int]$StartId = $PID,
        [string]$Platform = (Get-TStylesPlatform)
    )

    if ($Platform -ne 'Windows') { return $null }

    $seen  = @{}
    $id    = $StartId
    $child = $null
    for ($depth = 0; $depth -lt 32; $depth++) {
        if ($id -le 0 -or $id -eq 4 -or $seen.ContainsKey($id)) { return $null }
        $seen[$id] = $true
        $rec = Get-ProcessRecord -Id $id
        if (-not $rec) { return $null }
        if ($child -and $rec.Started -and $child.Started -and $rec.Started -gt $child.Started) { return $null }
        if ($rec.Name -eq 'WindowsTerminal.exe') {
            if ($rec.Path) { return $rec.Path }
            return $null
        }
        $child = $rec
        $id    = $rec.ParentId
    }
    return $null
}

function Get-ProcessRecord {
    # One process as Find-WTHostExePath reads it -- ParentId ([int], so the walk's
    # seen-set and a test's table agree), Name, Path, Started (UTC) -- or $null when
    # Windows will not say. Win32_Process through CIM on both engines: Get-Process's
    # .Parent is pwsh 6+ only, and one reader gives one answer. This is the only
    # place it is read, so tests/Get-ProcessRecord.Tests.ps1 can check the names and
    # types on the Windows legs. -OperationTimeoutSec bounds each query.
    [CmdletBinding()]
    param([Parameter(Mandatory)][int]$Id)

    $p = $null
    try {
        # The filter interpolates an [int], never text.
        $p = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $Id" `
            -Property ProcessId, ParentProcessId, Name, ExecutablePath, CreationDate `
            -OperationTimeoutSec 10 -ErrorAction Stop | Select-Object -First 1
    } catch { return $null }
    if (-not $p) { return $null }

    # A value that will not convert is Windows not saying, too: the walk then
    # stops at the safe answer, no host, rather than throwing into the command.
    try {
        $started = $null
        if ($p.CreationDate) { $started = ([datetime]$p.CreationDate).ToUniversalTime() }
        return [pscustomobject]@{
            ParentId = [int]$p.ParentProcessId
            Name     = [string]$p.Name
            Path     = [string]$p.ExecutablePath
            Started  = $started
        }
    } catch { return $null }
}

function Get-CurrentWTProfileName {
    param($Settings)
    if (-not $env:WT_PROFILE_ID) { return $null }
    # Get-WTProfileShape reads both shapes of `profiles`, the list inside an
    # object and the legacy flat array; reading profiles.list here missed the
    # second, so nothing could auto-detect a profile in that file (#56).
    $entry = @((Get-WTProfileShape -Settings $Settings).List) |
        Where-Object { $_.guid -eq $env:WT_PROFILE_ID } | Select-Object -First 1
    if ($entry) { return $entry.name }
    return $null
}

function Resolve-ProfileArgument {
    <#
    .SYNOPSIS
    Which Windows Terminal profile a command was pointed at: -Target, or the
    second word.

    .DESCRIPTION
    `tstyles eva Ubuntu`, `tstyles random Ubuntu` and `tstyles reset Ubuntu`
    put the profile in the second positional. The style and random arms
    forwarded only -Target, so the name was dropped and the tab you were in took
    the style under "Style applied", spending settings.json.bak (#57); reset
    read the second word, with -Target winning silently when both were given.
    All three arms ask this function instead.

    Target is -Target when it is non-empty, else the second word. When both are
    given and differ -- compared case-insensitively, as Resolve-WTProfileTarget
    matches profile names -- Target is $null and Error says why: picking one
    would act on a profile the user may not have meant.
    #>
    param([string]$Target, [string]$Positional)
    if ($Target -and $Positional -and $Target -ne $Positional) {
        return [pscustomobject]@{
            Target = $null
            Error  = "'$Positional' and -Target '$Target' name two different profiles. Give just one."
        }
    }
    $chosen = $Positional
    if ($Target) { $chosen = $Target }
    return [pscustomobject]@{ Target = $chosen; Error = $null }
}

function Get-WTOnlyArgumentNote {
    <#
    .SYNOPSIS
    The lines saying that an argument only Windows Terminal uses was ignored.

    .DESCRIPTION
    A profile name and -BackgroundImage mean something only to Windows Terminal,
    whose settings.json holds the profiles and their backgrounds. Elsewhere the
    apply and the reset ignore both, and did it without a word (#38). Empty on
    Windows Terminal; otherwise the profile's line, then the image's. The
    dispatcher prints them rather than Apply-StyleDirect or Reset-StyleDirect,
    because tstyles delete hands those two a -Target of its own.

    The reason given is "this isn't Windows Terminal", except in a WSL tab of
    Windows Terminal. Windows Terminal forwards WT_SESSION into WSL through
    WSLENV, where pwsh is a Linux install that Get-TerminalKind calls Unknown:
    the tab is Windows Terminal, and what stands in the way is that its
    settings.json is on the Windows side. That tab gets that reason, and the
    way round it the wiki gives. Which tab this is, Get-TerminalKind
    -IncludeWSLTab answers: it is the one reader of WT_SESSION.

    -EnvTable and -Platform are Get-TerminalKind's test seams, handed on to it;
    real callers omit both. Advanced, so a misspelled seam is a binding error.
    #>
    [CmdletBinding()]
    param(
        [string]$Kind,
        [string]$Target,
        [bool]$BackgroundImageProvided,
        [hashtable]$EnvTable,
        [string]$Platform
    )
    $lines = @()
    if ($Kind -eq 'WindowsTerminal') { return $lines }
    $kindSeams = @{}
    if ($PSBoundParameters.ContainsKey('EnvTable')) { $kindSeams['EnvTable'] = $EnvTable }
    if ($PSBoundParameters.ContainsKey('Platform')) { $kindSeams['Platform'] = $Platform }
    $why = "and this isn't Windows Terminal."
    if ($Kind -eq 'Unknown' -and (Get-TerminalKind -IncludeWSLTab @kindSeams) -eq 'WindowsTerminalWSL') {
        $why = "in a settings.json on the Windows side that this shell can't reach. Run it from a PowerShell tab of this Windows Terminal."
    }
    if ($Target) {
        $lines += "Ignored '$Target': it names a Windows Terminal profile, $why"
    }
    if ($BackgroundImageProvided) {
        $lines += "Ignored -BackgroundImage: it sets a Windows Terminal profile's background, $why"
    }
    return $lines
}

function Get-StyleCacheDir {
    # The per-user, WRITABLE cache dir for a style's lazily-fetched background.
    # Single source of truth shared by Get-StyleBundledBackground, Test-StyleResolved,
    # and the picker's prefetch job so the writer and the readers can never drift.
    # The prefetch job runs in a separate runspace without $script: scope, so it
    # re-derives the same path from the data root -- keep this formula in sync
    # with that derivation (Join-Path (Join-Path $DataRoot 'cache') <name>).
    #
    # Nested Join-Path, NOT "cache\$StyleName": the 3-argument Join-Path is
    # PowerShell 6+ only (WinPS 5.1 takes two positional paths), and a literal
    # backslash is not a separator on macOS/Linux -- it would produce a single
    # file named "cache\eva" instead of the cache/eva directory.
    param([Parameter(Mandatory)][string]$StyleName)
    Join-Path (Join-Path $script:TStylesDataRoot 'cache') $StyleName
}


function Invoke-TerminalStylesStateMigration {
    # Migrates pre-0.2.0 data layout to 0.2.0:
    #   - Cached background.<ext> files move from $ModuleRoot\styles\<name>\
    #     to $DataRoot\cache\<name>\.
    #   - .no-background negative-cache markers move similarly.
    # Idempotent. Skips work if the marker file exists.
    $marker = Join-Path $script:TStylesDataRoot '.migrated-0.2.0'
    if (Test-Path -LiteralPath $marker) { return }

    # Claim the migration immediately (before the move loop) so a second shell
    # importing the module concurrently -- e.g. several WT tabs opened at once --
    # sees the marker and bails instead of racing the same Move-Item calls. The
    # moves are best-effort and self-healing (a background missed here re-fetches
    # into the cache dir on demand), so claiming up front is the safe trade.
    try { New-Item -ItemType File -Path $marker -Force | Out-Null } catch { }

    $stylesDir = Join-Path $script:TStylesModuleRoot 'styles'
    if (-not (Test-Path -LiteralPath $stylesDir)) { return }

    foreach ($styleDir in Get-ChildItem -LiteralPath $stylesDir -Directory) {
        $styleName = $styleDir.Name
        $cacheDir = Join-Path (Join-Path $script:TStylesDataRoot 'cache') $styleName

        # Move cached background files
        foreach ($ext in @(Get-BackgroundImageExtensions)) {
            $src = Join-Path $styleDir.FullName "background.$ext"
            if (Test-Path -LiteralPath $src) {
                if (-not (Test-Path -LiteralPath $cacheDir)) {
                    try { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null } catch { }
                }
                $dest = Join-Path $cacheDir "background.$ext"
                try {
                    Move-Item -LiteralPath $src -Destination $dest -Force -ErrorAction Stop
                } catch {
                    # Source might be read-only (PSGallery install with stale
                    # bundled file from manual user copy). Acceptable -- the
                    # bundled file stays readable in place.
                }
            }
        }

        # Move negative-cache marker
        $srcMarker = Join-Path $styleDir.FullName '.no-background'
        if (Test-Path -LiteralPath $srcMarker) {
            if (-not (Test-Path -LiteralPath $cacheDir)) {
                try { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null } catch { }
            }
            try {
                Move-Item -LiteralPath $srcMarker -Destination (Join-Path $cacheDir '.no-background') -Force -ErrorAction Stop
            } catch { }
        }
    }
    # Marker was already written at the top (claim-before-work); nothing to do here.
}


# Every word Invoke-TerminalStyle dispatches BEFORE it considers a style name.
# A style called one of these can be created and will list, tab-complete and
# show in the picker -- and can never be applied, because the dispatch arm wins.
# Naming a style `reset` was the sharp case: `tstyles reset` ran Reset-StyleDirect
# (OSC reset, cleared the style record and shell state, deleted current-style.ps1)
# and reported "Reset <terminal> to its unstyled default."
$script:TStylesSubcommands = @(
    'create', 'current', 'delete', 'font', 'help', 'list', 'ls', 'random', 'register',
    'reset', 'restore', 'share', 'shell-init', 'shell-remove', 'show', 'submit', 'trash', 'tune',
    'update', 'uninstall', 'profiles', 'vscode')

function Test-StyleNameIsSingleSegment {
    <#
    .SYNOPSIS
    Is $Name one directory name, rather than a path?

    .DESCRIPTION
    The gate every name-to-path conversion passes through. It rejects ONLY what
    stops a name being a single path segment -- it is deliberately not a
    taste test.

    Why it exists: the tuner composes its scratch directory under the data root
    and removes it, whole and recursive, in a finally block. `.tune-preview` and
    `styles` are both single-segment children of that root, so a name reaching
    up a level makes the two paths the same directory -- the scratch dir IS the
    style dir -- and `tstyles tune ../styles/eva` deleted styles/eva on the way
    out, reporting "Reverted." and exiting 0. A tune.json `base` carrying the
    same thing did it with nothing unusual typed.

    Why it is not the stricter rule the tuner applies to names it CREATES: a
    hand-authored style is just a folder the user drops in, and README's
    "Adding your own style" puts no constraint on what it is called. Rejecting
    spaces or non-ASCII here would break every such style at once and say
    nothing: this gate is what Get-StyleDir resolves through, and
    Get-AvailableStyles admits exactly what Get-StyleDir resolves -- so `My
    Theme` would stop applying, stop tuning, stop listing and stop
    tab-completing, and the folder the user dropped in would simply cease to
    exist as far as the tool is concerned. Reject paths, not names.

    Returns $true/$false; never throws.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($Name -eq '.' -or $Name -eq '..')    { return $false }
    if ($Name.IndexOfAny([char[]]@('/', '\')) -ge 0) { return $false }
    if ($Name.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { return $false }
    # Control characters are legal in a POSIX filename and never intended here.
    if ($Name -match '[\x00-\x1f\x7f]')      { return $false }
    # One path segment cannot exceed this on any filesystem the project targets.
    if ($Name.Length -gt 255)                { return $false }
    return $true
}

function Test-StyleNameValid {
    <#
    .SYNOPSIS
    Is $Name acceptable for a style this tool is about to CREATE?

    .DESCRIPTION
    Stricter than Test-StyleNameIsSingleSegment, and applied only where the
    tool invents a new directory rather than resolving one that already exists
    -- today that is the tuner's Save-As prompt, which has enforced
    `^[A-Za-z0-9._-]+$` since it was written.

    Two things the character class alone still admits are excluded. `.` and
    `..` match it and are not names but directories: saving under either wrote
    the style's four files into the styles directory itself or its parent,
    producing something `tstyles list` could never show. And a name long enough
    to push the path past the OS limit threw a raw .NET path exception from
    inside Save-TunedStyle, after the user had already committed to the save.

    Resolving an EXISTING style deliberately does not use this -- see
    Test-StyleNameIsSingleSegment for why.

    Returns $true/$false; never throws.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Name)

    if (-not (Test-StyleNameIsSingleSegment -Name $Name)) { return $false }
    if ($Name.Length -gt 64) { return $false }
    # A subcommand name produces a style that can never be applied: the dispatch
    # arm for it runs first, so `tstyles <name>` does the subcommand instead.
    if ($script:TStylesSubcommands -contains $Name.ToLowerInvariant()) { return $false }
    # -cmatch: -match ignores case, and .NET folds the Kelvin sign (U+212A) to
    # 'k', and under some cultures the dotted capital I (U+0130) to 'i'. The class
    # already lists both cases of every letter it means.
    return ($Name -cmatch '^[A-Za-z0-9._-]+$')
}

function Get-StyleNameRuleText {
    # Test-StyleNameValid's rule, as the sentence the tuner and the creator
    # show when a name fails it.
    "Use letters, digits, dot, underscore, or hyphen (max 64, and not '.' or '..')."
}

function Get-StyleDir {
    # Resolves a style name to its on-disk directory, checking the user
    # dir first ($DataRoot\styles\<name>\) then the bundled dir
    # ($ModuleRoot\styles\<name>\). Returns $null if neither has a
    # scheme.json for that name. User-wins matches Get-AvailableStyles'
    # union-and-dedup precedence.
    param([Parameter(Mandatory)][string]$StyleName)

    # The choke point. Every path built from a style name -- the style dir
    # itself, the tuner's scratch dir, the background cache -- starts from a
    # name that resolved here, so refusing a name that is not a single
    # directory segment here keeps a separator out of all of them. Callers
    # already handle $null as "no such style", which is the honest answer:
    # `../styles/eva` is not a style, and treating it as one let the tuner
    # delete the real one.
    #
    # The SEGMENT test, not the stricter create-time one: a hand-authored style
    # is whatever folder name the user chose, and rejecting spaces or non-ASCII
    # here would break styles that already work and that README invites.
    if (-not (Test-StyleNameIsSingleSegment -Name $StyleName)) { return $null }

    $userDir = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $StyleName
    if (Test-Path -LiteralPath (Join-Path $userDir 'scheme.json')) { return $userDir }

    $bundledDir = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') $StyleName
    if (Test-Path -LiteralPath (Join-Path $bundledDir 'scheme.json')) { return $bundledDir }

    return $null
}

function Get-StyleContentHash {
    <#
    .SYNOPSIS
    A content fingerprint for one style directory, or $null when it cannot be read.

    .DESCRIPTION
    "Whose style is this?" had no answer on the bootstrap layout, where the
    install directory IS the data root and a folder the user hand-dropped under
    a bundled name sits at the same path as the shipped one. Only tune.json
    transferred ownership -- and tune.json is written by Save-TunedStyle alone,
    never by the hand-drop README.md documents ("If you drop in a folder with
    the same name as a bundled theme, your version wins"). So `tstyles update`
    copied the shipped style straight over it with no backup, and `tstyles
    uninstall` listed it for deletion one line after printing "PRESERVE user
    state".

    The missing evidence is what the install PLACED. This hashes a style
    directory -- every file under it, by sorted relative path, name and bytes --
    so the installer can record what it laid down and a later run can tell
    "still ours" from "the user has changed this".

    $null, never a hash, for a directory that is missing or unreadable: "cannot
    say" must not be able to masquerade as "unchanged".
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    if (-not (Test-Path -LiteralPath $StyleDir)) { return $null }
    try {
        $root = [System.IO.Path]::GetFullPath($StyleDir).TrimEnd([System.IO.Path]::DirectorySeparatorChar)
        $rel = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $StyleDir -File -Recurse -Force -ErrorAction Stop)) {
            if (-not $f.FullName.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
            $rel += ($f.FullName.Substring($root.Length).TrimStart('/', '\') -replace '\\', '/')
        }
        $rel = @($rel | Sort-Object -CaseSensitive)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            foreach ($r in $rel) {
                $head = [System.Text.Encoding]::UTF8.GetBytes($r + "`n")
                [void]$sha.TransformBlock($head, 0, $head.Length, $null, 0)
                $bytes = [System.IO.File]::ReadAllBytes((Join-Path $root ($r -replace '/', [System.IO.Path]::DirectorySeparatorChar)))
                if ($bytes.Length -gt 0) { [void]$sha.TransformBlock($bytes, 0, $bytes.Length, $null, 0) }
            }
            [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
            return ([System.BitConverter]::ToString($sha.Hash) -replace '-', '').ToLowerInvariant()
        } finally { $sha.Dispose() }
    } catch { return $null }
}

function Get-InstalledStyleHash {
    <#
    .SYNOPSIS
    The fingerprint the install recorded for each style it placed, or $null.

    .DESCRIPTION
    Reads `.installed-styles`, written beside `.installed-files` by
    Write-InstallManifest: one `<sha256>  <name>` line per style the release
    shipped. $null -- not an empty table -- when the file is absent or
    unreadable, for the same reason Get-InstalledStyleClaim returns $null: "the
    install cannot say" and "the install placed nothing" are opposite answers,
    and only one of them is allowed to reclassify a style as the user's.
    #>
    param([Parameter(Mandatory)][string]$DataDir)
    $path = Join-Path $DataDir '.installed-styles'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $lines = [System.IO.File]::ReadAllLines($path, [System.Text.UTF8Encoding]::new($false))
    } catch { return $null }
    $map = @{}
    foreach ($l in $lines) {
        if ("$l".Trim() -match '^([0-9a-f]{64})\s+(\S.*)$') { $map[$Matches[2].Trim()] = $Matches[1] }
    }
    if ($map.Count -eq 0) { return $null }
    return $map
}

function Test-StyleDirectoryIsUsers {
    <#
    .SYNOPSIS
    Has this style directory stopped being the install's?

    .DESCRIPTION
    ONE function, read by all three places that used to decide it separately and
    agreed only about the tuner: install.ps1's styles merge (`tstyles update`),
    Get-UninstallPlan (`tstyles uninstall`) and Get-StyleOrigin (`tstyles list`
    / `tstyles delete`). All three asked "does it carry tune.json?", which is
    true of a tuner Overwrite save and false of the hand-dropped override
    README.md documents.

    Two ways to be the user's:
      * tune.json -- a tuner save under a bundled name, as before.
      * the content no longer matches what the install recorded placing.

    A style the install never claimed answers $false here: that is not "the
    install's", it is "this rule has nothing to say", and the caller's own
    evidence (the manifest, the roots) decides. Same for a directory whose hash
    cannot be computed -- the answer there is today's behaviour, not a guess.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        $Recorded = $null
    )
    if (Test-Path -LiteralPath (Join-Path $StyleDir 'tune.json')) { return $true }
    if (-not ($Recorded -is [hashtable])) { return $false }
    $name = Split-Path -Leaf $StyleDir
    if (-not $Recorded.ContainsKey($name)) { return $false }
    $current = Get-StyleContentHash -StyleDir $StyleDir
    if (-not $current) { return $false }
    return ($current -ne $Recorded[$name])
}

function Get-AvailableStyles {
    # Returns DirectoryInfo for every styles/<name>/ that Get-StyleDir resolves,
    # merged from two locations:
    #   1. $DataRoot\styles\<name>\ -- user dir, persistent across updates
    #   2. $ModuleRoot\styles\<name>\ -- bundled, install-managed
    # User-wins on name collision (matches Get-StyleDir's precedence).
    # Sorted alphabetically by name.
    #
    # The admission test IS Get-StyleDir, not a second copy of "does this folder
    # have a scheme.json", because the copy diverged from it in two ways at
    # once. `Get-ChildItem -Directory` without -Force never returned a
    # dot-prefixed directory on Unix, and `Test-Path (Join-Path ...)` without
    # -LiteralPath read `dev[1]/scheme.json` as a wildcard PATTERN, which
    # matches nothing. Both kinds of style resolved, applied, tuned and deleted
    # perfectly while being absent from every enumeration: no row in `tstyles
    # list`, no tab-completion, never picked by `random`, and `tstyles .wip`
    # answered "Unknown command or style" for a style the tuner had just
    # created (the dispatch matches the argument through here, not through
    # Get-StyleDir). Worse, the delete consent screen names the tuned children
    # that lose their brightness/saturation off this same call, so it destroyed
    # deltas it had just told the user it would not touch.
    $userStylesDir    = Join-Path $script:TStylesDataRoot   'styles'
    $bundledStylesDir = Join-Path $script:TStylesModuleRoot 'styles'

    $user = if (Test-Path -LiteralPath $userStylesDir) {
        @(Get-ChildItem -LiteralPath $userStylesDir -Directory -Force | Where-Object {
            Get-StyleDir -StyleName $_.Name
        })
    } else { @() }

    $bundled = if (Test-Path -LiteralPath $bundledStylesDir) {
        @(Get-ChildItem -LiteralPath $bundledStylesDir -Directory -Force | Where-Object {
            Get-StyleDir -StyleName $_.Name
        })
    } else { @() }

    $userNames = @($user | ForEach-Object Name)
    @(@($user) + @($bundled | Where-Object { $_.Name -notin $userNames })) | Sort-Object Name
}

function Get-ListedStyleName {
    <#
    .SYNOPSIS
    The name a style is listed under, for a name typed in any case; $null when
    no style is listed under it.

    .DESCRIPTION
    The listed name is the folder's own spelling (Get-AvailableStyles). An
    exact match wins, else the first that matches ignoring case, which is how
    the dispatcher has always matched a style argument.

    Why it matters: on a case-insensitive file system Get-StyleDir resolves
    'EVA' to the folder 'eva', so a miscased name applies, and every later step
    carried it as typed. In WezTerm per-tab mode that broke the tab: the
    module's LOOKS table is keyed by folder name and Lua compares strings
    exactly, so a DEFAULT or a tag of 'EVA' named no look at all. The
    dispatcher and the per-tab module writer ask here; delete, submit, the
    tuner, apply.ps1 and the per-tab publish ask through
    Resolve-TypedStyleName.

    -Listed is the names to search, for a caller that has already listed them.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Name,
        [string[]]$Listed
    )
    if (-not $Name) { return $null }
    if (-not $PSBoundParameters.ContainsKey('Listed')) {
        $Listed = @(Get-AvailableStyles | ForEach-Object { $_.Name })
    }
    foreach ($n in $Listed) { if ($n -ceq $Name) { return $n } }
    foreach ($n in $Listed) { if ($n -eq $Name) { return $n } }
    return $null
}

function Resolve-TypedStyleName {
    <#
    .SYNOPSIS
    The name to carry on with, for a style name as typed: the name it is
    listed under, or the name as typed when no style is listed under it.

    .DESCRIPTION
    Callers resolve on entry, before Get-StyleDir, which finds 'MINE' for the
    folder 'Mine' only where the file system ignores case. The listed spelling
    is the answer of Get-ListedStyleName, by its rule; nothing here compares
    names.

    It answers with the name as typed rather than $null, so each caller's own
    "not found" still answers. An empty name comes back as it is, without
    listing.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Name)
    if (-not $Name) { return $Name }
    $listed = Get-ListedStyleName -Name $Name
    if ($listed) { return $listed }
    return $Name
}

function Test-CurrentStylePromptMatch {
    # $true only when current-style.ps1 and <StyleDir>/profile.ps1 are both
    # files with identical bytes (case-sensitive). Never throws.
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$StyleDir)
    try {
        $sp = Join-Path $StyleDir 'profile.ps1'
        if (-not [System.IO.File]::Exists($script:TStylesCurrent)) { return $false }
        if (-not [System.IO.File]::Exists($sp)) { return $false }
        $a = [System.IO.File]::ReadAllBytes($script:TStylesCurrent)
        $b = [System.IO.File]::ReadAllBytes($sp)
        if ($a.Length -ne $b.Length) { return $false }
        return ([Convert]::ToBase64String($a) -ceq [Convert]::ToBase64String($b))
    } catch {
        return $false
    }
}

function Get-CurrentStyleName {
    # Answers "which style is applied", in this order:
    #   1. The record (current-style.json), when it names a style that still
    #      resolves and the loaded prompt is that style's -- or no prompt is
    #      loaded (-KeepPrompt leaves current-style.ps1 absent). The record
    #      knows which style was applied; a byte scan cannot tell two styles
    #      with the same profile.ps1 apart (a copy with only its colours changed).
    #   2. A byte-for-byte scan of every style's profile.ps1 against
    #      current-style.ps1, first match in listing order, for a prompt loaded
    #      under a record that names another style or none.
    #   3. The record again, when the loaded prompt matches no style.
    #   4. $null.
    #
    # In WezTerm per-tab mode each tab wears its own style, and the per-tab
    # record names it, so that answers first: '' is a tab reset to unstyled (no
    # style, whatever the last applied one was), a name that still resolves is
    # this tab's style, and no entry -- or a style since deleted -- falls through
    # to the global answer below. Off per-tab mode the record is not even read.
    if (Test-WezTermPerTab) {
        $tab = Get-WezTermTabRecord
        if ($null -ne $tab) {
            if ($tab -eq '') { return $null }
            if (Get-StyleDir -StyleName $tab) { return $tab }
        }
    }

    $record = Get-CurrentStyleRecord
    $recordDir = $null
    if ($record -and $record.name) { $recordDir = Get-StyleDir -StyleName ([string]$record.name) }
    $promptLoaded = [System.IO.File]::Exists($script:TStylesCurrent)

    if ($recordDir -and ((-not $promptLoaded) -or (Test-CurrentStylePromptMatch -StyleDir $recordDir))) {
        return [string]$record.name
    }

    if ($promptLoaded) {
        foreach ($style in (Get-AvailableStyles)) {
            if (Test-CurrentStylePromptMatch -StyleDir $style.FullName) { return $style.Name }
        }
    }

    if ($recordDir) { return [string]$record.name }

    return $null
}

function Get-CurrentStyleScheme {
    # The parsed scheme.json of the style in use, or $null when there is none,
    # it is gone, or its scheme.json cannot be read. Never throws: its callers
    # are the ones that put the terminal back, and they must always get an answer.
    try {
        $name = Get-CurrentStyleName
        if (-not $name) { return $null }
        $dir = Get-StyleDir -StyleName $name
        if (-not $dir) { return $null }
        return (Read-StyleJson -StyleDir $dir -FileName 'scheme.json')
    } catch {
        return $null
    }
}

function Test-StyleResolved {
    # A style is "resolved" if we know its background state -- either a
    # bundled background.<ext> exists under $StyleDir (module root), or a
    # cached background.<ext> exists under $DataRoot\cache\<name>\, or a
    # .no-background marker there is STILL IN DATE. Asked in the resolver's
    # order (Get-StyleBundledBackground): a style tuned from another is
    # resolved exactly when its base is, before any cache keyed by its own
    # name. -NoInherit (the recursive base call) keeps it one hop, so a cyclic
    # tune.json (A->B->A) cannot recurse.
    param([Parameter(Mandatory)][string]$StyleDir, [switch]$NoInherit)
    foreach ($ext in @(Get-BackgroundImageExtensions)) {
        if (Test-Path -LiteralPath (Join-Path $StyleDir "background.$ext")) { return $true }
    }
    if (-not $NoInherit) {
        $baseDir = Get-TunedBaseDir -StyleDir $StyleDir
        if ($baseDir) { return (Test-StyleResolved -StyleDir $baseDir -NoInherit) }
    }
    $styleName = Split-Path -Leaf $StyleDir
    $cacheDir = Get-StyleCacheDir -StyleName $styleName
    foreach ($ext in @(Get-BackgroundImageExtensions)) {
        if (Test-Path -LiteralPath (Join-Path $cacheDir "background.$ext")) { return $true }
    }

    # The marker is READ, not merely counted, and the expiry rule is
    # Test-BackgroundProbeSuppressed's -- the one function that owns it. This
    # used to be a bare Test-Path, which is a second implementation of "do we
    # know this style's background state?" that disagreed with the first for
    # exactly the styles that still need work: a 'unreachable' marker is good
    # for one hour and an 'absent' one for thirty days, and a content-free
    # marker (written by releases up to 0.8.5) is expired by definition.
    #
    # What the disagreement cost, all of it Windows-Terminal-only because
    # $wantsBackgrounds gates the picker's use of this: one picker run on a
    # flaky network writes a fresh 'unreachable' marker for every style. An hour
    # later -- online again, the good case -- this said True for all of them, so
    # $missingPaths came back EMPTY and the background prefetch job, whose whole
    # job is to move that work off the input thread, was never started. Every
    # row still claimed "ready" and showed its swatch, and the synchronous
    # resolver ran instead: four serial Invoke-WebRequest at -TimeoutSec 10,
    # from inside $applyTheme (per arrow key) and from $onIdle (~20x a second,
    # with no key pressed at all). Measured: expired marker -> Test-StyleResolved
    # True while Get-StyleBundledBackground made 4 HTTP attempts, 1127 ms for
    # three styles against a 250 ms stand-in for the real 10-second timeout.
    #
    # The read degrades exactly as Get-StyleBundledBackground's does -- a locked
    # or unreadable marker reads as empty text, which is expired, which re-probes.
    $markerPath = Join-Path $cacheDir '.no-background'
    if (Test-Path -LiteralPath $markerPath) {
        $markerText = ''
        try {
            $markerText = [System.IO.File]::ReadAllText($markerPath, [System.Text.UTF8Encoding]::new($false))
        } catch { $markerText = '' }
        if (Test-BackgroundProbeSuppressed -MarkerText $markerText) { return $true }
    }

    return $false
}


# Canonical display names for families TerminalStyles knows about, keyed by
# Get-FontComparisonKey. Used to turn a scanned filename back into the name the
# terminal expects -- "JetBrainsMono-Regular.ttf" is the family "JetBrains Mono",
# and setting a font to "Jet Brains Mono" would simply not resolve.
$script:TStylesKnownFontNames = @{}
foreach ($n in @(
        'JetBrains Mono', 'Fira Code', 'Cascadia Code', 'Cascadia Mono', 'Hack',
        'Source Code Pro', 'IBM Plex Mono', 'DejaVu Sans Mono', 'Liberation Mono',
        'Ubuntu Mono', 'Noto Sans Mono', 'Consolas', 'Lucida Console',
        'Courier New', 'Courier', 'Menlo', 'Monaco', 'SF Mono', 'Andale Mono',
        'PT Mono', 'MonoLisa', 'Iosevka', 'Victor Mono', 'Cousine')) {
    $script:TStylesKnownFontNames[(($n -replace '[^A-Za-z0-9]', '').ToLowerInvariant())] = $n
}


# === Public command ===

function Invoke-TerminalStyle {
    [CmdletBinding()]
    param(
        # Positional argument: a subcommand (list / current / random / tune /
        # register / update / uninstall / help), or a bundled style name
        # (umbrella / eva / ...). Use -Target to specify a Windows Terminal
        # profile explicitly; an unrecognized arg prints help.
        [Parameter(Position=0)]
        [string]$Arg,
        # Second positional: a style name for `tstyles tune <name>` and the
        # other subcommands that take one, or the Windows Terminal profile for
        # `tstyles <style>`, `random` and `reset` (Resolve-ProfileArgument).
        # Backward-compatible -- existing single-positional usage binds to
        # $Arg only.
        [Parameter(Position=1)]
        [string]$SubArg,
        [string]$OutputPath,
        # Explicit Windows Terminal profile to apply to (defaults to the
        # current tab's profile via $env:WT_PROFILE_ID).
        [string]$Target,
        [string]$BackgroundImage,
        [switch]$Update,
        # Used with `tstyles update -Force` to skip the same-SHA optimization
        # and force a full reinstall (e.g., after a botched install).
        [switch]$Force,
        # Apply a style's visuals but keep your own prompt (skip the style's
        # prompt/banner). Threaded to Apply-StyleDirect for `tstyles <name>`.
        [switch]$KeepPrompt,
        # Terminal.app only: open a new window carrying the style's background
        # image, which no escape sequence can deliver to the current one.
        [switch]$NewWindow,
        # `tstyles uninstall -DeleteData`: also delete the data root (active
        # style, cached backgrounds, tuned styles, shell staging). Without it
        # uninstall removes only install-managed files and leaves user state,
        # so a reinstall picks up where you left off.
        [switch]$DeleteData,
        # `tstyles profiles -Clean`: delete the numbered Terminal.app copies that
        # -NewWindow recorded making, never one it has no record of.
        [switch]$Clean,
        # Pre-granted consent for the confirm prompts on `register` and
        # `uninstall`. Those prompts now REFUSE rather than assume when there
        # is no console to answer at, so automation that genuinely means it
        # says so with this.
        [switch]$Yes,
        # `tstyles <style> -City <name>`: the city a style that follows the
        # weather reads it for. An empty name forgets it. Bound-or-not is what
        # matters, so an empty string is a value (see Set-WeatherCity).
        [AllowEmptyString()][string]$City
    )

    # -City belongs to applying a style. Said before anything runs, so a
    # command that would have ignored it does not look as if it took it.
    if ($PSBoundParameters.ContainsKey('City') -and
        ($Update -or -not $Arg -or $script:TStylesSubcommands -contains $Arg)) {
        throw '-City goes with a style, as in: tstyles <style> -City <name>'
    }

    # Export does not need a terminal or a refresh of staged shell files.
    if ($Arg -eq 'share' -and -not $Update) {
        Invoke-TerminalStyleShare -Name $SubArg -OutputPath $OutputPath
        return
    }
    if ($PSBoundParameters.ContainsKey('OutputPath')) { throw '-OutputPath is only available with tstyles share.' }
    $bgProvided = $PSBoundParameters.ContainsKey('BackgroundImage')

    # Bring copies staged by an older release up to this one (spec section 2).
    # Not for update/uninstall/shell-remove: the first replaces the module under
    # us, the other two take the copies away.
    #
    # What the refresh says (the rc-file line, the failure notice) is captured
    # with 6>&1 into $refreshRecord, which always exists, and printed at once (on
    # stderr when stdout is captured: Show-StagedRefreshRecord). The picker's
    # Clear-Host and the tuner's and creator's screens also clear the scrollback,
    # and the refresh speaks once per upgrade, so those paths print the record
    # again where they would have erased it ($showPendingUpdate, and after the
    # tune and create calls below). The status string is filtered out: it is not
    # output.
    $refreshRecord = @()
    if (-not $Update -and $Arg -notin @('update', 'uninstall', 'shell-remove')) {
        $refreshRecord = @(Invoke-StagedCopiesRefresh 6>&1 |
            Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
        Show-StagedRefreshRecord -Record $refreshRecord
    }

    # --- Subcommand dispatch ---
    if ($Update -or $Arg -eq 'update')   { Invoke-TerminalStylesUpdate -Force:$Force; return }
    if ($Arg -eq 'font')                 { Invoke-TerminalStyleFont -Name $SubArg -Target $Target; return }
    if ($Arg -eq 'list' -or $Arg -eq 'ls') { Show-StyleList;                return }
    if ($Arg -eq 'current')              { Show-CurrentStyle;               return }
    if ($Arg -eq 'show')                 { Invoke-TerminalStyleShow -Name $SubArg; return }
    if ($Arg -eq 'random')               {
        # The profile can come second, as for a style and for reset: one rule
        # answers the three (Resolve-ProfileArgument), and outside Windows
        # Terminal the name, or -BackgroundImage, is named as ignored.
        $resolved = Resolve-ProfileArgument -Target $Target -Positional $SubArg
        if ($resolved.Error) { Write-Error $resolved.Error; return }
        $Target = $resolved.Target
        if ($Target -or $bgProvided) {
            foreach ($line in @(Get-WTOnlyArgumentNote -Kind (Get-TerminalKind) -Target $Target -BackgroundImageProvided $bgProvided)) {
                Write-Host $line -ForegroundColor Yellow
            }
        }
        Invoke-RandomStyle -Target $Target `
            -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided `
            -KeepPrompt:$KeepPrompt -NewWindow:$NewWindow
        return
    }
    if ($Arg -eq 'reset')                {
        # `tstyles reset Ubuntu` puts "Ubuntu" in $SubArg, the second positional.
        # Reading only -Target meant the name was silently ignored and the
        # AUTO-DETECTED profile was reset instead -- the wrong profile, with a
        # success message. The rule is the style's and random's now, so two
        # different names are refused where -Target used to win silently. A
        # reset takes no image, so only the name can be ignored.
        $resolved = Resolve-ProfileArgument -Target $Target -Positional $SubArg
        if ($resolved.Error) { Write-Error $resolved.Error; return }
        $Target = $resolved.Target
        if ($Target) {
            foreach ($line in @(Get-WTOnlyArgumentNote -Kind (Get-TerminalKind) -Target $Target -BackgroundImageProvided $false)) {
                Write-Host $line -ForegroundColor Yellow
            }
        }
        Reset-StyleDirect -Target $Target; return
    }
    if ($Arg -eq 'tune')                 {
        Invoke-TerminalStyleTune -StyleName $SubArg
        Write-HostRecord -Record $refreshRecord
        return
    }
    if ($Arg -eq 'create')               {
        # The creator asks for everything on its pages. A name, -Target or
        # -BackgroundImage given here would be silently ignored, so it is
        # refused instead, before anything is read or written.
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters
        $extra = @($PSBoundParameters.Keys | Where-Object { $_ -ne 'Arg' -and $common -notcontains $_ })
        if ($extra.Count -gt 0) {
            Write-Host "  tstyles create takes no arguments: run tstyles create, and choose the image, colours, prompt and name on its pages. Nothing was changed." -ForegroundColor Yellow
            return
        }
        Invoke-TerminalStyleCreate
        Write-HostRecord -Record $refreshRecord
        return
    }
    if ($Arg -eq 'submit')               {
        # Only the name: a -Target or -BackgroundImage would be silently
        # ignored, so it is refused instead, before anything is read.
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters
        $extra = @($PSBoundParameters.Keys | Where-Object { $_ -notin @('Arg', 'SubArg') -and $common -notcontains $_ })
        if ($extra.Count -gt 0) {
            Write-Host "  tstyles submit takes only a style name: tstyles submit <name>. Nothing was submitted." -ForegroundColor Yellow
            return
        }
        Invoke-TerminalStyleSubmit -Name $SubArg; return
    }
    if ($Arg -eq 'help')                 { Show-TerminalStyleHelp -Command $SubArg; return }
    if ($Arg -eq 'register')             { Invoke-TerminalStylesRegister -Force:$Force -Yes:$Yes; return }
    if ($Arg -eq 'shell-init')           { Invoke-TerminalStylesShellInit -Force:$Force; return }
    if ($Arg -eq 'shell-remove')         { Invoke-TerminalStylesShellInit -Remove; return }
    if ($Arg -eq 'delete')               { Invoke-TerminalStyleDelete -Name $SubArg -Target $Target -Yes:$Yes; return }
    if ($Arg -eq 'trash')                { Show-StyleTrashList; return }
    # [void], because this one returns a STATUS rather than printing only --
    # 'restored' / 'none' / 'taken' / 'failed' is for callers and tests, and
    # letting it fall out of the dispatcher would print the word to the console
    # under everything the command already said.
    if ($Arg -eq 'restore')              { [void](Invoke-TerminalStyleRestore -Name $SubArg); return }
    if ($Arg -eq 'uninstall')            { Invoke-TerminalStylesUninstall -DeleteData:$DeleteData -Yes:$Yes; return }
    if ($Arg -eq 'profiles')             { Invoke-TerminalStyleProfiles -Clean:$Clean -Yes:$Yes; return }
    if ($Arg -eq 'vscode')               { Invoke-TerminalStyleVSCode -Action $SubArg; return }

    # If $Arg matches a bundled style, apply it directly (no picker), under the
    # name it is listed by: 'EVA' applies 'eva' (Get-ListedStyleName says why).
    if ($Arg) {
        $styleMatch = Get-ListedStyleName -Name $Arg
        if ($styleMatch) {
            # The profile can come second: tstyles eva Ubuntu (Resolve-ProfileArgument).
            $resolved = Resolve-ProfileArgument -Target $Target -Positional $SubArg
            if ($resolved.Error) { Write-Error $resolved.Error; return }
            $Target = $resolved.Target
            if ($Target -or $bgProvided) {
                foreach ($line in @(Get-WTOnlyArgumentNote -Kind (Get-TerminalKind) -Target $Target -BackgroundImageProvided $bgProvided)) {
                    Write-Host $line -ForegroundColor Yellow
                }
            }
            # The city: set by -City, or asked for once by a style that
            # follows the weather. Here and nowhere else, so nothing but a
            # typed `tstyles <style>` ever asks.
            $weatherStyleDir = Get-StyleDir -StyleName $styleMatch
            if ($weatherStyleDir) {
                if ($PSBoundParameters.ContainsKey('City')) {
                    Set-WeatherCity -Name $City -StyleDir $weatherStyleDir
                } else {
                    Initialize-StyleWeather -StyleDir $weatherStyleDir
                }
            }
            Apply-StyleDirect -StyleName $styleMatch -Target $Target `
                -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided `
                -KeepPrompt:$KeepPrompt -NewWindow:$NewWindow -Weather
            return
        }
        # Not a subcommand and not a style name: show help instead of silently
        # opening the picker against a (likely bogus) profile name. To target a
        # specific Windows Terminal profile, use the -Target parameter.
        Write-Host "Unknown command or style: '$Arg'" -ForegroundColor Yellow
        Show-TerminalStyleHelp
        Write-Host "To target a Windows Terminal profile, use: tstyles -Target '<name>'" -ForegroundColor DarkGray
        return
    }

    # The welcome comes FIRST: it is the introduction, and the font question is
    # the first thing the tool asks of you. Both are one-time and interactive-
    # only, and both sit above the picker's Clear-Host because that is the only
    # place output survives to be read.
    Invoke-WelcomeFirstRun

    # One-time offer of the one terminal that animates what these styles ship.
    # After the welcome, because it only makes sense once you know what the tool
    # is for; before the font prompt, because it is about seeing the styles at
    # all rather than about polish.
    Invoke-WezTermOfferFirstRun

    # One-time opt-in font prompt (fires only in interactive sessions, never for
    # subcommands — they all `return` above before reaching this point).
    Invoke-FontFirstRunPrompt

    # Windows Terminal previews a style by writing settings.json and letting WT
    # reload; every other terminal previews purely through the OSC packet the
    # render loop already emits. So settings.json handling is conditional from
    # here down: $useSettingsFile gates the read, the snapshot, the per-arrow
    # writes, and the Esc revert.
    $termKind        = Get-TerminalKind
    $useSettingsFile = ($termKind -eq 'WindowsTerminal')

    $settingsPath = $null
    $pickerRecovered = $null
    if ($useSettingsFile) {
        $settingsPath = Find-WTSettingsPath
        if (-not $settingsPath) { return }  # Find-WTSettingsPath has already said why.
        # A preview a closed picker or tuner left goes back before the file is
        # read; said now, and again at the exits the screen clear would erase.
        $pickerRecovered = Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $settingsPath
        Show-FilePreviewResult -Result $pickerRecovered
    }

    # Enumerate via the shared helper so the picker shows user + tuned styles
    # too (the same union that list/current/random/dispatch/tab-completion use),
    # not just the bundled set.
    $styles = @(Get-AvailableStyles)
    if (-not $styles) {
        Write-Error "No styles found."
        return
    }

    # Every scheme.json is parsed ONCE, here, and a style whose scheme.json does
    # not parse is dropped before anything downstream is keyed by position --
    # see Get-PickerStyleSet for the two failures an unguarded parse in the
    # pre-load loop produced, one of which left the picker previewing and then
    # APPLYING the previous style's palette under the broken style's name.
    #
    # It sits beside the "No styles found" check on purpose: both answer "is
    # there anything here to pick from", and a style that cannot be parsed
    # cannot be previewed or applied either, so both have to answer before the
    # menu exists. The set that survives is named to the user in the frame
    # itself ($unreadableNote below), which is the only place a picker message
    # can be read -- everything printed above the menu is wiped by its Clear-Host.
    $styleSet   = Get-PickerStyleSet -Styles $styles
    $unreadable = @($styleSet.Unreadable)
    $styles     = @($styleSet.Styles)
    if (-not $styles) {
        Write-Error ("No style can be read, so there is nothing to pick from. Unreadable: {0}" -f
                     (($unreadable | ForEach-Object { "$_ ($($styleSet.UnreadableFile[$_]))" }) -join ', '))
        return
    }

    # Snapshot original (byte-exact for revert)
    # MUST be UTF-8 explicit: Get-Content -Raw in Windows PowerShell 5.1
    # defaults to the system ANSI codepage (Windows-1252 on Spanish locale),
    # which mangles non-ASCII profile names (e.g. "Símbolo del sistema").
    # The mangled string then round-trips through ConvertTo-Json + WriteAllText
    # as UTF-8, doubling the byte count of non-ASCII chars on every call.
    # One validator for both the target we were handed and the one the prompt
    # further down produces. Merge-StyleIntoSettings returns the settings
    # UNTOUCHED for a name that is not in profiles.list, and the picker then
    # wrote them anyway -- and that write is not a no-op, because re-serializing
    # the object ConvertFrom-JsoncText parsed drops every // and /* */ comment and
    # every trailing comma the user wrote. So `tstyles -Target 'NoSuchProfile'`
    # deleted the comments out of settings.json, applied nothing, printed
    # "Style applied" in green, and recorded the style -- after which `tstyles
    # current` and the `*` in `tstyles list` both named a style Windows
    # Terminal had never been told about. Apply-StyleDirect has guarded this
    # since 0.8.17; the picker form never did.
    $validateTarget = {
        param([string]$Name)
        $resolved = Resolve-WTProfileTarget -Settings $originalSettings -TargetName $Name
        if ($resolved.Ok) {
            # Said here, at validation, because it is the last moment the user
            # can read anything: the picker takes the screen on the next frame
            # and clears it again on confirm. The picker writes the style to the
            # resolved profile exactly as `tstyles <style>` does, and was the
            # only one of the pair that never mentioned the tie.
            Write-AmbiguousTargetNote -ResolvedTarget $resolved -TargetName $Name -Verb 'Applying to'
            return $true
        }
        Write-Error (Get-WTTargetNotFoundMessage -ResolvedTarget $resolved -TargetName $Name)
        return $false
    }

    $originalJson     = $null
    $originalSettings = $null
    $settingsSession  = $null
    if ($useSettingsFile) {
        # The session reads the file once; every preview is built from that
        # text, recorded on disk before it is written, and written only over
        # what the session last left there (the preview session). The text
        # alone in memory was the only undo, and a closed tab lost it.
        $settingsSession = New-FilePreviewSession -Kind WindowsTerminal -Path $settingsPath -By picker
        $originalJson = $settingsSession.OriginalText
        $originalSettings = ConvertFrom-JsoncText $originalJson

        if (-not $Target) { $Target = Get-CurrentWTProfileName -Settings $originalSettings }

        # Validate whatever we have BEFORE the console guard below, so an
        # interactive typo gets the real error rather than a message about
        # terminals. The prompt for a MISSING target is a different matter and
        # lives below that guard -- see there.
        if ($Target -and -not (& $validateTarget $Target)) { return }
    }

    # A hashtable, not plain variables: the revert and the writes below run
    # inside scriptblocks, and a plain assignment there would land in the
    # scriptblock's own child scope and never be seen out here. The finally
    # block needs to know whether the revert already happened, and the revert
    # needs to know whether there is anything to revert.
    $pickerState = @{ Reverted = $false; VSCodeRestore = $null; VSCodeDone = $false; SettingsRestoreError = $null
                      SettingsRestore = $null; WezRestore = $null; SettingsCommit = $null }

    # Single choke point for every settings.json write in the picker. Off
    # Windows Terminal this is a no-op, so the loop below reads the same in
    # both worlds instead of repeating the guard at each call site. An empty or
    # $null $Json is a no-op too -- that is how Get-StylePreviewJson says "this
    # style has nothing for settings.json" without every caller re-testing it.
    $writeSettings = {
        param([string]$Json)
        if ($useSettingsFile -and $Json) {
            [void](Write-FilePreview -Session $settingsSession -Text $Json)
        }
    }

    # The other half of that choke point: put the user's own settings.json back.
    # $originalJson is the byte-exact source text, so this restores the // and
    # /* */ comments ConvertFrom-JsoncText dropped on the way into a preview.
    #
    # Guarded on having written, because a picker session can now legitimately
    # write NOTHING -- open it on a style with no theme.json and press Esc and
    # there is no preview on disk to undo. Restoring anyway would rewrite the
    # file with the same characters, which is not free: it bumps the mtime, and
    # Windows Terminal watches the file and reloads on the change. "Nothing was
    # written to settings.json" has to mean the file was not touched, or it is
    # the same claim this whole path was fixed for. (The bytes themselves do
    # survive a restore now -- Write-SettingsAtomic keeps the BOM the live file
    # had, which it used to drop on every write.)
    # WezTerm's live preview.
    #
    # WezTerm adds the files it `require`s to its config reload watch list, so
    # rewriting the generated module restyles a RUNNING window -- which makes it
    # the one terminal off Windows where arrowing through the picker can show the
    # whole style, not just the palette the OSC retint carries. Colours, font,
    # padding, cursor shape, opacity and the animated background all arrive.
    #
    # Two rules this path must not break, both paid for already:
    #
    #   * It runs on the picker's own input thread, so it must never resolve a
    #     background over the network -- four serial attempts at -TimeoutSec 10
    #     would freeze the menu mid-keystroke. -NoFetch is a switch rather than a
    #     Test-StyleResolved gate on purpose: a gate holds only while two
    #     predicates agree about an expired marker.
    #   * Esc must put back exactly what was there, INCLUDING the case where
    #     there was nothing -- a first-ever picker run on a machine with no
    #     module must not leave one behind. The session knows whether it
    #     existed, and Restore-FilePreview removes one it created.
    #
    # It is quiet by design: Publish-StyleWezTermConfig prints the not-wired
    # notice and resolves backgrounds, which is right once on confirm and wrong
    # sixty times a minute.
    #
    # All of the above is WezTerm on Windows now. Per tab ($wezPerTab), the
    # module already carries every style's look and rewriting it would restyle
    # every tab, so a preview is a tag on this pane and Esc this tab's own tag
    # back: no file is written mid-preview, so no session, no recovery and no
    # layout pin.
    $wezPerTab = ($termKind -eq 'WezTerm') -and (Test-WezTermPerTab -Kind $termKind)
    # Whether Esc hands the colours back to the terminal's own config, asked of
    # the one rule show and the tuner ask too (Test-RevertHandsBackToConfig).
    $revertToConfig = Test-RevertHandsBackToConfig -Kind $termKind
    $wezPreviewable = ($termKind -eq 'WezTerm') -and -not $wezPerTab -and (Test-WezTermStyleWired)
    $wezSession = $null
    $wezRecovered = $null
    if ($wezPreviewable) {
        $wezModulePath = Get-WezTermModulePath
        # A module a closed picker left goes back first; then the session reads
        # what is there now, including that it may not exist at all.
        $wezRecovered = Restore-AbandonedFilePreview -Kind WezTerm -Path $wezModulePath
        Show-FilePreviewResult -Result $wezRecovered
        try { $wezSession = New-FilePreviewSession -Kind WezTerm -Path $wezModulePath -By picker }
        catch { $wezPreviewable = $false }
    }

    # Layout is PINNED for the whole preview session, to whatever is applied now.
    #
    # Colours and the background swap in place, but font_size and window_padding
    # do not: WezTerm reflows the terminal for either, so previewing them makes
    # the text jump on every arrow key and the list unreadable while moving
    # through it. Only three of the bundled styles differ in weight or padding,
    # which is exactly enough to make the list feel like it is stuttering on
    # those rows and nowhere else.
    #
    # $null when nothing is applied -- a first run, or a style that has since
    # been deleted -- and $null means "write no layout at all", so the user's own
    # wezterm.lua settings hold. Either way the frame is still for the whole
    # session, and the chosen style's real font and padding arrive on confirm.
    $wezLayoutTheme = $null
    if ($wezPreviewable) {
        try {
            $activeName = Get-CurrentStyleName
            if ($activeName) {
                $activeDir = Get-StyleDir -StyleName $activeName
                if ($activeDir) {
                    $wezLayoutTheme = Read-StyleJson -StyleDir $activeDir -FileName 'theme.json'
                }
            }
        } catch { $wezLayoutTheme = $null }
    }

    $previewWezTerm = {
        param([int]$i)
        if ($wezPerTab) { Write-HostOscPacket -Packet (Get-WezTermPickerPreviewPacket -StyleName $styles[$i].Name) | Out-Null; return }
        if (-not $wezPreviewable) { return }
        try {
            $sd = $styles[$i].FullName
            $theme = $null
            try { $theme = Read-StyleJson -StyleDir $sd -FileName 'theme.json' } catch { $theme = $null }
            $bg = Get-StyleBundledBackground -StyleDir $sd -NoFetch
            # -LayoutTheme is bound explicitly, $null included: this is a
            # preview, and "no layout" is a real answer here rather than the
            # absence of one.
            [void](Write-WezTermStyleModule -StyleName $styles[$i].Name -Scheme $schemes[$i] `
                          -Theme $theme -BackgroundImage $bg -LayoutTheme $wezLayoutTheme -Session $wezSession)
        } catch {
            # A preview that cannot be written is not worth taking the picker
            # down for; the OSC retint has already carried the colours.
            $wezPreviewable = $false
        }
    }

    $restoreWezTerm = {
        if ($wezPerTab) { Write-HostOscPacket -Packet (Get-WezTermPickerRevertPacket) | Out-Null; return }
        if (-not $wezSession) { return }
        $wr = Restore-FilePreview -Session $wezSession -End
        if ($wr.Status -ne 'none') { $pickerState.WezRestore = $wr }
    }

    # VS Code: the same full preview, through the session vscodewriter.ps1
    # owns -- the picker body cannot be driven by a test, so the logic lives
    # where one can reach it. Opened below the console guard; $null until then,
    # and $null for good when the writer is off, which both blocks no-op on.
    $vscodeSession = $null
    $previewVSCode = {
        param([int]$i)
        if (-not $vscodeSession) { return }
        try {
            [void](Invoke-VSCodePreview -Session $vscodeSession -StyleName $styles[$i].Name `
                                        -StyleDir $styles[$i].FullName)
        } catch {
            # Same bargain as the WezTerm preview above: a preview that cannot
            # be written is not worth taking the picker down for, and the OSC
            # retint has already carried the colours.
        }
    }
    $restoreVSCode = {
        if (-not $vscodeSession) { return }
        $vr = Restore-VSCodePreview -Session $vscodeSession
        if ($vr.Status -ne 'none') { $pickerState.VSCodeRestore = $vr }
    }

    # Ends the session unless -KeepSession: the mid-session call (a style with
    # nothing to preview) puts the file back and keeps previewing. Throws on a
    # put-back that failed, so that call still ends the picker rather than let
    # Enter confirm one style over another's preview; Esc catches it.
    $restoreOriginalSettings = {
        param([switch]$KeepSession)
        if (-not $settingsSession) { return }
        $sr = Restore-FilePreview -Session $settingsSession -End:(-not $KeepSession)
        if ($sr.Status -ne 'none') { $pickerState.SettingsRestore = $sr }
        if ($sr.Status -eq 'failed') { throw $sr.Reason }
    }
    # What the put-backs did, and the recoveries said as the picker opened,
    # below the screen clear that erased them.
    $showPreviewResults = {
        # A failed put-back is Show-SettingsRestoreFailure's, with its .bak
        # line -- except on the merge arm, where restoring the .bak would throw
        # the change away, so the session's own wording says it.
        $sr = $pickerState.SettingsRestore
        if ($sr -and ($sr.Status -ne 'failed' -or $sr.Arm -eq 'merge')) {
            Show-FilePreviewResult -Result $sr
        }
        Show-FilePreviewResult -Result $pickerState.WezRestore
        Show-FilePreviewResult -Result (Get-FilePreviewStandingRecovery -Earlier $pickerRecovered -Commit $pickerState.SettingsCommit)
        Show-FilePreviewResult -Result $wezRecovered
    }

    # What the picker header names as the thing being styled. On Windows
    # Terminal that is the profile the style gets written to. Elsewhere there is
    # no profile at all, and $Target is empty -- the header read "Choose a style
    # for ''", which looks like a bug. Name the terminal instead, since that is
    # what actually changes.
    # The picker is a keyboard-driven UI: it polls [Console]::KeyAvailable, which
    # throws outright when stdin is not a console -- piped input, a redirect, a
    # CI step, or a tool that runs commands with stdin detached. The raw failure
    # is ".NET: Cannot see if a key has been pressed ... Try Console.In.Peek",
    # thrown AFTER the menu has been drawn, which reads like the picker broke
    # rather than like it needs a terminal. Check up front and say so.
    #
    # Output counts too, and for a worse reason than input. With stdout
    # redirected -- `tstyles > log.txt`, `tstyles | tee`, any wrapper capturing
    # the command -- stdin is still a console, so the input check above does not
    # fire and the picker runs: Clear-Host, the menu, the swatches and every
    # per-keystroke OSC repaint go into the file while the terminal shows
    # nothing at all and the shell merely appears to hang. Measured on a pty:
    # 42 bytes to the terminal, 6291 bytes to the file, four full menu frames,
    # two ESC[3J scrollback wipes, and one "Style applied" -- keystrokes were
    # read and acted on the whole time, so arrow keys wrote settings.json and
    # Enter applied a style the user never saw highlighted. The tuner was given
    # this guard in 0.8.18 with a comment describing the same failure; the
    # picker, which is the other half of that pair, never got it.
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
        Write-Host ""
        Write-Host "  The style picker needs an interactive terminal." -ForegroundColor Yellow
        if ([Console]::IsInputRedirected) {
            Write-Host "  This session's input is redirected, so there are no keystrokes to read."
        } else {
            Write-Host "  This session's output is redirected, so the menu would go to the"
            Write-Host "  capture instead of the screen -- you would be picking blind."
        }
        Write-Host ""
        Write-Host "  Apply a style directly instead:" -ForegroundColor DarkGray
        Write-Host "    tstyles <name>     " -NoNewline -ForegroundColor DarkGray
        Write-Host "(tstyles list shows them all)" -ForegroundColor DarkGray
        Write-Host ""
        return
    }

    # Asking which profile to style is itself an interactive prompt, so it
    # belongs BELOW the guard, not above it. It used to sit 65 lines higher,
    # which meant the guard could not do its job on the very case that needs it
    # most: with stdout redirected and stdin a console, `tstyles > log.txt`
    # printed "Could not auto-detect the current Windows Terminal profile" and
    # "Target profile:" into the capture file and then blocked forever on an
    # invisible question -- the terminal received 7 bytes and the process had to
    # be killed. With stdin redirected too it was worse: Read-Host returns $null
    # at EOF, so .Trim() threw "You cannot call a method on a null-valued
    # expression" -- a raw .NET error from the very line the guard exists to
    # replace with an explanation.
    if ($useSettingsFile -and -not $Target) {
        Write-Host "Could not auto-detect the current Windows Terminal profile."
        # The same list the validator below will accept, from the same place.
        # Built here by hand, it offered 'defaults' for a settings.json that
        # cannot carry one -- a prompt naming the single answer guaranteed to be
        # refused.
        Write-Host "Available: $((Get-WTProfileShape -Settings $originalSettings).Available -join ', ')"
        $Target = (Read-Host "Target profile").Trim()
        if (-not $Target) { return }
        # The answer is a name the user typed, so it gets the same check.
        if (-not (& $validateTarget $Target)) { return }
    }

    $pickerTargetLabel = if ($useSettingsFile) { "'$Target'" }
                         else { Get-TerminalDisplayName -Kind $termKind }

    # What this terminal cannot show. Decided here, PAINTED INSIDE THE FRAME
    # below -- it used to be two Write-Hosts right at this line, and the
    # picker's own Clear-Host (pwsh emits ESC[3J ESC[H ESC[2J, and ESC[3J erases
    # the scrollback) took both of them a few hundred bytes later. Constant for
    # the life of the picker, like $unreadableNote, so the in-place redraw
    # keeps a fixed height.
    $capabilityNote = Get-PickerCapabilityNote -Kind $termKind -UseSettingsFile $useSettingsFile

    # The update check, taken HERE rather than at the top of the command.
    #
    # It stamps .last-update-check on every attempt, and that stamp is the
    # 24-hour throttle list / current / random / apply all share -- so taken
    # above the redirected-console guard and above the early returns, a
    # `tstyles` with stdin redirected (a pipe, a CI step, an agent shell) paid
    # the HTTP attempt, burned the day's check and then printed the
    # interactive-terminal guard, having shown nobody anything. Measured:
    # httpAttempts=1, stampAfter=True, and the very next `tstyles list` in the
    # same day printed no notice at all. The tuner defers its check past both
    # console guards for exactly this reason.
    #
    # Held rather than printed because the picker Clear-Host's before drawing
    # its menu; $showPendingUpdate below is what prints it, on BOTH exits. It
    # also replays what the staged-copies refresh said at the top of this
    # function, which that Clear-Host erased along with the scrollback.
    $pendingUpdate = Test-UpdateAvailable
    $showPendingUpdate = {
        Write-HostRecord -Record $refreshRecord
        if ($pendingUpdate) {
            Write-Host ("  Update available ({0} -> {1}). Run: tstyles update" -f
                        $pendingUpdate.Installed, $pendingUpdate.Remote) -ForegroundColor Yellow
            Write-Host ""
        }
    }

    # Start on the currently active style if we can detect one -- opening
    # the picker should land where the user already is, not at the first
    # alphabetical entry. Falls back to 0 for custom/unrecognized profiles.
    #
    # $currentIdx, not [bool]$currentName, is what "the user arrived in a style"
    # means below: Get-CurrentStyleName can name a style the menu does not carry
    # -- one whose scheme.json just failed the parse above, or one recorded and
    # since deleted -- and index 0 is then some OTHER style. Esc would have
    # re-emitted that one's palette while saying it was putting back what the
    # user had.
    $idx = 0
    $currentIdx  = -1
    $currentName = Get-CurrentStyleName
    if ($currentName) {
        for ($i = 0; $i -lt $styles.Count; $i++) {
            if ($styles[$i].Name -eq $currentName) { $currentIdx = $i; break }
        }
    }
    if ($currentIdx -ge 0) { $idx = $currentIdx }
    $confirmed = $false

    # What "revert" has to put back. On Windows Terminal it is the byte-exact
    # settings.json, which WT repaints from on its own. Off Windows Terminal the
    # applied style exists ONLY as escape sequences in this tab, so there is
    # nothing to repaint from -- reverting has to re-emit the style the user
    # arrived with, and only when there was one. $startIdx is captured here
    # because $idx is the live cursor and has moved by the time Esc arrives.
    $startIdx        = $idx
    $hadCurrentStyle = ($currentIdx -ge 0)

    # Each style's color swatch AND its parsed scheme object, both from the
    # single guarded read above -- keyed by index into the filtered $styles, so
    # every key here has a style and every style here has a scheme. Schemes are
    # reused per-arrow to emit OSC color escapes (see the render loop below) so
    # the terminal repaints colors in <5ms, well before the eventual
    # settings.json write triggers Windows Terminal's full reload cycle.
    $swatches = $styleSet.Swatches
    $schemes  = $styleSet.Schemes

    # What the frame says about the styles that are on disk but not in it. One
    # line, constant for the life of the picker, so the in-place redraw keeps a
    # fixed height; it names the folder when there is one to name, which is more
    # than `tstyles list` does for the same file.
    $unreadableNote = Get-PickerUnreadableNote -Unreadable $unreadable -UnreadableFile $styleSet.UnreadableFile

    # Pre-load each style's tabTitle (from theme.json). settings.json's
    # tabTitle isn't honored by Windows Terminal for a tab whose shell has
    # already set $Host.UI.RawUI.WindowTitle (every theme's profile.ps1
    # does), so we have to set WindowTitle explicitly on each arrow change
    # to make the title preview live. Themes without a tabTitle simply
    # leave the current title untouched while highlighted.
    # Through Get-StyleTitlePreview, which shows a control character instead of
    # handing it to the title setter (audit #89).
    $titles = @{}
    for ($i = 0; $i -lt $styles.Count; $i++) {
        $title = Get-StyleTitlePreview -StyleDir $styles[$i].FullName
        if ($null -ne $title) { $titles[$i] = $title }
    }

    # Background prefetch: kick off ONE job that downloads any missing GIFs
    # from the gifs branch serially. The picker stays interactive while this
    # runs; by the time the user arrow-keys through a few styles, the rest
    # are usually already cached locally. Worst case: the user reaches a
    # style before its GIF arrives -- the synchronous fetch in
    # Get-StyleBundledBackground handles it (same code path as today).
    #
    # Skipped entirely when the terminal cannot show a background image. On
    # Terminal.app the picker was downloading a GIF per style from the gifs
    # branch -- megabytes over the network, and a "...fetching background" row
    # next to every entry -- for an image that can never be drawn.
    $wantsBackgrounds = (Get-TerminalCapability -Kind $termKind).BackgroundImage

    $missingPaths = @()
    if ($wantsBackgrounds) {
        foreach ($s in $styles) {
            if (-not (Test-StyleResolved -StyleDir $s.FullName)) {
                # A tuned style's image is its base's (Get-StyleBundledBackground),
                # and the job fetches by folder name: fetching under the tuned
                # name would fill a cache the resolver does not read for it.
                $fetchDir = Get-TunedBaseDir -StyleDir $s.FullName
                if (-not $fetchDir) { $fetchDir = $s.FullName }
                if ($missingPaths -notcontains $fetchDir) { $missingPaths += $fetchDir }
            }
        }
    }
    $prefetchJob = $null
    $restoreTls = $null
    if ($missingPaths.Count -gt 0) {
        # Prefer Start-ThreadJob if available -- it's ~10x faster to start
        # than Start-Job (pwsh 7 ships it; WinPS 5.1 has it only if the
        # user installed the ThreadJob module). Falls back to Start-Job.
        $jobStarter = if (Get-Command Start-ThreadJob -ErrorAction SilentlyContinue) {
            'Start-ThreadJob'
        } else {
            'Start-Job'
        }
        # TLS 1.2 on for as long as the job lives. A thread job shares this
        # process's setting, so a download that put it back would cut the job
        # off; and while it is on, the downloads' own calls change nothing.
        $restoreTls = Enable-Tls12
        $prefetchJob = & $jobStarter -ScriptBlock {
            param($Paths, $DataRoot, $EnableTls12)
            $ProgressPreference = 'SilentlyContinue'
            # Start-Job is another process with its own setting and none of the
            # module's functions, so Enable-Tls12 arrives as text. The result
            # is discarded: the picker puts the setting back, not the job.
            try { $null = & ([scriptblock]::Create($EnableTls12)) } catch { }
            foreach ($styleDir in $Paths) {
                $styleName = Split-Path -Leaf $styleDir
                # Write into the per-user CACHE dir -- the same location
                # Get-StyleBundledBackground/Test-StyleResolved read from. The job
                # runs in a separate runspace without $script: scope, so the cache
                # path is re-derived from the $DataRoot passed via -ArgumentList
                # (kept in sync with Get-StyleCacheDir). Writing into $styleDir
                # instead would be a no-op on read-only PSGallery installs and would
                # strand the .no-background marker where no reader looks.
                $cacheDir = Join-Path (Join-Path $DataRoot 'cache') $styleName
                if (-not (Test-Path -LiteralPath $cacheDir)) {
                    try { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null } catch { continue }
                }
                $remoteBase = "https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/$styleName"
                $success = $false
                # Did anything fail for a reason other than "the server answered
                # and the file is not there"? That distinction decides the
                # marker's TTL below, and getting it wrong costs a month.
                $sawUnreachable = $false
                # Spelled out: this runs in a job, which has none of the
                # module's functions. Keep it Get-BackgroundImageExtensions.
                foreach ($ext in 'gif','png','jpg','jpeg') {
                    $local = Join-Path $cacheDir "background.$ext"
                    # Download to a sibling .part and rename into place only once
                    # the transfer finished. This job is killed with Stop-Job the
                    # moment the user picks, and writing -OutFile straight to the
                    # final name left a HALF-DOWNLOADED file sitting at the path
                    # every reader treats as a valid cache hit -- so a truncated
                    # GIF became that style's background permanently, since
                    # nothing revalidates a file that exists. A killed job now
                    # leaves only a .part, which no reader looks for.
                    # Distinct from the synchronous resolver's temp name: both
                    # derive from the same cache dir, and sharing one path made
                    # them race on a first picker run -- the loser reported "no
                    # background" for a style whose image had just finished
                    # downloading. See Get-StyleBundledBackground for the exact
                    # scope of the damage; it is one call in the common
                    # ordering, not a 30-day suppression.
                    $part = "$local.part-job"
                    try {
                        Invoke-WebRequest -Uri "$remoteBase.$ext" -OutFile $part `
                            -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
                        if ((Get-Item -LiteralPath $part -ErrorAction SilentlyContinue).Length -gt 0) {
                            Move-Item -LiteralPath $part -Destination $local -Force
                            $success = $true
                            break
                        } else {
                            # The server answered with nothing. Not a clean 404,
                            # so it does not earn the 30-day TTL.
                            $sawUnreachable = $true
                            Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
                        }
                    } catch {
                        # Test-HttpNotFound's test, inlined: this job runs in its
                        # own runspace with no access to the module's functions,
                        # which is exactly why the classification was skipped
                        # here in the first place. A 404 carries a .Response with
                        # a StatusCode; a transport failure -- offline, DNS, a
                        # dead proxy, a captive portal, a firewall, a 5xx -- has
                        # no .Response at all. Keep the two in sync with
                        # Test-HttpNotFound in the background library.
                        $notFound = $false
                        try {
                            $resp = $_.Exception.Response
                            if ($resp) { $notFound = ([int]$resp.StatusCode -eq 404) }
                        } catch { }
                        if (-not $notFound) { $sawUnreachable = $true }
                        if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
                    }
                }
                if (-not $success) {
                    # Dated marker, matching Get-StyleBundledBackground's format.
                    # An undated one reads as expired (0.8.6), so the prefetch's
                    # negative caching was silently doing nothing.
                    #
                    # And CLASSIFIED, which it was not. This hardcoded 'absent',
                    # which Test-BackgroundProbeSuppressed gives a 30-day TTL
                    # against one hour for 'unreachable' -- so opening the picker
                    # once on a network that could not be reached (offline, VPN
                    # down, captive portal, dead proxy, a firewall in front of
                    # raw.githubusercontent.com) marked every style as having no
                    # background, for a month, on every code path that reads
                    # them: the picker, `tstyles <name>`, `tstyles random`,
                    # apply.ps1 and Terminal.app's profile writer. Nothing
                    # re-probed when the network came back, and the only
                    # documented way to clear it was `tstyles uninstall
                    # -DeleteData`, which also destroys tuned styles and the
                    # active-style record.
                    #
                    # background.ps1's header states the rule -- "an absent asset
                    # is a stable fact worth remembering, an unreachable network
                    # is not" -- and the synchronous path has obeyed it since
                    # 0.8.6. The prefetch is the sibling that never did.
                    try {
                        $marker = [pscustomobject]@{
                            schemaVersion = 1
                            kind          = $(if ($sawUnreachable) { 'unreachable' } else { 'absent' })
                            at            = [datetime]::UtcNow.ToString('o')
                        }
                        [System.IO.File]::WriteAllText((Join-Path $cacheDir '.no-background'),
                            ($marker | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
                    } catch { }
                }
            }
        } -ArgumentList $missingPaths, $script:TStylesDataRoot, ${function:Enable-Tls12}.ToString()
    }

    # Memoization: cache the final JSON string per style index. Only cache
    # AFTER the style is resolved (so we don't pin a JSON that was computed
    # while the GIF was still pending). Arrow-keying back to a previously-
    # visited resolved style writes the cached string straight to disk --
    # skips ConvertFrom-Json + Merge + ConvertTo-Json (~100ms per cycle).
    $mergedCache = @{}

    # Nothing is backed up as the picker opens. The rolling .bak was, as crash
    # recovery, and that spent the undo of the user's last apply on browsing:
    # open the picker, press Esc, and the .bak held the file as it is now. The
    # first copy of settings.json (settings.json.bak-<stamp>) is not taken
    # here either: Esc changes nothing, so it would be a new file for nothing,
    # and the file could hold another tab's preview. Crash recovery is the
    # preview session's own record copy (Write-FilePreview); Enter rolls the
    # .bak, and takes the first copy if there is none, from that copy
    # ($backupFoundFile, below).
    $backupFoundFile = $null
    if ($useSettingsFile) {
        # The target was validated well above; $resolvedForBackup carries that
        # proof to Save-SettingsBackup, which will not roll the .bak without it.
        $resolvedForBackup = Resolve-WTProfileTarget -Settings $originalSettings -TargetName $Target
        # Enter's backups: the file as the picker found it, which
        # Complete-FilePreview -BeforeChange hands over -- the session's own
        # copy, byte for byte -- before the commit writes, and only when the
        # commit leaves the file different from that. -Quiet, because Enter
        # commits before the screen clear: the first copy's line goes on the
        # commit's result (-Report) and is said after it, with the .bak's
        # failure (Show-FilePreviewResult).
        $backupFoundFile = {
            param($From, $Report)
            Save-SettingsBackup -Path $settingsPath -ResolvedTarget $resolvedForBackup -Quiet -From $From -Report $Report
        }
    }

    # VS Code: ask (once per editor) before the menu takes the screen, and keep
    # the exact text every preview starts from. Below the console guard, so the
    # question is never put to a pipe.
    if ($termKind -eq 'VSCode') { $vscodeSession = New-VSCodePreviewSession }

    # Per-tab WezTerm: the module once, so a style made since the last apply
    # can be previewed too. It is deterministic, so an unchanged set of styles
    # writes nothing and WezTerm does not reload. Below the console guard, so
    # a redirected run writes nothing at all.
    if ($wezPerTab) { [void](Write-WezTermTabModule -DefaultStyle (Get-CurrentStyleRecord).name) }

    [Console]::CursorVisible = $false
    $originalTitle = $Host.UI.RawUI.WindowTitle
    # May the preview move the title at all? Asked ONCE, of the same snapshot
    # the restore in the finally is gated on, and through the same rule -- see
    # Test-ShouldPreviewWindowTitle. On Terminal.app and iTerm2 the getter
    # answers '' (the title belongs to the terminal, not the host), so the
    # picker was writing a title it had already decided it could never put back:
    # cancelling printed "Reverted." with the rejected style's tab title still
    # on the window, for the life of that tab. It bites hardest through the
    # zsh/bash shim, where no style profile has ever run in this process, so the
    # snapshot is empty every single time.
    $canPreviewTitle = Test-ShouldPreviewWindowTitle -SnapshotTitle $originalTitle
    try {
        # Apply first preview before showing the menu. The merge is skipped
        # entirely off Windows Terminal: there is no $originalJson to merge into,
        # and the OSC packet emitted by the render loop is the whole preview.
        if ($useSettingsFile) {
            # Through Get-StylePreviewJson, which asks Get-StyleSettingsPayload
            # first and answers $null for a style that has nothing to write --
            # a $null the $writeSettings choke point above already no-ops on.
            # This is the site that cost the comments: it fires as the picker
            # opens, before a key is pressed, so bare `tstyles` on a style with
            # no theme.json rewrote settings.json from the parsed object (every
            # // and /* */ comment gone), wrote nothing of the style, and then
            # reported success.
            $settingsSession.TargetName = $Target
            $initialJson = Get-StylePreviewJson -OriginalJson $originalJson -StyleDir $styles[$idx].FullName `
                               -TargetName $Target -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided
            & $writeSettings $initialJson
            # Never cache a $null: $mergedCache is consulted with ContainsKey,
            # so an entry for a style with no payload would read as "already
            # built" and skip the restore below for the rest of the session.
            if ($initialJson -and (Test-StyleResolved -StyleDir $styles[$idx].FullName)) {
                $mergedCache[$idx] = $initialJson
            }
        } else {
            # Paint the starting style, which on Windows Terminal the
            # settings.json write above would have done. Built from $schemes
            # rather than the $oscPackets cache: that cache is populated further
            # down, for the per-keystroke path, and is still $null here --
            # indexing it threw "Cannot index into a null array" and took the
            # picker down before it drew a single row.
            #
            # | Out-Null for the same reason as its three siblings ($onRetint,
            # $restoreOriginalLook, and the tuner's $restoreBaseLook): this is a
            # bare pipeline statement inside Invoke-TerminalStyle, so the bool
            # Write-HostOscPacket returns is the exported command's own output.
            # Unassigned, `tstyles` printed "True" on the line between the OSC
            # palette and the picker's first Clear-Host; captured, `@(tstyles)`
            # came back holding a [bool] nobody asked for.
            Write-HostOscPacket -Packet (Get-SchemeOscPacket -Scheme $schemes[$idx]) | Out-Null
        }
        if ($canPreviewTitle -and $titles.ContainsKey($idx)) { $Host.UI.RawUI.WindowTitle = $titles[$idx] }

        # Truecolor mid-gray for the picker's secondary text. PowerShell's
        # "DarkGray" maps to each scheme's brightBlack slot, which on
        # low-contrast themes (rain, forest, golden-forest) sits too close
        # to the background to read. A fixed #a0a0a0 stays legible on every
        # background -- dark themes and the light gitbash alike.
        # The FALLBACK only. The live value is recomputed per redraw from the
        # highlighted style's own scheme -- see $hintFor in $drawMenu -- because
        # the picker previews by repainting the terminal, so a fixed grey is
        # sitting on a background it never saw. Measured across the bundled
        # styles, this one fails WCAG outright on gitbash (2.61 against the 4.5
        # body-text threshold; gitbash is the light theme) and is marginal on
        # six more.
        $script:PickerHintFallback = "$([char]27)[38;2;160;160;160m"
        $hintColor  = $script:PickerHintFallback
        $resetColor = "$([char]27)[0m"

        # Clear once, then capture the buffer Y of the picker's home row.
        # Subsequent iterations reposition the cursor here and overwrite in
        # place instead of Clear-Host-ing per arrow press -- the per-arrow
        # clear was the source of the visible flicker. The number of lines
        # is constant (header + hint + blank + N styles + blank), so the
        # overwrite covers the previous frame exactly with no leftover
        # characters. \e[K appended to each potentially shrinking line
        # would defend against future content-width changes; not needed
        # today since every row has stable width.
        Clear-Host
        $renderHomeY = [Console]::CursorTop

        # Non-blocking render loop with three responsibilities, in
        # strict priority order:
        #   1. Process pending keypresses -- update $idx, redraw the
        #      menu IMMEDIATELY so the cursor visually moves, but do
        #      NOT apply the theme yet. Set $pendingApply = $idx and
        #      loop back to drain any further keypresses.
        #   2. Apply the pending theme (settings.json write + tab
        #      title) once the keypress queue is empty. Mashed arrows
        #      collapse to a single apply at the final position --
        #      Windows Terminal does one reload instead of N.
        #   3. Prebuild the next uncached resolved theme's merged
        #      JSON during idle slices so future applies are pure
        #      WriteAllText (no parse / merge / serialize).
        #
        # Net effect:
        #   Single tap  -> cursor jumps in ~5ms, theme applies after
        #                  ~50-100ms once the gap is detected.
        #   Mash 5 keys -> cursor moves through all 5 visually, only
        #                  the final position is written to settings.json,
        #                  WT does one reload instead of five.
        # Build pre-serialized OSC color packets, one per theme. Each
        # packet is a single string of ANSI OSC sequences that, when
        # written to stdout, instantly retints the terminal's
        # foreground / background / cursor / selection / 16-color
        # palette to that theme -- no settings.json write, no Windows
        # Terminal reload. The eventual settings.json write (deferred
        # to when the keypress queue drains) still happens and brings
        # the background image, cursor shape, font, etc. into line a
        # few hundred ms later, but the colors have already shifted
        # so the perceived freeze drops to near-zero.
        $oscPackets = @{}
        for ($i = 0; $i -lt $styles.Count; $i++) {
            $oscPackets[$i] = Get-SchemeOscPacket -Scheme $schemes[$i]
        }

        # Counted once per opening, before the first draw. The tip is onboarding:
        # useful while the commands are new, a permanent tax on the viewport
        # after that -- one fewer style visible in every window, forever.
        $showPickerTip = Test-ShouldShowPickerTip -RunCount (Add-PickerRun)

        $drawMenu = {
            param($idx)
            # The whole row budget, from one pure function -- Get-PickerFramePlan
            # documents what the chrome is made of and why a row is held back.
            # It used to be computed inline here,
            # and was off by one: the frame painted exactly WindowHeight rows and
            # the newline ending the last one scrolled the buffer out from under
            # $renderHomeY.
            $notes = 0
            if ($unreadableNote) { $notes++ }
            if ($capabilityNote) { $notes++ }
            $wh = 0
            try { $wh = [Console]::WindowHeight } catch { $wh = 0 }
            # Secondary text, in the palette of the style currently painted.
            # Recomputed every redraw because the preview repaints the terminal
            # on every arrow key: a colour chosen once is readable against one
            # background and guessing against the other fourteen.
            #
            # $schemes[$idx] is $null for a style whose scheme.json would not
            # parse -- those still list, and the fixed grey above is what they
            # get, which is no worse than before.
            $hintColor = $script:PickerHintFallback
            if ($schemes[$idx]) {
                $hx = Get-SchemeHintColor -Scheme $schemes[$idx]
                if ($hx) {
                    $rgb = @(1, 3, 5) | ForEach-Object { [Convert]::ToInt32($hx.Substring($_, 2), 16) }
                    $hintColor = "$([char]27)[38;2;$($rgb[0]);$($rgb[1]);$($rgb[2])m"
                }
            }

            $plan = Get-PickerFramePlan -Total $styles.Count -Selected $idx `
                        -WindowHeight $wh -NoteCount $notes -TipRow $showPickerTip
            $vp = @{ First = $plan.First; Count = $plan.Count; More = $plan.More }
            # The origin is an ABSOLUTE row captured once, so anything that
            # scrolls the buffer invalidates it for every later redraw. The -1
            # below stops the frame causing that scroll itself, but a window too
            # short to hold even the chrome still can, and so does a resize. When
            # the frame cannot fit below the origin, reclaim the screen and start
            # again from the top: a redraw that flickers is recoverable, one that
            # paints at a stale origin smears until the picker exits.
            if ($pickerState.ContainsKey('HomeY')) { $renderHomeY = $pickerState.HomeY }
            if ($wh -gt 0 -and (-not $plan.Fits -or ($renderHomeY + $plan.FrameRows) -ge $wh)) {
                Clear-Host
                $renderHomeY = 0
                $pickerState.HomeY = 0
            }
            [Console]::SetCursorPosition(0, $renderHomeY)
            # Erase-to-end-of-line on every row the frame paints. The frame is
            # overwritten in place rather than cleared, so without this a row
            # that gets SHORTER leaves the previous frame's tail on screen --
            # which is what a window resize does to every row at once, and what
            # any drift in the origin does to all of them.
            $el = "$([char]27)[K"
            Write-Host $el
            Write-Host "$el  Choose a style for " -NoNewline
            Write-Host $pickerTargetLabel -ForegroundColor Cyan
            Write-Host "$el$hintColor  Up/Down to preview, Enter to keep, Esc to cancel$resetColor"
            # Retired after the first few openings, and the row given back to
            # the list. Decided ONCE, before the loop, so the frame is the same
            # height on every redraw -- the same rule the three notes below
            # follow, and the reason none of them is recomputed here.
            if ($showPickerTip) {
                Write-Host "$el$hintColor  Tip: run 'tstyles help' for all commands$resetColor"
            }
            # A style dropped by the parse above is reported HERE rather than
            # before the menu, because the picker Clear-Host's on the way in and
            # anything printed above the frame is wiped unread -- the same
            # reason the update notice is held until the picker gives the screen
            # back. Unlike the scroll indicators this row is not always emitted:
            # it is a permanent row off the viewport budget for a line that is
            # blank on every healthy install, and the frame only has to be the
            # same height on every REDRAW, which it is -- $unreadableNote cannot
            # change while the picker is up.
            if ($unreadableNote) { Write-Host "$el$hintColor$unreadableNote$resetColor" }
            # Second note, same reason, and the one that was outside the frame
            # for longest: what this terminal cannot render. Also decided once,
            # before the loop, so the frame's height is identical every redraw.
            if ($capabilityNote) { Write-Host "$el$hintColor$capabilityNote$resetColor" }
            Write-Host $el
            # Rows the frame spends on anything that is not a style: the leading
            # blank, the header line, the two hint lines, the two always-present
            # scroll indicators, the trailing blank, and one spare so the shell's
            # own prompt has somewhere to land -- plus the unreadable-styles
            # line and the capability line, when there are any. Every row the
            # frame paints has to be bought here, or the menu runs off the
            # bottom of the window.
            # Both indicator rows are ALWAYS emitted, blank when there is
            # nothing to report. The frame is overwritten in place rather than
            # cleared, so its height has to be identical every redraw -- a row
            # that comes and goes would leave the taller frame's last line
            # stranded on screen.
            if ($vp.More -and $vp.First -gt 0) {
                Write-Host "$el$hintColor     ... $($vp.First) more above$resetColor"
            } else {
                Write-Host $el
            }
            for ($i = $vp.First; $i -lt ($vp.First + $vp.Count); $i++) {
                $name = $styles[$i].Name
                # "Resolved" means the style's background image is on disk. That
                # only gates the swatch when a background can actually be shown;
                # where it cannot, every style is ready the moment it is listed,
                # and reporting "...fetching background" would be describing work
                # that is deliberately never done.
                $resolved = (-not $wantsBackgrounds) -or (Test-StyleResolved -StyleDir $styles[$i].FullName)
                $color = if ($i -eq $idx) { 'Yellow' } else { 'Gray' }
                # Two different facts, two different marks. '>' is where the
                # cursor is; '*' is the style that is actually applied, the same
                # mark `tstyles list` uses. They start on the same row and part
                # company the moment you press Down -- at which point the picker
                # used to stop telling you what Esc would return you to.
                $prefix = if ($i -eq $idx) { '   > ' } else { '     ' }
                $active = if ($i -eq $currentIdx) { '*' } else { ' ' }
                Write-Host ($el + $prefix + ('{0,-16} {1} ' -f $name, $active)) -ForegroundColor $color -NoNewline
                if ($resolved) {
                    Write-Host $swatches[$i]
                } else {
                    Write-Host "$hintColor...fetching background$resetColor"
                }
            }
            $below = $styles.Count - ($vp.First + $vp.Count)
            if ($vp.More -and $below -gt 0) {
                Write-Host "$el$hintColor     ... $below more below$resetColor"
            } else {
                Write-Host $el
            }
            # What the highlighted style actually IS. Both rows are painted on
            # every redraw, blank when there is nothing to say, because the frame
            # is overwritten in place and its height has to be identical every
            # time -- see the chrome budget in Get-PickerFramePlan.
            #
            # TRUNCATED, never wrapped, for the same reason: a description that
            # wrapped to two lines on a narrow window would make the frame taller
            # for some styles than others.
            $meta = Get-StyleMeta -StyleDir $styles[$idx].FullName
            $room = 76
            # -4: two columns of indent and two spare. Text that reaches the
            # final column can wrap, which would add a row and change the frame
            # height -- the thing the truncation exists to prevent.
            try { $w = [Console]::WindowWidth; if ($w -gt 20) { $room = $w - 4 } } catch { }
            $fit = {
                param([string]$t)
                if (-not $t) { return '' }
                if ($t.Length -le $room) { return $t }
                if ($room -le 1) { return '' }
                $t.Substring(0, $room - 1) + [char]0x2026
            }
            Write-Host ("$el$hintColor  " + (& $fit $meta.Description) + $resetColor)
            $q = if ($meta.Quote) { '"' + (& $fit $meta.Quote) + '"' } else { '' }
            Write-Host ("$el$hintColor  " + $q + $resetColor)
        }

        $applyTheme = {
            param([int]$i)
            # Off Windows Terminal the OSC retint in $onRetint already did the
            # whole preview -- there is no deferred settings.json write to make.
            if (-not $useSettingsFile) {
                # The OSC retint carried the palette; on WezTerm everything else
                # the style has -- background, font, padding, cursor, opacity --
                # lives in the generated module, so previewing means rewriting it
                # -- or, per tab, tagging this pane with a look it already holds.
                & $previewWezTerm $i
                & $previewVSCode $i
                if ($canPreviewTitle -and $titles.ContainsKey($i)) { $Host.UI.RawUI.WindowTitle = $titles[$i] }
                return
            }
            $resolved = Test-StyleResolved -StyleDir $styles[$i].FullName
            if ($resolved -and $mergedCache.ContainsKey($i)) {
                & $writeSettings $mergedCache[$i]
            } else {
                $json = Get-StylePreviewJson -OriginalJson $originalJson -StyleDir $styles[$i].FullName `
                            -TargetName $Target -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided
                if ($json) {
                    & $writeSettings $json
                    if ($resolved) { $mergedCache[$i] = $json }
                } else {
                    # Nothing to preview -- but an EARLIER style's preview may
                    # still be on disk, and leaving it there would show, and
                    # then on Enter confirm, another style's colours under this
                    # one's name. The style's contribution to settings.json is
                    # the user's own file, so put that back. (A no-op when the
                    # picker has not written; see $restoreOriginalSettings.)
                    & $restoreOriginalSettings -KeepSession
                }
            }
            if ($canPreviewTitle -and $titles.ContainsKey($i)) { $Host.UI.RawUI.WindowTitle = $titles[$i] }
        }

        # Per-keystroke instant retint (OSC color packet). The deferred
        # settings.json write is $applyTheme, passed as -OnPreview.
        # Through Write-HostOscPacket, not a raw [Console]::Out.Write: that is the
        # one function that refuses to put escape bytes into a redirected stream,
        # and a picker frame is no more welcome in a captured stdout than an
        # apply's packet is.
        $onRetint = { param($i) Write-HostOscPacket -Packet $oscPackets[$i] | Out-Null }

        # Esc: restore the byte-exact original settings.json and undo the live
        # OSC retint so the cancelled preview's colors don't linger.
        #
        # Which packet that is -- the starting style re-emitted, or the reset
        # that hands color control back to the terminal's own defaults -- is
        # Get-RevertOscPacket's question, asked the same way by the tuner's Esc.
        # It used to be an inline `if` here and a second one there, and both were
        # pinned by nothing but a source-text match: swapping the arms is exactly
        # the regression the rule exists to prevent, and it left the whole suite
        # green. Missing key, unreadable scheme and "nothing was applied" all come
        # back as the reset, so this side does not re-derive any of them.
        #
        # ONE emit path for both answers, and it is Write-HostOscPacket: the
        # else arm wrote straight to [Console]::Out, which skips the redirected-
        # stream guard that function exists to enforce.
        #
        # The settings.json put-back is caught HERE, not in
        # $restoreOriginalSettings: mid-session (a style with nothing to
        # preview) that one must still throw and end the picker, or Enter would
        # confirm one style over another's preview. On the way out, a put-back
        # that fails must not skip the WezTerm and VS Code restores or the
        # revert packet; the exit prints the reason in place of "Reverted.".
        $restoreOriginalLook = {
            try { & $restoreOriginalSettings } catch { $pickerState.SettingsRestoreError = "$_" }
            & $restoreWezTerm
            & $restoreVSCode
            Write-HostOscPacket -Packet (Get-RevertOscPacket -UseSettingsFile:$revertToConfig `
                -HadStartingStyle:$hadCurrentStyle -StartingScheme $schemes[$startIdx]) | Out-Null
            $pickerState.Reverted = $true
        }
        $onRevert = $restoreOriginalLook

        # Idle slice: prebuild the next uncached resolved theme's merged JSON,
        # else sleep briefly. (Verbatim from the old idle branch.)
        $onIdle = {
            # Nothing to prebuild when no settings.json is being written, so bail
            # BEFORE the scan rather than after it. The loop below calls
            # Test-StyleResolved -- a filesystem probe -- once per style, and the
            # idle slice runs roughly 20 times a second: measured at 8.8 ms per
            # full scan over 17 styles, that was ~176 ms of work per second spent
            # computing a value the very next line threw away, on every terminal
            # that is not Windows Terminal.
            if (-not $useSettingsFile) { Start-Sleep -Milliseconds 50; return }

            $nextPrebuild = -1
            for ($j = 0; $j -lt $styles.Count; $j++) {
                if ($mergedCache.ContainsKey($j)) { continue }
                # Skipped BEFORE the Test-StyleResolved probe, and on the same
                # question Get-StylePreviewJson answers below: a style with
                # nothing for settings.json has no JSON to prebuild, and the
                # scan restarts from 0 every tick -- so without this it would
                # be chosen as $nextPrebuild ~20 times a second for the life of
                # the picker and no style after it would ever be cached.
                if (-not (Get-StyleSettingsPayload -StyleDir $styles[$j].FullName).Ok) { continue }
                if (-not (Test-StyleResolved -StyleDir $styles[$j].FullName)) { continue }
                $nextPrebuild = $j
                break
            }
            if ($nextPrebuild -ge 0) {
                $ppJson = Get-StylePreviewJson -OriginalJson $originalJson -StyleDir $styles[$nextPrebuild].FullName `
                              -TargetName $Target -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided
                if ($ppJson) { $mergedCache[$nextPrebuild] = $ppJson }
            } else {
                Start-Sleep -Milliseconds 50
            }
        }

        # Real-console input adapter -- the one seam not under automated test.
        # Contract: the engine's switch dispatches on string key names
        # ('UpArrow'/'DownArrow'/'Enter'/'Escape'); [Console]::ReadKey($true).Key
        # is a [ConsoleKey] that PowerShell's switch matches by string. Preserve
        # that .Key shape if this adapter ever changes.
        $readKey = { if ([Console]::KeyAvailable) { [Console]::ReadKey($true) } else { $null } }

        $result = Invoke-PickerLoop -ItemCount $styles.Count -StartIndex $idx `
            -ReadKey $readKey -OnPreview $applyTheme -OnRevert $onRevert `
            -OnDraw $drawMenu -OnRetint $onRetint -OnIdle $onIdle

        if ($result.Outcome -eq 'cancelled') {
            Clear-Host
            if ($pickerState.SettingsRestoreError -and -not ($pickerState.SettingsRestore -and $pickerState.SettingsRestore.Arm -eq 'merge')) {
                Show-SettingsRestoreFailure -Reason $pickerState.SettingsRestoreError -SettingsPath $settingsPath `
                    -By picker -FoundCopy (Get-FilePreviewFoundCopy -Session $settingsSession)
            } elseif (-not $pickerState.SettingsRestoreError) {
                Write-Host "Reverted." -ForegroundColor Yellow
            }
            Show-VSCodeRestoreResult -Result $pickerState.VSCodeRestore
            & $showPreviewResults
            # On THIS exit too. The check above was paid and its 24-hour stamp
            # written whichever key ends the picker, so printing the notice only
            # on confirm meant an Esc silently spent the day's check -- and
            # every later list / current / random / apply that day found the
            # throttle already stamped and said nothing. The tuner prints on all
            # three of its exit paths for the same reason.
            Write-Host ""
            & $showPendingUpdate
            return
        }

        $idx       = $result.Index
        $confirmed = $true

        # Confirmed -- maybe install profile.ps1
        $selectedStyle = $styles[$idx]

        # "Is the target a PowerShell profile?" is a Windows Terminal question:
        # it decides whether writing a PowerShell prompt into that WT profile
        # makes sense. Off WT there are no profiles to disambiguate -- this shell
        # IS PowerShell, so the prompt always applies.
        $isPwshTarget = $true
        # 'ok' up front because only the non-settings-file branch stages the
        # shell side at all: left unset, the Windows Terminal path would compare
        # $null against 'ok' and warn about a staging step it never ran.
        $stagedShell = 'ok'
        # Empty up front for the same reason, and for one more: the notice is
        # PRINTED below the Clear-Host, several screens from where it is
        # computed. Printing it up here instead would have measured green in a
        # test and shown the user nothing -- Clear-Host wipes everything this
        # block writes.
        $unsupportedFields = @()
        # What Enter did to VS Code's settings.json. Computed with the other
        # publishers, shown below the Clear-Host for the reason above.
        $vscodeResult = $null
        # What Publish-StyleBackgroundProfile said, from the non-WT arm, for the
        # same reason.
        $backgroundNotes = @()
        # Per-tab WezTerm only: what the module publish came to and said.
        $wezCommit = $null
        # Windows Terminal only: the theme.json keys the commit did not write,
        # the line `tstyles <name>` prints, shown below the clear.
        $settingsPayload = $null
        if ($useSettingsFile) {
            # The commit, first: the preview on disk is the style when the file
            # still holds it; a file that changed while the picker was open has
            # the preview taken out and the chosen style merged in, as
            # `tstyles <name>` would, on the profile the preview was written
            # to, found again by its guid (Complete-PickerSettingsCommit). One
            # that cannot be written, or whose profile is gone, shares its guid
            # with another profile, or cannot be reached by its name, applies
            # nothing -- no record, no prompt, no "Style applied".
            $pickedDir = $selectedStyle.FullName
            $pickerState.SettingsCommit = Complete-PickerSettingsCommit -Session $settingsSession -BeforeChange $backupFoundFile `
                -StyleDir $pickedDir -TargetName $Target -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided
            $pickerState.SettingsCommit.Style = $selectedStyle.Name
            if ($pickerState.SettingsCommit.Status -eq 'failed') {
                # Nothing applied, so everything the preview put on goes back:
                # the file, the palette, the title.
                try { & $restoreOriginalLook } catch { }
                if (Test-ShouldRestoreWindowTitle -Title $originalTitle) { $Host.UI.RawUI.WindowTitle = $originalTitle }
                Clear-Host
                Write-Host ""
                Show-FilePreviewResult -Result $pickerState.SettingsCommit
                Show-FilePreviewResult -Result $pickerState.SettingsRestore
                Write-Host "  Nothing was applied." -ForegroundColor Yellow
                Write-Host ""
                & $showPendingUpdate
                return
            }
            # Asked after Enter, of the style the user confirmed rather than the
            # last one previewed: Write-PickerCommitSettingsNote says below what
            # of it did not reach settings.json, in the words `tstyles <name>`
            # uses, with the image the commit's merge reported it left out.
            $settingsPayload = Get-StyleSettingsPayload -StyleDir $pickedDir
            $isPwshTarget = $false
            if ($Target -eq 'defaults') {
                $isPwshTarget = $true
            } else {
                # Shared resolver, so the picker inspects the same profile it
                # styled -- see Resolve-WTProfileTarget on same-named profiles.
                $entry = (Resolve-WTProfileTarget -Settings $originalSettings -TargetName $Target).Entry
                $isPwshTarget = Test-WTProfileRunsPowerShell -Entry $entry
            }

            # Same reason as the non-WT arm below, and as Apply-StyleDirect's
            # Windows Terminal path: a style with no profile.ps1 leaves nothing
            # for Get-CurrentStyleName to byte-compare, so without a record
            # `tstyles current` reports no active style right after the picker
            # applied one.
            Set-CurrentStyleRecord -StyleName $styles[$idx].Name -Kind $termKind
        } else {
            # Record the confirmed style so a new tab comes up in it -- the OSC
            # preview alone would die with this tab.
            Set-CurrentStyleRecord -StyleName $styles[$idx].Name -Kind $termKind

            # ...and stage the zsh/bash side, exactly as Apply-StyleNonWT does.
            # Without this the picker retints the window live but leaves
            # current-style.osc and current-prompt.sh on the PREVIOUS style, so
            # every new zsh/bash tab comes up in the old palette and banner --
            # while `tstyles <name>` on the same terminal gets it right.
            # Captured, and reported below with the confirm block: the status
            # exists because that staging used to fail in silence, and a bare
            # statement here would also emit 'ok' into the picker's own output.
            $stagedShell = Set-ShellStyleState -StyleName $selectedStyle.Name `
                                -StyleDir $selectedStyle.FullName `
                                -Scheme $schemes[$idx] -KeepPrompt:$KeepPrompt

            # ...and the background image, which is the other half of what
            # Apply-StyleNonWT does. Without this, `tstyles` + Enter on
            # Terminal.app applied colors and prompt, said "Style applied: eva",
            # and stopped -- no profile written, no mention that the style ships
            # a background, no hint -- while `tstyles eva` on the same terminal
            # wrote the profile and told the user how to see it. -NewWindow was
            # declared on the param block and read by the two apply paths only,
            # so `tstyles -NewWindow` was accepted in silence and did nothing:
            # the same defect CHANGELOG records for `tstyles random`, in the last
            # place it survived.
            #
            # The fetch is free here: this terminal reports BackgroundImage, so
            # the prefetch above has already resolved every style's image.
            #
            # What it says is kept and printed below the Clear-Host, which also
            # clears scrollback: printed here, every -NewWindow note was erased
            # before it could be read.
            $backgroundNotes = @(Publish-StyleBackgroundProfile -StyleName $selectedStyle.Name `
                                           -StyleDir $selectedStyle.FullName `
                                           -Scheme $schemes[$idx] `
                                           -Kind $termKind -NewWindow:$NewWindow 6>&1 |
                                 Where-Object { $_ -is [System.Management.Automation.InformationRecord] })

            # ...and the WezTerm module, for the same reason and in the same
            # breath. Every publisher the direct path calls has to be called
            # here too; the comment above records what it cost the last time one
            # of them was not. tests/WezTerm-Writer.Tests.ps1 asserts both paths
            # reach both publishers, so this cannot quietly drift again.
            #
            # theme.json is read here rather than threaded down: the picker
            # holds schemes for every style but never parsed a theme, and the
            # WezTerm module carries font and padding as well as colours.
            $wtTheme = $null
            try { $wtTheme = Read-StyleJson -StyleDir $selectedStyle.FullName -FileName 'theme.json' } catch { $wtTheme = $null }
            # Per tab, what it says is kept for below the Clear-Host, and a
            # failed write puts this tab back to its own tag: it has not been
            # tagged, so it still wears the preview (Get-WezTermPickerCommit).
            if ($wezPerTab) {
                $wezCommit = Get-WezTermPickerCommit -Output @(Publish-StyleWezTermConfig -StyleName $selectedStyle.Name `
                                 -StyleDir $selectedStyle.FullName -Scheme $schemes[$idx] -Theme $wtTheme -Kind $termKind 6>&1)
                if ($wezCommit.Packet) { Write-HostOscPacket -Packet $wezCommit.Packet | Out-Null }
            } else {
                Publish-StyleWezTermConfig -StyleName $selectedStyle.Name `
                                           -StyleDir $selectedStyle.FullName `
                                           -Scheme $schemes[$idx] `
                                           -Theme $wtTheme -Kind $termKind | Out-Null
            }
            # The publish owns the module now; the preview session is over.
            # Per tab there was none.
            if ($wezSession) { [void](Complete-FilePreview -Session $wezSession) }

            # ...and VS Code's settings.json, the fourth writer. With the
            # session, so the commit undoes the PREVIEW on disk rather than the
            # style that was on when the picker opened.
            $vscodeResult = Publish-StyleVSCodeConfig -StyleName $selectedStyle.Name `
                                -StyleDir $selectedStyle.FullName -Kind $termKind `
                                -Session $vscodeSession
            if ($vscodeSession -and $vscodeResult -and $vscodeResult.Status -ne 'written') {
                # The commit did not land, but a preview may have. Put the file,
                # and the record with it, back as the picker found them, rather
                # than leave in it a style nobody committed -- and drop the
                # commit's word about its record once that record is right.
                $pickerState.VSCodeRestore = Undo-VSCodeFailedCommit -Session $vscodeSession -Result $vscodeResult
            }
            # Settled either way from here: the finally must not take back a
            # commit that landed.
            $pickerState.VSCodeDone = $true

            # ...and which fields this terminal cannot show, which is the third
            # thing `tstyles <name>` says on this door and the picker said
            # nowhere: `tstyles` + Enter on Terminal.app printed "Style applied"
            # and not one word about the font, cursor shape, padding or tab
            # color it had just dropped. Computed here, where the theme is
            # already parsed, and printed below the Clear-Host that would
            # otherwise erase it.
            #
            # The Windows Terminal branch has nothing to add: it honours the
            # whole theme.json field set, so the list is empty by construction
            # and the $useSettingsFile arm leaves it at @().
            $unsupportedFields = @(Get-UnsupportedStyleField -Theme $wtTheme `
                                       -StyleDir $selectedStyle.FullName -Kind $termKind)
        }

        # The prompt rule, and why -KeepPrompt must not guard this call:
        # Set-CurrentStylePrompt.
        $promptResult = $null
        if ($isPwshTarget) {
            $promptResult = Set-CurrentStylePrompt -StyleDir $selectedStyle.FullName -KeepPrompt:$KeepPrompt
        }

        Clear-Host
        Write-Host ""
        # Per tab, a failed module write is not "Style applied" (Get-WezTermPickerCommit).
        $appliedLabel = "  Style applied: "; $appliedColor = 'Green'
        if ($wezCommit) { $appliedLabel = $wezCommit.Label; $appliedColor = $wezCommit.NameColor }
        Write-Host $appliedLabel -NoNewline
        # With the scene, for a style that has scenes. The picker does not
        # choose one: this is the scene the style last wore, which is the one
        # whose colours were previewed and written.
        Write-Host (Get-StyleAppliedLabel -StyleName $selectedStyle.Name) -ForegroundColor $appliedColor
        if ($promptResult) {
            $promptNote = Get-CurrentStylePromptFailureNote -Result $promptResult
            if ($promptNote) { Write-Host $promptNote -ForegroundColor Yellow }
        }
        # ...and what the WezTerm publish said, kept from before the clear.
        if ($wezCommit) { Write-HostRecord -Record $wezCommit.Notes }
        Write-Host ""
        Show-FilePreviewResult -Result $pickerState.SettingsCommit
        # The open-time put-back, unless the commit put that preview back
        # itself, or tried and says so (Get-FilePreviewStandingRecovery).
        Show-FilePreviewResult -Result (Get-FilePreviewStandingRecovery -Earlier $pickerRecovered -Commit $pickerState.SettingsCommit)
        Show-FilePreviewResult -Result $wezRecovered
        if ($settingsPayload) {
            Write-PickerCommitSettingsNote -StyleName $selectedStyle.Name -Payload $settingsPayload -Report $pickerState.SettingsCommit.Report
        }

        # The same notice `tstyles <name>` prints, from the same function, so the
        # two doors say the same thing about the same failure. This is the door
        # that forgot to stage those files at all for several releases.
        if ($stagedShell -ne 'ok') {
            Show-ShellStagingFailure -Status $stagedShell
            Write-Host ""
        }

        # And the same "can't show" line, from the same function, for the same
        # reason. Below the Clear-Host on purpose -- see where the list is built.
        # The only one: it serves both branches, since the list is empty on
        # Windows Terminal by construction. A second copy further down, added by
        # a separate fix, told every other terminal twice.
        if (@($unsupportedFields).Count -gt 0) {
            Show-UnsupportedStyleField -Field $unsupportedFields -Kind $termKind
            Write-Host ""
        }

        # What Publish-StyleBackgroundProfile said, kept from before the clear.
        if (@($backgroundNotes).Count -gt 0) {
            Write-HostRecord -Record $backgroundNotes
            Write-Host ""
        }

        # VS Code's settings.json: what Enter did to it, or why not -- and, if
        # the commit failed after a preview, what putting the file back did.
        if ($vscodeResult) {
            Show-VSCodeWriteResult -Result $vscodeResult
            Show-VSCodeRestoreResult -Result $pickerState.VSCodeRestore
            Write-Host ""
        }

        # The qualifier under "Style applied" -- what of the style settings.json
        # did not get -- comes from the Write-PickerCommitSettingsNote call
        # earlier in this block, through Write-StyleSettingsNote, the printer
        # `tstyles <name>` and apply.ps1 use. The Set-CurrentStyleRecord above
        # is still right: off settings.json the style really is applied,
        # as the prompt and the palette, and the record is what makes `tstyles
        # current` work at all.
        & $showPendingUpdate

        # Live-reload: dot-source the newly active profile so the title,
        # prompt, banner, and PSReadLine colors update in THIS session
        # without requiring the user to open a new tab. Each theme's
        # profile.ps1 uses `function global:prompt` so the binding escapes
        # this function's scope.
        # ...unless $global:TStylesNoAutoLoad says this is the one-shot pwsh the
        # zsh/bash shim runs, in which case dot-sourcing reloads nothing and
        # prints the style's banner into a process that is about to exit -- and
        # the wrapper then re-sources the staged prompt.sh and prints it again.
        # Apply-StyleNonWT has honoured that flag since 0.8.x; this door asked a
        # gate that could not see it, so the picker printed two banners where
        # `tstyles <name>` printed one. Same gate now, same answer.
        # Not after a failed replace, as in Apply-StyleNonWT.
        if (Test-ShouldLiveReloadPrompt -IsPwshTarget $isPwshTarget `
                -ProfilePresent ((Test-Path -LiteralPath $script:TStylesCurrent) -and
                                 -not ($promptResult -and $promptResult.Status -eq 'failed')) `
                -AutoLoadSuppressed ([bool]$global:TStylesNoAutoLoad)) {
            . $script:TStylesCurrent
        }
    } finally {
        [Console]::CursorVisible = $true
        # Restore the original window title on cancel / exception. The
        # confirm path already had the selected theme's profile.ps1
        # dot-sourced (which sets its own title), so we only restore when
        # the user didn't confirm -- and only when there was a title to put
        # back; see Test-ShouldRestoreWindowTitle for the hosts that report none.
        if (-not $confirmed) {
            if (Test-ShouldRestoreWindowTitle -Title $originalTitle) {
                $Host.UI.RawUI.WindowTitle = $originalTitle
            }

            # Ctrl+C, or anything that throws out of the loop, skips the Escape
            # branch entirely -- so the last previewed style stayed applied,
            # with settings.json still holding the preview on Windows Terminal
            # and the preview palette still painted everywhere else. Only the
            # cursor and the title were ever put back. Revert here too, unless
            # Escape already did it.
            if (-not $pickerState.Reverted -and $restoreOriginalLook) {
                try { & $restoreOriginalLook } catch { }
                if ($pickerState.SettingsRestoreError -and -not ($pickerState.SettingsRestore -and $pickerState.SettingsRestore.Arm -eq 'merge')) {
                    Show-SettingsRestoreFailure -Reason $pickerState.SettingsRestoreError -SettingsPath $settingsPath `
                        -By picker -FoundCopy (Get-FilePreviewFoundCopy -Session $settingsSession)
                }
                Show-VSCodeRestoreResult -Result $pickerState.VSCodeRestore
                $srf = $pickerState.SettingsRestore
                if ($srf -and ($srf.Status -ne 'failed' -or $srf.Arm -eq 'merge')) {
                    Show-FilePreviewResult -Result $srf
                }
                Show-FilePreviewResult -Result $pickerState.WezRestore
            }
        }
        # An error after Enter but before a commit settled: the preview on
        # disk was what was chosen, so its record goes rather than be taken
        # back out by the next command. Complete-FilePreview with no -Merge
        # does exactly that when the file still holds it -- and the .bak and
        # the first copy are taken from the file the picker found, as Enter's
        # commit would have. Said here: a preview another session left, put
        # back first, and what the backups came to. Not the commit itself:
        # Show-FilePreviewResult says a 'merged' commit merged the pick, and
        # this one has no pick to merge.
        if ($confirmed -and $settingsSession -and -not $pickerState.SettingsCommit) {
            $lateCommit = Complete-FilePreview -Session $settingsSession -BeforeChange $backupFoundFile
            Show-FilePreviewResult -Result $lateCommit.Recovered
            Show-FilePreviewBackupNote -Result $lateCommit
        }
        if ($confirmed -and $wezSession) { [void](Complete-FilePreview -Session $wezSession) }
        # Enter sets $confirmed before the VS Code commit runs, so an error in
        # between skips both the Esc revert and the block above, and would leave
        # the preview in settings.json, recorded but never committed. Restore
        # never throws, and VSCodeDone keeps it away from a commit that landed.
        if ($confirmed -and $vscodeSession -and -not $pickerState.VSCodeDone) {
            $pickerState.VSCodeRestore = Restore-VSCodePreview -Session $vscodeSession
            Show-VSCodeRestoreResult -Result $pickerState.VSCodeRestore
        }
        # Clean up the background prefetch job. If it's still mid-fetch (user
        # picked quickly) the transfer is cut off, and the next
        # Get-StyleBundledBackground call fetches synchronously instead -- which
        # is only true because the job downloads to a .part and renames on
        # completion. Writing to the final name directly would leave a truncated
        # file that every reader accepts as a cache hit.
        if ($prefetchJob) {
            Stop-Job -Job $prefetchJob -ErrorAction SilentlyContinue
            Remove-Job -Job $prefetchJob -Force -ErrorAction SilentlyContinue
        }
        # After the job has stopped, and also when it never started.
        Restore-SecurityProtocol -Previous $restoreTls
    }
}

Set-Alias -Name tstyles -Value Invoke-TerminalStyle -Force

# Tab completion: complete the positional Arg with subcommands + style names.
# Applies to both the function and the tstyles alias (PowerShell extends
# argument completers across aliases automatically).
# The second positional has never had completion: the only completer below is
# registered on -Arg. That is tolerable for `tune <name>`, where getting it
# wrong costs nothing, and not for `delete <name>`, where the argument is the
# whole point and a typo is the difference between a refusal and the wrong
# style. Offers only what delete will actually accept.
#
# `restore <name>` is the same argument with a different source: the names in
# the trash, which are the ONLY thing that command accepts and the one list a
# user cannot see without asking for it. Completing delete but not restore would
# leave the half you cannot guess uncompleted.
function Get-StyleNameCompletion {
    # The completion results for a list of style or subcommand names, shared by
    # both completers below. A style is any folder in the styles directory --
    # only one the tuner CREATES is held to `^[A-Za-z0-9._-]+$` -- so a name can
    # hold a space, a quote or a `$`. Inserted raw, `My Theme` became two
    # arguments and applied a style called `My`. Such a name goes in single
    # quotes, escaped; the menu text stays the plain name.
    #
    # A quote the user typed first arrives in $WordToComplete, and matched as
    # part of the name it completed nothing, so it is trimmed. -like is given
    # the typed text escaped, so a `[` in a name is a character, not a wildcard.
    param([string[]]$Names, [string]$WordToComplete)
    $word = "$WordToComplete" -replace '^[''"]', '' -replace '[''"]$', ''
    $pattern = [System.Management.Automation.WildcardPattern]::Escape($word) + '*'
    foreach ($name in @($Names | Where-Object { $_ -like $pattern })) {
        $text = if ($name -cmatch '^[A-Za-z0-9._][A-Za-z0-9._-]*$') { $name } else {
            "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($name) + "'"
        }
        [System.Management.Automation.CompletionResult]::new($text, $name, 'ParameterValue', $name)
    }
}

Register-ArgumentCompleter -CommandName Invoke-TerminalStyle -ParameterName SubArg -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    $sub = "$($fakeBoundParameters['Arg'])"
    if ($sub -eq 'share') {
        Get-StyleNameCompletion -Names @(Get-AvailableStyles | ForEach-Object Name) -WordToComplete $wordToComplete
        return
    }
    if ($sub -eq 'restore') {
        Get-StyleNameCompletion -Names @(Get-StyleTrashEntry | ForEach-Object StyleName | Sort-Object -Unique) `
            -WordToComplete $wordToComplete
        return
    }
    if ($sub -ne 'delete' -and $sub -ne 'submit') { return }
    $claim = Get-InstalledStyleClaim
    $one   = Test-StylesRootsAreOne
    $hash  = Get-InstalledStyleHash -DataDir $script:TStylesDataRoot
    # delete offers yours and shadows; submit only yours (a shadow carries a
    # bundled name, which Invoke-TerminalStyleSubmit refuses).
    $origins = if ($sub -eq 'submit') { @('yours') } else { @('yours', 'shadow') }
    $deletable = @(Get-AvailableStyles | Where-Object {
        (Get-StyleOrigin -Name $_.Name -StyleDir $_.FullName -Claim $claim -RootsAreOne $one -StyleHash $hash) -in $origins
    } | ForEach-Object Name | Sort-Object)
    Get-StyleNameCompletion -Names $deletable -WordToComplete $wordToComplete
}

Register-ArgumentCompleter -CommandName Invoke-TerminalStyle -ParameterName Arg -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    $subcommands = $script:TStylesSubcommands
    # Get-AvailableStyles already unions $DataRoot\styles\ + $ModuleRoot\styles\
    # with user-wins dedup -- single source of truth for what `tstyles <name>`
    # can target.
    $styleNames = @(Get-AvailableStyles | ForEach-Object Name)
    $all = @($subcommands + $styleNames | Sort-Object -Unique)
    Get-StyleNameCompletion -Names $all -WordToComplete $wordToComplete
}

# One-time data-layout migration for users upgrading from pre-0.2.0.
# Idempotent; gated by a marker file.
Invoke-TerminalStylesStateMigration

function Invoke-StartupPaletteReplay {
    <#
    .SYNOPSIS
    Re-emits the applied style's palette into this new shell's terminal.

    .DESCRIPTION
    Windows Terminal reads its colors from settings.json, which the apply
    already wrote, so the palette is live before this shell even starts.
    OSC-driven terminals have no such persistence: the escape sequences only
    ever touched the tab they were emitted into. Re-emit them here so a new
    tab/window/split comes up in the applied style instead of the terminal's
    own default.

    Skipped on WT to avoid fighting its own scheme, and skipped in a WezTerm
    pane once a per-tab module exists, where each tab wears its own style
    through the generated Lua module and the LAST applied style's palette would
    be painted over a tab that should wear another. That is the zsh/bash
    loader's question (Test-WezTermPerTabShell), so every shell in a tab gets
    the same answer, and it reads no wezterm.lua. Inside the try with the rest:
    failures are swallowed -- a missing color is never worth blocking a shell
    from starting.
    #>
    [CmdletBinding()]
    param()
    if ((Get-TerminalKind) -eq 'WindowsTerminal') { return }
    try {
        if (Test-WezTermPerTabShell) { return }
        $record = Get-CurrentStyleRecord
        if ($record -and $record.name) {
            $styleDir = Get-StyleDir -StyleName $record.name
            if ($styleDir) {
                $scheme = Read-StyleJson -StyleDir $styleDir -FileName 'scheme.json'
                if ($scheme) { [void](Invoke-TerminalStyleOscApply -Scheme $scheme) }
            }
        }
    } catch { }
}

# === Auto-load the currently selected style at shell startup ===
# Gated on Test-StyledHost rather than Test-InWindowsTerminal: hosts that cannot
# render a style (a plain pipe, a dumb console) would show a half-themed look --
# banner and prompt glyphs with none of the colors. Every terminal that CAN take
# an OSC palette or a written config qualifies. Module functions import
# regardless of the gate.
#
# $TStylesNoAutoLoad suppresses this block for callers that want the library
# without its shell-startup behaviour -- apply.ps1 dot-sources this file for its
# functions, and re-emitting the CURRENTLY applied style's palette on the way in
# would repaint the terminal with the old style moments before applying the new
# one. Same shape as $TStylesApplyNoRun / $TStylesInstallNoRun.
if (-not $TStylesNoAutoLoad -and (Test-StyledHost) -and (Test-HostOutputVisible)) {

    Invoke-StartupPaletteReplay

    # Guarded, because this runs on EVERY module import -- which means every new
    # shell tab, and (through the generated shim) every `tstyles` command run
    # from zsh or bash. current-style.ps1 is a file we wrote, but it can still be
    # broken: a style's profile.ps1 with a syntax error, a copy interrupted
    # mid-write, a disk that filled. Unguarded that became a parse error on every
    # new tab AND on every `tstyles` invocation -- including the ones that would
    # have fixed it, since `tstyles <name>` and `tstyles reset` both have to
    # import the module first. A style whose prompt will not load is worth one
    # warning, not a shell that cannot start.
    if (Test-Path -LiteralPath $script:TStylesCurrent) {
        try {
            . $script:TStylesCurrent
        } catch {
            Write-Warning ("TerminalStyles: could not load the active style's prompt. " +
                           "Run 'tstyles reset' to clear it, or 'tstyles <name>' to apply " +
                           "another. Details: $($_.Exception.Message)")
        }
    }
}
