# Pester 5 tests for Invoke-TerminalStyleTune guard paths (pre-loop).
# The interactive key loop itself is verified manually (like the picker).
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

Describe 'Invoke-TerminalStyleTune guards' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # The tuner writes opacity and font into settings.json, so it is
            # Windows-Terminal-only and returns early elsewhere with an
            # explanation. These tests are about the guards PAST that point, so
            # pin the terminal -- otherwise they assert nothing on macOS/Linux.
            Mock Get-TerminalKind { 'WindowsTerminal' }
        }

        It 'errors when no style name is given and no active style exists' {
            Mock Get-CurrentStyleName { $null }
            # The tuner takes the update check itself, through Test-UpdateAvailable --
            # it never calls Show-UpdateNoticeIfAvailable -- so that is what is mocked.
            Mock Test-UpdateAvailable { $null }
            Mock Write-Error {}
            Invoke-TerminalStyleTune
            Should -Invoke Write-Error -Times 1 -ParameterFilter { "$Message" -match 'No active style' }
        }
        It 'errors when the named style cannot be resolved' {
            Mock Get-StyleDir { $null }
            Mock Test-UpdateAvailable { $null }
            Mock Write-Error {}
            Invoke-TerminalStyleTune -StyleName 'nope'
            Should -Invoke Write-Error -Times 1 -ParameterFilter { "$Message" -match "not found" }
        }
        It 'stops at a settings.json it cannot locate, and adds no message of its own' {
            Mock Get-StyleDir { $TestDrive }
            # Pin the terminal to Windows Terminal: these assertions are about the
            # settings.json merge path, which only runs on WT. Without this the
            # suite would take the OSC branch whenever it runs on macOS/Linux.
            Mock Find-WTSettingsPath { $null }
            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Test-UpdateAvailable { $null }
            Mock Write-Error {}
            Mock Write-Host {}
            # Provide a scheme.json so the base load would succeed past resolution.
            [System.IO.File]::WriteAllText((Join-Path $TestDrive 'scheme.json'), '{"name":"x"}', [System.Text.UTF8Encoding]::new($false))
            Invoke-TerminalStyleTune -StyleName 'x'
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            # The refusal is Find-WTSettingsPath's to word; a second line here
            # would sit beside it, under a list of two files, say.
            Should -Invoke Write-Error -Times 0 -Exactly
            # Both console guards open with this phrase, so in CI -- where they
            # would fire -- this shows the tuner returned before reaching them.
            Should -Not -Invoke Write-Host -ParameterFilter { ([string]$Object).Contains('The tuner needs') }
        }
    }
}

Describe 'Invoke-TerminalStyleTune on a name typed in another case' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # The three roots, as 'outside Windows Terminal' below sets them:
            # the style written here is the only one the tuner can find.
            # Restored, because InModuleScope shares module state with every
            # other file in the run.
            $script:savedTuneData    = $script:TStylesDataRoot
            $script:savedTuneModule  = $script:TStylesModuleRoot
            $script:savedTuneCurrent = $script:TStylesCurrent
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = Join-Path $root 'data'
            $script:TStylesModuleRoot = Join-Path $root 'module'
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            $mine = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'Mine'
            [void][System.IO.Directory]::CreateDirectory($mine)
            [System.IO.File]::WriteAllText((Join-Path $mine 'scheme.json'), '{"name":"Mine"}', [System.Text.UTF8Encoding]::new($false))
            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Get-StyleUnreadableFile { $null }
            Mock Find-WTSettingsPath { $null }
            Mock Write-Error { }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedTuneData
            $script:TStylesModuleRoot = $script:savedTuneModule
            $script:TStylesCurrent    = $script:savedTuneCurrent
        }
        It 'opens Mine for tstyles tune MINE' {
            Invoke-TerminalStyleTune -StyleName 'MINE'
            Should -Invoke Get-StyleUnreadableFile -Times 1 -Exactly -ParameterFilter {
                [System.IO.Path]::GetFileName($StyleDir) -ceq 'Mine' }
            Should -Invoke Get-TerminalKind -Times 1 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Write-Error -Times 0 -Exactly
        }
        It 'opens Mine when the record names it MINE' {
            Mock Get-CurrentStyleName { 'MINE' }
            Invoke-TerminalStyleTune
            Should -Invoke Get-CurrentStyleName -Times 1 -Exactly
            Should -Invoke Get-StyleUnreadableFile -Times 1 -Exactly -ParameterFilter {
                [System.IO.Path]::GetFileName($StyleDir) -ceq 'Mine' }
            Should -Invoke Get-TerminalKind -Times 1 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Write-Error -Times 0 -Exactly
        }
    }
}

