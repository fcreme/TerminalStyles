# TerminalStyles one-liner installer.
#
# Intended to be run via:
#   iwr -useb https://raw.githubusercontent.com/fcreme/TerminalStyles/main/install.ps1 | iex
#
# What it does:
#   1. Downloads the latest TerminalStyles ZIP from GitHub
#   2. Extracts it to %LOCALAPPDATA%\TerminalStyles
#   3. Registers a loader block in your pwsh 7 $PROFILE (idempotent)
#   4. Detects if your existing $PROFILE matches a bundled style and migrates it
#
# After install, open a new pwsh tab and run:  tstyles

#Requires -Version 5.1

function Get-TStylesPlatform {
    # NOTE: duplicated from tstyles.ps1 -- keep in sync. (install.ps1 is the
    # bootstrap entry point, fetched and piped to iex before the module exists,
    # so it cannot dot-source the library.)
    if ($PSVersionTable.PSVersion.Major -lt 6) { return 'Windows' }
    if ($IsWindows) { return 'Windows' }
    if ($IsMacOS)   { return 'MacOS' }
    return 'Linux'
}

function Get-PowerShellEngineCandidate {
    # The PowerShell engines to look for when registering the $PROFILE loader.
    #
    # NOTE: mirrors the function of the same name in tstyles.ps1. This script is
    # the bootstrap -- it runs via `iwr | iex` BEFORE the module exists on disk,
    # so it cannot dot-source the library the way apply.ps1 now does. Keep the
    # two in step.
    #
    # Windows ships .exe names and two engines; everywhere else the binary is
    # `pwsh` with no extension and Windows PowerShell does not exist. Probing
    # only the .exe names meant this script downloaded, installed, and THEN
    # threw "Neither pwsh.exe nor powershell.exe was found on PATH" on macOS and
    # Linux -- leaving the files in place with no loader registered.
    param([string]$Platform = (Get-TStylesPlatform))

    if ($Platform -eq 'Windows') {
        return @(
            [pscustomobject]@{ Exe = 'pwsh.exe';       Label = 'PowerShell 7' },
            [pscustomobject]@{ Exe = 'powershell.exe'; Label = 'Windows PowerShell 5.1' }
        )
    }
    # pwsh-preview is what some macOS machines have INSTEAD of pwsh.
    return @(
        [pscustomobject]@{ Exe = 'pwsh';         Label = 'PowerShell 7' },
        [pscustomobject]@{ Exe = 'pwsh-preview'; Label = 'PowerShell 7 (preview)' }
    )
}

function Resolve-PowerShellEnginePath {
    # NOTE: duplicated from tstyles.ps1 -- keep in sync (this is the bootstrap).
    # The program's full path, or nothing. -CommandType Application, ExternalScript
    # because an alias or function named `pwsh` otherwise comes first and has
    # no path to launch; ExternalScript is for the tests' stand-ins.
    param([Parameter(Mandatory)][string]$Exe)
    $cmd = Get-Command -Name $Exe -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
}

function Invoke-FreshPowerShell {
    # NOTE: duplicated from tstyles.ps1 -- keep in sync (this is the bootstrap).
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


function Get-CurrentEngineLabel {
    <#
    .SYNOPSIS
    Which Get-PowerShellEngineCandidate label describes the shell running this
    script.

    .DESCRIPTION
    Off Windows every engine reports PSEdition 'Core', so an edition test cannot
    tell pwsh from pwsh-preview -- and INVERTING it, which is what this used to
    do, named a Windows-only engine on a Mac.

    The discriminator is the prerelease label, not the process name: on macOS
    `pwsh-preview` is a symlink to the 7-preview build's own `pwsh` binary, so
    Get-Process reports 'pwsh' for both.

    Edition is checked first so Windows PowerShell 5.1 never reaches the
    PreReleaseLabel lookup: its $PSVersionTable.PSVersion is a plain
    System.Version, which has no such property.

    The answer is constrained to the labels this PLATFORM actually registers.
    Windows probes for pwsh.exe and powershell.exe, so 'PowerShell 7 (preview)'
    is not one of its labels -- a Windows 7-preview build installs AS pwsh.exe
    and is registered under 'PowerShell 7'. Returning the preview label there
    made Write-InstallPanel's subtraction a no-op, so the panel told the user to
    open a new tab for the engine they were already sitting in. Which is the
    same defect, on the other platform, as the one this function was written to
    fix.
    #>
    param([string]$Platform = (Get-TStylesPlatform))

    # Every branch is filtered through the platform's own labels, so the answer
    # is ALWAYS one Write-InstallPanel can actually subtract from what it
    # registered. Otherwise the subtraction silently becomes a no-op and the
    # panel names the engine the user is already in.
    #
    # That includes the Desktop branch. Windows PowerShell only exists on
    # Windows, so -Platform MacOS on a 5.1 host is a contradiction -- but it is
    # a reachable one (the test suite runs on 5.1 and asks about all three), and
    # answering with a label that platform never registers would be the same
    # bug in the other direction.
    $labels = @((Get-PowerShellEngineCandidate -Platform $Platform).Label)
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and ($labels -contains 'Windows PowerShell 5.1')) {
        return 'Windows PowerShell 5.1'
    }
    $v = $PSVersionTable.PSVersion
    $pre = if ($v.PSObject.Properties.Match('PreReleaseLabel').Count -gt 0) { $v.PreReleaseLabel } else { $null }
    if ($pre -and ($labels -contains 'PowerShell 7 (preview)')) { return 'PowerShell 7 (preview)' }
    return 'PowerShell 7'
}

function Get-TStylesDataRoot {
    # NOTE: duplicated from tstyles.ps1 -- keep in sync.
    param(
        [string]$Platform = (Get-TStylesPlatform),
        [string]$HomeDir  = $HOME
    )
    switch ($Platform) {
        'Windows' {
            $base = $env:LOCALAPPDATA
            if (-not $base) { $base = Join-Path $HomeDir 'AppData\Local' }
            return Join-Path $base 'TerminalStyles'
        }
        'MacOS' {
            return Join-Path (Join-Path $HomeDir 'Library/Application Support') 'TerminalStyles'
        }
        default {
            $base = $env:XDG_DATA_HOME
            if (-not $base) { $base = Join-Path (Join-Path $HomeDir '.local') 'share' }
            return Join-Path $base 'TerminalStyles'
        }
    }
}

function Get-LoaderImportLine {
    # NOTE: duplicated in lib/update.ps1 -- keep in sync (a test compares them).
    # Single-quoted, so a $, backtick or double quote in the path is never read
    # as code each time $PROFILE loads. EscapeSingleQuotedStringContent also
    # doubles the curly quotes PowerShell treats as single quotes.
    param([Parameter(Mandatory)][string]$Path)
    $escaped = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Path)
    return "Import-Module '$escaped' -DisableNameChecking"
}

$repo       = 'fcreme/TerminalStyles'
$branch     = 'main'
$installDir = Get-TStylesDataRoot
$zipUrl     = "https://github.com/$repo/archive/refs/heads/$branch.zip"
# GUID-suffix both temp paths so back-to-back runs (or a crashed prior
# run leaving a locked file behind) never collide. AV scanners and
# OneDrive sync can hold transient locks on temp files; a fresh
# name per invocation sidesteps that entirely.
# GetTempPath(), not $env:TEMP: the var is Windows-only -- on macOS/Linux it is
# unset, and Join-Path would throw on a null path before the installer ran.
$runId      = [guid]::NewGuid().Guid.Substring(0,8)
$tempRoot   = [System.IO.Path]::GetTempPath()
$tempZip    = Join-Path $tempRoot "TerminalStyles-$branch-$runId.zip"
$tempDir    = Join-Path $tempRoot "TerminalStyles-extract-$runId"

$loaderBegin = '# ===== TerminalStyles BEGIN ====='
$loaderEnd   = '# ===== TerminalStyles END ====='
# Windows keeps the %LOCALAPPDATA%-relative form it has always written, so
# existing profiles see no diff on reinstall. Elsewhere there is no equivalent
# env var, so bake in the resolved absolute path.
$loaderImport = if ((Get-TStylesPlatform) -eq 'Windows') {
    'Import-Module "$env:LOCALAPPDATA\TerminalStyles\TerminalStyles.psd1" -DisableNameChecking'
} else {
    Get-LoaderImportLine -Path (Join-Path $installDir 'TerminalStyles.psd1')
}
$loaderBody  = @"
$loaderBegin
$loaderImport
$loaderEnd
"@

# --- Output helpers ---
# Branded banner + step list + bordered "Ready" panel. Pure 7-bit ASCII
# so rendering is identical in any codepage / shell / terminal -- no
# Unicode box-drawing or arrows that might become `?` substitutes on
# WinPS 5.1's CP437 default.

