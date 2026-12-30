#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
# Regenerate with python3 scripts/build-theme-pages.py after a catalogue change.
BeforeDiscovery {
    $catalogue = Join-Path (Split-Path $PSScriptRoot -Parent) 'styles'
    $cases = @(Get-ChildItem $catalogue -Directory | ForEach-Object { @{ Theme = $_.Name } })
}
BeforeAll {
    $root = Split-Path $PSScriptRoot -Parent
    $docs = Join-Path $root 'docs'
    $homePage = [IO.File]::ReadAllText((Join-Path $docs 'index.html'))
    $map = [xml][IO.File]::ReadAllText((Join-Path $docs 'sitemap.xml'))
    . (Join-Path $root 'lib/share.ps1')
    . (Join-Path $root 'lib/stylefiles.ps1')
    . (Join-Path $root 'lib/wtsettings.ps1')
}
Describe 'Published theme catalogue' {
    It 'links <Theme> to its browser preview and matching palette' -ForEach $cases {
        $dir = Join-Path $docs "themes/$Theme"
        $url = "https://fcreme.github.io/TerminalStyles/themes/$Theme/"
        $map.urlset.url.loc | Should -Contain $url
        $homePage.Contains('href="themes/' + $Theme + '/"') | Should -BeTrue
        $page = [IO.File]::ReadAllText((Join-Path $dir 'index.html'))
        $page.Contains('rel="canonical" href="' + $url + '"') | Should -BeTrue
        $page.Contains("?theme=$Theme#demo") | Should -BeTrue
        $page.Contains('data-copy="tstyles ' + $Theme + '"') | Should -BeTrue
        $scheme = Read-StyleJson -StyleDir (Join-Path $root "styles/$Theme") -FileName 'scheme.json'
        $expected = New-StyleShareCard -Name $Theme -Scheme $scheme
        $actual = [IO.File]::ReadAllText((Join-Path $dir 'palette.svg'))
        $actual.Replace("`r`n","`n") | Should -BeExactly $expected.Replace("`r`n","`n")
    }
}

Describe 'Theme studio' {
    BeforeAll {
        $source = [IO.File]::ReadAllText((Join-Path $docs 'studio/palettes.js'))
        $data = ($source -replace '(?s)^.*?const palettes = ', '' -replace ';\s*$', '') | ConvertFrom-Json
    }
    It 'is discoverable from the picker and sitemap' {
        $homePage.Contains('href="studio/"') | Should -BeTrue
        $map.urlset.url.loc | Should -Contain 'https://fcreme.github.io/TerminalStyles/studio/'
    }
    It 'includes every editable color from <Theme>' -ForEach $cases {
        $scheme = Read-StyleJson -StyleDir (Join-Path $root "styles/$Theme") -FileName 'scheme.json'
        $colors = $data.$Theme
        @($colors.PSObject.Properties).Count | Should -Be 20
        foreach ($key in $colors.PSObject.Properties.Name) {
            $colors.$key | Should -Match '^#[a-fA-F0-9]{6}$'
            $colors.$key | Should -BeExactly $scheme.$key
        }
    }
}
