# Pester 5 tests: the uninstall consent listing must name the files it is about
# to change -- the shell rc files, and the $PROFILE of each engine.
#
# BOTH halves, because the listing was wrong in both and was fixed in two
# instalments. The rc bullet came first (below). The $PROFILE bullet above it
# was a literal -- "Strip the loader block from pwsh 7 and Windows PowerShell
# 5.1 $PROFILE files", unconditional, on every platform -- so off Windows it
# named an engine that cannot exist there, named no file at all, and this suite
# pinned that exact string, certifying it green on the macOS and Ubuntu legs.
#
# THE DEFECT. `tstyles uninstall` prints a bulleted list of what it will do and
# then asks "Continue? [y/N]". Step 2 of the command strips the loader block
# from ~/.zshrc, ~/.bashrc, ~/.bash_profile and ~/.profile -- and the list did
# not mention shell rc files at all. Step 2 was ADDED because uninstall used to
# leave the shell side running; the behaviour was fixed and the consent text
# never caught up.
#
# It is not a summary that happens to be short. The bullet above it names the
# two PowerShell $PROFILE files precisely, and the bullet below promises what
# the command will NOT touch ("Will NOT modify Windows Terminal's
# settings.json") -- a list that specific, that goes out of its way to bound
# itself, is one a reader is entitled to treat as complete. The user then
# watched "Removed shell loader from ~/.zshrc" scroll past for a file the
# prompt never mentioned.
#
# Consent is not exercised here by ANSWERING the prompt: Confirm-Action is
# mocked to refuse, so a bug in console detection can never turn one of these
# tests into a real uninstall of the machine it runs on. -HomeDir keeps the rc
# half inside TestDrive for the same reason.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    # InModuleScope resolves at DISCOVERY, so the import has to happen here too.
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'Test-ShellLoaderPresent' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
        }

        function script:New-Rc([string]$Dir, [string]$Name, [switch]$WithBlock) {
            $p = Join-Path $Dir $Name
            $text = "# original $Name`nexport MINE=1`n"
            if ($WithBlock) {
                $text += "# ===== TerminalStyles BEGIN =====`nif [ -r '/x/tstyles.sh' ]; then . '/x/tstyles.sh'; fi`n# ===== TerminalStyles END =====`n"
            }
            [System.IO.File]::WriteAllText($p, $text, [System.Text.UTF8Encoding]::new($false))
            $p
        }

        It 'sees a block that is there' {
            Test-ShellLoaderPresent -Path (script:New-Rc $script:h '.zshrc' -WithBlock) | Should -BeTrue
        }

        It 'does not see one that is not' {
            Test-ShellLoaderPresent -Path (script:New-Rc $script:h '.bashrc') | Should -BeFalse
        }

        It 'returns false for a file that does not exist rather than throwing' {
            Test-ShellLoaderPresent -Path (Join-Path $script:h 'nope') | Should -BeFalse
        }

        It 'reads without writing' {
            # It runs before consent, so it must not be able to change anything.
            #
            # [System.IO.File], not Get-Item: an rc file is dot-prefixed, which
            # is HIDDEN on Unix, and Get-Item without -Force does not return a
            # hidden item. The first draft of this test used it and both sides
            # of the comparison came back $null, so it asserted $null -eq $null
            # and reported green while measuring nothing at all.
            $p = script:New-Rc $script:h '.zshrc' -WithBlock
            $before = [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($p))
            $stamp  = [System.IO.File]::GetLastWriteTimeUtc($p)
            $stamp  | Should -Not -Be ([datetime]'1601-01-01') -Because 'the probe must be reading a real file'

            Test-ShellLoaderPresent -Path $p | Out-Null

            [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($p)) | Should -BeExactly $before
            [System.IO.File]::GetLastWriteTimeUtc($p) | Should -Be $stamp
        }
    }
}