function Write-InstallBanner {
    # The wordmark, then the tagline.
    #
    # Not "Windows Terminal themes for pwsh". This installer runs on macOS and
    # Linux, where there is no Windows Terminal at all, and the module styles
    # Terminal.app, iTerm2, kitty, WezTerm, Ghostty, Alacritty and VS Code --
    # so the tagline named the one terminal the reader was certainly not using,
    # in the first three lines of their first run. The wording is the module's
    # own, which `tstyles help` has printed since 0.8.21; the two are pinned
    # together by a test because install.ps1 cannot dot-source lib/help.ps1 and
    # a second literal of one sentence is how these drift.
    #
    # Single-quoted on purpose: the art is full of backslashes and pipes, and in
    # a double-quoted PowerShell string a backtick would escape the next
    # character. There is no backtick or $ in it today, and single quotes mean
    # there never can be one by accident.
    #
    # 62 columns at its widest, which fits the 80-column floor this project
    # assumes everywhere else, with room for the two-space indent.
    $art = @(
        '   _       _         _'
        '  | |_ ___| |_ _   _| | ___  ___'
        '  | __/ __| __| | | | |/ _ \/ __|'
        '  | |_\__ \ |_| |_| | |  __/\__ \'
        '   \__|___/\__|\__, |_|\___||___/'
        '                |___/'
    )
    Write-Host ''
    foreach ($line in $art) { Write-Host $line -ForegroundColor Cyan }
    Write-Host '        themed styles for your terminal' -ForegroundColor DarkGray
    Write-Host ''
}

function Write-InstallStep {
    # Single-line step indicator. -Check appends a green [ok] tag to
    # signal completion of an action whose "in progress" version printed
    # on the previous line.
    param(
        [Parameter(Mandatory)][string]$Message,
        [switch]$Check
    )
    Write-Host '  > ' -ForegroundColor DarkGray -NoNewline
    Write-Host $Message -NoNewline
    if ($Check) {
        Write-Host ' [ok]' -ForegroundColor Green
    } else {
        Write-Host ''
    }
}

function Write-InstallPanel {
    # Bordered "Ready" panel listing the count, the one command to run,
    # and all theme names wrapped to fit. ASCII corners (+) + sides (|)
    # + dashes (-) for cross-codepage rendering.
    #
    # -RegisteredProfile is one entry per $PROFILE FILE that was written, each
    # carrying a .Labels list of every engine that loads out of it -- the shape
    # Get-EngineProfilePlan returns. It used to be a flat list of engine labels,
    # one per engine probed, which counted a shared $PROFILE twice.
    param(
        [Parameter(Mandatory)][string[]]$ThemeNames,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$RegisteredProfile
    )
    $width = 56   # interior width, between | chars (not counting them)

    # Borders -- both 58 visible chars (1 corner + 56 interior + 1 corner)
    $labelPart = '- Ready '                                  # 8 chars
    $top    = '+' + $labelPart + ('-' * ($width - $labelPart.Length)) + '+'
    $bottom = '+' + ('-' * $width) + '+'

    # Row writer: writes one panel row with the leading '  ' indent,
    # green borders, and middle content padded to exactly $width chars.
    # The middle content is rendered as up to three colored segments.
    function WriteRow {
        param(
            [Parameter(Mandatory)][int]$Width,
            [string[]]$Segments = @(),
            [string[]]$Colors
        )
        Write-Host '  |' -ForegroundColor Green -NoNewline
        $printed = 0
        for ($i = 0; $i -lt $Segments.Count; $i++) {
            $seg = $Segments[$i]
            $color = if ($Colors -and $i -lt $Colors.Count -and $Colors[$i]) { $Colors[$i] } else { $null }
            if ($color) {
                Write-Host $seg -ForegroundColor $color -NoNewline
            } else {
                Write-Host $seg -NoNewline
            }
            $printed += $seg.Length
        }
        if ($printed -lt $Width) {
            Write-Host (' ' * ($Width - $printed)) -NoNewline
        }
        Write-Host '|' -ForegroundColor Green
    }

    Write-Host ''
    Write-Host "  $top" -ForegroundColor Green

    # Row: "  N themes installed."
    WriteRow -Width $width -Segments @('  ', "$($ThemeNames.Count) themes installed.")

    # Spacer row
    WriteRow -Width $width -Segments @('')

    # Row: "      tstyles" with the command in cyan
    WriteRow -Width $width -Segments @('      ', 'tstyles') -Colors @($null, 'Cyan')

    # Spacer row
    WriteRow -Width $width -Segments @('')

    # Theme-name rows: wrap at $width chars. ' * ' separator (ASCII).
    $line = '  '
    foreach ($name in $ThemeNames) {
        $candidate = if ($line.Trim().Length -eq 0) { "$line$name" } else { "$line * $name" }
        if ($candidate.Length -gt $width) {
            WriteRow -Width $width -Segments @($line) -Colors @('DarkGray')
            $line = "  $name"
        } else {
            $line = $candidate
        }
    }
    if ($line.Trim().Length -gt 0) {
        WriteRow -Width $width -Segments @($line) -Colors @('DarkGray')
    }

    Write-Host "  $bottom" -ForegroundColor Green
    Write-Host ''

    # If more than one engine was registered, mention the ones the user isn't
    # currently in -- they need a new tab for those.
    #
    # Named from what was ACTUALLY registered, not inferred by inverting
    # $PSVersionTable.PSEdition. That inversion assumed the only two engines are
    # pwsh 7 and Windows PowerShell 5.1, which held while this script probed for
    # pwsh.exe / powershell.exe. It stopped holding when the probe became
    # platform-aware: on macOS the pair is pwsh and pwsh-preview, both Core, so
    # "more than one" became true off Windows and the message told Mac users the
    # install was "Also wired up for Windows PowerShell 5.1".
    #
    # The subtraction is MEMBERSHIP, not string equality. Once a row can name
    # more than one engine -- "PowerShell 7 / PowerShell 7 (preview)", the two
    # names for one $PROFILE on a Mac carrying the preview build -- `-ne (the
    # current label)` matches every row, and the panel goes back to telling the
    # user to open a new tab for the engine they are already sitting in. That is
    # the 0.8.21 defect arriving by a third route, so the test for it asks about
    # a merged row rather than about two separate ones.
    #
    # And the "more than one" guard is gone: a row that does not name the current
    # engine is worth mentioning even when it is the only one, and a row that
    # does is not, however many there are.
    $current = Get-CurrentEngineLabel
    $others = @($RegisteredProfile |
                Where-Object { @($_.Labels) -notcontains $current } |
                ForEach-Object { $_.Label })
    if ($others.Count -gt 0) {
        Write-Host "  Also wired up for $($others -join ', ') -- available in any new tab there." -ForegroundColor DarkGray
        Write-Host ''
    }
}

# --- The "no engine on PATH" advice ---
# A function so a test can read what it prints. The line below is the only thing
# a user in this state has: nothing registered a loader for them, so they paste
# it into their own $PROFILE by hand. It was a literal of the BY-NAME form while
# the installer had just written the full-path one three lines up -- and this
# branch only fires on a bootstrap install, which is exactly where the by-name
# form resolves to nothing. Print $loaderImport, the value this script already
# wrote into every profile it could find, so the advice cannot drift from it.
function Write-NoEngineNotice {
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$LoaderImport
    )
    Write-Host ""
    Write-Host ("No PowerShell engine found on PATH (looked for: {0})." -f
                ((Get-PowerShellEngineCandidate).Exe -join ', ')) -ForegroundColor Yellow
    Write-Host "TerminalStyles is installed at $InstallDir, but no `$PROFILE loader was registered." -ForegroundColor Yellow
    Write-Host "Add this line to your PowerShell profile to load it:" -ForegroundColor Yellow
    Write-Host "    $LoaderImport" -ForegroundColor Cyan
    Write-Host ""
}

# --- Helper: get a shell's $PROFILE + execution policy in ONE launch ---
# Each shell launch (pwsh.exe / powershell.exe) costs ~500ms on cold start.
# We previously launched each shell twice (once for $PROFILE, once for
# Get-ExecutionPolicy). Combining cuts ~1s off install on dual-shell systems.
function Get-ShellInfo {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Label)
    $enginePath = Resolve-PowerShellEnginePath -Exe $Exe
    if (-not $enginePath) {
        Write-Host "  $Label not detected on PATH, skipping." -ForegroundColor DarkGray
        return $null
    }
    # Marker-separated output keeps parsing simple across both engines.
    $out = Invoke-FreshPowerShell -Path $enginePath -Command "Write-Output ('PROFILE='+`$PROFILE); Write-Output ('POLICY='+(Get-ExecutionPolicy))" 2>$null
    $profilePath = $null
    $policy = $null
    foreach ($line in @($out)) {
        $s = "$line".Trim()
        if ($s.StartsWith('PROFILE=')) { $profilePath = $s.Substring(8) }
        elseif ($s.StartsWith('POLICY=')) { $policy = $s.Substring(7) }
    }
    if ([string]::IsNullOrWhiteSpace($profilePath)) {
        Write-Host "  Could not determine $Label profile path, skipping." -ForegroundColor Yellow
        return $null
    }
    return [pscustomobject]@{
        ProfilePath = $profilePath
        Policy      = $policy
    }
}

