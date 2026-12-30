# Pester 5 tests for Reset-StyleDirect: strips the TerminalStyles field set
# from a profile, removes the orphan scheme, clears current-style.ps1.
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

Describe 'Reset-StyleDirect' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # BOTH halves of the sandbox, or this test writes to the operator's
            # own files. $script:TStylesCurrent is computed from the data root at
            # MODULE LOAD (tstyles.ps1:239), so overriding the data root here does
            # not move it; current-style.json/.osc and the staged shell runtime are
            # computed from the data root at CALL time, so overriding
            # TStylesCurrent alone does not move them. Setting one and not the
            # other is how this file leaked for four months -- invisibly, because
            # what it wrote happened to match what was already there.
            $script:TStylesDataRoot = $TestDrive
            $script:TStylesCurrent = Join-Path $TestDrive 'current-style.ps1'
            $script:fakeSettings   = Join-Path $TestDrive 'fake-settings.json'

            $settingsObj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'eva' }, [pscustomobject]@{ name = 'other' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name = 'PowerShell'; guid = '{x}'
                        colorScheme = 'eva'; opacity = 80; cursorShape = 'vintage'
                        font = [pscustomobject]@{ face = 'Cascadia Code' }
                        backgroundImage = (Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'); tabTitle = 'EVA'
                        historySize = 9001
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($settingsObj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            # Pin the terminal to Windows Terminal: these assertions are about the
            # settings.json merge path, which only runs on WT. Without this the
            # suite would take the OSC branch whenever it runs on macOS/Linux.
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-CurrentWTProfileName     { 'PowerShell' }
            Mock Write-SettingsFile           { param($Path, $Settings) $script:written = $Settings }
        }

        It 'strips every TerminalStyles field from the target profile' {
            Reset-StyleDirect -Target 'PowerShell'
            $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            foreach ($f in @('colorScheme','opacity','cursorShape','font','backgroundImage','tabTitle')) {
                $p.PSObject.Properties.Match($f).Count | Should -Be 0
            }
        }
        It 'leaves foreign (non-TerminalStyles) profile fields intact' {
            Reset-StyleDirect -Target 'PowerShell'
            $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $p.historySize | Should -Be 9001
            $p.name        | Should -Be 'PowerShell'
        }
        It 'removes the orphan scheme from schemes[]' {
            Reset-StyleDirect -Target 'PowerShell'
            @($script:written.schemes | Where-Object name -eq 'eva').Count | Should -Be 0
            @($script:written.schemes | Where-Object name -eq 'other').Count | Should -Be 1
        }
        It 'keeps a scheme still referenced by another profile' {
            $obj = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $obj.profiles.list += [pscustomobject]@{ name = 'Other'; guid = '{y}'; colorScheme = 'eva' }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'PowerShell'
            @($script:written.schemes | Where-Object name -eq 'eva').Count | Should -Be 1
        }
        It 'clears an existing current-style.ps1' {
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# old prompt', [System.Text.UTF8Encoding]::new($false))
            Reset-StyleDirect -Target 'PowerShell'
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
        }
        It 'writes the rolling settings.json.bak with the prior contents' {
            $prior = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false))
            Reset-StyleDirect -Target 'PowerShell'
            $bak = "$script:fakeSettings.bak"
            Test-Path $bak | Should -BeTrue
            [System.IO.File]::ReadAllText($bak, [System.Text.UTF8Encoding]::new($false)) | Should -Be $prior
        }
        It 'writes nothing at all when the profile has no colorScheme' {
            # A profile with no colorScheme is one this tool never styled, so
            # there is nothing of ours to remove and no reason to touch the file.
            #
            # This used to strip all thirteen $TStylesThemeFields anyway -- the
            # user's own useAcrylic, opacity, padding, cursorShape, font,
            # backgroundImage and tabTitle -- and rewrite settings.json, which
            # re-serialises the parsed object and drops every JSONC comment in
            # it. The assertion here was only that schemes[] survived, so the
            # field destruction went unnoticed.
            $obj = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $p = $obj.profiles.list | Where-Object name -eq 'PowerShell'
            $p.PSObject.Properties.Remove('colorScheme')   # profile with no colorScheme
            $p | Add-Member -NotePropertyName useAcrylic -NotePropertyValue $true -Force
            $p | Add-Member -NotePropertyName opacity    -NotePropertyValue 60    -Force
            $p | Add-Member -NotePropertyName padding    -NotePropertyValue '8, 8, 8, 8' -Force
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            $script:written = $null
            Reset-StyleDirect -Target 'PowerShell'

            $script:written | Should -BeNullOrEmpty `
                -Because 'a profile this tool never styled must not be rewritten at all'
        }

        It 'leaves hand-set profile fields alone on a profile it never styled' {
            # The failure this guards: a user configures acrylic, opacity,
            # padding, cursor, font, wallpaper and tab title through the Windows
            # Terminal UI, never applies a style, runs `tstyles reset` out of
            # curiosity, and every one of those keys is deleted while the command
            # reports success in green. README.md promised the opposite in as many
            # words: "Fields you set on the profile by hand are left alone."
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'eva' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name        = 'PowerShell'
                        guid        = '{x}'
                        useAcrylic  = $true
                        opacity     = 60
                        padding     = '8, 8, 8, 8'
                        cursorShape = 'bar'
                        tabTitle    = 'mine'
                        font        = [pscustomobject]@{ face = 'Consolas'; size = 14 }
                        backgroundImage = 'C:\Users\me\Pictures\wallpaper.png'
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            $script:written = $null
            Reset-StyleDirect -Target 'PowerShell'

            $script:written | Should -BeNullOrEmpty -Because 'nothing of ours is on that profile'

            # And the file on disk is untouched, byte for byte.
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false))
            $after | Should -Match 'useAcrylic'
            $after | Should -Match 'wallpaper.png'
            $after | Should -Match 'cursorShape'
        }

        It 'still resets a profile whose colorScheme names a real style' {
            # The other direction: the guard must not disable the feature.
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'eva' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name = 'PowerShell'; guid = '{x}'; colorScheme = 'eva'; opacity = 80
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            $script:written = $null
            Reset-StyleDirect -Target 'PowerShell'

            $script:written | Should -Not -BeNullOrEmpty -Because 'eva is a real bundled style'
            $w = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $w.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $w.PSObject.Properties.Match('opacity').Count     | Should -Be 0
        }
        It 'sweeps the orphan scheme on a settings.json whose profiles.defaults is null' {
            # The sweep read the block by its KEY, so a null joined the profiles
            # and the colorScheme test threw on it, above "Reset ... to its
            # unstyled default".
            $script:written = $null
            [System.IO.File]::WriteAllText($script:fakeSettings,
                '{"schemes":[{"name":"eva"},{"name":"other"}],"profiles":{"defaults":null,"list":[{"name":"PowerShell","guid":"{x}","colorScheme":"eva","opacity":80}]}}',
                [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'PowerShell'

            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            (@($script:written.schemes | ForEach-Object { if ($null -eq $_) { '<null>' } else { $_.name } }) -join ',') |
                Should -Be 'other'
        }

        It 'drops a null left in schemes[] when it removes the orphan' {
            $script:written = $null
            [System.IO.File]::WriteAllText($script:fakeSettings,
                '{"schemes":[null,{"name":"eva"},{"name":"other"}],"profiles":{"list":[{"name":"PowerShell","guid":"{x}","colorScheme":"eva"}]}}',
                [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'PowerShell'

            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            (@($script:written.schemes | ForEach-Object { if ($null -eq $_) { '<null>' } else { $_.name } }) -join ',') |
                Should -Be 'other' -Because 'a null passes `$_.name -ne` and was kept forever'
        }

        It 'strips a style the caller has already proved is ours but the disk no longer has' {
            # The ownership marker asks Get-AvailableStyles whether the
            # profile's colorScheme names a style. `tstyles delete` calls this
            # AFTER moving that style into .deleted/, which is a sibling of
            # styles/ -- so the marker failed for the one profile it is
            # guaranteed to be true of, and the reset the delete prompt had just
            # itemised refused. -KnownStyleName is how the caller carries the
            # proof it already had across the move.
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'trashed-style' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name = 'PowerShell'; guid = '{x}'; colorScheme = 'trashed-style'; opacity = 80
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            @(Get-AvailableStyles | Where-Object Name -eq 'trashed-style').Count | Should -Be 0 `
                -Because 'the marker must have no other way to find it, or this measures nothing'

            $script:written = $null
            Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'trashed-style'

            $script:written | Should -Not -BeNullOrEmpty
            $w = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $w.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $w.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            @($script:written.schemes | Where-Object name -eq 'trashed-style').Count | Should -Be 0
        }

        It 'still refuses a profile carrying some other tool''s scheme name' {
            # The seam is one name, not a bypass: -KnownStyleName must not turn
            # the marker off for a profile this tool never styled.
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'someone-elses' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name = 'PowerShell'; guid = '{x}'; colorScheme = 'someone-elses'; opacity = 60
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            $script:written = $null
            Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'trashed-style'

            $script:written | Should -BeNullOrEmpty -Because 'the caller proved ownership of a different name'
        }

        It 'resets the defaults profile when -Target defaults' {
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'eva' })
                profiles = [pscustomobject]@{
                    defaults = [pscustomobject]@{ colorScheme = 'eva'; opacity = 80 }
                    list     = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'defaults'
            $script:written.profiles.defaults.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $script:written.profiles.defaults.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            @($script:written.schemes | Where-Object name -eq 'eva').Count | Should -Be 0
        }
        It 'errors gracefully when the target profile is not found' {
            Mock Write-Host {}
            { Reset-StyleDirect -Target 'NoSuchProfile' } | Should -Not -Throw
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'nothing to reset' }
            Should -Not -Invoke Write-SettingsFile
        }
    }
}

