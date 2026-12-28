# Pester 5 tests for lib/previewsession.ps1: a whole-file preview recorded on
# disk, so a closed picker's preview is put back by the next command, and a
# change made while the picker is open is never written over.
#
# The Windows Terminal picker, the tuner and the WezTerm picker kept their only
# undo in memory and wrote every preview, and Esc, without looking at the file.
# A closed tab left a preview nothing named, and the next command's rolling .bak
# copied it over the only copy of the user's file.
#
# Every fixture lives in $TestDrive; the data root is pointed there too.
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

Describe 'a Windows Terminal preview session' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:enc = [System.Text.UTF8Encoding]::new($false)
            $script:p = Join-Path $sand 'settings.json'
            $script:original = @(
                '{'
                '  // mine'
                '  "profiles": { "list": [ { "guid": "{a}", "name": "PowerShell", "colorScheme": "Campbell", "font": { "face": "Consolas", "size": 11 } } ] },'
                '  "schemes": [ { "name": "Campbell", "background": "#0C0C0C" } ]'
                '}'
            ) -join "`n"
            [System.IO.File]::WriteAllText($script:p, $script:original, $script:enc)

            foreach ($n in 'probe', 'probe2') {
                # Under the data root's styles/, where Get-AvailableStyles looks:
                # the merge writes nothing unless the colorScheme names an
                # installed style, which is how reset finds the profile again.
                $d = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $n
                [void][System.IO.Directory]::CreateDirectory($d)
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), ('{"name":"' + $n + '","background":"#101010","foreground":"#f0f0f0"}'), $script:enc)
                [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), ('{"colorScheme":"' + $n + '","opacity":85,"font":{"face":"Menlo"}}'), $script:enc)
                Set-Variable -Scope Script -Name $n -Value $d
            }
            Mock Get-StyleBundledBackground { $null }
            $script:previewOf = {
                param($Base, $Dir)
                Get-StylePreviewJson -OriginalJson $Base -StyleDir $Dir -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            }
            $script:paths = Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $script:p
            $script:outsideEdit = {
                $o = [System.IO.File]::ReadAllText($script:p) | ConvertFrom-Json
                $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
                $o.profiles.list = @($o.profiles.list) + [pscustomobject]@{ guid = '{b}'; name = 'Added-By-WT-Settings-UI' }
                $ps = $o.profiles.list[0]
                $rev = [ordered]@{}
                $names = @($ps.PSObject.Properties | ForEach-Object { $_.Name })
                [array]::Reverse($names)
                foreach ($n in $names) { $rev[$n] = $ps.$n }
                $o.profiles.list[0] = [pscustomobject]$rev
                [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            }
            $script:read = { [System.IO.File]::ReadAllText($script:p) | ConvertFrom-Json }
            $script:ps = { param($o) @($o.profiles.list | Where-Object { $_.name -eq 'PowerShell' })[0] }
        }
        AfterEach { $script:TStylesDataRoot = $script:savedRoot }

        It 'records the preview and keeps a copy of the file before it writes the preview' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $preview = & $script:previewOf $s.OriginalText $script:probe
            $script:seen = $null
            Mock Write-SettingsAtomic { [System.IO.File]::WriteAllText($Path, $Json, [System.Text.UTF8Encoding]::new($false)) }
            Mock Write-SettingsAtomic {
                $script:seen = @{ Exists = [System.IO.File]::Exists($script:paths.Record)
                                  Written = @(([System.IO.File]::ReadAllText($script:paths.Record) | ConvertFrom-Json).written) }
                [System.IO.File]::WriteAllText($Path, $Json, [System.Text.UTF8Encoding]::new($false))
            } -ParameterFilter { $Path -eq $script:p }

            Write-FilePreview -Session $s -Text $preview | Should -Be 'written'

            $script:seen.Exists | Should -BeTrue -Because 'the record goes first'
            $script:seen.Written | Should -Contain (Get-FilePreviewTextHash -Text $preview)
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:paths.Original)) |
                Should -BeExactly ([Convert]::ToBase64String($script:enc.GetBytes($script:original)))
            [System.IO.File]::ReadAllText($script:p) | Should -BeExactly $preview
        }

        It 'writes nothing over a file that changed after its last write, and stays stopped' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            & $script:outsideEdit
            @((& $script:read).profiles.list | Where-Object { $_.name -eq 'Added-By-WT-Settings-UI' }).Count | Should -Be 1
            $bytes = [System.IO.File]::ReadAllBytes($script:p)

            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe2) | Should -Be 'changed'
            $s.Changed | Should -BeTrue
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'changed'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($bytes -join ',')
        }

        It 'Esc puts back the bytes it found, BOM and comment included, and leaves no record' {
            [System.IO.File]::WriteAllText($script:p, $script:original, [System.Text.UTF8Encoding]::new($true))
            $orig = [System.IO.File]::ReadAllBytes($script:p)
            $orig[0] | Should -Be 0xEF -Because 'the fixture must carry a BOM'
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'

            (Restore-FilePreview -Session $s -End).Status | Should -Be 'restored'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($orig -join ',')
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            [System.IO.File]::Exists($script:paths.Original) | Should -BeFalse
            (Restore-FilePreview -Session $s -End).Status | Should -Be 'none'
        }

        It 'Esc with nothing previewed writes nothing' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker
            $t = [System.IO.File]::GetLastWriteTimeUtc($script:p)
            (Restore-FilePreview -Session $s -End).Status | Should -Be 'none'
            [System.IO.File]::GetLastWriteTimeUtc($script:p) | Should -Be $t
            [System.IO.Directory]::Exists($script:paths.Dir) | Should -BeFalse
        }

        It 'a missing session is nothing to do, not an error' {
            (Restore-FilePreview -Session $null -End).Status | Should -Be 'none'
            (Restore-FilePreview -Session $null -End).ContainsKey('Worn') | Should -BeTrue
            (Restore-FilePreview -Session $null -End).ContainsKey('Lost') | Should -BeTrue
            ($null -eq (Restore-FilePreview -Session $null -End).Lost) | Should -BeTrue
            (Complete-FilePreview -Session $null).Status | Should -Be 'done'
        }

        It 'Esc after an outside edit takes the preview out and keeps the edit' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            & $script:outsideEdit

            $r = Restore-FilePreview -Session $s -End
            $r.Status | Should -Be 'merged'
            @($r.Kept).Count | Should -Be 0
            $r.ContainsKey('Worn') | Should -BeTrue
            $r.Worn.Count | Should -Be 0
            $o = & $script:read
            $o.copyOnSelect | Should -BeTrue
            @($o.profiles.list | Where-Object { $_.name -eq 'Added-By-WT-Settings-UI' }).Count | Should -Be 1
            $ps = & $script:ps $o
            $ps.colorScheme | Should -Be 'Campbell'
            $ps.font.face | Should -Be 'Consolas'
            @($ps.PSObject.Properties.Match('opacity')).Count | Should -Be 0
            (@($o.schemes | ForEach-Object { $_.name }) -join ',') | Should -Be 'Campbell'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }

        It 'Esc keeps a scheme the preview added that another profile wears now, and says who' {
            Mock Write-Host {}
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            # Meanwhile, by hand: a profile set to the previewed scheme.
            $o = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
            $o.profiles.list = @($o.profiles.list) + [pscustomobject]@{ guid = '{u}'; name = 'Ubuntu'; colorScheme = 'probe' }
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            $r = Restore-FilePreview -Session $s -End
            $r.Status | Should -BeExactly 'merged'
            (@($r.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly 'probe'
            (@($r.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'Ubuntu'
            $f = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
            @($f.schemes | Where-Object { "$($_.name)" -ceq 'probe' }).Count | Should -Be 1
            (& $script:ps $f).colorScheme | Should -BeExactly 'Campbell'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            Show-FilePreviewResult -Result $r
            Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter {
                [string]$Object -ceq "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." -and $ForegroundColor -eq 'DarkGray' }
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly
        }

        It 'Enter on another style keeps the scheme the preview added that another profile wears now' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            # Meanwhile, by hand: a profile set to the previewed scheme.
            $o = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
            $o.profiles.list = @($o.profiles.list) + [pscustomobject]@{ guid = '{u}'; name = 'Ubuntu'; colorScheme = 'probe' }
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            $p2 = $script:probe2
            $r = Complete-FilePreview -Session $s -Merge {
                param($b) Get-StylePreviewJson -OriginalJson $b -StyleDir $p2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false }
            $r.Status | Should -BeExactly 'merged'
            $f = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
            ((@($f.schemes | ForEach-Object { [string]$_.name }) | Sort-Object) -join ',') | Should -BeExactly 'Campbell,probe,probe2'
            @($f.profiles.list | Where-Object { "$($_.name)" -ceq 'Ubuntu' })[0].colorScheme | Should -BeExactly 'probe'
            (& $script:ps $f).colorScheme | Should -BeExactly 'probe2'
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
        }

        It 'Esc takes the preview off a profile renamed while the session was open, found by its guid' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            $o = & $script:read
            @($o.profiles.list)[0].name = 'PS7'
            @($o.profiles.list)[0].colorScheme | Should -BeExactly 'probe' -Because 'the premise: the preview is on the profile now named PS7'
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)

            $r = Restore-FilePreview -Session $s -End

            $r.Status | Should -BeExactly 'merged'
            $t = & $script:read
            $e = @($t.profiles.list | Where-Object { [string]$_.guid -ceq '{a}' })
            $e.Count | Should -Be 1
            $e[0].name | Should -BeExactly 'PS7'
            $e[0].colorScheme | Should -BeExactly 'Campbell'
            $e[0].font.face | Should -BeExactly 'Consolas'
            @($e[0].PSObject.Properties.Match('opacity')).Count | Should -Be 0
            (@($t.schemes | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Campbell'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            # Once, for the preview's merge: the undo merges nothing.
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly
        }

        It 'Esc leaves the file as it is when another profile was given the guid, and names both' {
            # The user's own 'probe', which the preview writes over with the style's palette:
            # putting it back would say the preview was taken out, while it stays on the profile.
            $mine = $script:original.Replace('{ "name": "Campbell", "background": "#0C0C0C" }',
                                             '{ "name": "Campbell", "background": "#0C0C0C" }, { "name": "probe", "background": "#999999" }')
            $mine.Contains('#999999') | Should -BeTrue -Because 'premise: the file holds the scheme the preview replaces'
            [System.IO.File]::WriteAllText($script:p, $mine, $script:enc)
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            # Meanwhile, by hand: a copy of the profile, guid and all.
            $o = & $script:read
            $o.profiles.list = @(@($o.profiles.list)[0], [pscustomobject]@{ guid = '{a}'; name = 'Copy'; colorScheme = 'Campbell' })
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            $edited = [System.IO.File]::ReadAllBytes($script:p)
            $script:printed = [System.Collections.Generic.List[object]]::new()
            Mock Write-Host { $script:printed.Add(@{ Text = [string]$Object; Color = [string]$ForegroundColor }) }

            $r = Restore-FilePreview -Session $s -End

            $r.Status | Should -BeExactly 'left'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($edited -join ',')
            $r.Lost.Name | Should -BeExactly 'PowerShell'
            (@($r.Lost.Shared | ForEach-Object { [string]$_ }) -join ',') | Should -BeExactly 'PowerShell,Copy'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            Show-FilePreviewResult -Result $r
            (@($script:printed | ForEach-Object { $_.Text }) -join '|') | Should -BeExactly (@(
                '  settings.json changed while the picker was open, so it was left as it is now.'
                '  PowerShell, Copy now carry the guid of the profile the preview was written to, so the preview was left on whichever of them that is.'
            ) -join '|')
            (@($script:printed | ForEach-Object { $_.Color }) -join ',') | Should -BeExactly 'Yellow,Yellow'
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly
        }

        It 'Esc takes the rest of the preview out when its profile is gone, and says nothing was taken off it' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            # Meanwhile, in Windows Terminal's Settings UI: the profile is deleted, and another one added.
            $o = & $script:read
            $o.profiles.list = @([pscustomobject]@{ guid = '{u}'; name = 'Ubuntu'; colorScheme = 'Campbell' })
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            $script:printed = [System.Collections.Generic.List[object]]::new()
            Mock Write-Host { $script:printed.Add(@{ Text = [string]$Object; Color = [string]$ForegroundColor }) }

            $r = Restore-FilePreview -Session $s -End

            $r.Status | Should -BeExactly 'merged'
            $r.Lost.Name | Should -BeExactly 'PowerShell'
            ($null -eq $r.Lost.Shared) | Should -BeFalse -Because 'Shared is an array, never $null'
            @($r.Lost.Shared).Count | Should -Be 0
            $t = & $script:read
            (@($t.profiles.list | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Ubuntu'
            (@($t.schemes | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Campbell' -Because 'nothing wears probe now'
            Show-FilePreviewResult -Result $r
            (@($script:printed | ForEach-Object { $_.Text }) -join '|') | Should -BeExactly (@(
                '  settings.json changed while the picker was open, so the preview was taken back out of it'
                '  instead of the file being put back as it was. The change is kept.'
                '  PowerShell, the profile the preview was written to, was not found again, so nothing was taken off it.'
            ) -join '|')
            (@($script:printed | ForEach-Object { $_.Color }) -join ',') | Should -BeExactly 'Yellow,Yellow,Yellow'
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly
        }

        It 'Esc leaves the file alone when another tstyles command took the session over' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'restored'
            Set-ProfileFont -SettingsPath $script:p -TargetName 'PowerShell' -Family 'Menlo' | Should -BeTrue

            (Restore-FilePreview -Session $s -End).Status | Should -Be 'left'
            (& $script:ps (& $script:read)).font.face | Should -Be 'Menlo'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            $bytes = [System.IO.File]::ReadAllBytes($script:p)
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'changed'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($bytes -join ',')
        }

        It 'Enter after an outside edit merges the chosen style into the file as it is now' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            & $script:outsideEdit
            $p2 = $script:probe2
            $r = Complete-FilePreview -Session $s -Merge {
                param($b) Get-StylePreviewJson -OriginalJson $b -StyleDir $p2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false }
            $r.Status | Should -Be 'merged'
            $o = & $script:read
            $o.copyOnSelect | Should -BeTrue
            @($o.profiles.list | Where-Object { $_.name -eq 'Added-By-WT-Settings-UI' }).Count | Should -Be 1
            (& $script:ps $o).colorScheme | Should -Be 'probe2'
            (@($o.schemes | ForEach-Object { $_.name }) | Sort-Object) -join ',' | Should -Be 'Campbell,probe2'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }

        It 'Enter writes the chosen style when no preview of it landed, and says nothing changed outside' {
            # A blocked session, or a last preview write that failed: the file
            # still holds what the session found, and Enter must not report a
            # style applied that is not in it.
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $p2 = $script:probe2
            $r = Complete-FilePreview -Session $s -Merge {
                param($b) Get-StylePreviewJson -OriginalJson $b -StyleDir $p2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false }
            $r.Status | Should -Be 'done'
            (& $script:ps (& $script:read)).colorScheme | Should -Be 'probe2'
        }

        It 'Enter on the style last previewed writes nothing more' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            $t = [System.IO.File]::GetLastWriteTimeUtc($script:p)
            $p1 = $script:probe
            (Complete-FilePreview -Session $s -Merge {
                param($b) Get-StylePreviewJson -OriginalJson $b -StyleDir $p1 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false }).Status |
                Should -Be 'done'
            [System.IO.File]::GetLastWriteTimeUtc($script:p) | Should -Be $t
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }

        It 'Esc says it left the file, not that it took the preview out, when every key was changed again' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            $o = & $script:read
            $e = & $script:ps $o
            $e.colorScheme = 'Mine'; $e.opacity = 40; $e.font = [pscustomobject]@{ face = 'Mine Mono'; size = 11 }
            $o.schemes = @([pscustomobject]@{ name = 'Campbell'; background = '#0C0C0C' }, [pscustomobject]@{ name = 'probe'; background = '#ABCDEF' })
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
            $bytes = [System.IO.File]::ReadAllBytes($script:p)
            $r = Restore-FilePreview -Session $s -End
            $r.Status | Should -Be 'left'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($bytes -join ',')
        }

        It 'the next command puts back a preview a closed picker left, once' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            $s = $null

            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'restored'
            [System.IO.File]::ReadAllText($script:p) | Should -BeExactly $script:original
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            [System.IO.File]::Exists($script:paths.Original) | Should -BeFalse
            $t = [System.IO.File]::GetLastWriteTimeUtc($script:p)
            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'none'
            [System.IO.File]::GetLastWriteTimeUtc($script:p) | Should -Be $t
        }

        It 'a file changed since the closed picker is left as it is, and the file it found is kept beside it' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
            & $script:outsideEdit
            $edited = [System.IO.File]::ReadAllBytes($script:p)

            $r = Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p
            $r.Status | Should -Be 'kept'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -BeExactly ($edited -join ',')
            [System.IO.Path]::GetDirectoryName($r.Backup) | Should -Be ([System.IO.Path]::GetDirectoryName($script:p))
            [System.IO.Path]::GetFileName($r.Backup) | Should -Match '^settings\.json\.preview-\d{8}-\d{6}(-\d+)?$'
            [System.IO.File]::ReadAllText($r.Backup) | Should -BeExactly $script:original
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
            [System.IO.File]::Exists($script:paths.Original) | Should -BeFalse
        }

        It 'a restore that cannot write says so, keeps the record, and does not throw' {
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $preview = & $script:previewOf $s.OriginalText $script:probe
            Write-FilePreview -Session $s -Text $preview | Should -Be 'written'
            Mock Write-SettingsAtomic { [System.IO.File]::WriteAllText($Path, $Json, [System.Text.UTF8Encoding]::new($false)) }
            Mock Write-SettingsAtomic { throw 'locked' } -ParameterFilter { $Path -eq $script:p }

            $r = Restore-FilePreview -Session $s -End
            $r.Status | Should -Be 'failed'
            $r.Reason | Should -Not -BeNullOrEmpty
            [System.IO.File]::ReadAllText($script:p) | Should -BeExactly $preview
            [System.IO.File]::Exists($script:paths.Record) | Should -BeTrue
            [System.IO.File]::Exists($script:paths.Original) | Should -BeTrue
        }

        It 'never writes over a record that names another session' {
            # A recovery that failed leaves the only copy of what the closed
            # session found. A new session must not write its own over it.
            $a = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $a -Text (& $script:previewOf $a.OriginalText $script:probe) | Should -Be 'written'
            $copy = [System.IO.File]::ReadAllBytes($script:paths.Original)

            $b = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            Write-FilePreview -Session $b -Text (& $script:previewOf $b.OriginalText $script:probe2) | Should -Be 'failed'
            ([System.IO.File]::ReadAllBytes($script:paths.Original) -join ',') | Should -BeExactly ($copy -join ',')
        }
    }
}

