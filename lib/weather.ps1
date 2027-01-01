# The sky over a place: the sun's times there, computed here, and (further
# down) the weather, asked of Open-Meteo.
#
# Like every file under lib/, this one only defines functions.

function Get-SunTimes {
    <#
    .SYNOPSIS
    Sunrise and sunset at a place for the solar day around local noon of
    -Date: @{ Sunrise; Sunset; Polar }.

    .DESCRIPTION
    Sunrise and Sunset are UTC instants (Kind Utc). Where the sun does not
    cross the horizon that day they are $null and Polar is 'day' or 'night'.

    The short form of the NOAA sunrise equation: good to a few minutes, which
    is finer than the half-hour bands the scenes are cut in. Computed on this
    machine from the coordinates and the date, so the time half of a style
    with scenes needs no request.

    Only the year, month and day of -Date are read. "Local noon" is noon at
    the longitude, so east of Greenwich the sunrise can fall on the UTC date
    before, and west of it the sunset on the one after.
    #>
    param(
        [Parameter(Mandatory)][double]$Latitude,
        [Parameter(Mandatory)][double]$Longitude,
        [Parameter(Mandatory)][datetime]$Date
    )
    $rad = [math]::PI / 180.0

    # Days since the J2000 epoch at 12:00 UTC of the date, then the moment of
    # mean solar noon at this longitude.
    $noonUtc = [datetime]::new($Date.Year, $Date.Month, $Date.Day, 12, 0, 0, [System.DateTimeKind]::Utc)
    $epoch   = [datetime]::new(2000, 1, 1, 12, 0, 0, [System.DateTimeKind]::Utc)
    $n       = [math]::Round(($noonUtc - $epoch).TotalDays)
    $jStar   = $n - $Longitude / 360.0

    $m      = (357.5291 + 0.98560028 * $jStar) % 360.0
    if ($m -lt 0) { $m += 360.0 }
    $mRad   = $m * $rad
    $c      = 1.9148 * [math]::Sin($mRad) + 0.02 * [math]::Sin(2 * $mRad) + 0.0003 * [math]::Sin(3 * $mRad)
    $lambda = ($m + $c + 180.0 + 102.9372) % 360.0
    $lRad   = $lambda * $rad

    # Solar transit, in days since the epoch.
    $transit = $jStar + 0.0053 * [math]::Sin($mRad) - 0.0069 * [math]::Sin(2 * $lRad)

    $sinDec = [math]::Sin($lRad) * [math]::Sin(23.4397 * $rad)
    $cosDec = [math]::Cos([math]::Asin($sinDec))
    $phi    = $Latitude * $rad
    # -0.833 degrees: the sun's upper edge on the horizon, with refraction.
    $cosH   = ([math]::Sin(-0.833 * $rad) - [math]::Sin($phi) * $sinDec) / ([math]::Cos($phi) * $cosDec)

    if ($cosH -lt -1) { return [pscustomobject]@{ Sunrise = $null; Sunset = $null; Polar = 'day' } }
    if ($cosH -gt 1)  { return [pscustomobject]@{ Sunrise = $null; Sunset = $null; Polar = 'night' } }

    $half = [math]::Acos($cosH) / $rad / 360.0
    [pscustomobject]@{
        Sunrise = $epoch.AddDays($transit - $half)
        Sunset  = $epoch.AddDays($transit + $half)
        Polar   = $null
    }
}