Describe 'Invoke-TerminalStyleTune outside Windows Terminal' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # All three roots: the module root so the style the test writes there
            # is the only one it can find, and $script:TStylesCurrent because it
            # is fixed from the data root at module load (CHANGELOG 0.8.29) and
            # does not follow an override of it. Restored, because InModuleScope
            # shares module state with every other file in the run.
            $script:savedTuneData    = $script:TStylesDataRoot
            $script:savedTuneModule  = $script:TStylesModuleRoot
            $script:savedTuneCurrent = $script:TStylesCurrent
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = Join-Path $root 'data'
            $script:TStylesModuleRoot = Join-Path $root 'module'
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedTuneData
            $script:TStylesModuleRoot = $script:savedTuneModule
            $script:TStylesCurrent    = $script:savedTuneCurrent
        }

        It 'never looks for a settings.json it cannot have' {
            # It used to fail here with "Could not locate Windows Terminal
            # settings.json" -- an error about a file the user was never going to
            # have. Then it refused outright, which was more conservative than the
            # facts warranted: the color knobs preview fine over OSC. What must
            # stay true is that it never goes looking for one.
            #
            # That is decided above the console guards, so a run with either
            # stream redirected -- every CI leg -- measures it, and the guard's
            # own line proves the call got that far. Past the guards the tuner is
            # a live session no test can drive, so with a console attached this
            # skips instead of opening it. It used to open it, repainting the
            # contributor's terminal, wiping the scrollback, and spinning a core
            # on a key nobody knew was wanted. Whether that session writes a
            # settings.json off Windows Terminal is not reachable from here, so
            # nothing here claims it.
            if (-not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)) {
                Set-ItResult -Skipped -Because 'a real console is attached; the tuner would take it over'
                return
            }
            # A bundled style, as far as the tuner can tell: a scheme.json under
            # the module root.
            $eva = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') 'eva'
            New-Item -ItemType Directory -Path $eva -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $eva 'scheme.json'),
                '{"name":"eva","background":"#0a0006"}', [System.Text.UTF8Encoding]::new($false))

            Mock Get-TerminalKind { 'AppleTerminal' }
            Mock Test-UpdateAvailable { $null }
            Mock Find-WTSettingsPath { throw 'must not look for a settings.json off Windows Terminal' }
            Mock Write-Host {}
            Invoke-TerminalStyleTune -StyleName 'eva'
            Should -Invoke Find-WTSettingsPath -Times 0 -Exactly -Scope It
            Should -Invoke Write-Host -Scope It -ParameterFilter { "$Object".Contains('The tuner needs') } `
                -Because 'the call has to reach a console guard, past the Windows Terminal decision, to measure it'
        }

        # The two below were live assertions until the tuner grew its
        # IsInputRedirected guard. They could only ever reach the notice by
        # riding the very crash that guard now prevents: in CI stdin is
        # redirected, so every run there drove the tuner into
        # [Console]::KeyAvailable and swallowed the exception in `catch { }`.
        # The branch needs a real console, so they are source assertions now --
        # the same trade Picker-NonWT.Tests.ps1 documents for the picker.

        # Asserted on the AST, not on the source text: the function CARRIES a
        # comment quoting the wrong wording ("promising 'a new window shows
        # them' sent the user to ..."), so a plain -Not -Match over
        # ScriptBlock.ToString() fails on the comment that documents the fix.
        # Only what Write-Host is actually handed counts.
        BeforeAll {
            function script:Get-TunerWriteHostText {
                $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
                $cmds = @($ast.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -eq 'Write-Host' }, $true))
                $out = foreach ($c in $cmds) {
                    $c.FindAll({ param($n)
                        $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) |
                        ForEach-Object { $_.Value }
                }
                return @($out)
            }
        }

        It 'warns that opacity and font will not preview' {
            # Setting expectations matters more here than usual: two of the five
            # knobs move on screen and three do not, and a user who does not know
            # that will read the stillness as the tuner being broken.
            (script:Get-TunerWriteHostText) -match 'saved with the style; they do not preview here' | Should -Not -BeNullOrEmpty
        }

        It 'does not promise a new window will show opacity or font' {
            # It used to say "only a new window shows them", which is not true off
            # Windows Terminal: the .terminal profile carries colors and a
            # background image and nothing else, and no escape sequence carries a
            # font or an opacity. The advice sent the user to open a window and
            # compare an unchanged font against the screenshot.
            (script:Get-TunerWriteHostText) -match 'new window shows them' | Should -BeNullOrEmpty
        }
    }
}

Describe 'the tuner guards on a non-console session' {
    InModuleScope TerminalStyles {
        It 'explains itself instead of throwing .NET console internals' {
            # Regression: the tuner printed its notice, slept 900ms, wrote the
            # first preview, repainted the terminal with the OSC packet, cleared
            # the screen and drew the whole five-knob menu -- and only THEN died
            # on [Console]::KeyAvailable with "Cannot see if a key has been
            # pressed ... Try Console.In.Peek", exiting 0 so the shell shim
            # reported success. Anything running tstyles with stdin detached --
            # a pipe, a redirect, a CI step, an agent shell -- hit it, and lost
            # its scrollback to the Clear-Host on the way. The picker was fixed
            # for this in 0.8.0; the tuner kept the bug.
            Mock Get-TerminalKind { 'AppleTerminal' }
            Mock Test-UpdateAvailable { $null }
            Mock Write-Host {}
            Mock Start-Sleep { throw 'the tuner must not sleep before bailing out' }
            # Clear-Host must NOT run: the guard returns before the tuner takes
            # over the screen, so the user's scrollback survives.
            Mock Clear-Host { throw 'the tuner must not clear the screen before bailing out' }
            Mock Get-AdjustedScheme { throw 'the tuner must not build a preview without a console' }
            Mock Write-SettingsAtomic { throw 'the tuner must not write settings.json without a console' }

            if ([Console]::IsInputRedirected) {
                { Invoke-TerminalStyleTune -StyleName 'eva' } | Should -Not -Throw
                Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'needs an interactive terminal' }
            } else {
                Set-ItResult -Skipped -Because 'this test run has a real console attached'
            }
        }

        It 'guards before it touches the screen, not after' {
            # Ordering is the whole fix: the crash itself was survivable, the
            # repainted terminal and the wiped scrollback were not. Pinned on
            # the AST -- the guard's own comment names Clear-Host, so comparing
            # source-text offsets finds the comment and passes/fails on prose.
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast

            $guard = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.IfStatementAst] -and
                $n.Clauses[0].Item1.Extent.Text -match 'IsInputRedirected' }, $true))
            $guard.Count | Should -Be 1 -Because 'the tuner must have exactly one redirected-input guard'
            $guardAt = $guard[0].Extent.StartOffset

            foreach ($name in 'Clear-Host', 'Start-Sleep') {
                $calls = @($ast.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -eq $name }, $true))
                $calls.Count | Should -BeGreaterThan 0 -Because "$name should still be reachable after the guard"
                foreach ($c in $calls) {
                    $c.Extent.StartOffset | Should -BeGreaterThan $guardAt -Because "the guard must run before $name"
                }
            }

            # ...and before anything repaints the live terminal over OSC.
            $writes = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                $n.Expression.Extent.Text -match 'Console\]::Out' }, $true))
            $writes.Count | Should -BeGreaterThan 0
            foreach ($w in $writes) {
                $w.Extent.StartOffset | Should -BeGreaterThan $guardAt -Because 'the guard must run before the terminal is repainted'
            }
        }
    }
}

Describe 'the tuner only skips its revert when the style really went on' {
    # $applied gates the finally block's safety net (restore settings.json, OSC
    # reset, restore the title). It used to be set unconditionally right after
    # Apply-StyleDirect -- but every one of that function's give-up paths is a
    # NON-terminating Write-Error followed by return, so a failed apply sailed
    # past, skipped the reset, and left the tuner's preview colors painted over
    # an already-restored settings.json.
    InModuleScope TerminalStyles {

        It 'treats a deliberate Write-Error bail-out as "not applied"' {
            function script:Fake-Apply {
                [CmdletBinding()] param([Parameter(Mandatory)][string]$StyleName)
                Write-Error "Style '$StyleName' not found."
                return
            }
            $e = $null
            script:Fake-Apply -StyleName 'nope' -ErrorVariable e -ErrorAction SilentlyContinue
            $applied = -not @($e | Where-Object { $_.CategoryInfo.Activity -eq 'Write-Error' }).Count
            $applied | Should -BeFalse
        }

        It 'treats incidental cmdlet noise as "applied"' {
            # The Copy-Item/Remove-Item that install current-style.ps1 run AFTER
            # the style is on. Counting their noise as failure would revert a
            # good apply -- the opposite bug, and a worse one.
            function script:Fake-ApplyNoisy {
                [CmdletBinding()] param([Parameter(Mandatory)][string]$StyleName, [string]$Missing, [string]$Dest)
                Copy-Item -LiteralPath $Missing -Destination $Dest -Force
                'applied'
            }
            $missing = Join-Path $TestDrive 'definitely-not-here.txt'
            $dest    = Join-Path $TestDrive 'dest.txt'
            $e = $null
            script:Fake-ApplyNoisy -StyleName 'eva' -Missing $missing -Dest $dest `
                -ErrorVariable e -ErrorAction SilentlyContinue | Out-Null
            $e | Should -Not -BeNullOrEmpty   # there WAS an error...
            $applied = -not @($e | Where-Object { $_.CategoryInfo.Activity -eq 'Write-Error' }).Count
            $applied | Should -BeTrue         # ...but the style still went on
        }

        It 'gates $applied on the filtered count, not on any error at all' {
            # Pins the shape in the source: a bare `-not $applyErr` would flip
            # the incidental case above and silently revert good applies. The
            # save's apply is Complete-TuneSave's, carved out of the tuner so a
            # test can drive it (the Describe on it below), so the filter is there.
            $save = (Get-Command Complete-TuneSave).ScriptBlock.ToString()
            $save | Should -Match "CategoryInfo\.Activity\s+-eq\s+'Write-Error'"
            $fn = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.ToString()
            # (?m) so $ anchors per line, not just at end-of-string -- without it
            # this assertion would pass no matter what the body contained.
            $fn | Should -Not -Match '(?m)^\s*\$applied\s*=\s*\$true\s*$'
            $save | Should -Not -Match '(?m)^\s*\$Result\.Applied\s*=\s*\$true\s*$'
        }
    }
}

