# Pester 5 tests: an apply chooses the scene, and says which.
#
# `tstyles <name>` on a style with scenes chooses the scene before it reads a
# single style file, holds that choice in memory while it works, and makes it
# the record only where the apply is recorded (Set-CurrentStyleRecord). An
# apply that fails leaves the record -- and so everything `tstyles current`,
# the list and the next tab read -- on the scene that is really applied.
#
# The applies here run off Windows Terminal (kind AppleTerminal), against a
# data root under $TestDrive, with the terminal writes mocked; the sandbox is
# tests/Apply-StyleNonWT.Tests.ps1's. The chooser itself is pinned to the
# minute in tests/Scene-Chooser.Tests.ps1, so the applies mock it and test the
# wiring; Update-StyleScene is also driven once with a real time.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Imported at discovery too: InModuleScope wraps the Describe's body, and it
# needs the module to exist when Pester reads the file.
BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'applying a style with scenes' {
    InModuleScope TerminalStyles {

        BeforeEach {
            $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Force -Path $script:TStylesDataRoot | Out-Null
            $script:TStylesCurrent  = Join-Path $script:TStylesDataRoot 'current-style.ps1'

            $utf8 = [System.Text.UTF8Encoding]::new($false)
            $script:fx = Join-Path $script:TStylesDataRoot 'styles/fx'
            foreach ($s in 'night', 'rain', 'dusk') {
                New-Item -ItemType Directory -Force -Path (Join-Path $script:fx "scenes/$s") | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $script:fx "scenes/$s/scheme.json"),
                    '{"background":"#202020","foreground":"#e0e0e0"}', $utf8)
            }
            [System.IO.File]::WriteAllText((Join-Path $script:fx 'scheme.json'),
                '{"name":"fx","background":"#101010","foreground":"#f0f0f0"}', $utf8)

            $script:plain = Join-Path $script:TStylesDataRoot 'styles/plain'
            New-Item -ItemType Directory -Force -Path $script:plain | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:plain 'scheme.json'),
                '{"name":"plain","background":"#101010","foreground":"#f0f0f0"}', $utf8)

            foreach ($n in 'fx', 'plain') { Clear-PendingStyleScene -StyleName $n }

            $script:hostLines = [System.Collections.Generic.List[string]]::new()
            Mock Get-TerminalKind { 'AppleTerminal' }
            Mock Write-HostOscPacket { $true }
            Mock Write-Host { $script:hostLines.Add("$Object") }
            Mock Get-StyleBundledBackground { $null }
            Mock Show-UpdateNoticeIfAvailable { }
        }

        Context 'Update-StyleScene' {
            It 'chooses from the clock and holds the choice, writing nothing' {
                $at = [datetime]::new(2026, 6, 15, 23, 0, 0)
                $r = Update-StyleScene -StyleDir $script:fx -Now $at
                $r.Scene | Should -BeExactly 'night'
                $r.Time  | Should -BeExactly 'night'
                Get-StyleActiveScene -StyleDir $script:fx | Should -BeExactly 'night'
                Test-Path -LiteralPath (Get-StyleSceneRecordPath) | Should -BeFalse
            }

            It 'resolves to a scene the style has: dawn falls to day' {
                $at = [datetime]::new(2026, 6, 15, 6, 30, 0)
                $r = Update-StyleScene -StyleDir $script:fx -Now $at
                $r.Scene | Should -BeExactly 'day'
                $r.Time  | Should -BeExactly 'dawn'
                Get-StyleActiveScene -StyleDir $script:fx | Should -BeNullOrEmpty
            }

            It 'does nothing for a style with no scenes folder' {
                Update-StyleScene -StyleDir $script:plain | Should -BeNullOrEmpty
                Get-PendingStyleScene -StyleName 'plain' | Should -BeNullOrEmpty
            }
        }

        Context 'Set-CurrentStyleRecord' {
            It 'makes a held choice the record, and goes on holding it for the rest of the apply' {
                # Letting go is the apply's own finally. Dropped here, the half
                # of an apply that runs after this line -- the prompt, the
                # staged shell state, the "Style applied" label -- read the
                # record instead, and when that write had failed they read the
                # PREVIOUS scene.
                Set-PendingStyleScene -StyleName 'fx' -Scene 'night' -Time 'night'
                Set-CurrentStyleRecord -StyleName 'fx' -Kind 'AppleTerminal'
                (Get-StyleSceneRecord -StyleName 'fx').Scene | Should -BeExactly 'night'
                (Get-PendingStyleScene -StyleName 'fx').Scene | Should -BeExactly 'night'
            }

            It 'leaves the scene record alone when nothing is held' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Set-CurrentStyleRecord -StyleName 'fx' -Kind 'AppleTerminal'
                (Get-StyleSceneRecord -StyleName 'fx').Scene | Should -BeExactly 'rain'
            }

            It 'writes no scene record for a style with no scenes' {
                Set-CurrentStyleRecord -StyleName 'plain' -Kind 'AppleTerminal'
                Test-Path -LiteralPath (Get-StyleSceneRecordPath) | Should -BeFalse
            }
        }

        Context 'Get-StyleAppliedLabel' {
            It 'is the bare name for a style with no scenes, whatever the record says' {
                Set-StyleSceneRecord -StyleName 'plain' -Scene 'rain' -Time 'night'
                Get-StyleAppliedLabel -StyleName 'plain' | Should -BeExactly 'plain'
            }

            It 'is the bare name for a style with scenes that was never given one' {
                Get-StyleAppliedLabel -StyleName 'fx' | Should -BeExactly 'fx'
            }

            It 'for scene <Scene> at <Time> is "<Label>"' -ForEach @(
                @{ Scene = 'day';   Time = 'day';   Label = 'fx (day)' }
                @{ Scene = 'dusk';  Time = 'dusk';  Label = 'fx (dusk)' }
                @{ Scene = 'night'; Time = 'night'; Label = 'fx (night)' }
                @{ Scene = 'rain';  Time = 'night'; Label = 'fx (night, rain)' }
                @{ Scene = 'rain';  Time = 'day';   Label = 'fx (day, rain)' }
                @{ Scene = 'day';   Time = 'dawn';  Label = 'fx (day)' }
            ) {
                Set-StyleSceneRecord -StyleName 'fx' -Scene $Scene -Time $Time
                Get-StyleAppliedLabel -StyleName 'fx' | Should -BeExactly $Label
            }

            It 'names day when the recorded scene''s folder is gone, since day''s files are what is read' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Remove-Item -LiteralPath (Join-Path $script:fx 'scenes/rain') -Recurse -Force
                Get-StyleAppliedLabel -StyleName 'fx' | Should -BeExactly 'fx (day)'
            }

            It 'follows a held choice over the record' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Set-PendingStyleScene -StyleName 'fx' -Scene 'dusk' -Time 'dusk'
                Get-StyleAppliedLabel -StyleName 'fx' | Should -BeExactly 'fx (dusk)'
            }
        }

        Context 'Apply-StyleDirect' {
            It 'records the scene it chose and names it under "Style applied"' {
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'night'; Time = 'night' } }
                Apply-StyleDirect -StyleName 'fx'
                $rec = Get-StyleSceneRecord -StyleName 'fx'
                $rec.Scene | Should -BeExactly 'night'
                $rec.Time  | Should -BeExactly 'night'
                $script:hostLines | Should -Contain 'fx (night)'
                (Get-CurrentStyleRecord).name | Should -BeExactly 'fx' -Because 'the style record keeps the bare name'
            }

            It 'applies the chosen scene''s colours, not the last one''s' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                [System.IO.File]::WriteAllText((Join-Path $script:fx 'scenes/dusk/scheme.json'),
                    '{"background":"#abcdef","foreground":"#e0e0e0"}', [System.Text.UTF8Encoding]::new($false))
                $script:seen = $null
                Mock Invoke-TerminalStyleOscApply { $script:seen = $Scheme.background; 'painted' }
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'dusk'; Time = 'dusk' } }
                Apply-StyleDirect -StyleName 'fx'
                $script:seen | Should -BeExactly '#abcdef'
            }

            It 'names the scene it applied even when the scene record could not be written' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'dusk' -Time 'dusk'
                Mock Set-StyleSceneRecord { }
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'night'; Time = 'night' } }
                Apply-StyleDirect -StyleName 'fx'
                $script:hostLines | Should -Contain 'fx (night)'
                $script:hostLines | Should -Not -Contain 'fx (dusk)'
            }

            It 'lets go of the choice after a successful apply' {
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'night'; Time = 'night' } }
                Apply-StyleDirect -StyleName 'fx'
                Get-PendingStyleScene -StyleName 'fx' | Should -BeNullOrEmpty
            }

            It 'a failed apply leaves the record, and what every reader sees, on the last scene' {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                # The scene this apply chooses cannot be read, so it is refused
                # before anything is written.
                [System.IO.File]::WriteAllText((Join-Path $script:fx 'scenes/dusk/scheme.json'), '[')
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'dusk'; Time = 'dusk' } }

                Apply-StyleDirect -StyleName 'fx' -ErrorVariable applyErr -ErrorAction SilentlyContinue
                "$applyErr" | Should -Match ([regex]::Escape("fx's scenes/dusk/scheme.json"))

                $rec = Get-StyleSceneRecord -StyleName 'fx'
                $rec.Scene | Should -BeExactly 'rain'
                Get-PendingStyleScene -StyleName 'fx' | Should -BeNullOrEmpty
                Get-StyleActiveScene -StyleDir $script:fx | Should -BeExactly 'rain'
                Get-StyleAppliedLabel -StyleName 'fx' | Should -BeExactly 'fx (night, rain)'
                $script:hostLines | Should -Not -Contain 'fx (dusk)'
            }

            It 'lets go of the choice when the apply throws' {
                Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'night'; Time = 'night' } }
                Mock Apply-StyleNonWT { throw 'boom' }
                { Apply-StyleDirect -StyleName 'fx' } | Should -Throw
                Get-PendingStyleScene -StyleName 'fx' | Should -BeNullOrEmpty
                Test-Path -LiteralPath (Get-StyleSceneRecordPath) | Should -BeFalse
            }

            It 'prints the bare name, and chooses nothing, for a style with no scenes' {
                Mock Get-SceneForMoment { throw 'the chooser must not run for a style with no scenes' }
                Apply-StyleDirect -StyleName 'plain'
                $script:hostLines | Should -Contain 'plain'
                Test-Path -LiteralPath (Get-StyleSceneRecordPath) | Should -BeFalse
            }
        }

        Context 'tstyles current' {
            BeforeEach {
                Mock Get-CurrentStyleName { 'fx' }
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
            }

            It 'prints exactly the style name when its output is redirected' {
                $out = @(Show-CurrentStyle -OutputRedirected $true)
                $out.Count | Should -Be 1
                $out[0]    | Should -BeExactly 'fx'
            }

            It 'names the scene on the interactive row' {
                Show-CurrentStyle -OutputRedirected $false
                @($script:hostLines | Where-Object { $_ -like 'fx (night, rain)*' }).Count | Should -Be 1
            }
        }
    }
}

