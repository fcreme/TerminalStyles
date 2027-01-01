# scenes.ps1 -- a style may hold scenes, and this says which one it wears.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
#
# A scene is a variant of one style: its own scheme.json, optionally a few
# theme.json fields, and its own background, under <style>/scenes/<name>/. The
# style's top-level files are the `day` scene, so a style with scenes is still
# a complete ordinary style and every reader of a style folder keeps working.
# docs/wiki/Creating-a-Style.md ("Scenes") is the format.

function Get-SceneForMoment {
    <#
    .SYNOPSIS
    The scene a moment calls for: @{ Scene; Time }.

    .DESCRIPTION
    Time is one of dawn / day / dusk / night, read off the clock:

        dawn  [sunrise - 30 min, sunrise + 60 min)
        dusk  [sunset  - 60 min, sunset  + 30 min)
        day   between them, night the rest.

    With no sun times, or with a sunrise that is not before the sunset (a
    polar day, or two values from different days), the fixed hours stand in:
    sunrise 06:30 and sunset 19:00, i.e. dawn 06:00-07:30 and dusk 18:00-19:30.

    With -Latitude and -Longitude the sun's real times at that place are used
    instead, worked out here from the coordinates and the date.

    Scene is the weather's when a WMO weather code names rain, snow, a
    thunderstorm or fog, and the time otherwise. Time is reported either way,
    because a style that has no `rain` scene falls back to it
    (Resolve-StyleScene) and the applied label names both.

    Pure on purpose: it takes the moment and never reads the clock, so the one
    rule the apply, the label and the new-tab refresh all need is testable to
    the minute. -WeatherCode is told from "not given" by whether it was bound,
    because 0 is a real code (clear sky).
    #>
    param(
        [Parameter(Mandatory)][datetime]$Now,
        [datetime]$Sunrise,
        [datetime]$Sunset,
        [double]$Latitude,
        [double]$Longitude,
        [int]$WeatherCode
    )

    $havePlace = $PSBoundParameters.ContainsKey('Latitude') -and $PSBoundParameters.ContainsKey('Longitude')
    $haveSun = $PSBoundParameters.ContainsKey('Sunrise') -and $PSBoundParameters.ContainsKey('Sunset')
    $rise = $null; $set = $null
    if ($haveSun) {
        $rise = $Sunrise.TimeOfDay
        $set  = $Sunset.TimeOfDay
        if ($rise -ge $set) { $haveSun = $false }
    }
    if (-not $haveSun) {
        $rise = [timespan]::new(6, 30, 0)
        $set  = [timespan]::new(19, 0, 0)
    }

    $t = $Now.TimeOfDay
    $dawnStart = $rise - [timespan]::FromMinutes(30)
    $dawnEnd   = $rise + [timespan]::FromMinutes(60)
    $duskStart = $set  - [timespan]::FromMinutes(60)
    $duskEnd   = $set  + [timespan]::FromMinutes(30)

    $time = 'night'
    if     ($t -ge $dawnStart -and $t -lt $dawnEnd)   { $time = 'dawn' }
    elseif ($t -ge $duskStart -and $t -lt $duskEnd)   { $time = 'dusk' }
    elseif ($t -ge $dawnEnd   -and $t -lt $duskStart) { $time = 'day' }

    # A place: the real sun there, compared as instants (Get-TimeOfDayAtPlace).
    if ($havePlace) { $time = Get-TimeOfDayAtPlace -Now $Now -Latitude $Latitude -Longitude $Longitude }

    $scene = $time
    if ($PSBoundParameters.ContainsKey('WeatherCode')) {
        # WMO 4677 as Open-Meteo reports it. Drizzle, freezing rain and
        # showers are rain; snow grains and snow showers are snow.
        switch ($WeatherCode) {
            { $_ -in 95, 96, 99 }                                          { $scene = 'storm'; break }
            { $_ -in 71, 73, 75, 77, 85, 86 }                              { $scene = 'snow';  break }
            { $_ -in 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82 }  { $scene = 'rain';  break }
            { $_ -in 45, 48 }                                              { $scene = 'fog';   break }
        }
    }

    [pscustomobject]@{ Scene = $scene; Time = $time }
}

