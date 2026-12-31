# tune.ps1 -- `tstyles tune`: the live editor and the style it materialises.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
#
# Five knobs, split by what each can actually do. Brightness and saturation
# retint live over OSC on every terminal. Opacity and font can only be previewed
# on Windows Terminal, by writing a scratch style and running the REAL merge
# against it -- so the preview cannot drift from an apply. Off Windows Terminal
# they are recorded in the saved style and nothing there can show them.
#
# Save-TunedStyle materialises a full style, not a diff: it lands in the user
# styles dir and is thereafter indistinguishable from a hand-written one.

function New-TunedThemeObject {
    # Builds the theme.json object for a tuned style: base theme.json (or {})
    # with colorScheme/opacity/font overridden. Preserves font.weight and the
    # backgroundImage placeholder. Shared by Save-TunedStyle and the live
    # preview so the saved result matches what was previewed.
    param(
        [Parameter(Mandatory)][string]$BaseStyleDir,
        [Parameter(Mandatory)][string]$ColorScheme,
        [Nullable[int]]$Opacity,
        [string]$FontFace,
        [Nullable[int]]$FontSize
    )
    $theme = $null
    try { $theme = Read-StyleJson -StyleDir $BaseStyleDir -FileName 'theme.json' -NoScene } catch { $theme = $null }

    # A base theme.json that is empty, truncated, or holds a bare JSON scalar
    # or array parses to something Add-Member cannot extend. Those failures are
    # non-terminating, so the function used to sail on and hand back $null --
    # which ConvertTo-Json writes out as the four characters `null`. The saved
    # style then had no colorScheme, no opacity and no font, while the tuner
    # reported "Style applied": on Windows Terminal that is a profile pointing
    # at nothing, with an orphaned scheme beside it. Falling back to an empty
    # object costs only the base's backgroundImage placeholder and font.weight,
    # and everything the tuner actually sets is written.
    if ($theme -isnot [System.Management.Automation.PSCustomObject]) {
        $theme = [pscustomobject]@{}
    }

    $theme | Add-Member -NotePropertyName colorScheme -NotePropertyValue $ColorScheme -Force

    # A knob is unset only when the base has no value for it that can be used, so
    # it is taken out. With neither font knob set, the base's font stays as it is.
    if ($null -ne $Opacity) {
        $theme | Add-Member -NotePropertyName opacity -NotePropertyValue ([int]$Opacity) -Force
    } else {
        $theme.PSObject.Properties.Remove('opacity')
    }

    # The same guard the outer object gets above, one level down. `font` is a
    # user-writable key in a user-writable file (README documents theme.json as
    # optional and hand-authorable), so it can perfectly well hold a string, a
    # number, an array or null -- e.g. {"font":"Menlo"}. Add-Member then hangs
    # `face` and `size` off that scalar as ADAPTED members, which ConvertTo-Json
    # does not serialise: the saved style kept the bogus value and carried
    # neither of the tuner's two font knobs, while the tuner reported the save
    # succeeded and had shown the chosen font on screen the whole time.
    if ($FontFace -or $null -ne $FontSize) {
        $font = if ($theme.PSObject.Properties.Match('font').Count) { $theme.font } else { $null }
        if ($font -isnot [System.Management.Automation.PSCustomObject]) { $font = [pscustomobject]@{} }
        if ($FontFace) { $font | Add-Member -NotePropertyName face -NotePropertyValue $FontFace -Force }
        else           { $font.PSObject.Properties.Remove('face') }
        if ($null -ne $FontSize) { $font | Add-Member -NotePropertyName size -NotePropertyValue ([int]$FontSize) -Force }
        else                     { $font.PSObject.Properties.Remove('size') }
        $theme | Add-Member -NotePropertyName font -NotePropertyValue $font -Force
    }
    return $theme
}


function Test-SameStyleDirectory {
    <#
    .SYNOPSIS
    Do two style paths name the same directory, as the HOST FILESYSTEM sees it?

    .DESCRIPTION
    Carved out as a pure function for the same reason Get-PickerViewport was: the
    decision is one line of subtlety that cannot be tested through its caller.
    Save-TunedStyle's effect here is "copy prompt.sh, or don't", and the case that
    matters -- styles/Eva versus styles/eva -- is not even expressible on the
    macOS and Windows filesystems the test suite mostly runs on, where the two
    are one directory. Mock Get-TStylesPlatform and ask this instead.

    Case sensitivity follows the platform, not PowerShell. -eq is case-insensitive
    everywhere, so on Linux a "Save as Eva" from a base at styles/eva looked like
    the same directory and skipped the prompt.sh copy into what was really a brand
    new style, costing it the zsh/bash prompt entirely.

    Returns $false on any path it cannot resolve: the copies this guards are
    idempotent, so a wrong $false costs a redundant write and a wrong $true costs
    a missing prompt.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$A,
        [Parameter(Mandatory)][AllowEmptyString()][string]$B
    )

    if (-not $A -or -not $B) { return $false }
    try {
        $sep = [System.IO.Path]::DirectorySeparatorChar
        $fa = [System.IO.Path]::GetFullPath($A).TrimEnd($sep)
        $fb = [System.IO.Path]::GetFullPath($B).TrimEnd($sep)

        # Identical spellings are the same directory on every filesystem, and
        # this is the overwhelmingly common case -- answer it without touching
        # the disk.
        if ([string]::Equals($fa, $fb, [System.StringComparison]::Ordinal)) { return $true }

        # They differ only in case (or not at all in a way that matters), so the
        # answer depends on the VOLUME, not the platform. Inferring it from
        # Get-TStylesPlatform -- Ordinal on Linux, OrdinalIgnoreCase elsewhere --
        # is wrong wherever a non-Linux volume is case-sensitive: case-sensitive
        # APFS (chosen at format time), a Windows directory flagged with
        # `fsutil file setCaseSensitiveInfo`, or a case-sensitive network mount.
        # There styles/Retro and styles/retro are two real directories, this
        # answered $true, and a Save-As differing from its base only in case
        # skipped the prompt.sh copy -- so the brand-new style shipped with no
        # zsh/bash prompt at all, silently, and the collision prompt never fired
        # because the destination genuinely did not exist.
        #
        # So ask the filesystem instead. A wrong answer here is cheap in one
        # direction only (see the .SYNOPSIS), and any probe failure falls back
        # to the platform guess rather than throwing.
        if (-not [string]::Equals($fa, $fb, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        return (Test-PathCaseInsensitive -Path $fa -Other $fb)
    } catch { return $false }
}

function Test-PathCaseInsensitive {
    <#
    .SYNOPSIS
    Do two paths differing only in case resolve to the same directory on THIS volume?

    .DESCRIPTION
    Both paths are assumed already normalised and OrdinalIgnoreCase-equal. The
    probe is the only reliable answer: filesystem case sensitivity is a property
    of the volume, not of the operating system.

    Asks whichever of the two exists whether the other spelling reaches the same
    thing. Falls back to the platform's usual default when neither exists or the
    probe throws -- Ordinal on Linux, OrdinalIgnoreCase elsewhere -- which is the
    behaviour this replaced.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Other
    )

    try {
        $pExists = Test-Path -LiteralPath $Path
        $oExists = Test-Path -LiteralPath $Other
        # Both spellings resolve. Whether they resolve to ONE directory is
        # answered by canonicalising each and comparing Ordinal.
        #
        # Not by comparing (Get-Item).FullName, which is what this did first:
        # that only works on .NET Core, where the provider hands back the name
        # as the directory actually spells it. On .NET Framework -- Windows
        # PowerShell 5.1, which this module supports and CI covers -- FullName
        # echoes the caller's own casing straight back, so the two spellings
        # compared UNEQUAL on plain NTFS and the probe reported a
        # case-sensitive volume on the most case-insensitive one there is.
        # Green on pwsh 7 and red on 5.1, on the same machine and the same
        # directory.
        if ($pExists -and $oExists) {
            $cp = Get-CanonicalPathCase -Path $Path
            $co = Get-CanonicalPathCase -Path $Other
            if ($cp -and $co) {
                return [string]::Equals($cp, $co, [System.StringComparison]::Ordinal)
            }
        }
        if ($pExists -or $oExists) { return $false }
    } catch { }

    return ((Get-TStylesPlatform) -ne 'Linux')
}

function Get-CanonicalPathCase {
    <#
    .SYNOPSIS
    A path spelled the way the filesystem spells it, or $null if it cannot be walked.

    .DESCRIPTION
    Rebuilds the path one segment at a time from the names its parent directory
    actually lists, which is the only spelling both PowerShell engines agree
    on. There is no framework call for this: [Path]::GetFullPath does not touch
    the disk, and Get-Item's FullName is canonical only on .NET Core.

    An exact (Ordinal) match for a segment always wins over a case-insensitive
    one. That is what keeps the answer right on a case-SENSITIVE volume, where
    `eva` and `Eva` are two real entries and matching case-insensitively could
    otherwise canonicalise both onto whichever the listing happened to yield
    first -- turning two directories into one, which is the failure this whole
    function exists to prevent.

    Returns $null when any segment cannot be listed or matched; callers treat
    that as "cannot tell" and fall back.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        $root = [System.IO.Path]::GetPathRoot($full)
        if (-not $root) { return $null }

        $rest = $full.Substring($root.Length)
        $segments = $rest.Split([char[]]@('/', '\'), [System.StringSplitOptions]::RemoveEmptyEntries)
        if ($segments.Count -eq 0) { return $root }

        $cur = $root
        foreach ($seg in $segments) {
            $entries = @(Get-ChildItem -LiteralPath $cur -Force -ErrorAction Stop)
            $match = $entries | Where-Object {
                [string]::Equals($_.Name, $seg, [System.StringComparison]::Ordinal)
            } | Select-Object -First 1
            if (-not $match) {
                $match = $entries | Where-Object {
                    [string]::Equals($_.Name, $seg, [System.StringComparison]::OrdinalIgnoreCase)
                } | Select-Object -First 1
            }
            if (-not $match) { return $null }
            $cur = Join-Path $cur $match.Name
        }
        return $cur
    } catch { return $null }
}

function Get-StyleSchemeFingerprint {
    <#
    .SYNOPSIS
    A stable fingerprint of a style's scheme.json, or $null if it cannot be read.

    .DESCRIPTION
    tune.json records one at save time. It is the base's when the colours were
    measured from the base, and the style's own when they were not: that is the
    mark Resolve-TuneSeed reads, to open the style at brightness 0 and saturation
    0 on the colours it has.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$StyleDir)

    $schemePath = Join-Path $StyleDir 'scheme.json'
    if (-not (Test-Path -LiteralPath $schemePath)) { return $null }
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $hash = $sha.ComputeHash([System.IO.File]::ReadAllBytes($schemePath))
            return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
        } finally { $sha.Dispose() }
    } catch { return $null }
}