function Get-TimeOfDayAtPlace {
    <#
    .SYNOPSIS
    dawn, day, dusk or night at a place, at an instant.

    .DESCRIPTION
        dawn  [sunrise - 30 min, sunrise + 60 min)
        dusk  [sunset  - 60 min, sunset  + 30 min)
        day   after a sunrise, night after a sunset.

    Compared as instants, over the solar days before, of and after the UTC
    date, so nothing depends on which calendar day a sunrise falls on: a
    sunset just before midnight, or a city whose morning is this computer's
    evening, reads the same as any other. Where the sun does not rise or set
    it is day or night for that whole solar day.
    #>
    param(
        [Parameter(Mandatory)][datetime]$Now,
        [Parameter(Mandatory)][double]$Latitude,
        [Parameter(Mandatory)][double]$Longitude
    )
    $utc = $Now.ToUniversalTime()
    $events = [System.Collections.Generic.List[object]]::new()
    foreach ($offset in -1, 0, 1) {
        $date = $utc.Date.AddDays($offset)
        $sun = Get-SunTimes -Latitude $Latitude -Longitude $Longitude -Date $date
        if ($sun.Polar) {
            # A day the sun neither rises nor sets has no event of its own, so
            # it gets one: a marker where that solar day begins (solar
            # midnight at this longitude). Without it the first day of the
            # midnight sun read as the night after yesterday's sunset, and the
            # last as the night before tomorrow's sunrise.
            $start = [datetime]::new($date.Year, $date.Month, $date.Day, 12, 0, 0, [System.DateTimeKind]::Utc).AddDays(-$Longitude / 360.0).AddHours(-12)
            $events.Add([pscustomobject]@{ At = $start; Kind = "polar$($sun.Polar)" })
            continue
        }
        $events.Add([pscustomobject]@{ At = $sun.Sunrise; Kind = 'rise' })
        $events.Add([pscustomobject]@{ At = $sun.Sunset;  Kind = 'set' })
    }

    foreach ($e in $events) {
        if ($e.Kind -eq 'rise' -and $utc -ge $e.At.AddMinutes(-30) -and $utc -lt $e.At.AddMinutes(60)) { return 'dawn' }
    }
    foreach ($e in $events) {
        if ($e.Kind -eq 'set' -and $utc -ge $e.At.AddMinutes(-60) -and $utc -lt $e.At.AddMinutes(30)) { return 'dusk' }
    }

    $sorted = @($events | Sort-Object At)
    $last = $null
    foreach ($e in $sorted) { if ($e.At -le $utc) { $last = $e } }
    if ($last) {
        if ($last.Kind -in 'rise', 'polarday') { return 'day' }
        return 'night'
    }
    # Nothing behind us in three days (not reachable while every day leaves an
    # event or a marker): read the first thing ahead backwards.
    if ($sorted[0].Kind -in 'rise', 'polarnight') { return 'night' }
    return 'day'
}

# ---------------------------------------------------------------------------
# The stored city
# ---------------------------------------------------------------------------

function Get-WeatherSettingsPath {
    Join-Path $script:TStylesDataRoot 'weather.json'
}

function Get-WeatherField {
    # One field of a parsed JSON object, or $null when it is not there. Asked
    # of the property bag, so a hand-edited file that lacks a field is not an
    # error under Set-StrictMode (apply.ps1 dot-sources this library and runs
    # under whatever the user's $PROFILE set).
    param($Object, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [array]) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

function ConvertTo-WeatherCoordinate {
    # A number on the globe, rounded to a tenth of a degree (about 11 km), or
    # $null. One place decides what a usable coordinate is, for what the
    # service answers and for what a person typed into the file alike.
    param($Value, [Parameter(Mandatory)][double]$Limit)
    if ($null -eq $Value -or $Value -is [bool]) { return $null }
    $number = 0.0
    if ($Value -is [double] -or $Value -is [decimal] -or $Value -is [int] -or $Value -is [long] -or $Value -is [single]) {
        $number = [double]$Value
    } elseif (-not [double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float,
                  [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        return $null
    }
    if ([double]::IsNaN($number) -or [math]::Abs($number) -gt $Limit) { return $null }
    return [math]::Round($number, 1)
}

function Read-WeatherSettings {
    <#
    .SYNOPSIS
    The city the user gave, and the last weather fetched for it: @{ City;
    Country; Latitude; Longitude; Declined; WeatherCode; FetchedAt; FailedAt }.
    FailedAt is when the last request for the weather failed, if the last one
    did.

    .DESCRIPTION
    Never throws. No file, an unreadable one, or coordinates that are not a
    place on the globe all read as "no city": every field $null and Declined
    $false. Latitude and Longitude are both set or both $null.
    #>
    $out = [pscustomobject]@{
        City = $null; Country = $null; Latitude = $null; Longitude = $null
        Declined = $false; WeatherCode = $null; FetchedAt = $null; FailedAt = $null
    }
    $doc = $null
    try {
        $path = Get-WeatherSettingsPath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $out }
        $text = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))
        if (-not $text.Trim()) { return $out }
        $doc = $text | ConvertFrom-Json -ErrorAction Stop
    } catch { return $out }

    if ((Get-WeatherField -Object $doc -Name 'declined') -eq $true) {
        $out.Declined = $true
        return $out
    }
    $lat = ConvertTo-WeatherCoordinate -Value (Get-WeatherField -Object $doc -Name 'latitude')  -Limit 90
    $lon = ConvertTo-WeatherCoordinate -Value (Get-WeatherField -Object $doc -Name 'longitude') -Limit 180
    if ($null -eq $lat -or $null -eq $lon) { return $out }

    $out.Latitude  = $lat
    $out.Longitude = $lon
    $city = Get-WeatherField -Object $doc -Name 'city'
    if ($city -is [string] -and $city) { $out.City = $city }
    $country = Get-WeatherField -Object $doc -Name 'country'
    if ($country -is [string] -and $country) { $out.Country = $country }

    $code = Get-WeatherField -Object $doc -Name 'weatherCode'
    $when = ConvertTo-WeatherTime -Value (Get-WeatherField -Object $doc -Name 'fetchedAt')
    $codeNumber = ConvertTo-WeatherCode -Value $code
    if ($null -ne $codeNumber -and $when) {
        $out.WeatherCode = $codeNumber
        $out.FetchedAt   = $when
    }
    $out.FailedAt = ConvertTo-WeatherTime -Value (Get-WeatherField -Object $doc -Name 'failedAt')
    $out
}

