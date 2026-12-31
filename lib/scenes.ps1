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
        [int]$WeatherCode
    )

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
