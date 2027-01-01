# Pester 5 tests: the time of day at a place, from the sun.
#
# A style with scenes reads dawn / day / dusk / night off the clock. With no
# place known that is four fixed hours; once a city is stored it is the real
# sunrise and sunset there, computed on this machine from the coordinates and
# the date -- no request, so it works offline.
#
# Every moment here is given in UTC (Kind Utc), so the tests do not depend on
# the time zone of the machine running them. Expected sun times are the
# published ones for each place and date, held to 6 minutes: the formula is
# the short NOAA one and the coordinates are rounded to a tenth of a degree.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    function script:Utc([int]$y, [int]$mo, [int]$d, [int]$h, [int]$mi) {
        [datetime]::new($y, $mo, $d, $h, $mi, 0, [System.DateTimeKind]::Utc)
    }
}

Describe 'Get-SunTimes' {
    It 'finds sunrise and sunset in <Place> on <Date>' -ForEach @(
        @{ Place = 'Madrid';       Lat = 40.4;  Lon = -3.7;  Date = '2026-06-21'; Rise = '2026-06-21T04:45'; Set = '2026-06-21T19:48' }
        @{ Place = 'London';       Lat = 51.5;  Lon = -0.1;  Date = '2026-12-21'; Rise = '2026-12-21T08:04'; Set = '2026-12-21T15:53' }
        @{ Place = 'Quito';        Lat = -0.2;  Lon = -78.5; Date = '2026-03-20'; Rise = '2026-03-20T11:18'; Set = '2026-03-20T23:24' }
        # East of Greenwich far enough that the day's sunrise falls on the
        # UTC date before.
        @{ Place = 'Sydney';       Lat = -33.9; Lon = 151.2; Date = '2026-12-21'; Rise = '2026-12-20T18:41'; Set = '2026-12-21T09:05' }
    ) {
        $r = InModuleScope TerminalStyles -Parameters @{ Lat = $Lat; Lon = $Lon; Date = $Date } {
            Get-SunTimes -Latitude $Lat -Longitude $Lon -Date ([datetime]::ParseExact($Date, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture))
        }
        $style = [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
        $wantRise = [datetime]::ParseExact($Rise, "yyyy-MM-dd'T'HH:mm", [cultureinfo]::InvariantCulture, $style)
        $wantSet  = [datetime]::ParseExact($Set,  "yyyy-MM-dd'T'HH:mm", [cultureinfo]::InvariantCulture, $style)
        $r.Sunrise.Kind | Should -Be ([System.DateTimeKind]::Utc)
        [math]::Abs(($r.Sunrise - $wantRise).TotalMinutes) | Should -BeLessThan 6
        [math]::Abs(($r.Sunset  - $wantSet).TotalMinutes)  | Should -BeLessThan 6
        $r.Polar | Should -BeNullOrEmpty
    }

    It 'says <Polar> where the sun does not <What> (Tromso, <Date>)' -ForEach @(
        @{ Date = '2026-06-21'; Polar = 'day';   What = 'set' }
        @{ Date = '2026-12-21'; Polar = 'night'; What = 'rise' }
    ) {
        $r = InModuleScope TerminalStyles -Parameters @{ Date = $Date } {
            Get-SunTimes -Latitude 69.6 -Longitude 19.0 -Date ([datetime]::ParseExact($Date, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture))
        }
        $r.Polar   | Should -BeExactly $Polar
        $r.Sunrise | Should -BeNullOrEmpty
        $r.Sunset  | Should -BeNullOrEmpty
    }

    It 'gives the same answer under a culture that writes decimals with a comma' {
        $saved = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
            $r = InModuleScope TerminalStyles { Get-SunTimes -Latitude 40.4 -Longitude -3.7 -Date ([datetime]::new(2026, 6, 21)) }
        } finally { [cultureinfo]::CurrentCulture = $saved }
        [math]::Abs(($r.Sunrise - (Utc 2026 6 21 4 45)).TotalMinutes) | Should -BeLessThan 6
    }
}

