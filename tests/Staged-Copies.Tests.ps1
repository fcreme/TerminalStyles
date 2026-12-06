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
