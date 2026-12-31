# Pester 5 tests: Get-SceneForMoment, the one rule that says which scene a
# moment calls for.
#
# A style may hold scenes (docs/wiki/Creating-a-Style.md, "Scenes"). The time
# gives one of dawn / day / dusk / night; a weather code that names rain, snow,
# a thunderstorm or fog overrides it. The function is pure -- it takes the
# moment and never reads the clock -- so every boundary below is pinned without
# a mock.
#
# Boundaries are inclusive at the start and exclusive at the end:
#   dawn  [sunrise - 30 min, sunrise + 60 min)
#   dusk  [sunset  - 60 min, sunset  + 30 min)
# With no sun times the fixed hours are sunrise 06:30 and sunset 19:00, which
# is dawn 06:00-07:30 and dusk 18:00-19:30.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null

    function script:At([string]$HourMinute) {
        [datetime]::ParseExact("2026-06-15 $HourMinute", 'yyyy-MM-dd HH:mm',
            [System.Globalization.CultureInfo]::InvariantCulture)
    }
}

Describe 'Get-SceneForMoment' {

    Context 'the clock alone, with no sun times (sunrise 06:30, sunset 19:00)' {
        It 'at <Now> the time is <Time>' -ForEach @(
            @{ Now = '05:59'; Time = 'night' }
            @{ Now = '06:00'; Time = 'dawn' }
            @{ Now = '07:29'; Time = 'dawn' }
            @{ Now = '07:30'; Time = 'day' }
            @{ Now = '17:59'; Time = 'day' }
            @{ Now = '18:00'; Time = 'dusk' }
            @{ Now = '19:29'; Time = 'dusk' }
            @{ Now = '19:30'; Time = 'night' }
            @{ Now = '00:00'; Time = 'night' }
        ) {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At $Now) } { Get-SceneForMoment -Now $N }
            $r.Time  | Should -BeExactly $Time
            $r.Scene | Should -BeExactly $Time -Because 'with no weather code the scene is the time'
        }
    }

    Context 'sun times given (sunrise 05:10, sunset 21:40)' {
        It 'at <Now> the time is <Time>' -ForEach @(
            @{ Now = '04:39'; Time = 'night' }
            @{ Now = '04:40'; Time = 'dawn' }
            @{ Now = '06:09'; Time = 'dawn' }
            @{ Now = '06:10'; Time = 'day' }
            @{ Now = '20:39'; Time = 'day' }
            @{ Now = '20:40'; Time = 'dusk' }
            @{ Now = '22:09'; Time = 'dusk' }
            @{ Now = '22:10'; Time = 'night' }
        ) {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At $Now); R = (At '05:10'); S = (At '21:40') } {
                Get-SceneForMoment -Now $N -Sunrise $R -Sunset $S
            }
            $r.Time | Should -BeExactly $Time
        }
    }

    Context 'sun times that make no sense (sunrise not before sunset)' {
        It 'at <Now> falls back to the fixed hours: <Time>' -ForEach @(
            @{ Now = '06:00'; Time = 'dawn' }
            @{ Now = '12:00'; Time = 'day' }
            @{ Now = '18:00'; Time = 'dusk' }
            @{ Now = '23:00'; Time = 'night' }
        ) {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At $Now); R = (At '21:00'); S = (At '05:00') } {
                Get-SceneForMoment -Now $N -Sunrise $R -Sunset $S
            }
            $r.Time | Should -BeExactly $Time
        }

        It 'falls back when the two are equal' {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At '12:00'); R = (At '12:00'); S = (At '12:00') } {
                Get-SceneForMoment -Now $N -Sunrise $R -Sunset $S
            }
            $r.Time | Should -BeExactly 'day'
        }
    }

    Context 'a weather code overrides the time' {
        It 'code <Code> at noon is <Scene>' -ForEach @(
            @{ Code = 95; Scene = 'storm' }, @{ Code = 96; Scene = 'storm' }, @{ Code = 99; Scene = 'storm' }
            @{ Code = 71; Scene = 'snow' },  @{ Code = 73; Scene = 'snow' },  @{ Code = 75; Scene = 'snow' }
            @{ Code = 77; Scene = 'snow' },  @{ Code = 85; Scene = 'snow' },  @{ Code = 86; Scene = 'snow' }
            @{ Code = 51; Scene = 'rain' },  @{ Code = 53; Scene = 'rain' },  @{ Code = 55; Scene = 'rain' }
            @{ Code = 56; Scene = 'rain' },  @{ Code = 57; Scene = 'rain' },  @{ Code = 61; Scene = 'rain' }
            @{ Code = 63; Scene = 'rain' },  @{ Code = 65; Scene = 'rain' },  @{ Code = 66; Scene = 'rain' }
            @{ Code = 67; Scene = 'rain' },  @{ Code = 80; Scene = 'rain' },  @{ Code = 81; Scene = 'rain' }
            @{ Code = 82; Scene = 'rain' }
            @{ Code = 45; Scene = 'fog' },   @{ Code = 48; Scene = 'fog' }
            @{ Code = 0;  Scene = 'day' },   @{ Code = 1;  Scene = 'day' },   @{ Code = 2; Scene = 'day' }
            @{ Code = 3;  Scene = 'day' },   @{ Code = 999; Scene = 'day' }
        ) {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At '12:00'); C = $Code } {
                Get-SceneForMoment -Now $N -WeatherCode $C
            }
            $r.Scene | Should -BeExactly $Scene
            $r.Time  | Should -BeExactly 'day' -Because 'the time is reported whatever the weather'
        }

        It 'keeps the time beside a weather scene: rain at 23:00 is rain, night' {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At '23:00') } {
                Get-SceneForMoment -Now $N -WeatherCode 61
            }
            $r.Scene | Should -BeExactly 'rain'
            $r.Time  | Should -BeExactly 'night'
        }

        It 'treats code 0 as clear sky, not as "no code"' {
            $r = InModuleScope TerminalStyles -Parameters @{ N = (At '23:00') } {
                Get-SceneForMoment -Now $N -WeatherCode 0
            }
            $r.Scene | Should -BeExactly 'night'
        }
    }
}