Describe 'Get-SceneForMoment at a place' {
    # Madrid, 21 June 2026: sunrise about 04:45 UTC, sunset about 19:48 UTC.
    It 'is <Time> in Madrid at <H>:<M> UTC on midsummer day' -ForEach @(
        @{ H = 3;  M = 0;  Time = 'night' }
        @{ H = 4;  M = 30; Time = 'dawn' }
        @{ H = 5;  M = 30; Time = 'dawn' }
        @{ H = 6;  M = 0;  Time = 'day' }
        @{ H = 12; M = 0;  Time = 'day' }
        @{ H = 19; M = 0;  Time = 'dusk' }
        @{ H = 20; M = 0;  Time = 'dusk' }
        @{ H = 20; M = 30; Time = 'night' }
        @{ H = 23; M = 30; Time = 'night' }
    ) {
        $now = Utc 2026 6 21 $H $M
        $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
            Get-SceneForMoment -Now $Now -Latitude 40.4 -Longitude -3.7
        }
        $r.Time  | Should -BeExactly $Time
        $r.Scene | Should -BeExactly $Time
    }

    It 'follows a sunrise that falls on the UTC day before (Sydney at <H>:<M> UTC is <Time>)' -ForEach @(
        # 21 December 2026 in Sydney: sunrise 18:41 UTC on the 20th, sunset
        # 09:05 UTC on the 21st; the next sunrise is 18:41 UTC on the 21st.
        @{ D = 20; H = 18; M = 30; Time = 'dawn' }
        @{ D = 21; H = 0;  M = 0;  Time = 'day' }
        @{ D = 21; H = 8;  M = 30; Time = 'dusk' }
        @{ D = 21; H = 12; M = 0;  Time = 'night' }
        @{ D = 21; H = 23; M = 59; Time = 'day' }
    ) {
        $now = Utc 2026 12 $D $H $M
        $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
            Get-SceneForMoment -Now $Now -Latitude -33.9 -Longitude 151.2
        }
        $r.Time | Should -BeExactly $Time
    }

    It 'is <Time> all day where the sun does not <What> (Tromso, <Mo>/21)' -ForEach @(
        @{ Mo = 6;  Time = 'day';   What = 'set' }
        @{ Mo = 12; Time = 'night'; What = 'rise' }
    ) {
        foreach ($h in 0, 6, 12, 18, 23) {
            $now = Utc 2026 $Mo 21 $h 0
            $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
                Get-SceneForMoment -Now $Now -Latitude 69.6 -Longitude 19.0
            }
            $r.Time | Should -BeExactly $Time -Because "at $h`:00 UTC"
        }
    }

    It 'is day on the <Which> day of the midnight sun (Tromso, <Mo>/<D>)' -ForEach @(
        # A day with no sunrise or sunset has no event of its own: the last
        # thing behind it is the sunset before (first day), or nothing at all
        # with a sunrise ahead (last day), and both used to read as night.
        @{ Which = 'first'; Mo = 5; D = 19 }
        @{ Which = 'last';  Mo = 7; D = 25 }
    ) {
        foreach ($h in 0, 6, 12, 18) {
            $now = Utc 2026 $Mo $D $h 0
            $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
                Get-SceneForMoment -Now $Now -Latitude 69.6 -Longitude 19.0
            }
            $r.Time | Should -BeExactly 'day' -Because "at $h`:00 UTC"
        }
    }

    It 'lets the weather name the scene and still reports the time from the sun' {
        $now = Utc 2026 6 21 23 30
        $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
            Get-SceneForMoment -Now $Now -Latitude 40.4 -Longitude -3.7 -WeatherCode 63
        }
        $r.Scene | Should -BeExactly 'rain'
        $r.Time  | Should -BeExactly 'night'
    }

    It 'still reads the fixed hours when no place is given' {
        $r = InModuleScope TerminalStyles { Get-SceneForMoment -Now ([datetime]::new(2026, 6, 21, 6, 15, 0)) }
        $r.Time | Should -BeExactly 'dawn'
    }
}
