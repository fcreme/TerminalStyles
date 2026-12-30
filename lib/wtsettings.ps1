# wtsettings.ps1 -- reading, merging and writing Windows Terminal's settings.json.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
#
# One of exactly two config writers in the project (the other is
# New-AppleTerminalProfile in terminals.ps1); everything else is escape
# sequences. Three concerns live here and each has a sharp edge:
#
#   JSONC     -- Windows Terminal ships settings.json with comments and trailing
#                commas, which Windows PowerShell 5.1's ConvertFrom-Json rejects.
#                Hand-written string state machines strip them.
#   Merging   -- Merge-StyleIntoSettings decides what a style may change and,
#                via Test-ManagedBackgroundPath, whose background it is allowed
#                to clear.
#   Writing   -- atomic replace through a sibling temp file, at depth 100,
#                because the default depth silently stringifies a deep file.

function Remove-JsonComment {
    # Strip // line comments and /* */ block comments from a JSON/JSONC string,
    # leaving comment-like sequences INSIDE string literals (URLs, globs, paths)
    # intact. Windows Terminal's default settings.json ships with // comments,
    # which Windows PowerShell 5.1's ConvertFrom-Json rejects; this normalizes the
    # text so 5.1 and pwsh 7 parse identically. Round-tripping back through
    # ConvertTo-Json drops comments anyway, so stripping costs no fidelity.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)

    $sb = [System.Text.StringBuilder]::new($Text.Length)
    $inString = $false
    $escaped  = $false
    $i = 0
    $n = $Text.Length
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inString) {
            [void]$sb.Append($c)
            if     ($escaped)     { $escaped = $false }
            elseif ($c -eq '\')   { $escaped = $true }
            elseif ($c -eq '"')   { $inString = $false }
            $i++
            continue
        }
        if ($c -eq '"') {
            $inString = $true
            [void]$sb.Append($c)
            $i++
            continue
        }
        if ($c -eq '/' -and ($i + 1) -lt $n) {
            $next = $Text[$i + 1]
            if ($next -eq '/') {
                # Line comment: skip to (but keep) the newline.
                $i += 2
                while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }
                continue
            }
            if ($next -eq '*') {
                # Block comment: skip through the closing */.
                $i += 2
                while ($i -lt $n -and -not ($Text[$i] -eq '*' -and ($i + 1) -lt $n -and $Text[$i + 1] -eq '/')) { $i++ }
                $i += 2
                continue
            }
        }
        [void]$sb.Append($c)
        $i++
    }
    $sb.ToString()
}

function Remove-JsonTrailingComma {
    # Drop trailing commas (a ',' whose next non-whitespace char is '}' or ']')
    # OUTSIDE string literals. Windows Terminal and hand edits leave these; pwsh 7
    # tolerates them but Windows PowerShell 5.1's ConvertFrom-Json rejects them
    # with "extra trailing ','", crashing every mutating command. Commas inside
    # string values (e.g. "a,b") are preserved. Run AFTER Remove-JsonComment so a
    # comment between the comma and the bracket can't hide the trailing comma.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)

    $sb = [System.Text.StringBuilder]::new($Text.Length)
    $inString = $false
    $escaped  = $false
    $i = 0
    $n = $Text.Length
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inString) {
            [void]$sb.Append($c)
            if     ($escaped)     { $escaped = $false }
            elseif ($c -eq '\')   { $escaped = $true }
            elseif ($c -eq '"')   { $inString = $false }
            $i++
            continue
        }
        if ($c -eq '"') {
            $inString = $true
            [void]$sb.Append($c)
            $i++
            continue
        }
        if ($c -eq ',') {
            # Peek past whitespace: a comma immediately preceding } or ] is trailing.
            $j = $i + 1
            while ($j -lt $n -and [char]::IsWhiteSpace($Text[$j])) { $j++ }
            if ($j -lt $n -and ($Text[$j] -eq '}' -or $Text[$j] -eq ']')) {
                $i++   # skip the comma; leave the whitespace/bracket intact
                continue
            }
        }
        [void]$sb.Append($c)
        $i++
    }
    $sb.ToString()
}

function ConvertFrom-JsoncText {
    <#
    .SYNOPSIS
    Parse JSONC -- JSON with // and /* */ comments and trailing commas.

    .DESCRIPTION
    Windows Terminal ships settings.json with both, and Windows PowerShell 5.1's
    ConvertFrom-Json rejects both outright, so a fresh install or a hand edit
    would abort every mutating command with a raw parse error. Strips comments,
    then trailing commas, then parses.

    -SourceName and -Remedy are what the failure says. They exist because this
    was `ConvertFrom-JsoncText` and its one hard-coded message named Windows
    Terminal, its settings.json, and "open WT Settings and Save once" -- three
    claims that are all wrong in front of somebody whose VS Code settings.json
    will not parse, on a Mac, where Windows Terminal does not exist. A message
    is a claim, and this one has a second caller now.

    The Windows PowerShell 5.1 sentence is added only ON 5.1. It explains the
    cause there and is simply untrue anywhere else.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Json,
        [string]$SourceName = 'Windows Terminal settings.json',
        [string]$Remedy = 'open Windows Terminal Settings and Save once, or remove the offending text'
    )

    $clean = Remove-JsonComment -Text $Json
    $clean = Remove-JsonTrailingComma -Text $clean
    try {
        $clean | ConvertFrom-Json
    } catch {
        $why = ''
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $why = 'On Windows PowerShell 5.1, JSON comments other than // and /* */ are not supported. '
        }
        throw ("TerminalStyles: could not parse $SourceName. " + $why +
               "To fix it: $Remedy. " +
               "Underlying error: $($_.Exception.Message)")
    }
}

