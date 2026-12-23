# Pester 5 tests: the picker's Enter rolls settings.json.bak, and takes the
# first copy, from the file it found.
#
# The picker, the tuner and the creator rolled the one .bak as they opened, so
# browsing and pressing Esc -- which changes nothing -- still overwrote the
# undo of the user's last apply (audit s04-2). That roll goes; the tuner and the
# creator already roll it at their save, through Apply-StyleDirect, after the
# preview is out. The picker's Enter commits without that path, so
# Complete-FilePreview -BeforeChange hands its caller the file as the session
# found it -- the copy the session keeps beside its record, byte for byte --
# before it writes, and only when the commit leaves the file different. A
# record another session holds is put back first, as every writer does, so
# Enter never backs up a preview a second picker left on disk.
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

Describe 'Complete-FilePreview -BeforeChange' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $enc = [System.Text.UTF8Encoding]::new($false)
            # Under the data root's styles/, where Get-AvailableStyles looks: the merge
            # writes nothing unless the colorScheme names an installed style.
            $probe = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'probe'
            [void][System.IO.Directory]::CreateDirectory($probe)
            [System.IO.File]::WriteAllText((Join-Path $probe 'scheme.json'), '{"name":"probe","background":"#101010","foreground":"#f0f0f0"}', $enc)
            [System.IO.File]::WriteAllText((Join-Path $probe 'theme.json'), '{"colorScheme":"probe","opacity":85}', $enc)

            $script:p = Join-Path $sand 'settings.json'
            $text = @(
                '{'
                '  // mine'
                '  "profiles": { "list": [ { "guid": "{a}", "name": "PowerShell", "colorScheme": "Campbell" },'
                '                          { "guid": "{b}", "name": "Ubuntu" } ] }'
                '}'
            ) -join "`n"
            $script:bytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes($text)
            [System.IO.File]::WriteAllBytes($script:p, $script:bytes)

            Mock Get-StyleBundledBackground { $null }
            Mock Test-InteractiveConsole { $false }

            $script:s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $script:preview = Get-StylePreviewJson -OriginalJson $script:s.OriginalText -StyleDir $probe -TargetName 'PowerShell' `
                -BackgroundImage '' -BackgroundImageProvided $false
            # Control: a preview that is not the style's would make every test below
            # compare against nothing (Write-FilePreview binds $null as '').
            $script:preview | Should -Match '"colorScheme":\s*"probe"'
            $script:original = (Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $script:p).Original
            $script:calls = [System.Collections.Generic.List[object]]::new()
            $script:block = { param($From, $Report) $script:calls.Add(@{ From = $From; Bytes = [System.IO.File]::ReadAllBytes($From); Report = $Report }) }
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedRoot
        }

        It 'after a preview, Enter hands over the copy of the file as found, byte for byte, before the record goes' {
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'

            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange $script:block

            $script:calls.Count | Should -Be 1
            $script:calls[0].From | Should -Be $script:original
            ($script:calls[0].Bytes -join ',') | Should -Be ($script:bytes -join ',') `
                -Because 'the .bak is the file the picker found, a BOM included, not the preview on disk'
            $r.Status | Should -Be 'done'
            [System.IO.File]::Exists($script:original) | Should -BeFalse -Because 'control: the commit dropped the record and its copy'
        }

        It 'Enter that leaves the file as found calls nothing' {
            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $b } -BeforeChange $script:block

            $script:calls.Count | Should -Be 0 -Because 'a commit that changes nothing must not spend the undo'
            ([System.IO.File]::ReadAllBytes($script:p) -join ',') | Should -Be ($script:bytes -join ',')
            $r.Status | Should -Be 'done'
        }

        It 'with no preview written, Enter hands over settings.json itself, read before the write' {
            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange $script:block

            $script:calls.Count | Should -Be 1
            $script:calls[0].From | Should -Be $script:p
            ($script:calls[0].Bytes -join ',') | Should -Be ($script:bytes -join ',') -Because 'it ran before the write'
            Read-FilePreviewText -Path $script:p | Should -BeExactly $script:preview
            $r.Status | Should -Be 'done'
        }

        It 'after a preview, Enter on the starting style calls nothing when the file goes back as found' {
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'

            $null = Complete-FilePreview -Session $script:s -Merge { param($b) $b } -BeforeChange $script:block

            $script:calls.Count | Should -Be 0
            Read-FilePreviewText -Path $script:p | Should -BeExactly $script:s.OriginalText
        }

        It 'a throw from the block does not stop the commit, and its reason is on the result' {
            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange { throw 'denied' }

            $r.Status | Should -Be 'done'
            $r.BackupReason | Should -Be 'denied'
            Read-FilePreviewText -Path $script:p | Should -BeExactly $script:preview `
                -Because 'a .bak that cannot be written has never stopped a write'
        }

        It 'when the file changed under the session, the copy it found is still the one handed over' {
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'
            $o = $script:preview | ConvertFrom-Json
            $o | Add-Member -NotePropertyName 'external' -NotePropertyValue $true
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))

            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange $script:block

            $r.Status | Should -Be 'merged'
            $script:calls.Count | Should -Be 1
            $script:calls[0].From | Should -Be $script:original
            ($script:calls[0].Bytes -join ',') | Should -Be ($script:bytes -join ',')
        }

        It 'with no copy of its own and the file rewritten under it, a commit that changes it hands over the file as it is, before the write' {
            $o = $script:s.OriginalText | ConvertFrom-Json
            $o | Add-Member -NotePropertyName 'external' -NotePropertyValue $true
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))
            $rewritten = [System.IO.File]::ReadAllBytes($script:p)

            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange $script:block

            $r.Status | Should -Be 'merged'
            $script:calls.Count | Should -Be 1
            $script:calls[0].From | Should -Be $script:p
            ($script:calls[0].Bytes -join ',') | Should -Be ($rewritten -join ',') `
                -Because 'the undo of this Enter is the file just before it, and the hook runs before the write'
        }

        It 'with no copy of its own and the file rewritten under it, a commit that leaves it as it is calls nothing' {
            $o = $script:s.OriginalText | ConvertFrom-Json
            $o | Add-Member -NotePropertyName 'external' -NotePropertyValue $true
            [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))

            $null = Complete-FilePreview -Session $script:s -Merge { param($b) $b } -BeforeChange $script:block

            $script:calls.Count | Should -Be 0 `
                -Because 'compared with the file it would back up -- the one on disk -- not with the one the session found long ago'
        }

        It 'without -Merge (the finally after an error) a preview still on disk is kept, and the found copy handed over' {
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'

            $r = Complete-FilePreview -Session $script:s -BeforeChange $script:block

            $r.Status | Should -Be 'done'
            Read-FilePreviewText -Path $script:p | Should -BeExactly $script:preview
            $script:calls.Count | Should -Be 1
            $script:calls[0].From | Should -Be $script:original
            ($script:calls[0].Bytes -join ',') | Should -Be ($script:bytes -join ',')
        }

        It 'a preview another session left on disk is put back first, so the hook gets the file both found' {
            # A previews; a second picker opens, puts A's preview back as a
            # closed session's (no liveness check), and previews its own.
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'
            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'restored'
            $b = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $o = $b.OriginalText | ConvertFrom-Json
            $o | Add-Member -NotePropertyName 'secondPicker' -NotePropertyValue $true
            Write-FilePreview -Session $b -Text ($o | ConvertTo-Json -Depth 100) | Should -Be 'written'

            $r = Complete-FilePreview -Session $script:s -Merge { param($x) $script:preview } -BeforeChange $script:block

            $r.Recovered.Status | Should -Be 'restored'
            $script:calls.Count | Should -Be 1
            ($script:calls[0].Bytes -join ',') | Should -Be ($script:bytes -join ',') `
                -Because 'the .bak is the file the pickers found, not the second picker''s preview'
            Read-FilePreviewText -Path $script:p | Should -BeExactly $script:preview `
                -Because 'the pick lands on the file as found, not merged over the other preview'
            (Read-FilePreviewRecord -Kind WindowsTerminal -Path $script:p).Exists | Should -BeFalse
            (Restore-FilePreview -Session $b -End).Status | Should -Be 'left' `
                -Because 'the second picker''s Esc then finds its record gone and leaves the commit alone'
        }

        It 'hands the hook the commit''s result, so what it reports is on the result' {
            $r = Complete-FilePreview -Session $script:s -Merge { param($b) $script:preview } -BeforeChange {
                param($From, $Report) $Report.KeptCopy = @{ Status = 'taken'; Path = '/x/settings.json.bak-1'; Reason = $null }
            }

            $r.KeptCopy.Status | Should -Be 'taken'
            $r.KeptCopy.Path | Should -Be '/x/settings.json.bak-1'
        }

        It 'Get-FilePreviewFoundCopy: nothing when the record at that path is another session''s' {
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'
            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'restored'
            $b = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
            $o = $b.OriginalText | ConvertFrom-Json
            $o | Add-Member -NotePropertyName 'secondPicker' -NotePropertyValue $true
            Write-FilePreview -Session $b -Text ($o | ConvertTo-Json -Depth 100) | Should -Be 'written'

            [System.IO.File]::Exists($script:original) | Should -BeTrue -Because 'control: the second session''s copy sits at the shared path'
            Get-FilePreviewFoundCopy -Session $script:s | Should -BeNullOrEmpty
            Get-FilePreviewFoundCopy -Session $b | Should -Be $script:original
        }

        It 'Get-FilePreviewFoundCopy: the record copy while the record is ours, else nothing' {
            Get-FilePreviewFoundCopy -Session $script:s | Should -BeNullOrEmpty -Because 'no preview, no copy'
            Write-FilePreview -Session $script:s -Text $script:preview | Should -Be 'written'
            Get-FilePreviewFoundCopy -Session $script:s | Should -Be $script:original
            $null = Restore-FilePreview -Session $script:s -End
            Get-FilePreviewFoundCopy -Session $script:s | Should -BeNullOrEmpty -Because 'the put-back dropped it'
            Get-FilePreviewFoundCopy -Session $null | Should -BeNullOrEmpty
        }
    }
}