Describe 'apply.ps1 chooses the scene too' {
    # apply.ps1 is the bootstrap's own apply and does not go through
    # Apply-StyleDirect, so it makes the same call itself. Read from its text,
    # as tests/Apply-UsesTheLibrary.Tests.ps1 reads the rest of it: the script
    # runs against a real settings.json and cannot be driven here.
    BeforeAll {
        $script:applyAst = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $script:repoRoot 'apply.ps1'), [ref]$null, [ref]$null)
        $script:applyCalls = @($script:applyAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
            ForEach-Object { [pscustomobject]@{ Name = $_.GetCommandName(); At = $_.Extent.StartOffset } })
    }

    It 'calls Update-StyleScene once' {
        @($script:applyCalls | Where-Object Name -eq 'Update-StyleScene').Count | Should -Be 1
    }

    It 'chooses before the first style file is read' {
        $choose = @($script:applyCalls | Where-Object Name -eq 'Update-StyleScene')[0].At
        $firstRead = @($script:applyCalls |
            Where-Object { $_.Name -in 'Get-StyleUnreadableFile', 'Read-StyleJson', 'Get-StyleSettingsPayload', 'Get-StyleBundledBackground' } |
            Sort-Object At)[0].At
        $choose | Should -BeLessThan $firstRead
    }

    It 'still records through Set-CurrentStyleRecord, which is what keeps the choice' {
        @($script:applyCalls | Where-Object Name -eq 'Set-CurrentStyleRecord').Count | Should -BeGreaterThan 0
    }
}
