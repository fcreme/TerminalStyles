# Pester 5 tests: a bundled style's background shows the same picture on
# Windows Terminal and on WezTerm.
#
# Styles are authored against Windows Terminal's backgroundImageStretchMode,
# and lib/wezterm.ps1's Get-WezTermBackgroundSize maps it to WezTerm's
# BackgroundSize. uniform -> Contain, uniformToFill -> Cover and fill -> 100%
# draw the same picture in both. `none` does not: Windows Terminal draws the
# image at its own size, and WezTerm has no own-size value, so it gets Contain
# -- the whole image scaled to fit the window.
#
# neon-rain asked for `none`. On Windows Terminal its 660x880 picture, drawn at
# its own size and pinned to the bottom, lost its top to any window of
# ordinary height; on WezTerm the same style showed the whole picture. Two
# terminals, one style, two different pictures -- reported as Windows Terminal
# being broken.
#
# kitty is the one style allowed `none`, and its difference is known: on
# Windows Terminal a small cat in the bottom-right corner, on WezTerm the cat
# scaled to the window's height. Adding a style to that list is a decision
# about how it should look in WezTerm, not a way to make this pass.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $stylesRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'styles'
    $script:FitCases = @(Get-ChildItem -LiteralPath $stylesRoot -Directory |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'theme.json') } |
        Sort-Object Name |
        ForEach-Object {
            $json = [System.IO.File]::ReadAllText((Join-Path $_.FullName 'theme.json'),
                        [System.Text.UTF8Encoding]::new($false))
            $theme = $json | ConvertFrom-Json
            if ($theme.backgroundImage) {
                $mode = [string]$theme.backgroundImageStretchMode
                # Windows Terminal's own default, which is what a style that
                # names no mode gets.
                if ([string]::IsNullOrEmpty($mode)) { $mode = 'uniformToFill' }
                @{ Style = $_.Name; Mode = $mode }
            }
        })

    # A guard that finds nothing to check must not report green.
    if ($script:FitCases.Count -eq 0) { throw 'No style with a background image found under styles/' }
}

Describe 'a bundled background shows the same picture on Windows Terminal and WezTerm' {

    It '<Style> asks for a stretch mode WezTerm draws the same way' -ForEach $script:FitCases {
        $knownDifferent = @{ kitty = 'none' }
        if ($knownDifferent.ContainsKey($Style)) {
            $Mode | Should -BeExactly $knownDifferent[$Style] `
                -Because "$Style is listed as a known difference; take it off the list if it no longer is one"
            return
        }
        @('uniform', 'uniformToFill', 'fill') | Should -Contain $Mode `
            -Because "WezTerm has no own-size background, so '$Mode' shows a different picture there than on Windows Terminal"
    }
}
