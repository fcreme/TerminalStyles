# Pester 5 tests: the picker, the tuner and the creator take no copy of
# settings.json as they open. The first copy is taken at the first change one
# of them commits, with the .bak, from the file as it was found.
#
# The roll on open was meant as crash recovery, and spent the one undo on
# browsing: open the picker, press Esc, and the .bak that held the file before
# the user's last apply held the file as it is now (audit s04-2). Crash
# recovery is the preview session's record copy; the .bak is rolled by the
# writes that commit -- the tuner's and the creator's saves through
# Apply-StyleDirect, and the picker's Enter from the file it found. The first
# copy, settings.json.bak-<stamp>, went the same way: taken as a menu opened,
# it was a new file in the user's folder for an Esc that changed nothing, and
# it could be another tab's preview, since nothing checks whether a session
# is still open. Save-SettingsBackup takes it, at a change that commits; the
# tuner's and the creator's saves take it from the file their session found,
# before they put the file back (Save-WTSettingsSessionKeptCopy).
#
# The key loops need a console no test can give them (see
# tests/Preview-Wiring.Tests.ps1), so their wiring is pinned by shape, by what
# is bound where; the picker's hook is lifted out of the picker and run. What
# the calls do is tested in tests/WTSettings-KeptCopy.Tests.ps1 and
# tests/FilePreview-CommitBackup.Tests.ps1.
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
    # The argument bound to -Name in a call: the element after the parameter,
    # or the value of -Name:value. $null when the call does not bind it.
    $script:argOf = {
        param($Call, [string]$Name)
        $el = @($Call.CommandElements)
        for ($i = 0; $i -lt $el.Count; $i++) {
            if ($el[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $el[$i].ParameterName -eq $Name) {
                if ($el[$i].Argument) { return $el[$i].Argument }
                if ($i + 1 -lt $el.Count) { return $el[$i + 1] }
            }
        }
        $null
    }
    $script:pickerAst = & $script:astOf 'Invoke-TerminalStyle'
    $script:sessionCommits = @(& $script:callsTo $script:pickerAst 'Complete-FilePreview' | Where-Object {
        $s = & $script:argOf $_ 'Session'
        $s -and $s.Extent.Text -eq '$settingsSession' })
}

