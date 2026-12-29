# Pester 5 tests for Write-WTDefaultsBackgroundClearedNote, the one printer for
# the clear of the background image tstyles put on profiles.defaults. A style
# that writes no image of its own, applied to a profile showing an image tstyles
# installed, takes the inherited one off profiles.defaults too, or the profile
# would go on showing it; every profile inheriting it loses it. Reset said so,
# and no apply did. These tests drive `tstyles <name>` (Apply-StyleDirect) and
# the picker's Enter (Complete-PickerSettingsCommit, then
# Write-PickerCommitSettingsNote): each says it exactly when its merge cleared
# that image, and never where profiles.defaults was left alone.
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

Describe 'Write-WTDefaultsBackgroundClearedNote' {
    InModuleScope TerminalStyles {
        It 'prints its two lines in DarkGray' {
            $r = @(Write-WTDefaultsBackgroundClearedNote 6>&1)
            (@($r | ForEach-Object { "$_" }) -join "`n") | Should -BeExactly (
                "  A background image tstyles put on profiles.defaults was cleared too, or this profile would`n" +
                '  now show it -- every profile inheriting it loses the image.')
            (@($r | ForEach-Object { [string]$_.MessageData.ForegroundColor }) -join ',') | Should -BeExactly 'DarkGray,DarkGray'
        }
    }
}