Describe 'a WezTerm preview session' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:home2 = Join-Path $sand 'h'
            $script:module = Get-WezTermModulePath -HomeDir $script:home2
            $script:luaOf = {
                param($Name)
                $d = Get-StyleDir -StyleName $Name
                $sc = [System.IO.File]::ReadAllText((Join-Path $d 'scheme.json')) | ConvertFrom-Json
                $th = [System.IO.File]::ReadAllText((Join-Path $d 'theme.json')) | ConvertFrom-Json
                Get-WezTermStyleLua -StyleName $Name -Scheme $sc -Theme $th -BackgroundImage $null
            }
            $script:preview = {
                param($s)
                $d = Get-StyleDir -StyleName 'tombraider'
                $sc = [System.IO.File]::ReadAllText((Join-Path $d 'scheme.json')) | ConvertFrom-Json
                $th = [System.IO.File]::ReadAllText((Join-Path $d 'theme.json')) | ConvertFrom-Json
                Write-WezTermStyleModule -StyleName 'tombraider' -Scheme $sc -Theme $th -BackgroundImage $null `
                    -LayoutTheme $null -HomeDir $script:home2 -Session $s
            }
            $script:paths = Get-FilePreviewRecordPath -Kind WezTerm -Path $script:module
        }
        AfterEach { $script:TStylesDataRoot = $script:savedRoot }

        It 'Esc leaves a module another tstyles run rewrote' {
            Write-WezTermModuleText -Path $script:module -Text (& $script:luaOf 'sober') | Should -Be 'written'
            $s = New-FilePreviewSession -Kind WezTerm -Path $script:module -By picker
            & $script:preview $s | Should -Be 'written'
            $umbrella = & $script:luaOf 'umbrella'
            Write-WezTermModuleText -Path $script:module -Text $umbrella | Should -Be 'written'

            (Restore-FilePreview -Session $s -End).Status | Should -Be 'left'
            [System.IO.File]::ReadAllText($script:module) | Should -BeExactly $umbrella
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }

        It 'the next picker puts back a module a closed picker left, and removes one it created (<label>)' -ForEach @(
            @{ label = 'module there before'; existed = $true }
            @{ label = 'no module before';    existed = $false }
        ) {
            if ($existed) { Write-WezTermModuleText -Path $script:module -Text (& $script:luaOf 'sober') | Should -Be 'written' }
            $s = New-FilePreviewSession -Kind WezTerm -Path $script:module -By picker
            & $script:preview $s | Should -Be 'written'
            $s = $null

            (Restore-AbandonedFilePreview -Kind WezTerm -Path $script:module).Status | Should -Be 'restored'
            if ($existed) {
                [System.IO.File]::ReadAllText($script:module) | Should -BeExactly (& $script:luaOf 'sober')
            } else {
                [System.IO.File]::Exists($script:module) | Should -BeFalse
            }
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }

        It 'writes a preview that differs from the last only in case, and does not then refuse the next' {
            # Write-FilePreview compares case-sensitively and recorded the text
            # as written; the module write it calls compared with -eq and wrote
            # nothing. The file then held other text than the session's record,
            # so the next preview took it for someone else's edit: 'changed',
            # sticky, for the rest of the picker.
            $s = New-FilePreviewSession -Kind WezTerm -Path $script:module -By picker
            $a = & $script:luaOf 'sober'
            $b = $a.Replace('TerminalStyles sober', 'TerminalStyles SOBER')
            $b | Should -Not -BeExactly $a -Because 'the probe must differ'
            Write-FilePreview -Session $s -Text $a | Should -BeExactly 'written'
            Write-FilePreview -Session $s -Text $b | Should -BeExactly 'written'
            [System.IO.File]::ReadAllText($script:module) | Should -BeExactly $b
            Write-FilePreview -Session $s -Text (& $script:luaOf 'umbrella') | Should -BeExactly 'written'
        }

        It 'Enter drops the record, whatever the publish then writes' {
            $s = New-FilePreviewSession -Kind WezTerm -Path $script:module -By picker
            & $script:preview $s | Should -Be 'written'
            Write-WezTermModuleText -Path $script:module -Text (& $script:luaOf 'umbrella') | Should -Be 'written'
            (Complete-FilePreview -Session $s).Status | Should -Be 'done'
            [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
        }
    }
}

Describe 'Show-FilePreviewResult' {
    InModuleScope TerminalStyles {
        BeforeEach { Mock Write-Host {} }

        It 'says <label>' -ForEach @(
            @{ label = 'a recovered settings.json'; r = @{ Event = 'recover'; Status = 'restored'; Kind = 'WindowsTerminal'; By = 'picker' }; text = 'was put back first' }
            @{ label = 'a recovered module';        r = @{ Event = 'recover'; Status = 'restored'; Kind = 'WezTerm'; By = 'picker' }; text = "WezTerm's module held a preview" }
            @{ label = 'a kept copy';               r = @{ Event = 'recover'; Status = 'kept'; Kind = 'WindowsTerminal'; By = 'tuner'; Backup = '/x/settings.json.preview-1' }; text = '/x/settings.json.preview-1' }
            @{ label = 'the keys left on Esc';      r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @('opacity', 'font') }; text = 'Left opacity, font as the file has them now' }
            @{ label = 'a module left on Esc';      r = @{ Event = 'restore'; Status = 'left'; Kind = 'WezTerm'; By = 'picker' }; text = "WezTerm's module changed while the picker was open" }
            @{ label = 'a failed restore';          r = @{ Event = 'restore'; Status = 'failed'; Kind = 'WindowsTerminal'; By = 'picker'; Path = '/x'; Reason = 'locked'; Arm = 'restore' }; text = 'Could not put' }
            @{ label = 'a merge on Enter';          r = @{ Event = 'commit'; Status = 'merged'; Kind = 'WindowsTerminal'; Style = 'probe2' }; text = "'probe2' was merged into it" }
        ) {
            Show-FilePreviewResult -Result $r
            Should -Invoke Write-Host -Scope It -ParameterFilter { ([string]$Object).Contains($text) }
        }

        It 'names each scheme Esc kept, and who wears it: <label>' -ForEach @(
            @{ label = 'one wearer'; worn = @(@{ Scheme = 'probe'; By = @('Ubuntu') })
               line = "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." }
            @{ label = 'two wearers'; worn = @(@{ Scheme = 'probe'; By = @('profiles.defaults', 'Ubuntu') })
               line = "  Kept the colour scheme 'probe' the preview added: profiles.defaults, Ubuntu use it now." }
            @{ label = 'a name holding an escape'; worn = @(@{ Scheme = 'probe'; By = @('Ub' + [char]27 + '[31mu') })
               line = "  Kept the colour scheme 'probe' the preview added: Ub\x1b[31mu uses it now." }
            @{ label = 'a scheme name holding an escape'; worn = @(@{ Scheme = ('pr' + [char]27 + '[31mobe'); By = @('Ubuntu') })
               line = "  Kept the colour scheme 'pr\x1b[31mobe' the preview added: Ubuntu uses it now." }
        ) {
            Show-FilePreviewResult -Result @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = $worn }
            Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter { [string]$Object -ceq $line -and $ForegroundColor -eq 'DarkGray' }
            Should -Invoke Write-Host -Scope It -Times 3 -Exactly   # the two Yellow lines, and this one
        }

        It 'prints no kept-scheme line when Esc kept none: <label>' -ForEach @(
            @{ label = 'no Worn key';   r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @('opacity') } }
            @{ label = 'an empty Worn'; r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @('opacity'); Worn = @() } }
        ) {
            Show-FilePreviewResult -Result $r
            Should -Invoke Write-Host -Scope It -Times 3 -Exactly   # the two Yellow lines and the Kept line
            Should -Invoke Write-Host -Scope It -Times 0 -Exactly -ParameterFilter { ([string]$Object).Contains('Kept the colour scheme') }
        }

        It 'names the scheme Esc kept when the restore left the file as it is' {
            Show-FilePreviewResult -Result @{ Event = 'restore'; Status = 'left'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = @(@{ Scheme = 'probe'; By = @('Ubuntu') }) }
            Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter { [string]$Object -ceq "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." -and $ForegroundColor -eq 'DarkGray' }
            Should -Invoke Write-Host -Scope It -Times 2 -Exactly   # the 'left' line, and this one
        }

        # Lost: the profile the preview was written to, which the undo did not find again. Its line
        # follows the status line(s) and comes before the Kept and Worn lines.
        It 'says what became of the profile the undo did not find again: <label>' -ForEach @(
            @{ label = 'two carry its guid, merged'; status = 'merged'; lost = @{ Name = 'PowerShell'; Shared = @('PowerShell', 'Copy') }
               line = '  PowerShell, Copy now carry the guid of the profile the preview was written to, so the preview was left on whichever of them that is.' }
            @{ label = 'not found, merged'; status = 'merged'; lost = @{ Name = 'PowerShell'; Shared = @() }
               line = '  PowerShell, the profile the preview was written to, was not found again, so nothing was taken off it.' }
            @{ label = 'two carry its guid, left'; status = 'left'; lost = @{ Name = 'PowerShell'; Shared = @('PowerShell', 'Copy') }
               line = '  PowerShell, Copy now carry the guid of the profile the preview was written to, so the preview was left on whichever of them that is.' }
            @{ label = 'not found, left'; status = 'left'; lost = @{ Name = 'PowerShell'; Shared = @() }
               line = '  PowerShell, the profile the preview was written to, was not found again, so nothing was taken off it.' }
            @{ label = 'names holding an escape or a line break, left'; status = 'left'
               lost = @{ Name = 'PowerShell'; Shared = @(('Ub' + [char]27 + '[31mu'), ('Two' + [char]10 + 'Lines')) }
               line = '  Ub\x1b[31mu, Two Lines now carry the guid of the profile the preview was written to, so the preview was left on whichever of them that is.' }
            @{ label = 'a name holding an escape or a line break, merged'; status = 'merged'
               lost = @{ Name = ('Power' + [char]13 + [char]10 + 'Shell' + [char]27); Shared = @() }
               line = '  Power Shell\x1b, the profile the preview was written to, was not found again, so nothing was taken off it.' }
        ) {
            $script:printed = [System.Collections.Generic.List[object]]::new()
            Mock Write-Host { $script:printed.Add(@{ Text = [string]$Object; Color = [string]$ForegroundColor }) }
            Show-FilePreviewResult -Result @{ Event = 'restore'; Status = $status; Kind = 'WindowsTerminal'; By = 'picker'
                                              Kept = @('opacity'); Worn = @(@{ Scheme = 'probe'; By = @('Ubuntu') }); Lost = $lost }
            $worn = "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now."
            if ($status -ceq 'merged') {
                $want = @('  settings.json changed while the picker was open, so the preview was taken back out of it'
                          '  instead of the file being put back as it was. The change is kept.'
                          $line
                          '  Left opacity as the file has them now: they changed after the preview wrote them.'
                          $worn)
                $colors = 'Yellow,Yellow,Yellow,DarkGray,DarkGray'
            } else {
                $want = @('  settings.json changed while the picker was open, so it was left as it is now.', $line, $worn)
                $colors = 'Yellow,Yellow,DarkGray'
            }
            (@($script:printed | ForEach-Object { $_.Text }) -join '|') | Should -BeExactly ($want -join '|')
            (@($script:printed | ForEach-Object { $_.Color }) -join ',') | Should -BeExactly $colors
            @($script:printed | Where-Object { $_.Text -ceq $line -and $_.Color -ceq 'Yellow' }).Count | Should -Be 1
        }

        It 'says nothing of a profile not found again when the undo found it: <label>' -ForEach @(
            @{ label = 'merged, Lost $null'; r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = @(); Lost = $null }; count = 2 }
            @{ label = 'left, Lost $null';   r = @{ Event = 'restore'; Status = 'left'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = @(); Lost = $null }; count = 1 }
        ) {
            Show-FilePreviewResult -Result $r
            Should -Invoke Write-Host -Scope It -Times 0 -Exactly -ParameterFilter { ([string]$Object).Contains('the profile the preview was written to') }
            Should -Invoke Write-Host -Scope It -Times $count -Exactly   # the status line(s) alone
        }

        It 'is quiet for <label>' -ForEach @(
            @{ label = 'nothing done';    r = @{ Event = 'recover'; Status = 'none' } }
            @{ label = 'a clean Enter';   r = @{ Event = 'commit'; Status = 'done' } }
            @{ label = 'a clean Esc';     r = @{ Event = 'restore'; Status = 'restored' } }
        ) {
            Show-FilePreviewResult -Result $r
            Should -Invoke Write-Host -Times 0 -Scope It
        }
    }
}