# `tstyles reset` and the background a profile INHERITS.
#
# THE DEFECT. Windows Terminal resolves every named profile against
# profiles.defaults, so "what the profile shows" is not the same question as
# "what its own entry spells out". Merge-StyleIntoSettings was taught that in
# 0.8.26: its 'remove' branch strips the four background fields off
# profiles.defaults too when Test-ManagedBackgroundPath says the inherited image
# is ours, with the reason in the code -- "stripping the entry alone hands the
# profile straight back to the inherited copy, which is the same bleed one level
# up".
#
# Reset-StyleDirect is the other remove, and it never learned it. Its strip loop
# walked $script:TStylesThemeFields over $entry alone and then printed
# "Reset '<name>' to its unstyled default." in green. Measured on 0.8.28, on the
# state `tstyles eva -Target defaults` then `tstyles rain` leaves behind:
#
#   named profile bg fields left          : (none)
#   profiles.defaults.backgroundImage     : <module>/styles/eva/background.gif
#   profiles.defaults.colorScheme         : eva
#   Test-ManagedBackgroundPath on it      : True
#   EFFECTIVE background after reset      : <module>/styles/eva/background.gif
#   green success line printed?           : True
#
# So the window still showed eva's GIF and eva's palette while the command
# reported a plain default. The ownership proof it needed was already imported
# and already true in the same run.
Describe 'Reset-StyleDirect and what the profile INHERITS' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # BOTH halves of the sandbox, or this test writes to the operator's
            # own files. $script:TStylesCurrent is computed from the data root at
            # MODULE LOAD (tstyles.ps1:239), so overriding the data root here does
            # not move it; current-style.json/.osc and the staged shell runtime are
            # computed from the data root at CALL time, so overriding
            # TStylesCurrent alone does not move them. Setting one and not the
            # other is how this file leaked for four months -- invisibly, because
            # what it wrote happened to match what was already there.
            $script:TStylesDataRoot = $TestDrive
            $script:TStylesCurrent = Join-Path $TestDrive 'current-style.ps1'
            $script:fakeSettings   = Join-Path $TestDrive 'inherit-settings.json'
            $script:written        = $null
            $script:out            = [System.Collections.ArrayList]::new()

            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-CurrentWTProfileName     { 'PowerShell' }
            Mock Write-SettingsFile           { param($Path, $Settings) $script:written = $Settings }
            Mock Write-Host                   { [void]$script:out.Add("$Object") }
            # Nothing on this path should ask for consent; if something starts
            # to, it must not be answered by console detection.
            Mock Confirm-Action               { $false }

            # Under the module root, which is what Test-ManagedBackgroundPath
            # calls ours -- the same shape Get-StyleBundledBackground writes and
            # the merge recognises. The file need not exist: the shipped
            # ownership check is path math, and so is this.
            $script:ourEvaBg  = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'
            $script:ourRainBg = Join-Path $script:TStylesModuleRoot 'styles/rain/background.gif'

            # Exactly what `tstyles eva -Target defaults` then `tstyles rain`
            # leaves behind. Both scheme names are real bundled styles, because
            # the ownership marker asks Get-AvailableStyles.
            function script:Write-InheritFixture {
                param([string]$DefaultsBackground, [string]$DefaultsScheme = 'eva')
                $defaults = [pscustomobject]@{ }
                if ($DefaultsScheme) {
                    $defaults | Add-Member -NotePropertyName colorScheme -NotePropertyValue $DefaultsScheme
                }
                if ($DefaultsBackground) {
                    $defaults | Add-Member -NotePropertyName backgroundImage            -NotePropertyValue $DefaultsBackground
                    $defaults | Add-Member -NotePropertyName backgroundImageOpacity     -NotePropertyValue 0.35
                    $defaults | Add-Member -NotePropertyName backgroundImageStretchMode -NotePropertyValue 'uniformToFill'
                    $defaults | Add-Member -NotePropertyName backgroundImageAlignment   -NotePropertyValue 'center'
                }
                $obj = [pscustomobject]@{
                    schemes  = @([pscustomobject]@{ name = 'eva' }, [pscustomobject]@{ name = 'rain' })
                    profiles = [pscustomobject]@{
                        defaults = $defaults
                        list     = @([pscustomobject]@{
                            name = 'PowerShell'; guid = '{x}'
                            colorScheme = 'rain'
                            backgroundImage = $script:ourRainBg
                            historySize = 9001
                        })
                    }
                }
                [System.IO.File]::WriteAllText($script:fakeSettings,
                    ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }

            function script:Get-DefaultsBgFieldsLeft {
                # Projected with Where-Object, never read off the object as a
                # member: member access on an empty array yields one $null, and
                # a count of 1 would read as "one field left" forever.
                $d = $script:written.profiles.defaults
                return @($script:TStylesBgFields | Where-Object {
                    $d.PSObject.Properties.Match($_).Count -gt 0 })
            }
        }

        It 'clears a TerminalStyles background off profiles.defaults, which the profile would show once its own is gone' {
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg

            Reset-StyleDirect -Target 'PowerShell'

            $script:written | Should -Not -BeNullOrEmpty -Because 'rain is a real bundled style'
            @(script:Get-DefaultsBgFieldsLeft).Count | Should -Be 0 `
                -Because 'stripping the entry alone hands the profile back to the inherited image'
        }

        It 'leaves the profile showing no TerminalStyles background at all' {
            # The same thing asked the way the user experiences it: resolve what
            # Windows Terminal would actually render, then ask the shipped
            # ownership test about it.
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg

            Reset-StyleDirect -Target 'PowerShell'

            $entry = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $shown = if ($entry.PSObject.Properties.Match('backgroundImage').Count) {
                        [string]$entry.backgroundImage
                     } elseif ($script:written.profiles.defaults.PSObject.Properties.Match('backgroundImage').Count) {
                        [string]$script:written.profiles.defaults.backgroundImage
                     } else { $null }
            Test-ManagedBackgroundPath -Path $shown | Should -BeFalse `
                -Because 'reset says "unstyled default" and the window was still showing our GIF'
        }

        It 'leaves a background the USER put on profiles.defaults exactly where it is' {
            # The guard the fix must not overshoot, mirrored from the apply side
            # (tests/Background-Carryover.Tests.ps1): an image the user chose for
            # every profile is theirs, and reset removes only what an apply put
            # there. README says so in as many words.
            # Shaped for the engine running the test, so the ownership check
            # does the real root comparison rather than bailing at "not even
            # rooted here". NOT $IsWindows: that is PowerShell Core only, and on
            # the 5.1 leg it is $null -- which would silently pick the other
            # branch and measure the early return instead.
            $theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                          'C:\Users\me\Pictures\wallpaper.png'
                      } else { '/Users/me/Pictures/wallpaper.png' }
            script:Write-InheritFixture -DefaultsBackground $theirs

            Reset-StyleDirect -Target 'PowerShell'

            $d = $script:written.profiles.defaults
            $d.backgroundImage | Should -Be $theirs
            @(script:Get-DefaultsBgFieldsLeft).Count | Should -Be 4 `
                -Because 'every field of a background the user set stays'

            # ...and the profile it was asked about is still reset.
            $entry = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $entry.PSObject.Properties.Match('backgroundImage').Count | Should -Be 0
            $entry.PSObject.Properties.Match('colorScheme').Count     | Should -Be 0
        }

        It 'says it cleared the image off profiles.defaults in the words every apply uses' {
            Write-WTDefaultsBackgroundClearedNote
            $note = @($script:out | ForEach-Object { $_ }); $script:out.Clear()
            $note.Count | Should -Be 2 -Because 'control: the printer this compares against'
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg
            Reset-StyleDirect -Target 'PowerShell'
            (@($script:out | Where-Object { $note -ccontains $_ }) -join "`n") | Should -BeExactly ($note -join "`n")
            @($script:out | Where-Object { $_.Contains('it was showing') }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Write-SettingsFile -Times 1 -Exactly
        }

        It 'stops claiming an unstyled default while profiles.defaults still styles the profile' {
            # The colorScheme is deliberately NOT stripped from defaults -- that
            # would restyle every other profile on a command that named one -- so
            # the sign-off has to say what is still coming from there.
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg -DefaultsScheme 'eva'

            Reset-StyleDirect -Target 'PowerShell'

            $text = $script:out -join "`n"
            $text | Should -Not -Match 'unstyled default' `
                -Because 'the profile still renders eva''s palette, inherited from defaults'
            $text | Should -Match "colorScheme 'eva'"
            $text | Should -Match 'tstyles reset -Target defaults'
            # And it really is left there, rather than quietly removed.
            $script:written.profiles.defaults.colorScheme | Should -Be 'eva'
        }

        It 'still reports an unstyled default when nothing is inherited' {
            # The counterweight: the new sentences must not replace the old one
            # on the ordinary case. No defaults block at all here.
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'rain' })
                profiles = [pscustomobject]@{
                    list = @([pscustomobject]@{
                        name = 'PowerShell'; guid = '{x}'; colorScheme = 'rain'; opacity = 80
                    })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'PowerShell'

            $text = $script:out -join "`n"
            $text | Should -Match "Reset 'PowerShell' to its unstyled default"
            $text | Should -Not -Match 'profiles\.defaults'
        }

        It 'says nothing about inheriting when the target IS defaults' {
            # -Target defaults resolves to the defaults block itself; telling the
            # user it still inherits from the thing they just reset would be a
            # message about nothing.
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg

            Reset-StyleDirect -Target 'defaults'

            $text = $script:out -join "`n"
            $text | Should -Match 'unstyled default'
            $text | Should -Not -Match 'tstyles reset -Target defaults'
            @(script:Get-DefaultsBgFieldsLeft).Count | Should -Be 0
        }

        It 'leaves a foreign field on profiles.defaults alone' {
            # Only the four background keys come off defaults -- nothing else
            # the user configured there.
            script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg
            $obj = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $obj.profiles.defaults | Add-Member -NotePropertyName historySize -NotePropertyValue 4242
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))

            Reset-StyleDirect -Target 'PowerShell'

            $script:written.profiles.defaults.historySize | Should -Be 4242
        }
    }
}