Describe 'opening a preview owner takes no copy of settings.json' {
    It '<_> takes no first copy as it opens, and paints no note of one' -ForEach @('Invoke-TerminalStyle', 'Invoke-TerminalStyleTune', 'Invoke-TerminalStyleCreate') {
        $ast = & $script:astOf $_
        @(& $script:callsTo $ast 'Save-WTSettingsKeptCopy').Count | Should -Be 0 `
            -Because 'the first copy is taken at a change that commits (Save-SettingsBackup, Save-WTSettingsSessionKeptCopy); an Esc changes nothing'
        @(& $script:callsTo $ast 'Get-WTSettingsKeptCopyNote').Count | Should -Be 0
        @(& $script:varsNamed $ast 'keptCopyNote').Count | Should -Be 0
        @(& $script:varsNamed $ast 'backupNote').Count | Should -Be 0
    }

    It '<Name> takes the first copy from the file its session found, at its save, before the preview comes out' -ForEach @(
        # The tuner's apply is Complete-TuneSave's (lib/tune.ps1), carved out so
        # a test can drive it; it applies, and takes no copy and puts nothing back.
        @{ Name = 'Invoke-TerminalStyleTune';   Session = '$settingsSession'; Saves = 'Save-TunedStyle';   Applies = 'Complete-TuneSave' }
        @{ Name = 'Invoke-TerminalStyleCreate'; Session = '$session';         Saves = 'Save-CreatedStyle'; Applies = 'Apply-StyleDirect' }
    ) {
        if ($Applies -ne 'Apply-StyleDirect') {
            $helper = & $script:astOf $Applies
            @(& $script:callsTo $helper 'Apply-StyleDirect').Count | Should -BeGreaterThan 0
            @(& $script:callsTo $helper 'Save-WTSettingsSessionKeptCopy').Count | Should -Be 0
            @(& $script:callsTo $helper 'Restore-FilePreview').Count | Should -Be 0
            @(& $script:callsTo $helper 'Clear-Host').Count | Should -Be 0
        }
        $ast = & $script:astOf $Name
        $at = { param($n) $n.Extent.StartOffset }
        $takes = @(& $script:callsTo $ast 'Save-WTSettingsSessionKeptCopy')
        $takes.Count | Should -Be 1
        (& $script:argOf $takes[0] 'Session').Extent.Text | Should -Be $Session
        $take = & $at $takes[0]
        # After the style is saved: an Esc, or a save that failed, takes none.
        @(& $script:callsTo $ast $Saves | Where-Object { (& $at $_) -lt $take }).Count | Should -BeGreaterThan 0
        # Before that session's put-back, which deletes its copy of the file as
        # found, and the apply after it.
        $ends = @(& $script:callsTo $ast 'Restore-FilePreview' | Where-Object {
            $_.Extent.Text -match '\s-End\b' -and (& $script:argOf $_ 'Session').Extent.Text -eq $Session -and (& $at $_) -gt $take } |
            Sort-Object { & $at $_ })
        $applies = @(& $script:callsTo $ast $Applies | Where-Object { (& $at $_) -gt $take } | Sort-Object { & $at $_ })
        $ends.Count | Should -BeGreaterThan 0
        $applies.Count | Should -BeGreaterThan 0
        (& $at $ends[0]) | Should -BeLessThan (& $at $applies[0])
        # Said once, after the last screen clear before the apply: the apply's
        # own try answers 'exists' and says nothing.
        $kept = $takes[0].Parent.Parent
        $kept | Should -BeOfType ([System.Management.Automation.Language.AssignmentStatementAst])
        $notes = @(& $script:callsTo $ast 'Write-WTSettingsKeptCopyNote')
        $notes.Count | Should -Be 1
        (& $script:argOf $notes[0] 'Result').Extent.Text | Should -Be $kept.Left.Extent.Text
        $lastClear = (@(& $script:callsTo $ast 'Clear-Host' | Where-Object { (& $at $_) -lt (& $at $applies[0]) }) |
            ForEach-Object { & $at $_ } | Measure-Object -Maximum).Maximum
        (& $at $notes[0]) | Should -BeGreaterThan $lastClear
        (& $at $notes[0]) | Should -BeLessThan (& $at $applies[0])
    }

    It 'the tuner and the creator roll no .bak of their own' {
        foreach ($name in 'Invoke-TerminalStyleTune', 'Invoke-TerminalStyleCreate') {
            @(& $script:callsTo (& $script:astOf $name) 'Save-SettingsBackup').Count | Should -Be 0 `
                -Because "$name's save goes through Apply-StyleDirect, which rolls the .bak once the preview is out"
        }
    }
}

