# Pester 5 tests: Get-CurrentWTProfileName finds the session's own Windows
# Terminal profile in both shapes settings.json gives `profiles`.
#
# It read only `profiles.list`, so with the legacy flat form,
# `"profiles": [ ... ]`, it found nothing: apply, reset and font said they
# could not auto-detect a profile, the picker asked for one, and tstyles tune
# refused (#56). It reads Get-WTProfileShape's List now, which also answers
# for a missing or null `profiles`, or a settings.json that parsed to nothing.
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

Describe 'Get-CurrentWTProfileName' {
    InModuleScope TerminalStyles {
        BeforeAll {
            # The session's profile, as Windows Terminal hands it to the shell.
            $script:sessionGuid = '{aaaaaaaa-0000-0000-0000-000000000001}'
        }

        It 'finds the session''s profile in the legacy flat profiles array' {
            $s = '{"profiles":[{"guid":"{aaaaaaaa-0000-0000-0000-000000000001}","name":"Legacy"}]}' | ConvertFrom-Json
            $prev = $env:WT_PROFILE_ID
            try {
                $env:WT_PROFILE_ID = $script:sessionGuid
                Get-CurrentWTProfileName -Settings $s | Should -Be 'Legacy'
            } finally { $env:WT_PROFILE_ID = $prev }
        }

        It 'still finds it in profiles.list' {
            $s = '{"profiles":{"list":[{"guid":"{aaaaaaaa-0000-0000-0000-000000000001}","name":"Legacy"}]}}' | ConvertFrom-Json
            $prev = $env:WT_PROFILE_ID
            try {
                $env:WT_PROFILE_ID = $script:sessionGuid
                Get-CurrentWTProfileName -Settings $s | Should -Be 'Legacy'
            } finally { $env:WT_PROFILE_ID = $prev }
        }

        It 'detects nothing, and throws nothing, when profiles is <Case>' -ForEach @(
            @{ Case = 'missing'; Json = '{}' }
            @{ Case = 'null'; Json = '{"profiles":null}' }
            @{ Case = 'a parse of nothing'; Json = $null }
        ) {
            $s = $null
            if ($Json) { $s = $Json | ConvertFrom-Json }
            $prev = $env:WT_PROFILE_ID
            try {
                $env:WT_PROFILE_ID = $script:sessionGuid
                { $r = Get-CurrentWTProfileName -Settings $s; $r | Should -BeNullOrEmpty } | Should -Not -Throw
            } finally { $env:WT_PROFILE_ID = $prev }
        }
    }
}
