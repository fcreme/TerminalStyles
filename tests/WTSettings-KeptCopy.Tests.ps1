# Pester 5 tests: the first copy of Windows Terminal's settings.json.
#
# settings.json is the user's file, and the only copy TerminalStyles kept of it
# was one rolling settings.json.bak that every write overwrites. After an apply,
# a second apply and a reset, nothing still held the user's own colour scheme,
# font or JSONC comments (audit s04-1). Every other user-owned file gets a
# first-touch copy; this one now does too: settings.json.bak-<stamp>, taken once
# -- unless a settings.json.bak-* file is already beside it -- and never changed
# or deleted.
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

Describe 'Save-WTSettingsKeptCopy' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            # Preview records live in the data root, and the copy reads them.
            $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
            $script:dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            [void][System.IO.Directory]::CreateDirectory($script:dir)
            $script:p = Join-Path $script:dir 'settings.json'
            $script:bytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes("{ // mine`n }")
            [System.IO.File]::WriteAllBytes($script:p, $script:bytes)
            $script:kept = {
                @([System.IO.Directory]::GetFiles($script:dir) | Where-Object {
                    [System.IO.Path]::GetFileName($_).StartsWith('settings.json.bak-', [System.StringComparison]::OrdinalIgnoreCase) })
            }
        }
        AfterEach { $script:TStylesDataRoot = $script:savedRoot }

        It 'takes a timestamped settings.json.bak- copy beside it, byte for byte, when there is none' {
            $r = Save-WTSettingsKeptCopy -Path $script:p

            $r.Status | Should -Be 'taken'
            $r.Path | Should -Match '\.bak-\d{8}-\d{6}$'
            ([System.IO.File]::ReadAllBytes($r.Path) -join ',') | Should -Be ($script:bytes -join ',') `
                -Because 'the copy is the bytes on disk, a BOM included'
            @(& $script:kept).Count | Should -Be 1
        }

        It 'takes none when a settings.json.bak-* file is already there' {
            $old = Join-Path $script:dir 'settings.json.bak-20200101-000000'
            [System.IO.File]::WriteAllText($old, 'x')

            $r = Save-WTSettingsKeptCopy -Path $script:p

            $r.Status | Should -Be 'exists'
            $r.Path | Should -BeNullOrEmpty
            @(& $script:kept).Count | Should -Be 1
            [System.IO.File]::ReadAllText($old) | Should -BeExactly 'x' -Because 'a copy already there is never touched'
        }

        It '-From copies that file beside -Path instead, byte for byte' {
            $found = Join-Path $script:dir 'found.original'
            $foundBytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes('{ // as found }')
            [System.IO.File]::WriteAllBytes($found, $foundBytes)

            $r = Save-WTSettingsKeptCopy -Path $script:p -From $found

            $r.Status | Should -Be 'taken'
            [System.IO.Path]::GetFileName($r.Path) | Should -Match '^settings\.json\.bak-\d{8}-\d{6}$' `
                -Because 'the copy is named for settings.json and sits beside it, whatever it was copied from'
            ([System.IO.File]::ReadAllBytes($r.Path) -join ',') | Should -Be ($foundBytes -join ',')
        }

        It 'counts a copy already there whatever the case of its name' {
            # apply.ps1 -SettingsPath ...\Settings.json names its copies after the
            # path it was given, and Windows file names ignore case.
            [System.IO.File]::WriteAllText((Join-Path $script:dir 'SETTINGS.JSON.BAK-20200101-000000'), 'x')

            (Save-WTSettingsKeptCopy -Path $script:p).Status | Should -Be 'exists'
        }

        It 'takes no copy of a preview it could not put back, but does of the file the session found' {
            $session = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By tuner
            Write-FilePreview -Session $session -Text '{"preview":1}' | Should -Be 'written'
            $found = (Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $script:p).Original

            $held = Save-WTSettingsKeptCopy -Path $script:p
            $held.Status | Should -Be 'failed' -Because 'settings.json holds the tuner''s preview, and a first copy is never taken again'
            $held.Reason | Should -Match 'still holds a tstyles tuner preview'
            @(& $script:kept).Count | Should -Be 0

            # The record also lists the found file's hash after a first preview
            # (it is what was on disk as the record was written): that file is
            # the one to keep, never refused.
            $fromFound = Save-WTSettingsKeptCopy -Path $script:p -From $found
            $fromFound.Status | Should -Be 'taken'
            ([System.IO.File]::ReadAllBytes($fromFound.Path) -join ',') | Should -Be ($script:bytes -join ',')
        }

        It 'takes the copy once the preview has been put back' {
            $session = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker
            Write-FilePreview -Session $session -Text '{"preview":1}' | Should -Be 'written'
            (Save-WTSettingsKeptCopy -Path $script:p).Status | Should -Be 'failed'

            (Restore-AbandonedFilePreview -Kind WindowsTerminal -Path $script:p).Status | Should -Be 'restored'
            $r = Save-WTSettingsKeptCopy -Path $script:p

            $r.Status | Should -Be 'taken' -Because 'the next write tries again, as the warning says'
            ([System.IO.File]::ReadAllBytes($r.Path) -join ',') | Should -Be ($script:bytes -join ',')
        }

        It 'is not stopped by a plain settings.json.bak' {
            [System.IO.File]::WriteAllText((Join-Path $script:dir 'settings.json.bak'), 'rolling')

            (Save-WTSettingsKeptCopy -Path $script:p).Status | Should -Be 'taken' `
                -Because 'the rolling .bak is overwritten by every write, so it is no first copy'
        }

        It 'says none when there is no settings.json' {
            [System.IO.File]::Delete($script:p)

            (Save-WTSettingsKeptCopy -Path $script:p).Status | Should -Be 'none'
            @([System.IO.Directory]::GetFiles($script:dir)).Count | Should -Be 0
        }

        It 'leaves no settings.json.bak-* and no .tmp when it fails, so the next write tries again' {
            Mock Get-Date { [datetime]'2026-12-22T10:15:00' }
            # A directory with the final name makes the copy fail. This measures
            # what a failure leaves, not how: that the copy goes to a temporary
            # name first, so one cut short is never taken for the first copy, is
            # a property of the code this cannot observe.
            $blocker = Join-Path $script:dir 'settings.json.bak-20261222-101500'
            [void][System.IO.Directory]::CreateDirectory($blocker)

            $r = Save-WTSettingsKeptCopy -Path $script:p

            $r.Status | Should -Be 'failed'
            $r.Reason | Should -Not -BeNullOrEmpty
            @(& $script:kept).Count | Should -Be 0 -Because 'a file left under that prefix would stop every later copy'
            @([System.IO.Directory]::GetFiles($script:dir, '*.tmp')).Count | Should -Be 0

            [System.IO.Directory]::Delete($blocker)
            (Save-WTSettingsKeptCopy -Path $script:p).Status | Should -Be 'taken'
        }

        It 'stamps with the Gregorian calendar whatever the culture' {
            Mock Get-Date { [datetime]'2026-12-22T10:15:00' }
            $was = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::new('th-TH')
                (Get-Date).ToString('yyyy') | Should -Not -Be '2026' `
                    -Because 'control: th-TH formats the mocked year in its own calendar here, or this proves nothing'
                $r = Save-WTSettingsKeptCopy -Path $script:p
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $was
            }

            [System.IO.Path]::GetFileName($r.Path) | Should -BeExactly 'settings.json.bak-20261222-101500' `
                -Because 'th-TH counts years from 543 BC, and the name is read by people next to dated files'
        }

        It 'notes: one line per outcome, none for exists and none' {
            $taken  = @{ Status = 'taken'; Path = '/x/settings.json.bak-1'; Reason = $null }
            $failed = @{ Status = 'failed'; Path = $null; Reason = 'denied' }

            Get-WTSettingsKeptCopyNote -Result $taken | Should -BeExactly `
                'Kept a copy of settings.json as it was before this change: /x/settings.json.bak-1 (tstyles never changes or deletes it)'
            Get-WTSettingsKeptCopyNote -Result $failed | Should -BeExactly `
                'Warning: could not keep a copy of settings.json before this change (denied); tstyles tries again the next time it writes the file.'
            Get-WTSettingsKeptCopyNote -Result @{ Status = 'exists'; Path = $null; Reason = $null } | Should -BeNullOrEmpty
            Get-WTSettingsKeptCopyNote -Result @{ Status = 'none'; Path = $null; Reason = $null } | Should -BeNullOrEmpty
        }
    }
}

Describe 'Copy-WTSettingsToStampedName' {
    # The one writer of settings.json.bak-<stamp>: the first copy, and apply.ps1
    # at every run.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            [void][System.IO.Directory]::CreateDirectory($script:dir)
            $script:p = Join-Path $script:dir 'settings.json'
            $script:bytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes('{"now":true}')
            [System.IO.File]::WriteAllBytes($script:p, $script:bytes)
            Mock Get-Date { [datetime]'2026-12-22T10:15:00' }
            $script:held = { param([string]$Name, [string]$Text)
                $f = Join-Path $script:dir $Name
                [System.IO.File]::WriteAllText($f, $Text)
                $f }
        }

        It 'copies beside it under the stamp, byte for byte, and returns the path' {
            $r = Copy-WTSettingsToStampedName -Path $script:p

            [System.IO.Path]::GetFileName($r) | Should -BeExactly 'settings.json.bak-20261222-101500'
            ([System.IO.File]::ReadAllBytes($r) -join ',') | Should -Be ($script:bytes -join ',')
        }

        It 'never writes over a copy taken in the same second: the next is -1, then -2' {
            # Two apply.ps1 runs in one second: Copy-Item replaced the first
            # run's copy, the only one of the file before it (audit gap1-3-1).
            $first = & $script:held 'settings.json.bak-20261222-101500' 'first run'

            $second = Copy-WTSettingsToStampedName -Path $script:p
            $third = Copy-WTSettingsToStampedName -Path $script:p

            [System.IO.Path]::GetFileName($second) | Should -BeExactly 'settings.json.bak-20261222-101500-1'
            [System.IO.Path]::GetFileName($third) | Should -BeExactly 'settings.json.bak-20261222-101500-2'
            [System.IO.File]::ReadAllText($first) | Should -BeExactly 'first run'
            ([System.IO.File]::ReadAllBytes($third) -join ',') | Should -Be ($script:bytes -join ',')
        }

        It '-From copies that file under the name of -Path' {
            $found = & $script:held 'found.original' 'as found'

            $r = Copy-WTSettingsToStampedName -Path $script:p -From $found

            [System.IO.Path]::GetFileName($r) | Should -BeExactly 'settings.json.bak-20261222-101500'
            [System.IO.File]::ReadAllText($r) | Should -BeExactly 'as found'
        }

        It 'stamps with the Gregorian calendar whatever the culture' {
            $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::new('th-TH')
                (Get-Date).ToString('yyyy') | Should -Not -Be '2026' `
                    -Because 'control: th-TH formats the mocked year in its own calendar here, or this proves nothing'
                [System.IO.Path]::GetFileName((Copy-WTSettingsToStampedName -Path $script:p)) |
                    Should -BeExactly 'settings.json.bak-20261222-101500'
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved
            }
        }

        It 'throws when it cannot finish, and leaves no copy and no .tmp behind' {
            # A directory with the final name is not a copy to step past: the
            # move onto it fails.
            [void][System.IO.Directory]::CreateDirectory((Join-Path $script:dir 'settings.json.bak-20261222-101500'))

            $err = $null
            try { $null = Copy-WTSettingsToStampedName -Path $script:p } catch { $err = $_ }

            $err | Should -Not -BeNullOrEmpty
            $err.Exception | Should -Not -BeOfType ([System.Management.Automation.CommandNotFoundException]) `
                -Because 'control: a function that is not there throws too'
            @([System.IO.Directory]::GetFiles($script:dir)).Count | Should -Be 1 -Because 'settings.json alone: no .tmp, no copy'
        }
    }
}

Describe 'Save-SettingsBackup takes the first copy' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
            $script:dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            [void][System.IO.Directory]::CreateDirectory($script:dir)
            $script:p = Join-Path $script:dir 'settings.json'
            $script:bytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes('{"first":true}')
            [System.IO.File]::WriteAllBytes($script:p, $script:bytes)
            $settings = '{"profiles":{"list":[{"name":"PowerShell"}]}}' | ConvertFrom-Json
            $script:ok = Resolve-WTProfileTarget -Settings $settings -TargetName 'PowerShell'
            $script:kept = {
                @([System.IO.Directory]::GetFiles($script:dir) | Where-Object {
                    [System.IO.Path]::GetFileName($_).StartsWith('settings.json.bak-', [System.StringComparison]::OrdinalIgnoreCase) })
            }
        }
        AfterEach { $script:TStylesDataRoot = $script:savedRoot }

        It 'takes it before the first .bak, and says so once' {
            $first = Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok 6>&1 | Out-String -Width 500
            [System.IO.File]::WriteAllText($script:p, '{"second":true}')
            $second = Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok 6>&1 | Out-String -Width 500

            @(& $script:kept).Count | Should -Be 1
            ([System.IO.File]::ReadAllBytes(@(& $script:kept)[0]) -join ',') | Should -Be ($script:bytes -join ',') `
                -Because 'the first copy is the file from before the first write, and the second write leaves it alone'
            [System.IO.File]::ReadAllText("$script:p.bak") | Should -BeExactly '{"second":true}'
            $first.Contains('Kept a copy of settings.json as it was before this change:') | Should -BeTrue -Because $first
            $second.Contains('Kept a copy') | Should -BeFalse -Because $second
        }

        It '-From rolls .bak and takes the first copy from that file, byte for byte; -Quiet reports instead of printing' {
            $found = Join-Path $script:dir 'found.original'
            $foundBytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes('{"found":true}')
            [System.IO.File]::WriteAllBytes($found, $foundBytes)
            $report = @{}

            $printed = Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok -From $found -Quiet -Report $report 6>&1 | Out-String

            ([System.IO.File]::ReadAllBytes("$script:p.bak") -join ',') | Should -Be ($foundBytes -join ',') `
                -Because 'the picker''s Enter: the .bak is the file as it found it, a BOM included'
            @(& $script:kept).Count | Should -Be 1
            ([System.IO.File]::ReadAllBytes(@(& $script:kept)[0]) -join ',') | Should -Be ($foundBytes -join ',') `
                -Because 'the first copy too: the file on disk holds the last preview by then'
            $report.KeptCopy.Status | Should -Be 'taken'
            $report.KeptCopy.Path | Should -Be @(& $script:kept)[0]
            $printed.Trim() | Should -BeNullOrEmpty -Because 'the picker commits before its screen clear; the line is said after it, from the report'
        }

        It '-Quiet hands a failed first copy to -Report instead of printing it' {
            Mock Save-WTSettingsKeptCopy { @{ Status = 'failed'; Path = $null; Reason = 'denied' } }
            $report = @{}

            $printed = Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok -Quiet -Report $report 6>&1 | Out-String

            $report.KeptCopy.Status | Should -Be 'failed'
            $report.KeptCopy.Reason | Should -Be 'denied'
            $printed.Trim() | Should -BeNullOrEmpty
        }

        It 'reports the first copy even when the .bak cannot be written after it' {
            # The first copy is [System.IO.File]; only the .bak goes through
            # Copy-Item, so this fails the .bak alone.
            Mock Copy-Item { throw 'disk full' }
            $report = @{}

            { Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok -Quiet -Report $report } | Should -Throw
            $report.KeptCopy.Status | Should -Be 'taken' -Because 'the copy exists, so the user is told, even though the .bak failed after it'
        }

        It 'prints a copy taken in Gray and a failure in Yellow' {
            Mock Write-Host {}
            Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object".StartsWith('Kept a copy of settings.json') -and $ForegroundColor -eq 'Gray' }

            Mock Save-WTSettingsKeptCopy { @{ Status = 'failed'; Path = $null; Reason = 'denied' } }
            Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object".StartsWith('Warning: could not keep a copy') -and $ForegroundColor -eq 'Yellow' }
        }

        It 'still rolls .bak when the first copy fails' {
            Mock Save-WTSettingsKeptCopy { @{ Status = 'failed'; Path = $null; Reason = 'denied' } }

            $out = Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok 6>&1 | Out-String -Width 500

            [System.IO.File]::Exists("$script:p.bak") | Should -BeTrue
            $out.Contains('could not keep a copy of settings.json before this change (denied)') | Should -BeTrue -Because $out
        }
    }
}