Describe "the tuner asks the plan's question and hands the save that plan" {
    # Every sentence and decision is tested through Get-TuneSavePlan,
    # Get-TuneReplaceWarning and Get-TuneOverwriteChoice
    # (tests/Get-TuneSavePlan.Tests.ps1). The key loop cannot run in CI, so the
    # wiring is pinned structurally: the save carries out the plan the question
    # was rendered from, and the tuner keeps no collision sentence of its own --
    # it used to, a second rule beside the helper's.
    BeforeAll {
        $script:tuneAst = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast }
    }

    It 'calls Save-TunedStyle once, with -Plan' {
        $saves = @($script:tuneAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Save-TunedStyle' }, $true))
        $saves.Count | Should -Be 1
        @($saves[0].CommandElements |
            Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } |
            ForEach-Object { $_.ParameterName }) | Should -Contain 'Plan'
    }

    It 'holds no collision sentence of its own' {
        $strings = @($script:tuneAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true))
        $strings.Count | Should -BeGreaterThan 0
        @($strings | Where-Object { $_.Value -cmatch 'REPLACED|shadows bundled|cannot be undone|goes with it' }).Count | Should -Be 0
    }

    It 're-asks the name when it is invalid or the question is declined' {
        $loops = @($script:tuneAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.WhileStatementAst] -and
            @($n.FindAll({ param($c) $c -is [System.Management.Automation.Language.CommandAst] -and
                                     $c.GetCommandName() -eq 'Get-TuneReplaceWarning' }, $true)).Count -gt 0 }, $true))
        $loops.Count | Should -Be 1
        @($loops[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.ContinueStatementAst] }, $true)).Count |
            Should -BeGreaterOrEqual 2
    }
}