function Test-ManagedBackgroundPath {
    # True when a profile's backgroundImage points at a file TerminalStyles put
    # there itself: a bundled styles\<name>\background.* under the module root,
    # or a lazily-fetched copy under the data root's cache\. Anything else --
    # the user's own image, or Windows Terminal keywords like
    # 'desktopWallpaper' -- is theirs, and the merge leaves it alone.
    #
    # This is what lets a bundle-less style clear the PREVIOUS style's
    # background without also clobbering a background the user chose.
    #
    # It is the ownership proof for a DELETE from a file the user owns, so it
    # says "ours" only for an ABSOLUTE path under one of those roots -- see the
    # guard below for the other shapes Windows Terminal accepts here.
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }

    # Windows Terminal accepts more than absolute paths here: the keyword
    # 'desktopWallpaper', a relative path, and environment-variable forms like
    # '%USERPROFILE%\Pictures\bg.png'. None of those is a path this module could
    # have written -- every background it writes is Join-Path'd onto an absolute
    # $script:TStylesModuleRoot or $script:TStylesDataRoot -- so all of them are
    # the user's, and saying so here is what keeps them.
    #
    # Saying so is also the only safe answer, because [Path]::GetFullPath below
    # resolves a non-absolute value against the PROCESS working directory
    # ([Environment]::CurrentDirectory, which Set-Location does NOT move -- a
    # child pwsh inherits it from the parent's location instead). Launch pwsh
    # inside the clone, the data root, or a ...\Modules\TerminalStyles parent --
    # `cd TerminalStyles; pwsh -File .\apply.ps1 ...` does exactly that -- and
    # 'desktopWallpaper' normalises to <cwd>\desktopWallpaper, lands under a
    # root, and the user's own background is stripped by the guard that exists
    # to protect it.
    if (-not [System.IO.Path]::IsPathRooted($Path)) { return $false }
    # Rooted is not quite enough on Windows: 'C:bg.png' carries a drive but no
    # separator, so it resolves through THAT DRIVE's current directory and is
    # CWD-dependent in the same way. [Path]::IsPathFullyQualified would rule out
    # both shapes in one call, but it is .NET Core only and CI runs Windows
    # PowerShell 5.1 on .NET Framework. On Unix nothing reaches this line but a
    # leading '/', which cannot match.
    if ($Path -match '^[A-Za-z]:(?![\\/])') { return $false }

    $roots = [System.Collections.Generic.List[string]]::new()
    foreach ($r in @($script:TStylesModuleRoot, $script:TStylesDataRoot)) {
        if (-not [string]::IsNullOrWhiteSpace($r)) { $roots.Add($r) }
    }
    # PSResourceGet installs each version to its own sibling dir
    # (...\Modules\TerminalStyles\<version>\), so a background written by an
    # earlier version sits OUTSIDE the current module root. Treat the whole
    # ...\Modules\TerminalStyles\ tree as ours -- but only when the parent is
    # literally named TerminalStyles, so this can't swallow a neighbouring
    # module's files.
    $parent = Split-Path $script:TStylesModuleRoot -Parent
    if ($parent -and (Split-Path $parent -Leaf) -eq 'TerminalStyles') {
        $roots.Add($parent)
    }

    foreach ($root in $roots) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        try {
            # GetFullPath normalises separators/casing-insensitive comparison and
            # resolves any '..'; it does not require the file to exist. Only
            # absolute paths get this far -- the guard above rejected everything
            # whose resolution would depend on the process working directory.
            $full     = [System.IO.Path]::GetFullPath($Path)
            $fullRoot = [System.IO.Path]::GetFullPath($root).TrimEnd('\', '/') +
                        [System.IO.Path]::DirectorySeparatorChar
        } catch {
            continue   # unparseable path (invalid chars) -- treat as not ours
        }
        # Compare against the root WITH a trailing separator so a sibling like
        # 'TerminalStylesEvil\x.gif' can't match the 'TerminalStyles' root.
        if ($full.StartsWith($fullRoot, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-LocalImagePath {
    <#
    .SYNOPSIS
    Is this backgroundImage a file on this computer, rather than one Windows
    Terminal would fetch from somewhere else?

    .DESCRIPTION
    False for a network path and for a URL, except the app's own storage
    (ms-appdata:///, ms-appx:///) and a file: URL that names a drive
    (file:///C:/...). A theme.json is the one input here other people write,
    and a network path in it makes the user's machine reach out to that host,
    with the user's credentials on Windows, every time the tab draws.

    Environment variables are expanded first, the way Windows Terminal
    expands them, so %LOGONSERVER%\share\x.png is the network path it
    becomes. A share has more spellings than \\server: Win32 reads two
    leading separators of either kind as one (\/server, /\server), \??\UNC\
    is the NT path to the same place, .NET reads file:////server and
    file:///\\server as shares, and whitespace or an invisible character in
    front hides any of them from a check of the first two characters. So
    this is an allow-list where it can be: nothing a path needs (control or
    format characters, whitespace at either end), no leading pair of
    separators, and a file: URL only with a drive letter after its three
    slashes. Every comparison is ordinal: String.StartsWith('\\') compares
    by culture, which ignores a zero-width space in front.

    False for an empty value too, which names no file here or anywhere.
    Nothing above refused it, so a theme.json backgroundImage of "" was kept
    as a local file and written in an offered image's place, while reset
    keeps an empty backgroundImage on a profile as the user's
    (Get-WTResetBackgroundAction). Now no style writes one: by this answer
    and the whitespace rule above, Select-StyleThemeFields skips an empty or
    space-padded value as no file. A -BackgroundImage of only spaces still
    goes into the placeholder as given, as the user's own value.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Value)

    $v = [Environment]::ExpandEnvironmentVariables($Value)
    if ($v.Length -eq 0) { return $false }
    if ($v -match '[\p{Cc}\p{Cf}]' -or $v -cne $v.Trim()) { return $false }
    if ($v -match '^[\\/]{2}' -or $v -match '^[\\/]\?\?[\\/]') { return $false }
    if ($v -match '^([A-Za-z][A-Za-z0-9+.\-]+):') {
        $uriScheme = $Matches[1].ToLowerInvariant()
        if ($uriScheme -in 'ms-appdata', 'ms-appx') { return ($v -match '^(?i)ms-app(?:data|x):///(?![\\/])') }
        if ($uriScheme -eq 'file') { return ($v -match '^(?i)file:///[A-Za-z]:[\\/]') }
        return $false
    }
    return $true
}

function Select-StyleThemeFields {
    <#
    .SYNOPSIS
    The theme.json fields an apply may put on a Windows Terminal profile, and
    the ones it skips.

    .DESCRIPTION
    Exactly $script:TStylesThemeFields, the keys tstyles reset knows on a
    profile: it removes them again, except a background image tstyles did not
    install (Get-WTResetBackgroundAction). Audit #44: every key used to be
    copied, a commandline included, and reset left it. Matched
    case-sensitively, because Windows Terminal's keys are: `TabTitle` is not
    `tabTitle`. A backgroundImage is kept only as the {{BACKGROUND_IMAGE}}
    placeholder, spelled exactly, or a local file (Test-LocalImagePath). Any
    other {{...}} is a placeholder tstyles does not fill, skipped before that
    test, which would keep it as a relative file name. And none is kept
    unless the colorScheme among them is reset's marker: a theme.json with no
    colorScheme, or one naming no style tstyles lists, spelled exactly, case
    included, wrote keys reset refused. -SchemeName, scheme.json's name, must
    be that colorScheme exactly too (Test-WTSchemeNameEqual), and an omitted
    one holds every key back as well: the merge adds the scheme under that
    name, so any other would leave the profile naming a scheme nothing
    defines, beside an orphan.

    Returns @{ Fields = [ordered] name -> value; Skipped = @(@{ Name; Reason });
    TakesImage }. TakesImage is true when a backgroundImage survived all of
    the above and is exactly {{BACKGROUND_IMAGE}}, the one value that takes an
    offered image: a literal local path is kept, and written in the offered
    image's place, but takes none.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowNull()]$Theme, [AllowNull()][string]$SchemeName)

    $fields  = [ordered]@{}
    $skipped = New-Object System.Collections.Generic.List[object]
    if ($null -ne $Theme) {
        foreach ($prop in @($Theme.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })) {
            $name = $prop.Name
            if (-not ($script:TStylesThemeFields -ccontains $name)) {
                $skipped.Add([pscustomobject]@{ Name = $name; Reason = 'tstyles reset could not take it back' })
                continue
            }
            if ($name -ceq 'backgroundImage') {
                $v = $prop.Value
                # Any other {{...}}, {{background_image}} or {{BACKGROUND_IMG}},
                # reads as the placeholder and is not it, so nothing fills it in.
                # Asked before Test-LocalImagePath, which would keep it as a
                # relative file name, written over the profile's own image.
                if (($v -is [string]) -and $v.StartsWith('{{', [StringComparison]::Ordinal) -and
                    $v.EndsWith('}}', [StringComparison]::Ordinal) -and ($v -cne '{{BACKGROUND_IMAGE}}')) {
                    $skipped.Add([pscustomobject]@{ Name = $name; Reason = 'a placeholder tstyles does not fill' })
                    continue
                }
                $local = ($v -is [string]) -and (($v -ceq '{{BACKGROUND_IMAGE}}') -or (Test-LocalImagePath -Value $v))
                if (-not $local) {
                    $skipped.Add([pscustomobject]@{ Name = $name; Reason = 'not a file on this computer' })
                    continue
                }
            }
            $fields[$name] = $prop.Value
        }
    }
    # Reset clears a profile only when its colorScheme names something this
    # tool wrote (Test-TerminalStylesSchemeName), and refuses it otherwise. So
    # the same question is asked here, before anything is written: without that
    # colorScheme every other key would land on a profile reset then refuses.
    # And Windows Terminal finds the scheme by that exact name, so scheme.json
    # must carry it, or the profile is left on a scheme nothing defines.
    if ($fields.Count -gt 0) {
        $scheme = if ($fields.Contains('colorScheme')) { [string]$fields['colorScheme'] } else { $null }
        if (-not (Test-TerminalStylesSchemeName -Name $scheme)) {
            foreach ($name in @($fields.Keys)) {
                $skipped.Add([pscustomobject]@{ Name = $name; Reason = 'tstyles reset could not tell the profile was styled' })
            }
            $fields = [ordered]@{}
        } elseif (-not (Test-WTSchemeNameEqual -A $SchemeName -B $scheme)) {
            foreach ($name in @($fields.Keys)) {
                $skipped.Add([pscustomobject]@{ Name = $name; Reason = 'scheme.json does not name the colorScheme' })
            }
            $fields = [ordered]@{}
        }
    }
    # ToArray, not @(): on pwsh 7.7 @() over an EMPTY generic List throws
    # "Argument types do not match" (measured on 7.7.0-preview.4). TakesImage
    # last, after every hold-back above.
    [pscustomobject]@{ Fields = $fields; Skipped = $skipped.ToArray()
                       TakesImage = ($fields.Contains('backgroundImage') -and ([string]$fields['backgroundImage'] -ceq '{{BACKGROUND_IMAGE}}')) }
}

function Write-StyleSettingsNote {
    <#
    .SYNOPSIS
    Say what an apply did not write to settings.json for this style, and why.

    .DESCRIPTION
    The one printer for the three applies that write the file: `tstyles
    <name>` (Apply-StyleDirect), the picker's Enter and apply.ps1. Each used
    to word this itself, and they drifted: the picker printed "'mine' ships
    no , so nothing was written to settings.json." for a theme.json with
    nothing to write, because it formatted Missing, which only a style with no
    theme.json sets; and a theme.json of {} applied in silence everywhere.

    Silent when the whole theme.json was written and no offered image was left
    out. Otherwise one line per reason a key was skipped, each a sentence true
    of the keys it names (a background that is not a local file is not blamed
    on reset), and a last line when nothing reached the file.
    -BackgroundNotWritten is the merge's report of an offered image it did not
    write (Merge-StyleIntoSettings -Report, BackgroundNotWritten), named in one
    line after the skipped keys. The style's name, its key names and that path
    come from files and arguments, so they are shown by ConvertTo-VisibleText's
    rule: a key holding an escape sequence is printed, not obeyed. No -f
    format string is built from them, because a brace in one would throw.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)]$Payload,
        [AllowNull()][string]$BackgroundNotWritten
    )
    $name = ConvertTo-VisibleText -Text $StyleName -SingleLine
    if ($Payload.Unreadable) {
        Write-Host ('  ' + (ConvertTo-VisibleText -Text ([string]$Payload.Unreadable) -SingleLine)) -ForegroundColor Yellow
        Write-Host '  Nothing was written to settings.json.' -ForegroundColor Yellow
        return
    }
    if ($Payload.Missing) {
        Write-Host ("  '" + $name + "' ships no " + $Payload.Missing + ', so nothing was written to settings.json.') -ForegroundColor DarkGray
        return
    }
    $skipped = @($Payload.Skipped | Where-Object { $null -ne $_ })
    if ($Payload.NothingApplicable -and $skipped.Count -eq 0) {
        Write-Host ("  '" + $name + "' ships a theme.json that sets nothing, so nothing was written to settings.json.") -ForegroundColor DarkGray
        return
    }
    # Select-StyleThemeFields' reasons, each with the sentence that is true of it.
    $tail = [ordered]@{
        'tstyles reset could not take it back' =
            '. A style sets only the keys tstyles reset knows on a profile: it removes them again, except a background image tstyles did not install.'
        'not a file on this computer' =
            ', which is not a file on this computer.'
        'a placeholder tstyles does not fill' =
            ', which is not {{BACKGROUND_IMAGE}}, the only placeholder tstyles fills in theme.json.'
        'tstyles reset could not tell the profile was styled' =
            (". Its colorScheme must name a style tstyles lists, spelled exactly, case included, which is" +
             " how tstyles reset knows a profile is styled: set it, and the name in scheme.json, to '" + $name + "'.")
        'scheme.json does not name the colorScheme' =
            (". Its colorScheme and the name in scheme.json must match, spelled exactly, case included:" +
             " set both to '" + $name + "'.")
    }
    $reasons = @($tail.Keys) + @($skipped | ForEach-Object { [string]$_.Reason } |
                                 Where-Object { -not $tail.Contains($_) } | Select-Object -Unique)
    foreach ($reason in $reasons) {
        $names = @($skipped | Where-Object { [string]$_.Reason -eq $reason } |
                   ForEach-Object { ConvertTo-VisibleText -Text ([string]$_.Name) -SingleLine })
        if ($names.Count -eq 0) { continue }
        $end = if ($tail.Contains($reason)) { $tail[$reason] } else { ' (' + $reason + ').' }
        Write-Host ('  Not applied from theme.json: ' + ($names -join ', ') + $end) -ForegroundColor Yellow
    }
    if (-not [string]::IsNullOrEmpty($BackgroundNotWritten)) {
        Write-Host ('  Background image not applied: ' + (ConvertTo-VisibleText -Text $BackgroundNotWritten -SingleLine) +
                    " -- the theme.json of '" + $name + "' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it.") -ForegroundColor Yellow
    }
    if ($Payload.NothingApplicable) {
        Write-Host '  Nothing was written to settings.json.' -ForegroundColor Yellow
    }
}

function Write-WTDefaultsBackgroundClearedNote {
    # One printer for the clear of tstyles' image on profiles.defaults, for every
    # committing apply and for reset. True wherever it is printed: the clear runs
    # only when the profile is left with no image of its own.
    [CmdletBinding()]
    param()
    Write-Host '  A background image tstyles put on profiles.defaults was cleared too, or this profile would' -ForegroundColor DarkGray
    Write-Host '  now show it -- every profile inheriting it loses the image.' -ForegroundColor DarkGray
}

function Get-StyleSettingsPayload {
    <#
    .SYNOPSIS
    Does this style have anything to write into settings.json?

    .DESCRIPTION
    The style half of the rule the -Target guard covers for profiles: find out
    BEFORE touching the user's file whether the operation can do anything.

    Merge-StyleIntoSettings returns the settings object UNTOUCHED for a style
    with no theme.json -- correctly, because a colour scheme is only reachable
    through a profile's colorScheme key, which theme.json carries, so writing
    the scheme anyway would strand it where Reset can never remove it. But
    every caller then wrote the returned object regardless, and that write is
    not a no-op: re-serializing what ConvertFrom-JsoncText parsed drops every //
    and /* */ comment the user wrote. So applying a scheme-only style destroyed
    the comments in settings.json, applied nothing, and reported "Style
    applied" in green.

    A style with scheme.json and no theme.json is LEGAL -- README documents
    theme.json as optional, and off Windows Terminal scheme.json is the whole
    style -- so this is not an error, it is "nothing for THIS writer to do".
    A missing scheme.json is different: the directory changed under us, and
    the caller should say so rather than throw from inside the merge.

    So is a file that is there and will not parse (Get-StyleUnreadableFile):
    Unreadable carries Read-StyleJson's message, naming the style and the file,
    for the caller to refuse with BEFORE it spends the backup -- the merge would
    only throw after it.

    TakesImage is Select-StyleThemeFields' answer, and $false whenever Ok is
    not: whether theme.json has a {{BACKGROUND_IMAGE}} to take an offered
    image, which apply.ps1 asks before it asks for one. All four results carry
    it, because apply.ps1 reads it under whatever strict mode a $PROFILE set.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$StyleDir)

    if (-not (Test-Path -LiteralPath (Join-Path $StyleDir 'scheme.json'))) {
        return [pscustomobject]@{ Ok = $false; Missing = 'scheme.json'; Unreadable = $null; NothingApplicable = $false; Skipped = @(); TakesImage = $false }
    }
    $bad = Get-StyleUnreadableFile -StyleDir $StyleDir
    if ($bad) {
        return [pscustomobject]@{ Ok = $false; Missing = $null; Unreadable = $bad.Message; NothingApplicable = $false; Skipped = @(); TakesImage = $false }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $StyleDir 'theme.json'))) {
        return [pscustomobject]@{ Ok = $false; Missing = 'theme.json'; Unreadable = $null; NothingApplicable = $false; Skipped = @(); TakesImage = $false }
    }
    # A theme.json with no key the merge writes (Select-StyleThemeFields) is
    # the no-theme.json case again: nothing would reference the scheme.
    # Skipped is what the caller names, once, after the apply. scheme.json's
    # name goes in too, as the merge passes it: Get-StyleUnreadableFile above
    # has already refused a file that does not parse.
    $schemeName = [string](Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json').name
    $picked = Select-StyleThemeFields -Theme (Read-StyleJson -StyleDir $StyleDir -FileName 'theme.json') -SchemeName $schemeName
    $none = ($picked.Fields.Count -eq 0)
    return [pscustomobject]@{ Ok = (-not $none); Missing = $null; Unreadable = $null
                              NothingApplicable = $none; Skipped = @($picked.Skipped); TakesImage = [bool]$picked.TakesImage }
}

function Get-WTBackgroundPromptHint {
    <#
    .SYNOPSIS
    What apply.ps1's background question says a blank answer and 'none' do.

    .DESCRIPTION
    Worded here, not in apply.ps1, because the prompt is asked only at an
    interactive console, where no test reaches it. The hint said "blank = no
    background" for a style with no image to give, while a blank answer kept
    an image the user had set (gap1-3-6). A blank answer offers the bundled
    image when one resolves; otherwise the merge writes no new image and
    decides by ownership, keeping one the user set and clearing one tstyles
    installed. 'none' is -BackgroundImage '': the profile's own image goes,
    and one tstyles put on profiles.defaults.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][string]$BundledImage)

    $none = "'none' = remove this profile's own image, and one tstyles put on profiles.defaults"
    if ($BundledImage) {
        return ("blank = use bundled '" + [System.IO.Path]::GetFileName($BundledImage) + "'; " + $none)
    }
    return ('blank = no new image: keep one you set, clear one tstyles installed; ' + $none)
}

function Get-WTProfileShape {
    <#
    .SYNOPSIS
    What `profiles` actually is in this settings.json, and what a -Target may name.

    .DESCRIPTION
    Windows Terminal writes `"profiles": { "defaults": {...}, "list": [...] }`
    and every read here assumed it. Files in the wild are not always that shape:
    a hand-minimised settings.json can have no `profiles` key at all,
    `"profiles": null` parses to nothing, an interrupted or truncated write
    leaves a zero-byte file (so $Settings ITSELF is $null), and the legacy flat
    form `"profiles": [ ... ]` is an array. Inside an object, `defaults` can be
    missing, `null` (which Windows Terminal loads as a missing block, and which
    a template with an empty key produces), or a value that is not an object.

    HasDefaultsSlot is the load-bearing one, because 'defaults' is the single
    target that does not have to exist yet: an apply creates the block lazily
    with `$Settings.profiles | Add-Member`. That has nothing to add to unless
    `profiles` is a JSON object. Against a missing key or a null it throws "You
    cannot call a method on a null-valued expression"; against the array form it
    is worse and does not throw at all, because Add-Member UNROLLS an array and
    grafts a `defaults` NoteProperty onto every profile IN it -- so the whole
    theme is written inside the first profile, where Windows Terminal ignores it.

    So HasDefaultsSlot means a block exists, or can be created, at
    profiles.defaults: `profiles` is an object and its `defaults` is absent,
    null or an object. It is decided from the VALUE, not the key: deciding from
    `profiles` alone let `"defaults": null` through, the resolver said yes, the
    .bak was spent, and both lazy creations -- which made the block only where
    the key was absent -- wrote into nothing under "Style applied". Defaults is
    the block or $null, so no reader reaches into `profiles` and meets a null
    or a string; DefaultsNotObject says why 'defaults' was refused.

    One question, three readers -- Resolve-WTProfileTarget decides Ok, Entry
    and Available from it, Initialize-WTDefaultsEntry makes the lazy creation
    for Merge-StyleIntoSettings and Set-ProfileFont, and Get-WTSchemeWearer,
    which reset's sweep asks, enumerates Defaults and List.
    Sharing it is the point: the resolver answering "yes, addressable" while the
    merge assumed a shape the file did not have is what spent the user's rolling
    backup and then wrote a comment-stripped settings.json back over their own
    file, under "Style applied" in green.

    ConvertFrom-Json gives a PSCustomObject for `{...}` and an Object[] for
    `[...]`, on pwsh 7 and Windows PowerShell 5.1 alike. The test below asks the
    question structurally rather than by type name -- "is this something a
    member can be hung on", i.e. not null, not a collection, not a scalar --
    because that is the property the lazy creation actually depends on. (Testing
    `-is [pscustomobject]` would be wrong anyway: that accelerator is
    System.Management.Automation.PSObject, which the parsed object is not.)
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowNull()]$Settings)

    $profiles = $null
    try { $profiles = $Settings.profiles } catch { $profiles = $null }

    $isObject = { param($Value)
        $null -ne $Value -and
        $Value -isnot [System.Collections.IEnumerable] -and
        $Value -isnot [System.ValueType]
    }
    $profilesIsObject = & $isObject $profiles

    $hasSlot = $false
    $defaults = $null
    $defaultsNotObject = $false
    if ($profilesIsObject) {
        $value = $null
        if ($profiles.PSObject.Properties.Match('defaults').Count) { $value = $profiles.defaults }
        if ($null -eq $value) {
            $hasSlot = $true
        } elseif (& $isObject $value) {
            $hasSlot = $true
            $defaults = $value
        } else {
            $defaultsNotObject = $true
        }
    }

    $list = @()
    if ($profilesIsObject) {
        # @($null) is a one-element array holding $null, not an empty one, so a
        # profiles object with no `list` key would otherwise report one profile.
        $list = @($profiles.list | Where-Object { $null -ne $_ })
    } elseif ($profiles -is [array]) {
        $list = @($profiles | Where-Object { $null -ne $_ })
    }

    # What the user may pass to -Target, in the order they should see it.
    # 'defaults' is listed only where it can actually be written: offering it
    # for a file that cannot carry it is the error message promising the one
    # answer that is guaranteed to fail.
    $available = @()
    if ($hasSlot) { $available += 'defaults' }
    $available += @($list | ForEach-Object { $_.name } | Where-Object { $_ })

    return [pscustomobject]@{
        HasDefaultsSlot   = $hasSlot
        Defaults          = $defaults
        DefaultsNotObject = $defaultsNotObject
        List              = $list
        Available         = $available
    }
}