function ConvertTo-WeatherTime {
    # A stored time as a UTC DateTime, or $null. ConvertFrom-Json hands back a
    # DateTime on pwsh 7 and the string on Windows PowerShell 5.1.
    param($Value)
    try {
        if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
        if ($Value -is [string] -and $Value) {
            return [datetime]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
        }
    } catch { }
    return $null
}

function ConvertTo-WeatherCode {
    # A WMO weather code (0-99) as an int, or $null for anything else.
    param($Value)
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [string]) { return $null }
    if ($Value -isnot [int] -and $Value -isnot [long] -and $Value -isnot [double] -and $Value -isnot [decimal]) { return $null }
    $number = [double]$Value
    if ($number -ne [math]::Floor($number) -or $number -lt 0 -or $number -gt 99) { return $null }
    return [int]$number
}

function Save-WeatherSettings {
    <#
    .SYNOPSIS
    Writes the city file. $true when it was written.

    .DESCRIPTION
    Three shapes, and the file holds nothing beyond the one written:
      a place     -City -Country -Latitude -Longitude, with -WeatherCode and
                  -FetchedAt when a code was fetched for it, or -FailedAt
                  when the last request for one failed. Saving a place
                  WITHOUT them drops what was stored: it belonged to the
                  place before.
      -Declined   the user said no; no place is kept.
    Coordinates are rounded to a tenth of a degree here, whatever was passed.
    Written to a temporary file and moved into place, so a reader never sees
    half of it. Best-effort: a data root that cannot be written costs the
    weather, not the apply.
    #>
    param(
        [string]$City,
        [string]$Country,
        [double]$Latitude,
        [double]$Longitude,
        [Nullable[int]]$WeatherCode,
        [Nullable[datetime]]$FetchedAt,
        [Nullable[datetime]]$FailedAt,
        [switch]$Declined
    )
    $doc = [ordered]@{}
    if ($Declined) {
        $doc['declined'] = $true
    } else {
        $lat = ConvertTo-WeatherCoordinate -Value $Latitude  -Limit 90
        $lon = ConvertTo-WeatherCoordinate -Value $Longitude -Limit 180
        if ($null -eq $lat -or $null -eq $lon) { return $false }
        $doc['city']      = "$City"
        $doc['country']   = "$Country"
        $doc['latitude']  = $lat
        $doc['longitude'] = $lon
        if ($null -ne $WeatherCode -and $null -ne $FetchedAt) {
            $doc['weatherCode'] = [int]$WeatherCode
            $doc['fetchedAt']   = ([datetime]$FetchedAt).ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($null -ne $FailedAt) {
            $doc['failedAt'] = ([datetime]$FailedAt).ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
        }
    }
    $tmp = $null
    try {
        $path = Get-WeatherSettingsPath
        $dir  = Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $tmp = Join-Path $dir ('.weather-' + [guid]::NewGuid().ToString('n') + '.tmp')
        [System.IO.File]::WriteAllText($tmp, ($doc | ConvertTo-Json -Depth 3), [System.Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $path) {
            [System.IO.File]::Replace($tmp, $path, [NullString]::Value)
        } else {
            [System.IO.File]::Move($tmp, $path)
        }
        return $true
    } catch {
        if ($tmp) { try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { } }
        return $false
    }
}

function Get-TimeZoneCitySuggestion {
    <#
    .SYNOPSIS
    A city to suggest, read off the computer's time zone, or $null.

    .DESCRIPTION
    An IANA zone is named after a city ("Europe/Madrid"), which is usually in
    the user's region and costs no request and no permission. It is only ever
    a SUGGESTION: the user confirms or replaces it, because a zone covers far
    more than its city.

    Windows names its zones differently ("Romance Standard Time"). Where .NET
    can translate one (pwsh 7.2 and later) it is translated; where it cannot
    (Windows PowerShell 5.1) nothing is suggested.
    #>
    param([string]$TimeZoneId)
    try {
        if (-not $PSBoundParameters.ContainsKey('TimeZoneId')) { $TimeZoneId = [System.TimeZoneInfo]::Local.Id }
        if (-not $TimeZoneId) { return $null }
        $id = $TimeZoneId
        if ($id -notmatch '/') {
            $method = [System.TimeZoneInfo].GetMethod('TryConvertWindowsIdToIanaId', [type[]]@([string], [string].MakeByRefType()))
            if (-not $method) { return $null }
            $arguments = @($id, $null)
            if (-not $method.Invoke($null, $arguments)) { return $null }
            $id = [string]$arguments[1]
        }
        if ($id -notmatch '^(Africa|America|Antarctica|Asia|Atlantic|Australia|Europe|Indian|Pacific)/') { return $null }
        $city = ($id -split '/')[-1] -replace '_', ' '
        if (-not $city.Trim()) { return $null }
        return $city
    } catch { return $null }
}

# ---------------------------------------------------------------------------
# Open-Meteo
# ---------------------------------------------------------------------------

function Invoke-WeatherRequest {
    <#
    .SYNOPSIS
    The one function in the project that contacts the weather service.

    .DESCRIPTION
    One place, so that what the wiki says is sent can be read off it: a GET to
    one of Open-Meteo's two hosts, identified as `TerminalStyles-Weather` and
    as nothing else -- PowerShell's default User-Agent names the OS, its own
    version and the locale. No key, no cookie, no body.

    The host is checked here rather than trusted from the caller: a typo in a
    URL must not turn into a request to somewhere the user was never told
    about. Throws on any failure; callers turn that into "no weather".
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [int]$TimeoutSec = 5
    )
    $parsed = [uri]$Uri
    if ($parsed.Scheme -cne 'https' -or $parsed.Host -cnotin @('api.open-meteo.com', 'geocoding-api.open-meteo.com')) {
        throw "Not a weather service address: $Uri"
    }
    $restoreTls = Enable-Tls12
    try {
        # No redirect is followed: the host checked above is the host asked.
        Invoke-RestMethod -Uri $Uri -UserAgent 'TerminalStyles-Weather' -TimeoutSec $TimeoutSec `
            -MaximumRedirection 0 -ErrorAction Stop
    } finally {
        Restore-SecurityProtocol -Previous $restoreTls
    }
}

function Find-WeatherCity {
    <#
    .SYNOPSIS
    Looks a city up by name: @{ Status; Name; Region; Country; Latitude;
    Longitude }.

    .DESCRIPTION
    Status is 'found', 'none' (the service knows no such place) or 'error'
    (it could not be asked, or what came back is not its answer -- a sign-in
    page from the network, say -- which must not be reported as "no such
    place"). Region is the state or province, when the service gives one that
    is not just the city's name again: it is what tells two Springfields
    apart. The name typed is what is sent, and this is the
    only request that carries it. The coordinates come back rounded to a tenth
    of a degree: that is all that is kept and all that is sent afterwards.
    #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Name, [int]$TimeoutSec = 5)
    $none  = [pscustomobject]@{ Status = 'none';  Name = $null; Region = $null; Country = $null; Latitude = $null; Longitude = $null }
    $error_ = [pscustomobject]@{ Status = 'error'; Name = $null; Region = $null; Country = $null; Latitude = $null; Longitude = $null }
    $asked = "$Name".Trim()
    if (-not $asked) { return $none }

    $uri = 'https://geocoding-api.open-meteo.com/v1/search?name=' + [uri]::EscapeDataString($asked) +
           '&count=1&language=en&format=json'
    $answer = $null
    try { $answer = Invoke-WeatherRequest -Uri $uri -TimeoutSec $TimeoutSec }
    catch { return $error_ }
    if ($null -eq $answer -or $answer -is [string] -or $answer -is [ValueType] -or $answer -is [array]) { return $error_ }
    $first = @(Get-WeatherField -Object $answer -Name 'results') | Where-Object { $null -ne $_ } | Select-Object -First 1
    if (-not $first) { return $none }
    $lat = ConvertTo-WeatherCoordinate -Value (Get-WeatherField -Object $first -Name 'latitude')  -Limit 90
    $lon = ConvertTo-WeatherCoordinate -Value (Get-WeatherField -Object $first -Name 'longitude') -Limit 180
    $found = Get-WeatherField -Object $first -Name 'name'
    if ($null -eq $lat -or $null -eq $lon -or $found -isnot [string] -or -not $found) { return $none }
    $country = Get-WeatherField -Object $first -Name 'country'
    if ($country -isnot [string]) { $country = '' }
    $region = Get-WeatherField -Object $first -Name 'admin1'
    if ($region -isnot [string] -or $region -eq $found) { $region = '' }
    [pscustomobject]@{ Status = 'found'; Name = $found; Region = $region; Country = $country; Latitude = $lat; Longitude = $lon }
}

function Get-WeatherCodeNow {
    <#
    .SYNOPSIS
    The WMO weather code at the stored city, or $null for "no weather".

    .DESCRIPTION
    A stored code younger than 60 minutes is returned with no request. Older,
    and the service is asked -- unless -NoNetwork, which is how `tstyles
    random` and every apply that is not `tstyles <style>` call it, or unless
    the last request failed less than 5 minutes ago: an unreachable service
    costs one wait, not one per command. What is sent is the stored
    coordinates, already rounded, and nothing else. The wait is 2 seconds at
    most.

    $null, and no error, when there is no city, the city was declined, the
    service could not be reached, or its answer is not a weather code. A code
    is never kept past its hour by a failure: stale weather shown as current
    would be a wrong claim, and the clock is a true one.
    #>
    param(
        [datetime]$Now = (Get-Date),
        [switch]$NoNetwork,
        [int]$TimeoutSec = 2
    )
    $s = Read-WeatherSettings
    if ($s.Declined -or $null -eq $s.Latitude) { return $null }

    $utc = $Now.ToUniversalTime()
    if ($null -ne $s.WeatherCode -and $s.FetchedAt) {
        $age = ($utc - $s.FetchedAt).TotalMinutes
        if ($age -ge 0 -and $age -lt 60) { return $s.WeatherCode }
    }
    if ($NoNetwork) { return $null }
    if ($s.FailedAt) {
        $since = ($utc - $s.FailedAt).TotalMinutes
        if ($since -ge 0 -and $since -lt 5) { return $null }
    }

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $uri = 'https://api.open-meteo.com/v1/forecast?latitude=' + ([double]$s.Latitude).ToString('0.0', $inv) +
           '&longitude=' + ([double]$s.Longitude).ToString('0.0', $inv) + '&current=weather_code'
    $code = $null
    try {
        $answer  = Invoke-WeatherRequest -Uri $uri -TimeoutSec $TimeoutSec
        $current = Get-WeatherField -Object $answer -Name 'current'
        $code    = ConvertTo-WeatherCode -Value (Get-WeatherField -Object $current -Name 'weather_code')
    } catch { $code = $null }
    if ($null -eq $code) {
        [void](Save-WeatherSettings -City $s.City -Country $s.Country -Latitude $s.Latitude -Longitude $s.Longitude -FailedAt $utc)
        return $null
    }

    [void](Save-WeatherSettings -City $s.City -Country $s.Country -Latitude $s.Latitude -Longitude $s.Longitude `
              -WeatherCode $code -FetchedAt $utc)
    return $code
}

# ---------------------------------------------------------------------------
# Asking for the city
# ---------------------------------------------------------------------------

function Test-StyleFollowsWeather {
    <#
    .SYNOPSIS
    Does this style have a scene for the weather (rain, snow, storm or fog)?

    .DESCRIPTION
    What decides whether a style asks for a city and reads the weather. No
    marker file: a style that has nothing to show for rain has no use for
    knowing it rains. A style whose scenes are all times of day never asks and
    never causes a request -- though once a city is stored it goes by the sun
    there.
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    foreach ($scene in 'rain', 'snow', 'storm', 'fog') {
        if (Test-StyleSceneAvailable -StyleDir $StyleDir -Scene $scene) { return $true }
    }
    return $false
}

function Get-WeatherPlaceLabel {
    # "Springfield, Illinois, United States": the region is what tells two
    # places of one name apart.
    param([Parameter(Mandatory)]$Place)
    return (@($Place.Name, $Place.Region, $Place.Country) | Where-Object { $_ }) -join ', '
}

function Set-WeatherCity {
    <#
    .SYNOPSIS
    `tstyles <style> -City <name>`: change the stored city, or forget it.

    .DESCRIPTION
    An empty name forgets the city and records that the user wants none, so
    the question is not asked again. Any other name is looked up and the first
    match kept, named on screen so a wrong match is seen. It does not ask:
    -City is the scriptable form, and works with no console.

    The line naming the service is printed BEFORE the name is sent. Every
    other line is a claim about what is now stored, so each follows the write
    it describes, and a lookup or a write that failed says the city is
    unchanged. A style that will not use the weather is told so: -City is
    accepted with any style, because the city is the user's, not the style's.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory)][string]$StyleDir
    )
    $styleName = Split-Path -Leaf $StyleDir
    $asked = "$Name".Trim()
    if (-not $asked) {
        if (Save-WeatherSettings -Declined) {
            Write-Host "  City forgotten. Styles that follow the weather go by the clock."
            Write-Host "  Set one again with: tstyles $styleName -City <name>" -ForegroundColor DarkGray
        } else {
            Write-Host "  The city is unchanged: $(Get-WeatherSettingsPath) could not be written." -ForegroundColor Yellow
        }
        return
    }
    Write-Host "  Looking up '$asked' at Open-Meteo.com: the name is sent once, after that only the place's rounded coordinates." -ForegroundColor DarkGray
    $found = Find-WeatherCity -Name $asked
    if ($found.Status -eq 'none') {
        Write-Host "  No place called '$asked' was found. The city is unchanged." -ForegroundColor Yellow
        return
    }
    if ($found.Status -ne 'found') {
        Write-Host "  Could not reach Open-Meteo to look up '$asked'. The city is unchanged." -ForegroundColor Yellow
        return
    }

    $label = Get-WeatherPlaceLabel -Place $found
    $place = @{ City = $found.Name; Country = $found.Country; Latitude = $found.Latitude; Longitude = $found.Longitude }
    # The same place as before keeps the weather already read for it, so
    # repeating -City does not cost a request each time.
    $old = Read-WeatherSettings
    if ($null -ne $old.Latitude -and $old.Latitude -eq $found.Latitude -and $old.Longitude -eq $found.Longitude -and
        $null -ne $old.WeatherCode) {
        $place['WeatherCode'] = $old.WeatherCode
        $place['FetchedAt']   = $old.FetchedAt
    }
    if (-not (Save-WeatherSettings @place)) {
        Write-Host "  Found $label, but $(Get-WeatherSettingsPath) could not be written. The city is unchanged." -ForegroundColor Yellow
        return
    }
    Write-Host "  City for the weather: $label."
    if (-not (Test-StyleHasScenes -StyleDir $StyleDir)) {
        Write-Host "  $styleName does not change with the time or the weather; the city is kept for styles that do." -ForegroundColor DarkGray
    } elseif (-not (Test-StyleFollowsWeather -StyleDir $StyleDir)) {
        Write-Host "  $styleName has no weather scene: it takes sunrise and sunset from this city and does not read the weather." -ForegroundColor DarkGray
    }
}

