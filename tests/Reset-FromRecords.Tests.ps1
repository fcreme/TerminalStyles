# Pester 5 tests: what `tstyles reset` believes about a profile, and where it
# learns it. Reset strips a profile only when its colorScheme proves this tool
# styled it; these Describes pin the records that may vouch for a name.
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

Describe 'reset answers from the tool''s own records' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # BOTH halves of the sandbox: the data root and the current-style
            # file are computed at different times, so moving one moves nothing
            # of the other.
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = Join-Path $script:root 'module'
            New-Item -ItemType Directory -Path $script:TStylesModuleRoot -Force | Out-Null
            $script:TStylesCurrent    = Join-Path $script:root 'current-style.ps1'
            $script:fakeSettings      = Join-Path $script:root 'settings.json'
            $script:written           = $null
            $script:out               = [System.Collections.ArrayList]::new()
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-CurrentWTProfileName     { 'PowerShell' }
            Mock Write-SettingsFile           { param($Path, $Settings) $script:written = $Settings }
            Mock Write-Host                   { [void]$script:out.Add("$Object") }
            Mock Confirm-Action               { $false }
            Mock Test-WezTermPerTab           { $false }
            function script:New-RecordStyle([string]$Name, [string]$ColorScheme = $Name) {
                $d = Join-Path (Join-Path $script:root 'styles') $Name
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $ColorScheme + '"}')
                [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"' + $ColorScheme + '"}')
                [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), "# $Name prompt")
                $d
            }
            function script:Write-Settings([object[]]$Profiles, $Defaults, [string[]]$Schemes) {
                $p = [ordered]@{}
                if ($null -ne $Defaults) { $p.defaults = $Defaults }
                $p.list = @($Profiles)
                $obj = [pscustomobject]@{
                    schemes  = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_ } })
                    profiles = [pscustomobject]$p
                }
                [System.IO.File]::WriteAllText($script:fakeSettings,
                    ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }
            function script:Get-Out { $script:out -join "`n" }
            function script:Set-OldRecord([string]$Name, [string]$Terminal = 'WindowsTerminal') {
                # A record as 0.10.0 writes it: no schemeByFolder. An empty
                # -Terminal leaves the key out.
                $record = [ordered]@{ name = $Name; appliedAt = '2026-01-01T00:00:00.0000000+00:00' }
                if ($Terminal) { $record.terminal = $Terminal }
                [System.IO.File]::WriteAllText((Get-CurrentStyleRecordPath),
                    ($record | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
            }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        Describe 'reset takes the record''s word for a profile an older release styled' {
            It 'strips a profile whose colorScheme is the one the recorded style''s theme.json sets' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
                script:Set-OldRecord 'onedark'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
                $p | Should -Not -BeNullOrEmpty
                $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
                $p.PSObject.Properties.Match('opacity').Count     | Should -Be 0
                @($script:written.schemes | Where-Object name -eq 'One Dark').Count | Should -Be 0
            }
            # Scheme names follow one ordinal rule (Test-WTSchemeNameEqual), and
            # Windows Terminal keeps two schemes whose names differ only by a
            # character a culture-aware comparison ignores, so the names the
            # record vouches for are de-duplicated by the same rule.
            It 'vouches for the record''s name and its theme.json''s colorScheme when they differ only by a soft hyphen' {
                $soft = 'for' + [char]0x00AD + 'est'
                @('forest', $soft | Select-Object -Unique).Count | Should -Be 1 -Because 'premise: Select-Object -Unique ignores a soft hyphen'
                script:New-RecordStyle 'forest' $soft | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = $soft }) $null @('forest', $soft)
                script:Set-OldRecord 'forest'
                $settings = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings))
                $names = @(Get-RecordedStyleSchemeName -Settings $settings)
                $names.Count | Should -Be 2
                [string]::Equals($names[0], 'forest', [StringComparison]::Ordinal) | Should -BeTrue
                [string]::Equals($names[1], $soft, [StringComparison]::Ordinal) | Should -BeTrue
            }
            It 'leaves a hand-set scheme alone when this release recorded the style that names it' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
                Set-CurrentStyleRecord -StyleName 'onedark' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                script:Get-Out | Should -Match ([regex]::Escape("The style 'onedark' sets that colorScheme"))
            }
            It 'strips a profile carrying the recorded style''s name after an update removed the style' {
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'halo'; opacity = 80 }) $null @('halo')
                Set-CurrentStyleRecord -StyleName 'halo' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty -Because 'a refused reset writes nothing, and a null profile has no colorScheme either'
                $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
                $p | Should -Not -BeNullOrEmpty
                $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            }
            It 'still resets the record''s name when the recorded style''s theme.json does not parse' {
                $d = script:New-RecordStyle 'halo'
                [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{ broken')
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'halo'; opacity = 80 }) $null @('halo')
                # An old record, so the theme.json IS read: a record this release
                # wrote never opens it, and the test would measure nothing.
                script:Set-OldRecord 'halo'
                { Reset-StyleDirect -Target 'PowerShell' } | Should -Not -Throw
                $script:written | Should -Not -BeNullOrEmpty -Because 'a refused reset writes nothing, and a null profile has no colorScheme either'
                $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
                $p | Should -Not -BeNullOrEmpty
                $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            }
            It 'refuses once the record has moved on, and names the style that sets that colorScheme' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:New-RecordStyle 'plain' | Out-Null
                # Sorts before 'onedark', so the search meets it first and has to skip it.
                $broken = script:New-RecordStyle 'a-broken'
                [System.IO.File]::WriteAllText((Join-Path $broken 'theme.json'), '{ broken')
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
                Set-CurrentStyleRecord -StyleName 'plain' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                # For a scheme you chose, the first line is the whole answer; the
                # fix is only for one the style put there.
                $o = @($script:out | ForEach-Object { "$_" })
                $i = [array]::IndexOf($o, "  The style 'onedark' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile.")
                $i | Should -BeGreaterThan -1 -Because (script:Get-Out)
                ($o[$i..($i + 3)] -join "`n") | Should -BeExactly (@(
                    "  The style 'onedark' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile."
                    "  If the style put it there, set colorScheme in its theme.json, and name in its scheme.json, to 'onedark';"
                    "  apply it with -Target 'PowerShell'; then reset that profile."
                    "  The 'One Dark' scheme it leaves in settings.json is then unused: delete it by hand.") -join "`n")
            }
            It 'names the other profiles on that colorScheme before the scheme is deleted by hand' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:New-RecordStyle 'plain' | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'One Dark'; opacity = 80 },
                                        [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = 'One Dark' }) $null @('One Dark')
                Set-CurrentStyleRecord -StyleName 'plain' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                Should -Invoke Write-SettingsFile -Times 0 -Exactly
                $script:out -ccontains "  Do the same for Ubuntu, then delete the 'One Dark' scheme from settings.json by hand." | Should -BeTrue -Because (script:Get-Out)
                $script:out -ccontains "  The 'One Dark' scheme it leaves in settings.json is then unused: delete it by hand." | Should -BeFalse
            }
            # Windows Terminal reads a colorScheme, a profile's own or its
            # unfocusedAppearance's, as a name or a {light, dark} pair. An apply
            # writes only the first, a name, and reset strips only that, so a
            # profile on the scheme any other way is none to apply and reset: it
            # keeps the scheme in use, and nothing may say to delete it.
            It 'names <Who> as still using the scheme reset leaves, and says nothing of deleting it' -ForEach @(
                @{ Who = 'Ubuntu, on it only when unfocused'; Defaults = $null; Unfocused = $false
                   Extra = @(@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = 'Campbell'; unfocusedAppearance = @{ colorScheme = 'One Dark' } })
                   Line = "  Ubuntu also uses 'One Dark' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." }
                @{ Who = 'Ubuntu, on it only through a light-and-dark pair'; Defaults = $null; Unfocused = $false
                   Extra = @(@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = @{ light = 'One Dark'; dark = 'Campbell' } })
                   Line = "  Ubuntu also uses 'One Dark' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." }
                @{ Who = 'the target itself, on it when unfocused too'; Defaults = $null; Unfocused = $true; Extra = @()
                   Line = "  PowerShell also uses 'One Dark' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." }
                # File order is defaults, the profile with no name, Ubuntu; the one with no name is said last.
                @{ Who = 'profiles.defaults, Ubuntu and a profile with no name'; Unfocused = $false
                   Defaults = @{ unfocusedAppearance = @{ colorScheme = 'One Dark' } }
                   Extra = @(@{ guid = '{n}'; colorScheme = @{ light = 'Campbell'; dark = 'One Dark' } }
                             @{ name = 'Ubuntu'; guid = '{u}'; unfocusedAppearance = @{ colorScheme = 'One Dark' } })
                   Line = "  profiles.defaults, Ubuntu, a profile with no name also use 'One Dark' through a light-and-dark pair or unfocusedAppearance, which reset leaves alone, so the scheme stays in use." }
            ) {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:New-RecordStyle 'plain' | Out-Null
                $ps = [ordered]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'One Dark'; opacity = 80 }
                if ($Unfocused) { $ps.unfocusedAppearance = @{ colorScheme = 'One Dark' } }
                script:Write-Settings (@([pscustomobject]$ps) + @($Extra | ForEach-Object { [pscustomobject]$_ })) $Defaults @('One Dark')
                Set-CurrentStyleRecord -StyleName 'plain' -Kind 'WindowsTerminal'
                $before = [System.IO.File]::ReadAllText($script:fakeSettings)
                Reset-StyleDirect -Target 'PowerShell'
                Should -Invoke Write-SettingsFile -Times 0 -Exactly
                [System.IO.File]::ReadAllText($script:fakeSettings) | Should -BeExactly $before
                $o = @($script:out | ForEach-Object { "$_" })
                $i = [array]::IndexOf($o, "  apply it with -Target 'PowerShell'; then reset that profile.")
                $i | Should -BeGreaterThan -1 -Because (script:Get-Out)
                # The way out, then this line, with nothing between: no do-the-same and no delete.
                $o[$i + 1] | Should -BeExactly $Line -Because (script:Get-Out)
                $o -ccontains $Line | Should -BeTrue
                $o -cnotcontains "  The 'One Dark' scheme it leaves in settings.json is then unused: delete it by hand." | Should -BeTrue
                $o -cnotcontains "  Do the same for Ubuntu, then delete the 'One Dark' scheme from settings.json by hand." | Should -BeTrue
                $o -cnotcontains "  Do the same for Ubuntu." | Should -BeTrue
                @($o | Where-Object { $_.StartsWith('  Do the same for', [StringComparison]::Ordinal) }).Count | Should -Be 0
                @($o | Where-Object { $_.Contains('by hand') }).Count | Should -Be 0
            }
            It 'still refuses a scheme nothing vouches for, and names no style' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'Campbell'; opacity = 80 }) $null @()
                Set-CurrentStyleRecord -StyleName 'onedark' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                script:Get-Out | Should -Not -Match 'The style '''
            }
            # A profile set up by hand with a scheme that `mine`'s theme.json also
            # names. Nothing here proves that `mine` put it there.
            It 'leaves a hand-set profile alone when the older release''s record <Case>' -ForEach @(
                @{ Case = 'is from another terminal'; Terminal = 'VSCode'; Schemes = @('One Half Dark') }
                @{ Case = 'names no terminal'; Terminal = ''; Schemes = @('One Half Dark') }
                @{ Case = 'is sound but settings.json defines no such scheme'; Terminal = 'WindowsTerminal'; Schemes = @('Other') }
            ) {
                script:New-RecordStyle 'mine' 'One Half Dark' | Out-Null
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'
                    colorScheme = 'One Half Dark'; opacity = 80; padding = '4'; font = @{ face = 'Consolas' } }) $null $Schemes
                script:Set-OldRecord 'mine' $Terminal
                (Get-CurrentStyleRecord).name | Should -Be 'mine' -Because 'otherwise there is no record to distrust'
                $before = [System.IO.File]::ReadAllText($script:fakeSettings)
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                [System.IO.File]::ReadAllText($script:fakeSettings) | Should -BeExactly $before
                script:Get-Out | Should -Match "Nothing was changed: 'PowerShell' has colorScheme 'One Half Dark'"
            }
            # The state of 'is sound but settings.json defines no such scheme':
            # One Half Dark is built into Windows Terminal and settings.json does
            # not define it, so the way out leaves no scheme there to delete.
            It 'says nothing of deleting a scheme settings.json does not define<Note>' -ForEach @(
                @{ Note = ''; Ubuntu = $false }
                @{ Note = ', and asks the same for Ubuntu, on it too'; Ubuntu = $true }
            ) {
                script:New-RecordStyle 'mine' 'One Half Dark' | Out-Null
                $list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'
                    colorScheme = 'One Half Dark'; opacity = 80; padding = '4'; font = @{ face = 'Consolas' } })
                if ($Ubuntu) { $list += [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = 'One Half Dark' } }
                script:Write-Settings $list $null @('Other')
                script:Set-OldRecord 'mine' 'WindowsTerminal'
                $before = [System.IO.File]::ReadAllText($script:fakeSettings)
                Reset-StyleDirect -Target 'PowerShell'
                Should -Invoke Write-SettingsFile -Times 0 -Exactly
                [System.IO.File]::ReadAllText($script:fakeSettings) | Should -BeExactly $before
                $o = @($script:out | ForEach-Object { "$_" })
                $o -ccontains "  apply it with -Target 'PowerShell'; then reset that profile." | Should -BeTrue -Because (script:Get-Out)
                $o -cnotcontains "  The 'One Half Dark' scheme it leaves in settings.json is then unused: delete it by hand." | Should -BeTrue -Because (script:Get-Out)
                $o -cnotcontains "  Do the same for Ubuntu, then delete the 'One Half Dark' scheme from settings.json by hand." | Should -BeTrue -Because (script:Get-Out)
                @($o | Where-Object { $_.Contains('by hand') }).Count | Should -Be 0
                if ($Ubuntu) {
                    $o -ccontains "  Do the same for Ubuntu." | Should -BeTrue
                } else {
                    @($o | Where-Object { $_.StartsWith('  Do the same for', [StringComparison]::Ordinal) }).Count | Should -Be 0
                }
            }
            It 'takes a caller''s scheme name only when settings.json defines that scheme' {
                $ps = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Half Dark'; opacity = 80 }
                script:Write-Settings @($ps) $null @('Other')
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'mine' -KnownSchemeName 'One Half Dark'
                $script:written | Should -BeNullOrEmpty
                script:Write-Settings @($ps) $null @('One Half Dark')
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'mine' -KnownSchemeName 'One Half Dark'
                $script:written | Should -Not -BeNullOrEmpty -Because 'the name is the caller''s to give once the scheme is there'
            }
            It 'leaves the apply side''s marker on folder names, whatever the record says' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                script:Set-OldRecord 'onedark'
                Test-TerminalStylesSchemeName -Name 'One Dark' | Should -BeFalse
            }
            Context 'a folder Forest hides the bundled forest' {
                BeforeEach {
                    $b = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') 'forest'; New-Item -ItemType Directory -Path $b -Force | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $b 'scheme.json'), '{"name":"forest"}')
                    [System.IO.File]::WriteAllText((Join-Path $b 'theme.json'), '{"colorScheme":"forest"}')
                    script:New-RecordStyle 'Forest' | Out-Null
                    script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'forest'; opacity = 80 }) $null @('forest', 'Forest')
                }
                It 'refuses a profile on forest with no record, and says Forest hides it' {
                    (@(Get-AvailableStyles | ForEach-Object { $_.Name }) -join '|') | Should -BeExactly 'Forest' -Because 'premise: the listing ignores case'
                    Reset-StyleDirect -Target 'PowerShell'
                    Should -Invoke Write-SettingsFile -Times 0 -Exactly
                    @($script:out | Where-Object { $_ -ceq "  Your style 'Forest' hides the bundled 'forest': the two names differ only in case." }).Count | Should -Be 1 -Because (script:Get-Out)
                    $script:out -ccontains "  The style 'Forest' differs from it only in case. If tstyles put it there, apply 'Forest' with -Target 'PowerShell', reset that profile, then delete the 'forest' scheme by hand." | Should -BeTrue
                }
                # Forest still hides the bundled forest, but no bundled folder is
                # spelled FOREST, case included: Test-Path would answer yes for it
                # on macOS and Windows, and the line would name a bundled 'FOREST'.
                It 'refuses a profile on FOREST with no record, and names no bundled style it hides' {
                    script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'FOREST'; opacity = 80 }) $null @('forest', 'Forest')
                    Reset-StyleDirect -Target 'PowerShell'
                    Should -Invoke Write-SettingsFile -Times 0 -Exactly
                    $script:out -ccontains "  The style 'Forest' differs from it only in case. If tstyles put it there, apply 'Forest' with -Target 'PowerShell', then reset that profile." | Should -BeTrue -Because (script:Get-Out)
                    @($script:out | Where-Object { $_ -ceq "  Your style 'Forest' hides the bundled 'FOREST': the two names differ only in case." }).Count | Should -Be 0
                }
                It 'resets it when forest was applied last, and keeps the scheme Forest' {
                    Set-CurrentStyleRecord -StyleName 'forest' -Kind 'WindowsTerminal'
                    Reset-StyleDirect -Target 'PowerShell'
                    Should -Invoke Write-SettingsFile -Times 1 -Exactly
                    (@($script:written.schemes | ForEach-Object { [string]$_.name }) -join '|') | Should -BeExactly 'Forest'
                }
            }
        }

        Describe 'reset takes the prompt and the record only when they are its own' {
            BeforeEach {
                script:New-RecordStyle 'eva'  | Out-Null
                script:New-RecordStyle 'rain' | Out-Null
                [System.IO.File]::WriteAllText($script:TStylesCurrent, '# eva prompt')
                $script:pwshProfile   = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'eva' }
                $script:ubuntuProfile = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; source = 'Windows.Terminal.Wsl'; colorScheme = 'rain' }
                script:Write-Settings @($script:pwshProfile, $script:ubuntuProfile) $null @('eva', 'rain')
            }
            It 'keeps the PowerShell prompt when it resets a profile that does not run PowerShell' {
                Reset-StyleDirect -Target 'Ubuntu'
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
                script:Get-Out | Should -Match ([regex]::Escape("The PowerShell prompt stays: 'PowerShell'"))
                script:Get-Out | Should -Not -Match 'restore your default prompt'
            }
            It 'removes the prompt once no styled profile runs PowerShell' {
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
                script:Get-Out | Should -Match 'Open a new tab to restore your default prompt'
            }
            It 'keeps the prompt while profiles.defaults carries a style' {
                $ps = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'rain' }
                script:Write-Settings @($ps) @{ colorScheme = 'eva' } @('eva', 'rain')
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
                script:Get-Out | Should -Match 'The PowerShell prompt stays: ''profiles\.defaults'''
            }
            It 'says nothing about a prompt when none is loaded' {
                Remove-Item -LiteralPath $script:TStylesCurrent -Force
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                script:Get-Out | Should -Not -Match 'restore your default prompt'
                script:Get-Out | Should -Not -Match 'prompt stays'
            }
            It 'says so when the prompt cannot be removed' {
                Mock Remove-Item {}
                Mock Remove-Item { throw 'access denied' } -ParameterFilter { $LiteralPath -eq $script:TStylesCurrent }
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                script:Get-Out | Should -Match 'current-style\.ps1 could not be removed: access denied'
                script:Get-Out | Should -Match 'New PowerShell tabs still load'
                script:Get-Out | Should -Not -Match 'Open a new tab to restore'
            }
            It 'leaves the prompt, and every word about it, to a delete' {
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'eva'
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
                script:Get-Out | Should -Match "Reset 'PowerShell'"
                script:Get-Out | Should -Not -Match 'prompt'
            }
            It 'keeps the record when another profile still wears its style' {
                $script:ubuntuProfile.colorScheme = 'eva'
                script:Write-Settings @($script:pwshProfile, $script:ubuntuProfile) $null @('eva')
                Set-CurrentStyleRecord -StyleName 'eva' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'Ubuntu'
                $script:written | Should -Not -BeNullOrEmpty
                (Get-CurrentStyleRecord).name | Should -Be 'eva'
            }
            It 'keeps the record when it names a different style' {
                Set-CurrentStyleRecord -StyleName 'eva' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'Ubuntu'
                $script:written | Should -Not -BeNullOrEmpty
                (Get-CurrentStyleRecord).name | Should -Be 'eva'
            }
            It 'clears the record when it names the stripped style and nothing else wears it' {
                Set-CurrentStyleRecord -StyleName 'rain' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'Ubuntu'
                $script:written | Should -Not -BeNullOrEmpty
                Get-CurrentStyleRecord | Should -BeNullOrEmpty
            }
            It 'leaves tstyles current naming the style PowerShell wears after Ubuntu is reset' {
                Set-CurrentStyleRecord -StyleName 'rain' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'Ubuntu'
                $script:written | Should -Not -BeNullOrEmpty
                Get-CurrentStyleName | Should -Be 'eva'
            }
            It 'clears the record of a copy whose theme.json still names the original''s colorScheme' {
                # A copy of eva with only its colours changed: the apply writes
                # 'eva' and records 'mine'.
                $d = script:New-RecordStyle 'mine'
                [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"eva"}')
                [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), '# eva prompt')
                script:Write-Settings @($script:pwshProfile) $null @('eva')
                Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WindowsTerminal'
                Get-CurrentStyleName | Should -Be 'mine' -Because 'otherwise the record is not what this measures'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                Get-CurrentStyleRecord | Should -BeNullOrEmpty
                Get-CurrentStyleName   | Should -BeNullOrEmpty
            }
            It 'clears an older release''s record when nothing else wears the scheme its theme.json sets' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                $ps = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark' }
                script:Write-Settings @($ps) $null @('One Dark')
                script:Set-OldRecord 'onedark'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                Get-CurrentStyleRecord | Should -BeNullOrEmpty
            }
            It 'reads a legacy flat-array settings.json' {
                [System.IO.File]::WriteAllText($script:fakeSettings,
                    '{"schemes":[{"name":"eva"}],"profiles":[{"name":"PowerShell","guid":"{p}","commandline":"pwsh.exe","colorScheme":"eva"}]}',
                    [System.Text.UTF8Encoding]::new($false))
                Set-CurrentStyleRecord -StyleName 'eva' -Kind 'WindowsTerminal'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
                Get-CurrentStyleRecord | Should -BeNullOrEmpty
            }
            It 'skips a null in profiles.list' {
                [System.IO.File]::WriteAllText($script:fakeSettings,
                    '{"schemes":[{"name":"eva"},{"name":"rain"}],"profiles":{"list":[null,{"name":"PowerShell","guid":"{p}","commandline":"pwsh.exe","colorScheme":"eva"},{"name":"Ubuntu","guid":"{u}","source":"Windows.Terminal.Wsl","colorScheme":"rain"}]}}',
                    [System.Text.UTF8Encoding]::new($false))
                { Reset-StyleDirect -Target 'Ubuntu' } | Should -Not -Throw
                $script:written | Should -Not -BeNullOrEmpty
                Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
            }
            It 'keeps the record that vouches for a scheme another holder still wears, so the command it points at works' {
                script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
                $ps = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark' }
                script:Write-Settings @($ps) @{ colorScheme = 'One Dark'; opacity = 80 } @('One Dark')
                script:Set-OldRecord 'onedark'
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -Not -BeNullOrEmpty
                script:Get-Out | Should -Match 'tstyles reset -Target defaults'
                (Get-CurrentStyleRecord).name | Should -Be 'onedark'
                $script:written = $null
                Reset-StyleDirect -Target 'defaults'
                $script:written | Should -Not -BeNullOrEmpty
                $script:written.profiles.PSObject.Properties.Match('defaults').Count | Should -Be 1
                $script:written.profiles.defaults.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            }
        }

        Describe 'reset finds a style inherited from profiles.defaults' {
            BeforeEach {
                script:New-RecordStyle 'eva' | Out-Null
            }
            It 'points at -Target defaults when the profile takes its style from profiles.defaults' {
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; opacity = 60 }) @{ colorScheme = 'eva'; opacity = 80 } @('eva')
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                Test-Path -LiteralPath "$script:fakeSettings.bak" | Should -BeFalse -Because 'a reset that writes nothing must not spend the undo'
                script:Get-Out | Should -Match "takes its style from profiles\.defaults, which sets colorScheme 'eva'"
                script:Get-Out | Should -Match 'tstyles reset -Target defaults'
                script:Get-Out | Should -Not -Match 'carries no TerminalStyles style'
            }
            It 'adds the defaults pointer when the profile''s own colorScheme is not ours' {
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'Campbell' }) @{ colorScheme = 'eva'; opacity = 80 } @('eva')
                Reset-StyleDirect -Target 'PowerShell'
                $script:written | Should -BeNullOrEmpty
                script:Get-Out | Should -Match 'carries no TerminalStyles style'
                script:Get-Out | Should -Match 'tstyles reset -Target defaults'
            }
            It 'gives no pointer when profiles.defaults carries no style' {
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe' }) @{ opacity = 80 } @()
                Reset-StyleDirect -Target 'PowerShell'
                script:Get-Out | Should -Match 'carries no TerminalStyles style'
                script:Get-Out | Should -Not -Match 'reset -Target defaults'
            }
            It 'prints no command that would refuse when nothing outlasting this call vouches for the name' {
                # 'halo' is vouched for by the caller's known names only, and a
                # delete's known names are gone by the next command.
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe' }) @{ colorScheme = 'halo' } @('halo')
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'halo'
                $script:written | Should -BeNullOrEmpty
                script:Get-Out | Should -Match "takes its style from profiles\.defaults, which sets colorScheme 'halo'"
                script:Get-Out | Should -Match 'remove colorScheme, and anything else the style set, from profiles\.defaults in settings\.json by hand'
                script:Get-Out | Should -Not -Match 'tstyles reset -Target defaults'
            }
            It 'does the same on the refusal path' {
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'Campbell' }) @{ colorScheme = 'halo' } @('halo')
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName 'halo'
                $script:written | Should -BeNullOrEmpty
                script:Get-Out | Should -Match 'carries no TerminalStyles style'
                script:Get-Out | Should -Match 'remove colorScheme, and anything else the style set, from profiles\.defaults in settings\.json by hand'
                script:Get-Out | Should -Not -Match 'tstyles reset -Target defaults'
            }
            It 'shows the inherited scheme name without its control characters' {
                $esc = [string][char]27
                $name = "halo${esc}[31m"
                script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe' }) @{ colorScheme = $name } @($name)
                Reset-StyleDirect -Target 'PowerShell' -KnownStyleName $name
                script:Get-Out | Should -Match 'takes its style from profiles\.defaults'
                (script:Get-Out).Contains($esc) | Should -BeFalse
            }
        }
    }
}
