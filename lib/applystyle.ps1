# applystyle.ps1 -- applying and resetting a style, and the read-only subcommands.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
#
# One fork runs through all of it: is this Windows Terminal? On WT a style is a
# merge into settings.json and WT repaints from its own file watch. Everywhere
# else it is an OSC packet pushed at the live tab, a recorded style name so a new
# tab can re-emit it, and the staged zsh/bash runtime. Reset is the inverse and
# has to undo whichever half ran.

function Get-UnreadableSchemeSwatch {
    # What stands in for the color swatch when a style's scheme.json cannot be
    # read. One function because `tstyles list` and `tstyles current` both draw
    # a swatch from the same three statements, and the same condition must not
    # acquire a second phrasing in the second place that meets it.
    return "$(Get-HintEscape)(unreadable scheme.json)$([char]27)[0m"
}

function Get-UnreadableThemeNote {
    # Its theme.json sibling, for the row of a style whose scheme reads (so it
    # keeps its swatch) but whose theme.json does not -- a style every apply now
    # refuses, which the listing must not offer without saying so.
    return "$(Get-HintEscape)(unreadable theme.json)$([char]27)[0m"
}

function Get-ConsoleWidth {
    <#
    .SYNOPSIS
    Terminal width in columns, or a workable default when there is no terminal.

    .DESCRIPTION
    [Console]::WindowWidth throws or answers 0 when output is redirected and on
    a CI runner with no tty. Returning that 0 straight through would mean "no
    room for anything", which silently drops content -- and drops it only where
    nobody is watching, so a listing that looks right locally ships missing half
    its text. A redirected listing is still a listing someone reads later; give
    it a sane width instead of nothing.
    #>
    [CmdletBinding()]
    param([int]$Fallback = 100)
    try {
        $w = [Console]::WindowWidth
        if ($w -gt 20) { return $w }
    } catch { }
    $Fallback
}

function Get-ListRowDescription {
    <#
    .SYNOPSIS
    The trailing description for one listing row, already trimmed to fit.

    .DESCRIPTION
    Shared by `tstyles list` and `tstyles font`, which is why it takes a column
    count rather than the pieces of a row: a style row spends its width on a
    marker, a name column, a swatch and a `yours` badge, a font row on a marker
    and a name, and a third caller would spend it on something else again. What
    they have in common is the rule, not the geometry.

    Pure, so the fitting can be tested at any width without a terminal. Returns
    '' when there is nothing to say or no room to say it in -- four cut-off
    words read worse than a clean row.

    -Used is the printable columns already spent on the row. Callers measure
    anything carrying escapes with Get-VisibleLength rather than .Length; a
    swatch is five colour cells, about 130 characters and 25 columns, and the
    difference between those two numbers is every description disappearing.
    #>
    [CmdletBinding()]
    param(
        [int]$Width,
        [int]$Used,
        [AllowNull()][string]$Description,
        [AllowNull()][string]$HintEscape
    )
    if (-not $Description) { return '' }
    # Two columns of slack so text never reaches the final column, where it
    # would wrap and cost the row an extra line.
    $room = $Width - $Used - 3
    if ($room -lt 24) { return '' }
    # Cut at a sentence, not at a character. Descriptions are two short
    # sentences by design, so on a narrow window the first one usually fits
    # whole -- "Warm sepia autumn." reads as a description, where the hard cut
    # this used to do gave "Warm sepia autumn. Amber and" and read as damage.
    $d = Get-SentenceSummary -Notes $Description -MaxLength $room
    if (-not $d) { return '' }
    "  $HintEscape$d$([char]27)[0m"
}


