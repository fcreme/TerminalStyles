# Pester 5 tests for Invoke-FreshPowerShell -- asking another PowerShell engine
# what a NEW window would find, not what this session has.
#
# The bug: a child process inherits PSExecutionPolicyPreference and PSModulePath,
# so a question put to it was answered for this session. Under `-ExecutionPolicy
# Bypass` the installer saw every policy as fine, and a module folder only this
# session knew about made a module look installed. Off Windows, `pwsh` was also
# found as a function or alias, which has no path to launch.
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

Describe 'Invoke-FreshPowerShell' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedPref = $env:PSExecutionPolicyPreference
            $script:savedMods = $env:PSModulePath
            # A stand-in engine that says what it was started with.
            $script:engine = Join-Path $TestDrive ([guid]::NewGuid().ToString('n') + '.ps1')
            [System.IO.File]::WriteAllText($script:engine, @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
"PREF=[$env:PSExecutionPolicyPreference]"
"MODS=[$env:PSModulePath]"
if ($Command -eq 'fail') { throw 'the engine failed' }
'@)
            $env:PSExecutionPolicyPreference = 'Bypass'
            $env:PSModulePath = 'session-only' + [System.IO.Path]::PathSeparator + $script:savedMods
        }
        AfterEach {
            $env:PSExecutionPolicyPreference = $script:savedPref
            $env:PSModulePath = $script:savedMods
        }

        It 'hides a policy set for this session only, and puts it back' {
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x')
            $out | Should -Contain 'PREF=[]'
            $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
        }

        It 'gives a Windows engine the module folders of a new window, and puts these back' {
            $before = $env:PSModulePath
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x' -Platform 'Windows') -join ' '
            $out | Should -Match 'MODS=\['
            $out | Should -Not -Match 'session-only'
            $env:PSModulePath | Should -Be $before
        }

        It 'leaves the module folders alone on <_>' -ForEach @('MacOS', 'Linux') {
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x' -Platform $_) -join ' '
            $out | Should -Match 'session-only'
        }

        It 'puts both back when the engine fails' {
            $before = $env:PSModulePath
            { Invoke-FreshPowerShell -Path $script:engine -Command 'fail' -Platform 'Windows' } | Should -Throw
            $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
            $env:PSModulePath | Should -Be $before
        }

        It 'lets a real engine complain on stderr without ending the caller, under Stop' {
            # Only Windows PowerShell 5.1 can fail this one.
            $ErrorActionPreference = 'Stop'
            $exe = (Get-Process -Id $PID).Path
            Invoke-FreshPowerShell -Path $exe -Command '[Console]::Error.WriteLine(''noise''); Write-Output ok' 2>$null |
                Should -Be 'ok'
        }

        It 'a module only this session can find does not count, in <_>' -Skip:($env:OS -ne 'Windows_NT') -ForEach @('pwsh.exe', 'powershell.exe') {
            $path = Resolve-PowerShellEnginePath -Exe $_
            if (-not $path) { Set-ItResult -Skipped -Because "$_ is not installed"; return }
            $name = 'TStylesProbe' + [guid]::NewGuid().ToString('n').Substring(0, 8)
            $dir = Join-Path (Join-Path $TestDrive 'mods') $name
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $dir "$name.psd1"), "@{ ModuleVersion = '1.0' }")
            $env:PSModulePath = (Join-Path $TestDrive 'mods') + ';' + $env:PSModulePath
            $ask = "@(Get-Module -ListAvailable -Name $name).Count"

            & $path -NoProfile -NonInteractive -Command $ask |
                Should -Be '1' -Because 'a plain child inherits the folder, or this test proves nothing'
            Invoke-FreshPowerShell -Path $path -Command $ask | Should -Be '0'
        }

        It 'still searches the folder modules are installed to, in <Exe>' -Skip:($env:OS -ne 'Windows_NT') -ForEach @(
            @{ Exe = 'pwsh.exe';       Folder = 'PowerShell' }
            @{ Exe = 'powershell.exe'; Folder = 'WindowsPowerShell' }
        ) {
            $path = Resolve-PowerShellEnginePath -Exe $Exe
            if (-not $path) { Set-ItResult -Skipped -Because "$Exe is not installed"; return }
            if ([Environment]::GetEnvironmentVariable('PSModulePath', 'User')) {
                Set-ItResult -Skipped -Because 'this account sets its own module path'; return
            }
            $mine = Join-Path (Join-Path ([Environment]::GetFolderPath('MyDocuments')) $Folder) 'Modules'
            (Invoke-FreshPowerShell -Path $path -Command '$env:PSModulePath') -split ';' | Should -Contain $mine
        }
    }
}

Describe 'Resolve-PowerShellEnginePath' {
    InModuleScope TerminalStyles {
        It 'finds the program behind a function of the same name' {
            $exe = @(Get-PowerShellEngineCandidate | ForEach-Object { $_.Exe } | Where-Object {
                Get-Command -Name $_ -CommandType Application -ErrorAction SilentlyContinue })[0]
            $exe | Should -Not -BeNullOrEmpty -Because 'some engine is running this test'
            Set-Item -Path "function:global:$exe" -Value { 'not a program' }
            try     { $path = Resolve-PowerShellEnginePath -Exe $exe }
            finally { Remove-Item -Path "function:global:$exe" }
            [System.IO.File]::Exists($path) | Should -BeTrue
        }

        It 'answers nothing for an engine that is not installed' {
            Resolve-PowerShellEnginePath -Exe 'no-such-engine' | Should -BeNullOrEmpty
        }
    }
}
