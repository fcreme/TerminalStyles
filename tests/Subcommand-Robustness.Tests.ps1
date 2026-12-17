# Pester 5 tests for the three plain subcommands and the module-load prompt
# dot-source -- code every user touches daily that had no coverage at all.
#
# Bugs pinned:
#   - `tstyles random` accepted -Target, -KeepPrompt and -NewWindow (they are on
#     the dispatcher's param block) and forwarded none of them, so
#     `tstyles random -KeepPrompt` replaced the prompt it promised to keep.
#   - `tstyles list` read and parsed every style's scheme.json with no guard, so
#     one malformed user-authored style threw mid-loop: a raw .NET exception
#     printed between rows and every style after it was hidden.
#   - a current-style.ps1 that will not parse -- a style profile with a syntax
#     error, a copy interrupted mid-write -- dumped a full ParserError with a
#     caret diagram into EVERY new shell tab. (It did not, as first reported,
#     prevent the module importing: verified under a pty, the import still
#     succeeds. One actionable warning is still better than a parse dump.)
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

Describe 'tstyles random forwards the flags it accepts' {
    InModuleScope TerminalStyles {
        BeforeEach {
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Write-Host {}
            Mock Get-CurrentStyleName { 'eva' }
            Mock Get-AvailableStyles {
                @([pscustomobject]@{ Name = 'forest'; FullName = 'x' })
            }
            Mock Apply-StyleDirect {}
        }

        It 'passes -KeepPrompt through' {
            Invoke-RandomStyle -KeepPrompt
            Should -Invoke Apply-StyleDirect -ParameterFilter { $KeepPrompt } -Times 1 -Exactly
        }

        It 'passes -Target through' {
            Invoke-RandomStyle -Target 'Ubuntu'
            Should -Invoke Apply-StyleDirect -ParameterFilter { $Target -eq 'Ubuntu' } -Times 1 -Exactly
        }

        It 'passes -NewWindow through' {
            Invoke-RandomStyle -NewWindow
            Should -Invoke Apply-StyleDirect -ParameterFilter { $NewWindow } -Times 1 -Exactly
        }

        It 'still excludes the currently active style' {
            Invoke-RandomStyle
            Should -Invoke Apply-StyleDirect -ParameterFilter { $StyleName -eq 'forest' } -Times 1 -Exactly
        }

        It 'says so rather than throwing when there is nothing else to pick' {
            Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'eva'; FullName = 'x' }) }
            { Invoke-RandomStyle } | Should -Not -Throw
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'No other styles' }
            Should -Not -Invoke Apply-StyleDirect
        }

        It 'passes -BackgroundImage through' {
            # Missed by the fix that added the other three, and by the test that
            # covered them: `tstyles random -BackgroundImage moody.gif` applied a
            # random style with that style's OWN bundled GIF and reported success,
            # while `tstyles <name> -BackgroundImage moody.gif` honoured it.
            Invoke-RandomStyle -BackgroundImage 'C:\pics\moody.gif' -BackgroundImageProvided $true
            Should -Invoke Apply-StyleDirect -ParameterFilter {
                $BackgroundImage -eq 'C:\pics\moody.gif' -and $BackgroundImageProvided
            } -Times 1 -Exactly
        }

        It 'passes an EMPTY -BackgroundImage through as a real choice' {
            # "" is the documented way to apply a style with no background image
            # at all, so the intent cannot be inferred from the value being
            # empty -- it rides on the separate -Provided flag.
            Invoke-RandomStyle -BackgroundImage '' -BackgroundImageProvided $true
            Should -Invoke Apply-StyleDirect -ParameterFilter {
                $BackgroundImage -eq '' -and $BackgroundImageProvided
            } -Times 1 -Exactly
        }

        It 'leaves the style''s own background alone when the flag is absent' {
            Invoke-RandomStyle
            Should -Invoke Apply-StyleDirect -ParameterFilter {
                -not $BackgroundImageProvided
            } -Times 1 -Exactly
        }

        It 'is wired up in the dispatcher with all four' {
            # The dispatcher's own named-style branch is the reference: whatever
            # it forwards, random forwards. Asserted against that branch rather
            # than against a literal call string, so the two cannot drift apart
            # again while the test stays green.
            $fn = (Get-Command Invoke-TerminalStyle).ScriptBlock.Ast
            $calls = @($fn.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -in 'Invoke-RandomStyle', 'Apply-StyleDirect' }, $true))
            $random = @($calls | Where-Object { $_.GetCommandName() -eq 'Invoke-RandomStyle' })
            $direct = @($calls | Where-Object { $_.GetCommandName() -eq 'Apply-StyleDirect' })
            @($random).Count | Should -Be 1
            @($direct).Count | Should -BeGreaterThan 0

            foreach ($flag in '-Target', '-BackgroundImage', '-BackgroundImageProvided',
                              '-KeepPrompt', '-NewWindow') {
                $direct[0].Extent.Text | Should -Match ([regex]::Escape($flag)) `
                    -Because "$flag is an apply flag the named-style branch forwards"
                $random[0].Extent.Text | Should -Match ([regex]::Escape($flag)) `
                    -Because "random claims to take the same apply flags, so it must forward $flag too"
            }
        }
    }
}

