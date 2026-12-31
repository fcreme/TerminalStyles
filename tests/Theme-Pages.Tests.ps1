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
        # As scripts/build-theme-pages.py reads it: the style's own files.
        $scheme = Read-StyleJson -StyleDir (Join-Path $root "styles/$Theme") -FileName 'scheme.json' -NoScene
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
        # As scripts/build-theme-pages.py reads it: the style's own files.
        $scheme = Read-StyleJson -StyleDir (Join-Path $root "styles/$Theme") -FileName 'scheme.json' -NoScene
        $colors = $data.$Theme
        @($colors.PSObject.Properties).Count | Should -Be 20
        foreach ($key in $colors.PSObject.Properties.Name) {
            $colors.$key | Should -Match '^#[a-fA-F0-9]{6}$'
            $colors.$key | Should -BeExactly $scheme.$key
        }
    }
}

Describe 'Search and sharing metadata' {
    It 'publishes a unique title, description and canonical URL for every sitemap entry' {
        $base = 'https://fcreme.github.io/TerminalStyles/'
        $titles = @()
        $descriptions = @()
        foreach ($url in $map.urlset.url.loc) {
            $url.StartsWith($base) | Should -BeTrue
            $file = Join-Path $docs ($url.Substring($base.Length) + 'index.html')
            $html = [IO.File]::ReadAllText($file)
            $title = [regex]::Match($html, '<title>([^<]+)</title>').Groups[1].Value
            $description = [regex]::Match($html, '<meta name="description" content="([^"]+)">').Groups[1].Value
            $title | Should -Not -BeNullOrEmpty
            $description | Should -Not -BeNullOrEmpty
            $titles | Should -Not -Contain $title
            $descriptions | Should -Not -Contain $description
            $titles += $title
            $descriptions += $description
            $html.Contains('<link rel="canonical" href="' + $url + '">') | Should -BeTrue
            $html.Contains('property="og:url" content="' + $url + '"') | Should -BeTrue
            $html.Contains('property="og:title" content="' + $title + '"') | Should -BeTrue
            $image = [regex]::Match($html, 'property="og:image" content="([^"]+)"').Groups[1].Value
            $image.StartsWith($base) | Should -BeTrue
            (Join-Path $docs $image.Substring($base.Length)) | Should -Exist
            $schema = [regex]::Match($html, '(?s)<script type="application/ld\+json">(.+?)</script>').Groups[1].Value | ConvertFrom-Json
            $schema.'@context' | Should -Be 'https://schema.org'
            if ($url -match '/themes/([^/]+)/$') {
                $name = $Matches[1]
                $schema.'@type' | Should -Be 'BreadcrumbList'
                $schema.itemListElement[-1].item | Should -Be $url
                $html.Contains('href="../../studio/?base=' + $name + '"') | Should -BeTrue
            } else {
                $schema.url | Should -Be $url
            }
        }
    }
}
