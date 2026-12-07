# Pester 5 tests: the functions install.ps1 duplicates from the module must
# stay byte-equivalent to the module's own.
#
# install.ps1 is the bootstrap. It is fetched and piped to `iex` before the
# module exists on disk, so it cannot dot-source the library -- it carries its
# own copy of Get-TStylesPlatform, Get-TStylesDataRoot and
# Get-PowerShellEngineCandidate. All three say "duplicated ... keep in sync" and
# nothing checked that they were.
#
# The module side is BOTH tstyles.ps1 and terminals.ps1. It was tstyles.ps1
# alone, and that is why the fourth duplicate went unchecked for a release:
# Get-RcFileEncoding lives in terminals.ps1, so the installer's copy of the one
# rule that keeps a user's non-UTF-8 $PROFILE byte intact was compared against
# nothing at all.
#
# The reason it matters is not just tidiness. `tstyles update` on a bootstrap
# install runs `Invoke-Expression $installerScript` (lib/update.ps1) -- INSIDE
# the module's scope. So install.ps1's copies do not merely sit beside the
# module's, they REPLACE them for the rest of that session. Anything the module
# does afterwards runs the bootstrap's version.
#
# Found drifted: the module returned [pscustomobject], install.ps1 returned raw
# hashtables. lib/update.ps1's uninstall path does
# `foreach ($exe in (Get-PowerShellEngineCandidate).Exe)` -- member enumeration,
# which the two types do not treat identically across PowerShell versions. So
# `tstyles update` followed by `tstyles uninstall` in one tab ran a different
# function from the same call in a fresh tab.
#
# Comments are excluded from the comparison: the two copies explain themselves
# differently on purpose (one says "duplicated from tstyles.ps1", the other does
# not). Code is what has to match.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# A twin that was deliberately RENAMED still has to be compared. install.ps1's
# Get-ProfileFileEncoding is terminals.ps1's Get-RcFileEncoding, and its
# Read-ProfileFileText is terminals.ps1's Read-RcFileText: the distinct names
# are on purpose -- they stop a reader taking the two for one shared function
# -- but pairing by name alone would drop them out of $SharedFns and leave them
# compared against nothing, which is the failure this file's own header
# describes.
#
# One renamed twin can CALL another: Read-ProfileFileText asks
# Get-ProfileFileEncoding exactly where Read-RcFileText asks Get-RcFileEncoding.
# So the install side's tokens are mapped through the same pairs before the
# comparison. Without that the two bodies differ in that one call and the twin
# is permanently red while saying nothing about whether the code drifted; a
# wrong map entry still fails loudly, on that token.
#
# At FILE scope deliberately. The pairing is needed in BeforeDiscovery (the
# -ForEach that generates the per-function tests) and again in BeforeAll (the
# body that runs them), which are different scopes; a copy in each is a second
# implementation of the rule this file exists to enforce.
$script:RenamedTwins = @{
    'Get-ProfileFileEncoding'   = 'Get-RcFileEncoding'
    'Read-ProfileFileText'      = 'Read-RcFileText'
    'ConvertTo-ProfileFileText' = 'ConvertTo-RcFileText'
}

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent

    function script:Get-FunctionNames([string]$Path) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $Path, [ref]$null, [ref]$null)
        @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
            ForEach-Object { $_.Name })
    }

    $installFns = script:Get-FunctionNames (Join-Path $repoRoot 'install.ps1')
    $moduleFns  = @(script:Get-FunctionNames (Join-Path $repoRoot 'tstyles.ps1')) +
                  @(script:Get-FunctionNames (Join-Path $repoRoot 'terminals.ps1'))
    $script:SharedFns = @(
        @($installFns | Where-Object { $moduleFns -contains $_ }) +
        @($script:RenamedTwins.Keys | Where-Object {
            $installFns -contains $_ -and $moduleFns -contains $script:RenamedTwins[$_] })
    ) | Sort-Object -Unique
}

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent

    # Enumerated AGAIN here. Pester runs BeforeDiscovery in the discovery scope,
    # so $script:SharedFns is $null by the time an It body executes -- the
    # -ForEach cases above use the discovery copy and are fine, a loop or a count
    # inside an It body is not. This file tripped it on its first run, hours
    # after the same trap was fixed in Lib-Loading.Tests.ps1.
    $installAst = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $script:repoRoot 'install.ps1'), [ref]$null, [ref]$null)
    # Both module files, for the reason in the header: a duplicate whose
    # original lives in terminals.ps1 was compared against nothing.
    $script:ModuleFiles = @(
        (Join-Path $script:repoRoot 'tstyles.ps1'),
        (Join-Path $script:repoRoot 'terminals.ps1')
    )
    $nameOf = { param($a) @($a.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        ForEach-Object { $_.Name }) }
    $iNames = & $nameOf $installAst
    $mNames = @(foreach ($f in $script:ModuleFiles) {
        & $nameOf ([System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$null))
    })
    # The same map as the file-scope one above, and for the same reason the
    # function lists either side of it are enumerated twice: BeforeDiscovery and
    # BeforeAll are different scopes and a file-scope variable does not reach
    # this one. Neither copy can silently rot -- drop the entry here and
    # 'still duplicates the ones it is supposed to' fails; drop it above and the
    # per-function test for the twin is never generated, which the same
    # assertion catches.
    $script:RenamedTwins = @{
        'Get-ProfileFileEncoding'   = 'Get-RcFileEncoding'
        'Read-ProfileFileText'      = 'Read-RcFileText'
        'ConvertTo-ProfileFileText' = 'ConvertTo-RcFileText'
    }
    $script:SharedFns = @(
        @($iNames | Where-Object { $mNames -contains $_ }) +
        @($script:RenamedTwins.Keys | Where-Object {
            $iNames -contains $_ -and $mNames -contains $script:RenamedTwins[$_] })
    ) | Sort-Object -Unique

    # Code only: tokens inside the function's extent, minus comments and layout.
    # A regex that stripped '#' to end-of-line would also gut any hex colour or
    # '#' inside a string, which this repo is full of.
    #
    # -Rename maps a token's text to the name it has on the other side, for a
    # renamed twin that calls another (see the map at the top of this file).
    # Whole tokens only, so a string or a variable that merely contains a
    # twin's name is compared as written.
    function script:Get-FunctionCode {
        param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name,
              [hashtable]$Rename)
        $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$null)
        $fn = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $n.Name -eq $Name }, $true))
        if (-not $fn) { return $null }
        # The BODY, not the whole declaration: the `function <Name>` tokens are
        # the one part of a deliberately-renamed twin that is SUPPOSED to
        # differ, and comparing them would make the twin permanently red while
        # saying nothing about whether the code drifted. Everything a caller can
        # observe -- param block, attributes, statements -- is inside the body.
        $start = $fn[0].Body.Extent.StartOffset
        $end   = $fn[0].Body.Extent.EndOffset
        (($tokens | Where-Object {
            $_.Extent.StartOffset -ge $start -and $_.Extent.EndOffset -le $end -and
            $_.Kind -ne 'Comment' -and $_.Kind -ne 'NewLine' -and $_.Kind -ne 'EndOfInput'
        }) | ForEach-Object {
            if ($Rename -and $Rename.ContainsKey($_.Text)) { $Rename[$_.Text] } else { $_.Text }
        }) -join ' '
    }
}