Describe 'the first copy survives the commands after it' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:saved = @{ M = $script:TStylesModuleRoot; D = $script:TStylesDataRoot; C = $script:TStylesCurrent }
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            [void][System.IO.Directory]::CreateDirectory($sand)
            $script:TStylesDataRoot = Join-Path $sand 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:TStylesCurrent  = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $enc = [System.Text.UTF8Encoding]::new($false)
            foreach ($s in @(@{ N = 'probe'; O = 85 }, @{ N = 'probe2'; O = 70 })) {
                $dir = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $s.N
                [void][System.IO.Directory]::CreateDirectory($dir)
                [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), ('{{"name":"{0}","background":"#101010","foreground":"#f0f0f0"}}' -f $s.N), $enc)
                [System.IO.File]::WriteAllText((Join-Path $dir 'theme.json'), ('{{"colorScheme":"{0}","opacity":{1}}}' -f $s.N, $s.O), $enc)
            }

            $script:dir = $sand
            $script:p = Join-Path $sand 'settings.json'
            $pre = @('{', '  // mine', '  "profiles": { "list": [ { "guid": "{a}", "name": "PowerShell", "colorScheme": "Campbell" } ] }', '}') -join "`n"
            $script:bytes = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes($pre)
            [System.IO.File]::WriteAllBytes($script:p, $script:bytes)

            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Find-WTSettingsPath { $script:p }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-CurrentWTProfileName { 'PowerShell' }
            Mock Get-StyleBundledBackground { $null }
            Mock Test-InteractiveConsole { $false }
            Mock Write-Host {}
        }
        AfterEach {
            $script:TStylesModuleRoot = $script:saved.M; $script:TStylesDataRoot = $script:saved.D; $script:TStylesCurrent = $script:saved.C
        }

        It 'apply, apply, reset: one copy, still the file before the first apply' {
            Apply-StyleDirect -StyleName 'probe' -Target 'PowerShell'
            Apply-StyleDirect -StyleName 'probe2' -Target 'PowerShell'
            Reset-StyleDirect -Target 'PowerShell'

            $kept = @([System.IO.Directory]::GetFiles($script:dir) | Where-Object {
                [System.IO.Path]::GetFileName($_).StartsWith('settings.json.bak-', [System.StringComparison]::OrdinalIgnoreCase) })
            $kept.Count | Should -Be 1
            ([System.IO.File]::ReadAllBytes($kept[0]) -join ',') | Should -Be ($script:bytes -join ',')
            $text = [System.IO.File]::ReadAllText($kept[0])
            $text | Should -Match '// mine' -Because 'the comments every write drops are still in the copy'
            $text | Should -Match '"colorScheme": "Campbell"' -Because 'and so is the scheme the user had'
            [System.IO.File]::ReadAllText($script:p) | Should -Not -Match '// mine' `
                -Because 'control: the writes really did drop the comments from the live file'
        }
    }
}