function Get-TuneSavePlan {
    <#
    .SYNOPSIS
    What a tuner save will do to <DataRoot>/styles/<name>: what it writes, what
    it removes, and what of that is already there. Reads; writes nothing.

    .DESCRIPTION
    One decision, which the question before the save is rendered from
    (Get-TuneReplaceWarning) and which Save-TunedStyle carries out. Three places
    used to decide it, and none of them was the code the user was asked about:
    the Save-As question was asked only when the folder held a scheme.json, and
    was worded as though the folder were ANOTHER style even when it was the one
    being tuned, while the removal fired whenever the destination was not the
    opened style, style or not. So a Save As under the style's own name warned
    "Its background image goes with it" and kept it, and a folder holding a
    background.* but no scheme.json lost it with no question.

    Base and destination can be ONE directory -- an Overwrite of a style with
    no tune.json is its own base -- and then a copy from the base is a copy of a
    file onto itself. Compared the way the host filesystem compares
    (Test-SameStyleDirectory), not with -eq, which is case-insensitive: on Linux
    a Save As of `Eva` from styles/eva is a brand-new style.

    profile.ps1 and prompt.sh follow the base on every save: they are copies of
    the base's, and a replaced style keeping its own printed the wrong theme's
    banner under "will be REPLACED" (0.8.18). They are removed only from a folder
    that is a style (it has a scheme.json); a folder that is not one has nothing
    being replaced.

    Every background.*, meta.json and README.md are the style's OWN files, so
    they go only when the destination is ANOTHER style (Replacing). A replaced
    style's image outranks the base's inherited one and went on painting under
    the new colours (0.8.28); its meta.json kept its description in the list and
    picker. They are not carried from the base either: neither a base's
    description nor its README describes the tuned style. An Overwrite re-tune
    keeps all three -- a tuned style's base is another directory, so "the
    destination is not the base" is true on every brightness tweak.

    An omitted -OpenedStyleDir means "the destination is the style being
    tuned", the non-destructive answer.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SaveName,
        [Parameter(Mandatory)][string]$BaseStyleDir,
        [string]$OpenedStyleDir
    )
    $destDir   = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $SaveName
    $isStyle   = Test-Path -LiteralPath (Join-Path $destDir 'scheme.json')
    $sameStyle = (-not $OpenedStyleDir) -or (Test-SameStyleDirectory -A $destDir -B $OpenedStyleDir)
    $sameDir   = Test-SameStyleDirectory -A $destDir -B $BaseStyleDir
    $replacing = $isStyle -and -not $sameStyle
    $inDest    = { param($Name) Test-Path -LiteralPath (Join-Path $destDir $Name) }
    $hasScenes = Test-Path -LiteralPath (Join-Path $destDir 'scenes') -PathType Container

    $writes  = @('scheme.json', 'theme.json')
    $removes = @()
    if (Test-Path -LiteralPath (Join-Path $BaseStyleDir 'profile.ps1')) {
        $writes += 'profile.ps1'
    } elseif (-not $sameDir -and $isStyle -and (& $inDest 'profile.ps1')) {
        $removes += 'profile.ps1'
    }
    if (-not $sameDir) {
        if (Test-Path -LiteralPath (Join-Path $BaseStyleDir 'prompt.sh')) {
            $writes += 'prompt.sh'
        } elseif ($isStyle -and (& $inDest 'prompt.sh')) {
            $removes += 'prompt.sh'
        }
    }
    $writes += 'tune.json'
    if ($replacing) {
        $removes += @(Get-BackgroundFileIn -Directory $destDir -All | ForEach-Object { [System.IO.Path]::GetFileName($_) })
        foreach ($own in 'meta.json', 'README.md') {
            if (& $inDest $own) { $removes += $own }
        }
        # The replaced style's scenes are its own too, and a tuned style has
        # none. Left behind they went on answering for the new style: every
        # reader of a style with a scenes folder reads the scene it wears, so
        # under "will be REPLACED" the old night colours came back.
        if ($hasScenes) { $removes += 'scenes' }
    }

    $bundled = Join-Path (Join-Path (Join-Path $script:TStylesModuleRoot 'styles') $SaveName) 'scheme.json'
    return [pscustomobject]@{
        Name           = $SaveName
        DestDir        = $destDir
        # What it was decided for, so Save-TunedStyle can tell a plan made for
        # another base or another opened style from its own.
        BaseStyleDir   = $BaseStyleDir
        OpenedStyleDir = $OpenedStyleDir
        IsStyle        = [bool]$isStyle
        SameStyle      = [bool]$sameStyle
        Replacing      = [bool]$replacing
        # A save over the style being tuned changes its own files and leaves
        # its scenes alone; the question says so (Get-TuneReplaceWarning).
        KeepsScenes    = [bool]($isStyle -and $sameStyle -and $hasScenes)
        Writes         = $writes
        Removes        = $removes
        Overwrites     = @($writes | Where-Object { & $inDest $_ })
        ShadowsBundled = ((-not $isStyle) -and (Test-Path -LiteralPath $bundled))
    }
}

