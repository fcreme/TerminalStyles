# Pester 5 tests: every download turns TLS 1.2 on first and puts the setting
# back, and the picker's prefetch job is handed Enable-Tls12 as text.
#
# On Windows PowerShell 5.1 the session's default can leave TLS 1.2 out, and
# every host refuses anything older. The update path already did this; the
# background and font downloads did not, so every background failed silently
# and was remembered as unreachable.
#
# The job is the odd one out: Start-ThreadJob shares this process's setting,
# Start-Job is another process with its own setting and none of the module's
# functions -- which is why it is handed the function as text.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    $script:tstylesPath = Join-Path $repoRoot 'tstyles.ps1'
}

Describe 'downloads and TLS 1.2' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $script:savedTls = [Net.ServicePointManager]::SecurityProtocol
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:root -Force | Out-Null
            $script:TStylesDataRoot = $script:root

            # Each download, run once against a network that is down.
            $script:runCase = {
                param($Name)
                $r = $script:root
                switch ($Name) {
                    'a background download' {
                        $styleDir = Join-Path $r 'styles/x'
                        New-Item -ItemType Directory -Path $styleDir -Force | Out-Null
                        [System.IO.File]::WriteAllText((Join-Path $styleDir 'scheme.json'), '{"name":"x"}')
                        Get-StyleBundledBackground -StyleDir $styleDir | Out-Null
                    }
                    'a background refresh' {
                        $cacheDir = Join-Path $r 'cache/x'
                        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
                        $img = Join-Path $cacheDir 'background.gif'
                        [System.IO.File]::WriteAllText($img, 'GIF89a')
                        Update-CachedBackground -CachePath $img -StyleName 'x' -CacheDir $cacheDir | Out-Null
                    }
                    'a font download' {
                        $font = [pscustomobject]@{ name = 'F'; url = 'https://example.invalid/f.zip'; sha256 = '0'; files = @() }
                        try { Resolve-FontPackage -Font $font -CacheRoot (Join-Path $r 'fonts') | Out-Null } catch { }
                    }
                }
            }
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedRoot
            [Net.ServicePointManager]::SecurityProtocol = $script:savedTls
        }

        It '<Name> turns TLS 1.2 on first and puts the setting back' -ForEach @(
            @{ Name = 'a background download' }
            @{ Name = 'a background refresh' }
            @{ Name = 'a font download' }
        ) {
            $script:calls = [System.Collections.Generic.List[string]]::new()
            Mock Enable-Tls12 { $script:calls.Add('on'); 'before' }
            Mock Invoke-WebRequest { $script:calls.Add('request'); throw 'offline' }
            Mock Restore-SecurityProtocol { $script:calls.Add("back:$Previous") }

            & $script:runCase $Name

            $list = @($script:calls)
            $list[0] | Should -BeExactly 'on'
            @($list | Where-Object { $_ -ceq 'request' }).Count | Should -BeGreaterThan 0
            $list[-1] | Should -BeExactly 'back:before'
            @($list | Where-Object { $_ -ceq 'on' }).Count | Should -Be 1
        }

        It '<Name> really offers TLS 1.2 on Windows PowerShell' -ForEach @(
            @{ Name = 'a background download' }
            @{ Name = 'a background refresh' }
            @{ Name = 'a font download' }
        ) -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls
            $script:seen = @()
            Mock Invoke-WebRequest { $script:seen += [Net.ServicePointManager]::SecurityProtocol; throw 'offline' }

            & $script:runCase $Name

            $script:seen.Count | Should -BeGreaterThan 0
            foreach ($p in $script:seen) {
                ($p -band [Net.SecurityProtocolType]::Tls12) | Should -Be ([Net.SecurityProtocolType]::Tls12)
            }
            [Net.ServicePointManager]::SecurityProtocol | Should -Be ([Net.SecurityProtocolType]::Tls) `
                -Because 'the download leaves the session''s setting as it found it'
        }
    }
}

Describe 'the picker''s prefetch job' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $tokens = $null; $errs = $null
            $path = Join-Path (Get-Module TerminalStyles).ModuleBase 'tstyles.ps1'
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errs)
            $starts = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.CommandElements[0].Extent.Text -eq '$jobStarter'
            }, $true))
            $script:startText = $starts[0].Extent.Text
            $script:startCount = $starts.Count
        }
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $script:TStylesDataRoot = $TestDrive
            $script:kept = $null
            function Keep-JobArguments {
                param($ScriptBlock, $ArgumentList)
                $script:kept = @{ Script = $ScriptBlock; Args = @($ArgumentList) }
            }
            $jobStarter = 'Keep-JobArguments'
            $missingPaths = @(Join-Path $TestDrive 'styles/jobstyle')
            Invoke-Expression $script:startText
        }
        AfterEach {
            $script:TStylesDataRoot = $script:savedRoot
        }

        It 'finds exactly one job start' {
            $script:startCount | Should -Be 1
        }

        It 'the job is handed Enable-Tls12 itself' {
            $script:kept.Args.Count | Should -Be 3
            $script:kept.Args[2] | Should -BeExactly ${function:Enable-Tls12}.ToString()
        }

        It 'the job runs it before its first request' {
            $flag = Join-Path $TestDrive 'tls-flag'
            $script:flagBefore = @()
            Mock Invoke-WebRequest { $script:flagBefore += (Test-Path -LiteralPath $flag); throw 'offline' }
            $code = "Set-Content -LiteralPath '$flag' -Value 1"

            & $script:kept.Script $script:kept.Args[0] $script:kept.Args[1] $code

            $script:flagBefore.Count | Should -BeGreaterThan 0
            $script:flagBefore[0] | Should -BeTrue
        }

        It 'a real job can run it' -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
            # Start-Job is another process, which is where this matters. The text
            # it is handed first takes TLS 1.2 away and swaps the download for a
            # recorder, so the job reaches no network.
            $seen = Join-Path $TestDrive 'seen.txt'
            $code = @"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls
& { $($script:kept.Args[2]) }
function global:Invoke-WebRequest {
    [System.IO.File]::AppendAllText('$seen', "`$([Net.ServicePointManager]::SecurityProtocol);")
    throw 'offline'
}
"@
            $job = Start-Job -ScriptBlock $script:kept.Script -ArgumentList $script:kept.Args[0], $script:kept.Args[1], $code
            try     { $null = Wait-Job -Job $job -Timeout 60 }
            finally { Remove-Job -Job $job -Force }

            [System.IO.File]::Exists($seen) | Should -BeTrue -Because 'the job has to reach its first request'
            @([System.IO.File]::ReadAllText($seen) -split ';')[0] | Should -Match 'Tls12'
        }
    }
}