function Test-StyleHasScenes {
    <#
    .SYNOPSIS
    Whether a style folder holds scenes: <StyleDir>/scenes is a directory.

    .DESCRIPTION
    The one cheap test every reader makes first. A style without the folder
    costs one Test-Path and nothing else -- no record is read for it.
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    return (Test-Path -LiteralPath (Join-Path $StyleDir 'scenes') -PathType Container)
}

function Test-StyleSceneAvailable {
    <#
    .SYNOPSIS
    Whether a style can show a scene: `day` always (it is the style's own
    files), any other only with scenes/<scene>/scheme.json.

    .DESCRIPTION
    The name is checked before it is joined into a path. It comes from the
    chooser in the ordinary case, but also from style-scenes.json, which is a
    file on disk anyone can edit, and "..\..\other" must not reach outside the
    style's folder.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Scene
    )
    if ($Scene -eq 'day') { return $true }
    # -cnotmatch: scene names are lower case, and on a file system that ignores
    # case 'RAIN' would otherwise find scenes/rain and then name a cache folder
    # and a gifs file that do not exist.
    if ($Scene -cnotmatch '^[a-z][a-z0-9-]*$') { return $false }
    $file = Join-Path (Join-Path (Join-Path $StyleDir 'scenes') $Scene) 'scheme.json'
    return (Test-Path -LiteralPath $file -PathType Leaf)
}

function Resolve-StyleScene {
    <#
    .SYNOPSIS
    Narrows a choice from Get-SceneForMoment to what a style can show.

    .DESCRIPTION
    The chosen scene if the style has it; else the time's scene (a style with
    no `storm` shows `night` on a stormy night); else `day`, which every style
    has. Time is passed through unchanged -- it is what the clock said, not
    what was shown.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)]$Choice
    )
    $scene = 'day'
    foreach ($candidate in @([string]$Choice.Scene, [string]$Choice.Time)) {
        if (Test-StyleSceneAvailable -StyleDir $StyleDir -Scene $candidate) { $scene = $candidate; break }
    }
    [pscustomobject]@{ Scene = $scene; Time = [string]$Choice.Time }
}

function Get-StyleSceneRecordPath {
    return (Join-Path $script:TStylesDataRoot 'style-scenes.json')
}

function Read-StyleSceneRecordFile {
    <#
    .SYNOPSIS
    The whole record as a hashtable of style name -> entry, or an empty one.

    .DESCRIPTION
    Anything that is not a JSON object -- no file, an empty one, a truncated
    one, an array, a bare string -- reads as "no record". The record is a
    convenience (which scene was worn last); a damaged one costs the scene, and
    must never cost the apply or a new tab.
    #>
    $entries = @{}
    $path = Get-StyleSceneRecordPath
    try {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $entries }
        $json = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))
        if (-not $json.Trim()) { return $entries }
        $doc = $json | ConvertFrom-Json
        if ($doc -isnot [System.Management.Automation.PSCustomObject]) { return $entries }
        foreach ($p in $doc.PSObject.Properties) {
            if ($p.Value -is [System.Management.Automation.PSCustomObject]) { $entries[$p.Name] = $p.Value }
        }
    } catch { return @{} }
    return $entries
}