function Test-WTSchemeNameEqual {
    <#
    .SYNOPSIS
    Do two colour scheme names name the same scheme? Windows Terminal keys
    its schemes by exact name, so this compares ordinally: 'Forest' is not
    'forest'. -ceq will not do: it is culture-aware, so it ignores a soft
    hyphen and takes a precomposed and a decomposed accent for one letter.

    .DESCRIPTION
    The one comparison of scheme names: every place that decides by one
    asks here, among them ownership (Test-TerminalStylesSchemeName, which
    the apply's gate asks too), the apply's scheme update, reset's sweep and
    its record check, Esc's undo, delete's holder test and submit's lint.
    They compared with -eq, -ne, -contains and a @{} table, all of which
    ignore case, and so took the user's 'Forest' for the style's 'forest'.

    $false when either name is null or empty: an empty name names no scheme.
    #>
    [CmdletBinding()] [OutputType([bool])]
    param([AllowNull()][string]$A, [AllowNull()][string]$B)
    if ([string]::IsNullOrEmpty($A) -or [string]::IsNullOrEmpty($B)) { return $false }
    return [string]::Equals($A, $B, [System.StringComparison]::Ordinal)
}

function Get-WTSchemesWithout {
    <#
    .SYNOPSIS
    A schemes list without the scheme named exactly -Name. Windows Terminal
    keys schemes by exact name, so the names compare through
    Test-WTSchemeNameEqual, not -ne, which ignores case, nor -cne, which is
    culture-aware as -ceq is: the user's 'Forest' stays when the style's
    'forest' goes.

    .DESCRIPTION
    Emits every entry except one whose name equals -Name and, unless
    -KeepNull is given, a null. A scheme with no name is kept, and a null
    -Schemes is an empty list. Callers wrap the call in @().

    The upsert and reset's sweep drop a null, as they always have: a null
    `schemes` once wrote [null, {...}]. Esc's undo passes -KeepNull, because
    it changes nothing in the user's current file beyond the preview.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param([AllowNull()][object[]]$Schemes, [AllowNull()][string]$Name, [switch]$KeepNull)
    foreach ($s in $Schemes) {
        if ($null -eq $s) {
            if ($KeepNull) { $s }
            continue
        }
        if (Test-WTSchemeNameEqual -A ([string]$s.name) -B $Name) { continue }
        $s
    }
}

function Get-WTProfileLabel {
    <#
    .SYNOPSIS
    How tstyles names a place in settings.json: 'profiles.defaults' for the
    defaults block (-IsDefaults), else the profile's name, else
    '(unnamed profile)'.

    .DESCRIPTION
    The one label rule. Get-WTSchemeWearer labels its wearers with it,
    Find-WTProfileAgain the profiles that share a guid (Shared), and
    Get-WTStyledPromptProfile the profile reset names as keeping the prompt.
    Each wrote the rule out for itself, and reset's refusal a fourth time.

    A label is for showing, never for deciding: a profile can be named
    '(unnamed profile)' or 'profiles.defaults'. Which entry is the defaults
    block, and which has no name (Test-WTProfileUnnamed), is asked of the
    entry, as Get-WTSchemeWearer -AsRecord does.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()]$Entry, [switch]$IsDefaults)
    if ($IsDefaults) { return 'profiles.defaults' }
    if (Test-WTProfileUnnamed -Entry $Entry) { return '(unnamed profile)' }
    return [string]$Entry.name
}

function Test-WTProfileUnnamed {
    <#
    .SYNOPSIS
    Does this profile have no name? Its name is missing, null or empty, so no
    -Target reaches it, and Get-WTProfileLabel labels it '(unnamed profile)'.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()]$Entry)
    return [string]::IsNullOrEmpty([string]$Entry.name)
}

function Get-WTSchemeWearer {
    <#
    .SYNOPSIS
    Who wears these colour schemes: one label per wearer, in file order --
    'profiles.defaults', the profile's name, or '(unnamed profile)'
    (Get-WTProfileLabel). -Form picks which wearers: 'Any' (the default),
    'ColorScheme' or 'Other'.
    Windows Terminal keys schemes by exact name, so the names compare
    through Test-WTSchemeNameEqual, not -contains, which ignores case, nor
    -ccontains, which is culture-aware as -ceq is.

    .DESCRIPTION
    The one walk over wearers. Reset asks it before its sweep removes the
    scheme a reset leaves unused, before it clears the record of a style
    nothing wears any more, and in its refusal, to name the other profiles
    on the scheme. A profile wears a scheme through its colorScheme or its
    unfocusedAppearance.colorScheme, each either a name or Windows
    Terminal's {light, dark} pair. The sweep used to read only a string
    colorScheme, so it deleted a scheme a profile still wore through a pair,
    or when unfocused.

    -Form asks the same walk which of those ways counts, the defaults block
    and a profile alike:
    - 'Any', the default: every way. The sweep, the record check and Esc's
      undo ask this, because a scheme worn any way is in use.
    - 'ColorScheme': its own colorScheme, as a string naming one of -Scheme.
      That is what an apply writes and what reset strips, so an apply and a
      reset can take the scheme off it. The refusal's -Target advice names
      these.
    - 'Other': any other way -- its own colorScheme as a {light, dark} pair,
      or unfocusedAppearance.colorScheme, a name or a pair. An apply never
      writes those, and reset leaves them alone, so the refusal names these
      as keeping the scheme in use.
    A wearer can be in both answers: a profile on the scheme by name that
    also wears it when unfocused. 'Any' is the two together.

    -Except leaves one entry out, by reference: reset's refusal leaves out
    its own target, whose label a namesake or the defaults block can share.
    -AsRecord answers @{ Label; Entry; IsDefaults; Unnamed } per wearer
    instead of the label, so a caller that treats the defaults block, or a
    profile with no name (Test-WTProfileUnnamed), apart asks the entry: a
    profile can be named '(unnamed profile)' or 'profiles.defaults'.

    Get-WTProfileShape says what `profiles` is, for all four shapes it
    knows: the defaults block is walked when it is an object, then every
    profile of the list. Nothing for an empty -Scheme. A wearer is named
    once, however many of its values match.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [AllowNull()]$Settings,
        [AllowNull()][string[]]$Scheme,
        [ValidateSet('Any', 'ColorScheme', 'Other')][string]$Form = 'Any',
        [AllowNull()][object]$Except,
        [switch]$AsRecord
    )

    $names = @($Scheme | Where-Object { -not [string]::IsNullOrEmpty($_) })
    if ($names.Count -eq 0) { return }

    # Does one colorScheme value name one of them? A string is one name; any
    # other value gives its light and its dark, where they are strings.
    $valueWears = { param($Value)
        if ($null -eq $Value) { return $false }
        $given = @()
        if ($Value -is [string]) {
            $given = @($Value)
        } else {
            foreach ($k in 'light', 'dark') {
                $m = @($Value.PSObject.Properties.Match($k))
                if ($m.Count -and $m[0].Value -is [string]) { $given += $m[0].Value }
            }
        }
        foreach ($g in $given) {
            foreach ($n in $names) { if (Test-WTSchemeNameEqual -A $g -B $n) { return $true } }
        }
        return $false
    }
    $wears = { param($Entry)
        # Assigned, not returned from a block: a pipeline would unroll a value
        # that is an array, and a one-element array would pass for a name.
        $own = $null
        $p = @($Entry.PSObject.Properties.Match('colorScheme'))
        if ($p.Count) { $own = $p[0].Value }
        $byName = ($own -is [string]) -and (& $valueWears $own)
        $byOther = ($null -ne $own) -and ($own -isnot [string]) -and (& $valueWears $own)
        if (-not $byOther) {
            $u = @($Entry.PSObject.Properties.Match('unfocusedAppearance'))
            if ($u.Count -and $null -ne $u[0].Value -and $u[0].Value -isnot [string]) {
                $q = @($u[0].Value.PSObject.Properties.Match('colorScheme'))
                if ($q.Count) { $byOther = [bool](& $valueWears $q[0].Value) }
            }
        }
        if ($Form -eq 'ColorScheme') { return $byName }
        if ($Form -eq 'Other') { return $byOther }
        return ($byName -or $byOther)
    }

    $emit = { param($Entry, [bool]$IsDefaults)
        if ($null -ne $Except -and [object]::ReferenceEquals($Entry, $Except)) { return }
        $label = Get-WTProfileLabel -Entry $Entry -IsDefaults:$IsDefaults
        if (-not $AsRecord) { return $label }
        [pscustomobject]@{
            Label      = $label
            Entry      = $Entry
            IsDefaults = $IsDefaults
            Unnamed    = ((-not $IsDefaults) -and (Test-WTProfileUnnamed -Entry $Entry))
        }
    }

    $shape = Get-WTProfileShape -Settings $Settings
    if ($null -ne $shape.Defaults -and (& $wears $shape.Defaults)) { & $emit $shape.Defaults $true }
    foreach ($entry in @($shape.List)) {
        if (& $wears $entry) { & $emit $entry $false }
    }
}

function Initialize-WTDefaultsEntry {
    <#
    .SYNOPSIS
    The profiles.defaults block to write into, created if it is absent or null.

    .DESCRIPTION
    The one lazy creation. Merge-StyleIntoSettings and Set-ProfileFont each had
    a copy, and both made the block only where the KEY was absent -- so a
    `"defaults": null` passed the shape guard and both wrote into nothing.

    Absent or null means created. A null is replaced where it stands, so
    `defaults` keeps its place before `list` (Add-Member -Force re-adds the
    member at the end). Returns $null for every shape that cannot carry the
    block, which is each caller's existing "no target" answer.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowNull()]$Settings)

    $shape = Get-WTProfileShape -Settings $Settings
    if (-not $shape.HasDefaultsSlot) { return $null }
    if ($null -ne $shape.Defaults)   { return $shape.Defaults }
    $block = [pscustomobject]@{}
    if ($Settings.profiles.PSObject.Properties.Match('defaults').Count) {
        $Settings.profiles.defaults = $block
    } else {
        $Settings.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue $block
    }
    return $block
}

function Test-WTProfileRunsPowerShell {
    <#
    .SYNOPSIS
    Does this Windows Terminal profile start PowerShell? Decides whether an
    apply installs the style's prompt. Pure.

    .DESCRIPTION
    The one copy of the rule, for the module's apply path, the picker and
    apply.ps1. Each used to carry its own, and all three wanted `pwsh.exe` or
    `powershell.exe` somewhere in the commandline, so a profile running `pwsh`,
    which Windows Terminal resolves off PATH, took the colours and never the
    prompt.

    It counts when the PowerShell Core dynamic profile's source says so (that
    profile carries no commandline); when the program the commandline starts is
    pwsh or powershell, with or without .exe and a path; or by that old match,
    kept so every profile it accepted still counts -- `cmd.exe /k pwsh.exe`
    does start PowerShell.

    The program is the quoted part when the commandline opens with a quote.
    When it opens with a path (a drive, `\\` or `%`), it runs to the first
    `.exe` that ends a word, so an unquoted `C:\Program Files\...\pwsh.exe` is
    one program, as Windows resolves it. Otherwise it is the first word: only
    a path is read past a space, or `pwsh -Command C:\x\init.exe a` would be
    taken for init.exe.
    #>
    [CmdletBinding()]
    param([AllowNull()]$Entry)
    if ($null -eq $Entry) { return $false }
    if ("$($Entry.source)" -eq 'Windows.Terminal.PowershellCore') { return $true }
    $cmd = "$($Entry.commandline)".Trim()
    if (-not $cmd) { return $false }
    if ($cmd.StartsWith('"')) {
        $end = $cmd.IndexOf('"', 1)
        $program = if ($end -lt 0) { $cmd.Substring(1) } else { $cmd.Substring(1, $end - 1) }
    } elseif ($cmd -match '^(?:[A-Za-z]:|\\\\|%)' -and $cmd -match '^(?<p>.*?\.exe)(?=\s|$)') {
        $program = $Matches['p']
    } else {
        $program = ($cmd -split '\s+', 2)[0]
    }
    $leaf = @($program -split '[\\/]')[-1]
    if ($leaf -match '^(?i:pwsh|powershell)(?i:\.exe)?$') { return $true }
    return ($cmd -match '(?i)\bpwsh\.exe\b' -or $cmd -match '(?i)\bpowershell\.exe\b')
}

