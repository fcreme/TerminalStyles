# Pester 5 tests: what the docs say about Windows Terminal's settings.json
# copies -- the first copy, the rolling .bak, and the comments every write drops.
#
# Every user-facing message is a claim, and the recovery recipe is one the user
# acts on with Copy-Item. It named one rolling backup and called it the only
# route back, said opening the picker rolled it, and left `tstyles delete` and
# the font picker's Enter off its list; Known Limitations called the comment
# loss cosmetic; and uninstall pointed at settings.json.bak-* files that only
# apply.ps1 ever made (audit s04-1, l10-4, l10-8). The first copy is the file
# from before tstyles' first change only for a user who started with a
# version that keeps it: for one who updated, it is the file at their first
# change after updating, and may hold a style. Restoring it also undoes every
# change made since. Each page that sends the user to it says both.
#
# What uninstall prints is tested on its output, in
# tests/Uninstall-SaysWhatIsLeft.Tests.ps1.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $read = { param([string]$Rel) [System.IO.File]::ReadAllText((Join-Path $repoRoot $Rel), [System.Text.Encoding]::UTF8) }
    $script:recovery = & $read 'docs/wiki/Scripting-and-Recovery.md'
    $script:section  = ([regex]::Match($script:recovery, '(?ms)^### Recovering.*?(?=^#{2,3} |\z)')).Value
    $script:limits   = & $read 'docs/wiki/Known-Limitations.md'
    $script:faq      = & $read 'docs/wiki/FAQ-and-Troubleshooting.md'
    $script:faqPart  = ([regex]::Match($script:faq, '(?ms)^### Windows Terminal''s `settings.json` is broken.*?(?=^#{2,3} |\z)')).Value
    $script:limitsPart = ([regex]::Match($script:limits, '(?ms)^- \*\*Comments in Windows Terminal.*?(?=^- \*\*)')).Value
    $script:uninstallPage = & $read 'docs/wiki/Updating-and-Uninstalling.md'
    $script:uninstallPart = ([regex]::Match($script:uninstallPage, '(?ms)^To undo what tstyles changed in your Windows Terminal.*?(?=^\r?$)')).Value
    $script:blocks = @([regex]::Matches($script:section, '(?ms)^```powershell\r?\n(.*?)^```') | ForEach-Object { $_.Groups[1].Value })
}