function Get-StyleSceneRecord {
    <#
    .SYNOPSIS
    The scene a style wore at its last successful apply: @{ Scene; Time;
    ChosenAt }, or $null.
    #>
    param([Parameter(Mandatory)][string]$StyleName)
    $entries = Read-StyleSceneRecordFile
    if (-not $entries.ContainsKey($StyleName)) { return $null }
    $entry = $entries[$StyleName]
    $scene = [string](Get-StyleSceneEntryField -Entry $entry -Name 'scene')
    if (-not $scene) { return $null }

    # ConvertFrom-Json hands back a DateTime on pwsh 7 and the string on
    # Windows PowerShell 5.1; either way the caller gets a DateTime.
    $chosenAt = $null
    $rawAt = Get-StyleSceneEntryField -Entry $entry -Name 'chosenAt'
    try {
        if ($rawAt -is [datetime]) { $chosenAt = $rawAt }
        elseif ($rawAt) {
            $chosenAt = [datetime]::Parse([string]$rawAt,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind)
        }
    } catch { $chosenAt = $null }

    [pscustomobject]@{
        Scene    = $scene
        Time     = [string](Get-StyleSceneEntryField -Entry $entry -Name 'time')
        ChosenAt = $chosenAt
    }
}

function Get-StyleSceneEntryField {
    <#
    .SYNOPSIS
    One field of a record entry, or $null when the entry does not have it.

    .DESCRIPTION
    The record is a file a person can edit, so an entry may lack a field, and
    `$entry.time` on an object without one is an error under Set-StrictMode.
    apply.ps1 dot-sources this library, so its functions run under whatever
    strict mode the user's $PROFILE set; asking the property bag is safe in
    every mode.
    #>
    param($Entry, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Entry) { return $null }
    $p = $Entry.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

function Set-StyleSceneRecord {
    <#
    .SYNOPSIS
    Writes down the scene a style now wears, beside any other style's.

    .DESCRIPTION
    Best-effort, like Set-CurrentStyleRecord: the style is already applied when
    this runs, and a data dir that cannot be written must not turn that into a
    failure. Written to a temporary file in the same folder and moved into
    place, so a reader in another tab never sees half a file.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$Scene,
        [Parameter(Mandatory)][string]$Time,
        [datetime]$Now = (Get-Date)
    )
    $tmp = $null
    try {
        $entries = Read-StyleSceneRecordFile
        $entries[$StyleName] = [pscustomobject]@{
            scene    = $Scene
            time     = $Time
            chosenAt = $Now.ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
        }
        $doc = [ordered]@{}
        foreach ($name in ($entries.Keys | Sort-Object)) {
            $e = $entries[$name]
            # Re-emitted field by field: on pwsh 7 a chosenAt read back from
            # disk is a DateTime, and ConvertTo-Json would write it in another
            # format than the one written here.
            $at = Get-StyleSceneEntryField -Entry $e -Name 'chosenAt'
            if ($at -is [datetime]) {
                $at = $at.ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            $doc[$name] = [ordered]@{
                scene    = [string](Get-StyleSceneEntryField -Entry $e -Name 'scene')
                time     = [string](Get-StyleSceneEntryField -Entry $e -Name 'time')
                chosenAt = [string]$at
            }
        }
        $json = $doc | ConvertTo-Json -Depth 5

        $path = Get-StyleSceneRecordPath
        $dir = Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $tmp = Join-Path $dir ('.scenes-' + [guid]::NewGuid().ToString('n') + '.tmp')
        [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
        # File.Move cannot overwrite on Windows PowerShell 5.1's .NET Framework,
        # so an existing record is replaced. [NullString]: a bare $null reaches
        # a [string] parameter as "", and Replace refuses an empty backup path.
        if (Test-Path -LiteralPath $path) { [System.IO.File]::Replace($tmp, $path, [NullString]::Value) }
        else { [System.IO.File]::Move($tmp, $path) }
        $tmp = $null
    } catch {
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Set-PendingStyleScene {
    <#
    .SYNOPSIS
    Holds, in memory, the scene chosen for an apply that is under way.

    .DESCRIPTION
    An apply chooses its scene before it reads a single style file, and may
    still fail. Until it succeeds the choice lives here, where every reader in
    this process sees it (Get-StyleActiveScene) and nothing on disk has
    changed; Set-CurrentStyleRecord makes it the record, and a failed apply
    clears it, leaving the record -- and so `tstyles current` -- on the scene
    that is really applied.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$Scene,
        [Parameter(Mandatory)][string]$Time
    )
    $held = Get-PendingStyleSceneTable
    $held[$StyleName] = [pscustomobject]@{ Scene = $Scene; Time = $Time }
}

function Clear-PendingStyleScene {
    param([Parameter(Mandatory)][string]$StyleName)
    $held = Get-PendingStyleSceneTable
    $held.Remove($StyleName)
}

function Get-PendingStyleScene {
    param([Parameter(Mandatory)][string]$StyleName)
    $held = Get-PendingStyleSceneTable
    if ($held.ContainsKey($StyleName)) { return $held[$StyleName] }
    return $null
}

function Get-PendingStyleSceneTable {
    <#
    .SYNOPSIS
    The table of held choices, made on first use.

    .DESCRIPTION
    Files under lib/ only define functions, so nothing here can initialise a
    $script: variable at load, and reading one that was never assigned is an
    error under Set-StrictMode -- which apply.ps1 inherits from the user's
    $PROFILE, because it dot-sources this library rather than importing it.
    Test-Path on the variable: drive asks without reading.
    #>
    if (-not (Test-Path -LiteralPath 'variable:script:TStylesPendingScenes')) {
        $script:TStylesPendingScenes = @{}
    }
    # The comma keeps an empty table from being unrolled into nothing.
    return ,$script:TStylesPendingScenes
}

function Get-StyleActiveScene {
    <#
    .SYNOPSIS
    The scene whose files stand in for a style's own right now, or $null.

    .DESCRIPTION
    $null means "read the style's top-level files": the style has no scenes,
    it wears `day` (which IS those files -- a scenes/day folder is ignored),
    nothing was ever recorded, or the recorded scene's folder is gone.

    A pending choice (an apply under way) wins over the record. The style is
    keyed by its folder's name, as everywhere else.

    Every reader of a style's files comes through here, so the order matters:
    the scenes folder is tested first, and a style without one never causes the
    record to be read.
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    if (-not (Test-StyleHasScenes -StyleDir $StyleDir)) { return $null }
    $name = Split-Path -Leaf $StyleDir

    $held = Get-PendingStyleScene -StyleName $name
    if (-not $held) { $held = Get-StyleSceneRecord -StyleName $name }
    if (-not $held) { return $null }

    $scene = [string]$held.Scene
    if (-not $scene -or $scene -eq 'day') { return $null }
    if (-not (Test-StyleSceneAvailable -StyleDir $StyleDir -Scene $scene)) { return $null }
    return $scene
}

function Get-StyleSceneBackgroundSource {
    <#
    .SYNOPSIS
    Where the picture of the scene a style wears is looked for, or $null when
    it wears none.

    .DESCRIPTION
      Local       <style>/scenes/<scene>/        a background.<ext> placed there
      Cache       <data dir>/cache/<style>/scenes/<scene>/
      RemoteName  <style>-<scene>                its flat name on the gifs branch

    The cache is INSIDE the style's own cache folder on purpose: whatever is
    done with cache/<style> -- `tstyles delete`, uninstall -- then covers its
    scenes with no code of its own, and nothing that lists cache/ sees a
    "style" called fx-rain.

    Asked of the folder given, never of a tuned style's base: a style tuned
    from one with scenes has no scenes folder, so it gets $null here and shows
    the base's own picture, which does not change under its fixed colours.
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    $scene = Get-StyleActiveScene -StyleDir $StyleDir
    if (-not $scene) { return $null }
    $name = Split-Path -Leaf $StyleDir
    [pscustomobject]@{
        Scene      = $scene
        Local      = Join-Path (Join-Path $StyleDir 'scenes') $scene
        Cache      = Join-Path (Join-Path (Get-StyleCacheDir -StyleName $name) 'scenes') $scene
        RemoteName = "$name-$scene"
    }
}

function Update-StyleScene {
    <#
    .SYNOPSIS
    Chooses the scene for an apply that is starting, and holds it: @{ Scene;
    Time }, or $null for a style with no scenes.

    .DESCRIPTION
    Called once, by whatever applies a style, before the first style file is
    read -- so the unreadable-file check, the colours, the theme fields and the
    background all belong to the scene being applied. The choice is held in
    memory (Set-PendingStyleScene), not written: Set-CurrentStyleRecord writes
    it when the apply succeeds, and the caller lets go of it on every way out.

    What decides:
      the clock            always. With no city stored, by the fixed hours.
      the sun              once a city is stored: its real sunrise and sunset,
                           worked out here, with no request.
      the weather          for a style that has a weather scene
                           (Test-StyleFollowsWeather), when a code for the
                           stored city is at hand.

    -Lookup lets the weather be ASKED for when the stored code is older than
    an hour. Only `tstyles <style>` passes it. Everything else -- apply.ps1,
    `tstyles random`, a save in the tuner, a restore -- uses a code fetched
    within the hour if there is one and never reaches the network.

    -Now is the seam the tests use; callers leave it unbound.
    #>
    param(
        [Parameter(Mandatory)][string]$StyleDir,
        [datetime]$Now = (Get-Date),
        [switch]$Lookup
    )
    if (-not (Test-StyleHasScenes -StyleDir $StyleDir)) { return $null }
    $moment = @{ Now = $Now }
    $place  = Read-WeatherSettings
    if ($null -ne $place.Latitude) {
        $moment['Latitude']  = $place.Latitude
        $moment['Longitude'] = $place.Longitude
        if (Test-StyleFollowsWeather -StyleDir $StyleDir) {
            $code = Get-WeatherCodeNow -Now $Now -NoNetwork:(-not $Lookup)
            if ($null -ne $code) { $moment['WeatherCode'] = $code }
        }
    }
    $choice   = Get-SceneForMoment @moment
    $resolved = Resolve-StyleScene -StyleDir $StyleDir -Choice $choice
    Set-PendingStyleScene -StyleName (Split-Path -Leaf $StyleDir) -Scene $resolved.Scene -Time $resolved.Time
    $resolved
}

function Get-StyleAppliedLabel {
    <#
    .SYNOPSIS
    A style's name as it is shown once applied: "fx", "fx (dusk)" or
    "fx (night, rain)".

    .DESCRIPTION
    The scene named is the one whose files are being read
    (Get-StyleActiveScene), never the one the clock would pick now and never
    one the style could not show: the line under "Style applied" and the row
    `tstyles current` prints are claims about what is on screen.

      no scenes folder, or no scene ever chosen   the bare name
      a time-of-day scene                         name (dusk)
      a weather scene                             name (night, rain)

    A recorded scene whose folder has gone reads as `day`, because the style's
    own files are then what is read. The bare name stays the style's identity
    everywhere it is one: current-style.json, redirected `tstyles current`,
    and every command that takes a style name.
    #>
    param([Parameter(Mandatory)][string]$StyleName)
    $dir = Get-StyleDir -StyleName $StyleName
    if (-not $dir -or -not (Test-StyleHasScenes -StyleDir $dir)) { return $StyleName }

    $held = Get-PendingStyleScene -StyleName $StyleName
    if (-not $held) { $held = Get-StyleSceneRecord -StyleName $StyleName }
    if (-not $held) { return $StyleName }

    $scene = Get-StyleActiveScene -StyleDir $dir
    if (-not $scene) { $scene = 'day' }
    $times = 'dawn', 'day', 'dusk', 'night'
    if ($scene -in $times) { return "$StyleName ($scene)" }
    $time = [string]$held.Time
    if ($time -in $times) { return "$StyleName ($time, $scene)" }
    return "$StyleName ($scene)"
}