function Resolve-WTProfileTarget {
    <#
    .SYNOPSIS
    Resolve a -Target name against settings.json. Reports nothing; decides only.

    .DESCRIPTION
    One rule, four callers. Apply, reset, font and the picker each resolved the
    target themselves, and each did it at a different point relative to the
    damage -- which is how a mistyped -Target came to destroy the rolling
    backup on two of them while erroring cleanly on a third.

    Ok vs Entry is a real distinction, not a convenience. 'defaults' is
    ADDRESSABLE without existing (an apply creates the block lazily) so Ok can be
    $true with no Entry -- and reset has nothing to strip from a profile that is
    not there. Callers that write want Ok; callers that modify an existing entry
    want Entry. Addressable is not unconditional, though: it needs a `profiles`
    object and a `defaults` that is absent, null or an object --
    Get-WTProfileShape's question.

    Available is for the caller's error message, so every one of them can name
    the same set of real profiles.

    TieBreak says HOW a duplicated name was resolved, because the caller has to
    tell the user: 'Session' when $PreferGuid picked one of the namesakes,
    'First' when it could not and the file order decided. It is $null exactly
    when Ambiguous is $false.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()]$Settings,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetName,
        # The session's own profile GUID. Used ONLY to disambiguate between
        # profiles that share $TargetName -- never to override a different
        # -Target the user asked for explicitly. Ambient default with a seam,
        # like Test-InteractiveConsole, so every caller gets it right without
        # threading it through five call sites.
        [AllowEmptyString()][string]$PreferGuid = $env:WT_PROFILE_ID
    )

    $shape     = Get-WTProfileShape -Settings $Settings
    $list      = $shape.List
    $available = $shape.Available

    if ($TargetName -eq 'defaults') {
        # Ok was $true here UNCONDITIONALLY, and that is the whole of the defect
        # this guard closes. Apply-StyleDirect's -Target guard asks this
        # question, so it passed for a settings.json with no `profiles` object;
        # the rolling backup was spent; Merge-StyleIntoSettings then threw "You
        # cannot call a method on a null-valued expression" on the lazy
        # creation. A method call on null aborts the STATEMENT, not the command,
        # so the assignment never happened, $settings still held the
        # parsed-but-unmerged object, and the write on the next line re-
        # serialized it: every JSONC comment in the user's file deleted, "Style
        # applied" in green, and no profile touched. Run it twice and the .bak
        # -- the one copy that still had the comments -- was overwritten with
        # the stripped file. See Get-WTProfileShape for the shapes.
        #
        # The same failure came back through `"defaults": null`: the guard asked
        # about `profiles`, and both lazy creations asked whether the KEY
        # existed. Ok and Entry now come from the value, through the shape.
        return [pscustomobject]@{
            Ok                = $shape.HasDefaultsSlot
            Entry             = $shape.Defaults
            IsDefaults        = $true
            Available         = $available
            Ambiguous         = $false
            TieBreak          = $null
            DefaultsNotObject = $shape.DefaultsNotObject
        }
    }

    # NOT $matches: that is an AUTOMATIC variable, rewritten by every -match
    # in the same scope. Correct here only because this function uses none --
    # and one -match added above the reads below would silently replace the
    # profile list with regex capture strings. Measured: a 2-element list
    # became a 1-element list of [String] after a single unrelated -match.
    $named = @($list | Where-Object name -eq $TargetName)

    # Windows Terminal allows two profiles with the SAME name and different
    # GUIDs -- a hand-copied profile, or a dynamic/fragment profile colliding
    # with a manually defined one. Every resolution here was
    # `Select-Object -First 1`, and Get-CurrentWTProfileName finds the session's
    # entry by $env:WT_PROFILE_ID and then returns only its NAME, throwing the
    # GUID away. So `tstyles <style>` in the SECOND of two same-named profiles
    # styled the first one: the user's own window was unchanged, an unrelated
    # profile was silently restyled, "Style applied" printed in green, and
    # -Target could not rescue it because the two are indistinguishable by name.
    # `tstyles reset` then stripped the same wrong profile.
    #
    # The GUID only breaks a tie. If it names a profile whose name is NOT
    # $TargetName, the user asked for a different profile than the one they are
    # sitting in, and that request wins.
    $entry    = $null
    $tieBreak = $null
    if ($named.Count -gt 1) {
        if ($PreferGuid) {
            $entry = $named | Where-Object { $_.guid -eq $PreferGuid } | Select-Object -First 1
        }
        # Recorded HERE, where the choice is actually made. The note the callers
        # print used to assert "Applied to the one this session is running in"
        # on every ambiguous resolution -- false whenever $PreferGuid names a
        # THIRD profile (reset run from an Ubuntu tab, say), which is the
        # ordinary modern-WT shape. Re-deriving it at the call site would be a
        # second copy of this decision, so the decision reports itself.
        $tieBreak = if ($entry) { 'Session' } else { 'First' }
    }
    if (-not $entry) { $entry = $named | Select-Object -First 1 }

    return [pscustomobject]@{
        Ok = [bool]$entry; Entry = $entry; IsDefaults = $false; Available = $available
        # A fact about the file, like Available: carried so the one message
        # function can name why 'defaults' is not on offer.
        DefaultsNotObject = $shape.DefaultsNotObject
        # True when the name alone was not enough to identify a profile.
        Ambiguous = ($named.Count -gt 1)
        # 'Session', 'First', or $null when there was no tie to break.
        TieBreak  = $tieBreak
    }
}

function Find-WTProfileAgain {
    <#
    .SYNOPSIS
    The profile a session's -TargetName named in -Original, found again in
    -Current: Resolve-WTProfileTarget's result, for the profile in -Current,
    and Shared.

    .DESCRIPTION
    The one lookup the undo (Undo-WTSettingsPreview) and the commits all
    call: the picker's Enter and the tuner's and the creator's saves, through
    Resolve-WTSessionTarget. They looked the target up by the name the
    session opened with, so a profile renamed meanwhile, in Windows
    Terminal's Settings UI say, was not found, and a profile that took its
    name could be. A rename keeps the guid, so the guid is how the undo and
    the commits find the profile the preview was written to, and a namesake
    never stands in for it.

    -TargetName is resolved in -Original as the preview's merge resolved it,
    with the same tie-break ($env:WT_PROFILE_ID). When that entry has a
    guid, the answer is the one profile in -Current that carries it, the
    guids compared ignoring case as the tie-break compares them, and never
    a profile that only shares the name. Ok is $false when no profile
    carries it, or more than one does. Ambiguous stays $false, and TieBreak
    $null, because they say how a tie between names was broken.

    Shared names the profiles in -Current that carry that guid when two or
    more do, in file order, labelled by Get-WTProfileLabel, as
    Get-WTSchemeWearer labels them: the name, or '(unnamed profile)'.
    Nothing tells which of them the preview
    was written to, so the undo leaves the file as it is and names them
    (Undo-WTSettingsPreview's Lost). Every other answer has an empty Shared,
    never $null, and this is the only place that counts the carriers.

    A target with no guid is resolved in -Current by name, as before, the
    tie-break included. So is one whose guid -Original already gives to two
    profiles: the guid cannot tell them apart, and Enter on a file that did
    not change merges the file as it was found by name, so refusing the
    guid would refuse every Enter on it. 'defaults' is the defaults block of
    -Current.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()]$Original,
        [Parameter(Mandatory)][AllowNull()]$Current,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetName
    )

    if ($TargetName -eq 'defaults') {
        return (Resolve-WTProfileTarget -Settings $Current -TargetName 'defaults' |
                Add-Member -NotePropertyName Shared -NotePropertyValue ([string[]]@()) -PassThru)
    }

    $guid = [string](Resolve-WTProfileTarget -Settings $Original -TargetName $TargetName).Entry.guid
    $inOriginal = @((Get-WTProfileShape -Settings $Original).List | Where-Object { [string]$_.guid -eq $guid })
    if (-not $guid -or $inOriginal.Count -gt 1) {
        return (Resolve-WTProfileTarget -Settings $Current -TargetName $TargetName |
                Add-Member -NotePropertyName Shared -NotePropertyValue ([string[]]@()) -PassThru)
    }

    $shape = Get-WTProfileShape -Settings $Current
    $inCurrent = @($shape.List | Where-Object { [string]$_.guid -eq $guid })
    $entry = $null
    $shared = [string[]]@()
    if ($inCurrent.Count -eq 1) {
        $entry = $inCurrent[0]
    } elseif ($inCurrent.Count -gt 1) {
        $shared = [string[]]@($inCurrent | ForEach-Object { Get-WTProfileLabel -Entry $_ })
    }
    return [pscustomobject]@{
        Ok = ($inCurrent.Count -eq 1); Entry = $entry; IsDefaults = $false; Available = $shape.Available
        DefaultsNotObject = $shape.DefaultsNotObject
        Ambiguous = $false; TieBreak = $null
        Shared = $shared
    }
}

function Resolve-WTSessionTarget {
    <#
    .SYNOPSIS
    The name a preview session's commit applies its style by, in the file as
    it is now, or the reason it must not: @{ Name; Reason }.

    .DESCRIPTION
    The one decision the picker's Enter (Complete-PickerSettingsCommit) and
    the tuner's and the creator's saves (Resolve-WTSessionSaveTarget) share.
    Each session opened on a profile by name, and each commit applies by
    name, through Merge-StyleIntoSettings. The saves applied by the name the
    session opened with: a profile renamed meanwhile was not found, and a
    profile that took the name was styled instead, one the session never
    previewed. Enter had already stopped doing either.

    The profile is found again by its guid (Find-WTProfileAgain) and named
    by the name it has now, but only when that name reaches it:
    Resolve-WTProfileTarget, the lookup the merge makes, must land on the
    same guid. Otherwise Name is $null and Reason says why, a clause the
    caller prints after a colon, in the words Enter has always used; -By
    names the session in it. 'defaults' is the defaults block, which has no
    guid and no name to change, and is never refused.

    -Original and -Current are the file as the session found it and as it
    is now, parsed; -TargetName is the name the session opened with.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()]$Original,
        [Parameter(Mandatory)][AllowNull()]$Current,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetName,
        [Parameter(Mandatory)][ValidateSet('picker', 'tuner', 'creator')][string]$By
    )
    if ($TargetName -eq 'defaults') { return @{ Name = $TargetName; Reason = $null } }

    $again = Find-WTProfileAgain -Original $Original -Current $Current -TargetName $TargetName
    # The names come from the user's file: printed visible, on one line.
    $was = ConvertTo-VisibleText -Text $TargetName -SingleLine
    $name = [string]$again.Entry.name
    # A profile found by its guid whose name is gone answers to no name.
    if (-not $again.Ok -or -not $name) {
        return @{ Name = $null; Reason = "the profile '$was' was removed, renamed or unnamed, or its guid was changed or given to another profile, while the $By was open" }
    }
    $guid = [string]$again.Entry.guid
    if ($guid -and [string](Resolve-WTProfileTarget -Settings $Current -TargetName $name).Entry.guid -ne $guid) {
        if ($name -cne $TargetName) {
            $is = ConvertTo-VisibleText -Text $name -SingleLine
            return @{ Name = $null; Reason = "the profile '$was' is named '$is' now, and a style applied by that name would land on another profile" }
        }
        return @{ Name = $null; Reason = "a style applied by the name '$was' would land on another profile now" }
    }
    return @{ Name = $name; Reason = $null }
}

function Get-WTTargetNotFoundMessage {
    <#
    .SYNOPSIS
    The one sentence every caller says when Resolve-WTProfileTarget says no.

    .DESCRIPTION
    Three callers wrote this message, two of them identically, and all three
    ended in "Available: " + the list -- which is a dead end when the list is
    EMPTY. That is not a hypothetical shape: it is exactly the settings.json
    that used to be accepted for -Target defaults and then cost the user their
    JSONC comments (no `profiles` key, a null one, a zero-byte file). Refusing
    it is the fix; refusing it with a sentence that stops mid-air would only
    move the confusion.

    A `defaults` that is present but not an object gets its own sentence:
    "not found" is false about a key the user can see, and "'profiles' key is
    missing" is false about a `profiles` object.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()]$ResolvedTarget,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetName
    )

    $available = @()
    $defaultsNotObject = $false
    if ($ResolvedTarget) {
        $available = @($ResolvedTarget.Available)
        $defaultsNotObject = [bool]$ResolvedTarget.DefaultsNotObject
    }
    # Concatenated, never passed through -f: the sentences carry {}.
    if ($defaultsNotObject -and $TargetName -eq 'defaults') {
        $msg = "Windows Terminal's settings.json cannot take -Target defaults: its 'defaults' under " +
               "'profiles' is not an object, so there is nothing to write into. Make it {} or remove it."
        if ($available.Count) { $msg += " Available: $($available -join ', ')" }
        return $msg
    }
    if ($defaultsNotObject -and -not $available.Count) {
        return ("Windows Terminal's settings.json has no profile to apply to: it lists none, and its " +
                "'defaults' under 'profiles' is not an object. Make it {} or remove it.")
    }
    if (-not $available.Count) {
        # "not an object" rather than "empty": `"profiles": {}` IS usable -- the
        # defaults block can be created in it -- so this list names only the
        # shapes that are not.
        return ("Windows Terminal's settings.json has no profile to apply to: its 'profiles' key is " +
                "missing, null, or not an object. Check the file, or let Windows Terminal rewrite it.")
    }
    return "Windows Terminal profile '$TargetName' not found. Available: $($available -join ', ')"
}

