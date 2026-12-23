# Pester 5 tests: settings.json.bak may only be written once the operation is
# known to be possible, and settings.json may only be rewritten when something
# actually changed.
#
# THE RULE. Taking the rolling backup is itself destructive: there is ONE .bak,
# so writing it consumes the user's undo of their last real apply. A command
# that turns out to do nothing must not spend it.
#
# 0.8.17 established this for Apply-StyleDirect's -Target. The same rule was
# broken three more ways:
#   * Reset-StyleDirect copied settings.json over the .bak and only THEN
#     resolved the profile, so `tstyles reset -Target <typo>` printed
#     "nothing to reset" over the wreckage of the undo.
#   * Invoke-TerminalStyleFont did the same for `tstyles font <name> -Target <typo>`.
#   * Merge-StyleIntoSettings returns the settings UNTOUCHED for a style with no
#     theme.json -- a shape README documents as legal -- and every caller wrote
#     them anyway, re-serializing the parsed object and dropping every JSONC
#     comment the user wrote, while reporting success in green.
# And a reset on a never-styled profile rewrote settings.json (losing the
# comments) while printing "already plain".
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

Describe 'the rolling backup is not spent on a command that does nothing' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:TStylesModuleRoot = $TestDrive
            $script:TStylesDataRoot   = $TestDrive
            $script:TStylesCurrent    = Join-Path $TestDrive 'current-style.ps1'

            $script:sPath = Join-Path $TestDrive 'settings.json'
            $script:live = @'
{
    // the user's own note, which no command may eat
    "profiles": { "list": [ { "name": "PowerShell", "guid": "{x}" } ] },
    "schemes": []
}
'@
            [System.IO.File]::WriteAllText($script:sPath, $script:live, [System.Text.UTF8Encoding]::new($false))

            # A GOOD backup from an earlier, real apply. This is the thing that
            # must survive a command that turns out to be a no-op.
            $script:goodBak = '{"THE-USERS-UNDO":"from their last real apply"}'
            [System.IO.File]::WriteAllText("$script:sPath.bak", $script:goodBak, [System.Text.UTF8Encoding]::new($false))

            Mock Find-WTSettingsPath { $script:sPath }
            Mock Get-TerminalKind    { 'WindowsTerminal' }
            Mock Write-Host          {}
            Mock Write-Error         {}
            # apply and reset end on the update check, and on a machine with
            # TerminalStyles installed from the Gallery that is a real request.
            Mock Show-UpdateNoticeIfAvailable {}
        }

        It 'reset with a bad -Target keeps the previous backup' {
            Reset-StyleDirect -Target 'NoSuchProfile'
            [System.IO.File]::ReadAllText("$script:sPath.bak") | Should -Be $script:goodBak `
                -Because 'a typo must not cost the user the undo of their last real apply'
        }

        It 'reset with a bad -Target leaves settings.json byte-identical' {
            Reset-StyleDirect -Target 'NoSuchProfile'
            [System.IO.File]::ReadAllText($script:sPath) | Should -Be $script:live
        }

        It 'reset on a never-styled profile does not rewrite settings.json' {
            # It printed "'PowerShell' had no TerminalStyles fields -- already
            # plain." and then rewrote the file anyway, which strips the JSONC
            # comments. The most likely way a curious user tries this command
            # was also the one that cost them their comments.
            Reset-StyleDirect -Target 'PowerShell'
            [System.IO.File]::ReadAllText($script:sPath) | Should -Be $script:live `
                -Because 'a reset that strips nothing must write nothing'
            [System.IO.File]::ReadAllText($script:sPath) | Should -Match "the user's own note"
        }

        It 'applying a style with no theme.json writes nothing and keeps the backup' {
            # scheme.json only: legal per README, and nothing for settings.json.
            $styleDir = Join-Path $TestDrive 'styles/schemeonly'
            New-Item -ItemType Directory -Path $styleDir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $styleDir 'scheme.json'),
                '{"name":"schemeonly"}', [System.Text.UTF8Encoding]::new($false))

            Apply-StyleDirect -StyleName 'schemeonly' -Target 'PowerShell'

            [System.IO.File]::ReadAllText($script:sPath) | Should -Be $script:live `
                -Because 'the merge had nothing to merge, so the write must not happen'
            [System.IO.File]::ReadAllText("$script:sPath.bak") | Should -Be $script:goodBak `
                -Because 'and the backup must not be spent on it either'
        }

        It 'font with a bad -Target keeps the previous backup' {
            Mock Get-FontCatalog       { @([pscustomobject]@{ name='jb'; family='JetBrains Mono'; license='OFL'; url='x'; sha256='y' }) }
            Mock Test-FontInstalled    { $true }
            # No Get-TerminalCapability mock: the gate this has to get past is
            # Test-FontCommandCanApply, which asks Get-TerminalKind -- mocked to
            # 'WindowsTerminal' in the BeforeEach above. Mocking the capability
            # here suggested the capability was the gate, which is the defect
            # that let `tstyles font` fall through to settings.json on WezTerm.

            Invoke-TerminalStyleFont -Name 'jb' -Target 'NoSuchProfile'

            [System.IO.File]::ReadAllText("$script:sPath.bak") | Should -Be $script:goodBak
            [System.IO.File]::ReadAllText($script:sPath)       | Should -Be $script:live
        }
    }
}

