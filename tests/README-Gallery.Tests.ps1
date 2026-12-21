# The README gallery shows every bundled style as an animated preview. The
# full-size backgrounds behind it weigh about 26 MB together, which a visitor
# on a phone pays for just by opening the repo, so the gallery loads light
# copies instead: 320 px wide (shown at 210), made by
# scripts/make-gallery-thumbs.py into thumbs/ on the gifs branch, each one
# linked to its full-size file. The root of gifs is what tstyles downloads at
# runtime, so the copies never replace anything there.
#
# A file on another branch cannot be inspected from here, so the script writes
# docs/gallery-thumbs.json with what it made. Holding THAT to styles/ is what
# catches a style added without a copy; holding the README to it catches a
# gallery cell that still loads the full-size file, or names a copy that was
# never made.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $script:Styles = @(Get-ChildItem (Join-Path $script:Root 'styles') -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName 'scheme.json') } |
        ForEach-Object { $_.Name } | Sort-Object)
    $path = Join-Path $script:Root 'docs/gallery-thumbs.json'
    $script:Manifest = $null
    if (Test-Path -LiteralPath $path) { $script:Manifest = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json }
    $script:Copies = @($script:Manifest.styles | Where-Object { $_.thumb })
}

Describe 'the gallery copies' {
    It 'has a manifest' {
        $script:Manifest | Should -Not -BeNullOrEmpty -Because 'run: python3 scripts/make-gallery-thumbs.py <gifs checkout>'
    }

    It 'lists every bundled style, and only those' {
        # Sorted here too: Python writes ordinal order, Sort-Object is culture-aware,
        # and Windows PowerShell 5.1's word sort weighs hyphens differently again.
        @($script:Manifest.styles | ForEach-Object { $_.name } | Sort-Object) | Should -Be $script:Styles
    }

    It 'copies every animated background, and only those' {
        foreach ($s in $script:Manifest.styles) {
            if ($s.source -like '*.gif') { $s.thumb | Should -Be "thumbs/$($s.name).gif" -Because $s.name }
            else { $s.thumb | Should -BeNullOrEmpty -Because $s.name }
        }
    }

    It 'makes every copy lighter than its source' {
        foreach ($s in $script:Copies) { $s.thumbBytes | Should -BeLessThan $s.sourceBytes -Because $s.name }
    }

    It 'keeps the copies under a third of what they replace' {
        $sum = ($script:Copies | Measure-Object thumbBytes -Sum).Sum
        $src = ($script:Copies | Measure-Object sourceBytes -Sum).Sum
        $sum | Should -BeLessThan ($src / 3)
    }
}

Describe 'the README gallery' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
        $script:Readme = Get-ReadmeText -Root $script:Root
        $script:Cells = @([regex]::Matches($script:Readme, '(?s)<td[^>]*>\s*<b>([^<]+)</b>(.*?)</td>') |
            ForEach-Object { [pscustomobject]@{ Name = $_.Groups[1].Value; Body = $_.Groups[2].Value } })
        $script:Raw = 'https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/'
    }

    It 'shows every bundled style exactly once' {
        @($script:Cells | ForEach-Object { $_.Name } | Sort-Object) | Should -Be $script:Styles
    }

    It 'shows each animated style through its light copy, linked to the full-size file' {
        foreach ($s in $script:Copies) {
            $cell = @($script:Cells | Where-Object { $_.Name -eq $s.name })[0]
            $want = "<a href=`"$($script:Raw)$($s.source)`"><img src=`"$($script:Raw)$($s.thumb)`""
            $cell.Body | Should -Match ([regex]::Escape($want)) -Because $s.name
        }
    }

    It 'names no copy the record does not list' {
        # The other direction: a cell loading thumbs/x.gif for a style the script
        # made no copy of -- a new style, a stale gifs checkout -- would show a
        # broken image once merged, and the check above never looks at it.
        $listed = @($script:Copies | ForEach-Object { $_.thumb })
        $named = @([regex]::Matches($script:Readme, '/gifs/(thumbs/[^"]+)"') | ForEach-Object { $_.Groups[1].Value })
        $named.Count | Should -BeGreaterThan 0 -Because 'the gallery loads its copies from thumbs/'
        foreach ($n in $named) { $listed | Should -Contain $n -Because "the README loads $n" }
    }
}