Describe 'the tuner carries the listed spelling into Overwrite and Save As' {
    # Both saves sit past the console guards, where CI cannot go. $StyleName is
    # reassigned before the folder lookup, so Overwrite (:1612, :1615) saves
    # under it; the Save As candidate is resolved after the name rule and
    # before the plan.
    BeforeAll {
        $script:tuneAst = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast }
        $script:tuneCalls = @($script:tuneAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] }, $true))
        function script:Get-TuneCall([string]$Command) {
            @($script:tuneCalls | Where-Object { $_.GetCommandName() -ceq $Command })
        }
        function script:Get-AssignedTo($Call) {
            $a = $Call.Parent.Parent
            if ($a -is [System.Management.Automation.Language.AssignmentStatementAst]) { $a.Left.Extent.Text } else { '' }
        }
        function script:Get-Enclosing($Node, [type]$Type) {
            $p = $Node.Parent
            while ($p -and $p -isnot $Type) { $p = $p.Parent }
            $p
        }
    }
    It 'resolves twice: into $StyleName, then into $candidate' {
        (@(script:Get-TuneCall 'Resolve-TypedStyleName' | ForEach-Object { script:Get-AssignedTo $_ }) -join ',') |
            Should -BeExactly '$StyleName,$candidate'
    }
    It 'reassigns $StyleName after the recorded-name default and before Get-StyleDir' {
        $resolve  = @(script:Get-TuneCall 'Resolve-TypedStyleName')[0]
        $recorded = @(script:Get-TuneCall 'Get-CurrentStyleName')
        $lookup   = @(script:Get-TuneCall 'Get-StyleDir')
        $recorded.Count | Should -Be 1
        $lookup.Count   | Should -Be 1
        $default = script:Get-Enclosing $recorded[0] ([System.Management.Automation.Language.IfStatementAst])
        $default | Should -Not -BeNullOrEmpty
        $resolve.Extent.StartOffset | Should -BeGreaterThan $default.Extent.EndOffset -Because 'a typed name is resolved too'
        $resolve.Extent.EndOffset   | Should -BeLessThan $lookup[0].Extent.StartOffset
    }
    It 'resolves the Save As candidate after the name rule and before the plan, in the loop that asks' {
        $resolve = @(script:Get-TuneCall 'Resolve-TypedStyleName')[1]
        $rule    = @(script:Get-TuneCall 'Test-StyleNameValid')
        $plan    = @(script:Get-TuneCall 'Get-TuneSavePlan')
        $rule.Count | Should -Be 1
        $plan.Count | Should -Be 1
        $resolve.Extent.StartOffset | Should -BeGreaterThan $rule[0].Extent.EndOffset
        $resolve.Extent.EndOffset   | Should -BeLessThan $plan[0].Extent.StartOffset
        $loop = script:Get-Enclosing $plan[0] ([System.Management.Automation.Language.WhileStatementAst])
        $loop | Should -Not -BeNullOrEmpty
        [object]::ReferenceEquals((script:Get-Enclosing $resolve ([System.Management.Automation.Language.WhileStatementAst])), $loop) |
            Should -BeTrue
    }
}

