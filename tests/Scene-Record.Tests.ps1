# Pester 5 tests: which scene a style wears, and where that is written down.
#
# The record is <data root>/style-scenes.json, keyed by style name. It is the
# scene of the last apply that succeeded; a "pending" choice held in memory is
# the scene of an apply in progress, and wins while it is set. Readers ask
# Get-StyleActiveScene and nothing else.
#
# Everything runs against a data root under $TestDrive: the fixture style is a
# user style there (<data root>/styles/fx), so no bundled folder is involved
# and the operator's own record is never read or written.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null

    # A style `fx` with a top-level scheme and scenes `night` and `rain`.
    function script:New-ScenedFixture {
        param([string]$DataRoot, [string]$Name = 'fx', [string[]]$Scenes = @('night', 'rain'))
        $utf8 = [System.Text.UTF8Encoding]::new($false)
        $dir = Join-Path (Join-Path $DataRoot 'styles') $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), '{ "name": "fx", "background": "#111111" }', $utf8)
        foreach ($s in $Scenes) {
            $sd = Join-Path (Join-Path $dir 'scenes') $s
            New-Item -ItemType Directory -Path $sd -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $sd 'scheme.json'), '{ "name": "fx", "background": "#222222" }', $utf8)
        }
        $dir
    }
}