Describe 'Apply-StyleDirect says when it cleared the image tstyles put on profiles.defaults' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # All three roots under a sandbox of this test's own, and put back
            # after it: the styles below are built in the module root's styles/,
            # which must not be the repository's.
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedData    = $script:TStylesDataRoot
            $script:savedCurrent = $script:TStylesCurrent
            $script:enc = [System.Text.UTF8Encoding]::new($false)
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = Join-Path $sand 'mod'
            $script:TStylesDataRoot   = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $script:fakeSettings      = Join-Path $script:TStylesDataRoot 'settings.json'

            # The placeholder theme every bundled style declares.
            $themeBody = @'
{
  "colorScheme": "%NAME%",
  "backgroundImage": "{{BACKGROUND_IMAGE}}",
  "backgroundImageOpacity": 0.45,
  "backgroundImageStretchMode": "uniformToFill",
  "backgroundImageAlignment": "center"
}
'@
            # Every image Get-StyleBundledBackground can answer is here: a
            # background.gif in the folder, or for nobg a DATED negative-cache
            # marker (an empty one reads as expired), so nothing is fetched.
            # Not $style: BeforeEach runs in the It's scope, where the rows'
            # Style is a variable, and names ignore case.
            foreach ($built in @(
                @{ Name = 'nobg';   Theme = ($themeBody -replace '%NAME%', 'nobg');   Gif = $false }
                @{ Name = 'withbg'; Theme = ($themeBody -replace '%NAME%', 'withbg'); Gif = $true }
                @{ Name = 'quiet';  Theme = '{"colorScheme":"quiet"}';                Gif = $true }
            )) {
                $dir = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') $built.Name
                [void][System.IO.Directory]::CreateDirectory($dir)
                [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), ('{"name":"' + $built.Name + '"}'), $script:enc)
                [System.IO.File]::WriteAllText((Join-Path $dir 'theme.json'), $built.Theme, $script:enc)
                if ($built.Gif) {
                    [System.IO.File]::WriteAllText((Join-Path $dir 'background.gif'), 'GIFDATA', $script:enc)
                } else {
                    $mk = Get-StyleCacheDir -StyleName $built.Name
                    New-Item -ItemType Directory -Path $mk -Force | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $mk '.no-background'),
                        ([pscustomobject]@{ schemaVersion = 1; kind = 'absent'; at = [datetime]::UtcNow.ToString('o') } | ConvertTo-Json -Compress), $script:enc)
                }
            }

            # Path math only: Test-ManagedBackgroundPath asks where a path is,
            # not whether the file exists. Shaped for the engine running the
            # test, so the check compares real roots. NOT $IsWindows, which is
            # $null on 5.1.
            $script:ours = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'
            $script:theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                                 'C:\Users\me\Pictures\wallpaper.png'
                             } else { '/Users/me/Pictures/wallpaper.png' }
            $script:paths = @{ ours = $script:ours; theirs = $script:theirs }

            # Profile PowerShell, with no commandline, so the prompt step is not
            # reached; -Entry's keys on it, and -Defaults as profiles.defaults.
            function script:Write-Fixture {
                param([hashtable]$Entry = @{}, [hashtable]$Defaults = @{})
                $ps = [ordered]@{ name = 'PowerShell'; guid = '{x}' }
                foreach ($k in $Entry.Keys) { $ps[$k] = $Entry[$k] }
                $s = [ordered]@{ schemes = @(); profiles = [ordered]@{ defaults = $Defaults; list = @($ps) } }
                [System.IO.File]::WriteAllText($script:fakeSettings, ($s | ConvertTo-Json -Depth 10), $script:enc)
            }
            function script:Read-Fixture {
                ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, $script:enc))
            }

            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Confirm-Action               { $false }

            $script:note = @(Write-WTDefaultsBackgroundClearedNote 6>&1 | ForEach-Object { "$_" })
        }
        AfterEach {
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'says once, after "Style applied", that it cleared the image tstyles put on profiles.defaults' {
            $script:note.Count | Should -Be 2 -Because 'control: the printer this compares against'
            script:Write-Fixture -Defaults @{ backgroundImage = $script:ours; backgroundImageOpacity = 0.35
                                              backgroundImageStretchMode = 'uniformToFill'; backgroundImageAlignment = 'center' }
            $lines = @(Apply-StyleDirect -StyleName 'nobg' -Target 'PowerShell' 6>&1 | ForEach-Object { "$_" })
            $s = script:Read-Fixture
            @($s.profiles.list)[0].colorScheme | Should -BeExactly 'nobg'
            @($script:TStylesBgFields | Where-Object { $s.profiles.defaults.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 0
            (@($lines | Where-Object { $script:note -ccontains $_ }) -join "`n") | Should -BeExactly ($script:note -join "`n")
            $applied = [array]::IndexOf($lines, '  Style applied: ')
            $applied | Should -BeGreaterOrEqual 0
            [array]::IndexOf($lines, $script:note[0]) | Should -BeGreaterThan $applied
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Get-TerminalKind -Times 1 -Exactly
            Should -Invoke Show-UpdateNoticeIfAvailable -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }

        It 'says nothing of profiles.defaults when <Name>' -ForEach @(
            @{ Name = 'the image on it is the user''s';       Style = 'nobg';   T = 'PowerShell'; Own = $null;    Inh = 'theirs'; Left = 'theirs' }
            @{ Name = 'the style writes its own image';       Style = 'withbg'; T = 'PowerShell'; Own = $null;    Inh = 'ours';   Left = 'ours' }
            @{ Name = 'it is the target';                     Style = 'nobg';   T = 'defaults';   Own = $null;    Inh = 'ours';   Left = $null }
            @{ Name = 'the profile keeps its own image (C3)'; Style = 'quiet';  T = 'PowerShell'; Own = 'theirs'; Inh = 'ours';   Left = 'ours' }
        ) {
            $entry = @{}; if ($Own) { $entry.backgroundImage = $script:paths[$Own] }
            script:Write-Fixture -Entry $entry -Defaults @{ backgroundImage = $script:paths[$Inh]; backgroundImageOpacity = 0.35 }
            $lines = @(Apply-StyleDirect -StyleName $Style -Target $T 6>&1 | ForEach-Object { "$_" })
            $s = script:Read-Fixture
            $styled = if ($T -ceq 'defaults') { $s.profiles.defaults } else { @($s.profiles.list)[0] }
            $styled.colorScheme | Should -BeExactly $Style -Because 'the premise: the file was written'
            $lines -ccontains '  Style applied: ' | Should -BeTrue
            if ($Left) { $s.profiles.defaults.backgroundImage | Should -BeExactly $script:paths[$Left] }
            else { $s.profiles.defaults.PSObject.Properties.Match('backgroundImage').Count | Should -Be 0 }
            if ($Own) { @($s.profiles.list)[0].backgroundImage | Should -BeExactly $script:paths[$Own] }
            @($lines | Where-Object { $script:note -ccontains $_ }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }
    }
}

Describe 'the picker''s Enter says when it cleared the image tstyles put on profiles.defaults' {
    # The picker body cannot be driven by a test, so this drives the two
    # functions it calls at Enter: the commit, whose merge fills the report,
    # and the printer that says what the report holds.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot    = $script:TStylesDataRoot
            $script:savedCurrent = $script:TStylesCurrent
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:TStylesCurrent = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $script:enc = [System.Text.UTF8Encoding]::new($false)
            $script:p = Join-Path $sand 'settings.json'

            # Under the data root's styles/, where Get-AvailableStyles looks: the
            # merge writes nothing unless the colorScheme names a listed style.
            $script:nobg = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'nobg'
            [void][System.IO.Directory]::CreateDirectory($script:nobg)
            [System.IO.File]::WriteAllText((Join-Path $script:nobg 'scheme.json'), '{"name":"nobg","background":"#101010","foreground":"#f0f0f0"}', $script:enc)
            [System.IO.File]::WriteAllText((Join-Path $script:nobg 'theme.json'), '{"colorScheme":"nobg","opacity":85}', $script:enc)

            # Path math only, as above: an image under the data root's cache is
            # tstyles'.
            $theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                          'C:\Users\me\Pictures\wallpaper.png'
                      } else { '/Users/me/Pictures/wallpaper.png' }
            $script:paths = @{ ours = Join-Path $script:TStylesDataRoot 'cache/eva/background.gif'; theirs = $theirs }

            Mock Get-StyleBundledBackground { $null }
            Mock Confirm-Action             { $false }

            $script:note = @(Write-WTDefaultsBackgroundClearedNote 6>&1 | ForEach-Object { "$_" })
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedRoot
            $script:TStylesCurrent  = $script:savedCurrent
        }

        It '<Name>' -ForEach @(
            @{ Name = 'says once that Enter cleared the image tstyles put on profiles.defaults'; Inh = 'ours';   Cleared = $true }
            @{ Name = 'says nothing of profiles.defaults when the image there is the user''s';  Inh = 'theirs'; Cleared = $false }
        ) {
            [System.IO.File]::WriteAllText($script:p, ([pscustomobject]@{ schemes = @(); profiles = [pscustomobject]@{
                defaults = [pscustomobject]@{ backgroundImage = $script:paths[$Inh]; backgroundImageOpacity = 0.35 }
                list     = @([pscustomobject]@{ guid = '{a}'; name = 'PowerShell' }) } } | ConvertTo-Json -Depth 10), $script:enc)
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $c = Complete-PickerSettingsCommit -Session $s -BeforeChange { param($From, $Report) } -StyleDir $script:nobg `
                     -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $c.Status | Should -BeExactly 'done'
            [bool]$c.Report.DefaultsBackgroundCleared | Should -Be $Cleared
            $d = (ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p, $script:enc))).profiles.defaults
            $d.PSObject.Properties.Match('backgroundImage').Count | Should -Be ([int](-not $Cleared))
            $lines = @(Write-PickerCommitSettingsNote -StyleName 'nobg' -Payload (Get-StyleSettingsPayload -StyleDir $script:nobg) `
                           -Report $c.Report 6>&1 | ForEach-Object { "$_" })
            (@($lines | Where-Object { $script:note -ccontains $_ }) -join "`n") | Should -BeExactly (@($script:note | Where-Object { $Cleared }) -join "`n")
            if ($Cleared) { $lines[-1] | Should -BeExactly '' -Because 'the closing blank line covers the note' }
            Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly -Because 'the merge runs once per commit'
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }
    }
}