function Show-StyleList {
    # Resolved ONCE per listing, from the style the reader is actually looking
    # at. Every parenthetical and badge below was a fixed grey, which on the one
    # light theme renders at 2.61 against the 4.5 WCAG threshold -- see
    # Get-HintEscape.
    $hintEsc = Get-HintEscape
    # Read once for the listing, not once per row: a row's description is
    # trimmed to what is left of the line after its swatch and badge.
    $listWidth = Get-ConsoleWidth

    # `tstyles list` -- print available styles, marking the active one.
    Show-UpdateNoticeIfAvailable
    $current = Get-CurrentStyleName
    $styles = Get-AvailableStyles
    # Read once for the whole listing rather than per row, the same seam
    # Show-FontList uses for its installed-font set.
    $claim = Get-InstalledStyleClaim
    $rootsAreOne = Test-StylesRootsAreOne
    # The style fingerprints the install recorded, for the same reason and in
    # the same breath: Get-StyleOrigin reads them to tell a bundled style the
    # user has edited from the one the install placed.
    $styleHash = Get-InstalledStyleHash -DataDir $script:TStylesDataRoot
    $anyYours = $false
    Write-Host ""
    Write-Host "Available styles:" -ForegroundColor Cyan
    foreach ($s in $styles) {
        $marker = if ($s.Name -eq $current) { '*' } else { ' ' }
        # A user-authored style with a malformed or unreadable scheme.json used
        # to throw here, mid-loop -- so `tstyles list` printed a raw .NET
        # exception and then stopped, hiding every style after it. One bad
        # folder should cost its own row, not the listing.
        $swatch = ''
        try {
            # Read-StyleJson, the reader every apply refuses with, so the
            # listing and the apply agree about which styles can be read.
            $scheme = Read-StyleJson -StyleDir $s.FullName -FileName 'scheme.json'
            # Through the note-aware reader: a scheme this tool can read no
            # colour out of prints a reason, not an empty column.
            $swatch = Get-SchemeSwatchOrNote -Scheme $scheme
        } catch {
            $swatch = Get-UnreadableSchemeSwatch
        }
        $themeNote = ''
        try { [void](Read-StyleJson -StyleDir $s.FullName -FileName 'theme.json') } catch {
            $themeNote = '  ' + (Get-UnreadableThemeNote)
        }
        # Which styles are YOURS. Deliberately trailing text rather than a
        # column: the picker draws rows at the same width and its viewport
        # budget is already 23 rows in a 24-row window.
        #
        # An 'unknown' origin gets no badge at all -- on an install with no
        # readable .installed-files the tool cannot prove who owns a style, and
        # claiming it is yours is the error that would offer to delete the
        # bundled set. Degrades to no badge on any failure, like the swatch above.
        $badge = ''
        try {
            switch (Get-StyleOrigin -Name $s.Name -StyleDir $s.FullName -Claim $claim `
                        -RootsAreOne $rootsAreOne -StyleHash $styleHash) {
                'yours'  { $badge = "  $hintEsc" + "yours$([char]27)[0m"; $anyYours = $true }
                'shadow' { $badge = "  $hintEsc" + "yours (shadows bundled)$([char]27)[0m"; $anyYours = $true }
            }
        } catch { }
        # What the style IS, from the same meta.json the picker reads. The
        # listing knew a style's name, its colours and whether it was yours --
        # everything except the one thing a reader is actually choosing between.
        # 2 indent + marker + space + 16-wide name column + 2 gap, then whatever
        # the swatch and badge actually occupy. Measured, not assumed: both are
        # mostly SGR bytes that take no columns, and the swatch degrades to a
        # written note on a scheme this tool cannot read.
        $rowUsed = 22 + (Get-VisibleLength $swatch) + (Get-VisibleLength $themeNote) + (Get-VisibleLength $badge)
        $desc = Get-ListRowDescription -Width $listWidth -Used $rowUsed `
                    -Description (Get-StyleMeta -StyleDir $s.FullName).Description -HintEscape $hintEsc
        Write-Host ("  {0} {1,-16}  {2}{3}{4}{5}" -f $marker, $s.Name, $swatch, $themeNote, $badge, $desc)
    }
    Write-Host ""
    if ($current) {
        Write-Host "$hintEsc  (* = currently active)$([char]27)[0m"
    } else {
        Write-Host "$hintEsc  (no bundled style currently active)$([char]27)[0m"
    }
    if ($anyYours) {
        Write-Host "$hintEsc  (yours = you made it; delete one with: tstyles delete <name>)$([char]27)[0m"
    }
    Write-Host ""
}

function Show-CurrentStyle {
    # `tstyles current` -- print the active style name. Interactive callers
    # see name + swatch (visual self-check); piped/redirected callers get
    # just the name on stdout, preserving scriptability for `tstyles current
    # | grep ...` etc.
    param(
        # A parameter for the reason Apply-StyleNonWT has the same one: the .NET
        # static cannot be mocked, and every CI leg runs redirected -- so the
        # swatch arm below, the only one that opens scheme.json, was never
        # executed by any test on any leg. That is precisely where an unguarded
        # ConvertFrom-Json sat throwing a raw .NET exception out of a read-only
        # command, invisible to a suite that could only ever take the other
        # branch.
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )
    # The same answer, so the notice and the name agree about who is reading.
    Show-UpdateNoticeIfAvailable -OutputRedirected:$OutputRedirected
    $current = Get-CurrentStyleName
    if ($current) {
        if ($OutputRedirected) {
            Write-Output $current
        } else {
            $styleDir = Get-StyleDir -StyleName $current
            $schemePath = if ($styleDir) { Join-Path $styleDir 'scheme.json' } else { $null }
            $swatch = $null
            if ($schemePath -and (Test-Path -LiteralPath $schemePath)) {
                # The same guard Show-StyleList has twenty lines up, for the same
                # three statements. Without it a malformed scheme.json threw a
                # raw System.ArgumentException ("Conversion from JSON failed...")
                # out of a read-only command -- and only at a real console, the
                # branch that draws the swatch, so every redirected run (all of
                # CI) took the Write-Output path and never touched the file.
                # Two implementations of one rule, and this was the half that
                # never learned it. Both halves now read the same three lines,
                # note-aware reader included, so neither can drift again.
                try {
                    $scheme = Read-StyleJson -StyleDir $styleDir -FileName 'scheme.json'
                    $swatch = Get-SchemeSwatchOrNote -Scheme $scheme
                } catch { $swatch = Get-UnreadableSchemeSwatch }
            }
            # The scene, on the row a person reads ("fx (night, rain)"). The
            # redirected branch above stays the bare name: a script compares it
            # to a style name.
            $shown = Get-StyleAppliedLabel -StyleName $current
            if ($swatch) {
                Write-Host ("{0,-16}  {1}" -f $shown, $swatch)
            } else {
                # No scheme.json at all: the name still answers the question the
                # command was asked, and there is nothing to say about a file
                # that is not there.
                Write-Host $shown
            }
        }
    } elseif (-not $OutputRedirected) {
        Write-Host "$(Get-HintEscape)(no bundled style currently active)$([char]27)[0m"
    }
    # Captured with no style active: nothing at all. Empty output is the answer
    # a script reads (`[ -n "$(tstyles current)" ]`), and Write-Host is not a
    # way around stdout there: a captured pwsh writes it to stdout like any line.
}

function Invoke-RandomStyle {
    # `tstyles random` -- pick a random bundled style and apply it.
    # Excludes the currently active one so it actually changes.
    #
    # Takes the same apply flags as `tstyles <name>` and forwards them. It used
    # to call Apply-StyleDirect with only the style name, so `tstyles random
    # -KeepPrompt` replaced the prompt it promised to keep, `-Target` applied to
    # the wrong Windows Terminal profile, and `-NewWindow` did nothing.
    #
    # -BackgroundImage was missed by that fix and stayed dropped a while longer:
    # three of the four flags were forwarded and the comment above said all of
    # them were. It needs its own -Provided flag because "" is meaningful --
    # the documented way to apply a style with NO background image -- so the
    # switch cannot be inferred from the value being empty.
    param(
        [string]$Target,
        [string]$BackgroundImage,
        [bool]$BackgroundImageProvided,
        [switch]$KeepPrompt,
        [switch]$NewWindow
    )
    Show-UpdateNoticeIfAvailable
    $current = Get-CurrentStyleName
    # Never a style the apply would refuse: rolling one turned the dice into an
    # error message.
    $candidates = @(Get-AvailableStyles | Where-Object {
        $_.Name -ne $current -and -not (Get-StyleUnreadableFile -StyleDir $_.FullName) })
    if (-not $candidates) {
        Write-Host "No other styles to switch to." -ForegroundColor Yellow
        return
    }
    $pick = $candidates | Get-Random
    Write-Host ""
    Write-Host "Rolling the dice... -> " -NoNewline
    Write-Host $pick.Name -ForegroundColor Cyan
    Apply-StyleDirect -StyleName $pick.Name -Target $Target `
        -BackgroundImage $BackgroundImage -BackgroundImageProvided $BackgroundImageProvided `
        -KeepPrompt:$KeepPrompt -NewWindow:$NewWindow
}



function Invoke-AppleTerminalScript {
    <#
    .SYNOPSIS
    Run one AppleScript against Terminal.app. The single seam for all of them.

    .DESCRIPTION
    Every osascript call in this module goes through here so a test can mock it
    without driving the Terminal.app of whoever is running the suite -- opening
    windows on their screen, or deleting settings sets they own.

    AppleScript rather than writing ~/Library/Preferences/com.apple.Terminal.plist:
    Terminal.app holds its preferences in memory and rewrites that file when it
    quits, so an external write is silently reverted. Going through the app is
    the only way to change its settings while it is running.

    -Language JavaScript runs it as JXA, for an answer that has to come back as
    JSON: AppleScript joins a list with ', ', which a name can contain.

    Returns the trimmed stdout, or $null if osascript is absent or errored.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Script,
        [ValidateSet('AppleScript', 'JavaScript')][string]$Language = 'AppleScript'
    )

    if ((Get-TStylesPlatform) -ne 'MacOS') { return $null }
    if (-not (Get-Command osascript -ErrorAction SilentlyContinue)) { return $null }
    try {
        if ($Language -eq 'JavaScript') {
            $out = & osascript -l JavaScript -e $Script 2>$null
        } else {
            $out = & osascript -e $Script 2>$null
        }
        if ($LASTEXITCODE -ne 0) { return $null }
        return ($out -join "`n").Trim()
    } catch { return $null }
}

function ConvertTo-AppleScriptString {
    # A double-quoted AppleScript literal. Style names are validated upstream,
    # but a settings-set name read back from Terminal.app is not ours to trust.
    # String.Replace, not -replace: a replacement string is literal except for
    # `$`, so -replace '\\', '\\\\' wrote four backslashes for one (see
    # ConvertTo-WezTermLuaString). Backslashes first, so the quote's own
    # escape is not doubled.
    param([AllowEmptyString()][AllowNull()][string]$Value)
    '"' + "$Value".Replace('\', '\\').Replace('"', '\"') + '"'
}

function Get-AppleTerminalSettingsSetName {
    <#
    .SYNOPSIS
    The profiles Terminal.app currently has. Read-only.

    .DESCRIPTION
    Outputs nothing when Terminal.app cannot be asked -- not $null, which @()
    counts as one name -- and that is the safe direction: Open-AppleTerminalProfile
    then falls back to `open`, the behaviour that shipped before this, and
    Remove-AppleTerminalSettingsSet confirms nothing.

    The names exactly as Terminal.app holds them, asked through JXA as JSON.
    AppleScript joins them with ', ', so a name holding a comma came back as
    two and one with an edge space came back trimmed. Each name is sent
    prefixed with '=' and the prefix stripped here: pwsh 7's ConvertFrom-Json
    turns a string that looks like a date into a [DateTime], and an answer with
    any element that is not such a string is no answer.
    #>
    [CmdletBinding()]
    param()
    $out = Invoke-AppleTerminalScript -Language JavaScript `
        "JSON.stringify(Application('Terminal').settingsSets.name().map(function (n) { return '=' + n }))"
    if (-not $out) { return }
    try { $parsed = ConvertFrom-Json -InputObject $out } catch { return }
    $names = @()
    foreach ($n in @($parsed)) {
        if (-not ($n -is [string]) -or -not $n.StartsWith('=')) { return }
        $names += $n.Substring(1)
    }
    foreach ($n in $names) { $n }
}

function Get-AppleTerminalSettingsSetUse {
    <#
    .SYNOPSIS
    What Terminal.app is using one profile for: @{ Answered; Default; Startup;
    Tabs }. Read-only.

    .DESCRIPTION
    Asked before TerminalStyles deletes a profile of its own. Terminal 2.15's
    delete (-[TTProfileManager setProfiles:], read from its binary, never
    driven live) makes the first profile in its list the default if the
    deleted one was the default, moves the startup profile to the default if
    the deleted one was the startup profile, and switches every tab on it to
    the default -- silently.

    Compared by id: `settings set "<name>"` resolves here exactly as the delete
    resolves it, so the answer is about the profile the delete would remove.
    Answered is $false for no answer, an error, or one that cannot be read
    (such as a mock's 'ok'); a caller treats that as "in use", the direction
    that deletes nothing. A window whose tabs cannot be listed is skipped
    rather than failing the whole question.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    $query = @"
tell application "Terminal"
    set p to id of settings set $(ConvertTo-AppleScriptString $Name)
    set d to false
    set s to false
    try
        set d to (id of default settings) is p
    end try
    try
        set s to (id of startup settings) is p
    end try
    set n to 0
    repeat with w in windows
        try
            repeat with t in tabs of w
                if (id of current settings of t) is p then set n to n + 1
            end repeat
        end try
    end repeat
    return "use:" & d & "," & s & "," & n
end tell
"@
    $m = [regex]::Match("$(Invoke-AppleTerminalScript $query)", '^use:(?<d>true|false),(?<s>true|false),(?<n>\d{1,6})$')
    if (-not $m.Success) {
        return [pscustomobject]@{ Answered = $false; Default = $false; Startup = $false; Tabs = 0 }
    }
    return [pscustomobject]@{
        Answered = $true
        Default  = ($m.Groups['d'].Value -eq 'true')
        Startup  = ($m.Groups['s'].Value -eq 'true')
        Tabs     = [int]$m.Groups['n'].Value
    }
}

function Get-AppleTerminalImportRecordPath {
    # Not .appleterminal-imported.json: 0.8.24-0.9.2 wrote that after every
    # import, including ones Terminal.app filed under a numbered name, so its
    # entries can claim a profile TerminalStyles never created, and nothing in
    # them tells a claim from a real import. It is left on disk and never read.
    #
    # -Copies: the numbered copies Open-AppleTerminalProfile saw Terminal.app
    # make beside a name it could not take. A file of its own, so the reuse and
    # replace logic, which reads only the import record, never sees a copy.
    param([switch]$Copies)
    if ($Copies) { return (Join-Path $script:TStylesDataRoot '.appleterminal-copies.json') }
    Join-Path $script:TStylesDataRoot '.appleterminal-owned.json'
}

function Get-AppleTerminalImportRecord {
    <#
    .SYNOPSIS
    Which .terminal profiles this tool imported into Terminal.app, and as what.

    .DESCRIPTION
    An ownership record, the same idea as .installed-files: without one there is
    no way to tell a settings set TerminalStyles created from one the user made
    and happened to name after a style, and deleting the wrong one is not
    recoverable. Open-AppleTerminalProfile deletes only a name that appears
    here, and only while Terminal.app says it is not the default or startup
    profile (Get-AppleTerminalSettingsSetUse); it writes one only when the
    import is known to have landed under it. Records from 0.8.24-0.9.2 were not
    written that way, so they live in another file and are not read.

    -Copies reads the record of numbered copies Open-AppleTerminalProfile saw
    Terminal.app make beside a name it could not take; those are the only
    profiles `tstyles profiles -Clean` deletes. Keys of a hashtable ignore
    case, so an exact lookup uses .Keys -ccontains.

    Maps settings-set name -> the SHA256 of the .terminal file that produced it,
    so a stale import is detectable.
    #>
    [CmdletBinding()]
    param([switch]$Copies)
    $p = Get-AppleTerminalImportRecordPath -Copies:$Copies
    if (-not (Test-Path -LiteralPath $p)) { return @{} }
    try {
        $raw = [System.IO.File]::ReadAllText($p, [System.Text.UTF8Encoding]::new($false))
        $o = $raw | ConvertFrom-Json
        $h = @{}
        foreach ($prop in $o.PSObject.Properties) { $h[$prop.Name] = "$($prop.Value)" }
        return $h
    } catch { return @{} }
}

function Set-AppleTerminalImportRecord {
    # -Copies writes the record of numbered copies; -Remove drops a name.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Hash,
        [switch]$Copies,
        [switch]$Remove
    )
    $r = Get-AppleTerminalImportRecord -Copies:$Copies
    if ($Remove) {
        foreach ($k in @($r.Keys)) { if ($k -ceq $Name) { $r.Remove($k) } }
    } else {
        $r[$Name] = $Hash
    }
    try {
        $json = ([pscustomobject]$r | ConvertTo-Json -Depth 3)
        [System.IO.File]::WriteAllText((Get-AppleTerminalImportRecordPath -Copies:$Copies), $json,
            [System.Text.UTF8Encoding]::new($false))
    } catch { }
}

function Sync-AppleTerminalRecord {
    # Forget a recorded import or copy Terminal.app no longer lists (compared
    # exactly), so a profile that later takes the name is not claimed: the user
    # deletes TerminalStyles' 'eva' and makes their own, and the import record
    # still said 'eva' was ours, to reuse and, once the style changed, to
    # delete. Only as good as the reads: a name the user re-creates before any
    # command has listed the profiles again still looks like ours. Nothing
    # without an answer, which proves nothing. Dropping an entry errs safe: a
    # profile with no record is never reused or deleted.
    [CmdletBinding()]
    param([AllowEmptyCollection()][string[]]$Installed)
    if (@($Installed).Count -eq 0) { return }
    foreach ($copies in $false, $true) {
        $r = Get-AppleTerminalImportRecord -Copies:$copies
        foreach ($k in @($r.Keys)) {
            if (@($Installed) -cnotcontains $k) { Set-AppleTerminalImportRecord -Copies:$copies -Name $k -Remove }
        }
    }
}

function Register-AppleTerminalImportCopy {
    # After an `open` that could not land on -Name: read the list again (up to
    # three times, the import is asynchronous) and record the one new
    # '<Name> <n>' Terminal.app filed it under. Anything else -- no new
    # profile, two, another shape, no answer -- records nothing. The name is
    # never predicted from the list before: a predicted name that never lands
    # would claim the user's next Duplicate Profile copy.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Hash,
        [AllowEmptyCollection()][string[]]$Before
    )
    if (@($Before).Count -eq 0) { return }
    $new = @()
    for ($i = 0; $i -lt 3; $i++) {
        if ($i -gt 0) { Start-Sleep -Milliseconds 200 }
        $after = @(Get-AppleTerminalSettingsSetName)
        if ($after.Count -eq 0) { continue }
        $new = @($after | Where-Object { @($Before) -cnotcontains $_ })
        if ($new.Count -gt 0) { break }
    }
    if ($new.Count -ne 1) { return }
    if (-not [regex]::IsMatch($new[0], '^' + [regex]::Escape($Name) + ' \d+$')) { return }
    Set-AppleTerminalImportRecord -Copies -Name $new[0] -Hash $Hash
}

function Get-AppleTerminalProfileHash {
    param([Parameter(Mandatory)][string]$Path)
    try { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
    catch { $null }
}

function Remove-AppleTerminalSettingsSet {
    <#
    .SYNOPSIS
    Delete one Terminal.app profile. Returns $true only when Terminal.app, asked
    afterwards, answers with a list that does not include it.

    .DESCRIPTION
    An empty list is what Get-AppleTerminalSettingsSetName returns when
    Terminal.app could not be asked, so it proves nothing -- the delete may or
    may not have gone through. It used to count as gone (`'eva 1' -notin @()` is
    $true), so `tstyles profiles -Clean` printed 'Removed' for a delete nobody
    saw. Open-AppleTerminalProfile now records a re-import only when this
    returns $true, and on that reading would record one Terminal.app may have
    filed under a numbered name.

    It deletes whatever it is given. A caller must ask
    Get-AppleTerminalSettingsSetUse first: Terminal.app moves the default and
    startup profile, and every tab, off a profile it deletes.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    Invoke-AppleTerminalScript ("tell application `"Terminal`" to delete settings set {0}" -f
        (ConvertTo-AppleScriptString $Name)) | Out-Null
    $after = @(Get-AppleTerminalSettingsSetName)
    return ($after.Count -gt 0 -and $after -cnotcontains $Name)
}

function Open-AppleTerminalProfile {
    <#
    .SYNOPSIS
    Open a new Terminal.app window carrying this style's profile.

    .DESCRIPTION
    This was `& open $Path`, and `open` on a .terminal file does not update a
    profile of the same name -- it imports a SECOND one. Terminal.app resolves
    the collision by appending a number, so every `tstyles <style> -NewWindow`
    added another permanent entry to the user's profile list: eva, eva 1, eva 2,
    eva 3. Nothing deduplicated, nothing updated in place, and `tstyles
    uninstall` does not remove them either -- it promises not to touch
    Terminal.app's settings at all. Found with nine of them on one machine.

    So: import once, then reuse. The four cases are

      * not installed            -> `open` the file, and record what we imported
      * installed, ours, current -> open a window on the EXISTING settings set,
                                    which is what stops the accumulation
      * installed, ours, stale   -> delete ours and re-import, so a re-tuned
                                    style does not open a window in its old
                                    colours -- and say so
      * installed, ours, stale,  -> open a window on it as it is, and say why
        default or startup          (no answer from Terminal.app counts too)
      * installed, not ours      -> `open` it anyway, and record nothing

    Why the default/startup case: Terminal 2.15's delete makes the first
    profile in its list the default, moves the startup profile to the default
    and switches every tab on the deleted profile to the default, and the
    README invites making this profile the default. Through 0.9.3 the stale
    branch never asked. Open tabs alone do not keep it: they switch to the
    default and lose nothing, and the window this run would open on a kept
    profile would keep it forever.

    The stale branch is why the import record exists. Reusing an installed
    profile unconditionally would trade a duplicate for something worse -- a
    window showing settings the style no longer has -- and deleting without a
    record could take a profile the USER made and named after a style.

    The record is written only where the import is certain to land on $Name:
    the name was free, or this function deleted its own copy and Terminal.app,
    asked again, no longer lists it. Terminal.app files an import under the
    file's name and numbers it when that name is taken, so anywhere else the
    import is 'eva 1' -- and a record saying 'eva' would make whatever holds
    that name ours: reused on the next run, deleted on the first run after the
    style changes. Through 0.9.2 the record was written after every `open`,
    which did exactly that to a user's own 'eva', to imports made before the
    record existed, and to a profile opened from Finder. For the same reason a
    -Name that is not the base name of -Path is never recorded.

    Where the import cannot land on -Name, the list is read again after it,
    and the one new '<Name> <n>' that appeared is recorded as a copy
    (Register-AppleTerminalImportCopy) -- the only profiles `tstyles profiles
    -Clean` deletes. Terminal.app's Duplicate Profile names a copy the user
    makes the same way, so the name alone proves nothing.

    Falls back to `open` whenever Terminal.app cannot be asked, so nothing here
    can make the feature worse than it was.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [string]$Name)

    if (-not $Name) { & open $Path; return }

    $installed = @(Get-AppleTerminalSettingsSetName)
    if ($installed.Count -eq 0) { & open $Path; return }
    Sync-AppleTerminalRecord -Installed $installed
    $before = $installed

    $hash   = Get-AppleTerminalProfileHash -Path $Path
    $record = Get-AppleTerminalImportRecord

    # Whether the `open` below files the import under $Name, and so whether the
    # record may say it did. -in ignores case; whether Terminal.app does is not
    # known, and ignoring it errs toward "taken", which records nothing.
    $landsOnName = $Name -notin $installed
    # Whether a record of $Name could be true at all. Terminal.app names an
    # import after its file, so no other -Name is what it lands on; and for a
    # name the lister cannot return intact, "not in the list" above means
    # unseen, not free.
    $recordable = ($Name -ceq [System.IO.Path]::GetFileNameWithoutExtension($Path))

    if (-not $landsOnName) {
        # Exactly: the record's keys and -in both ignore case, and a user's
        # own 'Eva' beside our 'eva' is not ours.
        $exact   = @($installed) -ccontains $Name
        $variant = @($installed | Where-Object { $_ -ieq $Name -and $_ -cne $Name })
        $held    = if ($exact) { $Name } else { @($installed | Where-Object { $_ -ieq $Name })[0] }
        $ours    = $exact -and (@($record.Keys) -ccontains $Name)
        $current = $ours -and $hash -and $record[$Name] -ceq $hash

        $windowOnIt = @"
tell application "Terminal"
    set t to do script ""
    set current settings of t to settings set $(ConvertTo-AppleScriptString $Name)
end tell
"@
        $use = $null
        $kept = $false
        # A case-variant beside it: whether Terminal.app's delete by name tells
        # the two apart is not known, so neither is deleted (as -Clean keeps
        # such a copy).
        $twinned = $ours -and -not $current -and $variant.Count -gt 0
        if ($ours -and -not $current -and -not $twinned) {
            $use  = Get-AppleTerminalSettingsSetUse -Name $Name
            $kept = (-not $use.Answered) -or $use.Default -or $use.Startup
        }

        if ($current -or $kept) {
            if ($null -ne (Invoke-AppleTerminalScript $windowOnIt)) {
                # Said only once the window is open on it: the note says so.
                if ($kept) { Show-AppleTerminalProfileKept -Name $held -Use $use }
                return
            }
            # Terminal.app refused; fall through to the import path rather than
            # leaving the user with no window at all. The name is still taken,
            # so nothing is recorded: the record holds this hash, or, for a
            # kept profile, the old one, so the next run asks again.
            if ($kept) {
                Write-Host ("  Terminal.app did not open a window on its '{0}' profile, so the updated" -f $held) -ForegroundColor Yellow
                Write-Host "  style was opened beside it as a numbered copy; tstyles profiles -Clean" -ForegroundColor Yellow
                Write-Host "  removes the numbered copies TerminalStyles has a record of making." -ForegroundColor Yellow
            }
        } elseif ($twinned) {
            Write-Host ("  Terminal.app has '{0}' beside TerminalStyles' out-of-date '{1}' profile, and a" -f $variant[0], $held) -ForegroundColor Yellow
            Write-Host "  delete by name may not tell them apart, so neither was deleted and the" -ForegroundColor Yellow
            Write-Host "  updated style may be added beside them as a numbered copy. Rename one of" -ForegroundColor Yellow
            Write-Host "  them in Terminal's Settings > Profiles." -ForegroundColor Yellow
        } elseif ($ours) {
            # Ours, out of date, and not the default or startup profile.
            # Deleting it frees the name so the re-import lands on it -- but
            # only once Terminal.app confirms the delete. Otherwise the import
            # is numbered and the record keeps the OLD hash, so the next run
            # finds this copy stale again rather than reusing it in colours the
            # style no longer has.
            $landsOnName = Remove-AppleTerminalSettingsSet -Name $Name
            # The delete may have gone through unseen: what the copy is
            # compared against is the list as it is now.
            if (-not $landsOnName) { $before = @(Get-AppleTerminalSettingsSetName) }
            if ($landsOnName) {
                Write-Host ("  Terminal.app's '{0}' profile was older than the style, so it was deleted" -f $held) -ForegroundColor DarkGray
                Write-Host "  so the updated style could be imported in its place. Anything you changed" -ForegroundColor DarkGray
                Write-Host "  in it in Terminal's Settings did not carry over." -ForegroundColor DarkGray
                if ($use -and $use.Tabs -gt 0) {
                    $tabWord = if ($use.Tabs -eq 1) { 'open tab' } else { 'open tabs' }
                    Write-Host ("  The {0} {1} on it switched to Terminal.app's default profile." -f $use.Tabs, $tabWord) -ForegroundColor DarkGray
                }
            } else {
                Write-Host "  Terminal.app did not confirm that it deleted TerminalStyles' out-of-date" -ForegroundColor Yellow
                Write-Host ("  '{0}' profile, so the updated style may be added beside it as a numbered" -f $held) -ForegroundColor Yellow
                Write-Host ("  copy. If '{0}' is still in Terminal's Settings > Profiles, delete it there;" -f $held) -ForegroundColor Yellow
                Write-Host "  the next -NewWindow then imports the style under that name and reuses it" -ForegroundColor Yellow
                Write-Host "  after that, and tstyles profiles -Clean removes the numbered copies" -ForegroundColor Yellow
                Write-Host "  TerminalStyles has a record of making." -ForegroundColor Yellow
            }
        } else {
            # Not ours: left alone, and nothing is recorded. Terminal.app will
            # not overwrite it, so the import lands under a numbered name if
            # anywhere new; recording $Name would make this profile ours to
            # reuse and, once the style changes, to delete.
            Write-Host ("  Terminal.app already has a profile named '{0}' that TerminalStyles cannot" -f $held) -ForegroundColor DarkGray
            Write-Host "  prove it imported -- imports made before 0.9.3 included, as their record is" -ForegroundColor DarkGray
            Write-Host "  no longer trusted -- so it is left alone, and the style may be added beside" -ForegroundColor DarkGray
            Write-Host ("  it as a numbered copy. Rename or delete that '{0}' in Terminal's Settings >" -f $held) -ForegroundColor DarkGray
            Write-Host "  Profiles and the next -NewWindow imports the style under its own name and" -ForegroundColor DarkGray
            Write-Host "  reuses it after that; tstyles profiles -Clean removes the numbered copies" -ForegroundColor DarkGray
            Write-Host "  TerminalStyles has a record of making." -ForegroundColor DarkGray
        }
    }

    & open $Path
    if ($hash -and $recordable) {
        if ($landsOnName) {
            Set-AppleTerminalImportRecord -Name $Name -Hash $hash
        } else {
            Register-AppleTerminalImportCopy -Name $Name -Hash $hash -Before $before
        }
    }
}