Describe 'what the picker is told about a backup at its commit' {
    InModuleScope TerminalStyles {
        It 'Show-FilePreviewResult says a backup that failed at the commit' {
            $result = @{ Event = 'commit'; Status = 'done'; Kind = 'WindowsTerminal'; By = 'picker'; Path = '/x'; Kept = @(); Reason = $null; Style = 'eva' }
            $quiet = Show-FilePreviewResult -Result $result 6>&1 | Out-String -Width 500
            $result.BackupReason = 'denied'
            $out = Show-FilePreviewResult -Result $result 6>&1 | Out-String -Width 500

            $quiet.Trim() | Should -BeNullOrEmpty -Because 'control: a clean Enter says nothing'
            $out.Contains('settings.json.bak could not be written (denied)') | Should -BeTrue -Because $out
        }

        It 'Show-FilePreviewResult says the first copy a commit took, and a failed one in yellow' {
            Mock Write-Host {}
            $result = @{ Event = 'commit'; Status = 'done'; Kind = 'WindowsTerminal'; By = 'picker'; Path = '/x'; Kept = @(); Reason = $null; Style = 'eva'
                         KeptCopy = @{ Status = 'taken'; Path = '/x/settings.json.bak-1'; Reason = $null } }
            Show-FilePreviewResult -Result $result
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object" -eq '  Kept a copy of settings.json as it was before this change: /x/settings.json.bak-1 (tstyles never changes or deletes it)' -and
                $ForegroundColor -eq 'Gray' }

            $result.KeptCopy = @{ Status = 'failed'; Path = $null; Reason = 'denied' }
            Show-FilePreviewResult -Result $result
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object".StartsWith('  Warning: could not keep a copy of settings.json before this change (denied)') -and $ForegroundColor -eq 'Yellow' }

            $result.KeptCopy = @{ Status = 'exists'; Path = $null; Reason = $null }
            Show-FilePreviewResult -Result $result
            Should -Invoke Write-Host -Times 2 -Exactly -Because 'control: a copy already there is not news, so the third call printed nothing'
        }

        It 'Show-FilePreviewResult says the recovery a commit ran first, before the commit''s own lines' {
            $result = @{ Event = 'commit'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Path = '/x'; Kept = @(); Reason = $null; Style = 'eva'
                         Recovered = @{ Event = 'recover'; Status = 'restored'; Kind = 'WindowsTerminal'; By = 'picker'; Path = '/x' } }
            $out = Show-FilePreviewResult -Result $result 6>&1 | Out-String -Width 500

            $held = $out.IndexOf('held a preview from a tstyles picker')
            $merged = $out.IndexOf("so 'eva' was merged into it")
            $held | Should -BeGreaterOrEqual 0 -Because $out
            $merged | Should -BeGreaterThan $held -Because $out
        }

        It 'Show-FilePreviewBackupNote says both backups of a late commit, and nothing for a clean one' {
            $quiet = Show-FilePreviewBackupNote -Result @{ Event = 'commit'; Status = 'done' } 6>&1 | Out-String -Width 500
            $out = Show-FilePreviewBackupNote -Result @{ Event = 'commit'; Status = 'done'; BackupReason = 'denied'
                KeptCopy = @{ Status = 'taken'; Path = '/x/settings.json.bak-1'; Reason = $null } } 6>&1 | Out-String -Width 500

            $quiet.Trim() | Should -BeNullOrEmpty
            $out.Contains('Kept a copy of settings.json as it was before this change: /x/settings.json.bak-1') | Should -BeTrue -Because $out
            $out.Contains('settings.json.bak could not be written (denied)') | Should -BeTrue -Because $out
        }
    }
}