Describe 'Get-UninstallShellRcTarget' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
        }

        It 'names only the files that actually carry a block' {
            script:New-Rc $script:h '.zshrc' -WithBlock | Out-Null
            script:New-Rc $script:h '.bashrc'           | Out-Null

            $names = @((Get-UninstallShellRcTarget -HomeDir $script:h).Path |
                       ForEach-Object { Split-Path $_ -Leaf })
            $names | Should -Be @('.zshrc')
        }

        It 'names ~/.profile, which the registration list deliberately omits' {
            # The whole reason this is the REMOVAL superset. A user whose loader
            # went into ~/.profile is exactly the user the old listing failed.
            script:New-Rc $script:h '.profile' -WithBlock | Out-Null

            @((Get-UninstallShellRcTarget -HomeDir $script:h).Path |
              ForEach-Object { Split-Path $_ -Leaf }) | Should -Be @('.profile')
        }

        It 'names ~/.bash_login, which the registration list deliberately omits' {
            # Projected before .Path: member access on an empty result is one
            # $null, and Split-Path then throws instead of failing the assertion.
            script:New-Rc $script:h '.bash_login' -WithBlock | Out-Null

            @(Get-UninstallShellRcTarget -HomeDir $script:h | ForEach-Object { Split-Path $_.Path -Leaf }) |
                Should -Be @('.bash_login')
        }

        It 'names nothing when no rc file carries a block' {
            script:New-Rc $script:h '.zshrc'  | Out-Null
            script:New-Rc $script:h '.bashrc' | Out-Null
            @(Get-UninstallShellRcTarget -HomeDir $script:h).Count | Should -Be 0
        }

        It 'a bound -HomeDir still suppresses the ambient ZDOTDIR' {
            # The rule Get-ShellRcCandidate documents: -HomeDir means a sandbox,
            # and it has to survive every hop or a test run reaches into the
            # developer's own zsh config. Asserted here because this function
            # adds one more hop to survive.
            $zdot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $zdot -Force | Out-Null
            script:New-Rc $zdot '.zshrc' -WithBlock | Out-Null

            $prev = $env:ZDOTDIR
            try {
                $env:ZDOTDIR = $zdot
                @(Get-UninstallShellRcTarget -HomeDir $script:h).Count |
                    Should -Be 0 -Because 'the sandboxed home said nothing about a zsh config dir'
            } finally { $env:ZDOTDIR = $prev }
        }
    }
}

