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
