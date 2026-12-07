# Pester 5 tests: Get-CurrentStyleName asks the record before it scans prompts.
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

Describe 'Get-CurrentStyleName asks the record before the scan' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = Join-Path $script:TStylesDataRoot 'module'
            New-Item -ItemType Directory -Path $script:TStylesModuleRoot -Force | Out-Null
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            Mock Test-WezTermPerTab { $false }
            function script:New-PromptStyle([string]$Name, [string]$Prompt) {
                $d = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $Name
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $Name + '"}')
                if ($Prompt) { [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), $Prompt) }
            }
            function script:Set-LoadedPrompt([string]$Text) {
                [System.IO.File]::WriteAllText($script:TStylesCurrent, $Text)
            }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'names the recorded style when an earlier-sorting style has the same profile.ps1' {
            script:New-PromptStyle 'aaa' 'function prompt { "p> " }'
            script:New-PromptStyle 'zzz' 'function prompt { "p> " }'
            script:Set-LoadedPrompt 'function prompt { "p> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'names the recorded style when no prompt is loaded' {
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'names the style whose prompt is loaded when the record names another' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
        It 'names the loaded prompt''s style when the recorded style ships no profile.ps1' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:New-PromptStyle 'zzz' $null
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
        It 'does not take a prompt that differs only in case for a style''s' {
            script:New-PromptStyle 'aaa' 'function prompt { "A> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Get-CurrentStyleName | Should -BeNullOrEmpty
        }
        It 'falls back to the record when the loaded prompt matches no style' {
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            script:Set-LoadedPrompt '# edited by hand'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'passes over a record whose style is gone' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'gone' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
    }
}