function Read-WeatherAnswer {
    # One line typed by the user, trimmed -- or $null when nobody answered.
    # Read-Host with no one there returns nothing at all, or fails; either
    # read as an empty string would be taken for Enter, and Enter accepts.
    param([Parameter(Mandatory)][string]$Question)
    $raw = $null
    try { $raw = Read-Host $Question } catch { return $null }
    if ($null -eq $raw) { return $null }
    return "$raw".Trim()
}

function Request-WeatherCity {
    <#
    .SYNOPSIS
    The first-run question: which city?

    .DESCRIPTION
    Says which service is contacted and what is sent BEFORE anything is sent,
    then asks. The computer's time zone supplies a suggestion and nothing
    more: what is kept is what the user confirmed after seeing the place the
    service found.

    Two tries at a city. Only "none" is remembered as a no. Everything else
    that ends without a city -- an empty answer with nothing suggested, two
    names not found, two places refused, a service that could not be reached,
    a file that could not be written -- goes by the clock for this run and
    asks again the next time.

    Callers check for a console first (Initialize-StyleWeather), and an
    unanswered read is "no answer", never Enter (Read-WeatherAnswer): nothing
    is sent and nothing kept for a question nobody answered.
    #>
    param([Parameter(Mandatory)][string]$StyleName)
    $suggest = Get-TimeZoneCitySuggestion
    $plain   = '  City for the weather (or "none" to go by the clock)'
    $question = $plain
    if ($suggest) { $question = "  City for the weather [$suggest] (or `"none`" to go by the clock)" }

    Write-Host ""
    Write-Host "  $StyleName follows the real weather. To read it, it asks Open-Meteo.com, sending"
    Write-Host "  a city's coordinates rounded to about 11 km -- and, once, the city's name to find it."

    for ($try = 1; $try -le 2; $try++) {
        $typed = Read-WeatherAnswer -Question $question
        if ($null -eq $typed) { break }
        $question = $plain
        if ($typed -ieq 'none') {
            if (Save-WeatherSettings -Declined) {
                Write-Host "  No city. $StyleName goes by the clock. Set one later with: tstyles $StyleName -City <name>"
                return
            }
            break
        }
        if (-not $typed) {
            if ($suggest -and $try -eq 1) { $typed = $suggest } else { break }
        }
        $found = Find-WeatherCity -Name $typed
        if ($found.Status -eq 'error') {
            Write-Host "  Could not reach Open-Meteo. $StyleName goes by the clock this time." -ForegroundColor Yellow
            return
        }
        if ($found.Status -ne 'found') {
            Write-Host "  No place called '$typed' was found." -ForegroundColor Yellow
            continue
        }
        $label = Get-WeatherPlaceLabel -Place $found
        $ok = Read-WeatherAnswer -Question "  Found: $label. Use it? [Y/n]"
        if ($null -eq $ok) { break }
        if ($ok -and $ok -notmatch '^(?i)y') { continue }
        if (Save-WeatherSettings -City $found.Name -Country $found.Country -Latitude $found.Latitude -Longitude $found.Longitude) {
            Write-Host "  City saved: $label. Change it with: tstyles $StyleName -City <name>"
        } else {
            Write-Host "  $label could not be saved ($(Get-WeatherSettingsPath) could not be written). $StyleName goes by the clock this time." -ForegroundColor Yellow
        }
        return
    }
    Write-Host "  No city set. $StyleName goes by the clock this time."
}

function Initialize-StyleWeather {
    <#
    .SYNOPSIS
    Asks for the city if this style follows the weather and was never told.

    .DESCRIPTION
    Called only by `tstyles <style>` given without -City, the apply a person
    typed: -City is the answer already, and when it fails the city is left
    unchanged rather than asked for. Silent --
    no question, no line, no request -- for a style with no weather scene,
    once a city is stored or was declined, and in a session with no console.
    #>
    param([Parameter(Mandatory)][string]$StyleDir)
    if (-not (Test-StyleFollowsWeather -StyleDir $StyleDir)) { return }
    $s = Read-WeatherSettings
    if ($s.Declined -or $null -ne $s.Latitude) { return }
    if (-not (Test-InteractiveConsole)) { return }
    Request-WeatherCity -StyleName (Split-Path -Leaf $StyleDir)
}