Describe 'Reset-StyleDirect compares scheme names exactly' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:case = Join-Path $TestDrive ([guid]::NewGuid().ToString('n')); $script:wtDir = Join-Path $script:case 'wt'
            [void][System.IO.Directory]::CreateDirectory($script:wtDir)
            $script:TStylesDataRoot = $script:case; $script:TStylesCurrent = Join-Path $script:case 'current-style.ps1'
            $script:caseSettings = Join-Path $script:wtDir 'settings.json'
            $script:written = $null; $script:out = [System.Collections.ArrayList]::new()
            Mock Find-WTSettingsPath { $script:caseSettings }; Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}; Mock Confirm-Action { $false }
            Mock Write-SettingsFile { param($Path, $Settings) $script:written = $Settings }
            Mock Write-Host { [void]$script:out.Add("$Object") }
            function script:Write-CaseSettings($PsScheme, $Ubuntu, [string[]]$Schemes = @('Forest', 'Campbell')) {
                $list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = $PsScheme; opacity = 70; padding = '8'
                                             font = [pscustomobject]@{ face = 'Consolas' } })
                if ($Ubuntu) { $list += $Ubuntu }
                $obj = [pscustomobject]@{ schemes = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_; background = '#123456' } })
                                          profiles = [pscustomobject]@{ list = $list } }
                [System.IO.File]::WriteAllText($script:caseSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }
        }
        It 'refuses a profile on a scheme a listed style matches only <How>, and writes nothing' -ForEach @(
            @{ How = 'in case'; Scheme = 'Forest'; Shown = 'Forest'; Ubuntu = ''
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then delete the 'Forest' scheme by hand." }
            @{ How = 'in case, worn by Ubuntu too'; Scheme = 'Forest'; Shown = 'Forest'; Ubuntu = 'Forest'
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for Ubuntu, then delete the 'Forest' scheme by hand." }
            # Shown is the module's own rendering: Windows PowerShell 5.1's \p{Cf} does not match U+00AD
            # (.NET Framework files it under DashPunctuation), so it stays raw there; pwsh 7 shows \xad.
            # settings.json defines Forest and Campbell, not this name, so the line ends at the reset.
            @{ How = 'through a soft hyphen'; Scheme = ('for' + [char]0x00AD + 'est'); Ubuntu = ''
               Shown = (ConvertTo-VisibleText -Text ('for' + [char]0x00AD + 'est') -SingleLine)
               Line = "  The style 'forest' looks like it, but is spelled differently. If tstyles put it there, apply 'forest' with -Target 'PowerShell', then reset that profile." }
        ) {
            $u = $null; if ($Ubuntu) { $u = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = $Ubuntu } }
            script:Write-CaseSettings -PsScheme $Scheme -Ubuntu $u
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Get-ListedStyleName -Name $Scheme | Should -BeExactly 'forest' -Because 'premise: the listing matches this name to the bundled forest'
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            (@([System.IO.Directory]::GetFiles($script:wtDir) | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join '|') | Should -BeExactly 'settings.json'
            $script:out -ccontains "  'PowerShell' carries no TerminalStyles style that reset can recognise -- nothing was changed." | Should -BeTrue
            $script:out -ccontains "  Its colorScheme is '$Shown', which names no style tstyles lists, spelled exactly, case included." | Should -BeTrue
            $script:out -ccontains $Line | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".StartsWith("  The style 'forest' sets that colorScheme", [StringComparison]::Ordinal) }).Count | Should -Be 0
            # No bundled folder is spelled like the colorScheme, case included,
            # though Test-Path would answer yes for 'Forest' on macOS and Windows.
            @($script:out | Where-Object { $_ -ceq "  Your style 'forest' hides the bundled '$Shown': the two names differ only in case." }).Count | Should -Be 0
        }
        # An apply before names compared exactly could leave a profile on a name
        # settings.json does not define, having written the scheme under
        # scheme.json's name. There is then no scheme of that name to delete.
        It 'ends the look-alike line at the reset when settings.json defines no such scheme<Note>' -ForEach @(
            @{ Note = ''; Ubuntu = ''
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', then reset that profile."
               Gone = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then delete the 'FOREST' scheme by hand." }
            @{ Note = ', and asks the same for Ubuntu, on it too'; Ubuntu = 'FOREST'
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then do the same for Ubuntu."
               Gone = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for Ubuntu, then delete the 'FOREST' scheme by hand." }
        ) {
            $u = $null; if ($Ubuntu) { $u = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = $Ubuntu } }
            script:Write-CaseSettings -PsScheme 'FOREST' -Ubuntu $u
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Get-ListedStyleName -Name 'FOREST' | Should -BeExactly 'forest' -Because 'premise: the listing matches this name to the bundled forest'
            Test-WTSchemeDefined -Settings (ConvertFrom-JsoncText $before) -Name 'FOREST' | Should -BeFalse -Because 'premise: settings.json defines Forest and Campbell only'
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            $script:out -ccontains $Line | Should -BeTrue -Because ($script:out -join "`n")
            $script:out -cnotcontains $Gone | Should -BeTrue
            @($script:out | Where-Object { "$_".Contains('by hand') }).Count | Should -Be 0
            @($script:out | Where-Object { $_ -ceq "  Your style 'forest' hides the bundled 'FOREST': the two names differ only in case." }).Count | Should -Be 0
        }
        It 'names Ubuntu, on the scheme only when unfocused, after the look-alike line, and says nothing of deleting the scheme' {
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu ([pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = 'Campbell'
                                                                                    unfocusedAppearance = [pscustomobject]@{ colorScheme = 'Forest' } })
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            $o = @($script:out | ForEach-Object { "$_" })
            $i = [array]::IndexOf($o, "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', then reset that profile.")
            $i | Should -BeGreaterThan -1 -Because ($o -join "`n")
            $o[$i + 1] | Should -BeExactly "  Ubuntu also uses 'Forest' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use."
            $o -cnotcontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for Ubuntu, then delete the 'Forest' scheme by hand." | Should -BeTrue
            $o -cnotcontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then do the same for Ubuntu." | Should -BeTrue
            @($o | Where-Object { $_.Contains('by hand') }).Count | Should -Be 0
            @($o | Where-Object { $_ -ceq "  Your style 'forest' hides the bundled 'Forest': the two names differ only in case." }).Count | Should -Be 0
        }
        It 'leaves a profile with no name out of the -Target advice, and says to name it first' {
            # -Target reaches a profile by its name, or 'defaults'; a profile with no name has neither.
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu ([pscustomobject]@{ guid = '{n}'; colorScheme = 'Forest' })
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            $script:out -ccontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for any profile with no name (name it in settings.json first), then delete the 'Forest' scheme by hand." | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".Contains('(unnamed profile)') }).Count | Should -Be 0
            @($script:out | Where-Object { $_ -ceq "  Your style 'forest' hides the bundled 'Forest': the two names differ only in case." }).Count | Should -Be 0
        }
        # Which wearer is profiles.defaults, and which has no name, is read off
        # the entry (Get-WTSchemeWearer -AsRecord), never off its label: a
        # profile may be named '(unnamed profile)' or 'profiles.defaults'. And
        # the target leaves itself out by reference (-Except), not by a label
        # another wearer can share.
        It 'names a profile called (unnamed profile) under -Target, and asks for one with no name to be named first' {
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu @([pscustomobject]@{ name = '(unnamed profile)'; guid = '{u}'; colorScheme = 'Forest' },
                                                               [pscustomobject]@{ guid = '{n}'; colorScheme = 'Forest' })
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            $script:out -ccontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for (unnamed profile), any profile with no name (name it in settings.json first), then delete the 'Forest' scheme by hand." | Should -BeTrue -Because ($script:out -join "`n")
        }
        It 'names a profile called (unnamed profile) that uses the scheme when unfocused, apart from one with no name' {
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu @(
                [pscustomobject]@{ name = '(unnamed profile)'; guid = '{u}'; unfocusedAppearance = [pscustomobject]@{ colorScheme = 'Forest' } },
                [pscustomobject]@{ guid = '{n}'; unfocusedAppearance = [pscustomobject]@{ colorScheme = 'Forest' } })
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            $script:out -ccontains "  (unnamed profile), a profile with no name also use 'Forest' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." | Should -BeTrue -Because ($script:out -join "`n")
        }
        It 'names a profile called profiles.defaults by its name, never as the defaults block' {
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu ([pscustomobject]@{ name = 'profiles.defaults'; guid = '{d}'; colorScheme = 'Forest' })
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            $script:out -ccontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for profiles.defaults, then delete the 'Forest' scheme by hand." | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".Contains('do the same for defaults') }).Count | Should -Be 0
        }
        It 'leaves the target out of its own list: -Target defaults, beside a profile called profiles.defaults' {
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'Forest'; background = '#123456' })
                profiles = [pscustomobject]@{
                    defaults = [pscustomobject]@{ colorScheme = 'Forest' }
                    list     = @([pscustomobject]@{ name = 'profiles.defaults'; guid = '{d}'; colorScheme = 'Forest' },
                                 [pscustomobject]@{ name = 'PowerShell'; guid = '{p}' })
                }
            }
            [System.IO.File]::WriteAllText($script:caseSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            Reset-StyleDirect -Target 'defaults'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            $script:out -ccontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'defaults', reset that profile, do the same for profiles.defaults, then delete the 'Forest' scheme by hand." | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".Contains('do the same for defaults') }).Count | Should -Be 0
        }
        It 'strips the same profile on forest, the bundled style''s exact name (control)' {
            script:Write-CaseSettings -PsScheme 'forest'
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            $p = @($script:written.profiles.list | Where-Object { $_.name -ceq 'PowerShell' })[0]
            foreach ($f in 'colorScheme', 'opacity', 'padding', 'font') { $p.PSObject.Properties.Match($f).Count | Should -Be 0 }
        }
        It 'resetting a profile on forest leaves <UserCount> Forest and <StyleCount> forest when Ubuntu <Ubuntu>' -ForEach @(
            @{ Ubuntu = 'sets no colorScheme';         Part = @{};                                                                     UserCount = 1; StyleCount = 0 }
            @{ Ubuntu = 'wears Forest';                Part = @{ colorScheme = 'Forest' };                                             UserCount = 1; StyleCount = 0 }
            @{ Ubuntu = 'wears forest as its light';   Part = @{ colorScheme = [pscustomobject]@{ light = 'forest'; dark = 'Campbell' } }; UserCount = 1; StyleCount = 1 }
            @{ Ubuntu = 'wears forest when unfocused'; Part = @{ unfocusedAppearance = [pscustomobject]@{ colorScheme = 'forest' } };   UserCount = 1; StyleCount = 1 }
        ) {
            $u = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}' }
            foreach ($k in @($Part.Keys)) { $u | Add-Member -NotePropertyName $k -NotePropertyValue $Part[$k] }
            script:Write-CaseSettings -PsScheme 'forest' -Ubuntu $u -Schemes @('forest', 'Forest')
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            @($script:written.schemes | Where-Object { [string]$_.name -ceq 'Forest' }).Count | Should -Be $UserCount
            @($script:written.schemes | Where-Object { [string]$_.name -ceq 'forest' }).Count | Should -Be $StyleCount
        }
    }
}