Describe 'the picker keeps TLS 1.2 on until the job has stopped' {
    It 'enables before the job starts and restores after Remove-Job' {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:tstylesPath, [ref]$tokens, [ref]$errs)
        $fn = $ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TerminalStyle'
        }, $true)
        $fn | Should -Not -BeNullOrEmpty
        $isCmd = { param($n) $n -is [System.Management.Automation.Language.CommandAst] }
        $cmds = @($fn.Body.FindAll($isCmd, $true))

        $enable = @($cmds | Where-Object { $_.GetCommandName() -eq 'Enable-Tls12' })
        $start = @($cmds | Where-Object { $_.CommandElements[0].Extent.Text -eq '$jobStarter' })
        $enable.Count | Should -BeGreaterThan 0
        $start.Count | Should -Be 1
        $enable[0].Extent.StartOffset | Should -BeLessThan $start[0].Extent.StartOffset

        $tries = @($fn.Body.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.TryStatementAst] -and $n.Finally -and
            @($n.Finally.FindAll({ param($c)
                $c -is [System.Management.Automation.Language.CommandAst] -and $c.GetCommandName() -eq 'Remove-Job'
            }, $true)).Count -gt 0
        }, $true) | Sort-Object { $_.Finally.Extent.EndOffset - $_.Finally.Extent.StartOffset })
        $tries.Count | Should -BeGreaterThan 0
        $inFinally = @($tries[0].Finally.FindAll($isCmd, $true))
        $remove = @($inFinally | Where-Object { $_.GetCommandName() -eq 'Remove-Job' })
        $restore = @($inFinally | Where-Object { $_.GetCommandName() -eq 'Restore-SecurityProtocol' })
        $restore.Count | Should -BeGreaterThan 0
        $restore[0].Extent.StartOffset | Should -BeGreaterThan $remove[0].Extent.StartOffset
    }
}