Describe 'cancelling the tuner puts the terminal back' {
    # Which packet a cancel emits -- the opened style, or the reset that hands
    # colour control to the terminal's own defaults -- is Get-RevertOscPacket's
    # question, and tests/Get-RevertOscPacket.Tests.ps1 compares the bytes.
    #
    # It used to be asked here, by matching the text of $restoreBaseLook for one
    # helper name and against the other. Both arms sat inside the block being
    # matched, so the assertion could not see which was which: swapping them --
    # the very regression the comment above the block describes -- kept this
    # Describe green. So did swapping the picker's. What stays here is the part
    # the helper cannot see: that all three exit paths reach the restore, and
    # that the WT half still writes settings.json back.

    InModuleScope TerminalStyles {

        It 'routes every exit path through the same restore' {
            # Three of them: Esc in the key loop, an aborted save, and the
            # finally-block safety net. They drifted apart once already.
            $src = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.ToString()
            ([regex]::Matches($src, '& \$restoreBaseLook')).Count | Should -BeGreaterOrEqual 3
        }

        It 'still puts the settings file back on Windows Terminal' {
            # The other half of the WT revert: the OSC reset only means
            # "unstyled" there because the file WT repaints from has already
            # been restored -- through the preview session, driven here.
            $saved = $script:TStylesDataRoot
            try {
                $script:TStylesDataRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
                $f = Join-Path $script:TStylesDataRoot 'settings.json'
                [System.IO.File]::WriteAllText($f, '{ "x": 1 }')
                $s = New-FilePreviewSession -Kind WindowsTerminal -Path $f -By tuner
                Write-FilePreview -Session $s -Text '{ "x": 2 }' | Should -Be 'written'
                Mock Write-HostOscPacket { $true }

                Restore-TuneBaseLook -State @{ Reverted = $false } -Kind 'WindowsTerminal' -UseSettingsFile -Session $s -StartingScheme $null | Out-Null

                [System.IO.File]::ReadAllText($f) | Should -BeExactly '{ "x": 1 }' -Because 'the byte-exact original is what a cancel puts back'
            } finally { $script:TStylesDataRoot = $saved }
        }

        It 'and hands it the session the tuner opened, not a re-read' {
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $call = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Restore-TuneBaseLook' }, $true))
            @($call).Count | Should -Be 1
            $call[0].Extent.Text | Should -Match '-Session \$settingsSession'
        }

        It 'and tells it which terminal it is tuning on' {
            # Which packet puts the colours back is Test-RevertHandsBackToConfig's
            # answer for that terminal; the tuner asked Get-TerminalKind once.
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $call = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Restore-TuneBaseLook' }, $true))
            @($call).Count | Should -Be 1
            $call[0].Extent.Text | Should -Match '-Kind \$tuneKind\b'
        }

        It 'guards the finally against restoring before it exists' {
            # An exception thrown before $baseScheme is read would otherwise turn
            # a real error into a null-invocation error on the way out.
            # By the AST, not the text: the call in the finally now also reads
            # its answer and sits in a try, and what matters is only that an
            # `if ($restoreBaseLook)` encloses it.
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $tries = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.TryStatementAst] -and $n.Finally }, $true))
            $calls = @(foreach ($t in $tries) {
                $t.Finally.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $n.CommandElements[0].VariablePath.UserPath -eq 'restoreBaseLook' }, $true)
            })
            $calls.Count | Should -Be 1 -Because 'the finally holds the one safety-net call'
            $p = $calls[0].Parent; $guarded = $false
            while ($p) {
                if ($p -is [System.Management.Automation.Language.IfStatementAst] -and
                    @($p.Clauses | Where-Object { $_.Item1.Extent.Text -eq '$restoreBaseLook' }).Count -gt 0) {
                    $guarded = $true; break
                }
                $p = $p.Parent
            }
            $guarded | Should -BeTrue
        }
    }
}

