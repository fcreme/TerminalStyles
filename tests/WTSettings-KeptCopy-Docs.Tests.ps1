# Pester 5 tests: what the docs say about Windows Terminal's settings.json
# copies -- the first copy, the rolling .bak, and the comments every write drops.
#
# Every user-facing message is a claim, and the recovery recipe is one the user
# acts on with Copy-Item. It named one rolling backup and called it the only
# route back, said opening the picker rolled it, and left `tstyles delete` and
# the font picker's Enter off its list; Known Limitations called the comment
# loss cosmetic; and uninstall pointed at settings.json.bak-* files that only
# apply.ps1 ever made (audit s04-1, l10-4, l10-8).
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $read = { param([string]$Rel) [System.IO.File]::ReadAllText((Join-Path $repoRoot $Rel), [System.Text.Encoding]::UTF8) }
    $script:recovery = & $read 'docs/wiki/Scripting-and-Recovery.md'
    $script:section  = ([regex]::Match($script:recovery, '(?ms)^### Recovering.*?(?=^#{2,3} |\z)')).Value
    $script:limits   = & $read 'docs/wiki/Known-Limitations.md'
    $script:update   = & $read 'lib/update.ps1'
}

Describe 'the docs on the copies of settings.json' {
    It 'the recovery section names the first copy and says tstyles never changes or deletes it' {
        $script:section | Should -Not -BeNullOrEmpty -Because 'control: the section the rest of this file reads'
        $script:section.Contains('settings.json.bak-<timestamp>') | Should -BeTrue
        $script:section.Contains('never changes or deletes') | Should -BeTrue
    }

    It "the recovery section lists delete and the font picker's Enter among the commands that roll .bak" {
        $script:section.Contains('tstyles delete') | Should -BeTrue
        $script:section.Contains('Enter in its picker') | Should -BeTrue
    }

    It 'the recovery section no longer has opening the picker roll .bak' {
        $script:section | Should -Not -Match '(?i)opening the picker[^.]{0,40}(roll|back(s)? up)'
        $script:section | Should -Not -Match 'backs up before its\s+first preview'
    }

    It 'Known Limitations says comments are dropped, and does not call it cosmetic' {
        $script:limits | Should -Not -Match '(?i)cosmetic'
        $script:limits.Contains('comment is removed') | Should -BeTrue
    }

    It 'every PowerShell block in the recovery section parses' {
        $blocks = @([regex]::Matches($script:section, '(?ms)^```powershell\r?\n(.*?)^```') | ForEach-Object { $_.Groups[1].Value })
        $blocks.Count | Should -BeGreaterOrEqual 1 -Because 'control: the loop below must have something to check'
        foreach ($b in $blocks) {
            $tokens = $null; $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($b, [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because $b
        }
    }

    It 'the uninstall line names the copy tstyles kept' {
        $script:update.Contains('the first copy tstyles kept') | Should -BeTrue
        $script:update.Contains('settings.json.bak-* backup') | Should -BeFalse
    }
}