Describe 'tstyles list survives a broken style' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:TStylesDataRoot   = $TestDrive
            $script:TStylesModuleRoot = $TestDrive
            Mock Invoke-StagedCopiesRefresh { 'skipped' }  # the module root is no checkout here; the real refresh would read the real rc files
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-CurrentStyleName { $null }

            function script:New-FakeStyle {
                param([string]$Name, [string]$Scheme)
                $d = Join-Path (Join-Path $TestDrive 'styles') $Name
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), $Scheme,
                    [System.Text.UTF8Encoding]::new($false))
                return [pscustomobject]@{ Name = $Name; FullName = $d }
            }
        }

        It 'still lists the styles after a malformed one' {
            # The whole point: a bad folder costs its own row, not the listing.
            $good1 = script:New-FakeStyle -Name 'aaa' -Scheme '{"name":"aaa","background":"#101010"}'
            $bad   = script:New-FakeStyle -Name 'bbb' -Scheme '{not json at all'
            $good2 = script:New-FakeStyle -Name 'ccc' -Scheme '{"name":"ccc","background":"#202020"}'
            Mock Get-AvailableStyles { @($good1, $bad, $good2) }
            $written = [System.Collections.ArrayList]::new()
            Mock Write-Host { [void]$written.Add("$Object") }

            { Show-StyleList } | Should -Not -Throw
            ($written -join "`n") | Should -Match '\baaa\b'
            ($written -join "`n") | Should -Match '\bccc\b'
        }

        It 'marks the broken one rather than hiding it' {
            $bad = script:New-FakeStyle -Name 'bbb' -Scheme '{not json at all'
            Mock Get-AvailableStyles { @($bad) }
            $written = [System.Collections.ArrayList]::new()
            Mock Write-Host { [void]$written.Add("$Object") }

            Show-StyleList
            ($written -join "`n") | Should -Match 'unreadable scheme\.json'
        }

        It 'survives a style whose scheme.json is missing entirely' {
            $d = Join-Path (Join-Path $TestDrive 'styles') 'ddd'
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'ddd'; FullName = $d }) }
            Mock Write-Host {}
            { Show-StyleList } | Should -Not -Throw
        }
    }
}

Describe 'a broken current-style.ps1 does not dump a parser error into every tab' {

    It 'the module-load dot-source is guarded' {
        # Verified under a pty: unguarded, a style profile with a syntax error
        # printed a full ParserError with a caret diagram on every new shell tab.
        # The import itself still succeeded -- this was never the brick it was
        # first reported as -- but a parse dump per tab is its own problem.
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $src = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'tstyles.ps1'),
            [System.Text.UTF8Encoding]::new($false))
        # The final dot-source, inside the shell-startup auto-load block.
        $tail = $src.Substring($src.LastIndexOf('$TStylesNoAutoLoad'))
        $tail | Should -Match 'try\s*\{\s*\.\s*\$script:TStylesCurrent'
        $tail | Should -Match 'Write-Warning'
    }

    It 'the warning names a way out' {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $src = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'tstyles.ps1'),
            [System.Text.UTF8Encoding]::new($false))
        $tail = $src.Substring($src.LastIndexOf('$TStylesNoAutoLoad'))
        $tail | Should -Match "tstyles reset"
    }
}

