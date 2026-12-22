# Pester 5 tests: the picker, the tuner and the creator take the first copy of
# settings.json as they open, and no longer roll settings.json.bak there.
#
# The roll on open was meant as crash recovery, and spent the one undo on
# browsing: open the picker, press Esc, and the .bak that held the file before
# the user's last apply held the file as it is now (audit s04-2). Crash
# recovery is the preview session's record copy; the .bak is rolled by the
# writes that commit -- the tuner's and the creator's saves through
# Apply-StyleDirect, and the picker's Enter from the file it found. What each
# takes on opening is the first copy, settings.json.bak-<stamp>, which is
# taken once and never overwritten, so it spends nothing.
#
# Shape pins: the three key loops need a console no test can give them (see
# tests/Preview-Wiring.Tests.ps1). What the calls do is tested in
# tests/WTSettings-KeptCopy.Tests.ps1 and tests/FilePreview-CommitBackup.Tests.ps1.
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
    $script:astOf = { param([string]$Name) InModuleScope TerminalStyles -Parameters @{ N = $Name } { param($N) (Get-Command $N).ScriptBlock.Ast } }
    $script:callsTo = {
        param($Ast, [string]$Name)
        @($Ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $Name }, $true))
    }
    $script:varsNamed = {
        param($Ast, [string]$Name)
        @($Ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -eq $Name }, $true))
    }
}

Describe 'opening a preview owner takes the first copy, not the .bak' {
    It '<_> takes the first copy once, as it opens' -ForEach @('Invoke-TerminalStyle', 'Invoke-TerminalStyleTune', 'Invoke-TerminalStyleCreate') {
        $ast = & $script:astOf $_
        $takes = @(& $script:callsTo $ast 'Save-WTSettingsKeptCopy')
        $takes.Count | Should -Be 1

        # Its result goes straight to the note the frame paints.
        $p = $takes[0].Parent; $noteCall = $null; $assign = $null
        while ($p) {
            if (-not $noteCall -and $p -is [System.Management.Automation.Language.CommandAst] -and
                $p.GetCommandName() -eq 'Get-WTSettingsKeptCopyNote') { $noteCall = $p }
            if ($noteCall -and $p -is [System.Management.Automation.Language.AssignmentStatementAst]) { $assign = $p; break }
            $p = $p.Parent
        }
        $noteCall | Should -Not -BeNullOrEmpty -Because $takes[0].Extent.Text
        $assign | Should -Not -BeNullOrEmpty
        $assign.Left.Extent.Text | Should -Be '$keptCopyNote'
    }

    It 'the tuner and the creator roll no .bak of their own' {
        foreach ($name in 'Invoke-TerminalStyleTune', 'Invoke-TerminalStyleCreate') {
            @(& $script:callsTo (& $script:astOf $name) 'Save-SettingsBackup').Count | Should -Be 0 `
                -Because "$name's save goes through Apply-StyleDirect, which rolls it after the preview is out"
        }
    }

    It 'every .bak the picker rolls is from the file it found' {
        $rolls = @(& $script:callsTo (& $script:astOf 'Invoke-TerminalStyle') 'Save-SettingsBackup')
        $rolls.Count | Should -BeGreaterOrEqual 1 -Because 'control: the loop below must have something to check'
        foreach ($r in $rolls) {
            @($r.CommandElements | Where-Object {
                $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'From' }).Count |
                Should -Be 1 -Because $r.Extent.Text
        }
    }

    It '<_> paints the note it took' -ForEach @('Invoke-TerminalStyle', 'Invoke-TerminalStyleTune', 'Invoke-TerminalStyleCreate') {
        $ast = & $script:astOf $_
        $reads = @(& $script:varsNamed $ast 'keptCopyNote' | Where-Object {
            -not ($_.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Parent.Left -eq $_) })
        $reads.Count | Should -BeGreaterOrEqual 1 -Because 'a note nothing paints is never seen'
        @(& $script:varsNamed $ast 'backupNote').Count | Should -Be 0
    }
}