Describe 'the uninstall consent listing names what it will change' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
            # Uninstall reads vscode-state.json out of the data root to list the
            # settings.json files it will edit. Left alone, every listing test
            # below would read the machine's own; so that root is TestDrive too.
            $script:savedData = $script:TStylesDataRoot
            $script:TStylesDataRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:TStylesDataRoot -Force | Out-Null
            # Refuse, always. Nothing past the prompt may run on this machine.
            Mock Confirm-Action { $false }
            # The $PROFILE half is resolved by RUNNING each engine, so an
            # unpinned call here reaches the operator's own profile (read-only,
            # but slow, and it would put their real path in the assertions).
            # -ProfileTarget is the seam; this is the second lock on it.
            Mock Get-PowerShellProfileTarget { @() }

            # A $PROFILE of our own, in the sandbox, for the bullet that names
            # the PowerShell side. Only ever listed -- consent is refused.
            $script:fakeProfile = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
            [System.IO.File]::WriteAllText($script:fakeProfile,
                "# ===== TerminalStyles BEGIN =====`nImport-Module TerminalStyles`n# ===== TerminalStyles END =====`n",
                [System.Text.UTF8Encoding]::new($false))
            $script:profileTarget = [pscustomobject]@{
                ProfilePath = $script:fakeProfile
                Label       = 'PowerShell 7'
                Labels      = @('PowerShell 7')
            }
        }
        AfterEach { $script:TStylesDataRoot = $script:savedData }

        It 'names the rc file carrying the loader, and cancels' {
            $rc = script:New-Rc $script:h '.zshrc' -WithBlock
            $before = [System.IO.File]::ReadAllBytes($rc)

            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() 6>&1 | Out-String -Width 500

            $out | Should -Match ([regex]::Escape($rc)) `
                -Because 'the prompt must name the file it is about to edit'
            $out | Should -Match 'zsh/bash loader'
            $out | Should -Match 'Cancelled'
            [System.IO.File]::ReadAllBytes($rc) | Should -Be $before `
                -Because 'consent was refused'
        }

        It 'names ~/.profile when that is where the loader went' {
            $rc = script:New-Rc $script:h '.profile' -WithBlock
            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() 6>&1 | Out-String -Width 500
            $out | Should -Match ([regex]::Escape($rc))
        }

        It 'says it will delete a ~/.bash_profile shell-init created, and only that one' {
            $bp = Join-Path $script:h '.bash_profile'
            [System.IO.File]::WriteAllText($bp, (Get-BashLoginSeed), [System.Text.UTF8Encoding]::new($false))
            Register-ShellLoader -Path $bp | Should -Be 'added'
            $rc = script:New-Rc $script:h '.zshrc' -WithBlock

            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() 6>&1 | Out-String -Width 500

            $out | Should -Match ([regex]::Escape($bp) + '\s+\(and delete it: shell-init created it')
            ([regex]::Matches($out, 'and delete it')).Count | Should -Be 1 -Because "the user's own .zshrc is only stripped"
            [System.IO.File]::Exists($bp) | Should -BeTrue -Because 'consent was refused'
        }

        It 'says nothing about shell rc files when none carry a block' {
            script:New-Rc $script:h '.zshrc' | Out-Null
            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() 6>&1 | Out-String -Width 500
            $out | Should -Not -Match 'zsh/bash loader' `
                -Because 'listing files it will not touch would be its own kind of wrong'
        }

        It 'names the $PROFILE it is about to strip, by path and by engine' {
            # The bullet that was already there, and was a LITERAL: "Strip the
            # loader block from pwsh 7 and Windows PowerShell 5.1 $PROFILE
            # files", unconditional, on every platform. The rc bullet directly
            # below it prints the real paths; this one named two engines and no
            # file at all, and named them from a list that is only true on
            # Windows.
            script:New-Rc $script:h '.zshrc' -WithBlock | Out-Null

            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h `
                       -ProfileTarget @($script:profileTarget) 6>&1 | Out-String -Width 500

            $out | Should -Match ([regex]::Escape($script:fakeProfile)) `
                -Because 'the prompt must name the file it is about to edit'
            $out | Should -Match 'PowerShell 7' `
                -Because 'and say which engine loads out of it'
            $out | Should -Match 'Cancelled'
        }

        It 'never names an engine this platform does not have' {
            # Asserted against the platform's own probe rather than a literal:
            # on Windows "Windows PowerShell 5.1" is a real answer, and on macOS
            # and Linux it is a claim about a binary that cannot exist. The
            # literal is what the old assertion pinned, so two of the four CI
            # legs certified the wrong string green.
            script:New-Rc $script:h '.zshrc' -WithBlock | Out-Null

            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h `
                       -ProfileTarget @($script:profileTarget) 6>&1 | Out-String -Width 500

            # Anchor first. Every assertion below is a Should -Not -Match, and
            # the whole bullet is omitted when the target list is empty -- so
            # without this line the test passes loudest at the moment the
            # listing has stopped naming the file it is about to edit. That is
            # not hypothetical: it is how the single-element unroll at
            # update.ps1's $profileTargets reached CI green on three legs and
            # red on one.
            $out | Should -Match 'Strip the loader block from' `
                -Because 'there is a target, so the bullet must be there to test'

            $labels = @((Get-PowerShellEngineCandidate).Label)
            @($labels).Count | Should -BeGreaterThan 0 -Because 'an empty list would assert nothing'

            # Derived from every platform's own table, not hand-typed. A second
            # copy of the engine list here is the same duplication this test
            # exists to catch, and it would go stale the same way.
            $foreign = @(@('Windows', 'MacOS', 'Linux') |
                         ForEach-Object { Get-PowerShellEngineCandidate -Platform $_ } |
                         ForEach-Object { $_.Label } | Sort-Object -Unique |
                         Where-Object { $labels -notcontains $_ })
            foreach ($absent in $foreign) {
                $out | Should -Not -Match ([regex]::Escape($absent)) `
                    -Because "$absent is not an engine this platform registers"
            }
        }

        It 'says nothing about the PowerShell side when no $PROFILE carries a block' {
            # Same rule as the rc bullet above, which is already pinned on it:
            # an empty list means the bullet is omitted, not printed empty.
            script:New-Rc $script:h '.zshrc' -WithBlock | Out-Null
            $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() 6>&1 | Out-String -Width 500
            $out | Should -Not -Match 'Strip the loader block from' `
                -Because 'there is no $PROFILE to strip it from'
            $out | Should -Match 'zsh/bash loader' -Because 'the rc bullet is unaffected'
        }

        It '-DeleteData names the styles and the trash it empties' {
            # Same rule as the rc files, on the other bullet. That parenthetical
            # bounds itself -- "active style, cached GIFs, throttle stamp" -- so
            # a reader is entitled to treat it as the whole list, and the two
            # things in the data root that nothing can give back were missing
            # from it. `tstyles restore` now presents the trash as a safety net
            # for seven days; this is the one command that empties it early, and
            # it was doing so without naming it.
            $saved = $script:TStylesDataRoot
            try {
                $script:TStylesDataRoot = Join-Path $script:h 'data'
                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -DeleteData 6>&1 | Out-String -Width 500
                $out | Should -Match 'DELETE the entire'
                $out | Should -Match '(?i)styles you made'
                $out | Should -Match '(?i)trash'
                $out | Should -Match 'Cancelled' -Because 'consent was refused, so nothing ran'
            } finally {
                $script:TStylesDataRoot = $saved
            }
        }

        Context 'the $PROFILE listing names only what it will change' {
            # It listed every $PROFILE that exists under "Strip the loader block
            # from:", a file with no block in it included, and never looked for
            # an `Import-Module TerminalStyles` the user added outside the
            # markers -- the line the Gallery instructions tell people to add,
            # and a red error in every new pwsh tab once the module is gone.
            # Consent is refused (the Describe's Confirm-Action), so every file
            # here is only read.
            BeforeAll {
                function New-ProfileFile([string]$Name, [string]$Text) {
                    $p = Join-Path $script:h $Name
                    [System.IO.File]::WriteAllText($p, $Text, [System.Text.UTF8Encoding]::new($false))
                    $p
                }
                function New-ProfileTarget([string]$Path, [string]$Label = 'PowerShell 7') {
                    [pscustomobject]@{ ProfilePath = $Path; Label = $Label; Labels = @($Label) }
                }
                # The confirmation: everything above its last bullet.
                function Get-Screen([string]$Out) {
                    $at = $Out.IndexOf("Will NOT modify Windows Terminal's settings.json.")
                    $at | Should -BeGreaterOrEqual 0 -Because 'the confirmation must have been printed'
                    $Out.Substring(0, $at)
                }
                $script:begin  = '# ===== TerminalStyles BEGIN ====='
                $script:end    = '# ===== TerminalStyles END ====='
                $script:import = 'Import-Module TerminalStyles -DisableNameChecking'
            }
            # The data root through its function as well as the variable, and the
            # module path narrowed to TestDrive, as the uninstall contexts of
            # tests/Uninstall-SaysWhatIsLeft.Tests.ps1 do: the confirmation looks
            # for a second copy on the module path, in the other engine's folder
            # and in the data root, and reads its records out of that root.
            BeforeEach {
                $script:ctxData = $script:TStylesDataRoot
                Mock Get-TStylesDataRoot { $script:ctxData }
                Mock Get-OtherEngineModuleRoot { }
                $script:savedModulePath = $env:PSModulePath
                $script:ctxModules = Join-Path $script:h 'Modules'
                New-Item -ItemType Directory -Path $script:ctxModules -Force | Out-Null
                $env:PSModulePath = $script:ctxModules
            }
            AfterEach {
                $env:PSModulePath = $script:savedModulePath
            }

            It 'lists a $PROFILE with a block, and not one without' {
                $with    = New-ProfileFile 'carries-block.ps1' "# mine`n$script:begin`n$script:import`n$script:end`n"
                $without = New-ProfileFile 'no-block.ps1' "# mine, and no loader`n"

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @(
                           (New-ProfileTarget $with 'PowerShell 7'),
                           (New-ProfileTarget $without 'PowerShell 7 (preview)')) 6>&1 | Out-String -Width 500
                $screen = Get-Screen $out

                $screen | Should -Match ('(?m)^  - Strip the loader block from:\s*\r?\n      PowerShell 7: ' + [regex]::Escape($with) + '\s*$')
                $out | Should -Not -Match ([regex]::Escape($without)) -Because 'nothing in it will change'
                $out | Should -Match 'Cancelled'
            }

            It 'says it leaves a half-written block and an unreadable file as they are' {
                $half = New-ProfileFile 'half.ps1' "# mine`n$script:begin`n$script:import`n"
                # A directory at the path: unreadable on every leg, with no chmod.
                $unread = Join-Path $script:h 'unread.ps1'
                New-Item -ItemType Directory -Path $unread -Force | Out-Null
                { [System.IO.File]::ReadAllBytes($unread) } | Should -Throw -Because 'the fixture has to be unreadable on this leg'

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @(
                           (New-ProfileTarget $half), (New-ProfileTarget $unread 'PowerShell 7 (preview)')) 6>&1 |
                       Out-String -Width 500
                $screen = Get-Screen $out

                $screen | Should -Match ('(?m)^  - Leave as they are:\s*\r?\n' +
                    '      ' + [regex]::Escape("$half (its BEGIN marker has no END; fix it by hand)") + '\s*\r?\n' +
                    '      ' + [regex]::Escape("$unread (could not be read)") + '\s*$')
                $screen | Should -Not -Match 'Strip the loader block from' -Because 'neither file will be changed'
                $screen | Should -Not -Match 'a line you added' -Because 'our own import under the orphan BEGIN is not one'
            }

            It 'names a hand-added import, by file and line, before asking' {
                $p = New-ProfileFile 'hand.ps1' ("Import-Module PSReadLine`n$script:begin`n$script:import`n$script:end`n" +
                                                 "$script:import`n")

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @(New-ProfileTarget $p) 6>&1 |
                       Out-String -Width 500
                $screen = Get-Screen $out

                $screen | Should -Match ('(?m)^  - Leave in place a line you added that imports TerminalStyles:\s*\r?\n' +
                    '      ' + [regex]::Escape("$p, line 5: $script:import") + '\s*\r?\n' +
                    '      ' + [regex]::Escape('(not ours to remove; once the module is gone, every new pwsh tab shows a red error until you delete it)') + '\s*$')
                ([regex]::Matches($screen, ', line \d+: ')).Count | Should -Be 1 -Because 'the import inside our block is ours'
                $screen | Should -Match ('(?m)^      PowerShell 7: ' + [regex]::Escape($p) + '\s*$') -Because 'its block is still stripped'
                Should -Invoke Confirm-Action -Times 1 -Exactly
            }

            It 'names a hand import in profile.ps1 when no $PROFILE exists' {
                # profile.ps1 ($PROFILE.CurrentUserAllHosts) loads in every pwsh
                # tab too, and is a common home for an import. It is read, never
                # written: the block only ever goes in $PROFILE.
                $dir = Join-Path $script:h 'config'
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $missing  = Join-Path $dir 'Microsoft.PowerShell_profile.ps1'
                $allHosts = Join-Path $dir 'profile.ps1'
                [System.IO.File]::WriteAllText($allHosts, "Set-Alias ll Get-ChildItem`nImport-Module TerminalStyles`n",
                    [System.Text.UTF8Encoding]::new($false))
                $target = [pscustomobject]@{ ProfilePath = $missing; AllHostsPath = $allHosts; Exists = $false
                                             Label = 'PowerShell 7'; Labels = @('PowerShell 7') }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @($target) 6>&1 | Out-String -Width 500
                $screen = Get-Screen $out

                $screen | Should -Match ('(?m)^  - Leave in place a line you added that imports TerminalStyles:\s*\r?\n' +
                    '      ' + [regex]::Escape("$allHosts, line 2: Import-Module TerminalStyles") + '\s*$')
                $screen | Should -Not -Match 'Strip the loader block from' -Because 'there is no $PROFILE to strip'
                $screen | Should -Not -Match 'Leave as they are'
                $out | Should -Not -Match ([regex]::Escape($missing))
                [System.IO.File]::Exists($missing) | Should -BeFalse
            }
        }
    }
}