function Show-AppleTerminalProfileKept {
    # Why -NewWindow opened its out-of-date profile instead of replacing it,
    # naming only the roles Terminal.app reported and the steps for those.
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Use
    )
    Write-Host ""
    if (-not $Use.Answered) {
        Write-Host ("  Terminal.app did not say whether its '{0}' profile is your default or startup" -f $Name) -ForegroundColor Yellow
        Write-Host "  profile, so it was left as it is rather than deleted to import the updated" -ForegroundColor Yellow
        Write-Host "  style. The new window opens on it as it is; the next -NewWindow asks again." -ForegroundColor Yellow
        return
    }
    $roles = @()
    $steps = @()
    if ($Use.Default) {
        $roles += 'your default profile'
        $steps += "make another profile the default in Terminal's Settings > Profiles"
    }
    if ($Use.Startup) {
        $roles += 'your startup profile'
        $steps += "choose another profile under 'On startup, open' in Settings > General"
    }
    Write-Host ("  Terminal.app is using its '{0}' profile as {1}, so it was left as it is:" -f $Name, ($roles -join ' and ')) -ForegroundColor Yellow
    Write-Host "  deleting it to import the updated style would make Terminal.app put another" -ForegroundColor Yellow
    Write-Host "  profile in its place there. The new window opens on it as it is, without the" -ForegroundColor Yellow
    Write-Host ("  style's changes. To have it replaced, {0}; the next -NewWindow" -f ($steps -join ', and ')) -ForegroundColor Yellow
    Write-Host "  then replaces it, and anything you changed in it goes with it." -ForegroundColor Yellow
}

function Show-MissingBackgroundForNewWindow {
    # What `-NewWindow` says when there is no image to put in the window.
    #
    # Three sentences, because Get-StyleBackgroundAbsence gives three answers and
    # they are not interchangeable: "this style has none" is a settled fact and
    # ends the matter, "the download did not go through" is temporary and worth
    # retrying, and "no marker" means the cache could not even be written, which
    # is the user's disk rather than their network. Collapsing them into one
    # blanket line would be the boolean this project has already been burned by
    # -- see Unregister-ShellLoader's statuses.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir
    )
    Write-Host ""
    switch (Get-StyleBackgroundAbsence -StyleDir $StyleDir) {
        'absent' {
            Write-Host ("  '{0}' ships no background image, so no new window was opened --" -f $StyleName) -ForegroundColor DarkGray
            Write-Host "  it would look exactly like this one." -ForegroundColor DarkGray
        }
        'unreachable' {
            Write-Host ("  Could not download '{0}'s background image, so no new window was" -f $StyleName) -ForegroundColor Yellow
            Write-Host "  opened. The colors and prompt were still applied. Once you are back" -ForegroundColor Yellow
            Write-Host "  online, run it again:" -ForegroundColor Yellow
            Write-Host ("    tstyles {0} -NewWindow" -f $StyleName) -ForegroundColor Cyan
        }
        default {
            Write-Host ("  Could not resolve '{0}'s background image, so no new window was" -f $StyleName) -ForegroundColor Yellow
            # The base's cache, for a tuned style: that is where the answer was looked for.
            Write-Host ("  opened. Nothing was cached under {0}." -f
                        (Get-StyleBackgroundCacheDir -StyleDir $StyleDir)) -ForegroundColor Yellow
        }
    }
}

function Write-HostRecord {
    # Print Write-Host lines captured with 6>&1, in their colours, so a caller
    # that clears the screen after the work can show what the work said below
    # the clear. The picker runs Publish-StyleBackgroundProfile before its
    # Clear-Host, which also clears scrollback, so every -NewWindow note was
    # erased before it could be read. An unset colour is captured as -1.
    param([AllowEmptyCollection()][AllowNull()][object[]]$Record)
    foreach ($r in @($Record)) {
        if ($r -isnot [System.Management.Automation.InformationRecord]) { continue }
        $m = $r.MessageData
        if ($m -isnot [System.Management.Automation.HostInformationMessage]) { Write-Host "$m"; continue }
        $a = @{ Object = $m.Message; NoNewline = [bool]$m.NoNewLine }
        if ($null -ne $m.ForegroundColor -and [int]$m.ForegroundColor -ge 0) { $a.ForegroundColor = $m.ForegroundColor }
        if ($null -ne $m.BackgroundColor -and [int]$m.BackgroundColor -ge 0) { $a.BackgroundColor = $m.BackgroundColor }
        Write-Host @a
    }
}

function Publish-StyleBackgroundProfile {
    <#
    .SYNOPSIS
    Write the Terminal.app profile that carries a style's background image, and
    either open it or say how to.

    .DESCRIPTION
    Extracted from Apply-StyleNonWT because the picker needs the identical thing
    and did not have it: on Terminal.app, `tstyles` + Enter applied colors and
    prompt, printed "Style applied: eva", and stopped -- no profile written, no
    mention that the style ships a background, no hint. `tstyles eva` on the same
    terminal wrote the profile and told the user how to see it, and `tstyles
    -NewWindow` was accepted in silence and did nothing at all.

    A background image cannot be pushed into the current window -- only a profile
    carries one, and a profile only applies to a NEW window. So the profile is
    written either way and opened only when asked: silently spawning a window on
    every apply would be a worse surprise than not showing the image.

    -NewWindow is the one argument here that names an ACTION rather than a
    preference, so every path that does not open a window owes the user a
    sentence. Two of them did not have one: no image to put in the window, and a
    profile that could not be written. Both returned $null in silence on a
    terminal whose BackgroundImage capability suppresses the apply's "can't show"
    notice, so the command printed "Style applied" and nothing else at all.

    .OUTPUTS
    The profile path, or $null where there is nothing to write (any terminal but
    Terminal.app, or a style with no background).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)][AllowNull()]$Scheme,
        [Parameter(Mandatory)][string]$Kind,
        [switch]$NewWindow
    )

    $caps = Get-TerminalCapability -Kind $Kind
    if (-not ($caps.BackgroundImage -and $Kind -eq 'AppleTerminal')) { return $null }

    $bundledBg = Get-StyleBundledBackground -StyleDir $StyleDir
    if (-not $bundledBg) {
        # -NewWindow is an ACTION the user asked for, and this returned $null
        # having performed none of it and said nothing. Nothing else covered for
        # it: the "can't show: background image" notice is gated on
        # -not $caps.BackgroundImage, and Terminal.app is the one terminal that
        # claims BackgroundImage -- so on precisely this path the notice is
        # suppressed by design. The apply's own lines still printed, which is why
        # it read as a working command that opened no window.
        #
        # Without -NewWindow the silence is right: nothing was asked for, and a
        # style with no image has nothing to announce.
        if ($NewWindow) { Show-MissingBackgroundForNewWindow -StyleName $StyleName -StyleDir $StyleDir }
        return $null
    }

    $profilePath = New-AppleTerminalProfile -StyleName $StyleName -Scheme $Scheme -BackgroundImage $bundledBg
    if (-not $profilePath) {
        # The same promise, one line further down, and it was silent in the same
        # way: the image resolved, the profile did not get written, and
        # -NewWindow opened nothing without saying so. The hint path is right to
        # stay quiet here -- a hint pointing at a profile that does not exist is
        # worse than silence -- but an action that did not happen is not a hint.
        if ($NewWindow) {
            Write-Host ""
            Write-Host ("  Could not write the Terminal.app profile that carries {0}'s background," -f $StyleName) -ForegroundColor Yellow
            Write-Host "  so no new window was opened. The colors and prompt were still applied." -ForegroundColor Yellow
        }
        return $null
    }

    # Say the OTHER half of the limit too. This notice exists so a plain result
    # is never a mystery, and it explained only where the image appears -- not
    # that it will not move. Every bundled background is an animated GIF, so
    # "to get it" read as a promise of the GIF; ConvertTo-AppleTerminalBackground
    # then hands Terminal.app the first frame, because a profile pointing at a
    # GIF renders blank with no error. A user who does exactly what this screen
    # tells them still gets a surprise, which is the thing it is here to prevent.
    #
    # Conditional on the source really being a GIF: a style shipping a static
    # PNG loses nothing by animation, and saying so would be its own false claim.
    $isGif = [System.IO.Path]::GetExtension($bundledBg).ToLowerInvariant() -eq '.gif'

    if ($NewWindow) {
        Write-Host ""
        Write-Host "  Opening a new window with the background image..." -ForegroundColor DarkGray
        if ($isGif) {
            Write-Host "  Terminal.app cannot animate, so this is the GIF's first frame." -ForegroundColor DarkGray
        }
        try { Open-AppleTerminalProfile -Path $profilePath -Name $StyleName } catch {
            Write-Host "  Could not open the profile: $_" -ForegroundColor Yellow
        }
    } else {
        Write-Host ""
        Write-Host "  This style ships a background image, which Terminal.app can only show" -ForegroundColor DarkGray
        Write-Host "  in a new window. To get it:" -ForegroundColor DarkGray
        Write-Host "    tstyles $StyleName -NewWindow" -ForegroundColor Cyan
        if ($isGif) {
            Write-Host "  It will be the GIF's first frame, not the animation -- Terminal.app" -ForegroundColor DarkGray
            Write-Host "  renders a still background. Animated backgrounds need Windows Terminal." -ForegroundColor DarkGray
        }
    }
    return $profilePath
}

function Publish-StyleWezTermConfig {
    <#
    .SYNOPSIS
    Write the WezTerm Lua module for this style, and say if it is not wired up.

    .DESCRIPTION
    A sibling of Publish-StyleBackgroundProfile rather than a branch inside it:
    the two terminals share nothing but the moment they run, and the Terminal.app
    path is the one people are using today. Both apply paths call both, and
    tests/WezTerm-Writer.Tests.ps1 asserts that, so the duplication is measured
    rather than trusted.

    Returns the module path when one was written, else $null.

    The notice is the same contract as the Terminal.app -NewWindow hint: a
    capability this terminal reports must never produce a plain result the user
    cannot explain. Here the missing piece is the one line only the user can add,
    since nothing may edit their wezterm.lua -- see the header of lib/wezterm.ps1
    for why appending to a Lua program is not the same as appending to an rc file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)]$Scheme,
        $Theme,
        [Parameter(Mandatory)][string]$Kind,
        [string]$HomeDir,
        # Test seam, as Test-WezTermPerTab's: which wording the notice gets.
        [string]$Platform = (Get-TStylesPlatform),
        # The caller's console check, handed on to the per-tab tag
        # (Invoke-WezTermTabTag), so a caller that pins it pins the tag too.
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )

    if ($Kind -ne 'WezTerm') { return $null }

    $splat = @{}
    if ($PSBoundParameters.ContainsKey('HomeDir')) { $splat.HomeDir = $HomeDir }

    # The animated GIF itself -- the reason this writer exists. Unlike the
    # Terminal.app path there is no still-frame conversion: WezTerm animates it.
    $bg = Get-StyleBundledBackground -StyleDir $StyleDir

    # An explicit apply owns the module from here: a picker's record of a
    # preview goes first, or a preview byte-identical to this apply would let
    # the next recovery, or that picker's Esc, put the old module back over it.
    Remove-FilePreviewRecord -Kind WezTerm -Path (Get-WezTermModulePath @splat)
    # Per tab: the module carries every style's look and this style becomes the
    # default for NEW tabs; this tab is then tagged, and only a tagged tab takes
    # a style's look. Off per-tab, the single-style module as before -- and the
    # marker every new shell reads goes (the zsh/bash loader, and pwsh through
    # Test-WezTermPerTabShell), so a user who removed the wiring line gets
    # their shells' replay of the last-applied palette back.
    $perTab = Test-WezTermPerTab -Kind $Kind @splat
    # The listed spelling for the module's default and this tab's tag: the Lua
    # finds a look by its exact name. Every entry point resolves a typed name
    # before it gets here (Resolve-TypedStyleName); asked again for a door that
    # has not.
    $tabName = $StyleName
    if ($perTab) {
        $tabName = Resolve-TypedStyleName -Name $StyleName
        $status = Write-WezTermTabModule -DefaultStyle $tabName @splat
    } else {
        Remove-Item -LiteralPath (Get-WezTermTabMarkerPath) -Force -ErrorAction SilentlyContinue
        $status = Write-WezTermStyleModule -StyleName $StyleName -Scheme $Scheme -Theme $Theme `
                                           -BackgroundImage $bg @splat
    }
    $path = Get-WezTermModulePath @splat

    if ($status -eq 'failed') {
        Write-Host ""
        Write-Host "  Could not write $path" -ForegroundColor Yellow
        # Per tab, true of both doors: `tstyles <name>` leaves this tab in the
        # new palette, and the picker's confirm puts the tab back to its own
        # style (Get-WezTermPickerCommit). New tabs take the module's default.
        if ($perTab) {
            Write-Host "  This tab keeps the colors it has now, and new tabs and windows will not" -ForegroundColor DarkGray
            Write-Host "  get this style's colors." -ForegroundColor DarkGray
        } else {
            Write-Host "  WezTerm keeps your colors from this session, but a new window will not." -ForegroundColor DarkGray
        }
        return $null
    }

    if (-not (Test-WezTermStyleWired @splat)) {
        Write-Host ""
        Write-Host "  Wrote the WezTerm style to $path" -ForegroundColor DarkGray
        Write-Host "  It does nothing until your wezterm.lua loads it. Add this line," -ForegroundColor DarkGray
        Write-Host "  above the final `"return config`":" -ForegroundColor DarkGray
        Write-Host "    $(Get-WezTermWiringLine)" -ForegroundColor Cyan
        # Windows has no per-tab mode (Test-WezTermPerTab), so wiring there gives
        # the single-style module, which repaints the whole window.
        if ($Platform -eq 'Windows') {
            Write-Host "  Then every style you apply repaints the running window, background" -ForegroundColor DarkGray
        } else {
            Write-Host "  Then each style you apply restyles the tab you run it in, background" -ForegroundColor DarkGray
        }
        Write-Host "  animation included." -ForegroundColor DarkGray
    }
    # After the module, so a tab is never tagged with a style the module does
    # not know yet. A 'failed' write returned above and tags nothing.
    if ($perTab) { Invoke-WezTermTabTag -Value $tabName -OutputRedirected $OutputRedirected | Out-Null }
    return $path
}

function Invoke-WezTermTabTag {
    <#
    .SYNOPSIS
    Tag this WezTerm tab with a style, so the per-tab module restyles it.
    Returns 'painted' | 'noterminal'.

    .DESCRIPTION
    Writes Get-WezTermTagPacket (after Get-OscResetPacket under -WithReset)
    through Write-HostOscPacket. With -OutputRedirected, or when the write
    reached no terminal, nothing was tagged and no record is written: the
    record says what a tab carries, and a tab that was never told carries
    nothing. On 'painted' the tab's record is updated, which is what a later
    process reads back. The unstyled tag is recorded as '', the record's word
    for unstyled that every reader asks about (Get-WezTermTabRecord); recorded
    as the tag, it named no style, and Get-CurrentStyleName fell through to the
    last style applied in any tab.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Value,
        [switch]$WithReset,
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )
    if ($OutputRedirected) { return 'noterminal' }
    $packet = Get-WezTermTagPacket -Value $Value
    if ($WithReset) { $packet = (Get-OscResetPacket) + $packet }
    if (-not (Write-HostOscPacket -Packet $packet)) { return 'noterminal' }
    $recorded = $Value
    if ($Value -ceq $script:WezTermTagUnstyled) { $recorded = '' }
    Set-WezTermTabRecord -Value $recorded | Out-Null
    return 'painted'
}

