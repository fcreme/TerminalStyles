# Pester 5 tests: `tstyles uninstall` closes on "TerminalStyles uninstalled."
# only when nothing it set out to remove is left.
#
# The bugs:
#   - The sign-off knew two kinds of leftover: a loader block it could not
#     strip, and a VS Code style it could not take out. Every other failure was
#     either silent or printed its own red line, and either way the command
#     still closed on the plain "TerminalStyles uninstalled.":
#       * the Gallery remover failing, or returning without removing anything;
#       * a bootstrap install file the delete loop could not remove -- the loop
#         is silent on failure, and "Removed install-managed files" was printed
#         after it unconditionally;
#       * the generated WezTerm module, when it could not be deleted;
#       * whatever -DeleteData could not wipe.
#   - A Gallery copy on an engine without PSResourceGet -- Windows PowerShell
#     5.1 ships only PowerShellGet -- was removed with Uninstall-PSResource,
#     which does not exist there. The module stayed installed, under a red "is
#     not recognized" and that same plain sign-off.
#   - On Windows, PowerShell 7 and Windows PowerShell 5.1 keep separate per-user
#     module folders and `register` loads the module by name in both, so a user
#     of both has two copies. An uninstall from one engine removed its own and
#     signed off over the other.
#   - Under $ErrorActionPreference = 'Stop', a -DeleteData wipe that could not
#     remove everything threw out of the command before the sign-off.
#
# Every case is driven past consent with every path it can reach inside
# TestDrive, by the rules in CLAUDE.md: -HomeDir for the rc half, a mocked data
# root for the staged files and the VS Code records, both seams of the $PROFILE
# half pinned, and both module removers mocked to throw, so nothing reaches the
# real ones -- and, where a case has no use for them, asserted uncalled: step 1
# catches whatever its remover throws, so the throw alone fails nothing.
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