Describe 'Save-SettingsBackup makes the rule structural' {
    InModuleScope TerminalStyles {
        It 'refuses to run before the target is known valid' {
            # -ResolvedTarget is Mandatory ON PURPOSE. A caller cannot take the
            # backup before resolving, because it has nothing to pass until it
            # has -- which is what turns a convention into an invariant. A name
            # lint would have let a sixth caller re-introduce the whole class.
            $p = Join-Path $TestDrive 's.json'
            [System.IO.File]::WriteAllText($p, '{}')
            $settings = '{"profiles":{"list":[{"name":"PowerShell"}]}}' | ConvertFrom-Json
            $bad = Resolve-WTProfileTarget -Settings $settings -TargetName 'Nope'

            { Save-SettingsBackup -Path $p -ResolvedTarget $bad } | Should -Throw
            Test-Path -LiteralPath "$p.bak" | Should -BeFalse
            # Nor the first copy it takes on the way: a command that turns out
            # to do nothing leaves no new file beside settings.json.
            @([System.IO.Directory]::GetFiles($TestDrive) | Where-Object {
                [System.IO.Path]::GetFileName($_).StartsWith('s.json.bak-') }).Count | Should -Be 0
        }

        It 'writes the backup once the target resolves' {
            $p = Join-Path $TestDrive 's2.json'
            [System.IO.File]::WriteAllText($p, '{"hello":true}')
            $settings = '{"profiles":{"list":[{"name":"PowerShell"}]}}' | ConvertFrom-Json
            $ok = Resolve-WTProfileTarget -Settings $settings -TargetName 'PowerShell'

            Save-SettingsBackup -Path $p -ResolvedTarget $ok -Quiet
            [System.IO.File]::ReadAllText("$p.bak") | Should -Be '{"hello":true}'
        }
    }
}

Describe 'every caller resolves before it backs up' {
    # The source-order lint. The structural guard above stops a caller taking a
    # backup with no resolved target; this stops one that resolves AFTER. Both
    # are needed: the picker's console guard was present and ineffective for
    # exactly this reason -- it sat below the prompt it was meant to protect.
    It 'Save-SettingsBackup never appears above Resolve-WTProfileTarget in a function' {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $files = Get-ChildItem -LiteralPath $repoRoot -Recurse -Filter '*.ps1' -File |
            Where-Object { $_.FullName -notmatch '[\\/](tests|out)[\\/]' }

        $checked = 0
        $offenders = @()
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $fns = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
            foreach ($fn in $fns) {
                # Its own definition mentions its own name; it is the writer,
                # not a caller.
                if ($fn.Name -eq 'Save-SettingsBackup') { continue }
                $body = $fn.Extent.Text
                $bak = $body.IndexOf('Save-SettingsBackup')
                if ($bak -lt 0) { continue }
                $checked++
                $res = $body.IndexOf('Resolve-WTProfileTarget')
                if ($res -lt 0 -or $res -gt $bak) {
                    $offenders += "$($f.Name)::$($fn.Name)"
                }
            }
        }

        $checked | Should -BeGreaterThan 2 -Because 'the lint must actually be inspecting callers'
        $offenders -join ', ' | Should -BeNullOrEmpty -Because @'
the rolling backup consumes the user's undo, so it must be taken only after the
target has been resolved and found valid.
'@
    }
}