function Set-CurrentStylePrompt {
    <#
    .SYNOPSIS
    Put a style's prompt in current-style.ps1, or take the previous one out.

    .DESCRIPTION
    The one rule for what current-style.ps1 holds after an apply. Every apply
    path calls it: Apply-StyleDirect, Apply-StyleNonWT, the picker and apply.ps1.

    It ends up holding the style's profile.ps1, or ABSENT -- never stale. Under
    -KeepPrompt, or for a style that ships no profile.ps1, the previous style's
    file is removed: the loader sits at the end of $PROFILE, so a stale file
    loads that style's banner and prompt over Oh My Posh or Starship in every
    new tab, and Get-CurrentStyleName byte-matches it when the record does not settle it. The
    guard belongs on the copy, not around this call -- apply.ps1's inline copy
    put it on the outer `if` and skipped the removal with it.

    The copy is a byte copy, so a BOM or a tuned style's bytes arrive unchanged
    and the byte-compare still matches. It never touches $PROFILE: apply.ps1's
    copy replaced any $PROFILE without the BEGIN marker, and the running
    engine's rather than the target's. current-style.ps1 needs no such choice;
    both engines' loaders read it.

    Returns Status = 'installed', 'removed', 'none' or 'failed', and Reason for
    'failed'. The copy and the removal run with -ErrorAction Stop: under the
    module's Continue preference a failure was a non-terminating error, the
    next line returned 'installed' or 'removed', and Apply-StyleNonWT said
    "only the prompt was applied" over a current-style.ps1 that still held the
    previous style's prompt. Each caller prints Get-CurrentStylePromptFailureNote
    where it will stay on screen; the picker's comes after its Clear-Host.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [switch]$KeepPrompt
    )
    $styleProfile = Join-Path $StyleDir 'profile.ps1'
    $status = 'none'
    try {
        if (-not $KeepPrompt -and (Test-Path -LiteralPath $styleProfile)) {
            $status = 'installed'
            Copy-Item -LiteralPath $styleProfile -Destination $script:TStylesCurrent -Force -ErrorAction Stop
        } elseif (Test-Path -LiteralPath $script:TStylesCurrent) {
            $status = 'removed'
            Remove-Item -LiteralPath $script:TStylesCurrent -Force -ErrorAction Stop
        }
    } catch {
        $verb = if ($status -eq 'installed') { 'replaced' } else { 'removed' }
        return [pscustomobject]@{ Status = 'failed'; Reason = ('could not be {0}: {1}' -f $verb, $_.Exception.Message) }
    }
    # 'none' counts: the file is absent, which is what this style's copy is.
    # Recorded so a refresh can tell "never staged" from "staged as nothing".
    Update-StagedStamp -Group pwsh -StyleName (Split-Path -Leaf $StyleDir) -KeepPrompt:$KeepPrompt
    return [pscustomobject]@{ Status = $status; Reason = $null }
}

function Get-CurrentStylePromptFailureNote {
    # What a 'failed' from Set-CurrentStylePrompt means for the next tab. One
    # wording for every caller, so none of them can claim the prompt changed.
    param([Parameter(Mandatory)][object]$Result)
    if ($Result.Status -ne 'failed') { return $null }
    "  current-style.ps1 $($Result.Reason)`n  New tabs still load the prompt it held before this apply."
}

function Apply-StyleNonWT {
    # Apply a style on a terminal that is not Windows Terminal.
    #
    # There is no Windows Terminal settings.json to merge into (the one
    # settings.json written off it is a VS Code-family editor's, by
    # Publish-StyleVSCodeConfig below), so the work splits in two:
    #   * colors    -- emitted as an OSC packet, which retints the CURRENT tab
    #                  instantly. Recorded in current-style.json so the startup
    #                  block at the bottom of this file can re-emit it into
    #                  every future tab.
    #   * prompt    -- the style's profile.ps1 is copied to current-style.ps1
    #                  and dot-sourced, exactly as on Windows Terminal. That
    #                  file is plain PowerShell + ANSI and is already portable.
    #
    # Fields the host terminal cannot honour (a background image on Terminal.app,
    # a tab accent color anywhere but WT) are reported rather than silently
    # dropped, so the user knows why the style looks plainer than its screenshot.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir,
        [switch]$KeepPrompt,
        # Open a new window carrying the FULL style, background image included.
        # Needed because an image can only reach Terminal.app through a profile,
        # and a profile only takes effect on a new window -- unlike colors,
        # which the OSC packet applies to the window you are already in.
        [switch]$NewWindow,
        # A parameter for the reason Test-InteractiveConsole gives for its three:
        # the .NET statics cannot be mocked, and the arm below that only prints
        # at a REAL console could otherwise be pinned by nothing but an AST
        # assertion -- every CI leg runs redirected, so that arm's wording was
        # never measured anywhere.
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )

    # The capability record is not read here any more: Get-UnsupportedStyleField
    # below asks it about every declared field, and Publish-StyleBackgroundProfile
    # asks it again for the one field it delivers. Keeping a third copy in a
    # local was how the notice ended up deciding for itself which two fields
    # mattered.
    $kind = Get-TerminalKind

    $schemePath = Join-Path $StyleDir 'scheme.json'
    if (-not (Test-Path -LiteralPath $schemePath)) {
        Write-Error "Style '$StyleName' has no scheme.json."
        return
    }
    # Refused before the VS Code consent, the OSC, the record and the staging
    # below: an unguarded parse here printed "Style applied" and recorded a
    # style whose scheme never parsed (pwsh's default preference), or escaped
    # as a raw error naming this module (zsh/bash). Apply-StyleDirect asks the
    # same question; this is for every other caller of this function.
    $unreadable = Get-StyleUnreadableFile -StyleDir $StyleDir
    if ($unreadable) {
        Write-Error $unreadable.Message
        return
    }
    $scheme = Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json'

    # VS Code: ask (once per editor) whether its settings.json may be written,
    # BEFORE anything below reads the capability table. The "can't show"
    # notice is built from it, and has to reflect the answer. After the scheme
    # read, so a style that cannot be applied asks nobody anything.
    if ($kind -eq 'VSCode') { [void](Request-VSCodeWriterConsent) }

    $applied = Invoke-TerminalStyleOscApply -Scheme $scheme -Kind $kind
    Set-CurrentStyleRecord -StyleName $StyleName -Kind $kind

    # Stage the zsh/bash side too. The user's login shell is probably not
    # PowerShell, and the colors belong to the terminal rather than to any one
    # shell -- so a zsh tab opened after this should come up styled as well.
    #
    # The status is captured because it is reported below. Staging is
    # best-effort by design, but it decides what every FUTURE tab looks like,
    # and a silent failure left them all on the previous style while this
    # function printed "Style applied".
    $staged = Set-ShellStyleState -StyleName $StyleName -StyleDir $StyleDir -Scheme $scheme -KeepPrompt:$KeepPrompt

    # Prompt/banner: same contract as the Windows Terminal path
    # (Set-CurrentStylePrompt). Recorded, not assumed: the colour notice below
    # used to end "so only the prompt was applied" unconditionally, and a style
    # that ships no profile.ps1 -- or an apply run with -KeepPrompt -- had no
    # prompt applied either. On that path nothing at all reached the session
    # while the note named the one thing that had supposedly worked.
    $promptResult  = Set-CurrentStylePrompt -StyleDir $StyleDir -KeepPrompt:$KeepPrompt
    $promptApplied = ($promptResult.Status -eq 'installed')

    Write-Host ""
    Write-Host "  Style applied: " -NoNewline
    Write-Host (Get-StyleAppliedLabel -StyleName $StyleName) -ForegroundColor Green
    Write-Host "  Terminal:      " -NoNewline
    Write-Host (Get-TerminalDisplayName -Kind $kind) -ForegroundColor Cyan
    $promptNote = Get-CurrentStylePromptFailureNote -Result $promptResult
    if ($promptNote) { Write-Host ""; Write-Host $promptNote -ForegroundColor Yellow }

    # The same treatment the OSC half below has always had, for the half that
    # decides every tab AFTER this one. Through the shared notice, so the picker
    # cannot end up saying something different about the same failure.
    Show-ShellStagingFailure -Status $staged

    if ($applied -eq 'nocolors') {
        # Not the terminal's doing, and saying it was sent users to check a
        # terminal that was working. Get-SchemeOscPacket reads hex and nothing
        # else, so a scheme whose values are X11 colour words ("black"), an
        # `rgb()` call, or a typo renders to an empty string and no packet is
        # ever sent. Nothing painted, so nothing on screen changed -- including
        # the colours of the style that was there before.
        Write-Host ""
        Write-Host "  Note: this style defines no colors this tool can read, so the terminal" -ForegroundColor Yellow
        Write-Host "  was not asked to change any. Values must be #rgb, #rrggbb or #rrggbbaa." -ForegroundColor Yellow
    } elseif ($applied -ne 'painted') {
        Write-Host ""
        if ($OutputRedirected) {
            # The style IS recorded, and staged when the staging worked -- a new
            # tab will come up in it. What could not happen is repainting THIS
            # session, because its output does not go to a terminal. Say that
            # precisely: the alternative is a user watching an unchanged window
            # after being told the style was applied.
            Write-Host "  Colors were not applied to this session: its output is redirected," -ForegroundColor Yellow
            Write-Host "  so there is no terminal to repaint." -ForegroundColor Yellow
            if ($staged -eq 'ok') {
                # Conditional, because this is the sentence a staging failure
                # falsifies word for word.
                Write-Host "  The style is saved -- open a new tab, or run tstyles directly in your" -ForegroundColor Yellow
                Write-Host "  terminal, to see it." -ForegroundColor Yellow
            }
        } elseif ($promptApplied) {
            Write-Host "  Note: this terminal did not accept live color changes, so only the prompt was applied." -ForegroundColor Yellow
        } else {
            Write-Host "  Note: this terminal did not accept live color changes, and no prompt was" -ForegroundColor Yellow
            Write-Host "  applied, so nothing from this style reached this session." -ForegroundColor Yellow
        }
    }

    # The quieter half of the same collapse: a packet that carried SOME of the
    # scheme is non-empty, so it paints and reports plain success -- while the
    # slots it could not read were simply left out, and OSC only sets what it
    # emits, so those keep the PREVIOUS style's colours. The window is then a
    # blend of two styles with nothing on screen saying so.
    if ($applied -eq 'painted') {
        $dropped = @(Get-SchemeUnreadableSlots -Scheme $scheme)
        if ($dropped.Count -gt 0) {
            $head = if ($dropped.Count -eq 1) { "1 color value in this style is not readable hex and was" }
                    else { "$($dropped.Count) color values in this style are not readable hex and were" }
            $tail = if ($dropped.Count -eq 1) { "That slot keeps the color it already had." }
                    else { "Those slots keep the colors they already had." }
            Write-Host ""
            Write-Host "  Note: $head skipped:" -ForegroundColor Yellow
            Write-Host "  $($dropped -join ', '). $tail" -ForegroundColor Yellow
        }
    }

    # Tell the user which parts of the style this terminal cannot show, once,
    # rather than letting them wonder why it doesn't match the screenshot.
    #
    # Through the shared reader, which asks the capability record about every
    # field the style declares. It used to ask two hardcoded questions here --
    # background image and tab color -- so a Terminal.app apply of `forest`
    # named tab color and stayed silent about the font, cursor shape and padding
    # it had just dropped, all three of them $false in the table for the express
    # purpose of being named here.
    # The same reader as the gate at the top, which has already refused a
    # theme.json that will not parse; the guard stays for one that changed since.
    $theme = $null
    try { $theme = Read-StyleJson -StyleDir $StyleDir -FileName 'theme.json' } catch { $theme = $null }
    Show-UnsupportedStyleField -Kind $kind -Field @(
        Get-UnsupportedStyleField -Theme $theme -StyleDir $StyleDir -Kind $kind)

    Publish-StyleBackgroundProfile -StyleName $StyleName -StyleDir $StyleDir `
        -Scheme $scheme -Kind $kind -NewWindow:$NewWindow | Out-Null
    Publish-StyleWezTermConfig -StyleName $StyleName -StyleDir $StyleDir `
        -Scheme $scheme -Theme $theme -Kind $kind -OutputRedirected $OutputRedirected | Out-Null
    # The fourth writer, called beside the third for the reason the picker's
    # confirm gives: every publisher the direct path calls, the picker calls.
    Show-VSCodeWriteResult -Result (Publish-StyleVSCodeConfig -StyleName $StyleName -StyleDir $StyleDir -Kind $kind)
    Write-Host ""

    # Live reload of the prompt in THIS shell (matches the WT confirm path).
    #
    # Skipped when $TStylesNoAutoLoad is set, which is exactly the "I am not an
    # interactive pwsh session" signal the generated tstyles-cli.ps1 sets. From
    # zsh or bash, `tstyles <style>` runs that shim in a one-shot pwsh process
    # that exits immediately, so reloading the prompt into it accomplishes
    # nothing -- and dot-sourcing the style's profile.ps1 printed its whole
    # ASCII banner. The shell function then re-sources the staged prompt.sh to
    # swap the prompt for real, printing the banner a SECOND time. Two banners
    # per apply, every apply, for every zsh and bash user.
    #
    # The shell's copy is the one to keep: it is the one that actually changes
    # the prompt the user is looking at.
    #
    # Asked through Test-ShouldLiveReloadPrompt rather than inline, because the
    # picker's confirm asks the same question and the two answers diverged: this
    # half honoured the flag and the picker's did not, so the defect this
    # comment describes stayed live on the other door for several releases.
    # Off Windows Terminal this session IS PowerShell, so -IsPwshTarget is $true.
    # Not after a failed replace: the file still holds the previous style's
    # prompt, and loading it here would show that under "Style applied".
    if (Test-ShouldLiveReloadPrompt -IsPwshTarget $true `
            -ProfilePresent ((Test-Path -LiteralPath $script:TStylesCurrent) -and $promptResult.Status -ne 'failed') `
            -AutoLoadSuppressed ([bool]$global:TStylesNoAutoLoad)) {
        . $script:TStylesCurrent
    }
}