function Get-EngineProfilePlan {
    <#
    .SYNOPSIS
    One registration target per DISTINCT $PROFILE, naming every engine that
    reports it.

    .DESCRIPTION
    NOTE: mirrors Resolve-PowerShellProfileTarget in lib/update.ps1. This script
    is the bootstrap -- it runs via `iwr | iex` BEFORE the module exists on disk,
    so it cannot dot-source the library. Keep the two in step;
    tests/Get-PowerShellEngineCandidate.Tests.ps1 runs both over the same pair of
    stand-in engines and compares the answers, next to the parity test the other
    duplicated helper already has.

    Two engines can share one $PROFILE: off Windows the pair probed for is `pwsh`
    and `pwsh-preview`, and on a Mac carrying the 7-preview build both answer
    with ~/.config/powershell/Microsoft.PowerShell_profile.ps1. The loop here
    used to register per ENGINE, so that one file was rewritten twice, "Registered
    loader:" printed twice, and the Ready panel was handed two labels for one
    file -- which made its "more than one engine" branch true and told the user
    the install was "Also wired up for PowerShell 7" while they were sitting in
    the pwsh that reported that very path.

    Labels stays a list because the panel has to subtract ONE engine from it.
    Ordinal off Windows, OrdinalIgnoreCase on it: Windows' two engines keep
    separate profile directories, so nothing merges there.
    #>
    param([object[]]$Engine = (Get-PowerShellEngineCandidate))

    $cmp = if ((Get-TStylesPlatform) -eq 'Windows') { [System.StringComparison]::OrdinalIgnoreCase }
           else                                     { [System.StringComparison]::Ordinal }

    $plan = @()
    foreach ($e in $Engine) {
        # One launch per engine, for the $PROFILE path and the execution policy
        # together -- the policy is per ENGINE even where the profile is shared,
        # so it is carried per engine here and asked about per engine below.
        $info = Get-ShellInfo -Exe $e.Exe -Label $e.Label
        if (-not $info) { continue }

        $seen = $null
        foreach ($p in $plan) {
            if ([string]::Equals($p.ProfilePath, $info.ProfilePath, $cmp)) { $seen = $p; break }
        }
        $engineInfo = [pscustomobject]@{ Exe = $e.Exe; Label = $e.Label; Policy = $info.Policy }
        if ($seen) {
            $seen.Labels  = @($seen.Labels + $e.Label)
            $seen.Label   = ($seen.Labels -join ' / ')
            $seen.Engines = @($seen.Engines + $engineInfo)
            continue
        }
        $plan += [pscustomobject]@{
            ProfilePath = $info.ProfilePath
            Label       = $e.Label
            Labels      = @($e.Label)
            Engines     = @($engineInfo)
        }
    }
    return @($plan)
}

# --- The encoding a file the USER owns is read and written with ---
function Get-ProfileFileEncoding {
    # NOTE: a deliberate twin of terminals.ps1's Get-RcFileEncoding, for the
    # reason Get-TStylesPlatform and Get-PowerShellEngineCandidate are already
    # duplicated here: this file is fetched and piped to iex before the module
    # exists, so it cannot dot-source the library. Keep the two in step.
    #
    # ISO-8859-1 (28591) maps every byte 0-255 to exactly one character and
    # back. Register-LoaderInProfile reads the WHOLE $PROFILE and writes the
    # WHOLE file back, so under UTF-8 a byte that is not valid UTF-8 -- a
    # latin-1 comment, a stray byte from an old editor -- decoded to U+FFFD and
    # was written back as EF BF BD: the user's own content, destroyed by an
    # installer asked only to append three lines. lib/update.ps1 was fixed for
    # exactly this in 0.8.24; the installer was left as the last writer in the
    # repo that corrupts, and on a RE-register (every `iwr ... | iex` upgrade)
    # it does so with no .bak taken, because the first-touch backup is skipped
    # for a file that already carries a BEGIN marker.
    #
    # Decode through Read-ProfileFileText, never [System.IO.File]::ReadAllText(
    # path, enc): that overload honours a byte-order mark over the encoding it
    # is handed, so a $PROFILE saved as UTF-8 with a BOM or as UTF-16 came back
    # with every character above U+00FF as '?' or an ASCII look-alike, and no
    # BOM. It did not, as this note used to say, turn F3 into EF BF BD: it came
    # back 3F.
    return [System.Text.Encoding]::GetEncoding(28591)
}

function Read-ProfileFileText {
    # NOTE: a deliberate twin of terminals.ps1's Read-RcFileText, for the reason
    # Get-ProfileFileEncoding above is one: this file is fetched and piped to
    # iex before the module exists, so it cannot dot-source the library.
    # tests/Bootstrap-ModuleSync.Tests.ps1 compares the two token for token,
    # reading this one's call to Get-ProfileFileEncoding as Get-RcFileEncoding.
    #
    # A $PROFILE as text, and the encoding that writes that text back to the
    # same bytes. From the raw bytes: with no byte-order mark, or a UTF-8 one,
    # every byte is decoded through ISO-8859-1, the BOM included, and comes
    # back as it was read. A UTF-16 or UTF-32 BOM decodes in that encoding,
    # with the BOM left out of Text and written back first by the Encoding
    # returned. UTF-32LE is checked before UTF-16LE, since both start FF FE. A
    # code unit not valid in that encoding comes back as U+FFFD, which is what
    # PowerShell reads there.
    #
    # A file that cannot be read THROWS an error of our own that names it: in
    # an advanced function a bare rethrow, or a local Stop, ends only the
    # caller's statement, and a writer that goes on builds the whole file from
    # nothing. Register-LoaderInProfile's caller catches it per profile.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
    } catch {
        throw ("Could not read {0}: {1}" -f $Path, $_.Exception.GetBaseException().Message)
    }
    $n   = $bytes.Length
    $enc = Get-ProfileFileEncoding
    if ($n -ge 4 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and $bytes[2] -eq 0 -and $bytes[3] -eq 0) {
        $enc = [System.Text.UTF32Encoding]::new($false, $true)
    } elseif ($n -ge 4 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF) {
        $enc = [System.Text.UTF32Encoding]::new($true, $true)
    } elseif ($n -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $enc = [System.Text.UnicodeEncoding]::new($false, $true)
    } elseif ($n -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $enc = [System.Text.UnicodeEncoding]::new($true, $true)
    }
    $skip = $enc.GetPreamble().Length
    [pscustomobject]@{ Text = $enc.GetString($bytes, $skip, $n - $skip); Encoding = $enc }
}

function ConvertTo-ProfileFileText {
    # NOTE: a deliberate twin of terminals.ps1's ConvertTo-RcFileText, for the
    # reason Read-ProfileFileText is one. Text added to a file read one byte per
    # character goes out as its UTF-8 bytes, so a non-ASCII install path in the
    # loader line is not written as Latin-1.
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][System.Text.Encoding]$Encoding
    )
    if ($Encoding.CodePage -ne (Get-ProfileFileEncoding).CodePage) { return $Text }
    return $Encoding.GetString([System.Text.UTF8Encoding]::new($false).GetBytes($Text))
}

function Get-StyleContentHash {
    # NOTE: duplicated from tstyles.ps1 -- keep in sync. The bootstrap cannot
    # dot-source the library, and this is half of the evidence that decides
    # whether the styles merge below is about to overwrite the user's own work.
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
    # NOTE: duplicated from tstyles.ps1 -- keep in sync. Reads the record the
    # PREVIOUS install left; $null means "no record", which is not "unchanged".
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
    # NOTE: duplicated from tstyles.ps1 -- keep in sync. The one rule three
    # commands used to answer separately: `tstyles update` (here), `tstyles
    # uninstall` (Get-UninstallPlan) and `tstyles list` / `delete`
    # (Get-StyleOrigin). All three asked only about tune.json, which the
    # documented hand-dropped override does not have.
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

function Test-PathIsSymlink {
    # NOTE: duplicated from terminals.ps1 -- keep in sync.
    #
    # A $PROFILE is very often a symlink into a dotfiles repo (stow, chezmoi,
    # nix home-manager). [System.IO.File]::Replace operates on the LINK, so the
    # atomic swap below replaced it with a regular file and orphaned the repo
    # copy. -Force on Get-Item is load-bearing: without it a dotfile on Unix
    # comes back as nothing and every path this is asked about reads as "not a
    # link". SymbolicLink only -- PowerShell reports LinkType 'HardLink' for an
    # ordinary file with a second name, and that is the file, not a pointer to
    # it. Anything unreadable answers $false -- no worse than before.
    param([Parameter(Mandatory)][string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.PSObject.Properties.Match('LinkType').Count -gt 0 -and
            $item.LinkType -eq 'SymbolicLink') { return $true }
        return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq
                [System.IO.FileAttributes]::ReparsePoint)
    } catch { return $false }
}