# `tstyles reset` and a background tstyles did not install (audit s03-2).
#
# Reset removed all thirteen $script:TStylesThemeFields whatever their value, so
# a photo or 'desktopWallpaper' the user had set went with the style, with its
# opacity and stretch mode, while the refusal said "your own profile settings
# are left alone". The four background keys now follow the one proof that an
# image is tstyles' (Test-ManagedBackgroundPath), judged on the image the
# profile shows, and one helper says what to do with them, for reset and for
# the delete listing alike.
Describe 'Get-WTResetBackgroundAction' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot; $script:savedModule = $script:TStylesModuleRoot; $script:savedCurrent = $script:TStylesCurrent
            # Path math only: Test-ManagedBackgroundPath measures against these
            # two roots, and nothing here reads or writes under them.
            $script:TStylesModuleRoot = Join-Path $TestDrive 'mod'
            $script:TStylesDataRoot   = Join-Path $TestDrive 'data'
            # Shaped for the engine running the test, as at :417-419, so the
            # ownership check compares roots rather than bailing at "not rooted".
            $script:theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                                 'C:\Users\me\Pictures\wallpaper.png'
                             } else { '/Users/me/Pictures/wallpaper.png' }
            $script:ours = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedData; $script:TStylesModuleRoot = $script:savedModule; $script:TStylesCurrent = $script:savedCurrent
        }

        # <Own> goes on the target's own entry (the PowerShell profile, or the
        # defaults block for 'defaults'), as backgroundImage plus
        # backgroundImageOpacity 0.3, or for 'keys' the opacity alone. <Inh>
        # goes on profiles.defaults with opacity 0.35. 'empty' and 'null' are
        # an own backgroundImage of '' and of JSON null: each shadows the
        # inherited image and shows none, and is not an image tstyles
        # installed, so it stays (KeptEmpty), naming no image.
        It '<Name>' -ForEach @(
            @{ Name = 'keeps an image of the user''s own';                     T = 'PowerShell'; Scheme = 'eva';            Own = 'theirs'; Inh = $null;    Strip = $false; Kept = 'theirs'; KeptEmpty = $false; Clear = $false }
            @{ Name = 'strips an image tstyles installed';                    T = 'PowerShell'; Scheme = 'eva';            Own = 'ours';   Inh = $null;    Strip = $true;  Kept = $null;    KeptEmpty = $false; Clear = $false }
            @{ Name = 'strips companion keys when no image is shown';         T = 'PowerShell'; Scheme = 'eva';            Own = 'keys';   Inh = $null;    Strip = $true;  Kept = $null;    KeptEmpty = $false; Clear = $false }
            @{ Name = 'strips the user''s image a tstyles create preview left'; T = 'PowerShell'; Scheme = 'tstyles create'; Own = 'theirs'; Inh = $null;    Strip = $true;  Kept = $null;    KeptEmpty = $false; Clear = $false }
            @{ Name = 'clears tstyles'' image on defaults off a profile left with none'; T = 'PowerShell'; Scheme = 'eva'; Own = $null;    Inh = 'ours';   Strip = $true;  Kept = $null;    KeptEmpty = $false; Clear = $true }
            @{ Name = 'leaves tstyles'' image on defaults when the profile keeps its own'; T = 'PowerShell'; Scheme = 'eva'; Own = 'theirs'; Inh = 'ours';   Strip = $false; Kept = 'theirs'; KeptEmpty = $false; Clear = $false }
            @{ Name = 'keeps companion keys over the user''s image on defaults, naming it'; T = 'PowerShell'; Scheme = 'eva'; Own = 'keys';   Inh = 'theirs'; Strip = $false; Kept = 'theirs'; KeptEmpty = $false; Clear = $false }
            @{ Name = 'names nothing for a profile holding none of the four'; T = 'PowerShell'; Scheme = 'eva';            Own = $null;    Inh = 'theirs'; Strip = $false; Kept = $null;    KeptEmpty = $false; Clear = $false }
            @{ Name = 'keeps the user''s image on defaults itself';           T = 'defaults';   Scheme = 'eva';            Own = 'theirs'; Inh = $null;    Strip = $false; Kept = 'theirs'; KeptEmpty = $false; Clear = $false }
            @{ Name = 'strips tstyles'' image on defaults itself';            T = 'defaults';   Scheme = 'eva';            Own = 'ours';   Inh = $null;    Strip = $true;  Kept = $null;    KeptEmpty = $false; Clear = $false }
            @{ Name = 'keeps an own empty image over tstyles'' image on defaults, and leaves that one'; T = 'PowerShell'; Scheme = 'eva'; Own = 'empty'; Inh = 'ours';   Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an own empty image over the user''s image on defaults';                    T = 'PowerShell'; Scheme = 'eva'; Own = 'empty'; Inh = 'theirs'; Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an own empty image with nothing on defaults';                              T = 'PowerShell'; Scheme = 'eva'; Own = 'empty'; Inh = $null;    Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an own null image over tstyles'' image on defaults, and leaves that one';  T = 'PowerShell'; Scheme = 'eva'; Own = 'null';  Inh = 'ours';   Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an own null image over the user''s image on defaults';                     T = 'PowerShell'; Scheme = 'eva'; Own = 'null';  Inh = 'theirs'; Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an own null image with nothing on defaults';                               T = 'PowerShell'; Scheme = 'eva'; Own = 'null';  Inh = $null;    Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
            @{ Name = 'keeps an empty image on defaults itself';                                        T = 'defaults';   Scheme = 'eva'; Own = 'empty'; Inh = $null;    Strip = $false; Kept = $null; KeptEmpty = $true; Clear = $false }
        ) {
            $paths = @{ theirs = $script:theirs; ours = $script:ours; empty = ''; null = $null }
            $ps = [ordered]@{ name = 'PowerShell'; guid = '{x}'; colorScheme = $Scheme }
            $dflt = [ordered]@{}
            $ownOn = $ps
            if ($T -ceq 'defaults') { $ownOn = $dflt }
            if ($Own) {
                if ($Own -cne 'keys') { $ownOn.backgroundImage = $paths[$Own] }
                $ownOn.backgroundImageOpacity = 0.3
            }
            if ($Inh) { $dflt.backgroundImage = $paths[$Inh]; $dflt.backgroundImageOpacity = 0.35 }
            $s = ConvertFrom-JsoncText -Json ([ordered]@{ profiles = [ordered]@{ defaults = $dflt; list = @($ps) } } | ConvertTo-Json -Depth 8)
            $ownEntry = (Resolve-WTProfileTarget -Settings $s -TargetName $T).Entry
            if ($Own -ceq 'null') {
                $ownEntry.PSObject.Properties.Match('backgroundImage').Count | Should -Be 1 -Because 'the premise: the key is there, holding null'
                $null -eq $ownEntry.backgroundImage | Should -BeTrue -Because 'the premise: the key is there, holding null'
            }
            $r = Get-WTResetBackgroundAction -Settings $s -ResolvedTarget (Resolve-WTProfileTarget -Settings $s -TargetName $T)
            $r.Strip | Should -Be $Strip
            if ($Kept) { $r.Kept | Should -BeExactly $paths[$Kept] } else { $r.Kept | Should -Be $null }
            $r.KeptEmpty | Should -Be $KeptEmpty
            $r.ClearDefaults | Should -Be $Clear
        }
    }
}

