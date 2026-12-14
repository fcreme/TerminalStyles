# Pester 5 tests for where the two $PROFILE writers put the loader block.
#
# install.ps1's Register-LoaderInProfile and lib/update.ps1's
# Invoke-TerminalStylesRegister both write the same BEGIN/END block into a
# user-owned file. A block already there is replaced where it is, so a line the
# user put after it keeps winning, and the file is otherwise left byte for byte.
# The installer is fetched and piped to iex, so it cannot share the module's code
# and this file keeps the two copies in step by comparing the bytes they write.
#
# install.ps1 is dot-sourced in the Describe's BeforeAll, OUTSIDE InModuleScope:
# it defines functions the module also has, and the two worlds stay apart. The
# block text the module wrote is carried across in a variable.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $b = '# ===== TerminalStyles BEGIN ====='
    $e = '# ===== TerminalStyles END ====='
    $old = "Import-Module 'C:\old\TerminalStyles.psd1' -DisableNameChecking"
    $script:fixtures = @(
        @{ Name = 'middle'
           Text = "# mine1`n$b`n$old`n$e`nSet-PSReadLineOption -Colors @{}`n# mine2`n" }
        @{ Name = 'crlf'
           Text = "# mine1`r`n$b`r`n$old`r`n$e`r`nSet-PSReadLineOption -Colors @{}`r`n# mine2`r`n" }
        @{ Name = 'last-no-newline'
           Text = "# mine`r`n$b`r`n$old`r`n$e" }
        @{ Name = 'two-blocks'
           Text = "# mine1`r`n$b`r`n$old`r`n$e`r`n# between`r`n$b`r`n$old`r`n$e`r`n# mine2`r`n" }
        @{ Name = 'none'
           Text = "# mine`r`n" }
    )
}

BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'both $PROFILE writers place the block the same way' -ForEach $script:fixtures {
    BeforeAll {
        $installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $installPath

        $script:begin = '# ===== TerminalStyles BEGIN ====='
        $script:end   = '# ===== TerminalStyles END ====='
        $script:pattern = "(?ms)$([regex]::Escape($script:begin))(?:(?!$([regex]::Escape($script:begin)))[\s\S])*?$([regex]::Escape($script:end))\r?\n?"
        $script:utf8 = [System.Text.UTF8Encoding]::new($false)
        # A path with a replacement token in it, kept literal by both writers.
        $script:psd1 = Join-Path $TestDrive 'a$_b/TerminalStyles.psd1'

        $dir = Join-Path $TestDrive ('place-' + [guid]::NewGuid().Guid.Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $script:viaRegister  = Join-Path $dir 'register.ps1'
        $script:viaInstaller = Join-Path $dir 'installer.ps1'
        [System.IO.File]::WriteAllBytes($script:viaRegister,  $script:utf8.GetBytes($Text))
        [System.IO.File]::WriteAllBytes($script:viaInstaller, $script:utf8.GetBytes($Text))

        InModuleScope TerminalStyles -Parameters @{ P = $script:viaRegister; V = $script:psd1 } {
            param($P, $V)
            Mock Get-ModuleImportTarget { [pscustomobject]@{ Kind = 'Path'; Value = $V } }
            Mock Get-TerminalStylesInstallKind { 'Gallery' }
            $t = [pscustomobject]@{ Label = 'PowerShell 7'; ProfilePath = $P }
            Invoke-TerminalStylesRegister -Force -Yes -Targets @($t) *> $null
        }

        $written = $script:utf8.GetString([System.IO.File]::ReadAllBytes($script:viaRegister))
        $script:registerText = $written
        $script:blockText = [regex]::Match($written, $script:pattern).Value.TrimEnd("`r", "`n")

        Register-LoaderInProfile -ProfilePath $script:viaInstaller -Label 'PowerShell 7' `
            -InstallDir $dir -LoaderBegin $script:begin -LoaderEnd $script:end `
            -LoaderBody $script:blockText 6>&1 | Out-Null
    }

    It '<Name>: install.ps1 and register write the same bytes' {
        [System.IO.File]::ReadAllBytes($script:viaInstaller) | Should -Be ([System.IO.File]::ReadAllBytes($script:viaRegister))
    }

    It '<Name>: every byte outside the old block is kept' -Skip:($Name -eq 'none') {
        $expected = [regex]::Replace($Text, $script:pattern, '')
        $actual   = [regex]::Replace($script:registerText, $script:pattern, '')
        $actual | Should -BeExactly $expected
        # Exactly one block is left, and it is the new one.
        [regex]::Matches($script:registerText, $script:pattern).Count | Should -Be 1
    }

    It '<Name>: keeps a path with $_ in it literally' {
        $script:blockText | Should -Match ([regex]::Escape($script:psd1.Replace("'", "''")))
        $script:registerText.Length | Should -BeLessThan ($Text.Length + 400)
    }

    It 'leaves the lines after the block after it' -Skip:($Name -ne 'middle') {
        $script:registerText.IndexOf('Set-PSReadLineOption') | Should -BeGreaterThan $script:registerText.IndexOf($script:end)
        $script:registerText | Should -Match ([regex]::Escape("$($script:end)`nSet-PSReadLineOption"))
    }
}