Describe 'the docs on the copies of settings.json' {
    It 'the recovery section names the first copy and says tstyles never changes or deletes it' {
        $script:section | Should -Not -BeNullOrEmpty -Because 'control: the section the rest of this file reads'
        $script:section.Contains('settings.json.bak-<timestamp>') | Should -BeTrue
        # Wrapped prose: the phrase may break across lines.
        ($script:section -replace '\s+', ' ').Contains('never changes or deletes') | Should -BeTrue
    }

    It "the recovery section lists delete and the font picker's Enter among the commands that roll .bak" {
        $script:section.Contains('tstyles delete') | Should -BeTrue
        $script:section.Contains('Enter in its picker') | Should -BeTrue
    }

    It 'the recovery section has Enter in the picker roll .bak, and opening a menu or Esc leave it as it is' {
        # Positive: a negative regex here could not tell "rolls" from "does
        # not roll", and the true sentence failed it.
        # The list item itself: the first-copy paragraph names Enter in the
        # picker too, so a bare substring stayed true without the bullet.
        $script:section | Should -Match '(?m)^- Enter in the picker \(`tstyles` with no arg\)'
        $script:section.Contains('leaves it as it is') | Should -BeTrue
        $script:section | Should -Not -Match 'backs up before its\s+first preview'
    }

    It 'Known Limitations says comments are dropped, and does not call it cosmetic' {
        $script:limits | Should -Not -Match '(?i)cosmetic'
        $script:limits.Contains('comment is removed') | Should -BeTrue
    }

    It 'Known Limitations lists both ways a delete rewrites the file' {
        # The list says "every tstyles command that writes the file".
        $script:limitsPart | Should -Not -BeNullOrEmpty -Because 'control: the bullet'
        $flat = $script:limitsPart -replace '\s+', ' '
        $flat.Contains('deleting the style you wear') | Should -BeTrue -Because $flat
        $flat.Contains('the one it was tuned from') | Should -BeTrue -Because $flat
    }

    It "<Name> says a first copy taken after updating may already hold a style" -ForEach @(
        @{ Name = 'the recovery section'; Var = 'section' }
        @{ Name = 'the FAQ'; Var = 'faqPart' }
        @{ Name = 'Known Limitations'; Var = 'limitsPart' }
        @{ Name = 'the uninstall page'; Var = 'uninstallPart' }
    ) {
        $text = (Get-Variable -Scope Script -Name $Var).Value
        $text | Should -Not -BeNullOrEmpty -Because "control: $Name's part"
        ($text -replace '\s+', ' ').Contains('first change after updating') | Should -BeTrue -Because $text
    }

    It "<Name> says restoring the first copy also undoes every change made since" -ForEach @(
        @{ Name = 'the recovery section'; Var = 'section' }
        @{ Name = 'the FAQ'; Var = 'faqPart' }
        @{ Name = 'the uninstall page'; Var = 'uninstallPart' }
    ) {
        $text = (Get-Variable -Scope Script -Name $Var).Value
        ($text -replace '\s+', ' ').Contains('also undoes every change made to the file since') | Should -BeTrue -Because $text
    }

    It 'every PowerShell block in the recovery section parses' {
        $script:blocks.Count | Should -BeGreaterOrEqual 1 -Because 'control: the loop below must have something to check'
        foreach ($b in $script:blocks) {
            $tokens = $null; $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($b, [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because $b
        }
    }

    It 'the first-copy recipe puts back the oldest copy, and says so when there is none' {
        # Run, not read: a recovery step that silently does nothing reads as done.
        $recipe = @($script:blocks | Where-Object { $_.Contains('.bak-*') })
        $recipe.Count | Should -Be 1 -Because 'control: the first-copy recipe'
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        [void][System.IO.Directory]::CreateDirectory($dir)
        # The name the recipe reads ("$wt as above").
        $wt = Join-Path $dir 'settings.json'
        [System.IO.File]::WriteAllText($wt, 'now')
        # Documentation code, run on a contributor's machine: it may set nothing
        # but its own $first. One doc edit -- the $wt line copied in from the
        # snippet above it -- would point it at the real settings.json and put
        # the oldest copy over it. And where it could still reach a real path
        # through the environment, that path is in the sandbox while it runs.
        $parsed = [System.Management.Automation.Language.Parser]::ParseInput($recipe[0], [ref]$null, [ref]$null)
        $sets = @($parsed.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) |
            ForEach-Object { $_.Left.Extent.Text })
        ($sets -join ', ') | Should -Be '$first' -Because 'the recipe runs against this test''s $wt, and nothing it sets for itself is sandboxed'
        $run = [scriptblock]::Create($recipe[0])
        $envNames = 'LOCALAPPDATA', 'APPDATA', 'USERPROFILE', 'HOME'
        $envSaved = @{}
        foreach ($n in $envNames) { $envSaved[$n] = [Environment]::GetEnvironmentVariable($n) }
        try {
            foreach ($n in $envNames) { [Environment]::SetEnvironmentVariable($n, (Join-Path $dir "env-$n")) }

            $said = & $run 6>&1 | Out-String
            $said | Should -Match 'no settings\.json\.bak-\* copy'
            [System.IO.File]::ReadAllText($wt) | Should -BeExactly 'now'

            [System.IO.File]::WriteAllText("$wt.bak-20261222-101500-1", 'the same second, after it')
            [System.IO.File]::WriteAllText("$wt.bak-20270101-000000", 'a year later')
            [System.IO.File]::WriteAllText("$wt.bak-20261222-101500", 'the first copy')
            $null = & $run 6>&1
            [System.IO.File]::ReadAllText($wt) | Should -BeExactly 'the first copy'
        } finally {
            foreach ($n in $envNames) { [Environment]::SetEnvironmentVariable($n, $envSaved[$n]) }
        }
    }
}