Describe 'tstyles reset honours a profile name given positionally' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # An earlier Describe leaves $script:TStylesModuleRoot on a TestDrive,
            # which is no checkout, so the real refresh would run here and read
            # the real rc files.
            Mock Invoke-StagedCopiesRefresh { 'skipped' }
        }

        It 'passes the positional name through as the target' {
            # `tstyles reset Ubuntu` puts "Ubuntu" in $SubArg, the second
            # positional. The dispatcher read only -Target, so the name was
            # silently ignored and the AUTO-DETECTED profile was reset instead --
            # the wrong profile, reported as a success.
            Mock Reset-StyleDirect {}
            Mock Show-UpdateNoticeIfAvailable {}
            Invoke-TerminalStyle -Arg 'reset' -SubArg 'Ubuntu'
            Should -Invoke Reset-StyleDirect -ParameterFilter { $Target -eq 'Ubuntu' } -Times 1 -Exactly
        }

        It 'refuses a positional and a -Target that name two different profiles' {
            # -Target used to win here without a word. Which of the two was
            # meant is not the command's to guess, so it resets nothing and
            # says why -- the rule a style and random share
            # (Resolve-ProfileArgument).
            Mock Reset-StyleDirect {}
            Mock Show-UpdateNoticeIfAvailable {}
            $err = $null
            Invoke-TerminalStyle -Arg 'reset' -SubArg 'Ubuntu' -Target 'PowerShell' -ErrorVariable err -ErrorAction SilentlyContinue
            Should -Invoke Reset-StyleDirect -Times 0 -Exactly
            @($err).Count | Should -BeGreaterThan 0
            $err[0].Exception.Message | Should -BeExactly "'Ubuntu' and -Target 'PowerShell' name two different profiles. Give just one."
        }

        It 'still auto-detects when neither is given' {
            Mock Reset-StyleDirect {}
            Mock Show-UpdateNoticeIfAvailable {}
            Invoke-TerminalStyle -Arg 'reset'
            Should -Invoke Reset-StyleDirect -ParameterFilter { -not $Target } -Times 1 -Exactly
        }
    }
}

