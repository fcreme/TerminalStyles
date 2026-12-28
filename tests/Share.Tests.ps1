#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeDiscovery {
    $root = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $root 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    $themes = @(Get-ChildItem (Join-Path $root 'styles') -Directory | ForEach-Object { @{ Theme = $_.Name } })
}
BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
Describe 'tstyles share' {
    InModuleScope TerminalStyles -Parameters @{ Themes = $themes } {
        param($Themes)
        BeforeEach {
            $script:TStylesDataRoot = $TestDrive
            $script:TStylesCurrent = Join-Path $TestDrive 'current-style.ps1'
            Mock Invoke-StagedCopiesRefresh { throw 'Export must not refresh shell state' }
        }
        It 'renders <Theme> without an active style or external assets' -ForEach $Themes {
            $out = Join-Path $TestDrive "$Theme.svg"
            Invoke-TerminalStyle share $Theme -OutputPath $out | Should -Be $out
            $xml = [xml][IO.File]::ReadAllText($out)
            $xml.svg.title.InnerText | Should -Be "TerminalStyles palette: $Theme"
            $xml.svg.g.rect.Count | Should -Be 8
            $xml.OuterXml | Should -Not -Match 'href=|<script|<image'
        }
        It 'uses the active style, returns the absolute path and refuses to overwrite it' {
            Mock Get-CurrentStyleName { 'EVA' }
            Push-Location $TestDrive
            try {
                $out = Invoke-TerminalStyle share
                $out | Should -Be (Join-Path $TestDrive 'terminalstyles.svg')
                [IO.File]::ReadAllText($out) | Should -Match 'palette: eva'
                { Invoke-TerminalStyle share forest } | Should -Throw
                [IO.File]::ReadAllText($out) | Should -Match 'palette: eva'
            } finally { Pop-Location }
        }
        It 'reports missing, unknown and invalid inputs' {
            Mock Get-CurrentStyleName { $null }
            { Invoke-TerminalStyle share } | Should -Throw '*No active style*'
            { Invoke-TerminalStyle share '../eva' } | Should -Throw '*Unknown style*'
            { Invoke-TerminalStyle share eva -OutputPath (Join-Path $TestDrive 'image.png') } | Should -Throw '*.svg*'
        }
        It 'reads comments and trailing commas in custom palettes without running their prompts' {
            $dir = Join-Path $TestDrive 'styles/custom'
            [void][IO.Directory]::CreateDirectory($dir)
            $source = [IO.File]::ReadAllText((Join-Path (Get-StyleDir eva) 'scheme.json'))
            $jsonc = "// custom palette`n" + $source.TrimEnd().TrimEnd('}') + ',}'
            [IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), $jsonc)
            [IO.File]::WriteAllText((Join-Path $dir 'profile.ps1'), "throw 'unexpected prompt execution'")
            $out = Join-Path $TestDrive 'custom.svg'
            Invoke-TerminalStyle share custom -OutputPath $out | Should -Be $out
            [IO.File]::ReadAllText($out) | Should -Match 'palette: custom'
        }
        It 'escapes custom names and rejects XML in color values before writing' {
            $scheme = Read-StyleJson -StyleDir (Get-StyleDir eva) -FileName 'scheme.json'
            $xml = [xml](New-StyleShareCard -Name 'A & B <demo>' -Scheme $scheme)
            $xml.svg.title.InnerText | Should -Be 'TerminalStyles palette: A & B <demo>'
            $scheme.green = '#ffffff" onclick="alert(1)'
            { New-StyleShareCard -Name 'x' -Scheme $scheme } | Should -Throw '*green*'
        }
    }
}