function Write-AmbiguousTargetNote {
    <#
    .SYNOPSIS
    Say that a -Target name matched more than one profile, and which one won.

    .DESCRIPTION
    Two Windows Terminal profiles may carry the same `name`, and from outside
    they are indistinguishable: -Target cannot separate them, so a user cannot
    check which one a command chose. Resolve-WTProfileTarget breaks the tie with
    the session's own GUID, which is almost always what was wanted -- and
    "almost always" is worth one line wherever it is acted on.

    It was acted on in five places and said in one. `tstyles <style>` printed
    the note; the picker, `tstyles reset`, `tstyles font` and the standalone
    apply.ps1 resolved the same tie in silence -- and reset is the one that
    matters most, because it strips every field an apply may write (padding,
    opacity, useAcrylic, font.face among them) off whichever namesake it picked
    and then reports "Reset '<name>' to its unstyled default." in green.

    So the note lives here, next to the resolver, and every caller that acts on
    a resolution reads it. $Verb is the caller's own word for what it did, so
    the sentence stays true for a reset as well as an apply.

    The second line is NOT unconditional. It claimed the session's profile every
    time, which is false when the tie could not be broken -- the session is in a
    third profile, or there is no WT_PROFILE_ID at all -- and that is precisely
    the sentence a user reads to decide whether the right profile was hit. The
    resolver records which branch it took; this only reports it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()]$ResolvedTarget,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetName,
        # The caller's verb: 'Applied to', 'Reset', 'Applying to'.
        [string]$Verb = 'Used'
    )

    if (-not $ResolvedTarget -or -not $ResolvedTarget.Ambiguous) { return }

    Write-Host "  Note: more than one profile is named '$TargetName'." -ForegroundColor DarkGray
    if ($ResolvedTarget.TieBreak -eq 'Session') {
        Write-Host ("  {0} the one this session is running in." -f $Verb) -ForegroundColor DarkGray
    } else {
        Write-Host ("  {0} the first one in settings.json, guid {1}." -f
                    $Verb, $ResolvedTarget.Entry.guid) -ForegroundColor DarkGray
    }
}

function Copy-WTSettingsToStampedName {
    <#
    .SYNOPSIS
    Copy settings.json (or -From) to settings.json.bak-<yyyyMMdd-HHmmss>
    beside it, under a name no file holds yet. Returns the path; throws,
    leaving nothing behind, when it cannot.

    .DESCRIPTION
    The one writer of those names: the first copy (Save-WTSettingsKeptCopy)
    and apply.ps1's copy at every run each count the other's, so one rule
    names both. A name a file holds already -- two apply.ps1 runs in the same
    second, or a run and a first copy -- gets -1, -2, ...: a copy is never
    written over another. The stamp is formatted with the invariant culture,
    whose calendar is Gregorian.

    Copied to a temporary name outside the pattern first, then moved onto the
    final one, so a copy cut short never leaves a truncated settings.json.bak-*
    that would count as the first copy and stop every later one.
    [System.IO.File]::Move rather than Move-Item: it refuses a final name a
    file holds, where Move-Item -Force and Copy-Item replace it, so a name is
    claimed or not, with no window between a check and the write. And the
    rolling .bak's Copy-Item stays the only Copy-Item on a write's path, so a
    test can fail the .bak alone. Anything but a file at a final name -- a
    directory -- is a failure, not a name to step past.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$From
    )
    $full = [System.IO.Path]::GetFullPath($Path)
    $source = if ($From) { [System.IO.Path]::GetFullPath($From) } else { $full }
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)
    $tmp = '{0}.tstyles-keep-{1}.tmp' -f $full, [guid]::NewGuid().ToString('n')
    try {
        [System.IO.File]::Copy($source, $tmp)
        for ($n = 0; $n -lt 1000; $n++) {
            $dest = if ($n -eq 0) { "$full.bak-$stamp" } else { "$full.bak-$stamp-$n" }
            if ([System.IO.File]::Exists($dest)) { continue }
            try {
                [System.IO.File]::Move($tmp, $dest)
                return $dest
            } catch [System.IO.IOException] {
                # Taken between the check and the move, by another process:
                # the next name. Anything else stands.
                if (-not [System.IO.File]::Exists($dest)) { throw }
            }
        }
        throw ('every name for {0}.bak-{1} is taken' -f $full, $stamp)
    } finally {
        if ([System.IO.File]::Exists($tmp)) {
            try { [System.IO.File]::Delete($tmp) } catch { }
        }
    }
}

function Save-WTSettingsKeptCopy {
    <#
    .SYNOPSIS
    The first copy of settings.json: settings.json.bak-<stamp>, taken once and
    never changed or deleted. @{ Status; Path; Reason }, and never throws.

    .DESCRIPTION
    settings.json is the user's file, and the one rolling .bak is overwritten
    by every write: after an apply, a second apply and a reset, nothing kept
    still held their own colour scheme, font or JSONC comments. Every other
    user-owned file has a first-touch copy (Save-FirstTouchBackup); this is
    settings.json's.

    A first touch is told by the folder, not a record in the data root: any
    FILE named settings.json.bak-* beside it -- an earlier copy, or one
    apply.ps1 took -- means one is there already ('exists'). A user who deletes
    it gets a new one at the next change. 'none': there is no settings.json.

    -From copies that file instead of settings.json: the picker's Enter, whose
    settings.json holds its last preview by then, hands over its session's
    copy of the file as it found it. Never a preview: a source that still
    holds one a closed session left, because putting it back failed, is
    refused ('failed', and the next write tries again), since a first copy is
    never taken twice (Test-FilePreviewHoldsPreview).

    Copied, named and stamped by Copy-WTSettingsToStampedName, the writer
    apply.ps1's copies go through too.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$From
    )

    $out = @{ Status = 'exists'; Path = $null; Reason = $null }
    try {
        $source = if ($From) { $From } else { $Path }
        if (-not [System.IO.File]::Exists($Path) -or -not [System.IO.File]::Exists($source)) {
            $out.Status = 'none'
            return $out
        }
        $full = [System.IO.Path]::GetFullPath($Path)
        $prefix = [System.IO.Path]::GetFileName($full) + '.bak-'
        foreach ($f in [System.IO.Directory]::GetFiles([System.IO.Path]::GetDirectoryName($full))) {
            if ([System.IO.Path]::GetFileName($f).StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $out
            }
        }
        $record = Read-FilePreviewRecord -Kind WindowsTerminal -Path $Path
        if ($record.Valid) {
            $orig = (Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $Path).Original
            $found = if ([System.IO.File]::Exists($orig)) { Read-FilePreviewText -Path $orig } else { $null }
            if (Test-FilePreviewHoldsPreview -Record $record.Data -Text (Read-FilePreviewText -Path $source) -Found $found) {
                $out.Status = 'failed'
                $out.Reason = 'it still holds a tstyles {0} preview that could not be put back' -f $record.Data.by
                return $out
            }
        }
        $out.Path = Copy-WTSettingsToStampedName -Path $Path -From $source
        $out.Status = 'taken'
    } catch {
        $out.Status = 'failed'
        $out.Reason = $_.Exception.GetBaseException().Message
    }
    return $out
}

function Get-WTSettingsKeptCopyNote {
    <#
    .SYNOPSIS
    What to say about Save-WTSettingsKeptCopy's result: one line, or $null when
    there is nothing to say ('exists', 'none').

    .DESCRIPTION
    The line a committed write prints as it takes the copy, beside the rolling
    .bak; the picker's Enter, which commits before its screen clear, says it
    after the clear (Show-FilePreviewBackupNote). No line calls the
    copy "the original": for a user updating from a version that did not keep
    one, it holds the file as it was at their first change after the update.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Result)
    switch ($Result.Status) {
        'taken' {
            return ('Kept a copy of settings.json as it was before this change: {0} (tstyles never changes or deletes it)' -f $Result.Path)
        }
        'failed' {
            return ('Warning: could not keep a copy of settings.json before this change ({0}); tstyles tries again the next time it writes the file.' -f $Result.Reason)
        }
    }
    return $null
}

function Write-WTSettingsKeptCopyNote {
    <#
    .SYNOPSIS
    Says what taking the first copy came to: its path in gray, a failure in
    yellow, nothing when one was already there.

    .DESCRIPTION
    One printer for every place that says it -- the rolling backup's own
    line, the picker's commit (Show-FilePreviewBackupNote), the tuner's and
    the creator's saves -- so the line and its colours cannot drift apart.
    #>
    [CmdletBinding()]
    param([AllowNull()]$Result, [string]$Indent = '')
    if (-not $Result) { return }
    $note = Get-WTSettingsKeptCopyNote -Result $Result
    if (-not $note) { return }
    $color = if ($Result.Status -eq 'failed') { 'Yellow' } else { 'Gray' }
    Write-Host ($Indent + $note) -ForegroundColor $color
}

function Save-WTSettingsSessionKeptCopy {
    <#
    .SYNOPSIS
    The first copy of settings.json at a tuner's or creator's save: taken
    from the file that session found, before its preview comes out.

    .DESCRIPTION
    Their save takes the preview out (Restore-FilePreview -End) and then
    applies through Apply-StyleDirect, whose backup comes after. In a file
    that changed while the session was open, -End writes back the file as
    it is now without the preview -- re-serialized, comments and layout
    gone -- and deletes the session's copy of the file as found: a first
    copy taken by the apply would be of that file, and the file the session
    found would be nowhere. So it is taken here, from that copy while there
    is one (Get-FilePreviewFoundCopy), else from settings.json, which no
    preview has written; the picker's Enter takes it from the same copy,
    through its hook's -From. Once taken, the apply's own try answers
    'exists'. Nothing for no session, or one that is not Windows Terminal's.
    #>
    [CmdletBinding()]
    param([AllowNull()][hashtable]$Session)
    if (-not $Session -or $Session.Kind -ne 'WindowsTerminal') { return $null }
    $from = Get-FilePreviewFoundCopy -Session $Session
    if ($from) { return Save-WTSettingsKeptCopy -Path $Session.Path -From $from }
    return Save-WTSettingsKeptCopy -Path $Session.Path
}

function Resolve-WTSessionSaveTarget {
    <#
    .SYNOPSIS
    The profile a tuner's or a creator's save applies its style to, after
    its put-back: Resolve-WTSessionTarget's @{ Name; Reason }, on
    settings.json as it is now.

    .DESCRIPTION
    Both saves take the preview out (Restore-FilePreview -End) and then
    apply through Apply-StyleDirect, by name. They passed the name the
    session opened with, so a rename made while they were open failed the
    apply, and a name swap styled the other profile. They ask here instead,
    and pass Name to Apply-StyleDirect -Target, or apply nothing and print
    Reason (Write-SavedStyleNotAppliedNote).

    A file that cannot be read or parsed now gives the name the session
    opened with, and no Reason: Apply-StyleDirect reads the file itself and
    says what is wrong with it, as it always has.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Session)
    $asFound = $null
    $asNow = $null
    try {
        $now = Read-FilePreviewText -Path $Session.Path
        if ($null -ne $Session.OriginalText -and $null -ne $now) {
            # The file as found may hold comments, which 5.1's ConvertFrom-Json rejects.
            $asFound = ConvertFrom-JsoncText $Session.OriginalText
            $asNow = ConvertFrom-JsoncText $now
        }
    } catch {
        $asNow = $null
    }
    if ($null -eq $asFound -or $null -eq $asNow) { return @{ Name = $Session.TargetName; Reason = $null } }
    return (Resolve-WTSessionTarget -Original $asFound -Current $asNow -TargetName $Session.TargetName -By $Session.By)
}

function Write-SavedStyleNotAppliedNote {
    <#
    .SYNOPSIS
    The line the creator's and the tuner's saves end with when the style was
    saved and not applied: where it is, and how to apply it.

    .DESCRIPTION
    One printer for both saves, which end the same way. -Verb is the
    creator's 'Created' or the tuner's 'Saved'. -Reason is why the save
    applied nothing (Resolve-WTSessionSaveTarget), said after a colon; with
    none, the apply itself gave up and has said why.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Created', 'Saved')][string]$Verb,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][string]$Path,
        [AllowNull()][string]$Reason
    )
    $why = ''
    if ($Reason) { $why = ': ' + $Reason }
    Write-Host ("{0} '{1}', but it could not be applied{2}. It is saved in {3}; to apply it: tstyles {1}" -f
                $Verb, $Name, $why, $Path) -ForegroundColor Yellow
}

function Save-SettingsBackup {
    <#
    .SYNOPSIS
    Take the rolling settings.json.bak -- only once the operation is known possible.

    .DESCRIPTION
    Taking this backup is itself DESTRUCTIVE: there is one .bak, and writing it
    consumes the user's undo of their last real apply. So a command that turns
    out to do nothing must not take it.

    That is why -ResolvedTarget is MANDATORY and is checked here. It is not
    defensive typing -- it is the invariant made structural. A caller cannot
    take the backup before resolving the target, because it has nothing to pass
    until it has. `tstyles reset -Target <typo>` and `tstyles font <name>
    -Target <typo>` both used to copy settings.json over the backup and only
    then discover the profile did not exist, printing "nothing to reset" over
    the wreckage of the user's one-line undo.

    Copy-Item rather than a read/write round-trip, so the bytes are preserved
    exactly -- a BOM included.

    Every write that is not a preview passes here, so this is also where the
    first copy is taken (Save-WTSettingsKeptCopy), after the same check: a
    command that does nothing leaves no new file either.

    -From copies that file to the .bak, and to the first copy, instead of
    $Path. It is for the picker's Enter, whose settings.json holds its last
    preview by then: both are the file as the picker found it, from the copy
    its session keeps.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        # The result of Resolve-WTProfileTarget for the operation about to run.
        [Parameter(Mandatory)][AllowNull()]$ResolvedTarget,
        # The picker's Enter: it commits before its screen clear, so a line
        # printed here would be wiped unread. Nothing is printed; the first
        # copy's result goes to -Report, and a failure to roll the .bak throws
        # (Complete-FilePreview -BeforeChange keeps it as BackupReason), to be
        # said after the clear.
        [switch]$Quiet,
        [string]$From,
        # A hashtable that gets KeptCopy, the first copy's result, before the
        # .bak is written: a .bak that then fails does not lose the news that
        # the copy exists.
        [hashtable]$Report
    )

    if (-not $ResolvedTarget -or -not $ResolvedTarget.Ok) {
        throw "Save-SettingsBackup called before the target was known to be valid. This is a bug: the backup consumes the user's undo, so it must be taken only once the operation is known to be possible."
    }

    $source = if ($From) { $From } else { $Path }
    $kept = Save-WTSettingsKeptCopy -Path $Path -From $source
    if ($null -ne $Report) { $Report.KeptCopy = $kept }
    if (-not $Quiet) { Write-WTSettingsKeptCopyNote -Result $kept }
    Copy-Item -LiteralPath $source -Destination "$Path.bak" -Force -ErrorAction Stop
    if (-not $Quiet) {
        Write-Host "Backed up settings to: $Path.bak" -ForegroundColor Gray
    }
}