function Apply-StyleDirect {
    # Apply a style directly (no picker UI). Used by `tstyles <name>` and
    # `tstyles random`. Mirrors the picker's confirm path -- merge into
    # settings.json, copy profile.ps1 to current-style.ps1, dot-source for
    # live reload.
    #
    # Off Windows Terminal there is no Windows Terminal settings.json to merge
    # into; Apply-StyleNonWT takes over with the OSC + current-style.json path
    # instead, and the one settings.json it writes is a VS Code-family editor's.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [string]$Target,
        [string]$BackgroundImage,
        [bool]$BackgroundImageProvided = $false,
        # Apply the visuals but not the style's prompt/banner: clears
        # current-style.ps1 so the user's own prompt stays in control.
        [switch]$KeepPrompt,
        # Off Windows Terminal: also open a new window carrying the style's
        # background image (see Apply-StyleNonWT).
        [switch]$NewWindow,
        # This apply may ask for the city and ask the weather service. Passed
        # by `tstyles <style>` and by nothing else: random, the tuner's save,
        # a restore and the picker never prompt and never reach the network.
        [switch]$Weather
    )

    $styleDir = Get-StyleDir -StyleName $StyleName
    if (-not $styleDir) {
        Write-Error "Style '$StyleName' not found. Run 'tstyles list' to see available styles."
        return
    }
    # SCENES. A style that holds scenes (lib/scenes.ps1) has the one for this
    # moment chosen HERE, before the first style file is read: the unreadable-
    # file check just below, the colours, the theme fields and the background
    # are then all the scene's, through Read-StyleJson and
    # Get-StyleBundledBackground, and nothing further down knows scenes exist.
    # The choice is held in memory, not written. Set-CurrentStyleRecord, where
    # this apply reports success, makes it the style's recorded scene; the
    # finally lets go of it on every other way out -- nine returns and any
    # throw -- so an apply that changed nothing leaves `tstyles current`, the
    # list and the next tab on the scene that is really applied. For a style
    # with no scenes folder this is one Test-Path and nothing is held.
    if ($Weather) { Initialize-StyleWeather -StyleDir $styleDir }
    [void](Update-StyleScene -StyleDir $styleDir -Lookup:$Weather)
    try {
        # A style whose JSON will not parse is refused here, before either path
        # touches anything. Windows Terminal's spent settings.json.bak (the undo of
        # the user's LAST apply) before the merge threw; the other terminals
        # recorded the style and printed "Style applied" over a parse error.
        $unreadable = Get-StyleUnreadableFile -StyleDir $styleDir
        if ($unreadable) {
            Write-Error $unreadable.Message
            return
        }

        Show-UpdateNoticeIfAvailable

        # Non-WT hosts have no settings.json; hand off before we go looking for one.
        if ((Get-TerminalKind) -ne 'WindowsTerminal') {
            Apply-StyleNonWT -StyleName $StyleName -StyleDir $styleDir -KeepPrompt:$KeepPrompt -NewWindow:$NewWindow
            return
        }

        $settingsPath = Find-WTSettingsPath
        if (-not $settingsPath) { return }  # Find-WTSettingsPath has already said why.
        # A preview a closed picker or tuner left goes back before the file is read
        # or its .bak rolled, or the .bak would copy that preview over the user's
        # only copy (Restore-AbandonedFilePreview).
        Show-FilePreviewResult -Result (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $settingsPath)

        $originalJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.UTF8Encoding]::new($false))
        $settings = ConvertFrom-JsoncText $originalJson

        if (-not $Target) { $Target = Get-CurrentWTProfileName -Settings $settings }
        if (-not $Target) {
            Write-Error "Could not auto-detect a Windows Terminal profile. Pass -Target <name>."
            return
        }

        # Validate the target BEFORE anything is written. Merge-StyleIntoSettings
        # returns the settings untouched when the named profile does not exist, but
        # this function used to write and report success regardless -- so a typo in
        # -Target printed "Style applied" in green having applied nothing. Worse,
        # the write was not a no-op: Write-SettingsFile re-serializes the PARSED
        # object, and ConvertFrom-JsoncText has already stripped every comment the user
        # wrote in their settings.json. A misspelled profile name silently and
        # irreversibly deleted their JSONC comments.
        $resolvedTarget = Resolve-WTProfileTarget -Settings $settings -TargetName $Target
        if (-not $resolvedTarget.Ok) {
            Write-Error (Get-WTTargetNotFoundMessage -ResolvedTarget $resolvedTarget -TargetName $Target)
            return
        }

        # Say so when the name was not unique -- through the shared note, which is
        # the same sentence reset, font, the picker and apply.ps1 now print. This
        # was the only caller that said anything, and it was the inline version that
        # claimed the session's profile even when the tie could not be broken.
        Write-AmbiguousTargetNote -ResolvedTarget $resolvedTarget -TargetName $Target -Verb 'Applied to'

        # The style half of the same rule. Merge-StyleIntoSettings returns the
        # settings UNTOUCHED for a style with no theme.json -- deliberately, since a
        # scheme is only reachable through a profile's colorScheme key -- and this
        # function used to write them anyway, which re-serializes the parsed object
        # and drops every JSONC comment the user wrote. So applying a scheme-only
        # style (legal: README documents theme.json as optional) destroyed the
        # comments, applied nothing, and reported "Style applied" in green. Same
        # defect the -Target guard above was added for, through the door beside it.
        $payload = Get-StyleSettingsPayload -StyleDir $styleDir
        if ($payload.Missing -eq 'scheme.json') {
            Write-Error "Style '$StyleName' has no scheme.json -- nothing to apply."
            return
        }
        # The gate at the top refused this already; a file that broke since must
        # not read as "ships no theme.json" in the branch below.
        if ($payload.Unreadable) {
            Write-Error $payload.Unreadable
            return
        }
        # The merge's report (Merge-StyleIntoSettings -Report), read after "Style
        # applied" below, so both arms have it: one that writes nothing leaves it
        # empty.
        $bgReport = @{}
        if (-not $payload.Ok) {
            # Nothing for Windows Terminal's settings.json -- no theme.json, or
            # none of its keys an apply may write -- but the prompt/banner half
            # below is still the style's whole job off WT. Said by the printer
            # the picker and apply.ps1 share.
            Write-StyleSettingsNote -StyleName $StyleName -Payload $payload
        } else {
            # Rolling backup: the on-disk settings.json to settings.json.bak before
            # any mutation. One file, overwritten on each direct apply -- a one-line
            # undo without filling LocalState with timestamped backups. Taken only
            # now, because taking it consumes the user's undo of their LAST apply,
            # so a command that turns out to write nothing must not spend it.
            try {
                Save-SettingsBackup -Path $settingsPath -ResolvedTarget $resolvedTarget
            } catch {
                # One sentence, one place: three of the five callers of the single
                # rolling .bak used to swallow this failure entirely.
                Write-Host (Get-BackupFailureNote -Reason "$_") -ForegroundColor Yellow
            }

            # Into a SEPARATE variable, and checked before the write. This was
            # `$settings = Merge-...` followed by the write, and PowerShell does not
            # abandon the command when the merge fails: a method call on a
            # null-valued expression aborts only that STATEMENT, and
            # $ErrorActionPreference is 'Continue' in an interactive shell. So the
            # assignment never happened, $settings still held the parsed-but-
            # unmerged object, and Write-SettingsFile re-serialized THAT -- which
            # deleted every JSONC comment in the user's settings.json, printed
            # "Style applied" in green, and recorded a style no profile had
            # received. That is the exact failure the -Target guard above exists to
            # prevent; it came back through the merge. The resolver no longer hands
            # this path a target the merge cannot write, and this makes sure the
            # next throw inside the merge costs an error message instead of the
            # user's comments.
            $merged = $null
            try {
                $merged = Merge-StyleIntoSettings -Settings $settings -StyleDir $styleDir `
                    -TargetName $Target -BackgroundImage $BackgroundImage `
                    -BackgroundImageProvided $BackgroundImageProvided -Report $bgReport
            } catch {
                $merged = $null
                Write-Error "Could not apply '$StyleName' to '$Target': $_"
            }
            if ($null -eq $merged) { return }
            $settings = $merged
            Write-SettingsFile -Path $settingsPath -Settings $settings
            # The keys of theme.json the merge did not write (Select-StyleThemeFields),
            # and an offered image it did not write (its report), named once;
            # nothing when there were none.
            Write-StyleSettingsNote -StyleName $StyleName -Payload $payload -BackgroundNotWritten $bgReport['BackgroundNotWritten']
        }

        # Detect pwsh target for profile.ps1 install + live reload
        $isPwshTarget = $false
        if ($Target -eq 'defaults') {
            $isPwshTarget = $true
        } else {
            # Same resolver as the merge, so the pwsh detection inspects the
            # profile the style was actually written to. With two same-named
            # profiles this read the wrong one's commandline and could install (or
            # skip) the prompt on the strength of it.
            $entry = (Resolve-WTProfileTarget -Settings $settings -TargetName $Target).Entry
            $isPwshTarget = Test-WTProfileRunsPowerShell -Entry $entry
        }

        # The prompt rule: Set-CurrentStylePrompt.
        $promptResult = $null
        if ($isPwshTarget) {
            $promptResult = Set-CurrentStylePrompt -StyleDir $styleDir -KeepPrompt:$KeepPrompt
        }

        # Record the choice. Get-CurrentStyleName asks this record first, and
        # byte-compares current-style.ps1 against each style's profile.ps1 only when
        # the loaded prompt is not the recorded style's. It is also the only answer
        # when there is nothing to compare -- exactly the case for a
        # style that ships no profile.ps1, and for -KeepPrompt. Without it the
        # branch above DELETES current-style.ps1 and nothing else remembers, so
        # `tstyles current` printed "(no bundled style currently active)", `tstyles
        # list` showed no `*`, the picker opened at index 0 and a bare `tstyles
        # tune` errored "No active style detected" -- all while settings.json
        # plainly carried the style's colorScheme. Tuned styles reach that state
        # routinely: Save-TunedStyle only writes profile.ps1 when the base has one.
        # Best-effort by contract (Set-CurrentStyleRecord is try//catch internally),
        # so it cannot take down an apply that has already succeeded.
        Set-CurrentStyleRecord -StyleName $StyleName -Kind 'WindowsTerminal'

        Write-Host ""
        Write-Host "  Style applied: " -NoNewline
        Write-Host (Get-StyleAppliedLabel -StyleName $StyleName) -ForegroundColor Green
        # The merge cleared the image tstyles put on profiles.defaults, which every
        # profile inheriting it loses: said under the line that names the apply.
        if ($bgReport['DefaultsBackgroundCleared']) { Write-WTDefaultsBackgroundClearedNote }
        if ($promptResult) {
            $promptNote = Get-CurrentStylePromptFailureNote -Result $promptResult
            if ($promptNote) { Write-Host $promptNote -ForegroundColor Yellow }
        }
        Write-Host ""

        # Live reload of the style's prompt into this session. Reached only with
        # the kind WindowsTerminal -- every other kind returned into
        # Apply-StyleNonWT above -- so it does not ask about the terminal again. It
        # used to, through Test-InWindowsTerminal, which read WT_SESSION by itself:
        # a second copy of Get-TerminalKind's rule, answering yes in every process
        # a WT tab starts.
        if ($isPwshTarget -and (Test-Path -LiteralPath $script:TStylesCurrent) -and
            -not ($promptResult -and $promptResult.Status -eq 'failed')) {
            . $script:TStylesCurrent
        }
    } finally {
        Clear-PendingStyleScene -StyleName (Split-Path -Leaf $styleDir)
    }
}

function Clear-NewTabDefault {
    <#
    .SYNOPSIS
    Take away what NEW shells and tabs would open in: the applied-style record,
    the staged zsh/bash files, current-style.ps1, and WezTerm's generated module.
    Returns 'none' | 'cleared' | 'failed' (the module's outcome; 'none' outside
    WezTerm).

    .DESCRIPTION
    The half of a reset that is about the future. It touches nothing of THIS
    shell or tab: no OSC, no tag, no prompt function. `tstyles reset` calls it
    after repainting this tab, and `tstyles delete` calls it alone when the style
    being deleted is the one new tabs open in but this tab wears another. In
    per-tab WezTerm the module is rewritten with no default and every tab's own
    tag is left alone; off per-tab the single-style module is cleared.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$Kind, [bool]$PerTab)

    Clear-CurrentStyleRecord
    Clear-ShellStyleState

    # Restore the user's own prompt for new shells by removing the style's loader
    # target. The prompt function already installed in THIS session stays until
    # the shell restarts -- same behaviour as the Windows Terminal path.
    if (Test-Path -LiteralPath $script:TStylesCurrent) {
        Remove-Item -LiteralPath $script:TStylesCurrent -Force -ErrorAction SilentlyContinue
    }

    # WezTerm's generated module, which every WezTerm window loads. In WezTerm
    # only, like the apply half (Publish-StyleWezTermConfig declines every other
    # kind). When a reset calls this, it runs after the OSC reset: that drops
    # this tab's own colour override, and the rewrite then makes WezTerm reload
    # this tab and every other into the user's config.
    $wez = 'none'
    $wezPath = $null
    if ($Kind -eq 'WezTerm') {
        $wezPath = Get-WezTermModulePath
        # As for an apply: the reset owns the module from here.
        Remove-FilePreviewRecord -Kind WezTerm -Path $wezPath
        if ($PerTab) {
            # Never gated on Test-WezTermModuleStyled: it calls any per-tab
            # module styled, and "is there a style to take out" is the wrong
            # question here anyway -- another tab, or this one, may carry a
            # style whatever the default holds. The rewrite clears the default
            # new tabs open in and leaves every tab's own tag alone.
            $wez = switch (Write-WezTermTabModule -DefaultStyle $null) {
                'failed' { 'failed' }
                default  { 'cleared' }
            }
        } else {
            $wez = Clear-WezTermStyleModule
        }
    }

    return $wez
}

