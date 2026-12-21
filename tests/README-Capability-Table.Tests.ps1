# The README's "What changes where" table tells a visitor, before they install,
# what a style will change in the terminal they use. Every cell is a promise,
# and Get-TerminalCapability is where this project keeps its promises (see
# CLAUDE.md, "Capabilities are promises, not possibilities"): a cell that says
# more than the code delivers is a style that reports success and paints
# nothing. So each row is read here and compared, cell by cell, with the
# capability record for every terminal kind and platform the row stands for.
#
# A cell opens with a check mark (delivered) or a dash (not delivered); the
# rest of the cell is a note for the reader. "once you allow it" marks the one
# conditional promise: VS Code's writer acts only after the user says yes for
# that editor (Test-VSCodeWriterActive), so that cell is held true with the
# writer on AND false with it off.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $section = Get-ReadmeSection -Text (Get-ReadmeText -Root $repoRoot) -Heading 'What changes where'
    $Rows = @($section -split "`n" | Where-Object { $_ -match '^\|' } | Select-Object -Skip 2 | ForEach-Object {
        $c = @($_.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
        @{ Label = $c[0]; Cells = @{ OscPalette = $c[1]; Font = $c[2]; Opacity = $c[3]; BackgroundImage = $c[4] } }
    })
}

BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $section = Get-ReadmeSection -Text (Get-ReadmeText -Root $repoRoot) -Heading 'What changes where'
    $script:Labels = @($section -split "`n" | Where-Object { $_ -match '^\|' } | Select-Object -Skip 2 |
        ForEach-Object { ($_.Trim().Trim('|') -split '\|')[0].Trim() })
    # Each row label, and the kind|platform pairs it speaks for. Platform names
    # are Get-TStylesPlatform's.
    $script:Map = @{
        'Windows Terminal'                             = @('WindowsTerminal|Windows')
        # A WSL tab runs a Linux pwsh, which cannot reach Windows Terminal's
        # settings.json: Get-TerminalKind answers Unknown there.
        'Windows Terminal, in a WSL tab'               = @('Unknown|Linux')
        'WezTerm on macOS and Linux'                   = @('WezTerm|MacOS', 'WezTerm|Linux')
        'WezTerm on Windows'                           = @('WezTerm|Windows')
        'Terminal.app'                                 = @('AppleTerminal|MacOS')
        'VS Code terminal'                             = @('VSCode|Windows', 'VSCode|MacOS', 'VSCode|Linux')
        'iTerm2, Ghostty, kitty, Alacritty and others' = @('ITerm2|MacOS', 'Ghostty|MacOS', 'Ghostty|Linux',
            'Kitty|MacOS', 'Kitty|Linux', 'Alacritty|Windows', 'Alacritty|MacOS', 'Alacritty|Linux',
            'Unknown|Windows', 'Unknown|MacOS', 'Unknown|Linux')
    }
    # Built from code points: Windows PowerShell 5.1 reads a BOM-less .ps1 as
    # ANSI, so the characters themselves cannot appear in this file. The check
    # is the one the wiki's own table uses (docs/wiki/Terminals-and-Shells.md).
    $script:Yes = [string][char]0x2705
    $script:No  = [string][char]0x2014
    $script:Cap = { param($k, $p) & (Get-Module TerminalStyles) { param($k, $p) Get-TerminalCapability -Kind $k -Platform $p } $k $p }
}

Describe 'the README''s What changes where table' {
    BeforeAll {
        # One mock, switched by a variable: the runner and CI resolve Pester to the
        # newest installed (6.1 here), and re-mocking inside one It leans on which
        # definition wins, which this suite should not depend on.
        $script:WriterOn = $false
        Mock -ModuleName TerminalStyles Test-VSCodeWriterActive { $script:WriterOn }
    }

    It 'has one row per mapping, covering every kind TerminalStyles tells apart' {
        @($script:Labels | Sort-Object) | Should -Be @($script:Map.Keys | Sort-Object)
        $kinds = @($script:Map.Values | ForEach-Object { $_ } | ForEach-Object { ($_ -split '\|')[0] } | Sort-Object -Unique)
        # The same list Get-TerminalCapability.Tests.ps1 calls AllKinds.
        foreach ($k in 'WindowsTerminal', 'AppleTerminal', 'ITerm2', 'Ghostty', 'WezTerm', 'Kitty', 'Alacritty', 'VSCode', 'Unknown') {
            $kinds | Should -Contain $k
        }
    }

    It '<Label>: every cell says what the code delivers' -ForEach $Rows {
        foreach ($target in $script:Map[$Label]) {
            $kind, $plat = $target -split '\|'
            foreach ($flag in 'OscPalette', 'Font', 'Opacity', 'BackgroundImage') {
                $cell = $Cells[$flag]
                if ($cell -match 'once you allow it') {
                    $script:WriterOn = $true
                    (& $script:Cap $kind $plat)[$flag] | Should -BeTrue -Because "$Label on $plat, $flag, writer on"
                    $script:WriterOn = $false
                    (& $script:Cap $kind $plat)[$flag] | Should -BeFalse -Because "$Label on $plat, $flag, writer off"
                } else {
                    $script:WriterOn = $false
                    ($cell.StartsWith($script:Yes) -or $cell.StartsWith($script:No)) | Should -BeTrue -Because "a cell opens with a check or a dash, not '$cell'"
                    (& $script:Cap $kind $plat)[$flag] | Should -Be $cell.StartsWith($script:Yes) -Because "$Label on $plat, $flag, says '$cell'"
                }
            }
        }
    }
}