function Save-TunedStyle {
    # Materializes a tuned style into $DataRoot\styles\$SaveName\:
    #   scheme.json (adjusted colors, name = $SaveName)
    #   theme.json  (base theme + colorScheme/opacity/font overrides)
    #   profile.ps1 (the base's, only when it has one: every byte kept except
    #               the trailing CR/LF, which is trimmed, and an earlier
    #               `# tstyles-tuned:` line, which is removed; then one marker
    #               line. In a UTF-16 or UTF-32 file a code unit that does not
    #               decode becomes U+FFFD.)
    #   tune.json   (deltas + base name, for re-tuning)
    # and removes what Get-TuneSavePlan says a save over another style takes.
    param(
        [Parameter(Mandatory)]$AdjustedScheme,
        [Parameter(Mandatory)][string]$SaveName,
        [Parameter(Mandatory)][string]$BaseStyleDir,
        [Parameter(Mandatory)][string]$BaseName,
        # What tune.json records as this style's ancestor. Defaults to the base
        # the colours were measured from; it differs when they come from the
        # style itself and the link must survive.
        [string]$LineageBase,
        # The directory of the style the TUNER WAS OPENED ON, when the caller
        # has one. It answers a question $BaseStyleDir cannot: whether this save
        # is writing over SOMEONE ELSE'S style. A tuned style's base is a
        # different directory from the style itself, so "the destination is not
        # the base" is true on every ordinary re-tune as well -- keying the
        # background removal below on that would delete the user's hand-placed
        # image on a routine brightness tweak.
        #
        # Omitted means "assume the destination is the style being tuned", which
        # is the non-destructive answer.
        [string]$OpenedStyleDir,
        [int]$Brightness, [int]$Saturation, [Nullable[int]]$Opacity,
        [string]$FontFace, [Nullable[int]]$FontSize,
        # The plan the user was asked about (Get-TuneSavePlan), so the save does
        # what the question said. Computed here when absent or for another
        # folder, base or opened style.
        $Plan
    )
    $destDir = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $SaveName
    $samePlan = $Plan -and
        [string]::Equals("$($Plan.DestDir)", $destDir, [System.StringComparison]::Ordinal) -and
        [string]::Equals("$($Plan.BaseStyleDir)", $BaseStyleDir, [System.StringComparison]::Ordinal) -and
        [string]::Equals("$($Plan.OpenedStyleDir)", $OpenedStyleDir, [System.StringComparison]::Ordinal)
    if (-not $samePlan) {
        # Before the folder is made, so IsStyle is the folder as it was.
        $Plan = Get-TuneSavePlan -SaveName $SaveName -BaseStyleDir $BaseStyleDir -OpenedStyleDir $OpenedStyleDir
    }
    if (-not (Test-Path -LiteralPath $destDir)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    # Clone so the caller's object is not mutated (matches Get-AdjustedScheme's contract).
    $scheme = $AdjustedScheme.PSObject.Copy()
    $scheme | Add-Member -NotePropertyName name -NotePropertyValue $SaveName -Force
    [System.IO.File]::WriteAllText(
        (Join-Path $destDir 'scheme.json'),
        ($scheme | ConvertTo-Json -Depth 16),
        [System.Text.UTF8Encoding]::new($false))

    $theme = New-TunedThemeObject -BaseStyleDir $BaseStyleDir -ColorScheme $SaveName `
        -Opacity $Opacity -FontFace $FontFace -FontSize $FontSize
    [System.IO.File]::WriteAllText(
        (Join-Path $destDir 'theme.json'),
        ($theme | ConvertTo-Json -Depth 16),
        [System.Text.UTF8Encoding]::new($false))

    # What goes, as the question said (Get-TuneSavePlan). Silently on failure,
    # as before.
    foreach ($name in @($Plan.Removes)) {
        # `scenes` is the one folder a plan removes.
        Remove-Item -LiteralPath (Join-Path $destDir $name) -Force -Recurse:($name -eq 'scenes') -ErrorAction SilentlyContinue
    }

    # The Test-Path on the base means a save can only do less than its plan,
    # never more.
    $profileSrc = Join-Path $BaseStyleDir 'profile.ps1'
    $profileDst = Join-Path $destDir 'profile.ps1'
    if ((@($Plan.Writes) -contains 'profile.ps1') -and (Test-Path -LiteralPath $profileSrc)) {
        # The base's own bytes, plus one line: a per-style marker, so the
        # materialized profile is byte-distinct from the base's. Without it, where
        # the style record does not settle it, Get-CurrentStyleName -- which then
        # compares current-style.ps1 against each style's profile.ps1 and returns
        # the alphabetically-first match -- could attribute this tuned style to its
        # base. The marker is an inert comment (profile is dot-sourced).
        #
        # Through Read-RcFileText, and written back with its Encoding, because on an
        # Overwrite the base IS the destination: this reads the whole of a file the
        # user wrote and writes the whole of it back. Since the tuner shipped in
        # 0.3.0 this went through UTF-8 both ways: a byte that is not valid UTF-8
        # -- a profile saved in the ANSI code page -- came back as U+FFFD for good,
        # and a UTF-8 or UTF-16 byte-order mark was dropped, the mark Windows
        # PowerShell 5.1 needs to read UTF-8 text in a .ps1.
        $read = Read-RcFileText -Path $profileSrc
        # Strip any marker a previous save left, so re-tuning appends exactly one
        # rather than accumulating a line per save. Idempotent either way. CR and LF
        # only: on text read one byte per character a bare TrimEnd() also takes 0x85
        # and 0xA0, the last byte of a UTF-8 star or a-grave.
        $profileContent = [regex]::Replace($read.Text,
            '(\r?\n)?^[ \t]*#[ \t]*tstyles-tuned:.*$', '', 'Multiline').TrimEnd("`r", "`n")
        $marker = [Environment]::NewLine + "# tstyles-tuned: $SaveName" + [Environment]::NewLine
        # Read one byte per character, the text goes back out the same way, so the
        # marker goes in as the UTF-8 bytes it has always had. Unconverted, a name
        # that is not ASCII -- an Overwrite keeps the name of a folder the user
        # made -- would come out as Latin-1 bytes, and as '?' above U+00FF.
        $marker = ConvertTo-RcFileText -Text $marker -Encoding $read.Encoding
        # In place, not through a temp and a rename: truncate-and-write keeps the
        # file's mode and owner and writes through a symlink.
        [System.IO.File]::WriteAllText($profileDst, ($profileContent + $marker), $read.Encoding)
    }

    # The zsh/bash prompt, copied verbatim. It needs no per-style marker: unlike
    # profile.ps1, nothing byte-compares it to identify the active style. Without
    # this a tuned style has no shell prompt at all, so a zsh user who tunes
    # anything silently loses the banner and prompt while keeping the colors.
    $promptSrc = Join-Path $BaseStyleDir 'prompt.sh'
    if ((@($Plan.Writes) -contains 'prompt.sh') -and (Test-Path -LiteralPath $promptSrc)) {
        Copy-Item -LiteralPath $promptSrc -Destination (Join-Path $destDir 'prompt.sh') -Force
    }

    if (-not $LineageBase)    { $LineageBase    = $BaseName }

    # The base's fingerprint when the colours were measured from it; otherwise
    # the fingerprint of the scheme.json just written, which marks the style as
    # holding its own colours (Resolve-TuneSeed).
    $fingerprintDir = if ([string]::Equals($LineageBase, $BaseName, [System.StringComparison]::Ordinal)) { $BaseStyleDir } else { $destDir }

    $tune = [pscustomobject]@{
        schemaVersion = 1
        base          = $LineageBase
        baseFingerprint = (Get-StyleSchemeFingerprint -StyleDir $fingerprintDir)
        brightness    = $Brightness
        saturation    = $Saturation
    }
    if ($null -ne $Opacity)  { $tune | Add-Member -NotePropertyName opacity  -NotePropertyValue ([int]$Opacity) }
    if ($FontFace)           { $tune | Add-Member -NotePropertyName fontFace -NotePropertyValue $FontFace }
    if ($null -ne $FontSize) { $tune | Add-Member -NotePropertyName fontSize -NotePropertyValue ([int]$FontSize) }
    [System.IO.File]::WriteAllText(
        (Join-Path $destDir 'tune.json'),
        ($tune | ConvertTo-Json -Depth 8),
        [System.Text.UTF8Encoding]::new($false))

    return $destDir
}

function Complete-TuneSave {
    <#
    .SYNOPSIS
    The apply the tuner's save ends with, once Save-TunedStyle has written
    the style and the preview has come out of settings.json.

    .DESCRIPTION
    Carved out of Invoke-TerminalStyleTune for the reason
    Complete-PickerSettingsCommit was carved out of the picker: the tuner's
    body cannot be driven by a test (it returns when input or output is
    redirected), and what a save applies after the file changed is a
    decision a test must drive.

    -Session is the tuner's settings.json session, after its put-back
    (Restore-FilePreview -End), or $null off Windows Terminal; -SavedPath is
    where Save-TunedStyle wrote the style. -Result is a hashtable the caller
    owns: Applied says whether the style really went on, which gates the
    tuner's revert. It is set there rather than returned, so what
    Apply-StyleDirect writes to the pipeline reaches the caller as it did. A
    throw out of the apply leaves Applied $false.

    The style goes on the profile the session previewed, found by its guid
    under the name it has now (Resolve-WTSessionSaveTarget), by the rule the
    picker's Enter and the creator's save follow (Resolve-WTSessionTarget);
    it was applied by the name the tuner opened with, so a rename failed the
    save and a name swap styled another profile. Where that name would not
    reach the profile, nothing is applied. Saved and not applied, for that
    reason or because the apply gave up, the save says where the style is
    and how to apply it, in the creator's words
    (Write-SavedStyleNotAppliedNote).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]$Session,
        [Parameter(Mandatory)][string]$StyleName,
        [AllowNull()][string]$SavedPath,
        [Parameter(Mandatory)][hashtable]$Result
    )
    $Result.Applied = $false

    # -Target is a Windows Terminal profile name; off WT it is $null and the
    # apply resolves the host terminal itself.
    #
    # Applied gates the tuner's revert, so it has to mean "the style really
    # went on", not "we reached this line". A settings.json write that fails
    # is not a Write-Error: it throws out of Apply-StyleDirect, which leaves
    # the tuner's try before $applied is set, and its finally reverts. Its
    # other failure modes are Write-Error, which is non-terminating: setting
    # $applied unconditionally meant a failed apply skipped the OSC reset and
    # left the tuner's preview colors painted over an already-restored
    # settings.json. Filtered on Activity, not just "any error":
    # Apply-StyleDirect's three give-up paths are Write-Error + return, and
    # all three return before touching anything. An incidental
    # non-terminating error from a cmdlet further in (the Copy-Item/Remove-Item
    # that install current-style.ps1) means the style DID go on, so counting
    # it as failure would revert a good apply -- the opposite bug.
    $applyErr = $null
    $refused = $null
    if ($Session) {
        $goTo = Resolve-WTSessionSaveTarget -Session $Session
        $refused = $goTo.Reason
        if (-not $refused) { Apply-StyleDirect -StyleName $StyleName -Target $goTo.Name -ErrorVariable applyErr }
    } else { Apply-StyleDirect -StyleName $StyleName -ErrorVariable applyErr }
    $Result.Applied = (-not $refused) -and
        (-not @($applyErr | Where-Object { $_.CategoryInfo.Activity -eq 'Write-Error' }).Count)
    # The save landed: a record the failed put-back left would make the
    # next command call this a tuner closed without Enter.
    if ($Result.Applied -and $Session) {
        Remove-FilePreviewRecord -Kind WindowsTerminal -Path $Session.Path -SessionId $Session.Id
    }
    if (-not $Result.Applied) {
        Write-SavedStyleNotAppliedNote -Verb Saved -Name $StyleName -Path $SavedPath -Reason $refused
    }
}

function Get-TuneOverwriteChoice {
    <#
    .SYNOPSIS
    What "[1] Overwrite '<name>'" will do, and the note that says so.

    .DESCRIPTION
    Two questions, not one, and folding them into a single Test-Path made the
    label false on the layout most users have.

    Replaces -- is there a file where Save-TunedStyle is about to write? That is
    a question about the DESTINATION, $DataRoot/styles/<name>/scheme.json, and it
    is what gates the "cannot be undone" y/N. It is right in both layouts and is
    left exactly as it was.

    Note -- whose style is that? Get-StyleOrigin's question, and on a BOOTSTRAP
    install (module root == data root) the two answers disagree. A shipped style
    sits in the destination directory, so the gate fires correctly while the
    label said "(REPLACES your saved style)" about a style the user had never
    touched -- and the "(shadows the bundled style)" branch, whose own comment
    promises the original "comes back if the user copy is deleted", is
    unreachable there: there is no second directory to come back from. Measured
    on a real pty: the same four keypresses produce a true statement on the
    PSGallery layout and a false possessive on the one install.sh gives everyone
    else.

    Answering with Get-StyleOrigin ALONE would be worse than the defect: it
    reports 'bundled' for exactly the destructive one-root case, so the user
    would lose the warning and the y/N gate as well as being told the original
    was safe. Hence two fields.

    Replaces now feeds the label only. The y/N is .Question, rendered from .Plan
    (Get-TuneSavePlan), the plan the save then carries out; it is $null when
    the save touches nothing that is there.

    -Claim / -RootsAreOne are Get-StyleOrigin's seams, forwarded so a test can
    drive both layouts without building two installs.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir,
        # The style the colours come from; the style itself unless it is tuned.
        [string]$BaseStyleDir,
        $Claim = '__unset__',
        $RootsAreOne = $null
    )

    if (-not $BaseStyleDir) { $BaseStyleDir = $StyleDir }
    $plan     = Get-TuneSavePlan -SaveName $StyleName -BaseStyleDir $BaseStyleDir -OpenedStyleDir $StyleDir
    $replaces = $plan.IsStyle
    $origin   = Get-StyleOrigin -Name $StyleName -StyleDir $StyleDir -Claim $Claim -RootsAreOne $RootsAreOne

    $note =
        if (-not $replaces) {
            # Nothing at the destination: the save CREATES the user copy and the
            # original stays where it is. Only a style resolved out of the module
            # root can be in this state, but say the weaker thing if it ever is not.
            if ($origin -eq 'bundled') { '(shadows the bundled style)' }
            else { "(saves '$StyleName' in your styles dir)" }
        } elseif ($origin -eq 'bundled') {
            # One root: the shipped style IS the destination. `tstyles update`
            # will not put it back either -- Sync-InstallTree skips a style
            # directory carrying tune.json -- so there is nothing to fall back to
            # until that directory is deleted.
            "(REPLACES the bundled '$StyleName' -- no copy to fall back to)"
        } elseif ($origin -eq 'unknown') {
            # No usable manifest, one root: ownership cannot be proved either way,
            # so claim neither. What is certain is that the name has one provider.
            "(REPLACES '$StyleName' -- nothing else provides that name)"
        } else {
            '(REPLACES your saved style)'
        }

    return [pscustomobject]@{
        Replaces = [bool]$replaces
        Origin   = $origin
        Note     = $note
        Plan     = $plan
        Question = (Get-TuneReplaceWarning -Plan $plan)
    }
}

function Get-TuneReplaceWarning {
    <#
    .SYNOPSIS
    The question asked before a tuner save, or $null when it loses nothing.

    .DESCRIPTION
    Rendered from the plan Save-TunedStyle carries out (Get-TuneSavePlan), so
    it cannot promise more than the save does, or less: a prompt that bounds
    itself is entitled to be read as complete. Over another style it names the
    style's own files that go with it; onto the style being tuned it says only
    that it is replaced; in a folder that is not a style it names the files it
    overwrites. -IncludeShadow adds the bundled-shadow sentence, which Save As
    asks and [1] Overwrite puts in its label instead.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Plan,
        [switch]$IncludeShadow
    )

    $name  = $Plan.Name
    $parts = @()
    if ($Plan.IsStyle) {
        $sentence = if ($Plan.SameStyle) { "'$name' will be replaced and cannot be undone." }
                    else                 { "'$name' already exists and will be REPLACED." }
        # Every file the save removes, so the question says no less than the
        # save does: a re-tune from a base with no profile.ps1 removes the
        # style's own.
        $removes = @($Plan.Removes)
        $images  = @($removes | Where-Object { $_ -like 'background.*' }).Count
        $items   = @()
        if ($images -eq 1) { $items += 'background image' } elseif ($images -gt 1) { $items += 'background images' }
        foreach ($own in 'profile.ps1', 'prompt.sh', 'meta.json', 'README.md', 'scenes') { if ($removes -contains $own) { $items += $own } }
        if ($items.Count) {
            $verb = if ($items.Count -eq 1 -and $images -le 1 -and $items[0] -ne 'scenes') { 'goes' } else { 'go' }
            $sentence += " Its $(Join-TuneNameList $items) $verb with it."
        }
        if ($Plan.PSObject.Properties['KeepsScenes'] -and $Plan.KeepsScenes) {
            $sentence += " Its scenes are kept: only its own (day) colours change."
        }
        $parts += $sentence
    } elseif (@($Plan.Overwrites).Count) {
        $over = @($Plan.Overwrites)
        $pronoun = if ($over.Count -eq 1) { 'it' } else { 'them' }
        $parts += "A folder named '$name' already holds $(Join-TuneNameList $over), and saving there overwrites $pronoun."
    }
    if ($IncludeShadow -and $Plan.ShadowsBundled) {
        $parts += "That shadows bundled '$name'."
    }
    if (-not $parts.Count) { return $null }
    return "  $($parts -join ' ') Continue? [y/N]"
}

function Join-TuneNameList {
    # 'a', 'a and b', 'a, b and c'.
    param([string[]]$Items)
    if ($Items.Count -le 1) { return ($Items -join '') }
    return (($Items[0..($Items.Count - 2)] -join ', ') + ' and ' + $Items[-1])
}

function Get-TunedBaseDir {
    # The directory of the style $StyleDir's tune.json names as its base, when
    # that resolves to a DIFFERENT directory; else $null (not tuned, base gone,
    # malformed tune.json, or a style tuned in place as its own base). The one
    # copy of the tune.json hop the background resolver, Test-StyleResolved and
    # the absence reader all take. Compared the way the host filesystem
    # compares -- see Test-SameStyleDirectory.
    param([Parameter(Mandatory)][string]$StyleDir)
    $tuneFile = Join-Path $StyleDir 'tune.json'
    if (-not (Test-Path -LiteralPath $tuneFile)) { return $null }
    try {
        $tune = [System.IO.File]::ReadAllText($tuneFile, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    } catch { return $null }
    if (-not $tune -or -not $tune.base) { return $null }
    $baseDir = Get-StyleDir -StyleName $tune.base
    if (-not $baseDir -or (Test-SameStyleDirectory -A $baseDir -B $StyleDir)) { return $null }
    return $baseDir
}

function Get-TunedBaseBackground {
    # If $StyleDir is a tuned style (tune.json with a 'base'), resolve and
    # return the base style's background (with the base's own lazy-fetch).
    # $null if not tuned / base missing / base has no background. Strictly one
    # hop: the base is resolved with -NoInherit, so cyclic tune.json (A->B->A)
    # cannot recurse.
    param([Parameter(Mandatory)][string]$StyleDir, [switch]$NoFetch)
    $baseDir = Get-TunedBaseDir -StyleDir $StyleDir
    if (-not $baseDir) { return $null }
    return Get-StyleBundledBackground -StyleDir $baseDir -NoInherit -NoScene -NoFetch:$NoFetch
}

function Test-TuneAdjustmentsHold {
    # Does the base's scheme, adjusted, paint what the style's own scheme paints?
    # Compared as the packet each would send, so a base rewritten with the same
    # colours still counts.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)][string]$BaseDir,
        [int]$Brightness,
        [int]$Saturation
    )

    try {
        # -NoScene, here and at every read in this file: the tuner works on a
        # style's OWN files. A base that has scenes would otherwise be compared
        # by whatever scene it last wore, and a style tuned at night reopened
        # by day with its sliders at 0.
        $style = Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json' -NoScene
        $base  = Read-StyleJson -StyleDir $BaseDir  -FileName 'scheme.json' -NoScene
        if ($null -eq $style -or $null -eq $base) { return $false }
        $own  = Get-SchemeOscPacket -Scheme $style
        $made = Get-SchemeOscPacket -Scheme (Get-AdjustedScheme -Scheme $base -Brightness $Brightness -Saturation $Saturation)
    } catch [System.IO.IOException], [System.UnauthorizedAccessException] {
        # A lock or a permission says nothing about the colours, and dropping
        # the adjustments over one would lose them.
        return $true
    } catch {
        # Not JSON: the tuner could not open on that base.
        return $false
    }
    return [string]::Equals($made, $own, [System.StringComparison]::Ordinal)
}

function ConvertTo-TuneNumber {
    # A number a style or tune.json sets, or $null. [int] makes 0 of $null, $false
    # and a blank string, and 0 is a real opacity, so they are ruled out first.
    param($Value)
    if ($Value -is [bool] -or [string]::IsNullOrWhiteSpace("$Value")) { return $null }
    try { return [int]$Value } catch { return $null }
}

function ConvertTo-TuneText {
    # A font face a style or tune.json sets, or $null.
    param($Value)
    if ($Value -is [string] -and $Value -ne '') { return $Value }
    return $null
}

function Get-StyleThemeKnobs {
    # The opacity, font face and font size a style's theme.json sets, each $null
    # when it does not. Never throws.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$StyleDir)

    $out = [pscustomobject]@{ Opacity = $null; FontFace = $null; FontSize = $null }
    try {
        if (-not (Test-Path -LiteralPath (Join-Path $StyleDir 'theme.json'))) { return $out }
        $t = Read-StyleJson -StyleDir $StyleDir -FileName 'theme.json' -NoScene
        if ($t -isnot [System.Management.Automation.PSCustomObject]) { return $out }
        if ($t.PSObject.Properties.Match('opacity').Count) { $out.Opacity = ConvertTo-TuneNumber $t.opacity }
        if ($t.PSObject.Properties.Match('font').Count -and
            $t.font -is [System.Management.Automation.PSCustomObject]) {
            if ($t.font.PSObject.Properties.Match('face').Count) { $out.FontFace = ConvertTo-TuneText $t.font.face }
            if ($t.font.PSObject.Properties.Match('size').Count) { $out.FontSize = ConvertTo-TuneNumber $t.font.size }
        }
    } catch { }
    return $out
}

function Step-TuneNumber {
    # One press on a number knob. An unset value becomes -Start whichever way it
    # is pressed; a set one moves by -Step and stays between -Min and -Max.
    [CmdletBinding()]
    param(
        [AllowNull()][Nullable[int]]$Value,
        [Parameter(Mandatory)][int]$Step,
        [Parameter(Mandatory)][int]$Min,
        [Parameter(Mandatory)][int]$Max,
        [int]$Start
    )
    if ($null -eq $Value) { return [int]$Start }
    return [int][Math]::Max($Min, [Math]::Min($Max, [int]$Value + $Step))
}

function Get-TuneFontStop {
    # The faces the font knob visits, in order. '' is "not set", and comes first
    # when the style sets no font. Always an array.
    [CmdletBinding()]
    param([string]$Face)

    # Not wrapped in @(): Get-MonospaceFontList returns its list as one object,
    # and @() nests it instead of flattening it.
    $list = Get-MonospaceFontList -Current $Face
    $stops = [System.Collections.Generic.List[string]]::new()
    if (-not $Face) { $stops.Add('') }
    foreach ($f in $list) { $stops.Add([string]$f) }
    return ,$stops.ToArray()
}

function Step-TuneFontFace {
    # One press on the font knob: the stop after (or before) the current one,
    # wrapping round.
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Face,
        [Parameter(Mandatory)][AllowEmptyString()][string[]]$Stops,
        [Parameter(Mandatory)][int]$Step
    )
    if ($Stops.Count -eq 0) { return $Face }
    $at = [Math]::Max(0, [array]::IndexOf($Stops, $Face))
    $to = (($at + $Step) % $Stops.Count + $Stops.Count) % $Stops.Count
    return [string]$Stops[$to]
}

function Get-TuneKnobRow {
    # The five rows of the tuner's menu, top to bottom. A knob nobody set shows
    # (not set).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int]$Brightness,
        [Parameter(Mandatory)][int]$Saturation,
        [AllowNull()][Nullable[int]]$Opacity,
        [AllowEmptyString()][string]$FontFace,
        [AllowNull()][Nullable[int]]$FontSize
    )
    $bar = {
        param([int]$Value, [int]$Min, [int]$Max)
        $width = 10
        $pos = [int][Math]::Round(($Value - $Min) / [double]($Max - $Min) * ($width - 1))
        $pos = [Math]::Max(0, [Math]::Min($width - 1, $pos))
        $cells = (1..$width | ForEach-Object { if (($_ - 1) -eq $pos) { 'o' } else { '-' } }) -join ''
        return "[$cells]"
    }
    $row = {
        param([string]$Label, [string]$Display, [string]$Value)
        [pscustomobject]@{ Label = $Label; Display = $Display; Value = $Value }
    }
    $unset = '(not set)'
    & $row 'Brightness' (& $bar $Brightness -100 100) ('{0:+#;-#;0}' -f $Brightness)
    & $row 'Saturation' (& $bar $Saturation -100 100) ('{0:+#;-#;0}' -f $Saturation)
    if ($null -eq $Opacity) { & $row 'Opacity' $unset '' }
    else                    { & $row 'Opacity' (& $bar ([int]$Opacity) 0 100) "$Opacity%" }
    & $row 'Font face' $(if ($FontFace) { "< $FontFace >" } else { "< $unset >" }) ''
    if ($null -eq $FontSize) { & $row 'Font size' $unset '' }
    else                     { & $row 'Font size' (& $bar ([int]$FontSize) 6 36) "$FontSize" }
}

function Resolve-TuneSeed {
    # The working base and the starting knobs for `tstyles tune`. The tuner opens
    # on the colours the style has now, and takes the saved brightness and
    # saturation back only when the base plus them gives exactly those colours.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir
    )

    $seed = [pscustomobject]@{
        BaseName = $StyleName; BaseDir = $StyleDir
        Brightness = 0; Saturation = 0; Opacity = $null; FontFace = $null; FontSize = $null
        # The base the style descends from when its colours are measured from
        # itself: a save keeps the link, and the background comes through it.
        LineageBase = $null
        # The recorded base does not resolve.
        BaseMissing = $false
        # A recorded brightness or saturation that is not 0 was left behind, and
        # the base they were measured from.
        AdjustmentsDropped = $false
        RecordedBase = $null
        # tune.json is there and gives no base, or a brightness or saturation that is not a number.
        TuneUnusable = $false
    }
    $seededFromTune = $false

    $tuneFile = Join-Path $StyleDir 'tune.json'
    if (Test-Path -LiteralPath $tuneFile) {
        try {
            $tune = [System.IO.File]::ReadAllText($tuneFile, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $has = {
                param([string]$Prop)
                ($tune.PSObject.Properties.Match($Prop).Count -gt 0) -and ($null -ne $tune.$Prop)
            }
            if (-not $tune.base) {
                $seed.TuneUnusable = $true
            } else {
                $b = if (& $has 'brightness') { [int]$tune.brightness } else { 0 }
                $s = if (& $has 'saturation') { [int]$tune.saturation } else { 0 }
                $resolvedBaseDir = Get-StyleDir -StyleName $tune.base
                $baseIsSelf = $resolvedBaseDir -and (Test-SameStyleDirectory -A $resolvedBaseDir -B $StyleDir)
                # A save made on the style's own colours records their fingerprint.
                $recordedFp = [string]$tune.baseFingerprint
                $marked = [bool]($recordedFp -and
                    [string]::Equals($recordedFp, (Get-StyleSchemeFingerprint -StyleDir $StyleDir), [System.StringComparison]::Ordinal))

                if ($resolvedBaseDir -and -not $baseIsSelf -and -not $marked -and
                    (Test-TuneAdjustmentsHold -StyleDir $StyleDir -BaseDir $resolvedBaseDir -Brightness $b -Saturation $s)) {
                    $own  = Get-StyleThemeKnobs -StyleDir $StyleDir
                    $from = Get-StyleThemeKnobs -StyleDir $resolvedBaseDir
                    $tuned = [pscustomobject]@{
                        Opacity  = ConvertTo-TuneNumber $(if ($tune.PSObject.Properties.Match('opacity').Count)  { $tune.opacity }  else { $null })
                        FontFace = ConvertTo-TuneText   $(if ($tune.PSObject.Properties.Match('fontFace').Count) { $tune.fontFace } else { $null })
                        FontSize = ConvertTo-TuneNumber $(if ($tune.PSObject.Properties.Match('fontSize').Count) { $tune.fontSize } else { $null })
                    }
                    $pick = {
                        param([string]$Prop)
                        foreach ($source in $tuned, $own, $from) {
                            if ($null -ne $source.$Prop) { return $source.$Prop }
                        }
                        return $null
                    }
                    $o  = & $pick 'Opacity'
                    $ff = & $pick 'FontFace'
                    $fs = & $pick 'FontSize'

                    $seed.BaseName   = $tune.base
                    $seed.BaseDir    = $resolvedBaseDir
                    $seed.Brightness = $b
                    $seed.Saturation = $s
                    $seed.Opacity    = $o
                    $seed.FontFace   = $ff
                    $seed.FontSize   = $fs
                    $seededFromTune  = $true
                } elseif (-not $baseIsSelf) {
                    # The colours are the style's own; the link to the base stays,
                    # or the next save would lose the background inherited through it.
                    $seed.LineageBase = [string]$tune.base
                    if (-not $marked) {
                        $seed.BaseMissing = (-not $resolvedBaseDir)
                        if ($b -ne 0 -or $s -ne 0) {
                            $seed.AdjustmentsDropped = $true
                            $seed.RecordedBase = [string]$tune.base
                        }
                    }
                }
            }
        } catch {
            $seed.TuneUnusable = $true
        }
    }

    # Opacity and font of the style the colours come from, when no tune.json gave them.
    if (-not $seededFromTune) {
        $own = Get-StyleThemeKnobs -StyleDir $seed.BaseDir
        $seed.Opacity  = $own.Opacity
        $seed.FontFace = $own.FontFace
        $seed.FontSize = $own.FontSize
    }

    return $seed
}

function Get-TunePreviewBase {
    # The style the Windows Terminal preview names as its base, which is where
    # its background comes from: the working base when it has an image of its
    # own, else the style the colours descend from.
    param([Parameter(Mandatory)]$Seed)
    if (Get-BackgroundFileIn -Directory $Seed.BaseDir) { return [string]$Seed.BaseName }
    if ($Seed.LineageBase) { return [string]$Seed.LineageBase }
    return [string]$Seed.BaseName
}

function Get-TuneSeedNotice {
    <#
    .SYNOPSIS
    What the tuner says above the knobs about where its starting values came from.

    .DESCRIPTION
    Every one of these lines is a claim about the user's own files, and the key
    loop that printed them cannot be driven by a test -- it needs a real console
    and a pty, which no CI leg has. So the decision is made here, on the seed
    object alone, and the loop only paints what it is handed.

    Tone is the chrome role ('Warn' / 'Dim') the tuner fits to the previewed
    background; the caller looks it up rather than this function knowing about
    escape sequences.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Seed)

    $lines = @()
    $line = {
        param([string]$Tone, [string]$Text)
        [pscustomobject]@{ Tone = $Tone; Text = $Text }
    }

    if ($Seed.AdjustmentsDropped) {
        if ($Seed.BaseMissing) {
            $lines += & $line 'Warn' "  '$($Seed.RecordedBase)' is gone, so the adjustments measured against it are not shown."
            $lines += & $line 'Dim'  "  Restore that style to get them back; saving now records this style's own colours."
        } else {
            $lines += & $line 'Warn' "  This style's colours no longer match '$($Seed.RecordedBase)' plus its saved adjustments."
            $lines += & $line 'Dim'  "  Brightness and saturation start at 0, from the colours it has now."
        }
    } elseif ($Seed.TuneUnusable) {
        # The second line is the harder claim: with no lineage recovered,
        # Save-TunedStyle records the style as its own base.
        $lines += & $line 'Warn' "  This style's tune.json could not be used, so any adjustments it recorded are not shown."
        $lines += & $line 'Dim'  "  Repair or restore that file to get them back; saving now records this style as its own base."
    }
    return $lines
}

function Restore-TuneBaseLook {
    <#
    .SYNOPSIS
    Put settings.json and the terminal's colours back the way the tuner found
    them -- at most once per tune session.

    .DESCRIPTION
    The tuner has three ways out that must undo the preview: Escape, an aborted
    save, and the finally that catches everything else. The first two do it
    explicitly and then fall into the third, whose only gate is $applied --
    which a cancel never sets. So a cancel ran the revert twice: a second
    byte-identical Write-SettingsAtomic over a file the user owns, and a second
    OSC revert packet. Neither is free. The picker records the same fact in
    $pickerState.Reverted and says why in as many words: "it bumps the mtime,
    and Windows Terminal watches the file and reloads on the change".

    $State is the caller's own hashtable, so the flag survives the scriptblock
    scopes the tuner calls this from. Returns 'reverted', 'already' or 'failed'
    rather than a bool: "it put things back", "there was nothing left to put
    back" and "settings.json could not be put back" are different answers, and
    collapsing a status into a boolean is how this project has lost the
    difference before.

    A put-back that fails is reported, not thrown: the palette packet, the
    window title and the scratch cleanup behind it still have to run. The put
    back is the session's (Restore-FilePreview): the bytes the tuner found go
    back when the file still holds its preview; a file that changed while the
    tuner was open has the preview taken out of it instead, the change kept.
    What it did goes in $State.SettingsRestore for the exit to print, and a
    failure's reason in $State.SettingsRestoreError.

    -StartingScheme is the style in use when the tuner opened, or $null for
    none. Which packet that implies is Get-RevertOscPacket's question, asked
    identically by the picker. -Kind is the terminal the tuner runs in, and
    Test-RevertHandsBackToConfig answers from it whether the packet hands the
    colours back to the terminal's own config.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][string]$Kind,
        [switch]$UseSettingsFile,
        [AllowNull()][hashtable]$Session,
        $StartingScheme
    )

    if ($State.Reverted) { return 'already' }
    $status = 'reverted'
    if ($UseSettingsFile -and $Session) {
        $r = Restore-FilePreview -Session $Session -End
        if ($r.Status -ne 'none') { $State.SettingsRestore = $r }
        if ($r.Status -eq 'failed') {
            $State.SettingsRestoreError = $r.Reason
            $State.SettingsRestoreUnchecked = $false
            $status = 'failed'
        }
    }
    # The packet is Test-RevertHandsBackToConfig's answer for this terminal:
    # the reset on Windows Terminal, and in per-tab WezTerm, whose window scheme
    # follows this tab's tag and would be outranked by colours set on the pane.
    # -UseSettingsFile gates only the put-back above; per tab there is none.
    Write-HostOscPacket -Packet (Get-RevertOscPacket -UseSettingsFile:(Test-RevertHandsBackToConfig -Kind $Kind) `
        -HadStartingStyle:($null -ne $StartingScheme) -StartingScheme $StartingScheme) | Out-Null
    $State.Reverted = $true
    return $status
}