Describe "the picker's Enter backs up the file it found" {
    It 'every .bak the picker rolls is from the file it found' {
        $rolls = @(& $script:callsTo $script:pickerAst 'Save-SettingsBackup')
        $rolls.Count | Should -BeGreaterOrEqual 1 -Because 'control: the loop below must have something to check'
        foreach ($r in $rolls) {
            & $script:argOf $r 'From' | Should -Not -BeNullOrEmpty -Because $r.Extent.Text
        }
    }

    It 'both commits of its settings.json session are handed the hook' {
        $enter = @(& $script:callsTo $script:pickerAst 'Complete-PickerSettingsCommit' | Where-Object {
            $s = & $script:argOf $_ 'Session'; $s -and $s.Extent.Text -eq '$settingsSession' })
        $enter.Count | Should -Be 1 -Because 'Enter commits through the lib function its tests drive'
        $script:sessionCommits.Count | Should -Be 1 -Because 'the finally after an error between Enter and the commit'
        foreach ($c in @($script:sessionCommits) + $enter) {
            $hook = & $script:argOf $c 'BeforeChange'
            $hook | Should -Not -BeNullOrEmpty -Because $c.Extent.Text
            $hook.Extent.Text | Should -BeExactly '$backupFoundFile' -Because $c.Extent.Text
        }
        $want = [ordered]@{ StyleDir = '$pickedDir'; TargetName = '$Target'; BackgroundImage = '$BackgroundImage'; BackgroundImageProvided = '$bgProvided' }
        foreach ($k in $want.Keys) { (& $script:argOf $enter[0] $k).Extent.Text | Should -BeExactly $want[$k] -Because $k }
    }

    It 'the hook, run through a commit, rolls .bak and takes the first copy from the file as found, byte for byte' {
        $assigned = @($script:pickerAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$backupFoundFile' -and
            $n.Right.Find({ param($m) $m -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }, $true) }, $true))
        $assigned.Count | Should -Be 1
        $hookText = $assigned[0].Right.Find({ param($m) $m -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }, $true).Extent.Text

        InModuleScope TerminalStyles -Parameters @{ HookText = $hookText; Drive = $TestDrive } {
            param($HookText, $Drive)
            $saved = $script:TStylesDataRoot
            try {
                $script:TStylesDataRoot = Join-Path $Drive ('data-' + [guid]::NewGuid().ToString('n'))
                $dir = Join-Path $Drive ([guid]::NewGuid().ToString('n'))
                [void][System.IO.Directory]::CreateDirectory($dir)
                # The names the hook reads from the picker's scope.
                $settingsPath = Join-Path $dir 'settings.json'
                $resolvedForBackup = Resolve-WTProfileTarget -TargetName 'PowerShell' `
                    -Settings ('{"profiles":{"list":[{"name":"PowerShell"}]}}' | ConvertFrom-Json)
                $found = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes(
                    "{`n  // mine`n  `"profiles`": { `"list`": [ { `"name`": `"PowerShell`" } ] }`n}")
                [System.IO.File]::WriteAllBytes($settingsPath, $found)
                $hook = & ([scriptblock]::Create($HookText))
                $session = New-FilePreviewSession -Kind WindowsTerminal -Path $settingsPath -By picker -TargetName 'PowerShell'
                Write-FilePreview -Session $session -Text '{"preview":1}' | Should -Be 'written'

                $r = Complete-FilePreview -Session $session -BeforeChange $hook -Merge { param($b) '{"picked":1}' }

                $r.Status | Should -Be 'done'
                $r.BackupReason | Should -BeNullOrEmpty
                ([System.IO.File]::ReadAllBytes("$settingsPath.bak") -join ',') | Should -Be ($found -join ',') `
                    -Because 'the undo of this Enter is the file the picker found, a BOM included, not its last preview'
                $kept = @([System.IO.Directory]::GetFiles($dir) | Where-Object {
                    [System.IO.Path]::GetFileName($_).StartsWith('settings.json.bak-', [System.StringComparison]::Ordinal) })
                $kept.Count | Should -Be 1
                ([System.IO.File]::ReadAllBytes($kept[0]) -join ',') | Should -Be ($found -join ',') `
                    -Because 'the first copy too: the file on disk held the preview'
                $r.KeptCopy.Status | Should -Be 'taken' -Because 'the picker says it after its screen clear, from the result'
                $r.KeptCopy.Path | Should -Be $kept[0]
                Read-FilePreviewText -Path $settingsPath | Should -BeExactly '{"picked":1}'
            } finally {
                $script:TStylesDataRoot = $saved
            }
        }
    }

    It 'every name the hook reads is set by the picker before it, the target proof by Resolve-WTProfileTarget' {
        # The It above runs the hook with these names set by the test, so it
        # cannot see the picker lose one: without $resolvedForBackup, Enter's
        # .bak and first copy stop, and the commit says only that a backup
        # failed.
        $defs = @($script:pickerAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$backupFoundFile' -and
            $n.Right.Extent.Text.TrimStart().StartsWith('{') }, $true))
        $defs.Count | Should -Be 1
        $hook = $defs[0]
        $body = @($hook.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.ScriptBlockAst] }, $true))[0]
        $params = @($body.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        ($params -join ',') | Should -Be 'From,Report'
        $reads = @($body.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) |
            ForEach-Object { $_.VariablePath.UserPath } | Where-Object { $_ -notin $params } | Sort-Object -Unique)
        ($reads -join ',') | Should -Be 'resolvedForBackup,settingsPath'
        $above = @()
        for ($a = $hook.Parent; $a; $a = $a.Parent) { $above += $a }
        foreach ($name in $reads) {
            $sets = @($script:pickerAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$name" -and
                $n.Extent.StartOffset -lt $hook.Extent.StartOffset }, $true) | Where-Object { $above -contains $_.Parent })
            $sets.Count | Should -BeGreaterThan 0 -Because "`$$name has to be set where the hook can see it, before it"
            if ($name -eq 'resolvedForBackup') {
                @($sets | Where-Object { @(& $script:callsTo $_ 'Resolve-WTProfileTarget').Count -gt 0 }).Count | Should -BeGreaterThan 0
            }
        }
    }

    It "the finally says what a late commit's backups came to, and nothing of a merged pick" {
        $late = @($script:sessionCommits | Where-Object { -not (& $script:argOf $_ 'Merge') })
        $late.Count | Should -Be 1
        $assign = $late[0].Parent
        while ($assign -and $assign -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { $assign = $assign.Parent }
        $assign | Should -Not -BeNullOrEmpty -Because 'its result is what is said'
        $var = $assign.Left.Extent.Text

        $resultOf = { param($Name, $Text) @(& $script:callsTo $script:pickerAst $Name | Where-Object {
            $a = & $script:argOf $_ 'Result'; $a -and $a.Extent.Text -eq $Text }) }
        (& $resultOf 'Show-FilePreviewBackupNote' $var).Count | Should -Be 1
        (& $resultOf 'Show-FilePreviewResult' "$var.Recovered").Count | Should -Be 1 `
            -Because 'a preview another session left, put back before this commit, is news too'
        (& $resultOf 'Show-FilePreviewResult' $var).Count | Should -Be 0 `
            -Because "a commit with no -Merge merged no pick, and Show-FilePreviewResult's 'merged' line says one was"
    }

    It 'says its open-time put-back again only as it still stands, so a failure Enter put right is not repeated' {
        # Only the print right after the recovery takes the result as it is.
        $direct = @(& $script:callsTo $script:pickerAst 'Show-FilePreviewResult' | Where-Object {
            $a = & $script:argOf $_ 'Result'
            $a -and $a.Extent.Text -eq '$pickerRecovered' })
        $direct.Count | Should -Be 1
        $stmt = $direct[0].Parent
        $siblings = @($stmt.Parent.Statements)
        $at = [array]::IndexOf($siblings, $stmt)
        $at | Should -BeGreaterThan 0
        $siblings[$at - 1].Extent.Text | Should -Match '^\$pickerRecovered = Restore-AbandonedFilePreview '
        # Every other read goes through the check, with the commit Enter made.
        $reads = @(& $script:varsNamed $script:pickerAst 'pickerRecovered' | Where-Object {
            -not ($_.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Parent.Left -eq $_) -and
            -not ($_.Parent -eq $direct[0]) })
        $reads.Count | Should -Be 2 -Because 'the Esc exits and the Enter exit'
        foreach ($r in $reads) {
            $r.Parent | Should -BeOfType ([System.Management.Automation.Language.CommandAst])
            $r.Parent.GetCommandName() | Should -Be 'Get-FilePreviewStandingRecovery'
            (& $script:argOf $r.Parent 'Earlier').Extent.Text | Should -Be '$pickerRecovered'
            (& $script:argOf $r.Parent 'Commit').Extent.Text | Should -Be '$pickerState.SettingsCommit'
            $r.Parent.Parent.Parent.Parent.GetCommandName() | Should -Be 'Show-FilePreviewResult' -Because $r.Parent.Parent.Parent.Parent.Extent.Text
        }
    }
}