function Get-BackupFailureNote {
    <#
    .SYNOPSIS
    What a caller says when the rolling settings.json.bak could NOT be taken.

    .DESCRIPTION
    One sentence, in one place, for every write that rolls the one .bak: the
    apply, the reset and the font writer, and the picker's Enter.
    Three of them said nothing at all: the call sat in `try { ... } catch { }`,
    so a Copy-Item that really failed -- measured with the .bak alone unwritable
    while its directory stayed writable, which is what a sync client, an editor
    or an AV scanner holding the file open looks like -- rewrote settings.json
    and left the .bak holding the state from the user's LAST REAL APPLY, with
    not one word on screen. On the success path the same site prints "Backed up
    settings to: <path>", so failure and success differed only by an absence;
    with -Quiet they were byte-identical.

    The recovery docs teach that file, beside the first copy, as the route
    back to a colorScheme, a font.face or the JSONC comments an apply drops,
    so "the backup could not be taken" and "the backup was taken" must not be
    the same outcome.

    -InFrame is for the picker's Enter, which rolls the .bak before its screen
    clear: the line is printed after the clear (Show-FilePreviewResult, and the
    picker's finally), so it is phrased as a standing state rather than as
    something happening now.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Reason,
        [switch]$InFrame
    )

    if ($InFrame) {
        return "  ! settings.json.bak could not be written ($Reason) -- your undo is still the copy the last apply left"
    }
    return "Warning: could not write backup ($Reason); proceeding anyway."
}

function Show-SettingsRestoreFailure {
    <#
    .SYNOPSIS
    What the picker, the tuner and the creator print, in place of
    "Reverted.", when settings.json could not be put back the way they found
    it.

    .DESCRIPTION
    Each puts the file back on Esc and in its finally (the tuner on an
    aborted save too), and each printed "Reverted." whether or not that
    write landed. It now stops at
    the writer's own error, so the exit can say which happened.

    -FoundCopy is the session's own copy of the file as it found it
    (Get-FilePreviewFoundCopy), and this prints the Copy-Item that puts it
    back. It is not settings.json.bak: that is rolled by the writes that
    commit, not as a session opens, so it holds the file before the last
    change, which may be older than the session. The copy stays with its
    record when a put-back fails, so the next command that writes
    settings.json puts the file back too -- these callers print this only
    then, not when the file changed under the session. Without a copy there
    is nothing to point at. -Unchecked is for a put-back the tuner could not
    read back afterwards: it cannot say whether the file is back. Paths are
    single-quoted through EscapeSingleQuotedStringContent, as install.ps1's
    loader line is: it doubles ' and the curly quotes PowerShell also reads
    as single quotes (U+2018 to U+201B), so a path like O'Brien's with
    either kind of apostrophe pastes as it is.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Reason,
        [Parameter(Mandatory)][string]$SettingsPath,
        [Parameter(Mandatory)][ValidateSet('picker', 'tuner', 'creator')][string]$By,
        [string]$FoundCopy,
        [switch]$Unchecked
    )

    Write-Host "  $Reason" -ForegroundColor Red
    if ($Unchecked) {
        Write-Host "  settings.json could not be read back, so the $By cannot say whether it is as it" -ForegroundColor Yellow
        Write-Host "  found it." -ForegroundColor Yellow
    } else {
        Write-Host "  settings.json is not back as the $By found it." -ForegroundColor Yellow
    }
    if ($FoundCopy) {
        $quote = { param([string]$s) "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($s) + "'" }
        Write-Host ("  The {0} kept a copy of the file as it found it, at {1}. To put that back:" -f $By, $FoundCopy) -ForegroundColor Yellow
        Write-Host ("    Copy-Item -LiteralPath {0} -Destination {1} -Force" -f
                    (& $quote $FoundCopy), (& $quote $SettingsPath)) -ForegroundColor Cyan
        Write-Host "  The next tstyles command that writes settings.json puts it back too." -ForegroundColor Yellow
    } else {
        Write-Host ("  And the {0} kept no copy of the file as it found it." -f $By) -ForegroundColor Yellow
    }
}

function ConvertTo-CanonicalJson {
    # A value as text that compares equal whenever Windows Terminal would read
    # the two the same: object keys sorted ordinally, every number as a double
    # in invariant 'R' form (11 and 11.0 are one value), arrays in order. So a
    # file Windows Terminal re-serialised -- keys reordered, 11 written 11.0 --
    # still compares equal to the preview that wrote it.
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [string]) { return (ConvertTo-Json -InputObject $Value -Compress) }
    if ($Value -is [datetime]) { return ('"' + $Value.ToString('o', [cultureinfo]::InvariantCulture) + '"') }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or
        $Value -is [single] -or $Value -is [byte] -or $Value -is [int16] -or
        # By name: pwsh 7 parses a huge integer as BigInteger, and the type is
        # not loaded on Windows PowerShell 5.1, where a type literal would throw.
        $Value.GetType().FullName -eq 'System.Numerics.BigInteger') {
        return ([double]$Value).ToString('R', [cultureinfo]::InvariantCulture)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = @($Value.Keys | ForEach-Object { "$_" })
        [array]::Sort($keys, [System.StringComparer]::Ordinal)
        return ('{' + (($keys | ForEach-Object { (ConvertTo-Json -InputObject $_ -Compress) + ':' + (ConvertTo-CanonicalJson $Value[$_]) }) -join ',') + '}')
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return ('[' + ((@($Value) | ForEach-Object { ConvertTo-CanonicalJson $_ }) -join ',') + ']')
    }
    $props = @($Value.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' } | ForEach-Object { $_.Name })
    [array]::Sort($props, [System.StringComparer]::Ordinal)
    return ('{' + (($props | ForEach-Object { (ConvertTo-Json -InputObject $_ -Compress) + ':' + (ConvertTo-CanonicalJson $Value.$_) }) -join ',') + '}')
}

function Undo-WTSettingsPreview {
    <#
    .SYNOPSIS
    Take a preview back out of settings.json as it is NOW, keeping every other
    change. Pure. Returns @{ Text; Undone; Kept; Worn; Lost }.

    .DESCRIPTION
    The inverse of Merge-StyleIntoSettings, for a file that changed after the
    preview was written -- Windows Terminal's Settings UI, Settings Sync,
    another command -- where putting the old text back would throw that change
    away. It touches only what the merge can change: the target entry
    (resolved in the original as the merge resolves it, then found in the
    preview and in the file as it is now by Find-WTProfileAgain: by its guid,
    so a profile renamed meanwhile is still found and a namesake never is; a
    target not found again is left as it is), profiles.defaults when it is
    not the target, and schemes by name. For each value the preview changed:

      still the preview's   -> the original's goes back, or the key goes when
                               the original had none (Undone)
      back at the original  -> nothing to do
      anything else         -> left as it is, and named (Kept)

    Schemes come last, so the file they are judged in already has the target
    and profiles.defaults put back. A scheme the preview added, which the file
    still holds as the preview wrote it, goes only when Get-WTSchemeWearer
    finds nothing there wearing it. Otherwise it stays as the preview wrote
    it, in neither Undone nor Kept, and Worn names it and its wearers,
    @{ Scheme; By }. Deleting it left a profile set to it meanwhile naming a
    scheme that was gone, which Windows Terminal showed in its default
    colours.

    Lost names a target that is not found again, @{ Name; Shared }: Name is
    its name in the original (-TargetName when the original has none of
    that name), and Shared is Find-WTProfileAgain's, the profiles that carry
    its guid now when two or more do. Lost is $null for 'defaults' and for a
    target that is found. When Shared names any, the undo changes nothing at
    all: Undone, Kept and Worn are empty and Text is the file as it is now.
    Otherwise the rest of the preview comes out as above.

    Values compare through ConvertTo-CanonicalJson. A defaults block or schemes
    key the preview created and the undo leaves empty goes too. Throws on a
    current file that does not parse; callers turn that into 'failed'.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$OriginalJson,
        [Parameter(Mandatory)][AllowEmptyString()][string]$PreviewJson,
        [Parameter(Mandatory)][AllowEmptyString()][string]$CurrentJson,
        [AllowEmptyString()][string]$TargetName
    )
    $o = ConvertFrom-JsoncText $OriginalJson
    $p = ConvertFrom-JsoncText $PreviewJson
    $c = ConvertFrom-JsoncText $CurrentJson
    if ($null -eq $c) { throw 'settings.json does not parse as a JSON object' }
    $undone = [System.Collections.Generic.List[string]]::new()
    $kept   = [System.Collections.Generic.List[string]]::new()
    $worn   = [System.Collections.Generic.List[object]]::new()

    $has   = { param($obj, $k) $null -ne $obj -and @($obj.PSObject.Properties.Match($k)).Count -gt 0 }
    $canon = { param($obj, $k) if (& $has $obj $k) { ConvertTo-CanonicalJson $obj.$k } else { '<absent>' } }

    # One object's keys, compared across the three texts.
    $undoObject = {
        param($oe, $pe, $ce, [string]$Prefix)
        if ($null -eq $ce) { return }
        $names = [System.Collections.Generic.List[string]]::new()
        foreach ($x in @($oe, $pe)) {
            if ($null -eq $x) { continue }
            foreach ($pr in $x.PSObject.Properties) { if (-not $names.Contains($pr.Name)) { $names.Add($pr.Name) } }
        }
        foreach ($k in $names) {
            $ov = & $canon $oe $k
            $pv = & $canon $pe $k
            if ($ov -ceq $pv) { continue }
            $cv = & $canon $ce $k
            if ($cv -ceq $ov) { continue }
            if ($cv -ceq $pv) {
                if (& $has $oe $k) {
                    if (& $has $ce $k) { $ce.$k = $oe.$k }
                    else { $ce | Add-Member -NotePropertyName $k -NotePropertyValue $oe.$k }
                } else {
                    [void]$ce.PSObject.Properties.Remove($k)
                }
                $undone.Add($Prefix + $k)
            } else {
                $kept.Add($Prefix + $k)
            }
        }
    }

    $target = $TargetName
    if (-not $target) { $target = 'defaults' }
    $ro = Resolve-WTProfileTarget -Settings $o -TargetName $target
    $rp = Find-WTProfileAgain -Original $o -Current $p -TargetName $target
    $rc = Find-WTProfileAgain -Original $o -Current $c -TargetName $target
    # A target not found again in the file as it is now keeps every value
    # the preview set on it, so the result names it: its name in the
    # original, which found it by that name.
    $lost = $null
    if ($target -ne 'defaults' -and -not $rc.Ok) {
        $lostName = $TargetName
        if ($null -ne $ro.Entry) { $lostName = [string]$ro.Entry.name }
        $lost = @{ Name = $lostName; Shared = $rc.Shared }
    }
    if ($null -ne $lost -and @($lost.Shared).Count -gt 0) {
        # Two or more profiles carry its guid now, and nothing tells which of
        # them the preview was written to. Putting back the rest -- a scheme
        # it wrote over, an image it cleared from profiles.defaults -- would
        # make Esc say the preview was taken back out while every value it set
        # stays on that profile. So nothing is put back.
        return @{
            Text   = ($c | ConvertTo-Json -Depth 100)
            Undone = $undone.ToArray()
            Kept   = $kept.ToArray()
            Worn   = $worn.ToArray()
            Lost   = $lost
        }
    }
    & $undoObject $ro.Entry $rp.Entry $rc.Entry ''

    if ($target -ne 'defaults') {
        $so = (Get-WTProfileShape -Settings $o).Defaults
        $sp = (Get-WTProfileShape -Settings $p).Defaults
        $sc = (Get-WTProfileShape -Settings $c).Defaults
        & $undoObject $so $sp $sc 'defaults/'
    }
    # A defaults block the preview created and the undo left empty.
    $dc = (Get-WTProfileShape -Settings $c).Defaults
    if ($null -ne $dc -and @($dc.PSObject.Properties).Count -eq 0 -and $null -eq (Get-WTProfileShape -Settings $o).Defaults -and
        $null -ne (Get-WTProfileShape -Settings $p).Defaults) {
        [void]$c.profiles.PSObject.Properties.Remove('defaults')
    }

    # Schemes, by exact name, as Windows Terminal keys them: a @{} table
    # ignores case, and took the user's 'Zed' for the preview's 'zed'.
    $byName = { param($doc) $h = [hashtable]::new([StringComparer]::Ordinal); if (& $has $doc 'schemes') { foreach ($sx in @($doc.schemes)) { if ($null -ne $sx -and $sx.name) { $h["$($sx.name)"] = $sx } } }; $h }
    $so = & $byName $o; $sp = & $byName $p; $sc = & $byName $c
    $schemeNames = [System.Collections.Generic.List[string]]::new()
    foreach ($h in $so, $sp) { foreach ($k in $h.Keys) { if (-not $schemeNames.Contains($k)) { $schemeNames.Add($k) } } }
    foreach ($n in $schemeNames) {
        $ov = if ($so.ContainsKey($n)) { ConvertTo-CanonicalJson $so[$n] } else { '<absent>' }
        $pv = if ($sp.ContainsKey($n)) { ConvertTo-CanonicalJson $sp[$n] } else { '<absent>' }
        if ($ov -ceq $pv) { continue }
        $cv = if ($sc.ContainsKey($n)) { ConvertTo-CanonicalJson $sc[$n] } else { '<absent>' }
        if ($cv -ceq $ov) { continue }
        if ($cv -ceq $pv) {
            # A scheme the preview added stays while anything wears it, asked
            # of the file with the target and defaults already put back.
            if (-not $so.ContainsKey($n)) {
                $by = @(Get-WTSchemeWearer -Settings $c -Scheme $n)
                if ($by.Count -gt 0) { $worn.Add(@{ Scheme = $n; By = [string[]]$by }); continue }
            }
            $list = @(Get-WTSchemesWithout -Schemes @($c.schemes) -Name $n -KeepNull)
            if ($so.ContainsKey($n)) { $list += $so[$n] }
            $c.schemes = $list
            $undone.Add("schemes/$n")
        } else {
            $kept.Add("schemes/$n")
        }
    }
    if ((& $has $c 'schemes') -and @($c.schemes).Count -eq 0 -and -not (& $has $o 'schemes')) {
        [void]$c.PSObject.Properties.Remove('schemes')
    }

    return @{
        Text   = ($c | ConvertTo-Json -Depth 100)
        Undone = $undone.ToArray()
        Kept   = $kept.ToArray()
        Worn   = $worn.ToArray()
        Lost   = $lost
    }
}

