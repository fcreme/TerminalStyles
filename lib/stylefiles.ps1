# Reading a style's own JSON files: scheme.json and theme.json.
#
# A style folder is the one input this tool takes from other people: bundled
# styles, ones made with `tstyles create`, ones somebody hands you. Every path
# that applies, previews, picks at random, lists or tunes a style reads these
# two files, and each used to parse them its own way, so a broken file failed
# in a different place every time: a raw parse error naming a line of this
# module, a picker that died on its first frame, or "Style applied" printed
# over a style that applied nothing. One reader, and one question built on it,
# make a broken file fail the same way everywhere: before anything is
# touched, naming the style, the file and what to do about it. A second parse
# is a second rule -- on Windows PowerShell 5.1 ConvertFrom-Json refuses the
# comment this one accepts -- so tests/Style-Json-One-Reader.Tests.ps1 fails
# on any parse of these files outside Read-StyleJson.

function Read-StyleJson {
    <#
    .SYNOPSIS
    A style's scheme.json or theme.json, parsed; $null when the file is not there.

    .DESCRIPTION
    Throws one terminating error, naming the style and the file, when the file
    exists but holds no JSON object: a parse error (the message is
    ConvertFrom-JsoncText's, so JSONC comments and trailing commas are read as
    Windows Terminal reads them), an empty file, `null`, or a root that is an
    array, a string or a number. The root is checked on the text as well as on
    the value, because pwsh 7's ConvertFrom-Json unrolls a one-element array
    into its element, so `[{...}]` would otherwise pass as an object there and
    fail on Windows PowerShell 5.1.

    Bytes are decoded as UTF-8, as every other read of a style's JSON does.

    SCENES. A style may hold scenes (lib/scenes.ps1), and this is where one
    takes effect: because every reader of these two files comes through here,
    the Windows Terminal merge, the other terminals' writers, the OSC packet
    and the swatches all follow the scene a style wears without knowing scenes
    exist. With an active scene (Get-StyleActiveScene) the answer is:

      scheme.json  the scene's own file, under the STYLE's scheme name. A scene
                   is a complete palette, not a patch. The name is the style's
                   whatever the scene's file says, because Windows Terminal
                   finds a scheme by exact name: one name per style means one
                   scheme in settings.json however many scenes were worn.
      theme.json   the style's, with each field the scene's file names laid
                   over it -- except colorScheme, for the same reason, and
                   except a field the style's own theme.json does not have,
                   which is ignored. A scene with no theme.json changes
                   nothing here.

    A scene's file that cannot be read fails exactly as the style's own does,
    naming it ("fx's scenes/rain/scheme.json"), and Get-StyleUnreadableFile
    reports it with no code of its own. Only the scene being worn is read: a
    broken scene the style is not wearing does not stop the style applying.
    -NoScene asks for the style's own files regardless.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)][string]$FileName,
        # The style's own files, whatever scene it wears. For a reader whose
        # answer must not depend on this machine's clock or last apply -- the
        # published theme pages are built from the style as it ships -- and for
        # one that loads this file on its own, without lib/scenes.ps1
        # (scripts/build-theme-pages.py): with -NoScene nothing in that file is
        # reached for.
        [switch]$NoScene
    )

    $style  = Split-Path -Leaf $StyleDir
    $remedy = "fix the file, or remove the style with: tstyles delete $style"

    # One parse, used for the style's file and for a scene's: a second copy of
    # these lines would be a second rule about what a readable file is.
    $readOne = {
        param([string]$Path, [string]$Label)
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        $text  = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
        $value = ConvertFrom-JsoncText -Json $text -SourceName $Label -Remedy $remedy
        $isObject = ($value -is [System.Management.Automation.PSCustomObject]) -and
                    (Remove-JsonComment -Text $text).TrimStart().StartsWith('{')
        if (-not $isObject) {
            throw "TerminalStyles: could not parse $Label. To fix it: $remedy. Underlying error: it holds no JSON object."
        }
        $value
    }

    $own = & $readOne (Join-Path $StyleDir $FileName) "$style's $FileName"
    if ($NoScene) { return $own }

    $scene = Get-StyleActiveScene -StyleDir $StyleDir
    if (-not $scene) { return $own }

    $sceneFile = Join-Path (Join-Path (Join-Path $StyleDir 'scenes') $scene) $FileName
    $over = & $readOne $sceneFile "$style's scenes/$scene/$FileName"
    if ($null -eq $over) { return $own }

    if ($FileName -eq 'scheme.json') {
        # The scene's palette, under the style's name.
        $ownName = if ($own) { $own.PSObject.Properties['name'] } else { $null }
        if ($ownName) {
            if ($over.PSObject.Properties['name']) { $over.name = $ownName.Value }
            else { $over | Add-Member -NotePropertyName 'name' -NotePropertyValue $ownName.Value }
        } elseif ($over.PSObject.Properties['name']) {
            $over.PSObject.Properties.Remove('name')
        }
        return $over
    }

    # theme.json: the style's fields, the scene's laid over them -- and only
    # over fields the style's own file HAS. A field the scene alone named would
    # be written to the Windows Terminal profile by this scene and left there
    # by the next: the merge writes the fields a theme declares and takes none
    # back, so day's colours kept night's tabColor. A style whose theme.json
    # declares the field gives every scene a value to write over it.
    if ($null -eq $own) { return $null }
    foreach ($p in $over.PSObject.Properties) {
        if ($p.Name -eq 'colorScheme') { continue }
        if ($own.PSObject.Properties[$p.Name]) { $own.($p.Name) = $p.Value }
    }
    $own
}

function Get-StyleUnreadableFile {
    <#
    .SYNOPSIS
    Which of a style's JSON files cannot be read, or $null when both can.

    .DESCRIPTION
    scheme.json first, then theme.json when there is one (theme.json is
    optional; a missing scheme.json is the caller's own case, since a style
    without one is not a style). Returns @{ File; Message }, Message being
    Read-StyleJson's, so whoever refuses the style says exactly what it says.
    File is `scenes/<scene>/<file>` when the unreadable file is the worn
    scene's.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$StyleDir)

    foreach ($file in 'scheme.json', 'theme.json') {
        try {
            [void](Read-StyleJson -StyleDir $StyleDir -FileName $file)
        } catch {
            $message = "$($_.Exception.Message)"
            # Which file it was. When the style's own reads cleanly, it is the
            # file of the scene the style wears: named as such, because the
            # list and the picker print File ("unreadable scheme.json") and
            # sent people to a file with nothing wrong in it. Asked only on
            # the failure path, so a readable style is parsed once.
            $ownIsBroken = $false
            try { [void](Read-StyleJson -StyleDir $StyleDir -FileName $file -NoScene) } catch { $ownIsBroken = $true }
            $name = $file
            if (-not $ownIsBroken) {
                $scene = Get-StyleActiveScene -StyleDir $StyleDir
                if ($scene) { $name = "scenes/$scene/$file" }
            }
            return [pscustomobject]@{ File = $name; Message = $message }
        }
    }
    return $null
}