Describe 'only the picker takes the backup quietly' {
    # -Quiet suppresses "Backed up settings to: <path>", and its own docstring
    # scopes it: the picker's Enter commits before its screen clear, so a line
    # printed there would be wiped unread, and a failure comes back on the
    # commit's result instead. Nothing enforced the rule, so `tstyles font` --
    # a linear one-shot command with ordinary line output -- inherited the
    # silence without the reason for it, spent the single rolling .bak, and
    # printed only "Applied '<family>' to '<target>'".
    #
    # The rule is in prose in one place and applied in others, which is the
    # shape this project keeps finding. This is the lint for it. The tuner and
    # the creator took the .bak quietly as they opened, until that roll was
    # dropped: opening a menu and pressing Esc changes nothing, and their saves
    # roll it through Apply-StyleDirect, which says so.
    It 'passes -Quiet only from the picker' {
        $allowed = @('Invoke-TerminalStyle')

        $repoRoot = Split-Path $PSScriptRoot -Parent
        $files = Get-ChildItem -LiteralPath $repoRoot -Recurse -Filter '*.ps1' -File |
            Where-Object { $_.FullName -notmatch '[\\/](tests|out)[\\/]' }

        $callSites = 0
        $quietSites = @()
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $calls = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Save-SettingsBackup' }, $true))
            foreach ($c in $calls) {
                $callSites++
                $isQuiet = @($c.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.CommandParameterAst] -and
                    $_.ParameterName -eq 'Quiet' }).Count -gt 0
                if (-not $isQuiet) { continue }
                # Walk out to the function that holds the call; a bare script-level
                # call has none, and is reported as such rather than skipped.
                $fn = $c.Parent
                while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
                $quietSites += if ($fn) { $fn.Name } else { "$($f.Name) (top level)" }
            }
        }

        $callSites  | Should -BeGreaterThan 2 -Because 'the lint must actually be finding call sites'
        $quietSites.Count | Should -BeGreaterThan 0 -Because "control: the picker's Enter still takes it quietly"
        @($quietSites | Where-Object { $_ -notin $allowed }) -join ', ' | Should -BeNullOrEmpty -Because @'
-Quiet exists for the picker's Enter, which commits before its screen clear and
says its backups after it. Any other command spends the user's single rolling
settings.json.bak without a word on screen.
'@
    }
}

