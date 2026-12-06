# Pester 5 tests for staged.json: the stamp that records which release and style
# each group of staged copies came from, and the pure rule that says it is stale.
# Spec: docs/superpowers/specs/2026-11-28-shell-staged-copies-design.md, sections
# 1 and 2.
#
# Every test that can reach the data root points it at $TestDrive: the staging
# functions now write staged.json there, and tests/Zz-RealStateUntouched.Tests.ps1
# fingerprints the real one.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'staged.json' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedDataRoot   = $script:TStylesDataRoot
            $script:savedModuleRoot = $script:TStylesModuleRoot
            $script:savedCurrent    = $script:TStylesCurrent
            $script:TStylesDataRoot = $TestDrive
            $script:TStylesCurrent  = Join-Path $TestDrive 'current-style.ps1'
            $script:stampPath = Join-Path $TestDrive 'staged.json'
            if (Test-Path -LiteralPath $script:stampPath) { Remove-Item -LiteralPath $script:stampPath -Force }
            $script:repo = Split-Path (Split-Path (Get-Module TerminalStyles).Path -Parent) -Parent
            if (-not (Test-Path -LiteralPath (Join-Path $script:repo 'TerminalStyles.psd1'))) {
                $script:repo = Split-Path (Get-Module TerminalStyles).Path -Parent
            }
            # A data root of the case's own, for one that plants a copy.
            $script:ownRoot = {
                param($Name)
                $script:TStylesDataRoot = Join-Path $TestDrive $Name
                $script:TStylesCurrent  = Join-Path $script:TStylesDataRoot 'current-style.ps1'
                [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            }
            $script:newId = {
                param($Version, $Commit = $null)
                [pscustomobject]@{ Version = [version]$Version; Commit = $Commit; Root = 'r' }
            }
            $script:newStamp = {
                param($Version, $Commit = $null)
                [pscustomobject]@{ module = [pscustomobject]@{ version = $Version; commit = $Commit; root = 'x' } }
            }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedDataRoot
            $script:TStylesModuleRoot = $script:savedModuleRoot
            $script:TStylesCurrent    = $script:savedCurrent
        }

        Describe 'Test-StagedCopiesStale' {
            It '<Name>' -ForEach @(
                @{ Name = 'no stamp and copies exist is stale';           Stamp = $null; Ver = '0.10.1'; Commit = $null; Any = $true;  Expected = $true }
                @{ Name = 'no stamp and no copies is not stale';          Stamp = $null; Ver = '0.10.1'; Commit = $null; Any = $false; Expected = $false }
                @{ Name = 'running newer than stamp is stale';            Stamp = @{ v = '0.10.0'; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $true }
                @{ Name = 'running older than stamp is not stale';        Stamp = @{ v = '0.10.2'; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $false }
                @{ Name = 'same version from another root is not stale';  Stamp = @{ v = '0.10.1'; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $false }
                @{ Name = 'same version, different bootstrap commit is stale'; Stamp = @{ v = '0.10.1'; c = 'aaa' }; Ver = '0.10.1'; Commit = 'bbb'; Any = $true; Expected = $true }
                @{ Name = 'same version, same commit is not stale';       Stamp = @{ v = '0.10.1'; c = 'aaa' }; Ver = '0.10.1'; Commit = 'aaa'; Any = $true; Expected = $false }
                @{ Name = 'commit compare is case sensitive';             Stamp = @{ v = '0.10.1'; c = 'AAA' }; Ver = '0.10.1'; Commit = 'aaa'; Any = $true; Expected = $true }
                @{ Name = 'a stamp version with a suffix is stale';       Stamp = @{ v = '0.10.1-beta'; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $true }
                @{ Name = 'an empty stamp version is stale';              Stamp = @{ v = ''; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $true }
                @{ Name = 'a numeric stamp version is stale';             Stamp = @{ v = 10; c = $null }; Ver = '0.10.1'; Commit = $null; Any = $true; Expected = $true }
            ) {
                $stamp = if ($null -eq $Stamp) { $null } else { & $script:newStamp $Stamp.v $Stamp.c }
                Test-StagedCopiesStale -Stamp $stamp -Identity (& $script:newId $Ver $Commit) -AnyCopyExists $Any |
                    Should -Be $Expected
            }

            It 'a stamp with no module member is stale' {
                $stamp = [pscustomobject]@{ shell = [pscustomobject]@{ style = 'eva'; keepPrompt = $false } }
                Test-StagedCopiesStale -Stamp $stamp -Identity (& $script:newId '0.10.1') -AnyCopyExists $false |
                    Should -BeTrue
            }

            It 'a stamp whose module is not an object is stale' {
                $stamp = [pscustomobject]@{ module = 'nope' }
                Test-StagedCopiesStale -Stamp $stamp -Identity (& $script:newId '0.10.1') -AnyCopyExists $true |
                    Should -BeTrue
            }
        }

        Describe 'Read-StagedStamp' {
            It 'is $null when the file is missing' {
                Read-StagedStamp | Should -BeNullOrEmpty
            }

            It 'is $null for <Name>' -ForEach @(
                @{ Name = 'an empty file';      Text = '' }
                @{ Name = 'an empty array';     Text = '[]' }
                @{ Name = 'a JSON string';      Text = '"text"' }
                @{ Name = 'a JSON number';      Text = '7' }
                @{ Name = 'a non-empty array';  Text = '[{"a":1}]' }
                @{ Name = 'unparseable text';   Text = '{bad' }
            ) {
                [System.IO.File]::WriteAllText($script:stampPath, $Text)
                Read-StagedStamp | Should -BeNullOrEmpty
            }

            It 'reads an object with an unknown member and keeps its shell.style' {
                [System.IO.File]::WriteAllText($script:stampPath,
                    '{"future":{"x":1},"shell":{"style":"eva","keepPrompt":true}}')
                $stamp = Read-StagedStamp
                $stamp | Should -Not -BeNullOrEmpty
                $stamp.shell.style | Should -Be 'eva'
            }
        }

        Describe 'Update-StagedStamp' {
            It 'writes shell as {style, keepPrompt} with the running version in module' {
                Update-StagedStamp -Group shell -StyleName eva -KeepPrompt
                $stamp = Read-StagedStamp
                $stamp.shell.style | Should -Be 'eva'
                $stamp.shell.keepPrompt | Should -BeTrue
                $stamp.module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
            }

            It 'records the sha256 of the copy <Group> describes' -ForEach @(
                @{ Group = 'shell'; File = 'current-style.osc' }
                @{ Group = 'pwsh';  File = 'current-style.ps1' }
            ) {
                # 'abc' and its published SHA-256, so a wrong algorithm, a wrong
                # file or the wrong case all show.
                & $script:ownRoot "sha-$Group"
                [System.IO.File]::WriteAllText((Join-Path $script:TStylesDataRoot $File), 'abc')
                Update-StagedStamp -Group $Group -StyleName eva
                (Read-StagedStamp).$Group.sha256 | Should -BeExactly 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
            }

            It 'records a null sha256 for <Group> when its copy is <Name>' -ForEach @(
                @{ Group = 'shell'; Name = 'absent';     File = 'current-style.osc'; Make = $false }
                @{ Group = 'pwsh';  Name = 'absent';     File = 'current-style.ps1'; Make = $false }
                @{ Group = 'shell'; Name = 'unreadable'; File = 'current-style.osc'; Make = $true }
                @{ Group = 'pwsh';  Name = 'unreadable'; File = 'current-style.ps1'; Make = $true }
            ) {
                & $script:ownRoot "null-$Group-$Name"
                # A directory where the file should be: it exists, and reading it
                # as a file fails on every OS.
                if ($Make) { [void][System.IO.Directory]::CreateDirectory((Join-Path $script:TStylesDataRoot $File)) }
                { Update-StagedStamp -Group $Group -StyleName eva } | Should -Not -Throw
                $member = (Read-StagedStamp).$Group
                $member.style | Should -Be 'eva' -Because 'the rest of the group is still recorded'
                $member.PSObject.Properties.Name | Should -Contain 'sha256'
                $null -eq $member.sha256 | Should -BeTrue
            }

            It 'writes the file as UTF-8 without a BOM' {
                Update-StagedStamp -Group pwsh -StyleName eva
                $bytes = [System.IO.File]::ReadAllBytes($script:stampPath)
                $bytes[0] | Should -Be ([byte][char]'{')
            }

            It 'keeps the shell member through a later pwsh write' {
                Update-StagedStamp -Group shell -StyleName eva -KeepPrompt
                Update-StagedStamp -Group pwsh -StyleName sober
                $stamp = Read-StagedStamp
                $stamp.shell.style | Should -Be 'eva'
                $stamp.shell.keepPrompt | Should -BeTrue
                $stamp.pwsh.style | Should -Be 'sober'
                $stamp.pwsh.keepPrompt | Should -BeFalse
            }

            It 'keeps a member from a newer release it does not know' {
                [System.IO.File]::WriteAllText($script:stampPath, '{"future":{"x":1}}')
                Update-StagedStamp -Group shell -StyleName eva
                (Read-StagedStamp).future.x | Should -Be 1
            }

            It 'writes module from a given identity' {
                Update-StagedStamp -Group module -Identity ([pscustomobject]@{ Version = [version]'9.8.7'; Commit = 'abc'; Root = 'somewhere' })
                $module = (Read-StagedStamp).module
                $module.version | Should -Be '9.8.7'
                $module.commit | Should -Be 'abc'
                $module.root | Should -Be 'somewhere'
            }

            It 'a bound -Identity $null removes module and keeps the other members' {
                Update-StagedStamp -Group shell -StyleName eva
                (Read-StagedStamp).module | Should -Not -BeNullOrEmpty -Because 'the fixture must plant module'
                Update-StagedStamp -Group module -Identity $null
                $stamp = Read-StagedStamp
                $stamp.PSObject.Properties.Name | Should -Not -Contain 'module'
                $stamp.shell.style | Should -Be 'eva'
            }

            It 'an unbound -Identity stamps the running module' {
                Update-StagedStamp -Group module
                (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
            }

            It 'does not throw when the data root cannot exist' {
                $blocker = Join-Path $TestDrive 'a-file'
                [System.IO.File]::WriteAllText($blocker, 'x')
                $script:TStylesDataRoot = Join-Path $blocker 'data'
                { Update-StagedStamp -Group shell -StyleName eva } | Should -Not -Throw
                Test-Path -LiteralPath (Join-Path $blocker 'data') | Should -BeFalse -Because 'the write must really have been impossible'
            }
        }

        Describe 'the staging functions stamp what they staged' {
            BeforeEach {
                $script:styleDirs = Join-Path $script:repo 'styles'
            }

            It 'Set-ShellStyleState records shell = {eva, true}' {
                $dir = Join-Path $script:styleDirs 'eva'
                $scheme = Get-Content -LiteralPath (Join-Path $dir 'scheme.json') -Raw | ConvertFrom-Json
                Set-ShellStyleState -StyleName eva -StyleDir $dir -Scheme $scheme -KeepPrompt | Should -Be 'ok'
                $stamp = Read-StagedStamp
                $stamp.shell.style | Should -Be 'eva'
                $stamp.shell.keepPrompt | Should -BeTrue
            }

            It 'Set-CurrentStylePrompt records pwsh = {sober, false}' {
                $result = Set-CurrentStylePrompt -StyleDir (Join-Path $script:styleDirs 'sober')
                $result.Status | Should -Not -Be 'failed'
                $stamp = Read-StagedStamp
                $stamp.pwsh.style | Should -Be 'sober'
                $stamp.pwsh.keepPrompt | Should -BeFalse
            }

            It 'Set-CurrentStylePrompt leaves pwsh unchanged when the copy fails' {
                Update-StagedStamp -Group pwsh -StyleName old
                # A destination under a file: the copy cannot succeed on any OS.
                $blocker = Join-Path $TestDrive 'a-file'
                [System.IO.File]::WriteAllText($blocker, 'x')
                $script:TStylesCurrent = Join-Path (Join-Path $blocker 'sub') 'current-style.ps1'
                $result = Set-CurrentStylePrompt -StyleDir (Join-Path $script:styleDirs 'sober')
                $result.Status | Should -Be 'failed'
                (Read-StagedStamp).pwsh.style | Should -Be 'old'
            }

            It 'Sync-ShellRuntime returning ok writes module' {
                Sync-ShellRuntime | Should -Be 'ok'
                (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
            }

            It 'Sync-ShellRuntime leaves the stamp alone when it fails' {
                Mock Copy-ShellFileAsLf { throw 'disk full' }
                Sync-ShellRuntime | Should -Be 'failed'
                Test-Path -LiteralPath $script:stampPath | Should -BeFalse
            }

            It 'a failed copy leaves an existing shell member unchanged' {
                Update-StagedStamp -Group shell -StyleName old -KeepPrompt
                Mock Copy-ShellFileAsLf { throw 'disk full' }
                $dir = Join-Path $script:styleDirs 'eva'
                $scheme = Get-Content -LiteralPath (Join-Path $dir 'scheme.json') -Raw | ConvertFrom-Json
                Set-ShellStyleState -StyleName eva -StyleDir $dir -Scheme $scheme | Should -Be 'failed'
                $stamp = Read-StagedStamp
                $stamp.shell.style | Should -Be 'old'
                $stamp.shell.keepPrompt | Should -BeTrue
            }
        }

        Describe 'Get-RunningModuleIdentity' {
            It 'reports the version in TerminalStyles.psd1' {
                $expected = (Import-PowerShellDataFile -LiteralPath (Join-Path $script:repo 'TerminalStyles.psd1')).ModuleVersion
                (Get-RunningModuleIdentity).Version | Should -Be ([version]$expected)
            }

            It 'falls back to the psd1 under the module root outside a module' {
                # apply.ps1 dot-sources tstyles.ps1 with no module, so the
                # fallback is the only source there. Exercised by a bare script.
                $expected = (Import-PowerShellDataFile -LiteralPath (Join-Path $script:repo 'TerminalStyles.psd1')).ModuleVersion
                $fn = ${function:Get-RunningModuleIdentity}.ToString()
                $bare = [scriptblock]::Create($fn)
                (& $bare).Version | Should -Be ([version]$expected)
            }

            It 'reads the commit from .installed-sha on a bootstrap install, fresh each call' {
                Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
                $root = Join-Path $TestDrive 'boot'
                [void][System.IO.Directory]::CreateDirectory($root)
                [System.IO.File]::WriteAllText((Join-Path $root '.installed-sha'), "abc123`n")
                $script:TStylesModuleRoot = $root
                $id = Get-RunningModuleIdentity
                $id.Commit | Should -Be 'abc123'
                $id.Root | Should -Be $root
                [System.IO.File]::WriteAllText((Join-Path $root '.installed-sha'), "def456`n")
                (Get-RunningModuleIdentity).Commit | Should -Be 'def456'
            }

            It 'has no commit on a PSResourceGet install' {
                Mock Get-TerminalStylesInstallKind { 'PSResourceGet' }
                $root = Join-Path $TestDrive 'gallery'
                [void][System.IO.Directory]::CreateDirectory($root)
                [System.IO.File]::WriteAllText((Join-Path $root '.installed-sha'), "abc123`n")
                $script:TStylesModuleRoot = $root
                (Get-RunningModuleIdentity).Commit | Should -BeNullOrEmpty
            }
        }
    }
}

Describe 'Invoke-StagedCopiesRefresh' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedDataRoot   = $script:TStylesDataRoot
            $script:savedModuleRoot = $script:TStylesModuleRoot
            $script:savedCurrent    = $script:TStylesCurrent
            $script:savedFailed     = $script:TStylesStagedRefreshFailed
            $script:savedError      = $script:TStylesShellStagingError
            $script:TStylesDataRoot = Join-Path $TestDrive 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:TStylesCurrent  = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $script:TStylesStagedRefreshFailed = $false
            $script:fakeHome = Join-Path $TestDrive 'home'
            [void][System.IO.Directory]::CreateDirectory($script:fakeHome)
            $script:repo = Split-Path (Split-Path (Get-Module TerminalStyles).Path -Parent) -Parent
            if (-not (Test-Path -LiteralPath (Join-Path $script:repo 'TerminalStyles.psd1'))) {
                $script:repo = Split-Path (Get-Module TerminalStyles).Path -Parent
            }
            Mock Test-ModuleRootIsCheckout { $false }

            $script:file = @{
                runtime = Join-Path $script:TStylesDataRoot 'tstyles.sh'
                shim    = Join-Path $script:TStylesDataRoot 'tstyles-cli.ps1'
                osc     = Join-Path $script:TStylesDataRoot 'current-style.osc'
                prompt  = Join-Path $script:TStylesDataRoot 'current-prompt.sh'
                ps      = Join-Path $script:TStylesDataRoot 'current-style.ps1'
                stamp   = Join-Path $script:TStylesDataRoot 'staged.json'
            }
            # Every copy, staged by the real functions, then the stamp aged to
            # 0.0.1 to look like the previous release wrote it.
            $script:build = {
                $eva = Join-Path (Join-Path $script:repo 'styles') 'eva'
                $scheme = Get-Content -LiteralPath (Join-Path $eva 'scheme.json') -Raw | ConvertFrom-Json
                Set-CurrentStyleRecord -StyleName eva -Kind 'WezTerm'
                Set-ShellStyleState -StyleName eva -StyleDir $eva -Scheme $scheme | Should -Be 'ok'
                (Set-CurrentStylePrompt -StyleDir $eva).Status | Should -Be 'installed'
            }
            $script:age = {
                $raw = [System.IO.File]::ReadAllText($script:file.stamp) | ConvertFrom-Json
                $raw.module.version = '0.0.1'
                [System.IO.File]::WriteAllText($script:file.stamp, ($raw | ConvertTo-Json -Depth 5))
            }
            # Stale bytes in every copy, as an older release that STAMPS would
            # have left them: the stamp's fingerprints are the stale copies' own,
            # so the refresh still trusts its groups. Hashed here rather than
            # through the module, so a fingerprint the module gets wrong shows.
            $script:corrupt = {
                foreach ($k in 'runtime', 'shim', 'osc', 'prompt', 'ps') {
                    if (Test-Path -LiteralPath $script:file[$k]) { [System.IO.File]::WriteAllText($script:file[$k], 'old') }
                }
                & $script:restamp
            }
            $script:sha = {
                param($Path)
                $sha = [System.Security.Cryptography.SHA256]::Create()
                try { -join ($sha.ComputeHash([System.IO.File]::ReadAllBytes($Path)) | ForEach-Object { $_.ToString('x2') }) }
                finally { $sha.Dispose() }
            }
            $script:restamp = {
                $raw = [System.IO.File]::ReadAllText($script:file.stamp) | ConvertFrom-Json
                $raw.shell | Add-Member -NotePropertyName sha256 -NotePropertyValue (& $script:sha $script:file.osc) -Force
                $raw.pwsh  | Add-Member -NotePropertyName sha256 -NotePropertyValue (& $script:sha $script:file.ps) -Force
                [System.IO.File]::WriteAllText($script:file.stamp, ($raw | ConvertTo-Json -Depth 5))
            }
            # What a release that does not stamp (0.10.0 and older) leaves when it
            # applies umbrella: the record and the copies move, staged.json does
            # not. Its own text in the copies, so "left alone", "rewritten as
            # umbrella" and "put back to eva" are three different results.
            $script:applyUnstamped = {
                param([string]$Kind)
                Set-CurrentStyleRecord -StyleName umbrella -Kind $Kind
                foreach ($k in 'osc', 'prompt', 'ps') {
                    [System.IO.File]::WriteAllText($script:file[$k], 'umbrella from 0.10.0')
                }
            }
            $script:source = {
                param($Style, $Name)
                Join-Path (Join-Path (Join-Path $script:repo 'styles') $Style) $Name
            }
            $script:lfText = { param($Path) ([System.IO.File]::ReadAllText($Path)) -replace "`r`n", "`n" }
            $script:text = { param($Path) [System.IO.File]::ReadAllText($Path) }
            $script:bytes = { param($Path) [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path)) }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedDataRoot
            $script:TStylesModuleRoot = $script:savedModuleRoot
            $script:TStylesCurrent    = $script:savedCurrent
            $script:TStylesStagedRefreshFailed = $script:savedFailed
            $script:TStylesShellStagingError   = $script:savedError
        }

        It 'returns skipped in a source checkout and touches nothing' {
            & $script:build; & $script:age; & $script:corrupt
            $before = @{}
            foreach ($k in $script:file.Keys) { $before[$k] = & $script:bytes $script:file[$k] }
            Mock Test-ModuleRootIsCheckout { $true }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'skipped'
            foreach ($k in $script:file.Keys) { (& $script:bytes $script:file[$k]) | Should -Be $before[$k] -Because $k }
        }

        It 'returns current, and writes nothing, when the stamp matches' {
            & $script:build
            $old = [datetime]'2001-01-01'
            foreach ($k in $script:file.Keys) { [System.IO.File]::SetLastWriteTimeUtc($script:file[$k], $old) }
            Mock Get-AvailableStyles { throw 'must not list styles' }
            Mock Get-ShellRcRemovalCandidate { throw 'must not read rc files' }
            Mock Get-StagedGroupFingerprint { throw 'must not hash a copy' }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'current'
            Should -Invoke Get-StagedGroupFingerprint -Times 0 -Exactly
            foreach ($k in $script:file.Keys) {
                [System.IO.File]::GetLastWriteTimeUtc($script:file[$k]) | Should -Be $old -Because $k
            }
        }

        It 'rewrites the runtime, the shim and the style copies from the running module' {
            & $script:build; & $script:age; & $script:corrupt
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $lf = { param($Path) ([System.IO.File]::ReadAllText($Path)) -replace "`r`n", "`n" }
            (& $script:text $script:file.runtime) | Should -Be (& $lf (Join-Path (Join-Path $script:repo 'shell') 'tstyles.sh'))
            (& $script:text $script:file.prompt) | Should -Be (& $lf (Join-Path (Join-Path (Join-Path $script:repo 'styles') 'eva') 'prompt.sh'))
            (& $script:bytes $script:file.ps) | Should -Be (& $script:bytes (Join-Path (Join-Path (Join-Path $script:repo 'styles') 'eva') 'profile.ps1'))
            (& $script:text $script:file.shim) | Should -Not -Be 'old'
            (& $script:text $script:file.osc) | Should -Not -Be 'old'
            (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
        }

        It 'creates no copy that was absent: <Name>' -ForEach @(
            @{ Name = 'tstyles.sh and the shim'; Remove = @('runtime', 'shim') }
            @{ Name = 'current-style.osc';       Remove = @('osc') }
            @{ Name = 'current-prompt.sh';       Remove = @('prompt') }
            @{ Name = 'current-style.ps1';       Remove = @('ps') }
        ) {
            & $script:build; & $script:age; & $script:corrupt
            foreach ($k in $Remove) { Remove-Item -LiteralPath $script:file[$k] -Force }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            foreach ($k in $Remove) { Test-Path -LiteralPath $script:file[$k] | Should -BeFalse -Because $k }
        }

        It 'keeps a kept prompt kept' {
            & $script:build
            Update-StagedStamp -Group shell -StyleName eva -KeepPrompt
            Remove-Item -LiteralPath $script:file.prompt -Force
            & $script:age
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            Test-Path -LiteralPath $script:file.prompt | Should -BeFalse
        }

        It 'does not delete a prompt copy the stamp says is kept' {
            & $script:build
            Update-StagedStamp -Group shell -StyleName eva -KeepPrompt
            [System.IO.File]::WriteAllText($script:file.prompt, 'mine')
            & $script:age
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.prompt) | Should -Be 'mine'
        }

        It 'does not delete current-style.ps1 when the pwsh group keeps its prompt' {
            & $script:build
            # Written first: the stamp has to be this copy's own, or the group is
            # not trusted and its keepPrompt is never read.
            [System.IO.File]::WriteAllText($script:file.ps, 'mine')
            Update-StagedStamp -Group pwsh -StyleName eva -KeepPrompt
            & $script:age
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.ps) | Should -Be 'mine'
        }

        It 'infers from the record on the first run' {
            & $script:build; & $script:corrupt
            Remove-Item -LiteralPath $script:file.stamp -Force
            Set-CurrentStyleRecord -StyleName eva -Kind 'WezTerm'
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $eva = Join-Path (Join-Path $script:repo 'styles') 'eva'
            (& $script:bytes $script:file.ps) | Should -Be (& $script:bytes (Join-Path $eva 'profile.ps1'))
            (& $script:text $script:file.prompt) | Should -Not -Be 'old'
            $stamp = Read-StagedStamp
            $stamp.shell.style | Should -Be 'eva'
            $stamp.pwsh.style | Should -Be 'eva'
        }

        It 'leaves current-style.ps1 alone on the first run after a Windows Terminal apply' {
            & $script:build; & $script:corrupt
            Remove-Item -LiteralPath $script:file.stamp -Force
            Set-CurrentStyleRecord -StyleName eva -Kind 'WindowsTerminal'
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.ps) | Should -Be 'old'
            (& $script:text $script:file.prompt) | Should -Not -Be 'old'
            (Read-StagedStamp).PSObject.Properties.Name | Should -Not -Contain 'pwsh'
        }

        It 'does not put back a style an unstamping release replaced: the record''s style is staged' {
            # 1. 0.10.0 applied eva, and 2. 0.10.1's refresh stamped it.
            & $script:build; & $script:age
            # 3. A tab still holding 0.10.0 applies umbrella and does not stamp.
            & $script:applyUnstamped -Kind 'WezTerm'
            (Read-StagedStamp).shell.style | Should -Be 'eva' -Because 'the stamp has to be the stale one'
            # 4. The next release's refresh.
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $scheme = Get-Content -LiteralPath (& $script:source umbrella 'scheme.json') -Raw | ConvertFrom-Json
            (& $script:text $script:file.osc) | Should -BeExactly (Get-SchemeOscPacket -Scheme $scheme)
            (& $script:text $script:file.prompt) | Should -BeExactly (& $script:lfText (& $script:source umbrella 'prompt.sh'))
            (& $script:bytes $script:file.ps) | Should -Be (& $script:bytes (& $script:source umbrella 'profile.ps1'))
            $stamp = Read-StagedStamp
            $stamp.shell.style | Should -Be 'umbrella'
            $stamp.pwsh.style | Should -Be 'umbrella'
        }

        It 'leaves a current-style.ps1 the stamp does not describe alone after a Windows Terminal apply' {
            & $script:build; & $script:age
            & $script:applyUnstamped -Kind 'WindowsTerminal'
            $before = & $script:bytes $script:file.ps
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:bytes $script:file.ps) | Should -Be $before
            (Read-StagedStamp).pwsh.style | Should -Be 'eva' -Because 'nothing staged that copy, so nothing stamps it'
        }

        It 'does not trust a group whose fingerprint is <Name>' -ForEach @(
            @{ Name = 'missing';      Edit = { param($g) $g.PSObject.Properties.Remove('sha256') } }
            @{ Name = 'null';         Edit = { param($g) $g | Add-Member -NotePropertyName sha256 -NotePropertyValue $null -Force } }
            @{ Name = 'empty';        Edit = { param($g) $g | Add-Member -NotePropertyName sha256 -NotePropertyValue '' -Force } }
            @{ Name = 'not a string'; Edit = { param($g) $g | Add-Member -NotePropertyName sha256 -NotePropertyValue 7 -Force } }
        ) {
            & $script:build; & $script:age
            Set-CurrentStyleRecord -StyleName umbrella -Kind 'WezTerm'
            $raw = [System.IO.File]::ReadAllText($script:file.stamp) | ConvertFrom-Json
            foreach ($g in 'shell', 'pwsh') { & $Edit $raw.$g }
            [System.IO.File]::WriteAllText($script:file.stamp, ($raw | ConvertTo-Json -Depth 5))
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.prompt) | Should -BeExactly (& $script:lfText (& $script:source umbrella 'prompt.sh'))
            (& $script:bytes $script:file.ps) | Should -Be (& $script:bytes (& $script:source umbrella 'profile.ps1'))
        }

        It 'stages the stamp''s style, not the record''s, while the copies are the ones it describes' {
            # The other side of the fingerprint. On Windows Terminal the record
            # can name a style applied to a non-PowerShell profile.
            & $script:build; & $script:age; & $script:corrupt
            Set-CurrentStyleRecord -StyleName umbrella -Kind 'WindowsTerminal'
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.prompt) | Should -BeExactly (& $script:lfText (& $script:source eva 'prompt.sh'))
            (& $script:bytes $script:file.ps) | Should -Be (& $script:bytes (& $script:source eva 'profile.ps1'))
        }

        It 'refreshes only the runtime when the recorded style is <Name>' -ForEach @(
            @{ Name = 'gone';   Style = 'nosuch' }
            @{ Name = 'broken'; Style = 'broken' }
        ) {
            & $script:build; & $script:age; & $script:corrupt
            $broken = Join-Path (Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'broken') 'scheme.json'
            [void][System.IO.Directory]::CreateDirectory((Split-Path $broken -Parent))
            [System.IO.File]::WriteAllText($broken, '{bad')
            # Both files the groups would stage, so the never-delete guards do
            # not skip them and only the unreadable-style check keeps this style
            # out of the copies.
            $evaDir = Join-Path (Join-Path $script:repo 'styles') 'eva'
            foreach ($f in 'prompt.sh', 'profile.ps1') {
                Copy-Item -LiteralPath (Join-Path $evaDir $f) -Destination (Join-Path (Split-Path $broken -Parent) $f)
            }
            $raw = [System.IO.File]::ReadAllText($script:file.stamp) | ConvertFrom-Json
            $raw.shell.style = $Style
            $raw.pwsh.style = $Style
            [System.IO.File]::WriteAllText($script:file.stamp, ($raw | ConvertTo-Json -Depth 5))
            $status = $null
            $thrown = $null
            try { $status = Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome } catch { $thrown = $_ }
            $thrown | Should -BeNullOrEmpty
            $status | Should -Be 'refreshed'
            (& $script:text $script:file.runtime) | Should -Not -Be 'old'
            (& $script:text $script:file.prompt) | Should -Be 'old'
            (& $script:text $script:file.osc) | Should -Be 'old'
            (& $script:text $script:file.ps) | Should -Be 'old'
            (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
        }

        It 'names a loader block with Windows line endings and writes no rc file' {
            & $script:build; & $script:age
            $rc = Join-Path $script:fakeHome '.zshrc'
            $crlf = (Get-ShellLoaderBlock) -replace "`r?`n", "`r`n"
            [System.IO.File]::WriteAllText($rc, "export A=1`n$crlf`n")
            $before = & $script:bytes $rc
            $script:lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:lines.Add([string]$Object) }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $hits = @($script:lines | Where-Object { $_.Contains($rc) })
            $hits.Count | Should -Be 1
            $hits[0] | Should -Match 'tstyles shell-init'
            $hits[0] | Should -Match 'Windows line endings'
            (& $script:bytes $rc) | Should -Be $before
        }

        It 'prints nothing about a clean loader block' {
            & $script:build; & $script:age
            [System.IO.File]::WriteAllText((Join-Path $script:fakeHome '.zshrc'), (Get-ShellLoaderBlock))
            $script:lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:lines.Add([string]$Object) }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $script:lines.Count | Should -Be 0
        }

        It 'puts the module fields back when a staging step fails, so the next command retries' {
            & $script:build; & $script:age
            Mock Set-ShellStyleState { 'failed' }
            Mock Show-ShellStagingFailure {}
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            Should -Invoke Show-ShellStagingFailure -Times 1 -Exactly -ParameterFilter { $Refresh -and $Status -eq 'failed' }
            (Read-StagedStamp).module.version | Should -Be '0.0.1'
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            Should -Invoke Set-ShellStyleState -Times 2 -Exactly
        }

        It 'shows one notice with the first failing reason, and still runs the later steps' {
            & $script:build; & $script:age; & $script:corrupt
            Mock Sync-ShellRuntime { $script:TStylesShellStagingError = 'disk full'; 'failed' }
            Mock Set-ShellStyleState { $script:TStylesShellStagingError = 'second'; 'failed' }
            $script:seen = @()
            Mock Show-ShellStagingFailure { $script:seen += $script:TStylesShellStagingError }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            $script:seen | Should -Be @('disk full')
            Should -Invoke Set-ShellStyleState -Times 1 -Exactly
            (& $script:text $script:file.ps) | Should -Not -Be 'old' -Because 'the pwsh group runs after a failed shell group'
        }

        It 'says tstyles.sh is missing from the module when there is no source' {
            & $script:build; Remove-Item -LiteralPath $script:file.stamp -Force
            $script:TStylesModuleRoot = Join-Path $TestDrive 'emptymodule'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesModuleRoot)
            $script:seen = @()
            Mock Show-ShellStagingFailure { $script:seen += $script:TStylesShellStagingError }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            $script:seen.Count | Should -Be 1
            $script:seen[0] | Should -Match 'tstyles\.sh is missing from the module'
        }

        It 'turns a throw into failed instead of letting it out' {
            & $script:build; & $script:age
            Mock Set-ShellStyleState { throw 'boom' }
            Mock Show-ShellStagingFailure {}
            $status = $null
            $thrown = $null
            try { $status = Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome } catch { $thrown = $_ }
            $thrown | Should -BeNullOrEmpty
            $status | Should -Be 'failed'
            Should -Invoke Show-ShellStagingFailure -Times 1 -Exactly
        }

        It 'a throw in the shell group does not hide the runtime failure or stop the pwsh group' {
            & $script:build; & $script:age; & $script:corrupt
            Mock Sync-ShellRuntime { $script:TStylesShellStagingError = 'disk full'; 'failed' }
            Mock Set-ShellStyleState { throw 'boom' }
            $script:seen = @()
            Mock Show-ShellStagingFailure { $script:seen += $script:TStylesShellStagingError }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            $script:seen | Should -Be @('disk full')
            (& $script:text $script:file.ps) | Should -Not -Be 'old' -Because 'step 3 runs after a throw in step 2'
            (Read-StagedStamp).module.version | Should -Be '0.0.1'
        }

        It 'a throw while checking rc files does not fail the refresh' {
            & $script:build; & $script:age; & $script:corrupt
            Mock Get-ShellRcRemovalCandidate { throw 'rc boom' }
            Mock Show-ShellStagingFailure {}
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            Should -Invoke Show-ShellStagingFailure -Times 0 -Exactly
            (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
            $script:TStylesStagedRefreshFailed | Should -BeFalse
        }

        It 'finds a Windows line ending block through a bound -ZDotDir' {
            & $script:build; & $script:age
            $zdot = Join-Path $TestDrive 'zdot'
            [void][System.IO.Directory]::CreateDirectory($zdot)
            $rc = Join-Path $zdot '.zshrc'
            [System.IO.File]::WriteAllText($rc, ((Get-ShellLoaderBlock) -replace "`r?`n", "`r`n"))
            $script:lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:lines.Add([string]$Object) }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome -ZDotDir $zdot | Should -Be 'refreshed'
            @($script:lines | Where-Object { $_.Contains($rc) }).Count | Should -Be 1
        }

        It 'prints the refresh notice with the release wording, and the apply wording without -Refresh' {
            $script:lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:lines.Add([string]$Object) }
            $script:TStylesShellStagingError = 'disk full'
            Show-ShellStagingFailure -Status failed -Refresh
            $refreshText = $script:lines -join "`n"
            $script:lines.Clear()
            Show-ShellStagingFailure -Status failed
            $applyText = $script:lines -join "`n"
            $refreshText | Should -Match 'release before this one'
            $refreshText | Should -Not -Match 'PREVIOUS style'
            $applyText | Should -Match 'PREVIOUS style'
            $applyText | Should -Not -Match 'release before this one'
        }

        It 'names current-style.ps1 in the notice when that copy could not be replaced' {
            & $script:build; & $script:age
            Mock Set-CurrentStylePrompt { [pscustomobject]@{ Status = 'failed'; Reason = 'could not be replaced: denied' } }
            $script:lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:lines.Add([string]$Object) }
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            ($script:lines -join "`n") | Should -Match 'current-style\.ps1 could not be replaced: denied'
        }

        It 'stamps the module when only current-style.ps1 exists and nothing else writes the stamp' {
            & $script:build
            foreach ($k in 'runtime', 'shim', 'osc', 'prompt', 'stamp') { Remove-Item -LiteralPath $script:file[$k] -Force }
            Set-CurrentStyleRecord -StyleName eva -Kind 'WindowsTerminal'
            [System.IO.File]::WriteAllText($script:file.ps, 'mine')
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            (& $script:text $script:file.ps) | Should -Be 'mine'
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'current'
        }

        It 'a failed refresh survives a successful apply step in the same session, and the next one clears it' {
            & $script:build; & $script:age
            $script:failSync = $true
            Mock Sync-ShellRuntime { if ($script:failSync) { $script:TStylesShellStagingError = 'disk full'; 'failed' } else { 'ok' } }
            Mock Show-ShellStagingFailure {}
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'failed'
            $script:TStylesStagedRefreshFailed | Should -BeTrue
            (Read-StagedStamp).module.version | Should -Be '0.0.1'

            $sober = Join-Path (Join-Path $script:repo 'styles') 'sober'
            (Set-CurrentStylePrompt -StyleDir $sober).Status | Should -Be 'installed'
            $stamp = Read-StagedStamp
            $stamp.pwsh.style | Should -Be 'sober'
            $stamp.module.version | Should -Be '0.0.1' -Because 'the apply must not hide the failed refresh'

            $script:failSync = $false
            Invoke-StagedCopiesRefresh -HomeDir $script:fakeHome | Should -Be 'refreshed'
            $script:TStylesStagedRefreshFailed | Should -BeFalse
            (Read-StagedStamp).module.version | Should -Be ([string](Get-RunningModuleIdentity).Version)
        }
    }
}

