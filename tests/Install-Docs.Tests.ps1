# The first command on every install page has to exist in the PowerShell the
# reader is sitting in. Install-PSResource is not in Windows PowerShell 5.1, the
# PowerShell that comes with Windows, so each page gives that one the one-line
# installer, which does run there.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
}

Describe 'the install pages' {

    It '<_> gives each PowerShell a command it has' -ForEach 'README.md', 'docs/wiki/Install.md', 'docs/index.html' {
        $path = Join-Path $script:Root $_
        $text = [System.IO.File]::ReadAllText($path)
        if ($_ -like '*.html') {
            $text = $text -replace '<[^>]+>', ''
            $text = $text.Replace('&gt;', '>')
        }
        $one = 'iwr -useb https://raw\.githubusercontent\.com/fcreme/TerminalStyles/main/install\.ps1 \| iex'
        $text | Should -Match ('(?s)Install-PSResource -Name TerminalStyles.*Windows PowerShell 5\.1.*' + $one)
        $text | Should -Not -Match 'rare on modern Windows'
    }
}