function Reset-StyleNonWT {
    # `tstyles reset` off Windows Terminal.
    #
    # There is no Windows Terminal settings.json to strip. An apply off it
    # writes two files that reset undoes, each only in its own terminal: a VS
    # Code-family editor's settings.json, undone from the record kept when it
    # was written, and WezTerm's generated module, rewritten to one that applies
    # nothing (Clear-WezTermStyleModule). The applied colors live in the
    # terminal's dynamic-color state, and OSC 104/110/111/112/117 hands that
    # state back to the terminal's own configured profile -- which is the whole
    # reset everywhere but VS Code and WezTerm. In WezTerm the configured
    # profile includes the module, whose color_scheme is the style's own, so
    # without the rewrite the hand-back repainted the window in the very style
    # it was resetting.
    param(
        # The seam its apply sibling has carried since 0.8.27, and for the same
        # reason: the .NET statics cannot be mocked and every CI leg runs
        # redirected, so the arm that only prints at a REAL console could
        # otherwise be pinned by nothing but an AST assertion. Reset had no
        # parameters at all, and printed one sentence for both outcomes.
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )

    $kind = Get-TerminalKind

    # Captured, not [void]'d. This returns $false when the packet reached no
    # terminal -- a process-level redirect, a runspace, a hosted app -- and the
    # success line was printed regardless, so "Reset <terminal> to its unstyled
    # default." came out byte-identical whether the window had been repainted or
    # nothing had been sent at all. Still a bool on purpose: Get-OscResetPacket
    # is a constant and is never empty, so the `nocolors` answer its apply
    # sibling has cannot arise here.
    # Per-tab WezTerm resets through the tag instead: its packet leads with the
    # same OSC reset, so one write both hands this tab's colours back and tells
    # the module this tab is unstyled.
    $perTab = ($kind -eq 'WezTerm') -and (Test-WezTermPerTab -Kind $kind)
    $tagStatus = $null
    if ($perTab) {
        $tagStatus = Invoke-WezTermTabTag -Value $script:WezTermTagUnstyled -WithReset `
                                          -OutputRedirected $OutputRedirected
        $repainted = ($tagStatus -eq 'painted')
    } else {
        $repainted = Invoke-TerminalStyleOscReset -Kind $kind
    }
    # What every NEW shell and tab gets: one rule, shared with `tstyles delete`
    # (the style new tabs open in, deleted from another tab).
    $wez = Clear-NewTabDefault -Kind $kind -PerTab $perTab
    $wezPath = if ($kind -eq 'WezTerm') { Get-WezTermModulePath } else { $null }

    Write-Host ""
    if ($wez -eq 'failed' -and $perTab) {
        # Per tab, the tag went out BEFORE the module write, so this tab's own
        # reset stands or falls on its own: say which, then what failed, which
        # is only the default new tabs open in (the module's DEFAULT).
        if ($repainted) {
            Write-Host "  Reset this WezTerm tab to your own look." -ForegroundColor Yellow
            Write-Host "  But it could not clear the style new tabs open in from WezTerm's module:" -ForegroundColor Yellow
        } else {
            Write-Host "  This tab was not reset: its output is not a terminal." -ForegroundColor Yellow
            Write-Host "  Nor could it clear the style new tabs open in from WezTerm's module:" -ForegroundColor Yellow
        }
        Write-Host "    $wezPath" -ForegroundColor Yellow
        Write-Host "  Make it writable and run tstyles reset again, or delete it by hand; until" -ForegroundColor Yellow
        Write-Host "  then new WezTerm tabs open in the last style you applied." -ForegroundColor Yellow
    } elseif ($wez -eq 'failed') {
        # First, because every other line below is false while the module
        # still styles this window and every new one. The record is cleared all
        # the same, as it is when the VS Code half fails, so this names the file
        # and what fixes it. A retry first: a rewrite keeps the file on
        # WezTerm's reload watch list, and a delete may not.
        Write-Host "  Could not take the style out of WezTerm's module:" -ForegroundColor Yellow
        Write-Host "    $wezPath" -ForegroundColor Yellow
        Write-Host "  Make it writable and run tstyles reset again, or delete it by hand; until" -ForegroundColor Yellow
        Write-Host "  then WezTerm keeps applying the last style." -ForegroundColor Yellow
    } elseif ($perTab -and $repainted) {
        Write-Host "  Reset this WezTerm tab to your own look."
        Write-Host "  New tabs open unstyled; other open tabs keep their styles."
    } elseif ($perTab) {
        # Not painted: the tag never reached a terminal, so this tab was not
        # told and neither was its colour state. The default did clear.
        Write-Host "  This tab was not reset: its output is not a terminal, so nothing could" -ForegroundColor Yellow
        Write-Host "  restyle it. New tabs open unstyled; other open tabs keep their styles." -ForegroundColor Yellow
    } elseif ($repainted) {
        Write-Host "  Reset " -NoNewline
        Write-Host (Get-TerminalDisplayName -Kind $kind) -ForegroundColor Cyan -NoNewline
        Write-Host " to its unstyled default."
    } elseif ($OutputRedirected) {
        # Say the narrow truth, the way the apply half does. What DID happen is
        # everything except the repaint: the record is gone and the staged
        # zsh/bash files are gone, so every future tab is unstyled. What did not
        # is this session, because its output does not go to a terminal.
        if ($wez -eq 'cleared') {
            # Only what the packet did. The rewrite makes WezTerm reload this
            # tab too, which repaints it unless an escape sequence gave it
            # colours of its own -- so "this session's colors were not reset"
            # is not something this can know.
            Write-Host "  The color reset did not reach this session: its output is redirected." -ForegroundColor Yellow
        } else {
            Write-Host "  This session's colors were not reset: its output is redirected," -ForegroundColor Yellow
            Write-Host "  so there is no terminal to repaint." -ForegroundColor Yellow
        }
        Write-Host "  The style is cleared -- a new tab comes up unstyled." -ForegroundColor Yellow
    } elseif ($wez -eq 'cleared') {
        # "so this session keeps the colors it has" is not reliably true once
        # WezTerm reloads the rewritten module.
        Write-Host "  This terminal did not accept the color reset." -ForegroundColor Yellow
        Write-Host "  The style is cleared -- a new tab comes up unstyled." -ForegroundColor Yellow
    } else {
        Write-Host "  This terminal did not accept the color reset, so this session keeps the" -ForegroundColor Yellow
        Write-Host "  colors it has. The style is cleared -- a new tab comes up unstyled." -ForegroundColor Yellow
    }
    # VS Code's wording, plus the path, which XDG_CONFIG_HOME moves. Nothing for
    # 'none': there was no style in the module to take out.
    if ($wez -eq 'cleared' -and -not $perTab) {
        Write-Host "  Took the style back out of WezTerm's module ($wezPath)." -ForegroundColor DarkGray
    }
    # VS Code's settings.json, when a style was saved there. From its record,
    # so it does not matter whether the style still exists.
    if ($kind -eq 'VSCode') {
        Show-VSCodeResetResult -Result (Reset-StyleVSCodeConfig)
    }
    # True on every path: the loader target is removed either way.
    Write-Host "  Open a new tab to restore your default prompt."
    Write-Host ""
}

function Test-TerminalStylesSchemeName {
    # Does this colorScheme value name a style this tool wrote?
    #
    # The ownership marker the reset is built on, in one place because it is now
    # asked twice: once of the profile's own entry, and once of profiles.defaults
    # (whose colorScheme the profile falls back to the moment the entry's is
    # stripped). An apply writes nothing to a profile unless it writes a
    # colorScheme this answers yes for -- Select-StyleThemeFields asks it before
    # the merge writes a key -- so a profile this release styled carries a name
    # that is a folder's. An older release's may not; -KnownName is how reset
    # recognises those.
    #
    # Names compare exactly (Test-WTSchemeNameEqual), because Windows Terminal
    # keys schemes by exact name: the user's own 'Forest' is not the style
    # 'forest', and a name holding an invisible soft hyphen is not 'forest'
    # either, though -eq says both are.
    #
    # -KnownName is the names a CALLER vouches for beyond the listed folders.
    # Reset passes what the record and `tstyles delete` can prove, because a
    # profile an older release styled can carry a colorScheme that is no folder's
    # name, and `tstyles delete` has moved its style out of styles/ before the
    # reset it promised runs. The apply side passes nothing: Select-StyleThemeFields
    # writes a colorScheme only when this answers yes for it as a folder's name,
    # and widening that would let a recorded name through to a profile nothing
    # styled.
    #
    # The creator's live preview is the one scheme this tool writes that is not
    # an installed style: it is applied for real, under its own name, while the
    # user works, and a session that dies before restoring leaves it on the
    # profile. It is ours, and reset is the way to clear it.
    param(
        [AllowNull()][AllowEmptyString()][string]$Name,
        [AllowNull()][AllowEmptyString()][string[]]$KnownName
    )
    if ([string]::IsNullOrEmpty($Name)) { return $false }
    foreach ($known in @($KnownName)) {
        if (Test-WTSchemeNameEqual -A $Name -B $known) { return $true }
    }
    if (Test-WTSchemeNameEqual -A $Name -B $script:CreatorPreviewName) { return $true }
    return (@(Get-AvailableStyles | Where-Object { Test-WTSchemeNameEqual -A $_.Name -B $Name }).Count -gt 0)
}

function Remove-CurrentStylePrompt {
    # Take away current-style.ps1, the one prompt every new PowerShell tab
    # loads. `tstyles reset` and `tstyles delete` both do, on Windows Terminal.
    # Status is 'removed', 'none' (there was none) or 'failed', with the Reason;
    # Write-PromptRemovalNote says it.
    if (-not (Test-Path -LiteralPath $script:TStylesCurrent)) {
        return [pscustomobject]@{ Status = 'none'; Reason = $null }
    }
    try {
        Remove-Item -LiteralPath $script:TStylesCurrent -Force -ErrorAction Stop
        return [pscustomobject]@{ Status = 'removed'; Reason = $null }
    } catch {
        return [pscustomobject]@{ Status = 'failed'; Reason = $_.Exception.Message }
    }
}

function Write-PromptRemovalNote {
    # What Remove-CurrentStylePrompt did; nothing for 'none'.
    param([Parameter(Mandatory)]$Result)
    switch ($Result.Status) {
        'removed' { Write-Host "  Open a new tab to restore your default prompt." -ForegroundColor DarkGray }
        'failed' {
            Write-Host ("  current-style.ps1 could not be removed: {0}" -f
                        (ConvertTo-VisibleText -Text ([string]$Result.Reason) -SingleLine)) -ForegroundColor Yellow
            Write-Host "  New PowerShell tabs still load the style's prompt." -ForegroundColor Yellow
        }
    }
}

function Get-WTStyledPromptProfile {
    # Which profile still wears a style this tool wrote and could be loading the
    # style's prompt, or $null. Every PowerShell tab shares one current-style.ps1,
    # so a reset takes it only once this is $null.
    # 'profiles.defaults' when the defaults block carries an owned colorScheme
    # (every profile inherits it); otherwise the label of the first list
    # profile that runs PowerShell and carries one, both by Get-WTProfileLabel.
    # -KnownName is Test-TerminalStylesSchemeName's.
    #
    # -PromptOf asks who still wears the loaded prompt, once it is known to be
    # that colorScheme's: only a profile that carries it, or whose own style has
    # the same prompt (a copy with only its colours changed), counts.
    param([AllowNull()]$Settings, [string[]]$KnownName, [string]$PromptOf)
    $shape = Get-WTProfileShape -Settings $Settings
    $counts = { param($Entry)
        if (-not $Entry.PSObject.Properties.Match('colorScheme').Count) { return $false }
        $scheme = [string]$Entry.colorScheme
        if (-not (Test-TerminalStylesSchemeName -Name $scheme -KnownName $KnownName)) { return $false }
        if (-not $PromptOf -or (Test-WTSchemeNameEqual -A $scheme -B $PromptOf)) { return $true }
        $dir = Get-StyleDir -StyleName $scheme
        return ($dir -and (Test-CurrentStylePromptMatch -StyleDir $dir))
    }
    if ($null -ne $shape.Defaults -and (& $counts $shape.Defaults)) { return (Get-WTProfileLabel -Entry $shape.Defaults -IsDefaults) }
    foreach ($entry in @($shape.List)) {
        if ((Test-WTProfileRunsPowerShell -Entry $entry) -and (& $counts $entry)) {
            return (Get-WTProfileLabel -Entry $entry)
        }
    }
    return $null
}

function Get-ThemeSchemeName {
    # The colorScheme a style folder's theme.json sets, or $null when the file
    # is absent, does not parse, or holds no non-empty string there. Never
    # throws: callers ask it while deciding what to refuse, and a broken file
    # is one more reason to know nothing, not a reason to fail.
    param([Parameter(Mandatory)][string]$StyleDir)
    try {
        $theme = Read-StyleJson -StyleDir $StyleDir -FileName 'theme.json'
    } catch { return $null }
    if ($null -eq $theme -or -not $theme.PSObject.Properties.Match('colorScheme').Count) { return $null }
    $scheme = $theme.colorScheme
    if ($scheme -is [string] -and $scheme) { return $scheme }
    return $null
}

function Test-WTSchemeDefined {
    # Does this settings.json define a colour scheme of that name? The other
    # half of Test-ThemeSchemeIsProof: an apply that wrote a colorScheme added
    # the scheme with it, and a built-in one the user picked is not in there.
    param([AllowNull()]$Settings, [AllowNull()][AllowEmptyString()][string]$Name)
    if (-not $Name -or $null -eq $Settings) { return $false }
    return (@($Settings.schemes | Where-Object { $null -ne $_ -and (Test-WTSchemeNameEqual -A ([string]$_.name) -B $Name) }).Count -gt 0)
}

function Get-RecordedStyleSchemeName {
    # The colorScheme names the record can vouch for in this settings.json: the
    # recorded style's name (an older release wrote it as the scheme, and an
    # update may since have removed the style) and, when it is proof
    # (Test-ThemeSchemeIsProof, Test-WTSchemeDefined), the colorScheme its
    # theme.json sets. Unique, non-empty, possibly an empty array. Unique by
    # the ordinal rule of Test-WTSchemeNameEqual, in the order found: Select-
    # Object -Unique compares by culture, which ignores a soft hyphen, and
    # would drop a second name Windows Terminal keeps as another scheme.
    param([AllowNull()]$Settings)
    $record = Get-CurrentStyleRecord
    if (-not $record) { return @() }
    $names = [System.Collections.Generic.List[string]]::new()
    $names.Add([string]$record.name)
    if (Test-ThemeSchemeIsProof -StyleName ([string]$record.name)) {
        $dir = Get-StyleDir -StyleName ([string]$record.name)
        if ($dir) {
            $scheme = Get-ThemeSchemeName -StyleDir $dir
            if (Test-WTSchemeDefined -Settings $Settings -Name $scheme) { $names.Add($scheme) }
        }
    }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $unique = [System.Collections.Generic.List[string]]::new()
    foreach ($n in $names) {
        if ($n -and $seen.Add($n)) { $unique.Add($n) }
    }
    return @($unique)
}

function Find-StyleBySchemeName {
    # The first listed style whose theme.json sets exactly this colorScheme, or $null.
    # Used only to say which style a refused profile belongs to.
    param([Parameter(Mandatory)][string]$SchemeName)
    foreach ($style in @(Get-AvailableStyles)) {
        if (Test-WTSchemeNameEqual -A (Get-ThemeSchemeName -StyleDir $style.FullName) -B $SchemeName) { return $style.Name }
    }
    return $null
}

function Get-WTStyleHolder {
    # Where this target's style lives. Windows Terminal resolves every profile
    # against profiles.defaults, so a profile can show a style its own entry
    # never mentions. Reset and delete both ask, so they cannot disagree.
    #
    # EntryScheme is the entry's own colorScheme, or $null. DefaultsScheme is
    # profiles.defaults' colorScheme, only when it is owned and the target is
    # not defaults itself. Holder is 'entry' when EntryScheme is owned;
    # 'defaults' when the entry sets no colorScheme and DefaultsScheme is set;
    # otherwise $null. -KnownName is Test-TerminalStylesSchemeName's.
    param([AllowNull()]$Settings, [Parameter(Mandatory)]$ResolvedTarget, [string[]]$KnownName)

    $entry = $ResolvedTarget.Entry
    $entryScheme = $null
    if ($entry -and $entry.PSObject.Properties.Match('colorScheme').Count) {
        $value = [string]$entry.colorScheme
        if ($value) { $entryScheme = $value }
    }
    $defaultsScheme = $null
    if (-not $ResolvedTarget.IsDefaults) {
        $defaults = (Get-WTProfileShape -Settings $Settings).Defaults
        if ($null -ne $defaults -and $defaults.PSObject.Properties.Match('colorScheme').Count) {
            $value = [string]$defaults.colorScheme
            if ($value -and (Test-TerminalStylesSchemeName -Name $value -KnownName $KnownName)) {
                $defaultsScheme = $value
            }
        }
    }
    $holder = $null
    if ($entryScheme -and (Test-TerminalStylesSchemeName -Name $entryScheme -KnownName $KnownName)) {
        $holder = 'entry'
    } elseif (-not $entryScheme -and $defaultsScheme) {
        $holder = 'defaults'
    }
    return [pscustomobject]@{ Holder = $holder; EntryScheme = $entryScheme; DefaultsScheme = $defaultsScheme }
}

function Write-WTDefaultsClearHint {
    # The last words of a note about a colorScheme left on profiles.defaults:
    # the command that clears it, or -- when no listed style would vouch for
    # that name on the next command -- the by-hand route. Asked of what outlives
    # THIS command (the record), not of the names a delete carried: those are
    # gone by the next call, and `tstyles reset -Target defaults` would refuse.
    param([Parameter(Mandatory)][string]$Scheme, [AllowNull()]$Settings, [string]$Lead = '', [string]$LeadByHand = $Lead)
    if (Test-TerminalStylesSchemeName -Name $Scheme -KnownName @(Get-RecordedStyleSchemeName -Settings $Settings)) {
        $text = if ($Lead) { "$Lead Clear it for every profile with:" } else { 'Clear it for every profile with:' }
        Write-Host "  $text" -ForegroundColor Yellow
        Write-Host "    tstyles reset -Target defaults" -ForegroundColor Cyan
    } else {
        $by = 'No style tstyles lists has that name, spelled exactly, case included, so remove colorScheme, and anything else the style set, from profiles.defaults in settings.json by hand.'
        $text = if ($LeadByHand) { "$LeadByHand $by" } else { $by }
        Write-Host "  $text" -ForegroundColor Yellow
    }
}

function Reset-StyleDirect {
    # `tstyles reset [-Target <name>]` -- take the style off a WT profile: strip
    # the nine keys a style may set besides the background (colorScheme,
    # tabTitle, tabColor, cursorShape, useAcrylic, opacity, the retro effect,
    # font and padding) whatever their value, and the four background keys
    # only when Get-WTResetBackgroundAction says so -- the image the profile
    # shows is one tstyles installed, it shows none and holds no empty
    # backgroundImage of its own, or a `tstyles create` preview left it;
    # remove the now-orphan color scheme, and clear
    # current-style.ps1 (restore the user's prompt) -- for `tstyles reset`,
    # once no profile that runs PowerShell, nor profiles.defaults, still wears
    # a style, or the style it stripped when the prompt is that style's;
    # `tstyles delete` takes it itself -- and the style record when it is about
    # what was stripped, or nothing wears its style. Not the inverse of an
    # apply: nothing records what a style replaced, so a value the user had
    # does not come back (the first copy, settings.json.bak-<timestamp>, may
    # still have it). Writes a rolling .bak first.
    #
    # Off Windows Terminal there is no Windows Terminal settings.json to strip:
    # the reset is an OSC 104/110-117 packet that hands color control back to
    # the terminal's own profile, plus dropping the style record and
    # current-style.ps1 -- and, in a VS Code-family terminal, taking the style
    # back out of the one settings.json written there, the editor's own, and,
    # in WezTerm, rewriting its generated module to one that applies nothing.
    #
    # -KnownStyleName and -KnownSchemeName are names the CALLER vouches for, for
    # the ownership marker below; the scheme name counts only when settings.json
    # defines it (Test-WTSchemeDefined). `tstyles delete` is the only user: it
    # reads them while the style is still on disk, and the reset it promised
    # runs after the move. On top of them the record vouches for its own style
    # (Get-RecordedStyleSchemeName). With -KnownStyleName, on Windows Terminal,
    # current-style.ps1 and every line about it are left to the caller.
    param([string]$Target, [string]$KnownStyleName, [string]$KnownSchemeName)

    Show-UpdateNoticeIfAvailable

    if ((Get-TerminalKind) -ne 'WindowsTerminal') {
        Reset-StyleNonWT
        return
    }

    $settingsPath = Find-WTSettingsPath
    if (-not $settingsPath) { return }  # Find-WTSettingsPath has already said why.
    # A preview a closed picker or tuner left goes back before the file is read
    # or its .bak rolled, or the .bak would copy that preview over the user's
    # only copy (Restore-AbandonedFilePreview).
    Show-FilePreviewResult -Result (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $settingsPath)

    $originalJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.UTF8Encoding]::new($false))
    $settings = ConvertFrom-JsoncText $originalJson

    if (-not $Target) { $Target = Get-CurrentWTProfileName -Settings $settings }
    if (-not $Target) {
        Write-Error "Could not auto-detect a Windows Terminal profile to reset. Try: tstyles reset -Target '<name>'"
        return
    }

    # Resolve BEFORE the backup, not after. This was the other way round, so a
    # mistyped -Target copied settings.json over settings.json.bak and only then
    # discovered the profile did not exist -- printing "nothing to reset" having
    # just destroyed the user's undo of their last real apply. Entry, not Ok:
    # 'defaults' is addressable for an apply (created lazily) but has nothing to
    # strip when the block is absent.
    $resolvedTarget = Resolve-WTProfileTarget -Settings $settings -TargetName $Target
    $entry = $resolvedTarget.Entry
    if (-not $entry) {
        Write-Host "Profile '$Target' not found in settings.json -- nothing to reset." -ForegroundColor Yellow
        return
    }

    # Reset needs this note more than apply does, and never had it. The strip
    # below removes the fields an apply may write -- padding, opacity,
    # useAcrylic, cursorShape, font.face and the rest -- off whichever of two
    # same-named profiles the resolver picked, and then reports "Reset '<name>'
    # to its unstyled default." in green. Which one it picked is not something
    # the user can see from the outside.
    Write-AmbiguousTargetNote -ResolvedTarget $resolvedTarget -TargetName $Target -Verb 'Reset'

    # Capture the scheme name before stripping (for orphan cleanup).
    $schemeName = if ($entry.PSObject.Properties.Match('colorScheme').Count) { $entry.colorScheme } else { $null }

    # Did WE style this profile? Ask before removing anything.
    #
    # $script:TStylesThemeFields is the list of keys an apply may write, and the
    # strip below removed every one of them that was present -- with no record of
    # which ones TerminalStyles had actually put there. That list is
    # colorScheme, tabTitle, tabColor, cursorShape, useAcrylic, opacity,
    # experimental.retroTerminalEffect, font, padding and the four
    # backgroundImage keys: very nearly everything a user configures through the
    # Windows Terminal settings UI. So `tstyles reset -Target 'PowerShell'` on a
    # profile that had never been styled deleted the user's own acrylic, opacity,
    # padding, cursor shape, font, wallpaper and tab title, and reported
    # "Reset '<name>' to its unstyled default." in green. README said the
    # opposite in as many words: "Fields you set on the profile by hand are left
    # alone."
    #
    # The apply path already refuses the symmetric thing -- Test-ManagedBackgroundPath
    # exists so that a background the USER set is not cleared by a style that
    # ships none. Reset simply never asked the question.
    #
    # colorScheme naming one of our styles is the marker, because an apply writes
    # nothing to a profile without it (Select-StyleThemeFields). "Naming one of
    # our styles" is a folder's name, the creator's preview, or a name the
    # record or the caller vouches for (the known names below): a release before
    # this one wrote the theme's own colorScheme, which need not be its folder's
    # name. A profile with none of those is, as far as the tool can prove, one
    # it never touched, and the honest answer is to change nothing rather than
    # guess. This runs BEFORE the backup
    # on purpose -- see Save-SettingsBackup below, whose rolling .bak is the
    # user's undo of their last write and must not be spent on a call that
    # writes nothing.
    #
    # Get-AvailableStyles enumerates styles/ under the two roots, and that is
    # the whole of what it can see -- so the marker is false for a style that
    # has just been moved OUT of it. `tstyles delete` does exactly that: it
    # moves the style into .deleted/ (a sibling of styles/) and only then runs
    # the reset it itemised on the consent screen, which refused, leaving the
    # profile fully styled and printing "Its colorScheme is '<name>', which is
    # not a style this tool wrote" four lines under "Deleted <name>." Resetting
    # BEFORE the move would leave the terminal unstyled if the move then
    # throws, so the caller carries its proof across instead.
    #
    # Read once, before the strip: the record is also what decides below whether
    # this reset may clear it. $knownNames stays gated (a theme.json's
    # colorScheme vouches only when Test-ThemeSchemeIsProof and
    # Test-WTSchemeDefined say so). $recordedSchemes, what the recorded style
    # may have put in settings.json, is not, and never decides ownership: a copy
    # of eva with only its colours changed records 'mine' and writes 'eva'.
    $recordedStyle = Get-CurrentStyleRecord
    $recordedDir = $null
    $recordedSchemes = @()
    if ($recordedStyle) {
        $recordedName = [string]$recordedStyle.name
        $recordedDir = Get-StyleDir -StyleName $recordedName
        # A delete has moved the style, so what it read of theme.json stands in.
        $themeScheme = if ($recordedDir) { Get-ThemeSchemeName -StyleDir $recordedDir }
                       elseif ($recordedName -eq $KnownStyleName) { $KnownSchemeName }
        $recordedSchemes = @(@($recordedName, $themeScheme) | Where-Object { $_ })
    }
    $knownNames = @(@($KnownStyleName) + @(Get-RecordedStyleSchemeName -Settings $settings) | Where-Object { $_ })
    if (Test-WTSchemeDefined -Settings $settings -Name $KnownSchemeName) { $knownNames += $KnownSchemeName }
    $holder = Get-WTStyleHolder -Settings $settings -ResolvedTarget $resolvedTarget -KnownName $knownNames
    if ($holder.Holder -ne 'entry') {
        $shownTarget = ConvertTo-VisibleText -Text $Target -SingleLine
        $shownScheme = ConvertTo-VisibleText -Text ([string]$schemeName) -SingleLine
        $shownDefaults = ConvertTo-VisibleText -Text ([string]$holder.DefaultsScheme) -SingleLine
        if ($holder.Holder -eq 'defaults') {
            # The palette comes from profiles.defaults. Nothing changes for one
            # named profile: clearing it there restyles every profile.
            Write-Host ("  '{0}' takes its style from profiles.defaults, which sets colorScheme '{1}' -- nothing was changed." -f $shownTarget, $shownDefaults) -ForegroundColor Yellow
            Write-WTDefaultsClearHint -Scheme $holder.DefaultsScheme -Settings $settings
            return
        }
        $owner = if ($schemeName) { Find-StyleBySchemeName -SchemeName $schemeName } else { $null }
        # The way out below is an apply and a reset, so the other profiles it
        # tells the user to do the same for are those an apply and a reset can
        # take the scheme off: the ones whose own colorScheme names it
        # (Get-WTSchemeWearer -Form ColorScheme), this profile left out by
        # reference (-Except): a namesake or the defaults block can share its
        # label. Each is named as -Target takes it, profiles.defaults as
        # 'defaults'; a profile with no name has no -Target, so it is asked
        # once, last, to be named first. Which is which is read off the entry
        # (-AsRecord), never off the label: a profile can be named
        # '(unnamed profile)' or 'profiles.defaults'.
        #
        # A profile that wears the scheme another way (-Form Other) -- its
        # colorScheme as a {light, dark} pair, or its unfocusedAppearance, this
        # profile's own included -- is not one to apply and reset: that would
        # replace its own colorScheme and then strip it, and reset never
        # touches unfocusedAppearance. Those are named instead, as keeping the
        # scheme in use. So the way out says to delete the scheme by hand only
        # when nothing wears it that way and settings.json defines it
        # (Test-WTSchemeDefined): a scheme built into Windows Terminal, such
        # as Campbell, is in no file.
        $others = @(Get-WTSchemeWearer -Settings $settings -Scheme ([string]$schemeName) -Form ColorScheme -Except $entry -AsRecord)
        $shownList = [System.Collections.Generic.List[string]]::new()
        $unnamed = $false
        foreach ($w in $others) {
            if ($w.IsDefaults) { $shownList.Add('defaults') }
            elseif ($w.Unnamed) { $unnamed = $true }
            else { $shownList.Add((ConvertTo-VisibleText -Text $w.Label -SingleLine)) }
        }
        if ($unnamed) { $shownList.Add('any profile with no name (name it in settings.json first)') }
        $shownOthers = $shownList -join ', '
        # This profile stays in: its unfocusedAppearance keeps the scheme in
        # use as much as another profile's does.
        $byHand = @(Get-WTSchemeWearer -Settings $settings -Scheme ([string]$schemeName) -Form Other -AsRecord)
        $canDelete = (Test-WTSchemeDefined -Settings $settings -Name ([string]$schemeName)) -and $byHand.Count -eq 0
        # Said after the way out. Places in settings.json, not -Target values,
        # so profiles.defaults keeps its name; a profile with no name is said
        # once, last.
        $byHandLine = $null
        if ($byHand.Count -gt 0) {
            $shownHand = [System.Collections.Generic.List[string]]::new()
            $handUnnamed = $false
            foreach ($w in $byHand) {
                if ($w.Unnamed) { $handUnnamed = $true }
                else { $shownHand.Add((ConvertTo-VisibleText -Text $w.Label -SingleLine)) }
            }
            if ($handUnnamed) { $shownHand.Add('a profile with no name') }
            $handVerb = if ($shownHand.Count -eq 1) { 'uses' } else { 'use' }
            $byHandLine = "  {0} also {1} '{2}' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." -f ($shownHand -join ', '), $handVerb, $shownScheme
        }
        if ($owner) {
            $shownOwner = ConvertTo-VisibleText -Text $owner -SingleLine
            Write-Host ("  Nothing was changed: '{0}' has colorScheme '{1}', which names no style tstyles lists, spelled exactly, case included." -f $shownTarget, $shownScheme) -ForegroundColor Yellow
            Write-Host ("  The style '{0}' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile." -f $shownOwner) -ForegroundColor DarkGray
            Write-Host ("  If the style put it there, set colorScheme in its theme.json, and name in its scheme.json, to '{0}';" -f $shownOwner) -ForegroundColor DarkGray
            Write-Host ("  apply it with -Target '{0}'; then reset that profile." -f $shownTarget) -ForegroundColor DarkGray
            if ($canDelete -and $others.Count -eq 0) {
                Write-Host ("  The '{0}' scheme it leaves in settings.json is then unused: delete it by hand." -f $shownScheme) -ForegroundColor DarkGray
            } elseif ($canDelete) {
                Write-Host ("  Do the same for {0}, then delete the '{1}' scheme from settings.json by hand." -f $shownOthers, $shownScheme) -ForegroundColor DarkGray
            } elseif ($others.Count -gt 0) {
                Write-Host ("  Do the same for {0}." -f $shownOthers) -ForegroundColor DarkGray
            }
            if ($byHandLine) { Write-Host $byHandLine -ForegroundColor DarkGray }
        } else {
            Write-Host ("  '{0}' carries no TerminalStyles style that reset can recognise -- nothing was changed." -f $shownTarget) -ForegroundColor Yellow
            if ($schemeName) {
                Write-Host ("  Its colorScheme is '{0}', which names no style tstyles lists, spelled exactly, case included." -f $shownScheme) -ForegroundColor DarkGray
                # A listed style the colorScheme matches only by the listing's
                # own rule (Get-ListedStyleName ignores case, and is
                # culture-aware): an apply before names compared exactly could
                # have put it there, from that style or from a bundled one that
                # a folder of the user's, named in another case, now hides.
                # Never the exact name: that name would be owned.
                $listed = Get-ListedStyleName -Name ([string]$schemeName)
                if ($null -ne $listed) {
                    $shownListed = ConvertTo-VisibleText -Text $listed -SingleLine
                    $inCase = [string]::Equals($listed, [string]$schemeName, [StringComparison]::OrdinalIgnoreCase)
                    if ($inCase) {
                        # Enumerated, as Get-AvailableStyles lists them: Test-Path
                        # answers ignoring case on macOS and Windows.
                        $bundledRoot = Join-Path $script:TStylesModuleRoot 'styles'
                        $hidden = (Test-Path -LiteralPath $bundledRoot) -and
                                  (@(Get-ChildItem -LiteralPath $bundledRoot -Directory -Force |
                                     Where-Object { Test-WTSchemeNameEqual -A $_.Name -B ([string]$schemeName) }).Count -gt 0)
                        if ($hidden) {
                            Write-Host ("  Your style '{0}' hides the bundled '{1}': the two names differ only in case." -f $shownListed, $shownScheme) -ForegroundColor DarkGray
                        }
                    }
                    $how = if ($inCase) { 'differs from it only in case' } else { 'looks like it, but is spelled differently' }
                    if ($canDelete) {
                        $then = if ($others.Count -gt 0) { "do the same for $shownOthers, then" } else { 'then' }
                        Write-Host ("  The style '{0}' {1}. If tstyles put it there, apply '{0}' with -Target '{2}', reset that profile, {3} delete the '{4}' scheme by hand." -f
                                    $shownListed, $how, $shownTarget, $then, $shownScheme) -ForegroundColor DarkGray
                    } elseif ($others.Count -gt 0) {
                        Write-Host ("  The style '{0}' {1}. If tstyles put it there, apply '{0}' with -Target '{2}', reset that profile, then do the same for {3}." -f
                                    $shownListed, $how, $shownTarget, $shownOthers) -ForegroundColor DarkGray
                    } else {
                        Write-Host ("  The style '{0}' {1}. If tstyles put it there, apply '{0}' with -Target '{2}', then reset that profile." -f
                                    $shownListed, $how, $shownTarget) -ForegroundColor DarkGray
                    }
                    if ($byHandLine) { Write-Host $byHandLine -ForegroundColor DarkGray }
                }
            }
            Write-Host "  Reset changes a profile only when its colorScheme shows a style put it there; nothing here was touched." -ForegroundColor DarkGray
        }
        if ($holder.DefaultsScheme) {
            Write-WTDefaultsClearHint -Scheme $holder.DefaultsScheme -Settings $settings `
                -Lead ("profiles.defaults sets colorScheme '{0}', a TerminalStyles style." -f $shownDefaults) `
                -LeadByHand ("profiles.defaults sets colorScheme '{0}'." -f $shownDefaults)
        }
        return
    }

    try {
        Save-SettingsBackup -Path $settingsPath -ResolvedTarget $resolvedTarget
    } catch {
        Write-Host (Get-BackupFailureNote -Reason "$_") -ForegroundColor Yellow
    }

    # What happens to the four background keys, and to the image tstyles put on
    # profiles.defaults, is one helper's to say (Get-WTResetBackgroundAction),
    # which the delete listing asks too, so what it promised is what runs.
    $bgAction = Get-WTResetBackgroundAction -Settings $settings -ResolvedTarget $resolvedTarget

    # Strip the keys a style may set that are present on the entry. The nine
    # besides the background go whatever their value: nothing records what the
    # user had there. The four background keys go only when the helper says
    # Strip. An image tstyles did not install stays, with its opacity, stretch
    # mode and alignment: it was stripped whatever it was, so the user's photo
    # or desktopWallpaper went with the style. So does an empty backgroundImage
    # of the entry's own (KeptEmpty): it hides any image the profile would
    # inherit, and stripping it showed the user's again, or took tstyles' off
    # profiles.defaults and so off every profile inheriting it.
    $strippedAny = $false
    foreach ($field in $script:TStylesThemeFields) {
        if (-not $bgAction.Strip -and ($script:TStylesBgFields -ccontains $field)) { continue }
        if ($entry.PSObject.Properties.Match($field).Count) {
            $entry.PSObject.Properties.Remove($field)
            $strippedAny = $true
        }
    }

    # ...and the background the profile INHERITS, when that one is ours too.
    #
    # This is the other half of the rule Merge-StyleIntoSettings learned in
    # 0.8.26 and reset never did. Windows Terminal resolves every named profile
    # against profiles.defaults, so "what the profile shows" is not the same
    # question as "what its own entry spells out". `tstyles eva -Target defaults`
    # then `tstyles rain` leaves our eva GIF on defaults and our rain GIF on the
    # entry; stripping the entry alone hands the profile straight back to the
    # inherited copy -- the same bleed one level up that the merge's own comment
    # names -- and reset then printed "Reset 'PowerShell' to its unstyled
    # default." in green with eva's GIF still on screen. Measured on 0.8.28:
    # four backgroundImage* keys left on profiles.defaults, the effective
    # background still <dataroot>/styles/eva/background.gif, and the green line
    # printed.
    #
    # Guarded by the helper's ClearDefaults: the INHERITED image is one tstyles
    # installed, and the entry is left with no image of its own -- its keys were
    # stripped above, or it never had a backgroundImage. A background the USER
    # set on defaults for every profile is theirs to keep, which is the guard
    # tests/Background-Carryover.Tests.ps1 pins on the apply side. And an image
    # the entry keeps shadows the inherited one, so this profile is not showing
    # it: clearing it then would only take it off every OTHER profile. It was
    # cleared whatever the entry held.
    #
    # Background fields only, deliberately. The merge confined its rule to the
    # image for a reason -- clearing a key off defaults restyles every profile
    # that inherits it -- and extending that to colorScheme is a bigger blast
    # radius and a separate decision. What an inherited colorScheme gets instead
    # is a sentence in the sign-off below, because the one thing reset may not do
    # is leave the profile styled and call it plain. The defaults block is
    # looked up again here for the object to strip; ClearDefaults needs an
    # image of ours on it, so there is one.
    $clearedDefaultsBg = $false
    if ($bgAction.ClearDefaults) {
        $inheritedEntry = (Resolve-WTProfileTarget -Settings $settings -TargetName 'defaults').Entry
        foreach ($bgField in $script:TStylesBgFields) {
            if ($inheritedEntry.PSObject.Properties.Match($bgField).Count -gt 0) {
                $inheritedEntry.PSObject.Properties.Remove($bgField)
                $clearedDefaultsBg = $true
            }
        }
    }

    # Remove the orphan scheme unless another profile still wears it.
    #
    # Who still wears it is Get-WTSchemeWearer's to say, the one walk over
    # wearers: profiles.defaults and every profile, in all four shapes
    # Get-WTProfileShape knows, through a colorScheme or an
    # unfocusedAppearance.colorScheme, as a name or a {light, dark} pair. The
    # walk here read only a string colorScheme, so it deleted a scheme still
    # worn through a pair, or when unfocused. And only the scheme spelled
    # exactly so goes (Get-WTSchemesWithout, which drops a null as the merge's
    # upsert does): Windows Terminal keys schemes by exact name, and `-ne`
    # deleted the user's own 'Forest' with the style's 'forest'. Asked on every
    # reset, not only when schemes exists: the record below needs the answer too.
    $stillUsed = @(Get-WTSchemeWearer -Settings $settings -Scheme ([string]$schemeName)).Count -gt 0
    if ($schemeName -and -not $stillUsed -and $settings.PSObject.Properties.Match('schemes').Count) {
        $settings.schemes = @(Get-WTSchemesWithout -Schemes $settings.schemes -Name ([string]$schemeName))
    }

    # Only when something actually changed. A reset on a profile that was never
    # styled printed "'<name>' had no TerminalStyles fields -- already plain."
    # and then rewrote settings.json anyway, which re-serializes the parsed
    # object and drops every JSONC comment in it. The most likely way a curious
    # user tries this command was also the one that cost them their comments.
    if ($strippedAny -or $clearedDefaultsBg) {
        Write-SettingsFile -Path $settingsPath -Settings $settings
    }

    # The other half of recording it on apply. Without this a reset stripped the
    # fields from settings.json and left the record standing, so `tstyles
    # current` would name a style that is no longer applied -- trading one wrong
    # answer for the opposite one. The non-WT reset above has always done this.
    #
    # Only when the record is about what was just stripped and nothing else
    # wears it: resetting Ubuntu must not erase the record of the style
    # PowerShell still wears. Or when nothing wears the style it names at all:
    # an apply records a style whose theme.json names no listed one, or whose
    # scheme.json names another scheme, and writes nothing. An apply in another
    # terminal writes none of this file, so it cannot say whether that record
    # is stale.
    $recordVouches = @($recordedSchemes | Where-Object { Test-WTSchemeNameEqual -A $_ -B ([string]$schemeName) }).Count -gt 0
    if (($recordVouches -and -not $stillUsed) -or
        ($recordedStyle -and [string]$recordedStyle.terminal -eq 'WindowsTerminal' -and
         -not (@(Get-WTSchemeWearer -Settings $settings -Scheme $recordedSchemes).Count -gt 0))) {
        Clear-CurrentStyleRecord
    }

    # current-style.ps1 is the one prompt every PowerShell tab loads, so it goes
    # only when no profile that could be loading it is still styled -- or, when
    # it is the stripped style's, when none of them wears that style. A delete
    # takes it itself, whatever this reset did.
    $promptHolder = $null
    $promptResult = $null
    if (-not $KnownStyleName) {
        $promptHolder = Get-WTStyledPromptProfile -Settings $settings -KnownName $knownNames
        if ($promptHolder) {
            $strippedDirs = @(Get-StyleDir -StyleName $schemeName)
            if ($recordVouches) { $strippedDirs += $recordedDir }
            if (@($strippedDirs | Where-Object { $_ -and (Test-CurrentStylePromptMatch -StyleDir $_) }).Count) {
                $promptHolder = Get-WTStyledPromptProfile -Settings $settings -KnownName $knownNames -PromptOf $schemeName
            }
        }
        if ($null -eq $promptHolder) { $promptResult = Remove-CurrentStylePrompt }
    }

    # What profiles.defaults still puts on this profile, if anything. It matters
    # AFTER the strip, because that is when the entry's own colorScheme is gone
    # and the inherited one becomes the palette the window actually renders.
    #
    # "Reset '<name>' to its unstyled default." is a claim about what the user
    # will see, and with a styled defaults block it was simply false: the entry
    # was clean and the window was still eva. Either the line tells the truth or
    # the command has to clear defaults as well -- and clearing a colorScheme off
    # defaults restyles every profile inheriting it, which is not a thing to do
    # without being asked.
    #
    # Already answered by the holder: the strip touches neither defaults'
    # colorScheme nor its key, so the value cannot have changed.
    $inheritedScheme = $holder.DefaultsScheme
    $shownTarget = ConvertTo-VisibleText -Text $Target -SingleLine

    Write-Host ""
    if ($bgAction.Kept -or $bgAction.KeptEmpty) {
        # The background stayed, so neither "unstyled default" nor "every
        # TerminalStyles field" would be true: say what was kept, and why. The
        # path is the user's, so it is shown, not sent. An empty
        # backgroundImage (KeptEmpty) names no image, so its line says what it
        # is instead; ClearDefaults is false then, so the defaults-cleared
        # note below does not follow it.
        Write-Host ("  Took the style off '{0}'." -f $shownTarget) -ForegroundColor Green
        if ($bgAction.KeptEmpty) {
            Write-Host '  Left its background as it is: its backgroundImage is empty, not an image tstyles installed.' -ForegroundColor DarkGray
        } else {
            Write-Host ("  Left its background as it is: the image it shows, {0}, is not one tstyles installed." -f
                        (ConvertTo-VisibleText -Text $bgAction.Kept -SingleLine)) -ForegroundColor DarkGray
        }
    } elseif ($strippedAny) {
        if ($inheritedScheme) {
            Write-Host ("  Stripped every TerminalStyles field from '{0}'." -f $shownTarget) -ForegroundColor Green
        } else {
            Write-Host ("  Reset '{0}' to its unstyled default." -f $shownTarget) -ForegroundColor Green
        }
    } else {
        Write-Host ("  '{0}' had no TerminalStyles fields -- already plain." -f $shownTarget) -ForegroundColor Gray
    }
    if ($clearedDefaultsBg) {
        # Said out loud because it reaches further than the profile that was
        # named: the image lived on profiles.defaults, so removing it changes
        # every profile that was inheriting it. One printer for this sentence
        # (Write-WTDefaultsBackgroundClearedNote), so reset and every apply say
        # it alike. It is true here because the clear runs only when the profile
        # is left with no image of its own (ClearDefaults).
        Write-WTDefaultsBackgroundClearedNote
    }
    if ($inheritedScheme) {
        Write-Host ("  profiles.defaults still sets colorScheme '{0}', which '{1}' inherits --" -f
                    (ConvertTo-VisibleText -Text $inheritedScheme -SingleLine), $shownTarget) -ForegroundColor Yellow
        # After the record step above: the command it names has to work on its
        # own next time, with only what outlives this one.
        Write-WTDefaultsClearHint -Scheme $inheritedScheme -Settings $settings -Lead 'so it keeps that palette.'
    }
    if ($promptResult) {
        Write-PromptRemovalNote -Result $promptResult
    } elseif ($promptHolder -and (Test-Path -LiteralPath $script:TStylesCurrent)) {
        Write-Host ("  The PowerShell prompt stays: '{0}' still wears a style, and every PowerShell tab shares one prompt." -f
                    (ConvertTo-VisibleText -Text $promptHolder -SingleLine)) -ForegroundColor DarkGray
    }
    Write-Host ""
}

function Get-AppleTerminalDuplicateProfile {
    <#
    .SYNOPSIS
    The numbered profiles named after a style: "eva 1", "eva 2". Lists only.

    .DESCRIPTION
    Compared exactly, because Terminal.app numbers only an exact-name
    collision: 'Forest 1' can never be an import of 'forest'. A name proves
    nothing about who made it -- Terminal.app's Duplicate Profile names a copy
    of 'eva' 'eva 1' too -- so what `tstyles profiles -Clean` deletes comes
    from the copies record, and this lists the rest.
    #>
    [CmdletBinding()]
    param([string[]]$InstalledName, [string[]]$StyleName)

    if (-not $PSBoundParameters.ContainsKey('InstalledName')) {
        $InstalledName = @(Get-AppleTerminalSettingsSetName)
    }
    if (-not $PSBoundParameters.ContainsKey('StyleName')) {
        $StyleName = @(Get-AvailableStyles | ForEach-Object { $_.Name })
    }

    @(foreach ($n in $InstalledName) {
        $m = [regex]::Match($n, '^(?<base>.+?) (?<num>\d+)$')
        if (-not $m.Success) { continue }
        if (@($StyleName) -cnotcontains $m.Groups['base'].Value) { continue }
        [pscustomobject]@{ Name = $n; Base = $m.Groups['base'].Value }
    })
}

function Invoke-TerminalStyleProfiles {
    <#
    .SYNOPSIS
    `tstyles profiles` -- what this tool has left in Terminal.app, and a way out
    for what it can prove it made.
    #>
    [CmdletBinding()]
    param([switch]$Clean, [switch]$Yes)

    if ((Get-TStylesPlatform) -ne 'MacOS') {
        Write-Host ""
        Write-Host "  Terminal.app profiles are a macOS thing; there are none to show here." -ForegroundColor Gray
        Write-Host ""
        return
    }

    $installed = @(Get-AppleTerminalSettingsSetName)
    if ($installed.Count -eq 0) {
        Write-Host ""
        Write-Host "  Could not ask Terminal.app for its profiles." -ForegroundColor Yellow
        Write-Host "  It may not be running, or osascript may be unavailable." -ForegroundColor DarkGray
        Write-Host ""
        return
    }
    Sync-AppleTerminalRecord -Installed $installed

    $styles     = @(Get-AvailableStyles | ForEach-Object { $_.Name })
    $mine       = @($installed | Where-Object { $styles -ccontains $_ })
    $copyRecord = Get-AppleTerminalImportRecord -Copies
    $recorded   = @($installed | Where-Object { @($copyRecord.Keys) -ccontains $_ -and
                                                 [regex]::IsMatch($_, '^.+ \d+$') })
    $unrecorded = @(Get-AppleTerminalDuplicateProfile -InstalledName $installed -StyleName $styles |
                    Where-Object { $recorded -cnotcontains $_.Name } | ForEach-Object { $_.Name })

    Write-Host ""
    Write-Host "Terminal.app profiles named after a style:" -ForegroundColor Cyan
    Write-Host ""
    foreach ($n in ($mine | Sort-Object)) { Write-Host ("    {0}" -f $n) }

    if ($recorded.Count -eq 0 -and $unrecorded.Count -eq 0) {
        Write-Host ""
        Write-Host "  No numbered copies." -ForegroundColor Gray
        Write-Host ""
        return
    }
    if ($recorded.Count -gt 0) {
        Write-Host ""
        Write-Host "Numbered copies TerminalStyles recorded making:" -ForegroundColor Yellow
        Write-Host ""
        foreach ($n in ($recorded | Sort-Object)) { Write-Host ("    {0}" -f $n) -ForegroundColor Yellow }
    }
    if ($unrecorded.Count -gt 0) {
        Write-Host ""
        Write-Host "Numbered profiles named after a style that TerminalStyles has no record of making:" -ForegroundColor Yellow
        Write-Host ""
        foreach ($n in ($unrecorded | Sort-Object)) { Write-Host ("    {0}" -f $n) -ForegroundColor Yellow }
        Write-Host ""
        Write-Host "  TerminalStyles never deletes these. Terminal.app numbers a copy you make with" -ForegroundColor DarkGray
        Write-Host "  Duplicate Profile the way it numbers a second import -- a copy of 'eva' is" -ForegroundColor DarkGray
        Write-Host "  'eva 1' -- and copies made before TerminalStyles kept this record have none, so nothing" -ForegroundColor DarkGray
        Write-Host "  tells its copies from yours. Delete any you do not want in Terminal's" -ForegroundColor DarkGray
        Write-Host "  Settings > Profiles." -ForegroundColor DarkGray
    }
    Write-Host ""

    if (-not $Clean) {
        if ($recorded.Count -gt 0) {
            Write-Host "  Remove them with: tstyles profiles -Clean (it keeps your default and startup profile)." -ForegroundColor DarkGray
        }
        Write-Host "  The unnumbered profiles above are left alone -- one of them may be yours." -ForegroundColor DarkGray
        Write-Host ""
        return
    }

    if ($recorded.Count -eq 0) {
        Write-Host "  Nothing for -Clean to delete: it deletes only numbered copies TerminalStyles" -ForegroundColor Gray
        Write-Host "  recorded making." -ForegroundColor Gray
        Write-Host ""
        return
    }

    # Kept: the default or startup profile (Terminal.app moves those, and every
    # tab, off a profile it deletes), one it will not say about, and one with a
    # case-variant beside it, since a delete by name may not tell them apart.
    $kept = @()
    $doomed = @()
    foreach ($n in ($recorded | Sort-Object)) {
        $variant = @($installed | Where-Object { $_ -ieq $n -and $_ -cne $n })
        if ($variant.Count -gt 0) {
            $kept += ("    {0} -- Terminal.app also has '{1}', and a delete by name may not tell them apart" -f $n, $variant[0])
            continue
        }
        $use = Get-AppleTerminalSettingsSetUse -Name $n
        if (-not $use.Answered) {
            $kept += ("    {0} -- Terminal.app did not say whether it is your default or startup profile" -f $n)
        } elseif ($use.Default) {
            $kept += ("    {0} -- your default profile" -f $n)
        } elseif ($use.Startup) {
            $kept += ("    {0} -- your startup profile" -f $n)
        } else {
            $doomed += $n
        }
    }
    if ($kept.Count -gt 0) {
        Write-Host "-Clean keeps these copies TerminalStyles recorded making:" -ForegroundColor Cyan
        foreach ($k in $kept) { Write-Host $k -ForegroundColor Gray }
        Write-Host ""
    }
    if ($doomed.Count -eq 0) {
        Write-Host "  So nothing will be deleted." -ForegroundColor Gray
        Write-Host ""
        return
    }

    Write-Host ("This will DELETE {0} Terminal.app profile(s), numbered copies TerminalStyles recorded making:" -f $doomed.Count) -ForegroundColor Yellow
    foreach ($n in $doomed) { Write-Host ("  - {0}" -f $n) -ForegroundColor Red }
    Write-Host "  - Nothing else is deleted: not the unnumbered profiles, not a numbered one" -ForegroundColor Gray
    Write-Host "    TerminalStyles has no record of making, and not your default or startup profile." -ForegroundColor Gray
    Write-Host "  - A window or tab open on one of them switches to your default profile." -ForegroundColor Gray
    Write-Host ""
    if (-not (Confirm-Action -Question 'Delete them? [y/N]' -Yes:$Yes `
                -Consequence ("deletes {0} Terminal.app profile(s)" -f $doomed.Count))) {
        Write-Host "  Cancelled." -ForegroundColor Gray
        return
    }

    $gone = 0
    foreach ($n in $doomed) {
        if (Remove-AppleTerminalSettingsSet -Name $n) {
            Write-Host ("  Removed {0}" -f $n) -ForegroundColor Green
            Set-AppleTerminalImportRecord -Copies -Name $n -Remove
            $gone++
        } else {
            Write-Host ("  ! could not confirm {0} was removed" -f $n) -ForegroundColor Red
        }
    }
    Write-Host ""
    Write-Host ("  Terminal.app confirmed {0} of {1} removed." -f $gone, $doomed.Count) -ForegroundColor Cyan
    if ($gone -lt $doomed.Count) {
        Write-Host "  Run tstyles profiles to see which are still listed." -ForegroundColor DarkGray
    }
    Write-Host ""
}