Describe 'the scene a style wears' {

    BeforeEach {
        $script:root = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $script:root -Force | Out-Null
        $script:fx = New-ScenedFixture -DataRoot $script:root
        $script:plain = Join-Path (Join-Path $script:root 'styles') 'plain'
        New-Item -ItemType Directory -Path $script:plain -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:plain 'scheme.json'), '{ "name": "plain" }',
            [System.Text.UTF8Encoding]::new($false))
        InModuleScope TerminalStyles -Parameters @{ Root = $script:root } {
            $script:TStylesDataRoot = $Root
            Clear-PendingStyleScene -StyleName 'fx'
            Clear-PendingStyleScene -StyleName 'plain'
        }
    }

    Context 'Test-StyleHasScenes' {
        It 'is true for a style with a scenes folder' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Test-StyleHasScenes -StyleDir $D } | Should -BeTrue
        }
        It 'is false for a style without one' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:plain } { Test-StyleHasScenes -StyleDir $D } | Should -BeFalse
        }
        It 'is false when `scenes` is a file, not a folder' {
            [System.IO.File]::WriteAllText((Join-Path $script:plain 'scenes'), 'x')
            InModuleScope TerminalStyles -Parameters @{ D = $script:plain } { Test-StyleHasScenes -StyleDir $D } | Should -BeFalse
        }
    }

    Context 'Resolve-StyleScene narrows a choice to what the style can show' {
        It 'choice <Scene>/<Time> resolves to <Want>/<Time>' -ForEach @(
            @{ Scene = 'rain';  Time = 'night'; Want = 'rain' }
            @{ Scene = 'storm'; Time = 'night'; Want = 'night' }
            @{ Scene = 'snow';  Time = 'dusk';  Want = 'day' }
            @{ Scene = 'day';   Time = 'day';   Want = 'day' }
            @{ Scene = 'night'; Time = 'night'; Want = 'night' }
        ) {
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx; S = $Scene; T = $Time } {
                Resolve-StyleScene -StyleDir $D -Choice ([pscustomobject]@{ Scene = $S; Time = $T })
            }
            $r.Scene | Should -BeExactly $Want
            $r.Time  | Should -BeExactly $Time -Because 'the time is passed through, whatever was resolved'
        }
    }

    Context 'the record' {
        It 'round-trips scene, time and the moment it was chosen' {
            $now = [datetime]::new(2026, 6, 15, 21, 30, 0, [System.DateTimeKind]::Utc)
            $r = InModuleScope TerminalStyles -Parameters @{ Now = $now } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' -Now $Now
                Get-StyleSceneRecord -StyleName 'fx'
            }
            $r.Scene | Should -BeExactly 'rain'
            $r.Time  | Should -BeExactly 'night'
            ([datetime]$r.ChosenAt).ToUniversalTime() | Should -Be $now
        }

        It 'keeps one style''s record when another''s is written' {
            $r = InModuleScope TerminalStyles {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Set-StyleSceneRecord -StyleName 'other' -Scene 'dusk' -Time 'dusk'
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'night' -Time 'night'
                Get-StyleSceneRecord -StyleName 'other'
            }
            $r.Scene | Should -BeExactly 'dusk'
        }

        It 'is null for a style that was never recorded' {
            InModuleScope TerminalStyles {
                Set-StyleSceneRecord -StyleName 'other' -Scene 'dusk' -Time 'dusk'
                Get-StyleSceneRecord -StyleName 'fx'
            } | Should -BeNullOrEmpty
        }

        It 'is written as UTF-8 without a byte-order mark' {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:root 'style-scenes.json'))
            $bytes[0] | Should -Be ([byte][char]'{')
        }

        It 'leaves no temporary file beside the record' {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
            @(Get-ChildItem -LiteralPath $script:root -File -Force | Where-Object Name -like 'style-scenes*').Count |
                Should -Be 1
        }

        It 'reads as "no record", without throwing, when the file holds <Label>' -ForEach @(
            @{ Label = 'nothing';          Text = '' }
            @{ Label = 'whitespace';       Text = "  `n" }
            @{ Label = 'truncated JSON';   Text = '{"fx":' }
            @{ Label = 'an array';         Text = '[]' }
            @{ Label = 'a string';         Text = '"x"' }
            @{ Label = 'a bare scene';     Text = '{"fx":"rain"}' }
            @{ Label = 'an empty scene';   Text = '{"fx":{"scene":"","time":"night"}}' }
        ) {
            [System.IO.File]::WriteAllText((Join-Path $script:root 'style-scenes.json'), $Text,
                [System.Text.UTF8Encoding]::new($false))
            { InModuleScope TerminalStyles { Get-StyleSceneRecord -StyleName 'fx' } } | Should -Not -Throw
            InModuleScope TerminalStyles { Get-StyleSceneRecord -StyleName 'fx' } | Should -BeNullOrEmpty
        }

        It 'replaces a record file that held garbage' {
            [System.IO.File]::WriteAllText((Join-Path $script:root 'style-scenes.json'), '{"fx":')
            $r = InModuleScope TerminalStyles {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-StyleSceneRecord -StyleName 'fx'
            }
            $r.Scene | Should -BeExactly 'rain'
        }
    }

    Context 'under Set-StrictMode -Version Latest' {
        # apply.ps1 dot-sources the library, so its functions run under
        # whatever strict mode the user's $PROFILE turned on (a module's do
        # not). Reading a variable or a property that is not there is an error
        # then, and it stopped `apply.ps1 -Style <a style with scenes>` dead.
        # A clean runspace with lib/scenes.ps1 alone, so nothing else defines
        # what it forgot to.
        BeforeAll {
            function script:Invoke-ScenesStrict([string]$Body) {
                $ps = [powershell]::Create()
                try {
                    [void]$ps.AddScript(@"
Set-StrictMode -Version Latest
`$ErrorActionPreference = 'Stop'
`$script:TStylesDataRoot = '$($script:root -replace "'", "''")'
. '$((Join-Path $script:repoRoot 'lib/scenes.ps1') -replace "'", "''")'
. '$((Join-Path $script:repoRoot 'lib/weather.ps1') -replace "'", "''")'
`$fx = '$($script:fx -replace "'", "''")'
$Body
"@)
                    $out = @($ps.Invoke())
                    [pscustomobject]@{ Output = $out; Errors = @($ps.Streams.Error | ForEach-Object { "$_" }) }
                } catch {
                    [pscustomobject]@{ Output = @(); Errors = @("$($_.Exception.InnerException.Message)$($_.Exception.Message)") }
                } finally { $ps.Dispose() }
            }
        }

        It 'chooses, holds and lets go of a scene' {
            $r = Invoke-ScenesStrict @'
$chosen = Update-StyleScene -StyleDir $fx -Now ([datetime]::new(2026, 6, 15, 23, 0, 0))
$during = Get-StyleActiveScene -StyleDir $fx
Clear-PendingStyleScene -StyleName 'fx'
$after = Get-StyleActiveScene -StyleDir $fx
"$($chosen.Scene)|$during|$after"
'@
            $r.Errors | Should -BeNullOrEmpty
            $r.Output[0] | Should -BeExactly 'night|night|'
        }

        It 'chooses by the stored city, whatever fields its file has' -ForEach @(
            @{ Json = '{"city":"Madrid","country":"Spain","latitude":40.4,"longitude":-3.7}' }
            @{ Json = '{"latitude":40.4,"longitude":-3.7,"weatherCode":63}' }
            @{ Json = '{"declined":true}' }
            @{ Json = '{}' }
            @{ Json = '[]' }
        ) {
            [System.IO.File]::WriteAllText((Join-Path $script:root 'weather.json'), $Json,
                [System.Text.UTF8Encoding]::new($false))
            $r = Invoke-ScenesStrict @'
$at = [datetime]::new(2026, 6, 21, 23, 30, 0, [System.DateTimeKind]::Utc)
(Update-StyleScene -StyleDir $fx -Now $at).Time
'@
            $r.Errors | Should -BeNullOrEmpty
            $r.Output[0] | Should -BeExactly 'night'
        }

        It 'asks for a held scene before any was ever held' {
            $r = Invoke-ScenesStrict @'
$held = Get-PendingStyleScene -StyleName 'fx'
Clear-PendingStyleScene -StyleName 'fx'
[string]($null -eq $held)
'@
            $r.Errors | Should -BeNullOrEmpty
            $r.Output[0] | Should -BeExactly 'True'
        }

        It 'writes and reads the record' {
            $r = Invoke-ScenesStrict @'
Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
Set-StyleSceneRecord -StyleName 'other' -Scene 'dusk' -Time 'dusk'
(Get-StyleSceneRecord -StyleName 'fx').Scene
'@
            $r.Errors | Should -BeNullOrEmpty
            $r.Output[0] | Should -BeExactly 'rain'
        }

        It 'reads a record entry that lacks <Missing>' -ForEach @(
            @{ Missing = 'time';     Json = '{"fx":{"scene":"rain","chosenAt":"2026-06-15T21:30:00.0000000Z"}}'; Want = 'rain' }
            @{ Missing = 'chosenAt'; Json = '{"fx":{"scene":"rain","time":"night"}}';                            Want = 'rain' }
            @{ Missing = 'scene';    Json = '{"fx":{"time":"night"}}';                                           Want = '' }
        ) {
            [System.IO.File]::WriteAllText((Join-Path $script:root 'style-scenes.json'), $Json,
                [System.Text.UTF8Encoding]::new($false))
            $r = Invoke-ScenesStrict @'
$rec = Get-StyleSceneRecord -StyleName 'fx'
$scene = if ($rec) { $rec.Scene } else { '' }
Set-StyleSceneRecord -StyleName 'other' -Scene 'dusk' -Time 'dusk'
"$scene|$(Get-StyleActiveScene -StyleDir $fx)"
'@
            $r.Errors | Should -BeNullOrEmpty
            $r.Output[0] | Should -BeExactly "$Want|$Want"
        }
    }

    Context 'Get-StyleActiveScene' {
        It 'is the recorded scene' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeExactly 'rain'
        }

        It 'is null with no record' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleActiveScene -StyleDir $D } |
                Should -BeNullOrEmpty
        }

        It 'is null for the day scene, which is the style''s own files' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'day' -Time 'day'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeNullOrEmpty
        }

        It 'ignores a scenes/day folder' {
            $day = Join-Path (Join-Path $script:fx 'scenes') 'day'
            New-Item -ItemType Directory -Path $day -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $day 'scheme.json'), '{ "name": "fx" }')
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'day' -Time 'day'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeNullOrEmpty
        }

        It 'is null once the recorded scene''s folder is gone' {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
            Remove-Item -LiteralPath (Join-Path (Join-Path $script:fx 'scenes') 'rain') -Recurse -Force
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleActiveScene -StyleDir $D } |
                Should -BeNullOrEmpty
        }

        It 'is null for a recorded name that is not a lower-case scene name (<Scene>)' -ForEach @(
            @{ Scene = 'RAIN' }
            @{ Scene = '../decoy' }
            @{ Scene = '..\decoy' }
            @{ Scene = 'rain/..' }
        ) {
            # style-scenes.json is a file anyone can edit. A name from it is
            # joined into a path, so it must not climb out of scenes/, and on a
            # file system that ignores case 'RAIN' must not pass for 'rain' and
            # then ask the gifs branch for fx-RAIN.
            $decoy = Join-Path $script:fx 'decoy'
            New-Item -ItemType Directory -Path $decoy -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $decoy 'scheme.json'), '{ "name": "fx" }')
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx; S = $Scene } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene $S -Time 'night'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeNullOrEmpty
        }

        It 'is null for a style with no scenes folder, whatever the record says' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:plain } {
                Set-StyleSceneRecord -StyleName 'plain' -Scene 'rain' -Time 'night'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeNullOrEmpty
        }

        It 'does not read the record for a style with no scenes folder' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:plain } {
                Mock Get-StyleSceneRecord { throw 'the record must not be read' }
                Get-StyleActiveScene -StyleDir $D
                Should -Invoke Get-StyleSceneRecord -Times 0 -Exactly
            }
        }

        It 'prefers a pending choice to the record, until it is cleared' {
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Set-PendingStyleScene -StyleName 'fx' -Scene 'night' -Time 'night'
                $during = Get-StyleActiveScene -StyleDir $D
                Clear-PendingStyleScene -StyleName 'fx'
                $after = Get-StyleActiveScene -StyleDir $D
                @{ During = $during; After = $after }
            }
            $r.During | Should -BeExactly 'night'
            $r.After  | Should -BeExactly 'rain'
        }

        It 'a pending day hides a recorded scene' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Set-PendingStyleScene -StyleName 'fx' -Scene 'day' -Time 'day'
                Get-StyleActiveScene -StyleDir $D
            } | Should -BeNullOrEmpty
        }
    }
}
