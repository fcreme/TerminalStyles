# Pester 5 tests for Invoke-TerminalStyleFont -- `tstyles font` (list) and
# `tstyles font <name>` (install if needed, then apply).
#
# Every helper under this function was already covered; the orchestrator was
# not, which is how it kept a Windows-only tail long after Install-Font learned
# macOS and Linux. Off Windows Terminal it installed the font successfully and
# then printed "Could not locate Windows Terminal settings.json." in red,
# reporting failure for a job that had just succeeded.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'Invoke-TerminalStyleFont' {
    InModuleScope TerminalStyles {

        BeforeEach {
            Mock Write-Host {}
            Mock Show-FontList {}
            # A font that is already present, so the install half is a no-op and
            # each test isolates the apply half.
            Mock Test-FontInstalled { $true }

            # Nobody at the console, on every leg. In CI the real check already
            # answers no; at a contributor's terminal it answered yes, and 'lists
            # the catalog' opened the real font picker -- a cleared screen (its
            # frame went to the Write-Host mock), a run blocked on a key, and in a
            # Windows Terminal tab Enter wrote the first font into the real
            # settings.json. The picker throws so a regressed gate fails instead.
            #
            # No case here may reach the real settings.json: every test that
            # reaches Find-WTSettingsPath mocks it again.
            Mock Test-InteractiveConsole { $false }
            Mock Invoke-FontPicker       { throw 'the font picker must not open in this file' }
            Mock Find-WTSettingsPath     { throw 'no test in this file may reach the real settings.json' }
        }

        It 'lists the catalog when given no name' {
            Invoke-TerminalStyleFont
            Should -Invoke Show-FontList -Times 1 -Exactly
        }

        It 'rejects an unknown font without touching the terminal' {
            Mock Find-WTSettingsPath { throw 'must not look for settings.json for an unknown font' }
            Invoke-TerminalStyleFont -Name 'Definitely Not A Font'
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Unknown font' }
        }

        Context 'on a terminal that cannot take a font from us' {

            BeforeEach {
                Mock Get-TerminalKind { 'AppleTerminal' }
                # Find-WTSettingsPath must not even be consulted: off Windows
                # Terminal there is no settings.json to find, and asking ends in
                # its "Could not locate Windows Terminal settings.json." error.
                Mock Find-WTSettingsPath { throw 'must not look for Windows Terminal settings.json off WT' }
                Mock Set-ProfileFont { throw 'must not try to write a profile off WT' }
            }

            It 'does not report a Windows Terminal failure' {
                Invoke-TerminalStyleFont -Name 'JetBrains Mono'
                Should -Not -Invoke Write-Host -ParameterFilter {
                    "$Object" -match 'Could not locate Windows Terminal'
                }
            }

            It 'says the font is installed and where to pick it up' {
                Invoke-TerminalStyleFont -Name 'JetBrains Mono'
                Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'is installed' }
                Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'cannot apply it for you' }
            }

            It 'still installs a font that is missing' {
                Mock Test-FontInstalled { $false }
                Mock Resolve-FontPackage { @('/tmp/fake.ttf') }
                Mock Install-Font { 1 }
                Invoke-TerminalStyleFont -Name 'JetBrains Mono'
                Should -Invoke Install-Font -Times 1 -Exactly
            }
        }

        Context 'on Windows Terminal' {

            BeforeEach {
                Mock Get-TerminalKind { 'WindowsTerminal' }
            }

            It 'still goes down the settings.json path, and leaves the refusal to Find-WTSettingsPath' {
                # The gate is the Font capability, which only Windows Terminal
                # has -- so trimming the over-claims must not have cost WT its
                # apply.
                #
                # When there is no file to write, the finder has already said
                # why. This command used to add its own "Could not locate
                # Windows Terminal settings.json." -- a red Write-Host, where the
                # other four said it as an error.
                Mock Find-WTSettingsPath { $null }
                Mock Write-Error {}
                Mock Save-SettingsBackup { throw 'must not back up a file it does not have' }
                Invoke-TerminalStyleFont -Name 'JetBrains Mono'
                Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
                Should -Invoke Write-Error -Times 0 -Exactly
                Should -Not -Invoke Write-Host -ParameterFilter { ([string]$Object).Contains('Could not locate') }
                Should -Invoke Save-SettingsBackup -Times 0 -Exactly
            }

            It 'says that it spent the rolling backup, and really took it' {
                # There is ONE settings.json.bak, and README teaches it as the
                # undo for the last apply. This path rolled it with -Quiet, whose
                # docstring then scoped the switch to "the picker and the tuner
                # ... a menu that redraws every frame" -- so a linear one-shot
                # command inherited the silence without the reason for it, and
                # `tstyles font` printed two lines, neither of them the one that
                # says the undo is gone.
                #
                # The announcement is asserted TOGETHER with the copy, so it can
                # never be satisfied by printing without backing up.
                $sPath = Join-Path $TestDrive 'settings.json'
                $live = '{ "profiles": { "list": [ { "name": "P", "guid": "{1}" } ] } }'
                [System.IO.File]::WriteAllText($sPath, $live, [System.Text.UTF8Encoding]::new($false))
                [System.IO.File]::WriteAllText("$sPath.bak", '{"THE-USERS-UNDO":true}', [System.Text.UTF8Encoding]::new($false))

                Mock Find-WTSettingsPath { $sPath }
                Mock Set-ProfileFont { $true }

                Invoke-TerminalStyleFont -Name 'JetBrains Mono' -Target 'P'

                Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Backed up settings to' } `
                    -Because 'a command that consumes the documented undo has to say so'
                [System.IO.File]::ReadAllText("$sPath.bak", [System.Text.UTF8Encoding]::new($false)) |
                    Should -Be $live -Because 'and the line must name a copy it actually made'
            }

            It 'applies to a null profiles.defaults, and prints Applied only with the face in the file' {
                # Set-ProfileFont runs for real here: its lazy creation of the
                # block is what used to write into nothing.
                $sPath = Join-Path $TestDrive 'settings.json'
                [System.IO.File]::WriteAllText($sPath,
                    '{ "profiles": { "defaults": null, "list": [ { "name": "P", "guid": "{1}" } ] } }',
                    [System.Text.UTF8Encoding]::new($false))
                Mock Find-WTSettingsPath { $sPath }

                Invoke-TerminalStyleFont -Name 'Hack' -Target 'defaults'

                ([System.IO.File]::ReadAllText($sPath, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json).profiles.defaults.font.face |
                    Should -Be 'Hack'
                Should -Invoke Write-Host -ParameterFilter { "$Object" -match "Applied 'Hack' to 'defaults'" }
            }
        }
    }
}