Describe "the tuner's save follows its profile by guid (Complete-TuneSave)" {
    # The tuner opens on a profile by name, as the picker does, and its save
    # applies after the put-back (Restore-FilePreview -End). The key loop
    # cannot run here, so this drives Complete-TuneSave, the part of the save
    # that comes after the put-back: a session on a file another program
    # edited meanwhile, and the apply mocked. The profile is followed by its
    # guid the way the picker's Enter follows it (Resolve-WTSessionTarget).
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedTuneData = $script:TStylesDataRoot
            $script:savedTuneCurrent = $script:TStylesCurrent
            $script:savedWtId = $env:WT_PROFILE_ID
            $env:WT_PROFILE_ID = '{z}'   # names no profile
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = Join-Path $sand 'data'
            $script:TStylesCurrent = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            $script:f = Join-Path $sand 'settings.json'
            $script:savedAt = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'probe'
            Mock Find-WTSettingsPath { $script:f }
            Mock Apply-StyleDirect {}
            Mock Remove-FilePreviewRecord {}
            $script:out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:out.Add([string]$Object) }
            # The tuner's session on PowerShell, as it sets one up; then the edit.
            $script:openAndEdit = {
                param([string]$List, [scriptblock]$Edit)
                [System.IO.File]::WriteAllText($script:f, '{"profiles":{"list":[' + $List + ']},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}')
                $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:f -By tuner
                $s.TargetName = 'PowerShell'
                $d = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:f))
                & $Edit $d
                [System.IO.File]::WriteAllText($script:f, ($d | ConvertTo-Json -Depth 100))
                $s
            }
            $script:notApplied = { @($script:out | Where-Object { $_.StartsWith("Saved 'probe', but it could not be applied") }) }
            $script:ps  = '{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}'
            $script:wps = '{"guid":"{b}","name":"Windows PowerShell","colorScheme":"Campbell"}'
        }
        AfterEach {
            $env:WT_PROFILE_ID = $script:savedWtId
            $script:TStylesDataRoot = $script:savedTuneData
            $script:TStylesCurrent = $script:savedTuneCurrent
        }

        $ps  = '{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}'   # row data, read at discovery
        $wps = '{"guid":"{b}","name":"Windows PowerShell","colorScheme":"Campbell"}'

        It 'applies to the profile it previewed, under the name it has now: <Case>' -ForEach @(
            @{ Case = 'unchanged'; List = $ps; Want = 'PowerShell'; Edit = { param($d) } }
            @{ Case = 'renamed'; List = $ps; Want = 'PS Core'
               Edit = { param($d) @($d.profiles.list)[0].name = 'PS Core' } }
            @{ Case = 'its name swapped with another profile''s'; List = "$ps,$wps"; Want = 'Windows PowerShell'
               Edit = { param($d) foreach ($p in @($d.profiles.list)) { if ([string]$p.guid -eq '{a}') { $p.name = 'Windows PowerShell' } else { $p.name = 'PowerShell' } } } }
        ) {
            $s = & $script:openAndEdit $List $Edit
            $script:sid = $s.Id
            $r = @{}
            Complete-TuneSave -Session $s -StyleName 'probe' -SavedPath $script:savedAt -Result $r

            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -ceq 'probe' -and $Target -ceq $Want }
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -Because 'never by the name the tuner opened with, which another profile may carry now'
            $r.Applied | Should -BeTrue
            Should -Invoke Remove-FilePreviewRecord -Times 1 -Exactly -ParameterFilter { $Path -ceq $script:f -and $SessionId -ceq $script:sid }
            @(& $script:notApplied).Count | Should -Be 0
        }

        It 'applies nothing when the profile was removed, and says so once' {
            $s = & $script:openAndEdit "$($script:ps),$($script:wps)" { param($d) $d.profiles.list = @(@($d.profiles.list) | Where-Object { [string]$_.guid -ne '{a}' }) }
            $r = @{}
            Complete-TuneSave -Session $s -StyleName 'probe' -SavedPath $script:savedAt -Result $r

            Should -Invoke Apply-StyleDirect -Times 0 -Exactly
            $r.Applied | Should -BeFalse -Because "the tuner's finally reverts its preview when nothing went on"
            Should -Invoke Remove-FilePreviewRecord -Times 0 -Exactly
            $line = "Saved 'probe', but it could not be applied: the profile 'PowerShell' was removed, renamed or unnamed, " +
                    "or its guid was changed or given to another profile, while the tuner was open. It is saved in " +
                    $script:savedAt + "; to apply it: tstyles probe"
            $said = @(& $script:notApplied)
            $said.Count | Should -Be 1 -Because ("what was said: " + ($script:out -join ' | '))
            $said[0] | Should -BeExactly $line
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -ceq $line -and $ForegroundColor -eq 'Yellow' }
        }

        It 'says the style is saved when the apply gives up, as the creator does' {
            Mock Apply-StyleDirect { Write-Error 'apply went wrong' }
            $s = & $script:openAndEdit $script:ps { param($d) }
            $r = @{}
            Complete-TuneSave -Session $s -StyleName 'probe' -SavedPath $script:savedAt -Result $r -ErrorAction SilentlyContinue

            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $Target -ceq 'PowerShell' }
            $r.Applied | Should -BeFalse
            Should -Invoke Remove-FilePreviewRecord -Times 0 -Exactly
            $line = "Saved 'probe', but it could not be applied. It is saved in " + $script:savedAt + "; to apply it: tstyles probe"
            $said = @(& $script:notApplied)
            $said.Count | Should -Be 1 -Because ("what was said: " + ($script:out -join ' | '))
            $said[0] | Should -BeExactly $line
        }

        It 'counts incidental noise from the apply as applied' {
            # The Copy-Item/Remove-Item that install current-style.ps1 run after
            # the style is on: their noise is not Apply-StyleDirect giving up.
            Mock Apply-StyleDirect { Copy-Item -LiteralPath (Join-Path $TestDrive 'definitely-not-here.txt') -Destination (Join-Path $TestDrive 'dest.txt') }
            $s = & $script:openAndEdit $script:ps { param($d) }
            $r = @{}
            Complete-TuneSave -Session $s -StyleName 'probe' -SavedPath $script:savedAt -Result $r -ErrorAction SilentlyContinue

            Should -Invoke Apply-StyleDirect -Times 1 -Exactly
            $r.Applied | Should -BeTrue
            @(& $script:notApplied).Count | Should -Be 0
        }

        It 'applies with no -Target off Windows Terminal, where there is no session' {
            $r = @{}
            Complete-TuneSave -Session $null -StyleName 'probe' -SavedPath $script:savedAt -Result $r

            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter {
                $StyleName -ceq 'probe' -and -not $PSBoundParameters.ContainsKey('Target') -and [string]::IsNullOrEmpty($Target) }
            $r.Applied | Should -BeTrue
            Should -Invoke Remove-FilePreviewRecord -Times 0 -Exactly
        }
    }
}