function Invoke-TerminalStyleTune {
    # `tstyles tune [name]` -- interactive live tuning of a style's brightness,
    # saturation, opacity, font face, and font size. Colors retint instantly
    # via OSC; opacity/font ride a debounced settings.json write (through a
    # scratch style dir reusing Merge-StyleIntoSettings). Esc reverts byte-
    # exact; Enter prompts Save / Save As into the user-styles dir.
    [CmdletBinding()]
    param([string]$StyleName)

    # NOT Show-UpdateNoticeIfAvailable. The tuner Clear-Host's before drawing
    # its menu, and pwsh emits that as ESC[3J ESC[H ESC[2J -- ESC[3J takes the
    # SCROLLBACK too, so a notice printed here is not merely overwritten, it is
    # unrecoverable by scrolling up. It was on screen for the 900ms notice sleep
    # off Windows Terminal, and essentially zero time on it. Worse, printing it
    # burned the throttle: Test-UpdateAvailable stamps .last-update-check on
    # every attempt, so having flashed the notice unreadably it then stayed
    # silent for 24 hours and no other command would show it either.
    #
    # Hold it and print it after the tuner gives the screen back, on every exit
    # path -- the same trade the picker makes for the same reason. The check
    # itself is deferred until past the console guards below, so a
    # non-interactive run pays neither the HTTP timeout nor the throttle write.
    $pendingUpdate = $null

    # Windows Terminal previews every knob live, by merging a scratch style into
    # settings.json and letting WT reload. Elsewhere only the color knobs can be
    # previewed -- brightness and saturation ride the OSC packet, while opacity
    # and font can reach the terminal only through a profile, which applies to a
    # new window rather than this one.
    #
    # That is a reduced tuner, not a broken one: the color work is the part
    # people actually sit and adjust, and the font/opacity values are still
    # saved with the style. So run it, and say up front which knobs will not
    # move on screen -- earlier versions refused outright here, which was more
    # conservative than the facts warranted.
    $tuneKind        = Get-TerminalKind
    $tuneUsesSettings = ($tuneKind -eq 'WindowsTerminal')

    # --- Resolve the style (all guards run BEFORE any console interaction) ---
    if (-not $StyleName) {
        $StyleName = Get-CurrentStyleName
        if (-not $StyleName) {
            Write-Error "No active style detected. Try: tstyles tune <name>"
            return
        }
    }
    # The name it is listed by, typed or recorded (Resolve-TypedStyleName): an
    # Overwrite saves under $StyleName, and a save writes it as both the
    # scheme's name and the colorScheme.
    $StyleName = Resolve-TypedStyleName -Name $StyleName
    $styleDir = Get-StyleDir -StyleName $StyleName
    if (-not $styleDir) {
        Write-Error "Style '$StyleName' not found. Run 'tstyles list' to see available styles."
        return
    }
    # Before the screen is taken and before any settings file is read: the
    # tuner's live preview merges the style, and a merge that cannot read it
    # threw from inside the key loop.
    $unreadable = Get-StyleUnreadableFile -StyleDir $styleDir
    if ($unreadable) {
        Write-Error $unreadable.Message
        return
    }

    $settingsPath = $null
    $tuneRecovered = $null
    if ($tuneUsesSettings) {
        $settingsPath = Find-WTSettingsPath
        if (-not $settingsPath) { return }  # Find-WTSettingsPath has already said why.
        # A preview a closed picker or tuner left goes back before the file is
        # read; said now, and again at the exit the screen clear would erase.
        $tuneRecovered = Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $settingsPath
        Show-FilePreviewResult -Result $tuneRecovered
    }

    # The tuner is a keyboard-driven UI: it polls [Console]::KeyAvailable, which
    # throws outright when stdin is not a console -- piped input, a redirect, a
    # CI step, or a tool that runs commands with stdin detached. The picker was
    # fixed for exactly this and guards the same way; the tuner never was.
    #
    # The order mattered as much as the crash. The raw failure landed AFTER the
    # 900ms notice, after the first preview write, after the OSC packet had
    # repainted the live terminal and after Clear-Host had wiped the scrollback
    # -- so a redirected `tstyles tune <name>` destroyed the user's screen and
    # scrollback, printed .NET console internals, and exited 0, which the
    # zsh/bash shim reads as a successful run. Guard before any of that.
    if ([Console]::IsInputRedirected) {
        Write-Host ""
        Write-Host "  The tuner needs an interactive terminal." -ForegroundColor Yellow
        Write-Host "  This session's input is redirected, so there are no keystrokes to read."
        Write-Host ""
        Write-Host "  Apply a style directly instead:" -ForegroundColor DarkGray
        Write-Host "    tstyles <name>     " -NoNewline -ForegroundColor DarkGray
        Write-Host "(tstyles list shows them all)" -ForegroundColor DarkGray
        Write-Host ""
        return
    }

    # ...and the other half of the same requirement. `tstyles tune eva > out.txt`
    # typed at a real terminal has a console for stdin, so the guard above does
    # not fire -- and the tuner then drove a screen nobody could see: the menu,
    # the swatch and every OSC repaint went into the file (151 escape sequences
    # measured on a pty run), the terminal showed nothing, and keystrokes were
    # read and acted on blind. The project already draws this distinction in the
    # shell half, which checks IsOutputRedirected before emitting a palette.
    if ([Console]::IsOutputRedirected) {
        Write-Host ""
        Write-Host "  The tuner needs a terminal to repaint." -ForegroundColor Yellow
        Write-Host "  This session's output is redirected, so there is nothing to preview against."
        Write-Host ""
        Write-Host "  Run it directly in your terminal, or apply a style instead:" -ForegroundColor DarkGray
        Write-Host "    tstyles <name>     " -NoNewline -ForegroundColor DarkGray
        Write-Host "(tstyles list shows them all)" -ForegroundColor DarkGray
        Write-Host ""
        return
    }

    $pendingUpdate = Test-UpdateAvailable

    # --- Establish working base scheme + seed knob values ---
    # The working base is the recorded base's scheme, with the saved knobs, only
    # while base plus those knobs still gives this style's colours. Otherwise it
    # is this style's own scheme with the knobs at 0.
    $seed = Resolve-TuneSeed -StyleName $StyleName -StyleDir $styleDir
    $baseName   = $seed.BaseName
    $baseDir    = $seed.BaseDir
    $lineageBase = if ($seed.LineageBase) { $seed.LineageBase } else { $seed.BaseName }
    $brightness = $seed.Brightness
    $saturation = $seed.Saturation
    $opacity    = $seed.Opacity
    $fontFace   = $seed.FontFace
    $fontSize   = $seed.FontSize
    # What the seed has to SAY -- about adjustments left behind and a tune.json
    # that could not be used -- is Get-TuneSeedNotice's, and $drawMenu below
    # prints whatever it returns.

    $baseScheme = Read-StyleJson -StyleDir $baseDir -FileName 'scheme.json' -NoScene
    if ($null -eq $baseScheme) { throw "TerminalStyles: style '$(Split-Path -Leaf $baseDir)' has no scheme.json." }

    # What Esc puts back: the style in use, read before anything is painted. A
    # save that fails part way must not change it. $null when there is none.
    $startingScheme = Get-CurrentStyleScheme

    $fontStops = Get-TuneFontStop -Face $fontFace

    # --- Target WT profile ---
    $originalJson = $null
    $target = $null
    $settingsSession = $null
    if ($tuneUsesSettings) {
        # The session reads the file once; every preview is built from that
        # text, recorded before it is written, and written only over what the
        # session last left (lib/previewsession.ps1).
        $settingsSession = New-FilePreviewSession -Kind WindowsTerminal -Path $settingsPath -By tuner
        $originalJson = $settingsSession.OriginalText
        $originalSettings = ConvertFrom-JsoncText $originalJson
        $target = Get-CurrentWTProfileName -Settings $originalSettings
        if (-not $target) {
            Write-Error "Could not auto-detect a Windows Terminal profile to preview against."
            return
        }
        $settingsSession.TargetName = $target
    } else {
        # Set expectations before the screen is taken over: the two color knobs
        # move on screen, the other three are only recorded.
        #
        # They are recorded and nothing more. Off Windows Terminal the only
        # writer is New-AppleTerminalProfile, whose profile carries colors and a
        # background image -- no font, no opacity (see Get-AppleTerminalProfileData).
        # Every other terminal gets escape sequences, which cannot carry either.
        # So promising "a new window shows them" sent the user to open one and
        # compare an unchanged font against the screenshot.
        Write-Host ""
        Write-Host ("  Tuning on {0}: brightness and saturation preview live." -f (Get-TerminalDisplayName -Kind $tuneKind)) -ForegroundColor DarkGray
        Write-Host "  Opacity and font changes are saved with the style; they do not preview here." -ForegroundColor DarkGray
        Write-Host ""
        Start-Sleep -Milliseconds 900
    }

    # --- Scratch dir for the debounced settings.json preview (reuses Merge) ---
    # Keyed on the PROCESS, not on the style name. It used to be
    # .tune-preview/$baseName, which gave two live tuner sessions on the same
    # base the same scratch directory -- and since the finally block below
    # removes it whole and recursive on every exit, whichever session ended
    # first deleted the other's, and the survivor's next preview write threw
    # from inside the save path and lost everything it had tuned.
    #
    # A name can no longer climb out of here (Get-StyleDir refuses anything
    # that is not one directory segment), but the delete below is recursive and
    # unconditional, so it is checked against the containing directory rather
    # than trusted. Cheap, and the failure it guards is unrecoverable.
    # The session directory is the unique part; the style directory INSIDE it
    # still carries the base's name. Both halves matter:
    #
    #   * per-session, because keying the scratch dir on the base name alone
    #     gave two live tuners on the same base one directory -- and the
    #     finally block below removes it whole and recursive on every exit, so
    #     whichever ended first deleted the other's, and the survivor's next
    #     write threw from inside the save path.
    #   * leaf = base name, because Get-StyleBundledBackground derives the
    #     background cache directory from `Split-Path -Leaf $StyleDir`. A leaf
    #     of `session-1234` matches no cache entry and no .no-background
    #     marker, so every preview fell through to the lazy fetch and tried
    #     four Invoke-WebRequest calls for `session-1234.{gif,png,jpg,jpeg}`
    #     against the gifs branch, 10s timeout each -- up to 40 seconds on a
    #     blank screen before the first menu draw -- then left a permanent
    #     cache/session-<PID>/ behind. With the base's name back on the leaf it
    #     reuses the base's cache and marker exactly as it did before.
    $scratchRoot = Join-Path $script:TStylesDataRoot '.tune-preview'
    # The finally below is the only clean-up, and a closed tab never reaches
    # it (pwsh is killed without running finally), so every tuner a tab close
    # ended left its session-<PID> here for good. Sessions whose process is
    # gone go first, as the creator does with .create-preview.
    Remove-StaleScratchSessions -Root $scratchRoot
    $scratchSession = Join-Path $scratchRoot ("session-{0}" -f $PID)
    $scratchDir  = Join-Path $scratchSession $baseName
    if ($tuneUsesSettings -and -not (Test-Path -LiteralPath $scratchDir)) {
        New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
    }

    # Knob model: index 0..4 = brightness, saturation, opacity, font face, size.
    $sel = 0
    $confirmed = $false
    $applied = $false   # set true only after a saved style is applied; gates the revert
    $pendingApply = $false  # the explicit `& $writePreview` below seeds the preview; this gates only knob edits

    # Recompute the adjusted scheme + cache its OSC packet.
    $adjusted   = Get-AdjustedScheme -Scheme $baseScheme -Brightness $brightness -Saturation $saturation
    $oscPacket  = Get-SchemeOscPacket -Scheme $adjusted

    $writePreview = {
        # Write scratch scheme/theme then merge into settings.json (brings
        # opacity/font/background live). Colors are already shown via OSC.
        #
        # The whole body is Windows-Terminal-only. The scratch style exists to
        # be fed to Merge-StyleIntoSettings below and to nothing else -- the
        # comment that used to sit here said "Save-TunedStyle reads it on
        # Enter", which was never true: Save-TunedStyle is called with
        # -BaseStyleDir $baseDir, not with $scratchDir. So off Windows Terminal
        # these three writes produced a directory no one read, three files per
        # keypress, and one more way for the Enter path to throw from inside
        # the save -- which is exactly how it lost a whole tuning session when
        # the directory went missing underneath it.
        if (-not $tuneUsesSettings) { return }

        $adj = Get-AdjustedScheme -Scheme $baseScheme -Brightness $brightness -Saturation $saturation
        $adj | Add-Member -NotePropertyName name -NotePropertyValue $baseScheme.name -Force
        [System.IO.File]::WriteAllText((Join-Path $scratchDir 'scheme.json'),
            ($adj | ConvertTo-Json -Depth 16), [System.Text.UTF8Encoding]::new($false))
        $theme = New-TunedThemeObject -BaseStyleDir $baseDir -ColorScheme $baseScheme.name `
            -Opacity $opacity -FontFace $fontFace -FontSize $fontSize
        [System.IO.File]::WriteAllText((Join-Path $scratchDir 'theme.json'),
            ($theme | ConvertTo-Json -Depth 16), [System.Text.UTF8Encoding]::new($false))
        # tune.json so background inheritance resolves the base GIF in preview.
        [System.IO.File]::WriteAllText((Join-Path $scratchDir 'tune.json'),
            (([pscustomobject]@{ base = (Get-TunePreviewBase -Seed $seed) }) | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))

        $preview = ConvertFrom-JsoncText $originalJson
        $preview = Merge-StyleIntoSettings -Settings $preview -StyleDir $scratchDir `
            -TargetName $target -BackgroundImage '' -BackgroundImageProvided $false
        [void](Write-FilePreview -Session $settingsSession -Text ($preview | ConvertTo-Json -Depth 100))
    }

    # The tuner's own chrome, derived from the background it is PREVIEWING.
    #
    # $drawMenu used to pass -ForegroundColor Cyan/DarkGray/Yellow/Gray, and
    # PowerShell maps those ConsoleColors onto SGR 96/90/93/37 -- brightCyan,
    # brightBlack, brightYellow and white, which are exactly the palette slots
    # the tuner has just retinted over OSC 4 on the previous keypress. So the
    # menu dyed itself with the colours being edited: on the bundled light theme
    # gitbash (#ffffff background, L clamped at 1.0 so the background cannot
    # move) the rows climbed into the background as brightness rose -- 1.482:1
    # at +20, and exactly 1.000:1 at +55, where the menu is invisible and the
    # user cannot read the slider they are dragging or find Esc.
    #
    # Truecolor SGR against the adjusted background instead, so the chrome is
    # always legible whatever the preview is doing. The key legend uses Dim, so
    # it is fitted on every redraw like the rest.
    $chrome = {
        param($Scheme)
        $bgHex = ConvertTo-NormalHex -Hex $Scheme.background
        $bg = @(0, 0, 0)
        if ($bgHex) {
            $h = $bgHex.TrimStart('#')
            $bg = @(0, 2, 4) | ForEach-Object { [Convert]::ToInt32($h.Substring($_, 2), 16) }
        }

        # Relative luminance, WCAG.
        $lumOf = {
            param($rgb)
            $c = $rgb | ForEach-Object {
                $v = $_ / 255.0
                if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) }
            }
            0.2126 * $c[0] + 0.7152 * $c[1] + 0.0722 * $c[2]
        }
        $bgLum = & $lumOf $bg

        # Two FIXED palettes chosen on a single `$lum -gt 0.5` bit is what this
        # replaced, and it only worked at the extremes. A background in the
        # middle of the range takes one branch or the other and neither has any
        # contrast against it: measured on the shipped code, gitbash at
        # brightness -55 gives #b9b9b9 (luminance 0.485), which selects the
        # DARK-background palette -- light-grey ink on light grey, 1.35:1 for
        # the row the user is dragging. forest +95, rain +85 and snowday +95
        # reached exactly 1.00:1. Every one of the 16 bundled styles has a
        # brightness where the menu disappeared.
        #
        # So fit each colour to THIS background instead of picking a preset:
        # keep the role's hue, then walk it toward whichever extreme is further
        # from the background until it clears the target ratio. The hue is
        # cosmetic; being readable is not.
        $fit = {
            param($rgb, $target)
            # Direction by which extreme actually has more headroom, NOT by
            # `is the background dark`. Those are different questions and the
            # difference is the whole bug: against a background at luminance
            # 0.485, walking toward white tops out at (1.05)/(0.485+0.05) =
            # 1.96:1 -- pure white is still barely legible -- while walking
            # toward black reaches (0.485+0.05)/0.05 = 10.7:1. A `-lt 0.5`
            # test sends the chrome the wrong way for every background between
            # about 0.18 and 0.5, which is exactly the mid band where the
            # shipped code lost the menu.
            #
            # The crossover is where the two ceilings meet:
            #   1.05/(L+0.05) = (L+0.05)/0.05  =>  L = sqrt(0.0525) - 0.05
            $ceilWhite = 1.05 / ($bgLum + 0.05)
            $ceilBlack = ($bgLum + 0.05) / 0.05
            $toWhite = ($ceilWhite -ge $ceilBlack)
            $best = $rgb
            for ($i = 0; $i -le 24; $i++) {
                $t = $i / 24.0
                $cand = $rgb | ForEach-Object {
                    if ($toWhite) { [int][Math]::Round($_ + (255 - $_) * $t) }
                    else          { [int][Math]::Round($_ * (1 - $t)) }
                }
                $l = & $lumOf $cand
                $hi = [Math]::Max($l, $bgLum); $lo = [Math]::Min($l, $bgLum)
                $best = $cand
                if ((($hi + 0.05) / ($lo + 0.05)) -ge $target) { break }
            }
            $best
        }

        $sgr = { param($rgb) "$([char]27)[38;2;$($rgb[0]);$($rgb[1]);$($rgb[2])m" }
        # Selected row and title carry the most meaning, so they get the most
        # contrast; Dim is allowed to sit lower because it is supporting text.
        [pscustomobject]@{
            Title = (& $sgr (& $fit @(90, 200, 220) 7.0))
            Sel   = (& $sgr (& $fit @(250, 195, 70) 7.0))
            Row   = (& $sgr (& $fit @(160, 160, 160) 6.0))
            Dim   = (& $sgr (& $fit @(130, 130, 130) 4.5))
            Warn  = (& $sgr (& $fit @(240, 130, 60) 6.0))
            Reset = "$([char]27)[0m"
        }
    }

    $drawMenu = {
        Clear-Host
        Write-Host ""
        $ui = & $chrome $adjusted
        Write-Host "  Tuning " -NoNewline
        Write-Host "$($ui.Title)'$StyleName'$($ui.Reset)" -NoNewline
        Write-Host "$($ui.Dim)                      base: $baseName$($ui.Reset)"
        Write-Host "$($ui.Dim)  Up/Down select   Left/Right adjust   R reset color   Enter save   Esc cancel$($ui.Reset)"
        foreach ($notice in (Get-TuneSeedNotice -Seed $seed)) {
            Write-Host ($ui.($notice.Tone) + $notice.Text + $ui.Reset)
        }
        Write-Host ""
        $rows = @(Get-TuneKnobRow -Brightness $brightness -Saturation $saturation `
            -Opacity $opacity -FontFace $fontFace -FontSize $fontSize)
        for ($i = 0; $i -lt $rows.Count; $i++) {
            $color  = if ($i -eq $sel) { $ui.Sel } else { $ui.Row }
            $prefix = if ($i -eq $sel) { '   > ' } else { '     ' }
            Write-Host ($color + $prefix + ('{0,-12} ' -f $rows[$i].Label) +
                        ('{0,-14} ' -f $rows[$i].Display) + $rows[$i].Value + $ui.Reset)
        }
        Write-Host ""
        Write-Host "  Preview  " -NoNewline
        Write-Host (Get-SchemeSwatchOrNote -Scheme $adjusted)
        Write-Host ""
    }

    # Nothing is backed up as the tuner opens: Esc changes nothing. The save
    # takes the first copy of settings.json, if there is none, from the file
    # the session found, before the preview comes out
    # (Save-WTSettingsSessionKeptCopy), and rolls the .bak through
    # Apply-StyleDirect once it is out; both are said after the menu's last
    # Clear-Host. Crash recovery is the preview session's own record copy.

    [Console]::CursorVisible = $false
    $originalTitle = $Host.UI.RawUI.WindowTitle

    # Undo the live preview and put the terminal back the way it was found.
    #
    # Which packet that takes -- the style in use re-emitted, or the reset that
    # hands colour control to the terminal's own defaults -- is the same question
    # the picker's Esc asks, and Get-RevertOscPacket is the one place that
    # answers it. This was a second inline copy of that rule, and both copies
    # were pinned by nothing but a source-text match against the enclosing
    # function: swapping the arms left the whole suite green.
    #
    # $startingScheme, not $baseScheme: the base is not what the user was
    # looking at. That half IS this caller's decision, so it stays here.
    #
    # The body lives in Restore-TuneBaseLook, and the run-at-most-once rule
    # lives with it. Both explicit callers -- Escape and the aborted save -- are
    # followed by the finally below, whose only gate is $applied, which a cancel
    # never sets, so a cancel reverted TWICE: settings.json rewritten with the
    # same bytes a second time and the OSC revert packet emitted again (measured
    # on a pty: two ESC]104 sequences for one Esc, against the picker's one).
    # Neither is free -- the extra write bumps the mtime, and Windows Terminal
    # watches settings.json and reloads on the change, so a cancelled tune
    # flickered twice.
    #
    # A hashtable rather than a plain variable, for the reason the picker's
    # $pickerState is one: an assignment inside a scriptblock lands in the
    # scriptblock's own child scope and is never seen out here.
    $tuneState = @{ Reverted = $false; SettingsRestoreError = $null; SettingsRestoreUnchecked = $false; SettingsRestore = $null }
    # What Esc's or the save's put-back did, and the recovery said at the start,
    # printed below the screen clear.
    $showTuneRestore = {
        # As the picker's: a failed put-back is Show-SettingsRestoreFailure's,
        # except on the merge arm, where its .bak line would undo the change.
        $sr = $tuneState.SettingsRestore
        if ($sr -and ($sr.Status -ne 'failed' -or $sr.Arm -eq 'merge')) {
            Show-FilePreviewResult -Result $sr
        }
        Show-FilePreviewResult -Result $tuneRecovered
    }
    # Answers 'reverted', 'already' or 'failed'; every exit reads it, so a
    # put-back that failed is never reported as "Reverted.".
    $restoreBaseLook = {
        Restore-TuneBaseLook -State $tuneState -Kind $tuneKind -UseSettingsFile:$tuneUsesSettings `
            -Session $settingsSession -StartingScheme $startingScheme
    }
    $showPendingUpdate = {
        if ($pendingUpdate) {
            Write-Host ("  Update available ({0} -> {1}). Run: tstyles update" -f
                        $pendingUpdate.Installed, $pendingUpdate.Remote) -ForegroundColor Yellow
            Write-Host ""
        }
    }

    $needsRedraw = $true
    try {
        # Guarded like the other two call sites. The preview is a courtesy in
        # every position: what a save reads is the knob variables, not the
        # scratch style. Letting any of these throw unwinds the whole session
        # into the finally block, which reverts and discards everything tuned.
        try { & $writePreview } catch { }   # initial preview from seeds
        [Console]::Out.Write($oscPacket)

        while (-not $confirmed) {
            if ($needsRedraw) { & $drawMenu; $needsRedraw = $false }

            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                $isColor = ($sel -eq 0 -or $sel -eq 1)
                switch ($key.Key) {
                    'UpArrow'   { if ($sel -gt 0) { $sel-- }; $needsRedraw = $true; continue }
                    'DownArrow' { if ($sel -lt 4) { $sel++ }; $needsRedraw = $true; continue }
                    'LeftArrow' {
                        switch ($sel) {
                            0 { $brightness = [Math]::Max(-100, $brightness - 5) }
                            1 { $saturation = [Math]::Max(-100, $saturation - 5) }
                            2 { $opacity  = Step-TuneNumber -Value $opacity -Step -5 -Min 0 -Max 100 -Start 100 }
                            3 { $fontFace = Step-TuneFontFace -Face $fontFace -Stops $fontStops -Step -1 }
                            4 { $fontSize = Step-TuneNumber -Value $fontSize -Step -1 -Min 6 -Max 36 -Start 12 }
                        }
                        if ($isColor) {
                            $adjusted  = Get-AdjustedScheme -Scheme $baseScheme -Brightness $brightness -Saturation $saturation
                            $oscPacket = Get-SchemeOscPacket -Scheme $adjusted
                            [Console]::Out.Write($oscPacket)
                        }
                        $pendingApply = $true; $needsRedraw = $true; continue
                    }
                    'RightArrow' {
                        switch ($sel) {
                            0 { $brightness = [Math]::Min(100, $brightness + 5) }
                            1 { $saturation = [Math]::Min(100, $saturation + 5) }
                            2 { $opacity  = Step-TuneNumber -Value $opacity -Step 5 -Min 0 -Max 100 -Start 100 }
                            3 { $fontFace = Step-TuneFontFace -Face $fontFace -Stops $fontStops -Step 1 }
                            4 { $fontSize = Step-TuneNumber -Value $fontSize -Step 1 -Min 6 -Max 36 -Start 12 }
                        }
                        if ($isColor) {
                            $adjusted  = Get-AdjustedScheme -Scheme $baseScheme -Brightness $brightness -Saturation $saturation
                            $oscPacket = Get-SchemeOscPacket -Scheme $adjusted
                            [Console]::Out.Write($oscPacket)
                        }
                        $pendingApply = $true; $needsRedraw = $true; continue
                    }
                    'R' {
                        $brightness = 0; $saturation = 0
                        $adjusted  = Get-AdjustedScheme -Scheme $baseScheme -Brightness 0 -Saturation 0
                        $oscPacket = Get-SchemeOscPacket -Scheme $adjusted
                        [Console]::Out.Write($oscPacket)
                        $pendingApply = $true; $needsRedraw = $true; continue
                    }
                    'Enter'  {
                        # The last preview is a courtesy -- the save that follows
                        # reads the knob variables, not the preview. Letting it
                        # throw here unwound past the Save/Save-As prompt and past
                        # Save-TunedStyle, so a failed settings.json write lost
                        # everything the user had just tuned. Commit to the save
                        # regardless.
                        if ($pendingApply) {
                            try { & $writePreview } catch { }
                            $pendingApply = $false
                        }
                        $confirmed = $true; continue
                    }
                    'Escape' {
                        $revert = & $restoreBaseLook
                        Clear-Host
                        if ($revert -eq 'failed' -and -not ($tuneState.SettingsRestore -and $tuneState.SettingsRestore.Arm -eq 'merge')) {
                            Show-SettingsRestoreFailure -Reason $tuneState.SettingsRestoreError -SettingsPath $settingsPath `
                                -By tuner -FoundCopy (Get-FilePreviewFoundCopy -Session $settingsSession) -Unchecked:([bool]$tuneState.SettingsRestoreUnchecked)
                        } elseif ($revert -ne 'failed') {
                            Write-Host "Reverted." -ForegroundColor Yellow
                        }
                        & $showTuneRestore
                        & $showPendingUpdate
                        return
                    }
                }
                continue
            }

            # The debounced write -- this is the one that runs on EVERY knob
            # adjustment, so it is where a transient Write-SettingsAtomic
            # failure (another WT tab holding the file, OneDrive, antivirus, a
            # full disk) is actually likely. It was the one left unguarded.
            if ($pendingApply) { $pendingApply = $false; try { & $writePreview } catch { }; continue }
            Start-Sleep -Milliseconds 50
        }

        # --- Confirmed: Save / Save As prompt ---
        # Painted with the SAME fitted chrome as the menu. It used to use
        # -ForegroundColor Cyan/Gray, which PowerShell maps onto SGR 96/37 --
        # brightCyan and white, two of the palette slots the tuner has just
        # retinted over OSC. The 0.8.18 contrast fix stopped at $drawMenu, 160
        # lines above, so this screen kept the defect: on gitbash at +55 the
        # heading rendered at 1.25:1 and "Cancelled." at exactly 1.000:1. That
        # is the one screen where the user has to read a destructive prompt and
        # answer it, and declining looked identical to the tool doing nothing.
        #
        # The OSC retint is still live here -- the palette is only restored
        # later, in $restoreBaseLook -- so truecolor is the only safe way to
        # write on this screen.
        $saveUi = & $chrome $adjusted
        Clear-Host
        Write-Host ""
        Write-Host ($saveUi.Title + "  Save tuned '$StyleName'?" + $saveUi.Reset)

        # Which collision option [1] actually is depends on where this style
        # lives, and the two outcomes are not comparable. A BUNDLED style is
        # only shadowed: the original stays in the module and comes back if the
        # user copy is deleted. A style that exists ONLY in the user dir -- one
        # hand-authored per the README, or saved here earlier with Save As --
        # has no original to come back, so option [1] destroys it, with no
        # backup and no undo. The label said "(shadows the bundled style)"
        # unconditionally, which for that case asserted the exact opposite of
        # what was about to happen. Save As twenty lines below has drawn this
        # distinction since 0.8.x; option [1] never did.
        # Two questions with two answers; see Get-TuneOverwriteChoice. .Note is
        # "whose style is that", which on a bootstrap install is not "is there a
        # style where the save writes" -- answered with that one, an untouched
        # SHIPPED style was labelled "your saved style". .Question is the y/N,
        # one question from the plan the save carries out (Get-TuneSavePlan).
        $overwriteChoice = Get-TuneOverwriteChoice -StyleName $StyleName -StyleDir $styleDir -BaseStyleDir $baseDir
        $overwriteNote   = $overwriteChoice.Note
        $savePlan        = $null

        Write-Host "    [1] Overwrite '$StyleName'   $overwriteNote"
        Write-Host "    [2] Save as a new name"
        Write-Host ""
        $choice = (Read-Host "  Choose [1/2]").Trim()
        $saveName = $null
        if ($choice -eq '1') {
            # Gated the same way Save As gates the same outcome.
            if ($overwriteChoice.Question) {
                $warn = "$(Read-Host $overwriteChoice.Question)".Trim()
                if ($warn -notmatch '^(?i)y') {
                    Write-Host ($saveUi.Dim + "  Cancelled." + $saveUi.Reset)
                } else {
                    $saveName = $StyleName; $savePlan = $overwriteChoice.Plan
                }
            } else {
                $saveName = $StyleName; $savePlan = $overwriteChoice.Plan
            }
        } else {
            while (-not $saveName) {
                $candidate = (Read-Host "  New style name").Trim()
                if (-not $candidate) { Write-Host ($saveUi.Dim + "  Cancelled." + $saveUi.Reset); break }
                # Test-StyleNameValid, not a local regex: the character class on
                # its own still admits `.` and `..`, which are not names but
                # directories -- a save under either wrote the style's four
                # files into the styles dir itself (or its parent), producing
                # something `tstyles list` could never show -- and admits a name
                # long enough to throw a raw .NET path exception from inside
                # Save-TunedStyle, after the user had committed to the save.
                if (-not (Test-StyleNameValid -Name $candidate)) {
                    Write-Host ($saveUi.Warn + "  " + (Get-StyleNameRuleText) + $saveUi.Reset)
                    continue
                }
                # A name a listed style answers to is that style, under the
                # name it is listed by (Resolve-TypedStyleName), so the plan
                # below asks about the right folder: a Save As to 'EVA' meets
                # the question for 'eva'.
                $candidate = Resolve-TypedStyleName -Name $candidate
                # One question, from the plan the save carries out: over
                # another style it names what goes with it, in a folder that is
                # not a style it names what it overwrites, and a fresh name
                # that shadows a bundled style says so. A no re-asks the name.
                $candidatePlan = Get-TuneSavePlan -SaveName $candidate -BaseStyleDir $baseDir -OpenedStyleDir $styleDir
                $question = Get-TuneReplaceWarning -Plan $candidatePlan -IncludeShadow
                if ($question) {
                    $warn = "$(Read-Host $question)".Trim()
                    if ($warn -notmatch '^(?i)y') { continue }
                }
                $savePlan = $candidatePlan
                $saveName = $candidate
            }
        }

        if (-not $saveName) {
            # Treat an aborted save like a cancel: revert and exit.
            $revert = & $restoreBaseLook
            if ($revert -eq 'failed' -and -not ($tuneState.SettingsRestore -and $tuneState.SettingsRestore.Arm -eq 'merge')) {
                Write-Host "  Nothing saved." -ForegroundColor Yellow
                Show-SettingsRestoreFailure -Reason $tuneState.SettingsRestoreError -SettingsPath $settingsPath `
                    -By tuner -FoundCopy (Get-FilePreviewFoundCopy -Session $settingsSession) -Unchecked:([bool]$tuneState.SettingsRestoreUnchecked)
            } elseif ($revert -ne 'failed') {
                Write-Host "  Reverted (nothing saved)." -ForegroundColor Yellow
            } else {
                Write-Host "  Nothing saved." -ForegroundColor Yellow
            }
            & $showTuneRestore
            & $showPendingUpdate
            return
        }

        # Bake + persist, then apply the saved style from a clean settings.json
        # so no preview-scheme pollution lingers.
        $finalScheme = Get-AdjustedScheme -Scheme $baseScheme -Brightness $brightness -Saturation $saturation
        $savedDir = Save-TunedStyle -AdjustedScheme $finalScheme -SaveName $saveName -Plan $savePlan `
            -BaseStyleDir $baseDir -BaseName $baseName `
            -LineageBase $lineageBase `
            -OpenedStyleDir $styleDir `
            -Brightness $brightness -Saturation $saturation -Opacity $opacity `
            -FontFace $fontFace -FontSize $fontSize

        # The preview comes out first, through the session: the bytes the tuner
        # found go back, or, in a file that changed, the preview is taken out of
        # it. The record goes with it, before Apply-StyleDirect's own recovery.
        $saveRestore = $null
        if ($tuneUsesSettings) {
            # The first copy first, from the file the session found: in a file
            # that changed meanwhile, -End writes back the file as it is now,
            # re-serialized, and deletes that copy.
            $saveKept = Save-WTSettingsSessionKeptCopy -Session $settingsSession
            Write-WTSettingsKeptCopyNote -Result $saveKept
            $saveRestore = Restore-FilePreview -Session $settingsSession -End
        }
        # Then the apply (Complete-TuneSave). $applied gates the finally
        # block's revert; a throw out of the apply leaves it $false.
        $saveDone = @{}
        Complete-TuneSave -Session $settingsSession -StyleName $saveName -SavedPath $savedDir -Result $saveDone
        $applied = [bool]$saveDone.Applied
        Show-FilePreviewResult -Result $saveRestore
        Show-FilePreviewResult -Result $tuneRecovered
        # The third exit path. Esc and the aborted save print it too.
        & $showPendingUpdate
    } finally {
        [Console]::CursorVisible = $true
        if (-not $applied) {
            # Safety net: restore settings.json + title unless a saved style was
            # applied. Esc / aborted-save already reverted explicitly; this also
            # covers an exception thrown mid-session (the key loop is not tested).
            # $restoreBaseLook may not exist yet if something threw very early.
            # On those two explicit paths this is now a no-op rather than a
            # second write: Restore-TuneBaseLook answers 'already' once
            # $tuneState.Reverted is set, so the safety net stays a safety net.
            # The title goes back first, as in the picker, and the revert is
            # guarded, so nothing it throws skips the scratch cleanup below.
            if (Test-ShouldRestoreWindowTitle -Title $originalTitle) {
                $Host.UI.RawUI.WindowTitle = $originalTitle
            }
            $finalRevert = $null
            if ($restoreBaseLook) { try { $finalRevert = & $restoreBaseLook } catch { } }
            if ($finalRevert -eq 'failed' -and -not ($tuneState.SettingsRestore -and $tuneState.SettingsRestore.Arm -eq 'merge')) {
                Show-SettingsRestoreFailure -Reason $tuneState.SettingsRestoreError -SettingsPath $settingsPath `
                    -By tuner -FoundCopy (Get-FilePreviewFoundCopy -Session $settingsSession) -Unchecked:([bool]$tuneState.SettingsRestoreUnchecked)
            }
        }
        # Recursive and forced, so prove the target is really under the scratch
        # root before running it. This block deleted a user's style directory
        # outright when the composed path resolved back onto styles/<name>.
        # The whole SESSION directory goes, not just the style inside it, so a
        # tuner run leaves nothing behind under .tune-preview.
        #
        # Through Test-PathIsUnderRoot, the same guard the delete path's
        # containment proof is built on: this was the third open-coded copy of
        # one GetFullPath/TrimEnd/StartsWith rule, and the two in
        # lib/deletestyle.ps1 had already drifted apart from each other.
        if (Test-Path -LiteralPath $scratchSession) {
            if (Test-PathIsUnderRoot -Path $scratchSession -Root $scratchRoot) {
                Remove-Item -LiteralPath $scratchSession -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}
