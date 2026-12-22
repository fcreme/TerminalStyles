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

        It 'leaves nothing behind that would block the next copy when it fails' {
            Mock Get-Date { [datetime]'2026-12-22T10:15:00' }
            # A directory with the final name: the copy to the temporary name
            # works, and the move onto the final name then fails.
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
            Get-WTSettingsKeptCopyNote -Result $taken -By picker | Should -BeExactly `
                '  Kept a copy of settings.json as the picker found it, beside it: settings.json.bak-1'
            Get-WTSettingsKeptCopyNote -Result $failed | Should -BeExactly `
                'Warning: could not keep a copy of settings.json before this change (denied); tstyles tries again the next time it writes the file.'
            Get-WTSettingsKeptCopyNote -Result $failed -By tuner | Should -BeExactly `
                '  ! Could not keep a copy of settings.json as the tuner found it (denied)'
            Get-WTSettingsKeptCopyNote -Result @{ Status = 'exists'; Path = $null; Reason = $null } | Should -BeNullOrEmpty
            Get-WTSettingsKeptCopyNote -Result @{ Status = 'none'; Path = $null; Reason = $null } -By creator | Should -BeNullOrEmpty
        }
    }
}

Describe 'Save-SettingsBackup takes the first copy' {
    InModuleScope TerminalStyles {
        BeforeEach {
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

        It '-From rolls .bak from that file and takes no first copy' {
            $found = Join-Path $script:dir 'found.original'
            [System.IO.File]::WriteAllText($found, 'found')

            Save-SettingsBackup -Path $script:p -ResolvedTarget $script:ok -From $found -Quiet

            [System.IO.File]::ReadAllText("$script:p.bak") | Should -BeExactly 'found'
            @(& $script:kept).Count | Should -Be 0 -Because 'the picker took the first copy as it opened; the file on disk holds a preview'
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