Describe 'install.ps1 duplicates the module faithfully' {

    It 'still duplicates the ones it is supposed to' {
        # If this drops to zero the rest of the file silently tests nothing --
        # the exact failure mode this suite has been cleaning up all week.
        @($script:SharedFns).Count | Should -BeGreaterOrEqual 3
        foreach ($n in 'Get-TStylesPlatform', 'Get-TStylesDataRoot', 'Get-PowerShellEngineCandidate',
                       'Get-ProfileFileEncoding', 'Read-ProfileFileText', 'Test-PathIsSymlink',
                       'Get-StyleContentHash', 'Get-InstalledStyleHash', 'Test-StyleDirectoryIsUsers',
                       'Initialize-ReplaceTemp', 'ConvertTo-ProfileFileText',
                       'Resolve-PowerShellEnginePath', 'Invoke-FreshPowerShell', 'Test-PolicyResolved') {
            $script:SharedFns | Should -Contain $n -Because (
                "$n is duplicated into install.ps1 and this file is what compares the two copies")
        }
    }

    It '<_> is identical in install.ps1 and the module' -ForEach $script:SharedFns {
        # The install side read through the twin names, so a renamed twin that
        # calls another compares equal to the module's call (see -Rename).
        $a = script:Get-FunctionCode -Path (Join-Path $script:repoRoot 'install.ps1') -Name $_ -Rename $script:RenamedTwins
        $b = $null
        $from = $null
        # The module-side name, which is the same one unless this is a twin
        # whose two halves were deliberately given different names.
        $moduleName = if ($script:RenamedTwins.ContainsKey($_)) { $script:RenamedTwins[$_] } else { $_ }
        foreach ($f in $script:ModuleFiles) {
            $b = script:Get-FunctionCode -Path $f -Name $moduleName
            if ($b) { $from = (Split-Path -Leaf $f); break }
        }
        $a | Should -Not -BeNullOrEmpty
        $b | Should -Not -BeNullOrEmpty -Because 'the module half has to be found, or this compares nothing'
        $a | Should -Be $b -Because @"
$_ is duplicated in install.ps1 and must match the module's copy ($from) exactly.
`tstyles update` Invoke-Expressions install.ps1 INSIDE the module's scope, so a
drifted copy replaces the module's version for the rest of that session.
"@
    }

    It 'the engine list is the same shape the module''s consumers expect' {
        # The drift that was actually there. lib/update.ps1's uninstall does
        # `foreach ($exe in (Get-PowerShellEngineCandidate).Exe)`, so whatever
        # install.ps1 leaves behind has to answer member enumeration the same way.
        $TStylesInstallNoRun = $true
        . (Join-Path $script:repoRoot 'install.ps1')
        foreach ($platform in 'Windows', 'MacOS', 'Linux') {
            $engines = @(Get-PowerShellEngineCandidate -Platform $platform)
            @($engines).Count | Should -BeGreaterThan 0
            foreach ($e in $engines) {
                $e | Should -BeOfType [pscustomobject] -Because 'the module returns these, and update overwrites the module''s copy'
            }
            @($engines.Exe)   | Should -Not -BeNullOrEmpty -Because 'uninstall enumerates .Exe over the array'
            @($engines.Exe).Count   | Should -Be @($engines).Count
            @($engines.Label).Count | Should -Be @($engines).Count
        }
    }
}