Describe 'Invoke-TerminalStyle runs the refresh' {
    InModuleScope TerminalStyles {
        BeforeEach {
            Mock Invoke-StagedCopiesRefresh { 'current' }
            # Where the first print goes depends on whether stdout is redirected,
            # and a test run's always is. So the real function runs behind a mock
            # that binds its seam: a terminal, unless the case says otherwise.
            $script:redirected = $false
            $script:realShow = ${function:Show-StagedRefreshRecord}
            Mock Show-StagedRefreshRecord { & $script:realShow -Record $Record -OutputRedirected $script:redirected }
            # What a call put on each stream: Out (with Write-Host's, as a
            # captured pwsh puts both on stdout) and Err, which is [Console]::Error.
            $script:capture = {
                param([scriptblock]$Call)
                $saved = [Console]::Error
                $writer = [System.IO.StringWriter]::new()
                [Console]::SetError($writer)
                try { $out = @(& $Call 6>&1 | ForEach-Object { "$_" }) } finally { [Console]::SetError($saved) }
                $err = $writer.ToString()
                @{ Out = $out; Err = @(if ($err) { $err -replace "`r?`n$", '' -split "`r?`n" }) }
            }
        }

        It 'puts what the refresh said on stderr, and nothing on stdout, when stdout is captured' {
            # `[ -n "$(tstyles current)" ]` asks whether a style is on, and a
            # captured pwsh writes Write-Host to stdout.
            $script:redirected = $true
            Mock Invoke-StagedCopiesRefresh {
                Write-Host ''
                Write-Host 'first line' -ForegroundColor Yellow
                Write-Host 'second line' -ForegroundColor Yellow
                'failed'
            }
            Mock Show-StyleList { 'the answer' }
            $seen = & $script:capture { Invoke-TerminalStyle list }
            $seen.Out | Should -Be @('the answer')
            $seen.Err | Should -Be @('', 'first line', 'second line')
        }

        It 'prints it on the terminal, and nothing on stderr, when stdout is not captured' {
            Mock Invoke-StagedCopiesRefresh { Write-Host 'refresh line'; 'failed' }
            Mock Show-StyleList { 'the answer' }
            $seen = & $script:capture { Invoke-TerminalStyle list }
            $seen.Out | Should -Be @('refresh line', 'the answer')
            $seen.Err.Count | Should -Be 0
        }

        It 'writes nothing to stderr for a silent refresh when stdout is captured' {
            $script:redirected = $true
            Mock Show-StyleList { 'the answer' }
            $seen = & $script:capture { Invoke-TerminalStyle list }
            Should -Invoke Show-StagedRefreshRecord -Times 1 -Exactly
            $seen.Out | Should -Be @('the answer')
            $seen.Err.Count | Should -Be 0
        }

        It 'a stderr that cannot be written does not fail the command' {
            $script:redirected = $true
            Mock Invoke-StagedCopiesRefresh { Write-Host 'refresh line'; 'failed' }
            Mock Show-StyleList { 'the answer' }
            $saved = [Console]::Error
            $closed = [System.IO.StreamWriter]::new([System.IO.MemoryStream]::new())
            $closed.AutoFlush = $true
            $closed.Dispose()
            [Console]::SetError($closed)
            try { $out = @(Invoke-TerminalStyle list 6>&1 | ForEach-Object { "$_" }) } finally { [Console]::SetError($saved) }
            $out | Should -Be @('the answer')
        }

        It 'asks the console whether stdout is redirected when nothing is bound' {
            # The function itself: Get-Command would answer with the mock.
            $script:realShow.Ast.Body.ParamBlock.Parameters |
                Where-Object { $_.Name.VariablePath.UserPath -eq 'OutputRedirected' } |
                ForEach-Object { $_.DefaultValue.Extent.Text } |
                Should -Be '[Console]::IsOutputRedirected'
        }

        It 'before list' {
            Mock Show-StyleList {}
            Invoke-TerminalStyle list
            Should -Invoke Invoke-StagedCopiesRefresh -Times 1 -Exactly
            Should -Invoke Show-StyleList -Times 1 -Exactly
        }

        It 'prints what the refresh said once, and never its status string' {
            Mock Invoke-StagedCopiesRefresh { Write-Host 'refresh line'; 'refreshed' }
            Mock Show-StyleList {}
            $out = @(Invoke-TerminalStyle list 6>&1 | ForEach-Object { "$_" })
            $out | Should -Be @('refresh line')
        }

        It 'prints nothing when the refresh is skipped for <Name>' -ForEach @(
            @{ Name = 'update'; Call = { Invoke-TerminalStyle update } }
            @{ Name = 'a silent refresh'; Call = { Invoke-TerminalStyle list } }
        ) {
            Mock Invoke-TerminalStylesUpdate {}
            Mock Show-StyleList {}
            @(& $Call 6>&1) | Should -BeNullOrEmpty
        }

        It 'prints it before and again after tune' {
            Mock Invoke-StagedCopiesRefresh { Write-Host 'refresh line'; 'refreshed' }
            Mock Invoke-TerminalStyleTune { Write-Host 'tuner screen' }
            $out = @(Invoke-TerminalStyle tune eva 6>&1 | ForEach-Object { "$_" })
            $out | Should -Be @('refresh line', 'tuner screen', 'refresh line')
        }

        It 'prints it before and again after create' {
            Mock Invoke-StagedCopiesRefresh { Write-Host 'refresh line'; 'refreshed' }
            Mock Invoke-TerminalStyleCreate { Write-Host 'creator screen' }
            $out = @(Invoke-TerminalStyle create 6>&1 | ForEach-Object { "$_" })
            $out | Should -Be @('refresh line', 'creator screen', 'refresh line')
        }

        It 'replays it inside the picker''s $showPendingUpdate, which both picker exits run after the clear' {
            # Structural, because the picker needs a real console: no cheap way
            # to drive it to its exits from a test.
            $ast = (Get-Command Invoke-TerminalStyle).ScriptBlock.Ast
            $assign = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left.Extent.Text -eq '$showPendingUpdate' }, $true))
            $assign.Count | Should -Be 1
            $replays = @($assign[0].FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Write-HostRecord' -and $n.Extent.Text -match '\$refreshRecord' }, $true))
            $replays.Count | Should -Be 1
        }

        It 'not before update' {
            Mock Invoke-TerminalStylesUpdate {}
            Invoke-TerminalStyle update
            Should -Invoke Invoke-TerminalStylesUpdate -Times 1 -Exactly
            Should -Invoke Invoke-StagedCopiesRefresh -Times 0 -Exactly
        }

        It 'not before -Update' {
            Mock Invoke-TerminalStylesUpdate {}
            Invoke-TerminalStyle -Update
            Should -Invoke Invoke-TerminalStylesUpdate -Times 1 -Exactly
            Should -Invoke Invoke-StagedCopiesRefresh -Times 0 -Exactly
        }

        It 'not before uninstall' {
            Mock Invoke-TerminalStylesUninstall {}
            Invoke-TerminalStyle uninstall
            Should -Invoke Invoke-TerminalStylesUninstall -Times 1 -Exactly
            Should -Invoke Invoke-StagedCopiesRefresh -Times 0 -Exactly
        }

        It 'not before shell-remove' {
            Mock Invoke-TerminalStylesShellInit {}
            Invoke-TerminalStyle shell-remove
            Should -Invoke Invoke-TerminalStylesShellInit -Times 1 -Exactly
            Should -Invoke Invoke-StagedCopiesRefresh -Times 0 -Exactly
        }
    }
}

