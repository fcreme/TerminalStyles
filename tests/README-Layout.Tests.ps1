# The README's first screen is for someone deciding whether to try the tool:
# what it does, what it looks like, the one line that installs it, and the
# themes. The details (the WezTerm caveats, every install route) come after,
# folded into <details> so they cost a reader nothing until they want them.
# These tests hold that order, and hold the folding to two things GitHub's
# renderer and this project's habits can each quietly break:
#
#   * Markdown inside <details> renders only after a blank line following
#     </summary>; without it a reader sees literal ** and ``` marks.
#   * A quick-start line is a second copy of an install route, and two copies
#     of one rule diverge (CLAUDE.md). So every quick-start line has to appear,
#     word for word, in the full install options it summarises.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $script:Readme = Get-ReadmeText -Root $script:Root
}

Describe 'the README shows the tool before it explains it' {
    It 'puts the pitch, the demo, the quick start and the gallery before any detail' {
        $marks = 'docs/banner.png', 'arrow through', 'picker-demo.gif', '## Quick start', '## Themes',
                 '## What changes where', '## Features', '<details>'
        $at = @($marks | ForEach-Object { $script:Readme.IndexOf($_) })
        $at | Should -Not -Contain -1
        for ($i = 1; $i -lt $at.Count; $i++) {
            $at[$i] | Should -BeGreaterThan $at[$i - 1] -Because "'$($marks[$i])' comes after '$($marks[$i - 1])'"
        }
    }

    It 'gives in the quick start only commands the full install guide gives' {
        $quick = Get-ReadmeSection -Text $script:Readme -Heading 'Quick start'
        $lines = @([regex]::Matches($quick, '(?s)```\w*\n(.*?)```') |
            ForEach-Object { $_.Groups[1].Value -split "`n" } | Where-Object { $_.Trim() })
        $lines.Count | Should -BeGreaterThan 2
        $guide = [regex]::Match($script:Readme, '(?s)<summary><b>All install options</b></summary>(.*?)</details>').Groups[1].Value
        foreach ($l in $lines) { $guide | Should -Match ([regex]::Escape($l.Trim())) -Because "'$l' must be a documented route" }
    }

    It 'leaves a blank line after every summary, so GitHub renders what is folded' {
        $n = [regex]::Matches($script:Readme, '</summary>').Count
        $n | Should -BeGreaterThan 1
        [regex]::Matches($script:Readme, '</summary>\n\n').Count | Should -Be $n
    }

    It 'folds the WezTerm note and the install guide instead of dropping them' {
        $folded = @([regex]::Matches($script:Readme, '(?s)<details>(.*?)</details>') | ForEach-Object { $_.Groups[1].Value }) -join "`n"
        $folded | Should -Match 'allow-passthrough'
        $folded | Should -Match 'tstyles register'
    }
}