function Get-WTShownBackground {
    <#
    .SYNOPSIS
    The background image a resolved target shows, and whose it is.

    .DESCRIPTION
    Returns @{ Path; From = 'entry'|'defaults'|'none'; Managed; Defaults;
    DefaultsManaged }. Managed and DefaultsManaged are Test-ManagedBackgroundPath
    of Path and of Defaults, the one proof that an image is tstyles'.

    "Shows" means what the profile SHOWS, not what its own entry happens to
    spell out: Windows Terminal resolves every named profile against
    profiles.defaults, so an image written there by
    `tstyles <style> -Target defaults` is live on the profile with nothing on
    its entry to show for it. Read only the entry, as the merge once did, and
    the ownership test is asked about nothing, the action falls to 'skip', and
    the next bundle-less style applied to the profile the user is sitting in
    is drawn behind the previous style's GIF.

    The entry's own backgroundImage key, when present (even ''), shadows the
    inherited one: Path and From are the entry's and 'entry'. Else they are
    the inherited image and 'defaults', else $null and 'none'. Defaults is the
    inherited image whether or not the entry shadows it, and $null when there
    is none, which is always so for the defaults target: it inherits nothing.
    A $null entry, or no defaults block, reads as no image.

    The defaults block is asked of the shared resolver rather than reached for
    directly, because `profiles` is not always an object: against the legacy
    flat-array form or a missing key, `$Settings.profiles.defaults` is a method
    call on null. The resolver already answers "what entry does this target
    name resolve to", for all four shapes, and hands back $null when there is
    none. -ResolvedTarget is that resolver's result, so it is untyped. Reads
    only: no block is created.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowNull()]$Settings, [Parameter(Mandatory)]$ResolvedTarget)

    # The entry's backgroundImage, '' included, or $null when it has no such key.
    $keyOf = { param($Entry)
        if ($null -eq $Entry -or $Entry.PSObject.Properties.Match('backgroundImage').Count -eq 0) { return $null }
        return [string]$Entry.backgroundImage
    }
    $inherited = $null
    if (-not $ResolvedTarget.IsDefaults) {
        $inherited = & $keyOf (Resolve-WTProfileTarget -Settings $Settings -TargetName 'defaults').Entry
    }
    $own = & $keyOf $ResolvedTarget.Entry
    $path = $null
    $from = 'none'
    if ($null -ne $own) {
        $path = $own; $from = 'entry'
    } elseif ($null -ne $inherited) {
        $path = $inherited; $from = 'defaults'
    }
    return @{
        Path            = $path
        From            = $from
        Managed         = (Test-ManagedBackgroundPath -Path $path)
        Defaults        = $inherited
        DefaultsManaged = (Test-ManagedBackgroundPath -Path $inherited)
    }
}

function Get-WTResetBackgroundAction {
    <#
    .SYNOPSIS
    What a reset does with a resolved target's four background keys, and with
    the image tstyles put on profiles.defaults.

    .DESCRIPTION
    Returns @{ Strip; Kept; KeptEmpty; ClearDefaults }. Reset-StyleDirect
    follows it, and Get-StyleDeletePlan asks it of the target the reset will
    go to, for the RESET line it shows before asking: the rule exists once, so
    the listing and the reset cannot disagree.

    Strip is true when the image the profile shows (Get-WTShownBackground: its
    own, else the one it inherits from profiles.defaults) is one tstyles
    installed, when no image is shown and the entry has no empty
    backgroundImage of its own, or when the entry's own colorScheme is the
    creator's preview. "No image is shown" is judged on the path, not on
    where it came from, so companion keys with no image go. An own
    backgroundImage that is '', null or white space shows none too, and
    shadows the inherited image, but it stays: it is the user's, hiding any
    image the profile would inherit. No style writes one, because
    Select-StyleThemeFields skips a theme.json backgroundImage of '', null
    or white space as no file (Test-LocalImagePath refuses an empty or
    space-padded value). A -BackgroundImage of only spaces goes into the
    placeholder as given, as the user's own value (-BackgroundImage ""
    removes the key).
    Stripping that own value showed an inherited image of the user's again,
    and took one of tstyles' off
    profiles.defaults, and so off every profile inheriting it. The same
    holds for the defaults target. Test-ManagedBackgroundPath
    stays the only proof that an image is tstyles'. The creator clause is its
    one stated exception: `tstyles create` previews the user's own picture on
    the profile (Write-CreatorPreview passes it as -BackgroundImage), a
    session that dies before restoring leaves it there, and reset is the
    documented way to clear what that preview left
    (Test-TerminalStylesSchemeName).

    Kept is the image the profile shows, when the keys stay, the entry holds
    at least one of them, and its own backgroundImage is not an empty one:
    its own image, or the inherited one when it carries only companion keys.
    Otherwise $null, so a profile holding none of the four names nothing, and
    neither does one whose own backgroundImage is empty, which shows no image
    to name. KeptEmpty is true for that one when its keys stay, so the
    sign-off can say what it kept.

    ClearDefaults is true when the target is a profile, profiles.defaults
    holds an image tstyles installed, and the entry is left with no image of
    its own: its keys are stripped, or it never had a backgroundImage. An
    empty one it keeps is a backgroundImage of its own, so it is false then.
    Never for the defaults target, whose own image is Strip's to decide.

    Pure: reads only, and never throws. -ResolvedTarget is
    Resolve-WTProfileTarget's result, so it is untyped, as on
    Get-WTStyleHolder.
    #>
    [CmdletBinding()]
    param([AllowNull()]$Settings, [Parameter(Mandatory)]$ResolvedTarget)

    $entry = $ResolvedTarget.Entry
    $shown = Get-WTShownBackground -Settings $Settings -ResolvedTarget $ResolvedTarget
    $own = @($script:TStylesBgFields | Where-Object { $null -ne $entry -and $entry.PSObject.Properties.Match($_).Count -gt 0 })
    # The entry's own backgroundImage key, holding '', null or white space.
    $ownEmpty = [bool](($own -ccontains 'backgroundImage') -and [string]::IsNullOrWhiteSpace([string]$entry.backgroundImage))
    $scheme = $null
    if ($null -ne $entry -and $entry.PSObject.Properties.Match('colorScheme').Count -gt 0) { $scheme = [string]$entry.colorScheme }
    $creator = Test-WTSchemeNameEqual -A $scheme -B $script:CreatorPreviewName
    $strip = [bool]($shown.Managed -or ([string]::IsNullOrWhiteSpace([string]$shown.Path) -and -not $ownEmpty) -or $creator)
    $keptEmpty = [bool]((-not $strip) -and $ownEmpty)
    $kept = $null
    if (-not $strip -and -not $ownEmpty -and $own.Count -gt 0) { $kept = [string]$shown.Path }
    $clear = [bool]((-not $ResolvedTarget.IsDefaults) -and $shown.DefaultsManaged -and
                    ($strip -or -not ($own -ccontains 'backgroundImage')))
    return @{ Strip = $strip; Kept = $kept; KeptEmpty = $keptEmpty; ClearDefaults = $clear }
}

function Get-WTApplyBackgroundAction {
    <#
    .SYNOPSIS
    What an apply does with a target's four background keys, and whether it
    also clears the image tstyles put on profiles.defaults.

    .DESCRIPTION
    Returns @{ Action = 'apply'|'remove'|'skip'; ClearDefaults }.
    Merge-StyleIntoSettings strips and writes by Action, and clears
    profiles.defaults by ClearDefaults. Get-StyleDeletePlan asks it too, for
    the RE-APPLY line it shows before asking (ReapplyMayClearDefaultsImage):
    the rule exists once, so the listing and the merge cannot disagree.

    -Shown is Get-WTShownBackground's answer for the target. -WritesImage
    says an image is offered and theme.json has a backgroundImage to put it
    in; -RemovalAsked says -BackgroundImage "" was given. The actions, in
    this order:
      apply  : -WritesImage. Strip all four, then write what theme.json
               declares.
      remove : -RemovalAsked, or the image the target shows is one tstyles
               installed (Managed). Strip all four.
      skip   : otherwise. Don't touch them.

    ClearDefaults is true when the action strips and writes no image, a
    'remove', and the image on profiles.defaults is one tstyles installed
    (DefaultsManaged): stripping the entry alone would hand the profile back
    to that inherited copy. An 'apply' writes the new image on the entry,
    which shadows profiles.defaults, so clearing it there would only restyle
    every other profile. Never for the defaults target, which inherits
    nothing (Get-WTShownBackground), so its image is Action's to decide.

    Pure: reads only, and never throws.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Shown,
        [bool]$WritesImage,
        [bool]$RemovalAsked
    )
    $action = if ($WritesImage) { 'apply' }
              elseif ($RemovalAsked) { 'remove' }
              elseif ($Shown.Managed) { 'remove' }
              else { 'skip' }
    # An image of ours ends up on the entry -- shadowing profiles.defaults --
    # exactly when the merge applies one: 'apply' needs the key that carries it.
    $entryWillShadow = ($action -eq 'apply')
    return @{
        Action        = $action
        ClearDefaults = [bool](($action -ne 'skip') -and $Shown.DefaultsManaged -and (-not $entryWillShadow))
    }
}