Describe 'shell-init restores the recorded style' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedDataRoot = $script:TStylesDataRoot
            $script:savedCurrent  = $script:TStylesCurrent
            $script:savedError    = $script:TStylesShellStagingError
            $script:TStylesDataRoot = Join-Path $TestDrive 'data'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:TStylesCurrent  = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $script:fakeHome = Join-Path $TestDrive 'home'
            [void][System.IO.Directory]::CreateDirectory($script:fakeHome)
            [System.IO.File]::WriteAllText((Join-Path $script:fakeHome '.zshrc'), "# mine`n")
            $script:repo = Split-Path (Split-Path (Get-Module TerminalStyles).Path -Parent) -Parent
            if (-not (Test-Path -LiteralPath (Join-Path $script:repo 'TerminalStyles.psd1'))) {
                $script:repo = Split-Path (Get-Module TerminalStyles).Path -Parent
            }
            $script:file = @{
                osc    = Join-Path $script:TStylesDataRoot 'current-style.osc'
                prompt = Join-Path $script:TStylesDataRoot 'current-prompt.sh'
                stamp  = Join-Path $script:TStylesDataRoot 'staged.json'
            }
            $script:loginKind = 'zsh'
            Mock Get-LoginShell { [pscustomobject]@{ Kind = $script:loginKind; Name = $script:loginKind } }
            $script:eva = Join-Path (Join-Path $script:repo 'styles') 'eva'
            $script:apply = {
                param([switch]$KeepPrompt)
                $scheme = Get-Content -LiteralPath (Join-Path $script:eva 'scheme.json') -Raw | ConvertFrom-Json
                Set-CurrentStyleRecord -StyleName eva -Kind 'WezTerm'
                Set-ShellStyleState -StyleName eva -StyleDir $script:eva -Scheme $scheme -KeepPrompt:$KeepPrompt | Should -Be 'ok'
                (Set-CurrentStylePrompt -StyleDir $script:eva -KeepPrompt:$KeepPrompt).Status | Should -BeIn @('installed', 'removed', 'none')
            }
            $script:init = {
                param([switch]$Remove, [string]$Platform = 'MacOS')
                $r = @{ HomeDir = $script:fakeHome; Platform = $Platform }
                if ($Remove) { $r.Remove = $true }
                (Invoke-TerminalStylesShellInit @r 6>&1 | Out-String -Width 500)
            }
            $script:line = '  New zsh/bash tabs will show eva again.'
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedDataRoot
            $script:TStylesCurrent  = $script:savedCurrent
            $script:TStylesShellStagingError = $script:savedError
        }

        It 'stages the recorded style after shell-remove' {
            & $script:apply
            [void](& $script:init -Remove)
            Test-Path -LiteralPath $script:file.osc | Should -BeFalse
            $out = & $script:init
            Test-Path -LiteralPath $script:file.osc | Should -BeTrue
            [System.IO.File]::ReadAllText($script:file.prompt) -replace "`r`n", "`n" |
                Should -BeExactly ([System.IO.File]::ReadAllText((Join-Path $script:eva 'prompt.sh')) -replace "`r`n", "`n")
            @($out -split "\r?\n" | Where-Object { $_ -ceq $script:line }).Count | Should -Be 1
            (Read-StagedStamp).shell.style | Should -BeExactly 'eva'
        }

        It 'keeps a kept prompt kept' {
            & $script:apply -KeepPrompt
            [void](& $script:init -Remove)
            $out = & $script:init
            Test-Path -LiteralPath $script:file.osc | Should -BeTrue
            Test-Path -LiteralPath $script:file.prompt | Should -BeFalse
            $out | Should -BeLike "*$($script:line)*"
        }

        It 'reads the kept prompt from the stamp though shell-remove deleted the copy it describes' {
            # current-style.ps1 present, so the fallback would stage the prompt:
            # only the stamp says it was kept. Its fingerprint matches nothing by
            # now, and must not be asked to.
            & $script:apply -KeepPrompt
            [System.IO.File]::WriteAllText($script:TStylesCurrent, 'mine')
            (Read-StagedStamp).shell.sha256 | Should -Not -BeNullOrEmpty -Because 'the stamp has to carry a fingerprint'
            [void](& $script:init -Remove)
            [void](& $script:init)
            Test-Path -LiteralPath $script:file.osc | Should -BeTrue
            Test-Path -LiteralPath $script:file.prompt | Should -BeFalse
        }

        It 'restores nothing after a reset' {
            & $script:apply
            Clear-CurrentStyleRecord
            Clear-ShellStyleState
            Test-Path -LiteralPath $script:file.stamp | Should -BeTrue
            $out = & $script:init
            Test-Path -LiteralPath $script:file.osc | Should -BeFalse
            $out | Should -Not -BeLike '*eva*'
        }

        It 'infers the prompt from current-style.ps1 when there is no stamp' {
            & $script:apply -KeepPrompt
            Remove-Item -LiteralPath $script:file.stamp -Force
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
            [void](& $script:init -Remove)
            [void](& $script:init)
            Test-Path -LiteralPath $script:file.osc | Should -BeTrue
            Test-Path -LiteralPath $script:file.prompt | Should -BeFalse
        }

        It 'stages the prompt when there is no stamp and current-style.ps1 holds one' {
            & $script:apply
            Remove-Item -LiteralPath $script:file.stamp -Force
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
            [void](& $script:init -Remove)
            [void](& $script:init)
            Test-Path -LiteralPath $script:file.prompt | Should -BeTrue
        }

        It 'says nothing extra when the copies are already there' {
            & $script:apply
            [void](& $script:init -Remove)
            (& $script:init) | Should -BeLike "*$($script:line)*"
            (& $script:init) | Should -Not -BeLike '*again.*'
        }

        It 'restores nothing on Windows and prints no such line' {
            & $script:apply
            [void](& $script:init -Remove)
            $out = & $script:init -Platform 'Windows'
            $out | Should -BeLike '*On Windows this does not produce a styled zsh/bash tab.*' -Because 'the Windows branch ran'
            Test-Path -LiteralPath $script:file.osc | Should -BeFalse
            $out | Should -Not -BeLike '*again.*'
        }

        It 'does not claim the style on a path where no loader was registered for the login shell' {
            & $script:apply
            [void](& $script:init -Remove)
            $script:loginKind = 'sh'
            $out = & $script:init
            $out | Should -BeLike '*Nothing was written to a file sh reads*' -Because 'the no-loader branch ran'
            $out | Should -Not -BeLike '*again.*'
        }

        It 'a failed restore says nothing is staged, not that the previous style is kept' {
            & $script:apply
            [void](& $script:init -Remove)
            Mock Set-ShellStyleState { $script:TStylesShellStagingError = 'disk full'; 'failed' }
            $out = & $script:init
            Should -Invoke Set-ShellStyleState -Times 1 -Exactly
            $out | Should -BeLike '*Could not stage the shell files*disk full*'
            $out | Should -BeLike '*New zsh/bash tabs will not show the style until that is fixed.*'
            $out | Should -Not -BeLike '*PREVIOUS*'
            $out | Should -Not -BeLike '*again.*'
        }

        It 'Show-ShellStagingFailure -Restore names the restore consequence' {
            $script:TStylesShellStagingError = 'boom'
            $out = Show-ShellStagingFailure -Status 'failed' -Restore 6>&1 | Out-String -Width 500
            $out | Should -BeLike '*New zsh/bash tabs will not show the style until that is fixed.*'
            $out | Should -Not -BeLike '*PREVIOUS*'
        }
    }
}