Describe 'Reset-StyleDirect keeps a background tstyles did not install' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot; $script:savedModule = $script:TStylesModuleRoot; $script:savedCurrent = $script:TStylesCurrent
            # The sandbox of Select-StyleThemeFields.Tests.ps1's apply-and-reset
            # Describe: fresh roots under $TestDrive, a style eva there, and the
            # real Write-SettingsFile, so the reset reads what the apply wrote.
            $script:enc = [System.Text.UTF8Encoding]::new($false)
            $script:TStylesModuleRoot = Join-Path $TestDrive ('mod-'  + [guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:TStylesDataRoot -Force | Out-Null
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'

            $script:styleDir = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') 'eva'
            New-Item -ItemType Directory -Path $script:styleDir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'scheme.json'),
                '{"name":"eva","background":"#000000","foreground":"#ffffff"}', $script:enc)
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                '{"colorScheme":"eva","opacity":90,"backgroundImage":"{{BACKGROUND_IMAGE}}","backgroundImageOpacity":0.5,"backgroundImageStretchMode":"uniformToFill"}', $script:enc)

            $script:fakeSettings = Join-Path $script:TStylesDataRoot 'bg-settings.json'

            Mock Find-WTSettingsPath           { $script:fakeSettings }
            Mock Get-TerminalKind              { 'WindowsTerminal' }
            Mock Get-CurrentWTProfileName      { 'PowerShell' }
            Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
            Mock Show-UpdateNoticeIfAvailable  {}
            Mock Get-StyleBundledBackground    { $null }
            $script:out = [System.Collections.ArrayList]::new()
            Mock Write-Host { [void]$script:out.Add("$Object") }
            Mock Confirm-Action { $false }

            $script:theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                                 'C:\Users\me\Pictures\wallpaper.png'
                             } else { '/Users/me/Pictures/wallpaper.png' }
            $script:ours = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'

            # Profile PowerShell carrying -Entry's keys, and a defaults block of
            # -Defaults' when given. Both schemes are defined, so a reset that
            # strips the profile has a scheme to sweep.
            function script:Write-BgFixture {
                param($Entry, $Defaults)
                $ps = [ordered]@{ name = 'PowerShell'; guid = '{x}' }
                foreach ($k in @($Entry.Keys)) { $ps[$k] = $Entry[$k] }
                $profilesBlock = [ordered]@{}
                if ($null -ne $Defaults) { $profilesBlock.defaults = [pscustomobject]$Defaults }
                $profilesBlock.list = @([pscustomobject]$ps)
                $obj = [pscustomobject]@{
                    schemes  = @([pscustomobject]@{ name = 'eva' }, [pscustomobject]@{ name = 'tstyles create' })
                    profiles = [pscustomobject]$profilesBlock
                }
                [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), $script:enc)
            }
            function script:Get-BgSettings {
                ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, $script:enc))
            }
            function script:Get-BgEntry {
                @((script:Get-BgSettings).profiles.list | Where-Object { [string]$_.name -ceq 'PowerShell' })[0]
            }
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedData; $script:TStylesModuleRoot = $script:savedModule; $script:TStylesCurrent = $script:savedCurrent
        }

        It 'keeps <Name>, which tstyles did not install, with its opacity and stretch mode' -ForEach @(
            @{ Name = 'an image of the user''s own'; Keyword = $false }, @{ Name = 'desktopWallpaper'; Keyword = $true }
        ) {
            $image = if ($Keyword) { 'desktopWallpaper' } else { $script:theirs }
            script:Write-BgFixture -Entry ([ordered]@{ backgroundImage = $image; backgroundImageOpacity = 0.3; backgroundImageStretchMode = 'fill' })
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell'
            $e = script:Get-BgEntry
            $e.colorScheme | Should -BeExactly 'eva' -Because 'the premise: the apply styled the profile'
            $e.backgroundImage | Should -BeExactly $image -Because 'the premise: an apply offering no image leaves the user''s'
            $e.backgroundImageOpacity | Should -Be 0.3
            $e.backgroundImageStretchMode | Should -BeExactly 'fill'
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            $e.backgroundImage | Should -BeExactly $image
            $e.backgroundImageOpacity | Should -Be 0.3
            $e.backgroundImageStretchMode | Should -BeExactly 'fill'
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $e.PSObject.Properties.Match('opacity').Count | Should -Be 0 -Because 'the nine other keys go as before'
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq ('  Left its background as it is: the image it shows, ' + $image + ', is not one tstyles installed.') }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." -or $_ -ceq "  Stripped every TerminalStyles field from 'PowerShell'." }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
            Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }

        # These pass before the change too: they guard the strip that stays.
        It 'strips the background when <Name>' -ForEach @(
            @{ Name = 'the image it shows is one tstyles installed';        Scheme = 'eva';            Image = 'ours' }
            @{ Name = 'it shows no image';                                   Scheme = 'eva';            Image = $null }
            @{ Name = 'a tstyles create preview left the user''s image';     Scheme = 'tstyles create'; Image = 'theirs' }
        ) {
            $entry = [ordered]@{ colorScheme = $Scheme; backgroundImageOpacity = 0.3; backgroundImageStretchMode = 'fill' }
            if ($Image) { $entry.backgroundImage = @{ ours = $script:ours; theirs = $script:theirs }[$Image] }
            script:Write-BgFixture -Entry $entry
            Reset-StyleDirect -Target 'PowerShell'
            $e = script:Get-BgEntry
            @($script:TStylesBgFields | Where-Object { $e.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 0
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Get-StyleBundledBackground -Times 0 -Exactly
        }

        It 'leaves the image tstyles put on profiles.defaults, and says nothing of it, when the profile keeps its own' {
            Write-WTDefaultsBackgroundClearedNote
            $note = @($script:out | ForEach-Object { $_ }); $script:out.Clear()
            $note.Count | Should -Be 2 -Because 'control: the printer this compares against'
            script:Write-BgFixture -Entry ([ordered]@{ colorScheme = 'eva'; backgroundImage = $script:theirs; backgroundImageOpacity = 0.3 }) `
                -Defaults ([ordered]@{ backgroundImage = $script:ours; backgroundImageOpacity = 0.35
                                       backgroundImageStretchMode = 'uniformToFill'; backgroundImageAlignment = 'center' })
            Reset-StyleDirect -Target 'PowerShell'
            $s = script:Get-BgSettings
            $s.profiles.defaults.backgroundImage | Should -BeExactly $script:ours
            @($script:TStylesBgFields | Where-Object { $s.profiles.defaults.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 4
            (script:Get-BgEntry).backgroundImage | Should -BeExactly $script:theirs
            (script:Get-BgEntry).PSObject.Properties.Match('colorScheme').Count | Should -Be 0 -Because 'the premise: the reset ran; a refused one passes every other line here'
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
            @($script:out | Where-Object { $note -ccontains $_ }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }

        # An own backgroundImage of '' is not an image tstyles installed, and no
        # style writes one: it is the user's. It hides the image the profile
        # would inherit, so stripping it showed that image again, and with
        # tstyles' image on profiles.defaults behind it, cleared that one off
        # every profile as well.
        It 'keeps an empty backgroundImage of the profile''s own, and the image tstyles put on profiles.defaults behind it' {
            Write-WTDefaultsBackgroundClearedNote
            $note = @($script:out | ForEach-Object { $_ }); $script:out.Clear()
            $note.Count | Should -Be 2 -Because 'control: the printer this compares against'
            script:Write-BgFixture -Entry ([ordered]@{ backgroundImage = ''; backgroundImageOpacity = 0.5 }) `
                -Defaults ([ordered]@{ backgroundImage = $script:ours; backgroundImageOpacity = 0.35 })
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell'
            $e = script:Get-BgEntry
            $e.colorScheme | Should -BeExactly 'eva' -Because 'the premise: the apply styled the profile'
            $e.PSObject.Properties.Match('backgroundImage').Count | Should -Be 1 -Because 'the premise: an apply offering no image leaves it'
            $e.backgroundImage | Should -BeExactly '' -Because 'the premise: an apply offering no image leaves it'
            (script:Get-BgSettings).profiles.defaults.backgroundImage | Should -BeExactly $script:ours -Because 'the premise: the apply left tstyles'' image on profiles.defaults'
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            $e.PSObject.Properties.Match('backgroundImage').Count | Should -Be 1
            $e.backgroundImage | Should -BeExactly ''
            $e.backgroundImageOpacity | Should -Be 0.5
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            (script:Get-BgSettings).profiles.defaults.backgroundImage | Should -BeExactly $script:ours
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq '  Left its background as it is: its backgroundImage is empty, not an image tstyles installed.' }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." -or $_ -ceq "  Stripped every TerminalStyles field from 'PowerShell'." }).Count | Should -Be 0
            @($script:out | Where-Object { $note -ccontains $_ }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
            Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }

        # The converse, and what makes "no style writes one" true: a
        # hand-made theme.json whose backgroundImage is "" names no file, yet
        # the path rule kept it as one. With an image offered, the merge wrote
        # that "" in the image's place, with the style's opacity, hiding the
        # user's image on profiles.defaults, and reset then kept both as the
        # user's. The selection now skips it, and the apply names it.
        It 'writes no empty backgroundImage from theme.json in place of an offered image, names both, and reset keeps none of it' {
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                '{"colorScheme":"eva","backgroundImage":"","backgroundImageOpacity":0.4}', $script:enc)
            $image = Join-Path (Join-Path $TestDrive ('pics-' + [guid]::NewGuid().ToString('n'))) 'mine.png'
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $image))
            [System.IO.File]::WriteAllBytes($image, [byte[]](0x89, 0x50, 0x4E, 0x47))
            script:Write-BgFixture -Entry ([ordered]@{}) -Defaults ([ordered]@{ backgroundImage = $script:theirs; backgroundImageOpacity = 0.35 })
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $true
            $e = script:Get-BgEntry
            $e.colorScheme | Should -BeExactly 'eva' -Because 'the premise: the apply styled the profile'
            (@($script:TStylesBgFields | Where-Object { $e.PSObject.Properties.Match($_).Count -gt 0 }) -join ',') | Should -BeExactly '' -Because 'theme.json''s "" is no image to write'
            (script:Get-BgSettings).profiles.defaults.backgroundImage | Should -BeExactly $script:theirs
            @($script:out | Where-Object { $_ -ceq '  Not applied from theme.json: backgroundImage, which is not a file on this computer.' }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq ('  Background image not applied: ' + $image + " -- the theme.json of 'eva' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it.") }).Count | Should -Be 1
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0 -Because 'the premise: the reset ran'
            (@($script:TStylesBgFields | Where-Object { $e.PSObject.Properties.Match($_).Count -gt 0 }) -join ',') | Should -BeExactly ''
            (script:Get-BgSettings).profiles.defaults.backgroundImage | Should -BeExactly $script:theirs
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." -or $_ -ceq '  Left its background as it is: its backgroundImage is empty, not an image tstyles installed.' }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }

        # What no style writes, the user can still give: a -BackgroundImage of
        # only spaces is an offered image (the merge's $offered refuses only
        # ''), so the placeholder takes it as given. Reset keeps it as the
        # user's, as it keeps a path given that way from outside tstyles'
        # folders, and its line gives a reason that holds whoever wrote the
        # value. It said "which tstyles never writes", which was false here.
        It 'after an apply with a -BackgroundImage of only spaces, reset keeps it and says it is not an image tstyles installed' {
            script:Write-BgFixture -Entry ([ordered]@{})
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage '   ' -BackgroundImageProvided $true
            $e = script:Get-BgEntry
            $e.colorScheme | Should -BeExactly 'eva' -Because 'the premise: the apply styled the profile'
            $e.backgroundImage | Should -BeExactly '   ' -Because 'the premise: the placeholder took the spaces as given'
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0 -Because 'the premise: the reset ran; a refused one leaves the spaces too'
            $e.backgroundImage | Should -BeExactly '   '
            @($script:out | Where-Object { $_ -ceq '  Left its background as it is: its backgroundImage is empty, not an image tstyles installed.' }).Count | Should -Be 1
            @($script:out | Where-Object { $_.Contains('never writes') }).Count | Should -Be 0
            $e.backgroundImageOpacity | Should -Be 0.5
            $e.backgroundImageStretchMode | Should -BeExactly 'uniformToFill'
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." -or $_ -ceq "  Stripped every TerminalStyles field from 'PowerShell'." }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
            Should -Invoke Get-StyleBundledBackground -Times 0 -Exactly -Because 'a provided -BackgroundImage skips the bundled lookup'
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }

        It 'says a profile it refuses was not touched, and promises nothing about the user''s settings' {
            script:Write-BgFixture -Entry ([ordered]@{ colorScheme = 'someone-elses'; backgroundImage = $script:theirs; opacity = 60 })
            $before = [System.IO.File]::ReadAllBytes($script:fakeSettings)
            Reset-StyleDirect -Target 'PowerShell'
            ([System.IO.File]::ReadAllBytes($script:fakeSettings) -join ',') | Should -BeExactly ($before -join ',')
            @($script:out | Where-Object { $_ -ceq '  Reset changes a profile only when its colorScheme shows a style put it there; nothing here was touched.' }).Count | Should -Be 1
            @($script:out | Where-Object { $_.Contains('left alone') }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }

        # Review Focus 2: an image given with -BackgroundImage is the user's own
        # file when it sits outside tstyles' folders, and tstyles' when it sits
        # under them. Nested Join-Path, so Windows gets one kind of separator.
        It 'after an apply with -BackgroundImage outside tstyles'' folders, reset keeps that image' {
            $image = Join-Path (Join-Path $TestDrive ('pics-' + [guid]::NewGuid().ToString('n'))) 'mine.png'
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $image))
            [System.IO.File]::WriteAllBytes($image, [byte[]](0x89, 0x50, 0x4E, 0x47))
            script:Write-BgFixture -Entry ([ordered]@{})
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $true
            (script:Get-BgEntry).backgroundImage | Should -BeExactly $image -Because 'the premise: the apply wrote the image it was given'
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            $e.backgroundImage | Should -BeExactly $image
            $e.backgroundImageOpacity | Should -Be 0.5
            $e.backgroundImageStretchMode | Should -BeExactly 'uniformToFill'
            $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
            @($script:out | Where-Object { $_ -ceq ('  Left its background as it is: the image it shows, ' + $image + ', is not one tstyles installed.') }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
        }

        It 'after an apply with -BackgroundImage under the data root''s cache, reset removes that image' {
            $image = Join-Path (Join-Path (Join-Path $script:TStylesDataRoot 'cache') 'eva') 'background.gif'
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $image))
            [System.IO.File]::WriteAllBytes($image, [byte[]](0x47, 0x49, 0x46))
            script:Write-BgFixture -Entry ([ordered]@{})
            Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $true
            (script:Get-BgEntry).backgroundImage | Should -BeExactly $image -Because 'the premise: the apply wrote the image it was given'
            $script:out.Clear()

            Reset-StyleDirect -Target 'PowerShell'

            $e = script:Get-BgEntry
            foreach ($k in 'backgroundImage', 'backgroundImageOpacity', 'backgroundImageStretchMode', 'colorScheme') {
                $e.PSObject.Properties.Match($k).Count | Should -Be 0 -Because $k
            }
            @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
        }
    }
}