function Merge-StyleIntoSettings {
    param(
        $Settings,
        [string]$StyleDir,
        [string]$TargetName,
        [string]$BackgroundImage,
        [bool]$BackgroundImageProvided,
        [hashtable]$Report
    )

    # Read-StyleJson, the reader every caller's gate asked first: a file that
    # turned unreadable since then throws its message, naming the style.
    $scheme = Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json'
    if ($null -eq $scheme) {
        throw "TerminalStyles: style '$(Split-Path -Leaf $StyleDir)' has no scheme.json."
    }

    # Resolve / validate the target FIRST. A non-existent named profile must not
    # cause us to inject the color scheme -- that would leave an orphan scheme in
    # settings.json that Reset's cleanup can never remove (no profile references
    # it). 'defaults' is created lazily below, only when there's a theme to write.
    # Through the shared resolver, so the merge writes to the SAME profile every
    # other path resolved -- including the GUID tie-break above. Its own
    # first-match lookup is what actually wrote the style onto the wrong one of
    # two same-named profiles.
    $namedEntry = $null
    if ($TargetName -ne 'defaults') {
        $resolved = Resolve-WTProfileTarget -Settings $Settings -TargetName $TargetName
        if (-not $resolved.Ok) { return $Settings }   # missing named target: leave settings untouched
        $namedEntry = $resolved.Entry
    }

    # Everything that could still make us bail happens BEFORE the scheme is
    # upserted. A scheme is only reachable through a profile's colorScheme key,
    # which lives in theme.json -- so writing the scheme and then discovering
    # there is no theme.json, or no profile entry to write it to, leaves a
    # scheme nothing references. Reset-StyleDirect cleans up the scheme named by
    # the profile it is resetting, so an unreferenced one can never be removed
    # and accumulates in settings.json on every apply.
    #
    # That is precisely the failure the target guard above was added to prevent;
    # the missing-theme.json route into it was left open next to it.
    $themePath = Join-Path $StyleDir 'theme.json'
    if (-not (Test-Path -LiteralPath $themePath)) { return $Settings }
    $theme = Read-StyleJson -StyleDir $StyleDir -FileName 'theme.json'
    # Only the keys reset knows (audit #44). Nothing left to write is the
    # no-theme.json case above: the scheme would be referenced by nothing.
    $picked = Select-StyleThemeFields -Theme $theme -SchemeName ([string]$scheme.name)
    if ($picked.Fields.Count -eq 0) { return $Settings }

    # The lazy creation, guarded rather than assumed (Initialize-WTDefaultsEntry,
    # shared with Set-ProfileFont; it covers an absent key and a null). Add-Member needs a
    # `profiles` OBJECT to add the block to: on a missing key or a null this
    # line threw, and on the legacy flat-array form it unrolled the array and
    # grafted `defaults` onto every profile in it without a word. The resolver
    # now refuses 'defaults' for both shapes, so a caller that went through it
    # never arrives here -- this is the same rule stated where the write
    # happens, for the two callers that merge without resolving first (the
    # picker's preview and the tuner). Falling through to the existing
    # `if (-not $entry)` keeps the no-target contract: settings returned
    # untouched, and no orphan scheme, since the scheme is upserted below.
    $entry = if ($TargetName -eq 'defaults') { Initialize-WTDefaultsEntry -Settings $Settings } else { $namedEntry }
    if (-not $entry) { return $Settings }

    if (-not $Settings.PSObject.Properties.Match('schemes').Count) {
        $Settings | Add-Member -NotePropertyName schemes -NotePropertyValue @()
    }
    # Replaces only the scheme spelled exactly like this one: Windows Terminal
    # keys schemes by exact name, so the user's 'Forest' stays beside the
    # style's 'forest' (`-ne` ignored case and replaced it). The helper also
    # drops a null entry: a null `schemes` once wrote [null, {...}].
    $Settings.schemes = @(Get-WTSchemesWithout -Schemes $Settings.schemes -Name ([string]$scheme.name)) + $scheme

    # The image this apply offers:
    #   1. User passed -BackgroundImage <path>  -> that path
    #   2. User passed -BackgroundImage ""      -> none; the caller asks for removal
    #   3. Style ships a bundled background.*   -> that file
    #   4. Otherwise                            -> none
    # Offered is not written: theme.json decides that, below.
    $effectiveBg = $BackgroundImage
    $applyBg = $BackgroundImageProvided
    if (-not $applyBg) {
        $bundled = Get-StyleBundledBackground -StyleDir $StyleDir
        if ($bundled) {
            $effectiveBg = $bundled
            $applyBg = $true
        }
    }
    $offered = $applyBg -and -not [string]::IsNullOrEmpty($effectiveBg)

    $bgFields = $script:TStylesBgFields

    # Which background fields the INCOMING theme.json will actually put back.
    # theme.json keys are optional and hand-authorable -- README documents the
    # file that way and Get-AvailableStyles admits a folder without one -- so
    # this is a question about the style in front of us, never a constant.
    $themeBgNames = @($picked.Fields.Keys | Where-Object { $_ -in $bgFields })

    # Three actions for bg fields, decided in this order, by
    # Get-WTApplyBackgroundAction:
    #   apply  : an image is offered and theme.json has a backgroundImage to
    #            put it in -- {{BACKGROUND_IMAGE}}, which takes it, or a literal
    #            local path, written in its place. Strip all four, then write
    #            what theme.json declares.
    #   remove : -BackgroundImage "" asked for it, or the image the profile
    #            shows is one tstyles installed. Strip all four.
    #   skip   : otherwise. Don't touch them.
    #
    # Stripping and writing are decided by one fact, what theme.json will
    # write. 'apply' used to follow from an offered image alone, so a
    # theme.json with no backgroundImage had the user's own image stripped,
    # with its opacity, stretch mode and alignment, while the loop below had
    # no key to write the new one into.
    #
    # When no image will be written, what happens depends on WHOSE background
    # the profile shows (Get-WTShownBackground: its own, else the one it
    # inherits from profiles.defaults). One we wrote for the previously applied
    # style gets cleared -- otherwise it bleeds through and the new style is
    # shown behind the old style's GIF. A background the user set themselves
    # is left alone, which is what the skip is for. $resolved is read only for
    # a named target, the one case that set it above; the defaults target is
    # asked now, after Initialize-WTDefaultsEntry made its block.
    $shownFor = if ($TargetName -eq 'defaults') { Resolve-WTProfileTarget -Settings $Settings -TargetName 'defaults' } else { $resolved }
    $shown = Get-WTShownBackground -Settings $Settings -ResolvedTarget $shownFor
    $bg = Get-WTApplyBackgroundAction -Shown $shown `
              -WritesImage ($offered -and ($themeBgNames -contains 'backgroundImage')) `
              -RemovalAsked ($BackgroundImageProvided -and [string]::IsNullOrEmpty($BackgroundImage))
    $bgAction = $bg.Action
    # An offered image theme.json did not take -- it has no backgroundImage,
    # or a literal path that is written instead -- goes on the caller's report
    # for its note (Write-StyleSettingsNote -BackgroundNotWritten). On a
    # hashtable the caller owns, not on $Settings: Write-SettingsFile
    # serialises that whole, so a marker would land in the user's file.
    if ($null -ne $Report -and $offered -and -not $picked.TakesImage) { $Report.BackgroundNotWritten = $effectiveBg }

    # The clear is driven by what is already ON the profile, not by what the new
    # style's theme.json happens to mention -- for BOTH non-skip actions.
    # Running it inside the property loop below meant it only fired for styles
    # whose theme.json named the fields, so switching to one that omitted them
    # left the PREVIOUS style's image showing through the new palette. 'remove'
    # was hoisted out for that reason; 'apply' was left inside, which is the
    # same asymmetry on the other half of the same switch: a hand-authored
    # theme.json naming only colorScheme and backgroundImage inherited the last
    # style's opacity, stretch mode and alignment. Cleared here, rewritten below
    # by whatever the incoming theme declares. (A theme.json naming no
    # backgroundImage is never an 'apply': it writes no image, so the image the
    # profile shows goes, by the 'remove', when tstyles installed it, and stays
    # when the user set it.)
    if ($bgAction -ne 'skip') {
        foreach ($bgField in $bgFields) {
            if ($entry.PSObject.Properties.Match($bgField).Count -gt 0) {
                $entry.PSObject.Properties.Remove($bgField)
            }
        }
        # And from profiles.defaults when that is where the image the profile
        # shows actually lives: stripping the entry alone hands the profile
        # straight back to the inherited copy, which is the same bleed one
        # level up. Guarded on the INHERITED value being ours, separately from
        # the decision above -- the entry can carry one of ours over a
        # background the user chose for every profile, and that one is theirs
        # to keep. Guarded a second time on nothing of ours landing on the
        # entry: where an apply writes the new style's image there it shadows
        # defaults, so no old image is visible on this profile and clearing
        # defaults would silently restyle every OTHER profile too. Where it
        # does not -- a 'remove', which a style whose theme.json never names
        # backgroundImage now is when the profile shows an image of ours --
        # the inherited copy is exactly what the user keeps looking at, which
        # is the bleed this block exists to stop. The defaults block is looked
        # up again here for the object to strip. Both guards are
        # Get-WTApplyBackgroundAction's ClearDefaults, which
        # Get-StyleDeletePlan asks too, for the RE-APPLY line that says the
        # clear before it happens (ReapplyMayClearDefaultsImage).
        #
        # The clear reaches every profile inheriting the image, so it goes on
        # the caller's report (DefaultsBackgroundCleared), for every caller to
        # say it (Write-WTDefaultsBackgroundClearedNote); it went unsaid by
        # every apply, with no way for the merge to tell its caller. Set only
        # here: the guard needs a backgroundImage of ours on that block, and
        # the loop removes it, so the flag means profiles.defaults changed.
        if ($bg.ClearDefaults) {
            $inheritedEntry = (Resolve-WTProfileTarget -Settings $Settings -TargetName 'defaults').Entry
            foreach ($bgField in $bgFields) {
                if ($inheritedEntry.PSObject.Properties.Match($bgField).Count -gt 0) {
                    $inheritedEntry.PSObject.Properties.Remove($bgField)
                }
            }
            if ($null -ne $Report) { $Report.DefaultsBackgroundCleared = $true }
        }
    }

    foreach ($prop in @($picked.Fields.GetEnumerator())) {
        $name  = $prop.Key
        $value = $prop.Value

        if ($name -in $bgFields) {
            # skip: leave the user's own background alone.
            # remove: already stripped above; re-adding it here would undo that.
            # apply: the whole set was stripped above too, so what this loop
            #        writes is exactly what THIS style declares -- no field of
            #        the previously applied style survives underneath it.
            if ($bgAction -ne 'apply') { continue }
            # The test TakesImage makes (Select-StyleThemeFields), so the
            # report and the write cannot disagree on what took the image.
            if ($name -ceq 'backgroundImage' -and $value -ceq '{{BACKGROUND_IMAGE}}') {
                $value = $effectiveBg
            }
        }

        # A font without both a face and a size goes over the profile's. One with
        # both replaces it, or one style's weight would carry over to the next.
        if ($name -eq 'font' -and $entry.PSObject.Properties.Match('font').Count -gt 0 -and
            $value -is [System.Management.Automation.PSCustomObject] -and
            $entry.font -is [System.Management.Automation.PSCustomObject]) {
            $set = @($value.PSObject.Properties | Where-Object { $null -ne $_.Value })
            if (@($set | Where-Object { $_.Name -in 'face', 'size' }).Count -lt 2) {
                foreach ($key in $set) {
                    $entry.font | Add-Member -NotePropertyName $key.Name -NotePropertyValue $key.Value -Force
                }
                continue
            }
        }

        if ($entry.PSObject.Properties.Match($name).Count -gt 0) {
            $entry.$name = $value
        } else {
            $entry | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force
        }
    }

    return $Settings
}

function Write-SettingsAtomic {
    # Write settings.json durably: serialize to a sibling temp file, then
    # atomically replace the live file. WriteAllText truncates-then-writes, so a
    # crash/kill or a concurrent reader (Windows Terminal watches settings.json
    # and reloads on change) can observe a half-written/empty file. A same-volume
    # rename is atomic on NTFS, so the live file is only ever the old bytes or the
    # complete new bytes -- never a truncated middle. Falls back to a direct copy
    # if Replace/Move is unsupported (e.g. an odd filesystem). UTF-8, keeping the
    # byte-order mark the live file already had and adding none to a new file.
    # On macOS and Linux Replace is a bare rename(2): it keeps nothing of the
    # file it replaces and asks only the directory, so Initialize-ReplaceTemp
    # runs first.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Json)

    # Whether settings.json starts with a BOM is the FILE's property, not this
    # caller's, and the single writer is the only place that can keep it. Every
    # snapshot in the module is taken with [File]::ReadAllText, whose overload
    # builds its StreamReader with detectEncodingFromByteOrderMarks:true no
    # matter which encoding it is handed -- so a leading EF BB BF is consumed as
    # an encoding marker and is simply not in the string. Writing
    # UTF8Encoding($false) unconditionally then dropped it, three bytes at a
    # time, from a file the user owns: the picker's Esc and the tuner's Esc are
    # both documented as restoring the ORIGINAL BYTES (tstyles.ps1 header,
    # README "reverts in-memory to the exact prior bytes"), and both came back
    # shorter than they went in. The rolling .bak is taken with Copy-Item
    # precisely so it keeps every byte, a BOM included -- which left the backup
    # and the live file disagreeing about the header. Sniffing here fixes the
    # preview write, the revert, apply, reset and the font writer in one place;
    # asking at the revert alone would still have lost it on the first preview.
    #
    # A missing, locked or unreadable file falls through to no BOM, which is
    # today's behaviour and the right default for a file we are creating.
    $hadBom = $false
    try {
        if (Test-Path -LiteralPath $Path) {
            $head = [byte[]]::new(3)
            # FileShare::ReadWrite, not OpenRead's FileShare::Read: Windows
            # Terminal watches settings.json and may hold it open, and an
            # exception here would silently cost the BOM on exactly the
            # machines this runs on.
            $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
                                                [System.IO.FileAccess]::Read,
                                                [System.IO.FileShare]::ReadWrite)
            try { $read = $fs.Read($head, 0, 3) } finally { $fs.Dispose() }
            $hadBom = ($read -eq 3 -and $head[0] -eq 0xEF -and $head[1] -eq 0xBB -and $head[2] -eq 0xBF)
        }
    } catch { $hadBom = $false }

    $enc = [System.Text.UTF8Encoding]::new($hadBom)

    # A failure is ONE error of this function's own, "Could not write <path>:
    # <why>", thrown. A .NET exception here only ends its own statement, so
    # with no try above it -- an interactive pwsh -- the caller's next line
    # ran: apply printed "Style applied" and recorded a style over a file it
    # never wrote, reset cleared the record, font said "Applied".
    try {
        # A symlinked settings.json is written THROUGH, never replaced -- the
        # same rule install.ps1's Write-TextFileAtomic applies to a symlinked
        # $PROFILE, and for the same reason. Keeping settings.json in a dotfiles
        # repo and linking it into LocalState is the ordinary arrangement on
        # Windows; [System.IO.File]::Replace below would swap that link for a
        # regular file on every apply, preview, tuner keystroke and font write,
        # silently detaching the repo copy. See Test-PathIsSymlink.
        if (Test-PathIsSymlink -Path $Path) {
            [System.IO.File]::WriteAllText($Path, $Json, $enc)
            return
        }

        # One temp per process. It was one name, settings.json.tstmp, for every
        # writer: a second tstyles holding it, or a temp that could not be
        # written, fell through to Replace (swapping in another writer's
        # half-written copy) or to the in-place write below, the one this
        # function exists to avoid.
        $tmp = '{0}.{1}.tstmp' -f $Path, $PID
        # On macOS and Linux Replace is a bare rename(2): it keeps nothing of
        # the file it replaces and asks only the directory. See
        # Initialize-ReplaceTemp.
        Initialize-ReplaceTemp -Path $Path -TempPath $tmp
        # Nothing has touched settings.json yet, and a failure here keeps it
        # that way: no Replace of a partial or foreign temp, no truncating
        # fallback. Only a regular file at that name is ours to remove.
        try {
            [System.IO.File]::WriteAllText($tmp, $Json, $enc)
        } catch {
            $why = $_.Exception.GetBaseException().Message
            if ([System.IO.File]::Exists($tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            throw ("its temporary copy {0} could not be written: {1}" -f $tmp, $why)
        }
        try {
            if (Test-Path -LiteralPath $Path) {
                # backupFileName = [NullString]::Value: replace without keeping a
                # copy. A bare $null is coerced by PowerShell to '' here, which
                # makes Replace throw "path is empty" on PS7 and silently fall
                # back to the non-atomic in-place write below; [NullString]::Value
                # passes a true null so the atomic same-volume rename actually runs.
                [System.IO.File]::Replace($tmp, $Path, [NullString]::Value)
            } else {
                [System.IO.File]::Move($tmp, $Path)
            }
        } catch {
            # Best-effort fallback (Replace unsupported by the filesystem, etc.).
            # The cleanup is in a finally because the fallback can throw too --
            # on Windows a read-only or locked settings.json fails BOTH the
            # Replace and the WriteAllText, and the exception then escaped past
            # the cleanup line, leaving a temp beside the user's settings.json on
            # every attempt. On macOS and Linux a read-only one never gets here:
            # Initialize-ReplaceTemp refuses it before the temp exists.
            try {
                [System.IO.File]::WriteAllText($Path, $Json, $enc)
            } finally {
                if ([System.IO.File]::Exists($tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            }
        }
    } catch {
        throw ("Could not write {0}: {1}" -f $Path, $_.Exception.GetBaseException().Message)
    }
}

function Write-SettingsFile {
    param([string]$Path, $Settings)
    # Depth 100 (the JSON max) rather than 32: a deeply-nested user settings.json
    # over depth 32 is silently stringified (corrupted) by ConvertTo-Json --
    # without warning on Windows PowerShell 5.1.
    $json = $Settings | ConvertTo-Json -Depth 100
    Write-SettingsAtomic -Path $Path -Json $json
}
