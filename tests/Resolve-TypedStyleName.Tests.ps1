# Pester 5 tests for Resolve-TypedStyleName: the name delete, submit, the tuner,
# apply.ps1 and the per-tab publish carry on with, for a style name as typed.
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

Describe 'Resolve-TypedStyleName' {
    InModuleScope TerminalStyles {
        It 'answers with the listed spelling for a name typed in another case' {
            Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }, [pscustomobject]@{ Name = 'eva' }) }
            Resolve-TypedStyleName -Name 'MINE' | Should -BeExactly 'Mine'
            Should -Invoke Get-AvailableStyles -Times 1 -Exactly
        }
        It 'keeps a name no style is listed under as typed, and an empty one empty' {
            Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }) }
            Resolve-TypedStyleName -Name 'Other' | Should -BeExactly 'Other'
            Resolve-TypedStyleName -Name '' | Should -BeExactly ''
            Should -Invoke Get-AvailableStyles -Times 1 -Exactly -Because 'an empty name is answered without listing'
        }
        It 'takes the exact spelling when two listed names differ only in case' {
            Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }, [pscustomobject]@{ Name = 'mine' }) }
            Resolve-TypedStyleName -Name 'mine' | Should -BeExactly 'mine'
            Resolve-TypedStyleName -Name 'Mine' | Should -BeExactly 'Mine'
            Should -Invoke Get-AvailableStyles -Times 2 -Exactly
        }
    }
}
