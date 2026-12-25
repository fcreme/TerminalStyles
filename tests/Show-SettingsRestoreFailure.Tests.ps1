# Pester 5 tests for Show-SettingsRestoreFailure: what the picker, the tuner
# and the creator print, in place of "Reverted.", when settings.json could not
# be put back -- and the shape pins that make all three print it.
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
}

Describe 'Show-SettingsRestoreFailure' {
    InModuleScope TerminalStyles {
        It 'names the reason, and the Copy-Item that puts the session copy back' {
            $path = "C:\it's\settings.json"
            $out = Show-SettingsRestoreFailure -Reason "Could not write C:\it's\settings.json: denied" `
                -SettingsPath $path -By tuner -FoundCopy "C:\it's\data\.preview-records\wt-1.original" 6>&1 | Out-String -Width 500

            $out.Contains("Could not write C:\it's\settings.json: denied") | Should -BeTrue -Because $out
            $out.Contains("Copy-Item -LiteralPath 'C:\it''s\data\.preview-records\wt-1.original' -Destination 'C:\it''s\settings.json' -Force") |
                Should -BeTrue -Because "the quote is doubled so the line pastes as it is: $out"
            $out.Contains('The tuner kept a copy of the file as it found it') | Should -BeTrue -Because $out
            $out.Contains('puts it back too') | Should -BeTrue -Because $out
            $out.Contains('settings.json.bak') | Should -BeFalse -Because 'the .bak is rolled by committed writes, not by the session'
            $out.Contains('Reverted') | Should -BeFalse
        }

        It 'says there is no copy when the session kept none' {
            $out = Show-SettingsRestoreFailure -Reason 'Could not write /x/settings.json: denied' `
                -SettingsPath '/x/settings.json' -By picker 6>&1 | Out-String -Width 500

            $out.Contains('Could not write /x/settings.json: denied') | Should -BeTrue
            $out.Contains('And the picker kept no copy of the file as it found it.') | Should -BeTrue -Because $out
            $out.Contains('Copy-Item') | Should -BeFalse
            $out.Contains('puts it back too') | Should -BeFalse -Because 'without its record the next command has nothing to put back'
        }

        It 'says the file could not be checked when the tuner could not read it back' {
            $out = Show-SettingsRestoreFailure -Reason 'Could not write /x/settings.json: denied' `
                -SettingsPath '/x/settings.json' -By tuner -FoundCopy '/d/wt-1.original' -Unchecked 6>&1 | Out-String -Width 500

            $out.Contains('could not be read back') | Should -BeTrue -Because $out
            $out.Contains('is not back') | Should -BeFalse
        }

        It 'the printed line pastes for a path holding <Name>' -ForEach @(
            @{ Name = 'U+2018'; Q = [string][char]0x2018 }
            @{ Name = 'U+2019'; Q = [string][char]0x2019 }
            @{ Name = 'U+201A'; Q = [string][char]0x201A }
            @{ Name = 'U+201B'; Q = [string][char]0x201B }
        ) {
            # PowerShell reads all four as single quotes: one left undoubled ends
            # the string, and the pasted line copies the wrong file, or none.
            $settings = "C:\Users\O$($Q)Brien\settings.json"
            $copy     = "C:\Users\O$($Q)Brien\d\wt-1.original"
            $out = Show-SettingsRestoreFailure -Reason 'denied' -SettingsPath $settings -By creator -FoundCopy $copy 6>&1 |
                Out-String -Width 500
            $lines = @($out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_.StartsWith('Copy-Item') })
            $lines.Count | Should -Be 1 -Because $out

            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($lines[0], [ref]$tokens, [ref]$errors)
            @($errors).Count | Should -Be 0 -Because $lines[0]
            $cmds = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            $cmds.Count | Should -Be 1 -Because $lines[0]
            $cmds[0].GetCommandName() | Should -Be 'Copy-Item'
            $el = $cmds[0].CommandElements
            $valueAfter = {
                param([string]$Param)
                for ($i = 0; $i -lt $el.Count - 1; $i++) {
                    if ($el[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $el[$i].ParameterName -eq $Param) {
                        return $el[$i + 1]
                    }
                }
            }
            $src = & $valueAfter 'LiteralPath'
            $dst = & $valueAfter 'Destination'
            $src | Should -BeOfType [System.Management.Automation.Language.StringConstantExpressionAst]
            $dst | Should -BeOfType [System.Management.Automation.Language.StringConstantExpressionAst]
            $src.Value | Should -BeExactly $copy
            $dst.Value | Should -BeExactly $settings
        }
    }
}

Describe 'the picker and the tuner report a failed put-back' {
    # Shape pins: both bodies need a console. They say which expressions carry
    # the decision, not what the text of the function is.
    BeforeAll {
        $script:pickerAst = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyle).ScriptBlock.Ast }
        $script:tunerAst  = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast }
        $script:creatorAst = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyleCreate).ScriptBlock.Ast }
        $script:callsTo = {
            param($Ast, [string]$Name)
            @($Ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $Name }, $true))
        }
    }

    It "catches the picker's put-back inside the revert, so the rest of the revert still runs" {
        $assign = @($script:pickerAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$restoreOriginalLook' }, $true))
        $assign.Count | Should -Be 1
        $put = @($assign[0].Right.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.CommandElements[0].VariablePath.UserPath -eq 'restoreOriginalSettings' }, $true))
        $put.Count | Should -Be 1
        $p = $put[0].Parent; $guarded = $false
        while ($p -and $p -ne $assign[0]) {
            if ($p -is [System.Management.Automation.Language.TryStatementAst]) { $guarded = $true; break }
            $p = $p.Parent
        }
        $guarded | Should -BeTrue -Because 'a throw there skipped the WezTerm and VS Code restores and the revert packet'
    }

    It 'the picker prints it on Esc and in its finally' {
        @(& $script:callsTo $script:pickerAst 'Show-SettingsRestoreFailure').Count | Should -BeGreaterOrEqual 2
    }

    It 'the tuner prints it on Esc, the aborted save and its finally' {
        @(& $script:callsTo $script:tunerAst 'Show-SettingsRestoreFailure').Count | Should -BeGreaterOrEqual 3
    }

    It "every caller points at its session's own copy, and none at the .bak" {
        # The .bak is no longer rolled as a session opens, so it is not the
        # file the session found; the session's record copy is. Its OWN
        # session's: each owner keeps a settings.json session and the picker a
        # WezTerm one too, and a copy asked of the wrong one is no copy, or
        # another file's.
        $total = 0
        foreach ($a in $script:pickerAst, $script:tunerAst, $script:creatorAst) {
            # The variable this owner keeps its settings.json session in.
            $opened = @($a.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                @($n.Right.FindAll({ param($m)
                    $m -is [System.Management.Automation.Language.CommandAst] -and $m.GetCommandName() -eq 'New-FilePreviewSession' -and
                    $m.Extent.Text -match '-Kind\s+WindowsTerminal\b' }, $true)).Count -gt 0 }, $true))
            $opened.Count | Should -Be 1 -Because "$($a.Name) opens one settings.json session"
            $sessionVar = $opened[0].Left.Extent.Text

            $calls = @(& $script:callsTo $a 'Show-SettingsRestoreFailure')
            $total += $calls.Count
            foreach ($c in $calls) {
                $el = @($c.CommandElements)
                @($el | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and
                    $_.ParameterName -eq 'BackupTaken' }).Count | Should -Be 0 -Because $c.Extent.Text
                $at = -1
                for ($i = 0; $i -lt $el.Count; $i++) {
                    if ($el[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $el[$i].ParameterName -eq 'FoundCopy') { $at = $i }
                }
                $at | Should -BeGreaterOrEqual 0 -Because $c.Extent.Text
                $found = @($el[$at + 1].FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-FilePreviewFoundCopy' }, $true))
                $found.Count | Should -Be 1 -Because $c.Extent.Text
                $fe = @($found[0].CommandElements)
                $bound = $null
                for ($i = 0; $i -lt $fe.Count - 1; $i++) {
                    if ($fe[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $fe[$i].ParameterName -eq 'Session') { $bound = $fe[$i + 1].Extent.Text }
                }
                $bound | Should -BeExactly $sessionVar -Because $c.Extent.Text
            }
        }
        $total | Should -Be 7
    }
}