Describe 'every dispatched subcommand is discoverable' {
    InModuleScope TerminalStyles {

        It "offers every dispatched subcommand in tab-completion" {
            # `ls` has been an accepted alias for `list` while being absent from
            # the completer -- so it worked only if you already knew it existed.
            # This used to check that one name against the completer's own
            # inline list. The list is now $script:TStylesSubcommands, shared by
            # the completer and by Test-StyleNameValid (which rejects these as
            # style names, since the dispatch arm would win over any style so
            # named). Assert the whole set, which is what the Describe claims.
            $dispatched = [regex]::Matches(
                (Get-Command Invoke-TerminalStyle).ScriptBlock.ToString(),
                "\`$Arg -eq '([a-z-]+)'") | ForEach-Object { $_.Groups[1].Value }
            $dispatched = @($dispatched | Sort-Object -Unique)
            $dispatched | Should -Contain 'ls' -Because 'the alias must still be dispatched'
            $dispatched.Count | Should -BeGreaterThan 5

            foreach ($sub in $dispatched) {
                $script:TStylesSubcommands | Should -Contain $sub `
                    -Because "'$sub' is dispatched, so it must tab-complete and must not be usable as a style name"
            }
        }

        It 'uses one list for the completer and the style-name rejection' {
            # Two literals would drift, and the drift is silent in both
            # directions: a missing completer entry hides a real subcommand,
            # and a missing rejection lets someone save a style that lists,
            # tab-completes and can never be applied.
            $repoRoot = Split-Path $PSScriptRoot -Parent
            $file = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'tstyles.ps1'),
                [System.Text.UTF8Encoding]::new($false))
            $file | Should -Match '\$subcommands = \$script:TStylesSubcommands'
            ([regex]::Matches($file, '\$script:TStylesSubcommands = @\(')).Count | Should -Be 1
        }

        It 'refuses to save a style named after a subcommand' {
            foreach ($sub in $script:TStylesSubcommands) {
                Test-StyleNameValid -Name $sub | Should -BeFalse -Because "'tstyles $sub' would run the subcommand"
            }
            # Case-insensitively, since the dispatch is.
            Test-StyleNameValid -Name 'RESET' | Should -BeFalse
            Test-StyleNameValid -Name 'eva-night' | Should -BeTrue
        }
    }
}

Describe 'the font download is bounded' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # Put the module root back. An earlier Describe in this file points
            # $script:TStylesModuleRoot at its TestDrive, and that assignment
            # persists across Describe blocks -- so Get-FontCatalog went looking
            # for fonts.json under a temp directory. Only one test file in the
            # suite saves and restores these; the rest rely on the next file's
            # Import-Module -Force, which does not help within a file.
            $script:TStylesModuleRoot = Split-Path $PSScriptRoot -Parent
        }

        It 'passes a timeout, like every other fetch in the project' {
            $src = (Get-Command Resolve-FontPackage).ScriptBlock.ToString()
            $src | Should -Match '-TimeoutSec \d+'
        }

        It 'decides the direct-font case from the URL, not the local filename' {
            # Downloads always land in 'download.bin', so taking the extension
            # from the local path made the direct .ttf/.otf branch unreachable
            # for anything actually fetched. Every catalogue entry today is a
            # .zip, so nothing was broken -- it was waiting for the first font
            # published as a bare .ttf.
            $src = (Get-Command Resolve-FontPackage).ScriptBlock.ToString()
            $src | Should -Match '\$extSource'
            $src | Should -Not -Match 'GetExtension\(\$archive\)'
        }

        It 'still resolves a .zip catalogue entry to its listed files' {
            # The change must not have cost the path all six shipped fonts use.
            $catalog = @(Get-FontCatalog)
            $catalog.Count | Should -BeGreaterThan 0
            foreach ($f in $catalog) {
                "$($f.url)" | Should -Match '\.zip$'
                @($f.files).Count | Should -BeGreaterThan 0
            }
        }
    }
}

Describe 'applying by name reaches the styles the tool itself creates' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # Save and restore: this Describe points both roots at a TestDrive,
            # and the assignment would otherwise persist into the Describes
            # above and below it.
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = $script:TStylesDataRoot
            Mock Invoke-StagedCopiesRefresh { 'skipped' }  # the module root is no checkout here; the real refresh would read the real rc files
            foreach ($n in 'eva', '.wip') {
                $d = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $n
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'),
                    "{`"name`":`"$n`"}", [System.Text.UTF8Encoding]::new($false))
            }
            Mock Apply-StyleDirect {}
            Mock Show-TerminalStyleHelp {}
            Mock Write-Host {}
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It "applies '.wip' rather than answering 'Unknown command or style'" {
            # The dispatch matches its argument through Get-AvailableStyles, not
            # through Get-StyleDir -- so a style the enumeration could not see
            # was one `tstyles` refused to apply by name, printing the unknown-
            # command line and the whole help screen for a style its own tuner
            # had just written (Test-StyleNameValid accepts a leading dot).
            Invoke-TerminalStyle -Arg '.wip'
            Should -Invoke Apply-StyleDirect -ParameterFilter { $StyleName -eq '.wip' } -Times 1 -Exactly
            Should -Not -Invoke Show-TerminalStyleHelp
        }

        It 'still refuses a name that is no style at all' {
            # The control: the branch above must not have become "apply
            # anything", which would take the unknown-command message with it.
            Invoke-TerminalStyle -Arg 'definitely-not-a-style'
            Should -Not -Invoke Apply-StyleDirect
            Should -Invoke Show-TerminalStyleHelp -Times 1
        }
    }
}
