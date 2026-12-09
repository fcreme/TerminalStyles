# Runs each step's own `run:` script from .github/workflows/release-drift.yml
# in a child engine of the same kind as this one (Windows PowerShell 5.1 on
# that CI leg), with Find-PSResource and git replaced by functions that answer
# from the lists a test gives. The Gallery is never reached and git never runs
# against this repo, so what is measured is the verdict each step reaches and
# the line it prints, not a copy of the logic.

BeforeAll {
    $script:Root = Split-Path -Parent $PSScriptRoot
    $script:Workflow = [System.IO.File]::ReadAllText(
        (Join-Path $script:Root '.github/workflows/release-drift.yml'),
        (New-Object System.Text.UTF8Encoding($false)))

    function Get-StepScript {
        param([Parameter(Mandatory)][string]$Name)
        $lines = $script:Workflow -split "`r?`n"
        $at = -1
        $namePattern = '^\s*-\s+name:\s*' + [regex]::Escape($Name) + '\s*$'
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match $namePattern) { $at = $i; break }
        }
        if ($at -lt 0) { throw "No step named '$Name' in release-drift.yml." }
        $indent = -1
        $runAt = -1
        for ($i = $at + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^(\s*)run:\s*\|\s*$') {
                $indent = $Matches[1].Length
                $runAt = $i
                break
            }
        }
        if ($runAt -lt 0) { throw "Step '$Name' has no run: block." }
        $body = New-Object System.Collections.Generic.List[string]
        for ($i = $runAt + 1; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            if ($line.Trim().Length -eq 0) { $body.Add($line); continue }
            $lead = $line.Length - $line.TrimStart().Length
            if ($lead -le $indent) { break }
            $body.Add($line)
        }
        $least = ($body | Where-Object { $_.Trim().Length -gt 0 } |
                    ForEach-Object { $_.Length - $_.TrimStart().Length } |
                    Measure-Object -Minimum).Minimum
        $out = foreach ($l in $body) {
            if ($l.Trim().Length -eq 0) { '' } else { $l.Substring($least) }
        }
        return ($out -join "`n")
    }

    function ConvertTo-Literal {
        param([string[]]$Value)
        $items = @($Value | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" })
        return '@(' + ($items -join ', ') + ')'
    }

    function Invoke-DriftStep {
        param(
            [Parameter(Mandatory)][string]$Step,
            [string[]]$Published = @(),
            [string[]]$Tags = @(),
            [string[]]$Known = @()
        )
        $work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $docs = Join-Path $work 'docs'
        New-Item -ItemType Directory -Path $docs -Force | Out-Null
        $knownText = ''
        if (@($Known).Count -gt 0) { $knownText = (@($Known) -join "`n") + "`n" }
        [System.IO.File]::WriteAllText((Join-Path $docs 'unshipped-versions.txt'), $knownText,
            (New-Object System.Text.UTF8Encoding($false)))

        $prelude = @"
`$ErrorActionPreference = 'Stop'   # as GitHub's pwsh shell sets it
`$env:GITHUB_WORKSPACE = '$($work -replace "'", "''")'
`$script:StubPublished = $(ConvertTo-Literal $Published)
`$script:StubTags = $(ConvertTo-Literal $Tags)
function Find-PSResource {
    [CmdletBinding()]
    param([string]`$Name, [string]`$Repository, [string]`$Version)
    `$all = @(`$script:StubPublished | ForEach-Object { [pscustomobject]@{ Version = [version]`$_ } })
    if (`$Version -eq '*') { return `$all }
    `$all | Sort-Object Version -Descending | Select-Object -First 1
}
function git {
    # Newest first, as ``git tag --sort=-v:refname`` gives them; step 2 does not care about order.
    `$script:StubTags | Sort-Object -Descending {
        `$v = `$null
        if ([version]::TryParse((`$_ -replace '^v', ''), [ref]`$v)) { `$v } else { [version]'0.0' }
    }
}

"@
        $file = Join-Path $work 'step.ps1'
        [System.IO.File]::WriteAllText($file, $prelude + (Get-StepScript -Name $Step) + "`n",
            (New-Object System.Text.UTF8Encoding($true)))

        $engine = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        $out = & $engine -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file 2>$null
        $code = $LASTEXITCODE
        return [pscustomobject]@{ ExitCode = [int]$code; Output = [string[]]@($out) }
    }
}

Describe 'release-drift.yml' {
    BeforeAll {
        $script:newest = 'Compare the newest tag with what PSGallery serves'
        $script:every = 'Every tag, and every published version'
    }

    It 'fails on a version the Gallery lists with no tag, and names it' {
        $r = Invoke-DriftStep -Step $script:every -Published '0.10.0', '0.10.1' -Tags 'v0.10.0'
        $r.ExitCode | Should -Be 1 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match '::error::On the Gallery but never tagged: 0\.10\.1' -Because ($r.Output -join ' | ')
    }

    It 'passes when every published version has a tag and every tag is published or recorded' {
        $r = Invoke-DriftStep -Step $script:every -Published '0.9.9', '0.10.0' -Tags 'v0.8.22', 'v0.9.9', 'v0.10.0' -Known '0.8.22'
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match 'every version on the Gallery has a tag' -Because ($r.Output -join ' | ')
    }

    It 'still fails on a tag that was never published and is not recorded' {
        $r = Invoke-DriftStep -Step $script:every -Published '0.10.0' -Tags 'v0.10.0', 'v0.10.1'
        $r.ExitCode | Should -Be 1 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match '::error::Tagged but never published, and not recorded: 0\.10\.1' -Because ($r.Output -join ' | ')
    }

    It 'names both kinds of gap in one run' {
        $r = Invoke-DriftStep -Step $script:every -Published '0.10.0', '0.10.2' -Tags 'v0.10.0', 'v0.10.1'
        $r.ExitCode | Should -Be 1 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match '::error::Tagged but never published, and not recorded: 0\.10\.1' -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match '::error::On the Gallery but never tagged: 0\.10\.2' -Because ($r.Output -join ' | ')
    }

    It 'does not count a tag that is not a version' {
        $r = Invoke-DriftStep -Step $script:every -Published '0.10.0' -Tags 'v0.10.0', 'vlatest'
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match 'every version on the Gallery has a tag' -Because ($r.Output -join ' | ')
    }

    It 'does not call a Gallery ahead of every tag up to date' {
        $r = Invoke-DriftStep -Step $script:newest -Published '0.10.0', '0.10.1' -Tags 'v0.10.0'
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match 'PSGallery is on 0\.10\.1, ahead of the newest tag \(v0\.10\.0\)' -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Not -Match 'up to date' -Because ($r.Output -join ' | ')
    }

    It 'says up to date when the newest tag is what the Gallery serves' {
        $r = Invoke-DriftStep -Step $script:newest -Published '0.10.0' -Tags 'v0.9.9', 'v0.10.0'
        $r.ExitCode | Should -Be 0 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match 'PSGallery is up to date\.' -Because ($r.Output -join ' | ')
    }

    It 'still fails when the newest tag has not shipped' {
        $r = Invoke-DriftStep -Step $script:newest -Published '0.10.0' -Tags 'v0.10.0', 'v0.10.1'
        $r.ExitCode | Should -Be 1 -Because ($r.Output -join ' | ')
        ($r.Output -join "`n") | Should -Match '::error::PSGallery is on 0\.10\.0 but the newest tag is 0\.10\.1' -Because ($r.Output -join ' | ')
    }
}