Describe 'Get-ProfileLoaderState' {
    # The one reader of a $PROFILE: register's classification and uninstall's
    # listing and sign-off all ask it, so they cannot disagree about a file.
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:begin  = '# ===== TerminalStyles BEGIN ====='
            $script:end    = '# ===== TerminalStyles END ====='
            $script:import = 'Import-Module TerminalStyles -DisableNameChecking'
            function New-Profile([string]$Text) {
                $p = Join-Path $TestDrive ([guid]::NewGuid().ToString('n') + '.ps1')
                [System.IO.File]::WriteAllText($p, $Text, [System.Text.UTF8Encoding]::new($false))
                $p
            }
        }

        It 'calls a complete block block, and names a hand import after it' {
            $text = "Import-Module PSReadLine`n$script:begin`n$script:import`n$script:end`n$script:import`n"
            $p = New-Profile $text

            $s = Get-ProfileLoaderState -Path $p

            $s.State | Should -Be 'block'
            @($s.HandImports | ForEach-Object { $_.Line }) | Should -Be @(5)
            @($s.HandImports | ForEach-Object { $_.Text }) | Should -Be @($script:import)
            $s.Text | Should -BeExactly $text
            $s.Encoding.CodePage | Should -Be (Get-RcFileEncoding).CodePage
            $s.Error | Should -BeNullOrEmpty
        }

        It 'does not count our own import line under an orphan BEGIN' {
            $p = New-Profile "# mine`n$script:begin`nImport-Module '/x/TerminalStyles.psd1' -DisableNameChecking`n# more`n"

            $s = Get-ProfileLoaderState -Path $p

            $s.State | Should -Be 'malformed'
            @($s.HandImports).Count | Should -Be 0
        }

        It 'means by each state what the strip means by it' {
            # A block whose markers differ from ours only in case is one the
            # strip cannot take out: Unregister-ShellLoader calls it malformed.
            $cases = @(
                @{ Text = "# mine`n$script:begin`n$script:import`n$script:end`n"; State = 'block'; Strip = 'removed' }
                @{ Text = "# mine`n$($script:begin.ToLower())`n$script:import`n$($script:end.ToLower())`n"; State = 'malformed'; Strip = 'malformed' }
                @{ Text = "# mine`n$script:begin`n$script:import`n"; State = 'malformed'; Strip = 'malformed' }
                @{ Text = "# mine`n"; State = 'none'; Strip = 'none' }
            )
            foreach ($c in $cases) {
                $p = New-Profile $c.Text
                (Get-ProfileLoaderState -Path $p).State | Should -BeExactly $c.State
                Unregister-ShellLoader -Path $p | Should -BeExactly $c.Strip
            }
        }

        It 'recognises using module and #Requires, and skips a commented import' {
            $p = New-Profile "# Import-Module TerminalStyles`nusing module TerminalStyles`n#Requires -Modules TerminalStyles`nipmo terminalstyles`n"

            $s = Get-ProfileLoaderState -Path $p

            $s.State | Should -Be 'none'
            @($s.HandImports | ForEach-Object { $_.Line }) | Should -Be @(2, 3, 4)
        }

        It 'reads past a byte-order mark and a CR, and trims the line it names' {
            # Windows PowerShell saves a profile with a UTF-8 byte-order mark,
            # and #Requires sits on its first line. Read through
            # Read-RcFileText, the mark is three characters at the start of Text.
            $p = Join-Path $TestDrive ([guid]::NewGuid().ToString('n') + '.ps1')
            $body = [System.Text.Encoding]::ASCII.GetBytes("#Requires -Modules TerminalStyles`r`n  Import-Module TerminalStyles  `r`n")
            [System.IO.File]::WriteAllBytes($p, [byte[]](@(0xEF, 0xBB, 0xBF) + $body))

            $s = Get-ProfileLoaderState -Path $p

            @($s.HandImports | ForEach-Object { $_.Line }) | Should -Be @(1, 2)
            @($s.HandImports | ForEach-Object { $_.Text }) | Should -Be @('#Requires -Modules TerminalStyles', 'Import-Module TerminalStyles')
        }

        It 'answers none for a missing file, and unreadable with the reason for one it cannot read' {
            $s = Get-ProfileLoaderState -Path (Join-Path $TestDrive 'absent.ps1')
            $s.State | Should -Be 'none'
            $s.Text | Should -BeExactly ''
            @($s.HandImports).Count | Should -Be 0

            $p = New-Profile "$script:import`n"
            Mock Read-RcFileText { throw 'denied' }
            $s = Get-ProfileLoaderState -Path $p
            $s.State | Should -Be 'unreadable'
            $s.Error | Should -Be 'denied'
            @($s.HandImports).Count | Should -Be 0 -Because 'nothing was read'
        }
    }
}