function Initialize-ReplaceTemp {
    # NOTE: duplicated from terminals.ps1 -- keep in sync (the module copy's
    # help says why in full).
    #
    # On macOS and Linux [System.IO.File]::Replace is a bare rename(2): the file
    # it leaves is the temp, at 0666 less the umask, and it asks only the
    # directory. So off Windows this refuses a file that cannot be opened for
    # writing, then starts the temp as a copy of it, so the swap keeps its mode.
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$TempPath
    )
    if ((Get-TStylesPlatform) -eq 'Windows') { return }
    if (-not [System.IO.File]::Exists($Path)) { return }
    try {
        [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write,
                               [System.IO.FileShare]::ReadWrite).Dispose()
        [System.IO.File]::Copy($Path, $TempPath, $true)
    } catch {
        $reason = $_.Exception.GetBaseException()
        if ([System.IO.File]::Exists($TempPath)) {
            Remove-Item -LiteralPath $TempPath -Force -ErrorAction SilentlyContinue
        }
        throw [System.IO.IOException]::new(("Could not write {0}: {1}" -f $Path, $reason.Message), $reason)
    }
}

# --- Atomic text write: temp sibling + replace ---
function Write-TextFileAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content,
        # Defaulted, not hardcoded: Register-LoaderInProfile, its one caller,
        # passes the Encoding Read-ProfileFileText chose for the same file
        # (Get-ProfileFileEncoding for a $PROFILE that did not exist), and
        # writing it back through a different one is the round trip that loses
        # bytes. The default is for a caller that passes none.
        [System.Text.Encoding]$Encoding = (Get-ProfileFileEncoding)
    )
    $enc = $Encoding

    # A symlinked destination is written THROUGH, never replaced. Replace()
    # swaps the link itself for a regular file: the user's bytes survive, but
    # the dotfiles repo stops governing the file, and the next `chezmoi apply` /
    # `home-manager switch` / `stow -R` either conflicts on an unexpected
    # regular file or overwrites it, taking our loader with it. It also only
    # needs write permission on the containing DIRECTORY, so the installer
    # succeeded at detaching a profile pointing into a read-only nix store (and
    # so did the regular-file swap below on macOS and Linux, until
    # Initialize-ReplaceTemp asked the file itself first) --
    # the exact case lib/update.ps1 refuses with "a read-only profile, one
    # managed by nix or chezmoi". Every other writer of a user-owned file in
    # this repo (terminals.ps1's rc half, lib/update.ps1's $PROFILE half) is a
    # plain WriteAllText and has always written through; this was the outlier.
    # The cost is that this one write is not atomic, which is the same trade
    # those two already make.
    if (Test-PathIsSymlink -Path $Path) {
        [System.IO.File]::WriteAllText($Path, $Content, $enc)
        return
    }

    $dir = Split-Path -Parent $Path
    $tmp = Join-Path $dir ('.' + (Split-Path -Leaf $Path) + '.tmp-' + ([guid]::NewGuid().Guid.Substring(0,8)))
    try {
        Initialize-ReplaceTemp -Path $Path -TempPath $tmp
    } catch {
        throw (("{0}. Check the file's permissions (a read-only profile, one managed by nix or " +
                "chezmoi, or a cloud-synced placeholder).") -f $_.Exception.Message)
    }
    # The temp now starts as a full copy of the profile, so a refill that fails
    # (a full disk: on APFS the copy is a clone and costs nothing) must not
    # leave it beside the user's file; each rerun would add another.
    try {
        [System.IO.File]::WriteAllText($tmp, $Content, $enc)
    } catch {
        $why = $_.Exception.GetBaseException().Message
        if ([System.IO.File]::Exists($tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        throw ("Could not write $Path -- its temporary copy could not be written: $why")
    }
    try {
        if (Test-Path -LiteralPath $Path) {
            [System.IO.File]::Replace($tmp, $Path, [NullString]::Value)   # atomic; consumes $tmp
        } else {
            [System.IO.File]::Move($tmp, $Path)
        }
    } catch {
        # Fallback: best-effort direct write (non-atomic).
        #
        # The cleanup is in a finally, not a trailing statement. Two different
        # failures land here and only one of them is about the volume: when the
        # DESTINATION is unwritable -- a read-only $PROFILE (on Windows; on
        # macOS and Linux Initialize-ReplaceTemp refuses it above), a
        # cloud-synced placeholder -- the direct write throws too, the exception escaped past
        # the cleanup line, and `.<profile>.tmp-<guid>` was left beside the
        # user's $PROFILE with a fresh GUID per attempt, so re-running the
        # installer piled them up. lib/wtsettings.ps1's Write-SettingsAtomic is
        # the same shape and was fixed for exactly this; the installer is
        # fetched and piped to iex, so it cannot share that copy.
        #
        # And the note moved BELOW the write it describes: printed first, it
        # blamed the volume for what is usually a permission problem, and the
        # next line then died with a raw .NET error. A claim we cannot keep is
        # not made, and the failure carries the diagnosis lib/update.ps1 prints
        # for the same file.
        try {
            [System.IO.File]::WriteAllText($Path, $Content, $enc)
            Write-Host "  Note: atomic write unavailable on this volume; wrote directly instead." -ForegroundColor DarkGray
        } catch {
            throw ("Could not write $Path -- $($_.Exception.Message) Check the file's " +
                   "permissions (a read-only profile, one managed by nix or chezmoi, or a " +
                   "cloud-synced placeholder).")
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- Helper: write the loader block into a profile, migrating bundled-style content if matched ---
function Register-LoaderInProfile {
    param(
        [Parameter(Mandatory)][string]$ProfilePath,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$LoaderBegin,
        [Parameter(Mandatory)][string]$LoaderEnd,
        [Parameter(Mandatory)][string]$LoaderBody
    )

    $profileDir = Split-Path $ProfilePath -Parent
    if (-not (Test-Path -LiteralPath $profileDir)) {
        New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
    }

    # Read as bytes by Read-ProfileFileText -- not Get-Content -Raw (the ANSI
    # code page on WinPS 5.1) and not ReadAllText (which lets a byte-order mark
    # override the encoding it is handed) -- and written back with the
    # Encoding that read chose. See Get-ProfileFileEncoding.
    $existing = ''
    $profileEncoding = Get-ProfileFileEncoding
    if (Test-Path -LiteralPath $ProfilePath) {
        $read = Read-ProfileFileText -Path $ProfilePath
        $existing = $read.Text
        $profileEncoding = $read.Encoding
    }
    $originalContent = $existing

    $escBegin = [regex]::Escape($LoaderBegin)
    $escEnd   = [regex]::Escape($LoaderEnd)
    # Tempered: the span may not cross a second BEGIN. `.*?` under (?s) is lazy
    # in the END only -- it still starts at the FIRST BEGIN in the file and runs
    # to the first END after it -- so on a $PROFILE carrying a stray or
    # duplicated marker the strip below deleted every line the user had written
    # in between, and the first-touch backup above is skipped for any file that
    # already carries a BEGIN. Same fix as terminals.ps1's Register-ShellLoader
    # and lib/update.ps1's Invoke-TerminalStylesRegister; the installer is
    # fetched and piped to iex, so it cannot share their copy.
    $blockPattern = "(?ms)$escBegin(?:(?!$escBegin)[\s\S])*?$escEnd\r?\n?"

    # A BEGIN marker with no END to close it is refused, before any backup or
    # write: the pattern matches nothing there, so this used to append a second,
    # complete block under the orphan. The same rule as lib/update.ps1's register
    # (`(-not HasLoader) -and (content contains BEGIN)`); the caller says so.
    # The block test is case-sensitive, as the placement below and register's
    # (Get-ProfileLoaderState) are; the BEGIN test ignores case, as register's
    # does. Asked ignoring case, markers that differ from ours only in case
    # passed for a block here, and the file got a second, real block appended
    # under them, while register refused the same file.
    if (($existing -cnotmatch $blockPattern) -and ($existing -match $escBegin)) { return 'malformed' }

    $migrated = $false
    if ($existing.Trim().Length -gt 0) {
        $styleDirs = Get-ChildItem -LiteralPath (Join-Path $InstallDir 'styles') -Directory -ErrorAction SilentlyContinue
        foreach ($s in $styleDirs) {
            $sp = Join-Path $s.FullName 'profile.ps1'
            if (Test-Path -LiteralPath $sp) {
                # The SAME decoding as $existing above. Every bundled
                # styles/*/profile.ps1 is pure ASCII with no byte-order mark. A
                # $PROFILE that is one of them saved as UTF-8 with a BOM
                # therefore no longer counts as that style, because its Text
                # starts with the BOM's three characters: it keeps its content,
                # is backed up below, and gets the loader appended. A UTF-16 copy
                # still matches, because its BOM is not part of its Text, and is
                # then written back as UTF-16 holding only the loader.
                $styleContent = (Read-ProfileFileText -Path $sp).Text
                if ($styleContent.TrimEnd() -eq $existing.TrimEnd()) {
                    $bak = "$ProfilePath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                    Copy-Item -LiteralPath $ProfilePath -Destination $bak -Force
                    Write-Host "  Detected '$($s.Name)' style in $Label profile -- migrating into TerminalStyles." -ForegroundColor Yellow
                    Write-Host "  Original profile backed up to: $bak" -ForegroundColor Gray
                    Copy-Item -LiteralPath $sp -Destination (Join-Path $InstallDir 'current-style.ps1') -Force
                    $existing = ''
                    $migrated = $true
                    break
                }
            }
        }
    }

    # First-touch backup: the first time we add our loader to a profile that
    # has pre-existing user content and no loader block yet, preserve it.
    # Skip when we already migrated (that path backed up) or when our block
    # is already present (a re-register only swaps our own block).
    if (-not $migrated -and $originalContent.Trim().Length -gt 0 -and ($originalContent -notmatch $blockPattern)) {
        $bak = "$ProfilePath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $ProfilePath -Destination $bak -Force
        Write-Host "  Backed up your existing $Label profile to: $bak" -ForegroundColor Gray
    }

    # ASCII whitespace only, and never an empty set (trimming no characters is
    # TrimEnd()). The default also takes U+0085 and U+00A0, which ISO-8859-1
    # decodes the bytes 0x85 and 0xA0 to -- the last byte of a UTF-8 a-grave,
    # Er or star -- so a profile whose last line ended in one lost that byte.
    $asciiSpace = "`t`n`v`f`r ".ToCharArray()
    $newBlock = ConvertTo-ProfileFileText -Text $LoaderBody -Encoding $profileEncoding
    $first = [regex]::Match($existing, $blockPattern)
    if ($first.Success) {
        # Replaced where it is, so a line the user put after it still comes after
        # it and wins. The new text is joined, never handed to Replace, where `$`
        # in a path would be read as a replacement token. The line break the
        # pattern took after END goes back, so the next line does not join it. A
        # later complete block is dropped, leaving exactly one. Register in
        # Invoke-TerminalStylesRegister in
        # lib/update.ps1 places the block by the same rule.
        $trail = $first.Value.Substring($first.Value.TrimEnd("`r", "`n").Length)
        $after = [regex]::Replace($existing.Substring($first.Index + $first.Length), $blockPattern, '')
        $final = $existing.Substring(0, $first.Index) + $newBlock + $trail + $after
    } else {
        $final = ($existing.TrimEnd($asciiSpace) + "`r`n`r`n" + $newBlock + "`r`n").TrimStart($asciiSpace)
    }
    Write-TextFileAtomic -Path $ProfilePath -Content $final -Encoding $profileEncoding | Out-Null
    return 'written'
}

# The per-profile loop of the install, as a function so a test can drive it.
# Returns the planned entries whose loader landed. A file refused for a
# half-written block and one whose write failed are told apart: only the second
# is a matter of permissions.
function Register-InstallProfiles {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Planned,
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$LoaderBegin,
        [Parameter(Mandatory)][string]$LoaderEnd,
        [Parameter(Mandatory)][string]$LoaderBody,
        [Parameter(Mandatory)][string]$LoaderImport
    )
    $registered = @()
    $failedProfiles = @()
    $refusedProfiles = @()
    foreach ($r in $Planned) {
        $outcome = $null
        try {
            $outcome = Register-LoaderInProfile -ProfilePath $r.ProfilePath -Label $r.Label -InstallDir $InstallDir `
                -LoaderBegin $LoaderBegin -LoaderEnd $LoaderEnd -LoaderBody $LoaderBody
        } catch {
            $failedProfiles += $r
            Write-Host "  ! could not register the loader in $($r.ProfilePath)" -ForegroundColor Red
            Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
            continue
        }
        if ($outcome -eq 'malformed') {
            $refusedProfiles += $r
            Write-Host ("  ! {0} has a TerminalStyles BEGIN marker with no matching END." -f $r.ProfilePath) -ForegroundColor Red
            Write-Host "    Nothing was written. Complete or delete that block by hand and run this" -ForegroundColor Red
            Write-Host "    again -- registering around it would leave two markers we cannot tell apart." -ForegroundColor Red
            continue
        }
        $registered += $r
        Write-InstallStep "Registered loader: $($r.Label)" -Check
    }

    if (($failedProfiles.Count + $refusedProfiles.Count) -gt 0) {
        Write-Host ""
        Write-Host "  TerminalStyles is installed, but will NOT auto-load in:" -ForegroundColor Yellow
        # Each file directly above the advice that fits it. Listed together,
        # a refused file's row sat right above "Fix the permissions", which is
        # no remedy for a half-written block.
        foreach ($f in $refusedProfiles) {
            Write-Host ("    {0}  ({1})" -f $f.Label, $f.ProfilePath) -ForegroundColor Yellow
        }
        if ($refusedProfiles.Count -gt 0) {
            Write-Host "  Complete or delete the half-written block by hand, then re-run the installer." -ForegroundColor Yellow
        }
        foreach ($f in $failedProfiles) {
            Write-Host ("    {0}  ({1})" -f $f.Label, $f.ProfilePath) -ForegroundColor Yellow
        }
        if ($failedProfiles.Count -gt 0) {
            Write-Host "  Fix the permissions and re-run the installer, or add this line yourself:" -ForegroundColor Yellow
            Write-Host "    $LoaderImport" -ForegroundColor Cyan
        }
        Write-Host ""
    }
    return $registered
}

# --- Validate a downloaded archive before extracting ---
function Assert-ValidArchive {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path) -or ((Get-Item -LiteralPath $Path).Length -eq 0)) {
        throw "Download was empty or missing. This is usually a transient network issue -- re-run the installer."
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = $null
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    } catch {
        throw "Downloaded file is not a valid ZIP archive (partial download or network error) -- re-run the installer."
    }
    try {
        $hasManifest = @($zip.Entries | Where-Object { $_.FullName -match 'TerminalStyles\.psd1$' }).Count -gt 0
    } finally {
        $zip.Dispose()
    }
    if (-not $hasManifest) {
        throw "Downloaded archive does not look like TerminalStyles (module manifest not found) -- re-run the installer."
    }
}

# --- Assert the module actually landed after the install move ---
function Sync-InstallTree {
    # Put the downloaded tree into the data root, removing ONLY what this
    # install manages.
    #
    # $InstallDir is both the install target and the module's writable data root
    # (Get-TStylesDataRoot), so shipped files sit directly alongside user state:
    # cache/ (lazily-fetched backgrounds, tens of megabytes), fonts/, profiles/,
    # current-style.ps1 / .json / .osc, current-prompt.sh, the staged shell
    # runtime, the update-check markers, and tuned styles under styles/.
    #
    # This used to wipe the whole directory and copy a hand-listed subset back.
    # Everything off that list was destroyed on every update -- and the list read
    # styles/<name>/background.*, the PRE-0.2.0 cache location, so on any current
    # install it preserved nothing while deleting the real cache and every tuned
    # style. Its restore path also hardcoded a backslash separator, so it could
    # not have worked off Windows either.
    #
    # The rule now: the install owns exactly the entries it ships. Anything else
    # under the data root belongs to the user and is never touched.
    param(
        [Parameter(Mandatory)][string]$ExtractedRoot,
        [Parameter(Mandatory)][string]$InstallDir
    )

    # Local to this function, and load-bearing rather than decorative: the
    # staging below is only worth anything if a failed copy actually STOPS. The
    # installer's main body sets 'Stop' for its own flow, but a caller that does
    # not -- anything dot-sourcing this file, or an `iex` from a session that
    # left the preference alone -- would get Copy-Item writing a non-terminating
    # error, the loop carrying on, and the swap replacing a good file with a
    # staged entry that was never written. That is the same lost install this
    # rewrite exists to prevent, arrived at through the preference instead of
    # through the ordering.
    $ErrorActionPreference = 'Stop'

    if (-not (Test-Path -LiteralPath $InstallDir)) {
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    }

    # Copy EVERYTHING first, into a staging directory, and only then touch the
    # install. The two halves used to be the other way round: one loop removed
    # every install-owned entry, and the next copied them back. install.ps1's
    # main body runs under $ErrorActionPreference = 'Stop' inside a try/finally
    # with no catch, so the FIRST failing Copy-Item terminated the installer with
    # the module already deleted -- and Assert-InstallLanded, whose entire job is
    # to say "the module is not there", never ran, because the throw precedes it.
    # A full disk or an antivirus holding a freshly-extracted file open was
    # enough: the data root came out with no TerminalStyles.psd1 while the
    # $PROFILE loader still pointed at it, so every new tab opened on a red "no
    # valid module file was found" with no `tstyles` command -- from a session
    # that had been working seconds earlier, and after `tstyles update` had
    # reported "Update failed: <message>. You can retry manually", which reads as
    # "nothing was changed".
    #
    # Staging is a SIBLING of $InstallDir so the swap below stays on one volume
    # and is a rename rather than a second byte copy. The cost is that the new
    # tree and the old one occupy that volume at the same time, so a disk too
    # full to hold both now fails during staging -- with the working install
    # still in place, which is the direction to fail in.
    $staging = $InstallDir + '.staging-' + [guid]::NewGuid().Guid.Substring(0, 8)
    $phase   = 'staging'
    try {
        New-Item -ItemType Directory -Path $staging -Force | Out-Null

        $staged = @()
        foreach ($entry in Get-ChildItem -LiteralPath $ExtractedRoot -Force) {
            # styles/ is the one directory the install and the user share:
            # bundled themes sit beside the user's own, and the README documents
            # dropping a folder named after a bundled theme to override it in
            # place. Replacing the tree would take both, so it is neither staged
            # nor removed -- the merge below overwrites it file by file.
            if ($entry.PSIsContainer -and $entry.Name -eq 'styles') { continue }
            Copy-Item -LiteralPath $entry.FullName -Destination $staging -Recurse -Force
            $staged += $entry.Name
        }

        # Swap. Renames only -- nothing is read from the download and no bytes
        # are written here, so the window in which the install is neither the old
        # one nor the new one is as narrow as this can be made without a
        # filesystem transaction.
        $phase = 'swap'
        foreach ($name in $staged) {
            $target = Join-Path $InstallDir $name
            if (Test-Path -LiteralPath $target) {
                Remove-Item -LiteralPath $target -Recurse -Force
                if (Test-Path -LiteralPath $target) {
                    throw ("Could not replace '$target' (a file lock may be held by another PowerShell " +
                           "tab, OneDrive, or antivirus). Close other PowerShell windows and re-run " +
                           "the installer.")
                }
            }
            Move-Item -LiteralPath (Join-Path $staging $name) -Destination $target
        }
    } catch {
        # Which half failed decides what the user is told, because "your install
        # is fine, try again" and "your install is half-replaced" are opposite
        # instructions and the caller prints the same "You can retry manually"
        # under both.
        if ($phase -eq 'staging') {
            throw ("$($_.Exception.Message) Nothing in '$InstallDir' was removed or replaced.")
        }
        throw ("$($_.Exception.Message) The install at '$InstallDir' may now be incomplete -- " +
               "re-run the installer to finish it.")
    } finally {
        # Whatever is left staged is a copy of a download that is still in temp;
        # never let failing to clean it up mask the error that got us here.
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }

    # styles/ is shared ground, and a bulk overwrite here reverted the user's
    # work. Saving a tune with "[1] Overwrite" puts it under a BUNDLED name --
    # that is the whole point of the option -- so the shipped copy of that name
    # landed straight on top of it: scheme.json, theme.json and profile.ps1 back
    # to stock, while tune.json (which ships with nothing) survived and went on
    # claiming the knob values that had just been erased. Re-tuning could not
    # recover it either, because Resolve-TuneSeed hits its self-reference guard
    # on such a style and comes up neutral. A style carrying tune.json is the
    # user's, so leave it exactly where it is.
    #
    # tune.json alone was HALF the rule. README.md documents the other half --
    # "If you drop in a folder with the same name as a bundled theme (e.g.
    # eva/), your version wins" -- and a hand-drop has no tune.json, because
    # nothing but Save-TunedStyle writes one. On the bootstrap layout the
    # install directory IS the data root, so the shipped eva/ landed straight on
    # top of the user's: scheme.json, theme.json, prompt.sh and profile.ps1 back
    # to stock, no backup taken, nothing printed. Measured on a fixture whose
    # styles/eva/scheme.json read MY-OVERRIDE-SCHEME before `tstyles update` and
    # SHIPPED-SCHEME after, with 0 backups anywhere under the install dir.
    #
    # Test-StyleDirectoryIsUsers answers both halves, from the record the LAST
    # install left -- read here, BEFORE Write-InstallManifest replaces it below.
    # With no record (a first install, or an install made before this file
    # started writing one) it cannot tell an edited style from a stale one, and
    # the copy goes ahead: refusing on "cannot say" would freeze a bundled style
    # at whatever version the user happens to have, permanently and silently,
    # which is the worse failure. README.md bounds the promise in those terms.
    $srcStyles = Join-Path $ExtractedRoot 'styles'
    if (Test-Path -LiteralPath $srcStyles) {
        $recorded  = Get-InstalledStyleHash -DataDir $InstallDir
        $dstStyles = Join-Path $InstallDir 'styles'
        if (-not (Test-Path -LiteralPath $dstStyles)) {
            New-Item -ItemType Directory -Path $dstStyles -Force | Out-Null
        }
        $keptStyles = @()
        foreach ($item in Get-ChildItem -LiteralPath $srcStyles -Force) {
            if ($item.PSIsContainer -and
                (Test-StyleDirectoryIsUsers -StyleDir (Join-Path $dstStyles $item.Name) -Recorded $recorded)) {
                $keptStyles += $item.Name
                continue
            }
            Copy-Item -LiteralPath $item.FullName -Destination $dstStyles -Recurse -Force
        }
        # Said out loud, because "your version wins" is only reassuring if the
        # user can see it happen -- and because the same silence is what made
        # the overwrite above so hard to notice.
        if ($keptStyles.Count -gt 0) {
            Write-Host ("  Kept your own copy of: {0} (not replaced by this update)." -f
                        (($keptStyles | Sort-Object) -join ', ')) -ForegroundColor Gray
        }
    }

    Write-InstallManifest -ExtractedRoot $ExtractedRoot -InstallDir $InstallDir
}

function Write-InstallManifest {
    <#
    .SYNOPSIS
    Record exactly which entries this install placed in the data root.

    .DESCRIPTION
    Uninstall needs the same answer Sync-InstallTree needs -- "what does the
    install own?" -- and used to guess it from a hand-maintained list. The list
    drifted, in both directions:

      * It named 'styles', and removed the whole tree. Bundled themes sit BESIDE
        the user's own there (the README documents dropping a folder named after
        a bundled theme to override it), so a plain `tstyles uninstall` deleted
        every style the user had authored or tuned -- one line after printing
        "PRESERVE user state ... pass -DeleteData to wipe".
      * It named 13 of the 21 entries the bootstrap actually extracts, so
        CHANGELOG.md, CODE_OF_CONDUCT.md, CONTRIBUTING.md, SECURITY.md, docs/,
        tests/, .github/ and .gitignore survived an uninstall.

    Recorded per style folder, not as 'styles', for the first reason. One line
    per repo-relative entry, UTF-8 without BOM.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ExtractedRoot,
        [Parameter(Mandatory)][string]$InstallDir
    )

    $owned = [System.Collections.Generic.List[string]]::new()
    $fingerprints = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in Get-ChildItem -LiteralPath $ExtractedRoot -Force) {
        if ($entry.PSIsContainer -and $entry.Name -eq 'styles') {
            foreach ($style in Get-ChildItem -LiteralPath $entry.FullName -Force) {
                $owned.Add("styles/$($style.Name)")
                # The fingerprint of what this release SHIPS, not of what is on
                # disk: a style skipped by the merge above (tuned, or edited by
                # the user) must keep reading as changed on the next update too,
                # and recording the disk copy would hand it straight back to the
                # installer. Names are one path segment (Get-StyleDir refuses
                # anything else), so a space-separated record parses cleanly.
                if ($style.PSIsContainer) {
                    $h = Get-StyleContentHash -StyleDir $style.FullName
                    if ($h) { $fingerprints.Add("$h  $($style.Name)") }
                }
            }
            continue
        }
        $owned.Add($entry.Name)
    }

    [System.IO.File]::WriteAllText(
        (Join-Path $InstallDir '.installed-files'),
        (($owned | Sort-Object) -join "`n") + "`n",
        [System.Text.UTF8Encoding]::new($false))

    # The second half of "what does the install own?": which of those styles is
    # still byte-for-byte the one it placed. Without it, a folder the user
    # dropped under a bundled name is indistinguishable from the shipped one to
    # every reader -- so the update reverted it and the uninstall deleted it,
    # both in silence.
    #
    # Written from the EXTRACTED tree, not from disk: a style the merge above
    # skipped must go on reading as changed next time, and recording what is
    # actually sitting there would hand it straight back to the installer.
    [System.IO.File]::WriteAllText(
        (Join-Path $InstallDir '.installed-styles'),
        (($fingerprints | Sort-Object) -join "`n") + "`n",
        [System.Text.UTF8Encoding]::new($false))
}

# --- Record the commit this install landed, for the update checker ---
# A function so a test can drive both halves; the whole point is what it leaves
# on DISK when the record fails.
#
# It used to leave a PRE-EXISTING .installed-sha untouched and print "update
# checker will be disabled". That sentence is true only of a FIRST install,
# where there is no file and Test-UpdateAvailable's missing-file branch really
# does disable the check. The common way here is a RE-install -- `tstyles
# update` on a bootstrap install re-runs this script, and Sync-InstallTree
# preserves the file because the download does not ship it -- so the tree was
# the new code while the record still named the previous commit. The checker was
# not disabled at all: it read that stale commit, reported an update the user
# had already applied once every 24 hours, and the `tstyles update` they were
# told to run compared the same stale value, missed its "Already up to date"
# short-circuit and re-downloaded the ~10 MB ZIP.
#
# So the file goes. "We do not know what is installed" is exactly the state the
# checker's missing-file branch is for, and a record known to be wrong can only
# produce a wrong answer. The no-`sha` 200 -- a proxy's HTML error page, a
# rate-limit body -- throws into the same handler rather than falling through in
# silence, which was the same broken state with nothing printed at all.
function Write-InstallSha {
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Branch
    )
    $shaPath = Join-Path $InstallDir '.installed-sha'
    try {
        # GitHub's API documents User-Agent as required for unauthenticated requests.
        $commitInfo = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/commits/$Branch" `
                                        -Headers @{ 'User-Agent' = 'TerminalStyles-Installer' } `
                                        -TimeoutSec 5 -ErrorAction Stop
        if (-not $commitInfo.sha) { throw 'the commits API returned no sha' }
        [System.IO.File]::WriteAllText($shaPath, $commitInfo.sha, [System.Text.UTF8Encoding]::new($false))
    } catch {
        Remove-Item -LiteralPath $shaPath -Force -ErrorAction SilentlyContinue
        Write-Host ("Note: couldn't record install SHA ({0}); the update check is off until the next install." -f
                    $_.Exception.Message) -ForegroundColor DarkGray
    }
}

function Assert-InstallLanded {
    param([Parameter(Mandatory)][string]$InstallDir)
    $manifest = Join-Path $InstallDir 'TerminalStyles.psd1'
    if (-not (Test-Path -LiteralPath $manifest)) {
        throw ("Install did not complete: '$manifest' is missing. A leftover file lock on " +
               "'$InstallDir' (another PowerShell tab, OneDrive, or antivirus) may have blocked " +
               "the update. Close other PowerShell windows and re-run the installer.")
    }
}

# --- Pure decision: does this effective policy permit the loader to run? ---
# EFFECTIVE, and the word is load-bearing: 'Undefined' is what a single SCOPE
# reads back when nothing was ever written there, and it means "no answer", not
# "scripts are allowed". An effective `Get-ExecutionPolicy` never returns it --
# an all-Undefined machine resolves to the platform default, Restricted on
# Windows clients -- so rejecting it costs nothing here and stops a scoped value
# that reaches this function by mistake from reading as resolved. It did: the
# post-check below used to hand it the CurrentUser scope, and a write that never
# landed was announced as "policy is now Undefined" in green.
function Test-PolicyResolved {
    param([string]$Policy)
    return (-not [string]::IsNullOrWhiteSpace($Policy)) -and
           ($Policy.Trim() -notin @('Restricted', 'AllSigned', 'Undefined'))
}

# --- Offer to fix Restricted/AllSigned execution policy for an engine ---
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

function Resolve-ExecutionPolicy {
    param(
        [Parameter(Mandatory)][string]$Exe,
        [Parameter(Mandatory)][string]$Label,
        [string]$EffectivePolicy
    )
    $enginePath = Resolve-PowerShellEnginePath -Exe $Exe
    if (-not $enginePath) { return }
    if (Test-PolicyResolved -Policy $EffectivePolicy) { return }   # already fine

    Write-Host ""
    Write-Host "  ! Script execution is disabled for $Label (effective policy: $($EffectivePolicy.Trim()))." -ForegroundColor Yellow
    Write-Host "    Without changing this, the TerminalStyles loader cannot run on shell startup." -ForegroundColor Yellow

    # [Environment]::UserInteractive alone was NOT a redirection test. It is
    # $true on .NET Core/Unix always, and $true in any Windows console process
    # whatever its streams are doing -- so this never fired for the case it was
    # written for, and the documented `iwr -useb ... | iex` bootstrap with stdin
    # detached (CI, a provisioning script, `tstyles update` on a bootstrap
    # install) walked straight into the prompt below and changed the machine's
    # execution policy with nobody having answered.
    if (-not (Test-InteractiveConsole)) {
        Write-Host "    Non-interactive session -- skipping the prompt. To fix, run in ${Label}:" -ForegroundColor DarkGray
        Write-Host "      Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" -ForegroundColor Cyan
        return
    }

    # ${Label}, not $Label: "$Label?" parses the trailing ? as part of the
    # variable name, so the prompt rendered with the engine name missing
    # entirely -- "Set CurrentUser policy to RemoteSigned for  [Y/n]".
    $ans = Read-Host "    Set CurrentUser policy to RemoteSigned for ${Label}? [Y/n]"
    # $null -eq $ans first. This is a THIRD fail-open spelling: at EOF $ans is
    # AutomationNull, IsNullOrWhiteSpace($ans) is $true, so the blank-means-yes
    # default fires and the policy is set. Belt to the guard's braces.
    if ($null -eq $ans -or -not ([string]::IsNullOrWhiteSpace($ans) -or "$ans" -match '^(?i)y')) {
        Write-Host "    Skipped. To fix later, run in ${Label}:" -ForegroundColor DarkGray
        Write-Host "      Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" -ForegroundColor Cyan
        return
    }

    try {
        # Set + re-query in one launch; the last non-empty line is the new policy.
        #
        # The re-query carries NO -Scope, and that is the whole of the check.
        # It used to read back `Get-ExecutionPolicy -Scope CurrentUser` -- the
        # value it had just written -- while the question this function exists to
        # answer, and the one the gate above answers from Get-ShellInfo, is the
        # EFFECTIVE policy. Precedence is MachinePolicy > UserPolicy > Process >
        # CurrentUser > LocalMachine, so the scoped read-back cannot detect the
        # failure the pre-check was asking about: with a Group Policy pinning the
        # machine, `Set-ExecutionPolicy -Scope CurrentUser` SUCCEEDS (it writes
        # HKCU and only warns that the setting is overridden), the scope reads
        # back RemoteSigned, and the installer printed a green "Done." on exactly
        # the machines where the loader still could not run. The write keeps its
        # scope -- CurrentUser is the one that needs no elevation -- and only the
        # verification changed. Set-ExecutionPolicy updates the running session
        # too, so the same launch sees the new effective value.
        $out = Invoke-FreshPowerShell -Path $enginePath -Command `
            'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force; Get-ExecutionPolicy'
        $newPolicy = "$(@($out | Where-Object { "$_".Trim() } | Select-Object -Last 1)[0])".Trim()
        if (Test-PolicyResolved -Policy $newPolicy) {
            # Names the effective policy, because that is what was verified.
            Write-Host "    Done. Script execution is now enabled for $Label (effective policy: $newPolicy)." -ForegroundColor Green
        } else {
            # Two different failures, and the difference matters: the engine
            # answered and the answer still blocks scripts, or the engine
            # printed nothing at all (its own error is on screen above).
            $verdict = if ($newPolicy) { "is still '$newPolicy'" } else { 'could not be read back' }
            Write-Host "    The effective policy for $Label $verdict -- the loader cannot run." -ForegroundColor Red
            # NOT "LocalMachine": that scope loses to CurrentUser and so can
            # never be what overrode it. Only the two Group Policy scopes outrank
            # the write above, and the launch carries no Process-scope policy.
            Write-Host "    A Group Policy (MachinePolicy / UserPolicy) may be overriding CurrentUser." -ForegroundColor Yellow
            Write-Host "    Ask your administrator, or run this manually and read what it reports:" -ForegroundColor Yellow
            Write-Host "      Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" -ForegroundColor Cyan
        }
    } catch {
        Write-Host "    Could not set policy automatically: $_" -ForegroundColor Red
        Write-Host "    A Group Policy (MachinePolicy / UserPolicy) may be overriding CurrentUser." -ForegroundColor Yellow
        Write-Host "    Ask your administrator, or run this manually and read what it reports:" -ForegroundColor Yellow
        Write-Host "      Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" -ForegroundColor Cyan
    }
}

# Main flow. Guarded so tests can dot-source this script for its functions
# (set $TStylesInstallNoRun = $true) without running the installer. A normal
# `iwr | iex` run never sets the var, so main runs.
# Read through Get-Variable: only tests set it, and under Set-StrictMode
# a bare read of a variable that does not exist is an error (#129).
if (-not (Get-Variable -Name TStylesInstallNoRun -ValueOnly -ErrorAction SilentlyContinue)) {

    # Force UTF-8 console output as defense-in-depth for install messaging.
    # Windows only: chcp is a Windows console command, and `$null = & chcp ... 2>&1`
    # does not swallow its absence -- a missing NATIVE COMMAND is a PowerShell
    # error, not stderr output, so on macOS and Linux this printed a red
    # "The term 'chcp' is not recognized" block as the very first thing anyone
    # running the documented `iwr | iex` one-liner saw. The install worked; it
    # just looked like it had failed before it started.
    #
    # Save the caller's console encodings first: `iwr | iex` runs in their
    # session, and setting [Console]::OutputEncoding also flips the console
    # code page, so restoring OutputEncoding (and InputEncoding) puts both
    # back. Do not undo with a second `chcp`.
    # Both are switched inside the try below, so the finally that restores
    # them always runs once they have changed.
    $tstylesPrevOutputEncoding = [Console]::OutputEncoding
    $tstylesPrevInputEncoding  = [Console]::InputEncoding

    # The entry point is `iwr ... | iex`, which runs this whole body in the
    # CALLER'S scope -- so every preference set here outlives the install and
    # changes how the user's shell behaves afterwards. $ErrorActionPreference in
    # particular: leaving it on 'Stop' turns every later non-terminating error in
    # that session into a terminating one. Save and restore them.
    $tstylesPrevEAP      = $ErrorActionPreference
    $tstylesPrevProgress = $ProgressPreference
    $tstylesPrevTls      = $null

    $ErrorActionPreference = 'Stop'
    # Suppress the IWR / Expand-Archive progress UI. On Windows PowerShell 5.1
    # this is the dominant cost of the install -- the progress-bar rendering
    # can make a ~10MB download take 30+ seconds. Silencing it gives 5-10x
    # speedups. Doesn't affect pwsh 7 noticeably but doesn't hurt either.
    $ProgressPreference = 'SilentlyContinue'

    # Force TLS 1.2 on .NET Framework, where the default SecurityProtocol can
    # still omit it -- and GitHub, like PSGallery, hard-refuses anything older.
    # Without this the download below fails on a stock Windows PowerShell 5.1
    # with a bare "underlying connection was closed", which reads like a network
    # fault rather than a protocol one.
    #
    # This project already does exactly this in .github/workflows/test.yml to
    # bootstrap Pester on the 5.1 leg. It was missing from the one place a user
    # actually runs.
    try {
        $tstylesPrevTls = [Net.ServicePointManager]::SecurityProtocol
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {
        # pwsh 7 on Unix negotiates TLS through the OS and may not expose this.
        # Not being able to raise the floor is not a reason to refuse to install.
        $tstylesPrevTls = $null
    }

    try {

    if ((Get-TStylesPlatform) -eq 'Windows') {
        # $ErrorActionPreference is Stop by now, and on Windows PowerShell 5.1
        # `2>&1` turns anything chcp writes to stderr into a terminating error.
        try { $null = & chcp 65001 2>&1 } catch { }
    }
    # Setting a console encoding throws where no console is attached -- the
    # PowerShell ISE, or a detached process. That is no reason
    # to refuse to install; the messages just keep the host's encoding.
    try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

    Write-InstallBanner

    # --- Download ---
    Write-InstallStep "Downloading"
    # -TimeoutSec, like the far less important update-check call further down
    # already has. Without it a stalled connection hangs the installer forever
    # with a "Downloading" line and no way to tell it apart from a slow link.
    # 300s is generous for ~10 MB and still bounded.
    Invoke-WebRequest -Uri $zipUrl -OutFile $tempZip -UseBasicParsing -TimeoutSec 300
    Assert-ValidArchive -Path $tempZip
    Write-InstallStep "Downloading" -Check

    # --- Extract ---
    Write-InstallStep "Extracting"
    if (Test-Path -LiteralPath $tempDir) { Remove-Item -LiteralPath $tempDir -Recurse -Force }
    Expand-Archive -Path $tempZip -DestinationPath $tempDir -Force
    Write-InstallStep "Extracting" -Check

    $extractedRoot = Get-ChildItem -LiteralPath $tempDir -Directory | Select-Object -First 1
    if (-not $extractedRoot) { throw "Failed to locate extracted folder under $tempDir" }

    # --- Install into the data root (preserves everything the install does not own) ---
    Write-InstallStep "Installing"
    Sync-InstallTree -ExtractedRoot $extractedRoot.FullName -InstallDir $installDir
    Assert-InstallLanded -InstallDir $installDir
    Write-InstallStep "Installing" -Check

    # Cleanup temp
    Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue

    # --- Record install SHA for the update checker ---
    Write-InstallSha -InstallDir $installDir -Repo $repo -Branch $branch

    # --- Register loader in every detected shell ---
    #
    # ONE write per distinct $PROFILE, not one per engine. Where two engines
    # report the same file -- `pwsh` and `pwsh-preview` on a Mac carrying the
    # preview build -- this wrote it twice and printed "Registered loader:"
    # twice for one file.
    $planned = @(Get-EngineProfilePlan)

    # A $PROFILE that cannot be written does not end the install. The files are
    # already on disk by this point, so throwing here left the user
    # installed-but-unloaded behind a raw .NET "Access to the path ... is
    # denied" -- the same reason the no-engine notice below is a notice and not
    # a throw. A read-only profile, one managed by nix or chezmoi, or a
    # cloud-synced placeholder is exactly what lib/update.ps1 catches and
    # explains for the same file; this half died instead.
    #
    # And $registered carries only the ones that really landed, because
    # Write-InstallPanel prints it as the list of profiles TerminalStyles will
    # now load from.
    $registered = @(Register-InstallProfiles -Planned $planned -InstallDir $installDir `
        -LoaderBegin $loaderBegin -LoaderEnd $loaderEnd -LoaderBody $loaderBody -LoaderImport $loaderImport)

    # The execution policy is per ENGINE even where the $PROFILE is shared: it is
    # what decides whether that engine will run the loader at all, so it is still
    # asked once per engine.
    foreach ($r in $registered) {
        foreach ($e in @($r.Engines)) {
            Resolve-ExecutionPolicy -Exe $e.Exe -Label $e.Label -EffectivePolicy $e.Policy
        }
    }

    if (-not $planned) {
        # Not a throw: the files are already installed by this point, so failing
        # here left the user installed-but-unloaded with a stack trace. Tell them
        # the one line that fixes it instead.
        #
        # Asked of $planned, not $registered: "no PowerShell engine found on
        # PATH" is a specific claim, and an engine WAS found when every write to
        # its $PROFILE failed. That case is reported above, by name and with the
        # error, so this notice must not also fire and blame PATH for it.
        Write-NoEngineNotice -InstallDir $installDir -LoaderImport $loaderImport
    }

    # Gather the bundled theme names for the "Ready" panel
    $themeNames = @(
        Get-ChildItem -LiteralPath (Join-Path $installDir 'styles') -Directory |
            Where-Object { Test-Path (Join-Path $_.FullName 'scheme.json') } |
            Sort-Object Name |
            ForEach-Object Name
    )

    Write-InstallPanel -ThemeNames $themeNames -RegisteredProfile $registered

    # --- Same-tab handoff ---
    # Import the freshly-installed module into the GLOBAL scope (not the
    # script's child scope) so the `tstyles` command is available in the
    # caller's session immediately. Without -Global, the import would be
    # scoped to this script and disappear when install.ps1 returns.
    $installedManifest = Join-Path $installDir 'TerminalStyles.psd1'
    if (Test-Path -LiteralPath $installedManifest) {
        Import-Module $installedManifest -Force -Global -DisableNameChecking *> $null
    }

    } finally {
        # Put the caller's session back. This body runs in THEIR scope under
        # `iwr | iex`, so anything left set here follows them around for the rest
        # of the session -- and it has to be restored on the failure paths too,
        # which is why this is a finally rather than a few lines at the end.
        $ErrorActionPreference = $tstylesPrevEAP
        $ProgressPreference    = $tstylesPrevProgress
        if ($null -ne $tstylesPrevTls) {
            try { [Net.ServicePointManager]::SecurityProtocol = $tstylesPrevTls } catch { }
        }
        # Guarded like the TLS restore: in a host with no attached console, an
        # unguarded throw here prints a red error after a good install, or
        # replaces the real error of a failed one.
        try { [Console]::OutputEncoding = $tstylesPrevOutputEncoding } catch { }
        try { [Console]::InputEncoding  = $tstylesPrevInputEncoding } catch { }
    }
}