Describe 'a backup that could not be taken is not a backup that was' {
    # The apply path has printed a yellow warning here since 0.8.x
    # (Apply-StyleDirect-Backup.Tests.ps1). The font path had the same call in
    # `try { ... } catch { }` and said nothing at all: measured with the .bak
    # alone unwritable while its directory stayed writable, settings.json was
    # rewritten, the .bak kept the state from the user's LAST REAL APPLY, and
    # the whole of what the user saw was "Applied 'JetBrains Mono' to
    # 'PowerShell'." On the success path the same site prints "Backed up
    # settings to: <path>", so the two outcomes differed only by an absence.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:fPath = Join-Path $TestDrive 'font-settings.json'
            [System.IO.File]::WriteAllText($script:fPath,
                '{"profiles":{"list":[{"name":"PowerShell","guid":"{x}"}]}}',
                [System.Text.UTF8Encoding]::new($false))

            Mock Find-WTSettingsPath { $script:fPath }
            Mock Get-TerminalKind    { 'WindowsTerminal' }
            Mock Get-FontCatalog     { @([pscustomobject]@{ name='jb'; family='JetBrains Mono'; license='OFL'; url='x'; sha256='y' }) }
            Mock Test-FontInstalled  { $true }
            Mock Set-ProfileFont     { $true }
            Mock Write-Host          { }
        }

        It 'tstyles font warns when the rolling .bak could not be written' {
            Mock Copy-Item { throw 'simulated permission denied' } `
                -ParameterFilter { $Destination -like '*.bak' }

            { Invoke-TerminalStyleFont -Name 'jb' -Target 'PowerShell' } | Should -Not -Throw

            Should -Invoke Write-Host -Times 1 -ParameterFilter {
                $ForegroundColor -eq 'Yellow' -and "$Object" -match 'could not write backup'
            } -Because 'the undo the user is told to rely on was not refreshed'
        }

        It 'and says nothing of the sort when it worked' {
            # The half that stops "warn unconditionally" from passing.
            Invoke-TerminalStyleFont -Name 'jb' -Target 'PowerShell'
            Should -Invoke Write-Host -Times 0 -ParameterFilter {
                "$Object" -match 'could not write backup'
            }
        }
    }
}

Describe 'no caller of the rolling backup swallows its failure' {
    # The picker and the tuner cannot be driven here -- both are key loops, and
    # lib/tune.ps1's own comment concedes "the key loop is not tested" -- so the
    # rule is enforced structurally, the same shape as the -Quiet lint above.
    # Not a name match against a helper: this walks to the catch clause and asks
    # whether it contains anything at all.
    It 'every Save-SettingsBackup call has a catch that does something' {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $files = Get-ChildItem -LiteralPath $repoRoot -Recurse -Filter '*.ps1' -File |
            Where-Object { $_.FullName -notmatch '[\\/](tests|out)[\\/]' }

        $checked   = 0
        $offenders = @()
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $calls = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Save-SettingsBackup' }, $true))
            foreach ($c in $calls) {
                $checked++
                # Walk out to the enclosing try, stopping at the function
                # boundary so an outer try somewhere else cannot answer for it.
                $node = $c.Parent
                while ($node -and
                       $node -isnot [System.Management.Automation.Language.TryStatementAst] -and
                       $node -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) {
                    $node = $node.Parent
                }
                if ($node -isnot [System.Management.Automation.Language.TryStatementAst]) {
                    # Not wrapped at all: the failure propagates, which is loud.
                    continue
                }
                foreach ($clause in $node.CatchClauses) {
                    if (@($clause.Body.Statements).Count -eq 0) {
                        $fn = $c.Parent
                        while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
                        $offenders += if ($fn) { "$($f.Name)::$($fn.Name)" } else { "$($f.Name) (top level)" }
                    }
                }
            }
        }

        $checked | Should -BeGreaterThan 2 -Because 'the lint must actually be finding call sites'
        $offenders -join ', ' | Should -BeNullOrEmpty -Because @'
there is ONE rolling settings.json.bak, and the recovery docs name it, beside the
first copy, as the route back to a colorScheme, a font.face or the JSONC
comments a write drops. A caller that cannot take it must say so -- after the
picker's screen clear, where its message can be read, or on the line, for a
one-shot command.
'@
    }
}

Describe 'the test suite itself still parses' {
    # A parse error in a test file does not fail the run -- Pester drops that
    # file's tests and reports GREEN with a smaller total. That happened while
    # writing these tests: a bad edit silently removed 4 assertions and the
    # suite still said 0 failures. A shrinking suite is invisible; this makes
    # it loud.
    #
    # One assertion over every file rather than one per file: 85 always-passing
    # cases would inflate the suite count without adding a single signal, and
    # this file's other lints already work this way.
    It 'every test file parses, or its tests vanish silently' {
        $testDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'tests'
        $files = @(Get-ChildItem -LiteralPath $testDir -Filter '*.Tests.ps1' -File)
        $files.Count | Should -BeGreaterThan 50 -Because 'the scan must actually be scanning the suite'

        $broken = @()
        foreach ($f in $files) {
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors) | Out-Null
            if (@($errors).Count) { $broken += "$($f.Name): $($errors[0].Message)" }
        }
        $broken -join "`n" | Should -BeNullOrEmpty
    }
}