Describe 'tstyles uninstall' {
    InModuleScope TerminalStyles {
        BeforeAll {
            # Windows PowerShell 5.1 has no PSResourceGet, so Uninstall-PSResource
            # does not exist there, and Pester cannot mock a command that is
            # absent. The arm is still reachable on 5.1 -- PSResourceGet can be
            # installed alongside -- so a stub is defined in the module's own
            # scope for Mock to attach to, as tests/Update-SaysWhatChanged.Tests.ps1
            # does for Update-PSResource. Never invoked for real: every case
            # mocks it.
            #
            # Here, inside InModuleScope, and not in the file's own BeforeAll:
            # these blocks are bound to the copy of the module imported for
            # discovery, and that BeforeAll's -Force import makes another. A stub
            # put there landed in the other copy, and on 5.1 every Mock below
            # failed with "Could not find Command Uninstall-PSResource".
            if (-not (Get-Command Uninstall-PSResource -ErrorAction SilentlyContinue)) {
                Set-Item function:script:Uninstall-PSResource { param([string]$Name) }
            }
            if (-not (Get-Command Uninstall-Module -ErrorAction SilentlyContinue)) {
                Set-Item function:script:Uninstall-Module { param([string]$Name, [switch]$AllVersions) }
            }
        }

        Context 'Get-OtherEngineModuleRoot' {
            It 'names the other engine''s per-user module folder on Windows, and nothing elsewhere' {
                $root = Get-OtherEngineModuleRoot
                if ((Get-TStylesPlatform) -ne 'Windows') {
                    # pwsh and pwsh-preview share one per-user folder.
                    $root | Should -BeNullOrEmpty
                    return
                }
                # This engine's own folder, built the way the other's is, has to be
                # on its own module path -- the convention the other one is derived
                # from, checked on the engine itself.
                $docs = [Environment]::GetFolderPath('MyDocuments')
                if ($PSVersionTable.PSEdition -eq 'Desktop') {
                    $own = 'WindowsPowerShell'; $other = 'PowerShell'; $engine = 'PowerShell 7'
                } else {
                    $own = 'PowerShell'; $other = 'WindowsPowerShell'; $engine = 'Windows PowerShell 5.1'
                }
                @($env:PSModulePath -split ';') | Should -Contain (Join-Path (Join-Path $docs $own) 'Modules')
                $root.Path   | Should -Be (Join-Path (Join-Path $docs $other) 'Modules')
                $root.Engine | Should -Be $engine
            }

            It 'names the other engine''s own remover' {
                # On every leg: the Windows branch needs only the platform to say
                # so, and the edition this run is on decides which engine is the
                # other one.
                if (-not [Environment]::GetFolderPath('MyDocuments')) {
                    Set-ItResult -Skipped -Because 'this machine reports no Documents folder to build the path from'
                    return
                }
                Mock Get-TStylesPlatform { 'Windows' }
                $root = Get-OtherEngineModuleRoot
                if ($PSVersionTable.PSEdition -eq 'Desktop') {
                    $root.Engine  | Should -Be 'PowerShell 7'
                    $root.Remover | Should -Be 'Uninstall-PSResource -Name TerminalStyles'
                    $root.Path    | Should -Not -BeLike '*WindowsPowerShell*'
                } else {
                    $root.Engine  | Should -Be 'Windows PowerShell 5.1'
                    $root.Remover | Should -Be 'Uninstall-Module -Name TerminalStyles -AllVersions'
                    $root.Path    | Should -BeLike '*WindowsPowerShell*'
                }
            }
        }

        Context 'Get-InstalledModuleCopy' {
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:here  = Join-Path $script:h 'here'
                $script:there = Join-Path $script:h 'there'
                New-Item -ItemType Directory -Path $script:here, $script:there -Force | Out-Null
                $script:savedModulePath = $env:PSModulePath
                $env:PSModulePath = $script:here
                Mock Get-OtherEngineModuleRoot {
                    [pscustomobject]@{ Path = $script:there; Engine = 'Windows PowerShell 5.1'
                                       Remover = 'Uninstall-Module -Name TerminalStyles -AllVersions' }
                }
            }
            AfterEach {
                $env:PSModulePath = $script:savedModulePath
            }

            It 'lists a versioned copy in the other engine''s folder' {
                $copy = Join-Path (Join-Path $script:there 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $copy -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $copy 'TerminalStyles.psd1'), "@{ ModuleVersion = '9.9.8' }")

                @(Get-InstalledModuleCopy) | Should -Be @($copy)
            }

            It 'lists an unversioned copy in the other engine''s folder' {
                $copy = Join-Path $script:there 'TerminalStyles'
                New-Item -ItemType Directory -Path $copy -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $copy 'TerminalStyles.psd1'), "@{ ModuleVersion = '9.9.8' }")

                @(Get-InstalledModuleCopy) | Should -Be @($copy)
            }

            It 'leaves out a folder there with no manifest in it' {
                New-Item -ItemType Directory -Path (Join-Path (Join-Path $script:there 'TerminalStyles') '9.9.7') -Force | Out-Null

                @(Get-InstalledModuleCopy) | Should -BeNullOrEmpty
            }

            It 'lists a folder once when this engine''s module path reaches the other''s too' {
                # Someone who added the other engine's folder to this one's path:
                # both listings find the same copy.
                $copy = Join-Path (Join-Path $script:there 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $copy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $copy 'TerminalStyles.psd1') -ModuleVersion '9.9.8'
                $env:PSModulePath = $script:there

                @(Get-InstalledModuleCopy) | Should -Be @($copy)
            }
        }

        Context 'uninstall removes a Gallery install, and says so only once it is gone' {
            # The module path is narrowed to one folder holding one Gallery-style copy,
            # and the other engine's folder to none, so "still installed" can only ever
            # see what a case put there -- never one of the machine's, and never the
            # developer's own.
            BeforeAll {
                # An rc file and a $PROFILE it cannot strip, and a VS Code style it
                # cannot take out: the three leftovers whose advice rests on "the
                # module is gone". Read-only until AfterEach.
                function New-StuckLeftover {
                    $rc = Join-Path $script:h '.zshrc'
                    [System.IO.File]::WriteAllText($rc, "# original`n", [System.Text.UTF8Encoding]::new($false))
                    Register-ShellLoader -Path $rc | Should -Be 'added' -Because 'the fixture must plant a real block'
                    $prof = Join-Path $script:h 'profile.ps1'
                    [System.IO.File]::WriteAllText($prof, "function prompt { 'mine> ' }`n", [System.Text.UTF8Encoding]::new($false))
                    Register-ShellLoader -Path $prof | Should -Be 'added' -Because 'the fixture must plant a real block'
                    # The writer's own cases cover how a reset fails; these only
                    # need the sign-off to hear of one.
                    $script:settings = Join-Path $script:h 'settings.json'
                    Mock Get-VSCodeUninstallTarget { [pscustomobject]@{ Variant = 'Code'; Path = $script:settings } }
                    Mock Reset-StyleVSCodeConfig { @{ Variant = 'Code'; Status = 'failed'; Detail = 'locked' } }
                    Mock Show-VSCodeResetResult { }
                    (Get-Item -LiteralPath $rc -Force).IsReadOnly = $true
                    (Get-Item -LiteralPath $prof -Force).IsReadOnly = $true
                    [pscustomobject]@{
                        Rc      = $rc
                        Profile = $prof
                        Target  = [pscustomobject]@{ ProfilePath = $prof; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }
                    }
                }
                # The fixture took: both blocks are still where it put them.
                function Assert-StuckLeftover([object]$Stuck) {
                    foreach ($p in $Stuck.Rc, $Stuck.Profile) {
                        [System.IO.File]::ReadAllText($p, [System.Text.UTF8Encoding]::new($false)) |
                            Should -Match 'TerminalStyles BEGIN' -Because "$p must really have been left carrying its block"
                    }
                }
            }
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:data = Join-Path $script:h 'data'
                New-Item -ItemType Directory -Path $script:data -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                Mock Get-TerminalStylesInstallKind { 'PSResourceGet' }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Get-OtherEngineModuleRoot { }
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { throw 'Uninstall-PSResource reached without a plan' }
                Mock Uninstall-Module     { throw 'Uninstall-Module reached without a plan' }

                $script:mods = Join-Path $script:h 'Modules'
                $script:copy = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.9'
                New-Item -ItemType Directory -Path $script:copy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $script:copy 'TerminalStyles.psd1') -ModuleVersion '9.9.9'
                $script:savedModulePath = $env:PSModulePath
                $env:PSModulePath = $script:mods
            }
            AfterEach {
                foreach ($p in (Join-Path $script:h '.zshrc'), (Join-Path $script:h 'profile.ps1')) {
                    if ([System.IO.File]::Exists($p)) { (Get-Item -LiteralPath $p -Force).IsReadOnly = $false }
                }
                $env:PSModulePath = $script:savedModulePath
                $script:TStylesDataRoot = $script:savedData
            }

            It 'removes it with Uninstall-PSResource, and signs off once it is gone' {
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                Should -Invoke Uninstall-PSResource -Times 1 -Exactly -ParameterFilter { $Name -eq 'TerminalStyles' }
                $out | Should -Match 'Removed module via Uninstall-PSResource'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It "says how to undo tstyles' changes to Windows Terminal's settings.json, and what that costs" {
                # On the output, not lib/update.ps1's text: a line moved under a
                # condition a clean uninstall never meets would still be in the file.
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $flat = $out -replace '\s+', ' '
                $at = $flat.IndexOf("Windows Terminal's settings.json was NOT modified.")
                $at | Should -BeGreaterOrEqual 0 -Because $out
                $wt = $flat.Substring($at)
                $wt.Contains('restore the first copy tstyles kept beside it') | Should -BeTrue -Because $wt
                $wt.Contains('settings.json.bak-<timestamp>') | Should -BeTrue -Because $wt
                $wt.Contains('if there is one') | Should -BeTrue -Because 'a user who never changed the file has no copy'
                $wt.Contains('also undoes your edits since') | Should -BeTrue -Because $wt
                $wt.Contains('it may already hold a style') | Should -BeTrue -Because 'a copy taken after updating holds the file as it was then'
                $wt.Contains('default look') | Should -BeFalse -Because 'the copy may hold a style, so it is no promise of the default look'
            }

            It 'removes every version with Uninstall-Module where PSResourceGet is not installed' {
                # The engine the Gallery's own page sends people to Install-Module
                # on. -AllVersions because Update-Module installs side by side and
                # Uninstall-Module alone removes only the newest: measured with two
                # versions installed, it left the older one behind.
                Mock Uninstall-Module { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$false 6>&1 | Out-String -Width 500

                Should -Invoke Uninstall-Module -Times 1 -Exactly -ParameterFilter { $Name -eq 'TerminalStyles' -and $AllVersions }
                Should -Invoke Uninstall-PSResource -Times 0
                $out | Should -Match 'Uninstall-Module -Name TerminalStyles -AllVersions' `
                    -Because 'the consent screen names the command that will run'
                $out | Should -Not -Match 'PSResourceGet|Uninstall-PSResource' `
                    -Because 'this engine has neither, so a screen naming them describes another machine'
                $out | Should -Match 'Removed module via Uninstall-Module'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'names the copy still installed when removal fails, and does not sign off' {
                Mock Uninstall-PSResource { throw 'Access to the path is denied.' }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Match 'Access to the path is denied' -Because 'the reason is the first thing to fix'
                $out | Should -Match 'TerminalStyles[\\/]9\.9\.9'
                $out | Should -Match 'NOT fully uninstalled'
                $out | Should -Match 'To finish, run Uninstall-PSResource -Name TerminalStyles' `
                    -Because 'an elevated rerun is how a copy installed for all users comes out'
                $out | Should -Not -Match 'Removed module via'
                $out | Should -Not -Match 'TerminalStyles uninstalled' -Because 'in neither the plain form nor the EXCEPT one'
            }

            It 'reads the module path rather than taking the remover''s word for it' {
                # Uninstall-PSResource that finds nothing it can remove warns and
                # returns, and -ErrorAction Stop does not fire: measured, against a
                # copy it did not recognise, which stayed installed with no error to
                # catch.
                Mock Uninstall-PSResource { }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Match 'TerminalStyles[\\/]9\.9\.9'
                $out | Should -Match 'NOT fully uninstalled'
                $out | Should -Not -Match 'Removed module via'
                $out | Should -Not -Match 'TerminalStyles uninstalled'
            }

            It 'names a copy in the other engine''s folder, with that engine''s own remover' {
                # This engine's remover cannot reach the other engine's copy, and
                # the sign-off said "uninstalled" over it.
                $script:otherMods = Join-Path $script:h 'OtherModules'
                $script:otherCopy = Join-Path (Join-Path $script:otherMods 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $script:otherCopy -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $script:otherCopy 'TerminalStyles.psd1'), "@{ ModuleVersion = '9.9.8' }")
                Mock Get-OtherEngineModuleRoot {
                    [pscustomobject]@{ Path = $script:otherMods; Engine = 'Windows PowerShell 5.1'
                                       Remover = 'Uninstall-Module -Name TerminalStyles -AllVersions' }
                }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Match 'Removed module via Uninstall-PSResource' -Because 'this engine''s own copy did go'
                $out | Should -Match 'NOT fully uninstalled'
                $out | Should -Match 'TerminalStyles[\\/]9\.9\.8'
                $out | Should -Match ([regex]::Escape("Windows PowerShell 5.1's own copy is out of this engine's reach."))
                $out | Should -Match ([regex]::Escape('run there: Uninstall-Module -Name TerminalStyles -AllVersions'))
                $out | Should -Not -Match 'To finish, run' -Because 'nothing of this engine''s own is left for its remover'
                $out | Should -Not -Match 'TerminalStyles uninstalled'
            }

            It 'does not claim a removal when no copy was installed' {
                # A module imported from a folder that is not on the module path --
                # a checkout -- is a Gallery kind too. There is nothing to remove,
                # and "Removed module" would say otherwise.
                Remove-Item -LiteralPath (Join-Path $script:mods 'TerminalStyles') -Recurse -Force
                Mock Uninstall-PSResource { }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Not -Match 'Removed module via'
                $out | Should -Match 'No installed copy of the module was found'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$' -Because 'nothing of it is left'
            }

            It 'does not say the module was removed when there was none installed to remove' {
                # The checkout again, with a $PROFILE it cannot strip. That block
                # still imports the checkout, so it is not "a module step 1 has just
                # removed", and nothing was removed to make shell-remove unreachable.
                Remove-Item -LiteralPath (Join-Path $script:mods 'TerminalStyles') -Recurse -Force
                Mock Uninstall-PSResource { }
                $prof = Join-Path $script:h 'profile.ps1'
                [System.IO.File]::WriteAllText($prof, "function prompt { 'mine> ' }`n", [System.Text.UTF8Encoding]::new($false))
                Register-ShellLoader -Path $prof | Should -Be 'added' -Because 'the fixture must plant a real block'
                $target = [pscustomobject]@{ ProfilePath = $prof; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }

                (Get-Item -LiteralPath $prof -Force).IsReadOnly = $true
                try {
                    $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                               -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                } finally {
                    (Get-Item -LiteralPath $prof -Force).IsReadOnly = $false
                }

                [System.IO.File]::ReadAllText($prof, [System.Text.UTF8Encoding]::new($false)) |
                    Should -Match 'TerminalStyles BEGIN' -Because 'the fixture must really leave the block in place'
                $out | Should -Match '(?m)^TerminalStyles uninstalled, EXCEPT the loader block in:'
                $out | Should -Not -Match 'just removed'
                $out | Should -Not -Match 'the module is gone'
            }

            It 'opens one sentence over every leftover while the module is still installed' {
                # The advice under three other leftovers rests on "the module is
                # gone": tstyles shell-remove cannot run, a $PROFILE block imports a
                # module that is no longer there, and tstyles cannot take a VS Code
                # style out. Each is false while a copy is still installed. And the
                # leftovers after the module's own line continue its sentence; a
                # second "TerminalStyles uninstalled, EXCEPT" under "NOT fully
                # uninstalled" would contradict it.
                Mock Uninstall-PSResource { throw 'Access to the path is denied.' }
                $stuck = New-StuckLeftover

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($stuck.Target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                Assert-StuckLeftover $stuck

                # The sign-off itself, not the consent screen above it, which names
                # the same files: everything from its opening line on.
                $at = $out.IndexOf('TerminalStyles is NOT fully uninstalled')
                $at | Should -BeGreaterOrEqual 0
                $signOff = $out.Substring($at)
                $signOff | Should -Match 'TerminalStyles[\\/]9\.9\.9'
                $signOff | Should -Match '\.\.\.and the loader block in:'
                $signOff | Should -Match ([regex]::Escape($stuck.Rc))
                $signOff | Should -Match ([regex]::Escape($stuck.Profile))
                $signOff | Should -Match 'Delete those blocks by hand'
                $signOff | Should -Match '\.\.\.and the style saved in:'
                $signOff | Should -Match ([regex]::Escape($script:settings))
                $out | Should -Not -Match 'TerminalStyles uninstalled' -Because 'one sentence, opened once'

                # ...and none of the three is explained by a module that is not gone.
                $out | Should -Not -Match 'the module is gone'
                $out | Should -Not -Match 'just removed'
                $out | Should -Not -Match 'module is\s+gone, so tstyles cannot'
            }

            It 'gives the advice that rests on the module being gone, once it is' {
                # The other direction of the case above. With the copy removed,
                # the shell's tstyles really cannot load it to run shell-remove,
                # the $PROFILE block really does import a module that is gone, and
                # tstyles really cannot take the VS Code style out -- and each of
                # those is worth saying.
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
                $stuck = New-StuckLeftover

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($stuck.Target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                Assert-StuckLeftover $stuck
                $out | Should -Match '(?m)^TerminalStyles uninstalled, EXCEPT the loader block in:'
                $out | Should -Match 'the module is gone, so `tstyles shell-remove`'
                $out | Should -Match 'step 1 has just removed, so every new tab opens on a red error'
                $out | Should -Match 'The module is\s+gone, so tstyles cannot\.'
            }

            It 'withholds that advice while the other engine''s copy is still installed' {
                # Something was removed, and still not everything: the copy left
                # in the other engine's folder is one those loaders can import.
                $script:otherMods = Join-Path $script:h 'OtherModules'
                $other = Join-Path (Join-Path $script:otherMods 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $other -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $other 'TerminalStyles.psd1'), "@{ ModuleVersion = '9.9.8' }")
                Mock Get-OtherEngineModuleRoot {
                    [pscustomobject]@{ Path = $script:otherMods; Engine = 'Windows PowerShell 5.1'
                                       Remover = 'Uninstall-Module -Name TerminalStyles -AllVersions' }
                }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
                $stuck = New-StuckLeftover

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($stuck.Target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                Assert-StuckLeftover $stuck
                $out | Should -Match 'Removed module via Uninstall-PSResource'
                $out | Should -Match 'NOT fully uninstalled'
                $out | Should -Not -Match 'the module is gone'
                $out | Should -Not -Match 'just removed'
                $out | Should -Not -Match 'module is\s+gone, so tstyles cannot'
            }

            It 'shows the remover''s error even when its removal went through' {
                # Nothing is left, so the sign-off is plain -- but the remover did
                # report something, and that is not this command's to drop.
                Mock Uninstall-PSResource {
                    Remove-Item -LiteralPath $script:copy -Recurse -Force
                    throw 'Could not update the installed-resource metadata.'
                }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Match 'Uninstall-PSResource reported an error: Could not update the installed-resource metadata'
                $out | Should -Match 'Removed module via Uninstall-PSResource'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$' -Because 'nothing of it is left'
            }
        }

        Context 'uninstall says it removed the install files only when they are gone' {
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:data = Join-Path $script:h 'data'
                New-Item -ItemType Directory -Path (Join-Path $script:data 'lib') -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { throw 'Uninstall-PSResource reached from a bootstrap install' }
                Mock Uninstall-Module     { throw 'Uninstall-Module reached from a bootstrap install' }

                # A bootstrap install as install.ps1 leaves one: the files it
                # placed, and the manifest that names them.
                foreach ($f in 'tstyles.ps1', 'TerminalStyles.psd1', 'lib/update.ps1') {
                    [System.IO.File]::WriteAllText((Join-Path $script:data $f), "# placed by install.ps1`n",
                        [System.Text.UTF8Encoding]::new($false))
                }
                [System.IO.File]::WriteAllText((Join-Path $script:data '.installed-files'),
                    "tstyles.ps1`nTerminalStyles.psd1`nlib`n", [System.Text.UTF8Encoding]::new($false))
            }
            AfterEach {
                $script:TStylesDataRoot = $script:savedData
                # A bootstrap uninstall has no business with either remover. Their
                # mocks throw, but step 1 catches what its remover throws, so the
                # throw alone could never fail a case.
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
                Should -Invoke Uninstall-Module -Times 0 -Exactly
            }

            It 'says so when every file it placed is gone' {
                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'Removed install-managed files'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
                foreach ($f in 'tstyles.ps1', 'TerminalStyles.psd1', 'lib') {
                    Test-Path -LiteralPath (Join-Path $script:data $f) | Should -BeFalse -Because "$f is the install's"
                }
            }

            It 'calls the module still installed while its manifest is, and does not sign off' {
                # The delete loop is silent on failure by design -- one locked file
                # must not stop the rest -- so what it left can only be known by
                # looking afterwards.
                $script:stuck = Join-Path $script:data 'TerminalStyles.psd1'
                # Every other delete is real. Pester 6 refuses a call no filter
                # matches unless a default mock exists, so the default passes
                # through -- to the cmdlet object itself, because Pester intercepts
                # the module-qualified name too, and that recursed until the call
                # stack overflowed.
                Mock Remove-Item { & (Get-Command -Name Remove-Item -CommandType Cmdlet) @PesterBoundParameters }
                Mock Remove-Item { } -ParameterFilter { $LiteralPath -eq $script:stuck }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Not -Match 'Removed install-managed files'
                $out | Should -Match 'NOT fully uninstalled'
                $out | Should -Match ([regex]::Escape($script:stuck))
                $out | Should -Match 'Delete it by hand\.'
                $out | Should -Not -Match 'TerminalStyles uninstalled'
                Test-Path -LiteralPath (Join-Path $script:data 'lib') | Should -BeFalse -Because 'the rest still went'
            }

            It 'calls the module gone once its manifest is, and names what is left as its files' {
                # The $PROFILE loader and the rc shim both import the manifest by
                # path, so once that has gone the module has; a leftover file is a
                # file. Taking any leftover for the module also dropped two true
                # warnings about a $PROFILE block left behind.
                $script:stuck = Join-Path $script:data 'tstyles.ps1'
                Mock Remove-Item { & (Get-Command -Name Remove-Item -CommandType Cmdlet) @PesterBoundParameters }
                Mock Remove-Item { } -ParameterFilter { $LiteralPath -eq $script:stuck }
                $prof = Join-Path $script:h 'profile.ps1'
                [System.IO.File]::WriteAllText($prof, "function prompt { 'mine> ' }`n", [System.Text.UTF8Encoding]::new($false))
                Register-ShellLoader -Path $prof | Should -Be 'added' -Because 'the fixture must plant a real block'
                $target = [pscustomobject]@{ ProfilePath = $prof; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }

                (Get-Item -LiteralPath $prof -Force).IsReadOnly = $true
                try {
                    $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) 6>&1 | Out-String -Width 500
                } finally {
                    (Get-Item -LiteralPath $prof -Force).IsReadOnly = $false
                }

                [System.IO.File]::ReadAllText($prof, [System.Text.UTF8Encoding]::new($false)) |
                    Should -Match 'TerminalStyles BEGIN' -Because 'the fixture must really leave the block in place'
                $out | Should -Match '(?m)^TerminalStyles uninstalled, EXCEPT this file it installed:'
                $out | Should -Match ([regex]::Escape($script:stuck))
                $out | Should -Not -Match 'NOT fully uninstalled'
                $out | Should -Match '\.\.\.and the loader block in:'
                $out | Should -Match 'every new tab opens on a red error' -Because 'the manifest that block imports is gone'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'lets a leftover go once -DeleteData has removed it after all' {
                # Step 1's leftover is inside the data root, and the wipe in step 4
                # can take what the delete loop could not. The sign-off reads the
                # file system again rather than step 1's list.
                $script:stuck = Join-Path $script:data 'TerminalStyles.psd1'
                Mock Remove-Item { & (Get-Command -Name Remove-Item -CommandType Cmdlet) @PesterBoundParameters }
                Mock Remove-Item { } -ParameterFilter { $LiteralPath -eq $script:stuck }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() 6>&1 | Out-String -Width 500

                Test-Path -LiteralPath $script:data | Should -BeFalse -Because 'the fixture needs the wipe to have worked'
                $out | Should -Not -Match 'NOT fully uninstalled'
                $out | Should -Not -Match 'EXCEPT'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }
        }

        Context 'uninstall does not sign off over a file it could not delete' {
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:data = Join-Path $script:h 'data'
                New-Item -ItemType Directory -Path $script:data -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { throw 'Uninstall-PSResource reached from a bootstrap install' }
                Mock Uninstall-Module     { throw 'Uninstall-Module reached from a bootstrap install' }
            }
            AfterEach {
                $script:TStylesDataRoot = $script:savedData
                # A bootstrap uninstall has no business with either remover. Their
                # mocks throw, but step 1 catches what its remover throws, so the
                # throw alone could never fail a case.
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
                Should -Invoke Uninstall-Module -Times 0 -Exactly
            }

            It 'names the WezTerm module when it could not be deleted' {
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, "-- generated`n", [System.Text.UTF8Encoding]::new($false))
                Mock Remove-Item { throw 'The process cannot access the file because it is being used by another process.' } `
                    -ParameterFilter { $LiteralPath -eq $script:wez }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove'
                $out | Should -Match 'EXCEPT the WezTerm style module'
                # '-- generated' is not the module a reset leaves, so it still
                # reads as a style. Fails a fix that drops the clause for every
                # leftover.
                $out | Should -Match 'keeps applying the last style'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'does not say WezTerm keeps a style when the module it could not delete applies none' {
                # What `tstyles reset` in WezTerm leaves behind: a module whose
                # apply_to_config sets nothing. Still a leftover to name, but
                # "until then WezTerm keeps applying the last style" is false
                # about it.
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermUnstyledLua), [System.Text.UTF8Encoding]::new($false))
                Mock Remove-Item { throw 'The process cannot access the file because it is being used by another process.' } `
                    -ParameterFilter { $LiteralPath -eq $script:wez }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove'
                $out | Should -Match 'EXCEPT the WezTerm style module'
                $out | Should -Match 'applies no style'
                $out | Should -Not -Match 'keeps applying the last style'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'says open WezTerm windows keep their look when the module it removed was the per-tab one' {
                # Overrides survive a reload (lib/wezterm.ps1 header), so the
                # windows already open stay styled after the module is gone.
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle 'x'), [System.Text.UTF8Encoding]::new($false))

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                Test-Path -LiteralPath $script:wez | Should -BeFalse -Because 'the fixture needs the module gone'
                $out | Should -Match 'Removed the WezTerm style module'
                $out | Should -Match '(?m)^  WezTerm windows already open keep their look until you close them or restart WezTerm\.\s*$'
            }

            It 'says -DeleteData costs open WezTerm windows their background image' {
                # Measured (2026-11-26, same build as the lib/wezterm.ps1
                # header): a window whose override draws an image file that is
                # then deleted keeps its palette and the rest of its look, and
                # drops the image at its next config reload ("Failed to load
                # background ... No such file or directory"). Every background
                # image lives under the data folder, which -DeleteData deletes.
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle 'x'), [System.Text.UTF8Encoding]::new($false))

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'Removed the WezTerm style module'
                $out | Should -Not -Match '(?m)keep their look until you close them or restart WezTerm\.\s*$' `
                    -Because 'the unqualified claim is false once the images are gone'
                $out | Should -Match '(?m)^  WezTerm windows already open keep their look until you close them or restart WezTerm,\s*$'
                $out | Should -Match '(?m)^  except a background image -DeleteData removes: that goes at WezTerm''s next config reload\.\s*$'
            }

            It 'does not say that when the module it removed was the single-style one' {
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, "-- generated`n", [System.Text.UTF8Encoding]::new($false))

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'Removed the WezTerm style module'
                $out | Should -Not -Match 'windows already open'
            }

            It 'deletes the per-tab marker file with the module, and says nothing about it' {
                # New zsh, bash and pwsh shells skip their palette replay while
                # this file exists; left behind, a reinstall would skip it.
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle 'x'), [System.Text.UTF8Encoding]::new($false))
                $marker = Get-WezTermTabMarkerPath
                [System.IO.File]::WriteAllText($marker, '')
                $marker | Should -Exist

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $marker | Should -Not -Exist
                $out | Should -Not -Match 'wezterm-pertab'
            }

            It 'keeps the marker while the module it could not delete is still there' {
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle 'x'), [System.Text.UTF8Encoding]::new($false))
                $marker = Get-WezTermTabMarkerPath
                [System.IO.File]::WriteAllText($marker, '')
                Mock Remove-Item { & (Get-Command -Name Remove-Item -CommandType Cmdlet) @PesterBoundParameters }
                Mock Remove-Item { throw 'The process cannot access the file because it is being used by another process.' } `                    -ParameterFilter { $LiteralPath -eq $script:wez }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove'
                $out | Should -Not -Match 'windows already open'
                $marker | Should -Exist -Because 'the module is still wired in and still per-tab'
            }

            It 'says a per-tab module it could not delete keeps styling the tabs, with a default set' {
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle 'x'), [System.Text.UTF8Encoding]::new($false))
                Mock Remove-Item { throw 'locked' } -ParameterFilter { $LiteralPath -eq $script:wez }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove'
                $out | Should -Match 'keeps styling the tabs that wear a style, and new tabs'
                $out | Should -Not -Match 'keeps applying the last style'
            }

            It 'says a per-tab module with no default it could not delete styles only the tabs that wear one' {
                $script:wez = Get-WezTermModulePath -HomeDir $script:h
                New-Item -ItemType Directory -Path (Split-Path $script:wez -Parent) -Force | Out-Null
                [System.IO.File]::WriteAllText($script:wez, (Get-WezTermTabModuleLua -Styles @() -DefaultStyle $null), [System.Text.UTF8Encoding]::new($false))
                Mock Remove-Item { throw 'locked' } -ParameterFilter { $LiteralPath -eq $script:wez }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove'
                $out | Should -Match 'keeps styling the tabs that wear a style\.'
                $out | Should -Not -Match 'new tabs'
                $out | Should -Not -Match 'keeps applying the last style'
            }

            It 'names the data folder when -DeleteData could not remove all of it' {
                Mock Remove-Item { } -ParameterFilter { $LiteralPath -eq $script:data }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() 6>&1 | Out-String -Width 500

                $out | Should -Match 'could not remove all of'
                $out | Should -Match 'EXCEPT part of the data folder'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'still reaches the sign-off when that wipe fails under ErrorActionPreference Stop' {
                # A real failure rather than a mock: the case is about how the
                # error is raised. A file held open with no sharing on Windows, a
                # folder without write permission elsewhere -- either way Remove-Item
                # reports a non-terminating error, which a caller's 'Stop' turned
                # into one that left the command before step 4 had said anything.
                $lockedDir = Join-Path $script:data 'cache'
                $locked = Join-Path $lockedDir 'in-use.bin'
                New-Item -ItemType Directory -Path $lockedDir -Force | Out-Null
                [System.IO.File]::WriteAllText($locked, 'x')
                $onWindows = (Get-TStylesPlatform) -eq 'Windows'
                $hold = $null
                if ($onWindows) {
                    $hold = [System.IO.File]::Open($locked, 'Open', 'Read', 'None')
                } else {
                    & chmod 555 $lockedDir
                }
                try {
                    $deletable = $true
                    if (-not $onWindows) {
                        # root deletes anything. Saying so beats asserting on a
                        # fixture that never took.
                        try { [System.IO.File]::Delete($locked) } catch { $deletable = $false }
                        if ($deletable) {
                            Set-ItResult -Skipped -Because 'this user can delete inside a mode-555 folder, so the fixture did not take'
                            return
                        }
                    }
                    $ErrorActionPreference = 'Stop'
                    $script:out = $null
                    { $script:out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() `
                                        2>$null 6>&1 | Out-String -Width 500 } | Should -Not -Throw
                    $script:out | Should -Match 'could not remove all of'
                    $script:out | Should -Match 'EXCEPT part of the data folder'
                } finally {
                    if ($hold) { $hold.Dispose() } else { & chmod 755 $lockedDir }
                }
            }
        }

        Context 'a second copy, and Terminal.app imports' {
            # A bootstrap install and a Gallery install can sit side by side, and
            # both write the same $PROFILE block. The Gallery arm never looked in
            # the data root and the bootstrap arm never looked on the module path,
            # so uninstall signed off "TerminalStyles uninstalled." over the other
            # copy -- and once the Gallery copy was gone, no tstyles command
            # reached the bootstrap one. Nor did it ever mention the Terminal.app
            # profiles -NewWindow imported, whose background images it can take.
            #
            # Sandboxed as the Gallery context above: the data root through both
            # seams, the module path narrowed to TestDrive, -HomeDir, both
            # -ProfileTarget and Get-PowerShellProfileTarget pinned, and both
            # removers mocked to throw. Confirm-Action refuses unless a case says
            # otherwise, and every case that lets it through mocks the remover.
            BeforeAll {
                # The confirmation is everything above its last bullet; the steps
                # and the sign-off come after it.
                function Split-UninstallOutput([string]$Out) {
                    $at = $Out.IndexOf("Will NOT modify Windows Terminal's settings.json.")
                    $at | Should -BeGreaterOrEqual 0 -Because 'the confirmation must have been printed'
                    [pscustomobject]@{ Screen = $Out.Substring(0, $at); After = $Out.Substring($at) }
                }
                # The paths a text names as a second copy: the confirmation's
                # one-line bullet, or the sign-off's lead and the path under it.
                function Get-NamedSecondCopy([string]$Screen, [string]$SignOff) {
                    if ($PSBoundParameters.ContainsKey('Screen')) {
                        $pattern = '(?m)^  - Leave alone a second copy of TerminalStyles, installed another way: (.+?)\s*$'
                        $text = $Screen
                    } else {
                        $pattern = '(?m)a second copy of TerminalStyles, installed another way:\s*\r?\n  (.+?)\s*$'
                        $text = $SignOff
                    }
                    [regex]::Matches($text, $pattern) | ForEach-Object { $_.Groups[1].Value }
                }
                function Write-AppleTerminalRecord([string]$Owned, [string]$Copies) {
                    $utf8 = [System.Text.UTF8Encoding]::new($false)
                    [System.IO.File]::WriteAllText((Join-Path $script:data '.appleterminal-owned.json'), $Owned, $utf8)
                    [System.IO.File]::WriteAllText((Join-Path $script:data '.appleterminal-copies.json'), $Copies, $utf8)
                }
            }
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                # An apostrophe in the data root, so the bootstrap copy's remover
                # is checked for its quoting as well as its words.
                $script:data = Join-Path $script:h "it's data"
                New-Item -ItemType Directory -Path $script:data -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                $script:savedModuleRoot = $script:TStylesModuleRoot
                $script:kind = 'PSResourceGet'
                Mock Get-TerminalStylesInstallKind { $script:kind }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Get-OtherEngineModuleRoot { }
                Mock Confirm-Action { $false }
                Mock Uninstall-PSResource { throw 'Uninstall-PSResource reached without a plan' }
                Mock Uninstall-Module     { throw 'Uninstall-Module reached without a plan' }

                # A Gallery copy, alone on the module path.
                $script:mods = Join-Path $script:h 'Modules'
                $script:copy = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.9'
                New-Item -ItemType Directory -Path $script:copy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $script:copy 'TerminalStyles.psd1') -ModuleVersion '9.9.9'
                $script:savedModulePath = $env:PSModulePath
                $env:PSModulePath = $script:mods

                # Where a bootstrap install keeps its manifest. Each case that
                # wants a bootstrap copy writes it.
                $script:bootstrap = Join-Path $script:data 'TerminalStyles.psd1'
            }
            AfterEach {
                $env:PSModulePath = $script:savedModulePath
                $script:TStylesDataRoot = $script:savedData
                $script:TStylesModuleRoot = $script:savedModuleRoot
                Should -Invoke Uninstall-Module -Times 0 -Exactly
            }

            It 'a Gallery uninstall names the bootstrap copy it leaves, with the command that reaches it' {
                New-ModuleManifest -Path $script:bootstrap -ModuleVersion '9.9.1'
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                Test-Path -LiteralPath $script:copy | Should -BeFalse -Because 'the fixture needs the Gallery copy gone'
                [System.IO.File]::Exists($script:bootstrap) | Should -BeTrue -Because 'a copy installed another way is named, not removed'
                $parts.After | Should -Match '(?m)^(TerminalStyles uninstalled, EXCEPT|\.\.\.and) a second copy of TerminalStyles, installed another way:\s*$'
                @(Get-NamedSecondCopy -SignOff $parts.After) | Should -Be @($script:data)
                $escaped = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($script:bootstrap)
                $escaped | Should -Match "it''s data" -Because 'the fixture''s apostrophe must reach the remover'
                $parts.After | Should -Match ('(?m)^' + [regex]::Escape("To remove it, run: Import-Module '$escaped' -Force -DisableNameChecking; tstyles uninstall") + '\s*$')
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'does not say the module is gone while a second copy is left' {
                # A Gallery uninstall with a bootstrap copy beside it, a
                # half-written $PROFILE block importing that copy, a $PROFILE it
                # cannot read and a VS Code style it cannot take out. The advice
                # under each of those said the module was gone -- that the block
                # imports a module step 1 has just removed, that tstyles
                # shell-remove cannot run -- three lines under the command that
                # runs the bootstrap copy's tstyles. Only the hand-import line
                # asked whether a copy was left.
                New-ModuleManifest -Path $script:bootstrap -ModuleVersion '9.9.1'
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
                $escaped = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($script:bootstrap)
                $half = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
                [System.IO.File]::WriteAllText($half,
                    "# mine`n# ===== TerminalStyles BEGIN =====`nImport-Module '$escaped' -DisableNameChecking`n",
                    [System.Text.UTF8Encoding]::new($false))
                # A directory at the path: unreadable on every leg, with no chmod.
                $unread = Join-Path $script:h 'unread_profile.ps1'
                New-Item -ItemType Directory -Path $unread -Force | Out-Null
                $targets = @(
                    [pscustomobject]@{ ProfilePath = $half;   Label = 'PowerShell 7'; Labels = @('PowerShell 7') }
                    [pscustomobject]@{ ProfilePath = $unread; Label = 'PowerShell 7 (preview)'; Labels = @('PowerShell 7 (preview)') }
                )
                $script:settings = Join-Path $script:h 'settings.json'
                Mock Get-VSCodeUninstallTarget { [pscustomobject]@{ Variant = 'Code'; Path = $script:settings } }
                Mock Reset-StyleVSCodeConfig { @{ Variant = 'Code'; Status = 'failed'; Detail = 'locked' } }
                Mock Show-VSCodeResetResult { }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget $targets `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $after = (Split-UninstallOutput $out).After

                Test-Path -LiteralPath $script:copy | Should -BeFalse -Because 'the fixture needs the Gallery copy gone'
                @(Get-NamedSecondCopy -SignOff $after) | Should -Be @($script:data) -Because 'the fixture needs the bootstrap copy found'
                $after | Should -Match ('(?m)^' + [regex]::Escape("To remove it, run: Import-Module '$escaped' -Force -DisableNameChecking; tstyles uninstall") + '\s*$')
                $after | Should -Match ('(?m)^\.\.\.and the loader block in:\s*\r?\n  ' + [regex]::Escape($half) + '\s*\r?\n' +
                                       'Delete those blocks by hand\.\s*$')
                $after | Should -Match ('(?m)^  ' + [regex]::Escape($unread) + '\s*\r?\nCheck it by hand once it can be read\.\s*$')
                $after | Should -Match ('(?m)^\.\.\.and the style saved in:\s*\r?\n  ' + [regex]::Escape($script:settings) + '\s*$')
                $after | Should -Match '(?m)^if there is one -- restoring it also undoes your edits since\.\s*$'
                $out | Should -Not -Match 'module is\s+gone'
                $out | Should -Not -Match 'just removed'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
                $out | Should -Not -Match 'Open a new pwsh tab to confirm the loader is gone'
            }

            It 'the confirmation names the second copy it will leave alone' {
                New-ModuleManifest -Path $script:bootstrap -ModuleVersion '9.9.1'

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                # Only the bootstrap copy: the Gallery one is what step 1 removes.
                @(Get-NamedSecondCopy -Screen $parts.Screen) | Should -Be @($script:data)
                $out | Should -Match 'Cancelled'
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
            }

            It 'does not call another version of the Gallery install a second copy' {
                # Control. Update-PSResource installs side by side, and the Gallery
                # remover takes every version, so "leave alone" would be false.
                $older = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $older -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $older 'TerminalStyles.psd1') -ModuleVersion '9.9.8'
                $script:TStylesModuleRoot = $script:copy

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Match 'Cancelled'
                $out | Should -Not -Match 'second copy'
            }

            It 'a bootstrap uninstall names a Gallery copy on the module path' {
                $script:kind = 'Bootstrap'
                $script:TStylesModuleRoot = $script:data
                Mock Get-UninstallPlan { @{ Items = @(); Source = 'manifest' } }
                Mock Confirm-Action { $true }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                @(Get-NamedSecondCopy -Screen $parts.Screen) | Should -Be @($script:copy)
                @(Get-NamedSecondCopy -SignOff $parts.After) | Should -Be @($script:copy)
                $parts.After | Should -Match ('(?m)^' + [regex]::Escape('To remove it, run: Uninstall-PSResource -Name TerminalStyles') + '\s*$')
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
                Test-Path -LiteralPath $script:copy | Should -BeTrue -Because 'a copy installed another way is named, not removed'
            }

            It 'tells a second copy in the other engine''s folder to run that engine''s remover there' {
                # This engine's module path does not reach that folder, so its
                # remover run here would not find the copy.
                $otherMods = Join-Path $script:h 'OtherModules'
                $script:otherCopy = Join-Path (Join-Path $otherMods 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $script:otherCopy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $script:otherCopy 'TerminalStyles.psd1') -ModuleVersion '9.9.8'
                $script:otherMods = $otherMods
                Mock Get-OtherEngineModuleRoot {
                    [pscustomobject]@{ Path = $script:otherMods; Engine = 'Windows PowerShell 5.1'
                                       Remover = 'Uninstall-Module -Name TerminalStyles -AllVersions' }
                }
                $script:kind = 'Bootstrap'
                $script:TStylesModuleRoot = $script:data
                Mock Get-UninstallPlan { @{ Items = @(); Source = 'manifest' } }
                Mock Confirm-Action { $true }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $after = (Split-UninstallOutput $out).After

                @(Get-NamedSecondCopy -SignOff $after) | Should -Be @($script:copy, $script:otherCopy)
                $after | Should -Match ('(?m)^  ' + [regex]::Escape($script:otherCopy) + '\s*\r?\n' +
                                       [regex]::Escape("Windows PowerShell 5.1's own copy is out of this engine's reach. To remove it,") + '\s*\r?\n' +
                                       [regex]::Escape('run there: Uninstall-Module -Name TerminalStyles -AllVersions') + '\s*$')
                $after | Should -Match ('(?m)^  ' + [regex]::Escape($script:copy) + '\s*\r?\n' +
                                       [regex]::Escape('To remove it, run: Uninstall-PSResource -Name TerminalStyles') + '\s*$')
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
            }

            It 'a Homebrew uninstall looks for other copies too' {
                # Its own folder on the module path as well, so leaving it out is
                # something the search has to do.
                $brewMods = Join-Path $script:h 'BrewModules'
                $brew = Join-Path (Join-Path $brewMods 'TerminalStyles') '9.9.7'
                New-Item -ItemType Directory -Path $brew -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $brew 'TerminalStyles.psd1') -ModuleVersion '9.9.7'
                [System.IO.File]::WriteAllText((Join-Path $brew '.package-manager'), "homebrew`n")
                $env:PSModulePath = $script:mods + [System.IO.Path]::PathSeparator + $brewMods
                @(Get-InstalledModuleCopy) | Should -Contain $brew -Because 'its own folder must be a candidate'
                $script:kind = 'Homebrew'
                $script:TStylesModuleRoot = $brew
                Mock Confirm-Action { $true }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                @(Get-NamedSecondCopy -Screen $parts.Screen) | Should -Be @($script:copy)
                @(Get-NamedSecondCopy -SignOff $parts.After) | Should -Be @($script:copy)
                $parts.After | Should -Match ('(?m)^' + [regex]::Escape('To remove it, run: Uninstall-PSResource -Name TerminalStyles') + '\s*$')
                $parts.After | Should -Match ('(?m)^' + [regex]::Escape('To finish, run: brew uninstall terminalstyles') + '\s*$') `
                    -Because 'its own folder is still named, as the package manager''s to remove'
                Should -Invoke Uninstall-PSResource -Times 0 -Exactly
            }

            It 'does not call its own Scoop copy, reached by another path, a second copy' {
                # Scoop's modules folder is a junction to its app folder, so the
                # module path can spell this install's folder another way. A
                # package manager installs one copy: the marker says it is this one.
                $app = Join-Path $script:h 'scoop/apps/terminalstyles/current'
                New-Item -ItemType Directory -Path $app -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $app '.package-manager'), "scoop`n")
                $scoopMods = Join-Path $script:h 'ScoopModules'
                $linked = Join-Path $scoopMods 'TerminalStyles'
                New-Item -ItemType Directory -Path $linked -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $linked 'TerminalStyles.psd1') -ModuleVersion '9.9.6'
                [System.IO.File]::WriteAllText((Join-Path $linked '.package-manager'), "scoop`n")
                $env:PSModulePath = $script:mods + [System.IO.Path]::PathSeparator + $scoopMods
                @(Get-InstalledModuleCopy) | Should -Contain $linked -Because 'the other spelling must be a candidate'
                $script:kind = 'Scoop'
                $script:TStylesModuleRoot = $app

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                @(Get-NamedSecondCopy -Screen (Split-UninstallOutput $out).Screen) | Should -Be @($script:copy)
            }

            It 'names the bootstrap copy in the DELETE line under -DeleteData' {
                New-ModuleManifest -Path $script:bootstrap -ModuleVersion '9.9.1'

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -DeleteData -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                $delete = [regex]::Match($parts.Screen, '(?s)  - DELETE the entire .*?(?=\r?\n  - |\z)').Value
                $delete | Should -Not -BeNullOrEmpty -Because 'the DELETE bullet must be there to read'
                $delete | Should -Match ([regex]::Escape('and the bootstrap install of TerminalStyles in it (a second copy, installed another way)'))
                $parts.Screen | Should -Not -Match 'Leave alone a second copy' -Because '-DeleteData deletes it'
                $out | Should -Match 'Cancelled'
                [System.IO.File]::Exists($script:bootstrap) | Should -BeTrue -Because 'consent was refused'
            }

            It 'does not name a bootstrap copy -DeleteData has deleted' {
                # The second search, after step 4: the copy went with the folder.
                New-ModuleManifest -Path $script:bootstrap -ModuleVersion '9.9.1'
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                Test-Path -LiteralPath $script:data | Should -BeFalse -Because 'the fixture needs the wipe to have worked'
                $parts.After | Should -Not -Match 'second copy'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'a Scoop copy left after a Gallery uninstall is told to use scoop' {
                [System.IO.File]::WriteAllText((Join-Path $script:copy '.package-manager'), "scoop`n")
                Mock Uninstall-PSResource { }
                Mock Confirm-Action { $true }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                $parts.After | Should -Match 'NOT fully uninstalled'
                $parts.After | Should -Match ([regex]::Escape($script:copy))
                $parts.After | Should -Match ('(?m)^' + [regex]::Escape('To finish, run: scoop uninstall terminalstyles') + '\s*$')
                $parts.After | Should -Not -Match ([regex]::Escape('Uninstall-PSResource -Name TerminalStyles -- elevated'))
                $out | Should -Not -Match 'TerminalStyles uninstalled'
            }

            It 'gives each folder left its own remover, once for the folders that share one' {
                # Two Gallery versions and a Scoop copy, none removed: each remover
                # once, under the folders it is for.
                $older = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.8'
                New-Item -ItemType Directory -Path $older -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $older 'TerminalStyles.psd1') -ModuleVersion '9.9.8'
                $scoopMods = Join-Path $script:h 'ScoopModules'
                $scoop = Join-Path $scoopMods 'TerminalStyles'
                New-Item -ItemType Directory -Path $scoop -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $scoop 'TerminalStyles.psd1') -ModuleVersion '9.9.6'
                [System.IO.File]::WriteAllText((Join-Path $scoop '.package-manager'), "scoop`n")
                $env:PSModulePath = $script:mods + [System.IO.Path]::PathSeparator + $scoopMods
                Mock Uninstall-PSResource { }
                Mock Confirm-Action { $true }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $after = (Split-UninstallOutput $out).After

                ([regex]::Matches($after, [regex]::Escape('To finish, run Uninstall-PSResource -Name TerminalStyles -- elevated'))).Count |
                    Should -Be 1
                ([regex]::Matches($after, [regex]::Escape('To finish, run: scoop uninstall terminalstyles'))).Count |
                    Should -Be 1
                $after | Should -Match 'delete the folders by hand' -Because 'two Gallery folders share that remover'
                # Each folder above the advice for it, and below the advice before.
                # Every one found first: IndexOf answers -1 for a folder the
                # sign-off never named, which is less than any position.
                $gallery  = $after.IndexOf('To finish, run Uninstall-PSResource')
                $scoopAt  = $after.IndexOf('To finish, run: scoop')
                $olderAt  = $after.IndexOf("  $older")
                $copyAt   = $after.IndexOf("  $($script:copy)")
                $scoopRow = $after.IndexOf("  $scoop")
                foreach ($at in $gallery, $scoopAt, $olderAt, $copyAt, $scoopRow) {
                    $at | Should -BeGreaterOrEqual 0 -Because 'each folder and each remover must be in the sign-off'
                }
                $olderAt  | Should -BeLessThan $gallery
                $copyAt   | Should -BeLessThan $gallery
                $scoopRow | Should -BeGreaterThan $gallery
                $scoopRow | Should -BeLessThan $scoopAt
            }

            It 'lists the Terminal.app profiles -NewWindow imported, sorted, before and after' {
                Write-AppleTerminalRecord -Owned '{"eva":"h1","halo":"h2"}' -Copies '{"eva 2":"h3"}'

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $screen = (Split-UninstallOutput $out).Screen
                $screen | Should -Match '(?m)^  - Leave in Terminal\.app the profiles -NewWindow imported: eva, eva 2, halo\s*$'
                $screen | Should -Match ([regex]::Escape('(delete them in Terminal > Settings > Profiles if you no longer want them)'))
                $screen | Should -Match ([regex]::Escape('(their background images may go with this uninstall; they then show none)'))
                $screen | Should -Not -Match ([regex]::Escape('-DeleteData deletes their background images'))

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -DeleteData -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $screen = (Split-UninstallOutput $out).Screen
                $screen | Should -Match '(?m)^  - Leave in Terminal\.app the profiles -NewWindow imported: eva, eva 2, halo\s*$'
                $screen | Should -Match ([regex]::Escape('(-DeleteData deletes their background images; they then show none)'))
                $screen | Should -Not -Match 'may go with this uninstall'

                # The sign-off, from the records read before -DeleteData took them.
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -DeleteData -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                [System.IO.File]::Exists((Join-Path $script:data '.appleterminal-owned.json')) |
                    Should -BeFalse -Because 'the names must come from the read before the wipe'
                (Split-UninstallOutput $out).After |
                    Should -Match ('(?m)^(TerminalStyles uninstalled, EXCEPT|\.\.\.and) the Terminal\.app profiles -NewWindow imported, if they are still there:\s*\r?\n' +
                                   '  eva, eva 2, halo\s*\r?\n' +
                                   'Delete them in Terminal > Settings > Profiles if you no longer want them\.\s*$')
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'keeps each Terminal.app name''s case, sorted ordinally' {
                # Terminal.app tells "Eva" from "eva"; a hashtable's keys do not.
                Write-AppleTerminalRecord -Owned '{"eva":"h1"}' -Copies '{"Zed":"h2","Eva":"h3"}'

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -MatchExactly '(?m)^  - Leave in Terminal\.app the profiles -NewWindow imported: Eva, Zed, eva\s*$'
            }

            It 'says nothing about Terminal.app when there is no record' {
                Mock Confirm-Action { $true }
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @() `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                $out | Should -Not -Match 'Terminal\.app'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }
        }

        Context 'a line you added that imports TerminalStyles' {
            # Nothing looked for an `Import-Module TerminalStyles` outside our
            # markers, the line the Gallery instructions tell people to add. Once
            # the module is gone it is a red error in every new pwsh tab, and the
            # command signed off "Open a new pwsh tab to confirm the loader is
            # gone." over it.
            #
            # Sandboxed as the Gallery context above: the data root through both
            # seams, the module path narrowed to TestDrive, -HomeDir, both
            # $PROFILE seams pinned, and the Gallery remover removing only the
            # TestDrive copy.
            BeforeAll {
                function Split-UninstallOutput([string]$Out) {
                    $at = $Out.IndexOf("Will NOT modify Windows Terminal's settings.json.")
                    $at | Should -BeGreaterOrEqual 0 -Because 'the confirmation must have been printed'
                    [pscustomobject]@{ Screen = $Out.Substring(0, $at); After = $Out.Substring($at) }
                }
                # Our block, then a hand import on the line after its END.
                function New-ProfileWithHandImport([string]$Path) {
                    [System.IO.File]::WriteAllText($Path,
                        ("# mine`n# ===== TerminalStyles BEGIN =====`nImport-Module TerminalStyles -DisableNameChecking`n" +
                         "# ===== TerminalStyles END =====`nImport-Module TerminalStyles -DisableNameChecking`n"),
                        [System.Text.UTF8Encoding]::new($false))
                    [pscustomobject]@{ ProfilePath = $Path; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }
                }
            }
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:data = Join-Path $script:h 'data'
                New-Item -ItemType Directory -Path $script:data -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                Mock Get-TerminalStylesInstallKind { 'PSResourceGet' }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Get-OtherEngineModuleRoot { }
                Mock Confirm-Action { $true }
                Mock Uninstall-Module { throw 'Uninstall-Module reached without a plan' }

                $script:mods = Join-Path $script:h 'Modules'
                $script:copy = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.9'
                New-Item -ItemType Directory -Path $script:copy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $script:copy 'TerminalStyles.psd1') -ModuleVersion '9.9.9'
                $script:savedModulePath = $env:PSModulePath
                $env:PSModulePath = $script:mods
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
            }
            AfterEach {
                $env:PSModulePath = $script:savedModulePath
                $script:TStylesDataRoot = $script:savedData
                Should -Invoke Uninstall-Module -Times 0 -Exactly
            }

            It 'a hand import left after the module is gone gets the red-error warning, and no "loader is gone" line' {
                $prof = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
                $target = New-ProfileWithHandImport $prof

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                Test-Path -LiteralPath $script:copy | Should -BeFalse -Because 'the fixture needs the module gone'
                [System.IO.File]::ReadAllText($prof) | Should -Not -Match 'TerminalStyles BEGIN' -Because 'our block was stripped'
                $parts.Screen | Should -Match ([regex]::Escape("$prof, line 5: Import-Module TerminalStyles -DisableNameChecking"))
                # Line 2 now: the strip took the three lines above it.
                $parts.After | Should -Match ('(?m)^(TerminalStyles uninstalled, EXCEPT|\.\.\.and) a line you added that imports TerminalStyles:\s*\r?\n' +
                    '  ' + [regex]::Escape("$prof, line 2: Import-Module TerminalStyles -DisableNameChecking") + '\s*\r?\n' +
                    [regex]::Escape('Delete it by hand: the module is gone, so every new pwsh tab shows a red error until you do.') + '\s*$')
                $out | Should -Not -Match 'if you no longer want it'
                $out | Should -Not -Match 'Open a new pwsh tab to confirm the loader is gone'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
            }

            It 'with another copy still installed it only says to delete the line if you no longer want it' {
                # A bootstrap copy beside the Gallery one: the import may still
                # find a module, so no red error is promised.
                New-ModuleManifest -Path (Join-Path $script:data 'TerminalStyles.psd1') -ModuleVersion '9.9.1'
                $prof = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
                $target = New-ProfileWithHandImport $prof

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $after = (Split-UninstallOutput $out).After

                $after | Should -Match 'a second copy of TerminalStyles, installed another way' -Because 'the fixture needs the other copy found'
                $after | Should -Match ('(?m)^\.\.\.and a line you added that imports TerminalStyles:\s*\r?\n' +
                    '  ' + [regex]::Escape("$prof, line 2: Import-Module TerminalStyles -DisableNameChecking") + '\s*\r?\n' +
                    [regex]::Escape('Delete it by hand if you no longer want it.') + '\s*$')
                $out | Should -Not -Match 'every new pwsh tab shows a red error until you do'
                $out | Should -Not -Match 'Open a new pwsh tab to confirm the loader is gone'
            }

            It 'hands the strip only a $PROFILE that exists, and names an import in profile.ps1 at the end' {
                # A target from an engine whose $PROFILE was never created but
                # whose profile.ps1 holds the import. Step 3 is only observed:
                # it must not be handed the missing file.
                $dir = Join-Path $script:h 'config'
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $missing  = Join-Path $dir 'Microsoft.PowerShell_profile.ps1'
                $allHosts = Join-Path $dir 'profile.ps1'
                [System.IO.File]::WriteAllText($allHosts, "Import-Module TerminalStyles`n", [System.Text.UTF8Encoding]::new($false))
                $target = [pscustomobject]@{ ProfilePath = $missing; AllHostsPath = $allHosts; Exists = $false
                                             Label = 'PowerShell 7'; Labels = @('PowerShell 7') }
                Mock Remove-PowerShellProfileLoader { [pscustomobject]@{ Removed = 0; Problems = @(); Unreadable = @() } }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                Should -Invoke Remove-PowerShellProfileLoader -Times 1 -Exactly -ParameterFilter {
                    @($Target | Where-Object { $_ }).Count -eq 0
                }
                (Split-UninstallOutput $out).After |
                    Should -Match ('(?m)^  ' + [regex]::Escape("$allHosts, line 1: Import-Module TerminalStyles") + '\s*$')
                $out | Should -Not -Match 'Open a new pwsh tab to confirm the loader is gone'
                [System.IO.File]::Exists($missing) | Should -BeFalse
            }

            It 'a $PROFILE that held only our block still closes on the "loader is gone" line' {
                # Control: the guard must not swallow that line on the ordinary path.
                $prof = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
                [System.IO.File]::WriteAllText($prof,
                    "# mine`n# ===== TerminalStyles BEGIN =====`nImport-Module TerminalStyles -DisableNameChecking`n# ===== TerminalStyles END =====`n",
                    [System.Text.UTF8Encoding]::new($false))
                $target = [pscustomobject]@{ ProfilePath = $prof; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500

                [System.IO.File]::ReadAllText($prof) | Should -Not -Match 'TerminalStyles'
                $out | Should -Match '(?m)^TerminalStyles uninstalled\.\s*$'
                $out | Should -Match 'Open a new pwsh tab to confirm the loader is gone'
                $out | Should -Not -Match 'a line you added'
            }
        }

        Context 'a stray BEGIN left in a $PROFILE after its block comes out' {
            # A complete block with an orphan BEGIN beside it. The strip takes the
            # block, and the orphan and the import line under it stay -- a line
            # every new tab still runs, and one that fails once the module is
            # gone. The installer before this release appended a block below an
            # orphan BEGIN, so real profiles carry one above. Uninstall printed
            # "Removed loader from" for the file and closed on "TerminalStyles
            # uninstalled." and "Open a new pwsh tab to confirm the loader is
            # gone." over it.
            #
            # Sandboxed as the Gallery context above: the data root through both
            # seams, the module path narrowed to TestDrive, -HomeDir, both
            # $PROFILE seams pinned, and the Gallery remover removing only the
            # TestDrive copy.
            BeforeAll {
                function Split-UninstallOutput([string]$Out) {
                    $at = $Out.IndexOf("Will NOT modify Windows Terminal's settings.json.")
                    $at | Should -BeGreaterOrEqual 0 -Because 'the confirmation must have been printed'
                    [pscustomobject]@{ Screen = $Out.Substring(0, $at); After = $Out.Substring($at) }
                }
            }
            BeforeEach {
                $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:data = Join-Path $script:h 'data'
                New-Item -ItemType Directory -Path $script:data -Force | Out-Null
                $script:savedData = $script:TStylesDataRoot
                $script:TStylesDataRoot = $script:data
                Mock Get-TStylesDataRoot { $script:data }
                Mock Get-TerminalStylesInstallKind { 'PSResourceGet' }
                Mock Get-PowerShellProfileTarget { @() }
                Mock Get-OtherEngineModuleRoot { }
                Mock Confirm-Action { $true }
                Mock Uninstall-Module { throw 'Uninstall-Module reached without a plan' }

                $script:mods = Join-Path $script:h 'Modules'
                $script:copy = Join-Path (Join-Path $script:mods 'TerminalStyles') '9.9.9'
                New-Item -ItemType Directory -Path $script:copy -Force | Out-Null
                New-ModuleManifest -Path (Join-Path $script:copy 'TerminalStyles.psd1') -ModuleVersion '9.9.9'
                $script:savedModulePath = $env:PSModulePath
                $env:PSModulePath = $script:mods
                Mock Uninstall-PSResource { Remove-Item -LiteralPath $script:copy -Recurse -Force }
            }
            AfterEach {
                $env:PSModulePath = $script:savedModulePath
                $script:TStylesDataRoot = $script:savedData
                Should -Invoke Uninstall-Module -Times 0 -Exactly
            }

            It 'names the file as left, with the orphan BEGIN <Where> the block' -ForEach @(
                @{ Where = 'below' }
                @{ Where = 'above' }
            ) {
                $b = '# ===== TerminalStyles BEGIN ====='
                $e = '# ===== TerminalStyles END ====='
                $imp = 'Import-Module TerminalStyles -DisableNameChecking'
                $text = if ($Where -eq 'below') { "# mine`n$b`n$imp`n$e`n$b`n$imp`n" }
                        else                    { "# mine`n$b`n$imp`n$b`n$imp`n$e`n" }
                $prof = Join-Path $script:h 'Microsoft.PowerShell_profile.ps1'
                [System.IO.File]::WriteAllText($prof, $text, [System.Text.UTF8Encoding]::new($false))
                (Get-ProfileLoaderState -Path $prof).State | Should -Be 'block' -Because 'the fixture must hold a complete block'
                $target = [pscustomobject]@{ ProfilePath = $prof; Label = 'PowerShell 7'; Labels = @('PowerShell 7') }

                $out = Invoke-TerminalStylesUninstall -HomeDir $script:h -Yes -ProfileTarget @($target) `
                           -HasPSResourceGet:$true 6>&1 | Out-String -Width 500
                $parts = Split-UninstallOutput $out

                Test-Path -LiteralPath $script:copy | Should -BeFalse -Because 'the fixture needs the module gone'
                $left = [System.IO.File]::ReadAllText($prof)
                $left | Should -Be "# mine`n$b`n$imp`n" -Because 'the strip takes the complete block and only that'
                # Step 3's own line for it says what is left, not a clean removal.
                $parts.After | Should -Match ('(?m)^  ! removed a loader block from ' + [regex]::Escape($prof) +
                                              ', but a TerminalStyles BEGIN marker is still in it\.\s*$')
                $out | Should -Not -Match ('Removed loader from ' + [regex]::Escape($prof))
                $parts.After | Should -Match ('(?m)^TerminalStyles uninstalled, EXCEPT the loader block in:\s*\r?\n  ' +
                                              [regex]::Escape($prof) + '\s*$')
                $parts.After | Should -Match 'step 1 has just removed, so every new tab opens on a red error until you delete it\.'
                $out | Should -Not -Match '(?m)^TerminalStyles uninstalled\.\s*$'
                $out | Should -Not -Match 'Open a new pwsh tab to confirm the loader is gone'
            }
        }
    }
}