Describe 'each $PROFILE target carries its engine''s profile.ps1' {
    # Uninstall reads $PROFILE.CurrentUserAllHosts for hand imports as well, so
    # discovery asks for it in the one launch it already makes. The stand-in
    # engines answer only what they are asked, and record the question.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:d = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:d -Force | Out-Null
            function New-AllHostsEngine([string]$Name, [string]$ProfilePath, [string]$AllHosts) {
                $path = Join-Path $script:d "$Name.ps1"
                [System.IO.File]::WriteAllText($path, @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
[System.IO.File]::WriteAllText($PSCommandPath + '.question', $Command)
if ($Command -match 'PROFILE=') { 'PROFILE=__PROFILE__' }
if ($Command -match 'ALLHOSTS=' -and '__ALLHOSTS__') { 'ALLHOSTS=__ALLHOSTS__' }
'@.Replace('__PROFILE__', $ProfilePath).Replace('__ALLHOSTS__', $AllHosts), [System.Text.UTF8Encoding]::new($false))
                $path
            }
        }

        It 'asks for it in the same launch, and keeps an engine whose only file is profile.ps1' {
            $prof = Join-Path $script:d 'Microsoft.PowerShell_profile.ps1'
            $all  = Join-Path $script:d 'profile.ps1'
            [System.IO.File]::WriteAllText($all, "# mine`n")
            $script:engine = New-AllHostsEngine 'seven' $prof $all
            Mock Get-PowerShellEngineCandidate { [pscustomobject]@{ Exe = $script:engine; Label = 'PowerShell 7' } }

            $t = @(Get-PowerShellProfileTarget)

            $t.Count | Should -Be 1
            $t[0].ProfilePath  | Should -Be $prof
            $t[0].AllHostsPath | Should -Be $all
            $t[0].Exists       | Should -BeFalse -Because 'Exists still describes $PROFILE'
            # A Windows engine strips double quotes from a -Command string.
            [System.IO.File]::ReadAllText("$script:engine.question") | Should -Not -Match '"'
        }

        It 'leaves out an engine with neither file, and has no AllHostsPath where the engine gave none' {
            # Control: the widening keeps out what has nothing to read.
            $prof = Join-Path $script:d 'Microsoft.PowerShell_profile.ps1'
            $script:engine = New-AllHostsEngine 'seven' $prof (Join-Path $script:d 'profile.ps1')
            Mock Get-PowerShellEngineCandidate { [pscustomobject]@{ Exe = $script:engine; Label = 'PowerShell 7' } }
            @(Get-PowerShellProfileTarget).Count | Should -Be 0

            [System.IO.File]::WriteAllText($prof, "# mine`n")
            $script:engine = New-AllHostsEngine 'five' $prof ''
            $t = @(Get-PowerShellProfileTarget)
            $t.Count | Should -Be 1
            $t[0].Exists | Should -BeTrue
            $t[0].AllHostsPath | Should -BeNullOrEmpty
        }
    }
}

Describe 'help describes the files these commands really touch' {
    InModuleScope TerminalStyles {
        It 'uninstall help mentions the shell rc side, not just $PROFILE' {
            $d = (Get-TerminalStyleHelpData | Where-Object Name -eq 'uninstall').Detail -join ' '
            $d | Should -Match 'zsh/bash' -Because 'uninstall strips that block too'
        }

        It 'shell-init help names ~/.profile, which it can write to' {
            # Asked of the platforms where shell-init really registers rc files.
            # The topic is platform-qualified now -- on Windows it describes the
            # gap instead of promising a styled tab it cannot deliver -- so
            # asking the ambient platform would have meant this assertion
            # testing a different sentence on the two Windows CI legs.
            foreach ($platform in @('MacOS', 'Linux')) {
                $d = (Get-TerminalStyleHelpData -Platform $platform |
                      Where-Object Name -eq 'shell-init').Detail -join ' '
                $d | Should -Match '~/\.profile' `
                    -Because "shell-init can write ~/.profile on $platform, so the topic must name it"
            }
        }

        It 'shell-init help names ~/.bash_login, which it can write to' {
            foreach ($platform in @('MacOS', 'Linux')) {
                $d = (Get-TerminalStyleHelpData -Platform $platform |
                      Where-Object Name -eq 'shell-init').Detail -join ' '
                $d | Should -Match '~/\.bash_login' `
                    -Because "shell-init can write ~/.bash_login on $platform, so the topic must name it"
            }
        }
    }
}
