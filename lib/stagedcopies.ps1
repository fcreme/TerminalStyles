# stagedcopies.ps1 -- staged.json, the record of which release and style each
# group of staged copies came from, and the rule that says when it is stale.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
# See docs/superpowers/specs/2026-11-28-shell-staged-copies-design.md, section 1
# (the stamp) and section 2 (the refresh check).
#
# zsh and bash never load the module at startup: they run copies the module
# wrote into the data root (tstyles.sh, tstyles-cli.ps1, current-style.osc,
# current-prompt.sh), and PowerShell dot-sources current-style.ps1. Nothing said
# which release or style those copies were written from, so an update left them
# behind until the next apply. This file RECORDS and COMPARES; the refresh
# that acts on it is Invoke-StagedCopiesRefresh, near the end of this file.

function Get-StagedStampPath {
    Join-Path $script:TStylesDataRoot 'staged.json'
}

function Get-RunningModuleIdentity {
    # Which module is running, for the stamp and for the staleness rule.
    #
    # Version: from the loaded module, and from TerminalStyles.psd1 when there is
    # none. apply.ps1 dot-sources tstyles.ps1 OUTSIDE the module, where
    # $MyInvocation.MyCommand.Module is $null.
    #
    # Commit: a bootstrap install tracks main, so its version does not change
    # between releases but .installed-sha does. Read from disk on every call, not
    # cached at import: a pwsh tab that loaded the module before a bootstrap
    # update must report the same commit as a new tab. A bootstrap install's
    # module root IS the data root, which is why staged.json and .installed-sha
    # sit side by side. Every other install kind has no commit.
    $version = $null
    $loaded = $MyInvocation.MyCommand.Module
    if ($loaded -and $loaded.Version) { $version = [version]$loaded.Version }
    if (-not $version) {
        try {
            $psd1 = Join-Path $script:TStylesModuleRoot 'TerminalStyles.psd1'
            $version = [version](Import-PowerShellDataFile -LiteralPath $psd1).ModuleVersion
        } catch { $version = [version]'0.0.0' }
    }
    $commit = $null
    if ((Get-TerminalStylesInstallKind) -eq 'Bootstrap') {
        try {
            $shaPath = Join-Path $script:TStylesModuleRoot '.installed-sha'
            if (Test-Path -LiteralPath $shaPath) {
                $sha = ([System.IO.File]::ReadAllText($shaPath)).Trim()
                if ($sha) { $commit = $sha }
            }
        } catch { $commit = $null }
    }
    [pscustomobject]@{ Version = $version; Commit = $commit; Root = $script:TStylesModuleRoot }
}

function Read-StagedStamp {
    # The parsed stamp, or $null when there is none worth reading: missing,
    # empty, unparseable, or valid JSON that is not an object. Never throws; a
    # stamp from a newer release with extra members reads fine and the extras are
    # ignored.
    #
    # The text must open with `{`: pwsh 7 unrolls a one-element array, even from
    # -InputObject, so `[{"a":1}]` would otherwise parse to its element and read
    # as an object. Tested against
    # PSCustomObject, not [pscustomobject]: that is really PSObject, which a
    # string or an array that came through the pipeline also satisfies. Windows
    # PowerShell 5.1 turns `[]` into an empty array and a scalar into the scalar
    # itself, neither of which is an object here.
    try {
        $path = Get-StagedStampPath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
        $text = [System.IO.File]::ReadAllText($path)
        if ([string]::IsNullOrWhiteSpace($text)) { return $null }
        if ($text.TrimStart().Chars(0) -ne '{') { return $null }
        $parsed = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        if ($parsed -is [System.Management.Automation.PSCustomObject]) { return $parsed }
        return $null
    } catch {
        return $null
    }
}

function Get-StagedGroupFingerprint {
    # The SHA-256, in lowercase hex, of the copy a style group of the stamp
    # describes, as that copy is on disk now: current-style.osc for shell,
    # current-style.ps1 for pwsh. $null when the file is absent or cannot be
    # read; it never throws. The one place that maps a group to its file, so what
    # Update-StagedStamp recorded and what the refresh compares cannot differ.
    #
    # Why it exists: a release that does not stamp (0.10.0 and older) still
    # stages. A tab holding one that applies another style moves the record and
    # the copies and leaves the stamp naming the style before, and the next
    # upgrade's refresh put THAT style back.
    #
    # .NET's SHA256 rather than Get-FileHash, which Windows PowerShell 5.1 ships
    # as a script function in a module that pwsh 7's PSModulePath, inherited by a
    # 5.1 child, can stop from loading.
    param([Parameter(Mandatory)][ValidateSet('shell', 'pwsh')][string]$Group)
    try {
        $path = if ($Group -eq 'shell') { Get-ShellOscPath } else { $script:TStylesCurrent }
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash([System.IO.File]::ReadAllBytes($path)) } finally { $sha.Dispose() }
        return [System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
    } catch {
        return $null
    }
}

function Update-StagedStamp {
    # Read-modify-write staged.json for one group of copies. No output; it never
    # throws, because a stamp that cannot be written must not fail an apply (the
    # next refresh check then sees stale copies and retries).
    #
    #   module -- { version, commit, root } from -Identity, or from the running
    #             module when -Identity is not bound. A BOUND -Identity $null
    #             removes the member: that is how a caller says "unknown".
    #             While $script:TStylesStagedRefreshFailed is set, a call with no
    #             bound -Identity leaves the member as it is (every group, since
    #             shell and pwsh refresh it too): a refresh failed this session,
    #             and stamping the running release now would stop the next
    #             command retrying the copies it could not write.
    #   shell, pwsh -- { style, keepPrompt, sha256 }, and ALSO refresh module from
    #             the running identity. An explicit apply stages from the running
    #             module, so it stamps that module's version (spec section 2).
    #             sha256 is the copy's own fingerprint, read here from the file
    #             the caller has just written (Get-StagedGroupFingerprint).
    #
    # Each group records only its own inputs, so a failed staging simply does not
    # call this and its member stays as it was.
    param(
        [Parameter(Mandatory)][ValidateSet('module', 'shell', 'pwsh')][string]$Group,
        [string]$StyleName,
        [switch]$KeepPrompt,
        [AllowNull()][psobject]$Identity
    )
    try {
        $stamp = [ordered]@{}
        $existing = Read-StagedStamp
        if ($existing) {
            foreach ($p in $existing.PSObject.Properties) { $stamp[$p.Name] = $p.Value }
        }

        $identityBound = $PSBoundParameters.ContainsKey('Identity')
        $leaveModule = $script:TStylesStagedRefreshFailed -and -not $identityBound
        if ($Group -eq 'module' -and $leaveModule) { return }

        $moduleIdentity = $null
        if ($Group -eq 'module' -and $identityBound) {
            $moduleIdentity = $Identity
        } else {
            $moduleIdentity = Get-RunningModuleIdentity
        }
        if ($Group -ne 'module') {
            $stamp[$Group] = [ordered]@{
                style      = $StyleName
                keepPrompt = [bool]$KeepPrompt
                sha256     = Get-StagedGroupFingerprint -Group $Group
            }
        }
        if ($leaveModule) {
            # keep whatever module member the stamp already has
        } elseif ($moduleIdentity) {
            $stamp['module'] = [ordered]@{
                version = [string]$moduleIdentity.Version
                commit  = $moduleIdentity.Commit
                root    = $moduleIdentity.Root
            }
        } else {
            $stamp.Remove('module')
        }

        $json = ([pscustomobject]$stamp) | ConvertTo-Json -Depth 5
        [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
        [System.IO.File]::WriteAllText((Get-StagedStampPath), $json, [System.Text.UTF8Encoding]::new($false))
    } catch { }
}

function Test-StagedCopiesStale {
    # Whether the staged copies are older than the running module (spec section
    # 2). Pure: no disk, no process.
    #
    # Newer wins. A running version LOWER than the stamp's never refreshes -- a
    # pwsh tab still holding the old module after an update installed the new
    # one beside it would otherwise flip the copies back and forth on every
    # command. The stamp's root is deliberately not read: pwsh 7 and 5.1 each
    # have their own root, and the same version from two roots is not a change.
    param(
        [AllowNull()][psobject]$Stamp,
        [Parameter(Mandatory)][psobject]$Identity,
        [Parameter(Mandatory)][bool]$AnyCopyExists
    )
    if (-not $Stamp) { return $AnyCopyExists }
    $module = $Stamp.PSObject.Properties['module']
    if (-not $module -or -not $module.Value) { return $true }
    $versionProp = $module.Value.PSObject.Properties['version']
    $stamped = $null
    if (-not $versionProp -or $versionProp.Value -isnot [string] -or
        -not [version]::TryParse($versionProp.Value, [ref]$stamped)) { return $true }
    if ($Identity.Version -gt $stamped) { return $true }
    if ($Identity.Version -eq $stamped -and $Identity.Commit) {
        $commitProp = $module.Value.PSObject.Properties['commit']
        $stampedCommit = if ($commitProp) { $commitProp.Value } else { $null }
        if ($Identity.Commit -cne $stampedCommit) { return $true }
    }
    return $false
}

function Test-ModuleRootIsCheckout {
    # A source checkout (or a worktree, where .git is a file) never refreshes:
    # its copies belong to whoever is developing, and a test run must not rewrite
    # the real data folder. One function so tests can mock it to reach the rest.
    [bool](Test-Path -LiteralPath (Join-Path $script:TStylesModuleRoot '.git'))
}

function Get-StagedGroupInput {
    # The style and keepPrompt a stamp group recorded: @{ Present; Style;
    # KeepPrompt }. Present is $false when the stamp has no such group, or the
    # member is not an object (a hand edit); the caller then takes the style from
    # the record. Style stays $null when the group holds no string style.
    #
    # A bound -Fingerprint is the copy's own (Get-StagedGroupFingerprint), and the
    # group is then Present only while it recorded the same one: a copy it does
    # not describe was staged by something that does not stamp. Unknown on either
    # side ($null, no sha256) is not a match. Unbound, the copy is not asked
    # about, which is what shell-init's restore needs: shell-remove has deleted it.
    param(
        [AllowNull()][psobject]$Stamp,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][AllowEmptyString()][string]$Fingerprint
    )
    $result = @{ Present = $false; Style = $null; KeepPrompt = $false }
    $member = if ($Stamp) { $Stamp.PSObject.Properties[$Name] } else { $null }
    if (-not $member -or $member.Value -isnot [System.Management.Automation.PSCustomObject]) { return $result }
    if ($PSBoundParameters.ContainsKey('Fingerprint')) {
        $shaProp = $member.Value.PSObject.Properties['sha256']
        if (-not $Fingerprint -or -not $shaProp -or $shaProp.Value -isnot [string] -or
            $shaProp.Value -cne $Fingerprint) { return $result }
    }
    $result.Present = $true
    $styleProp = $member.Value.PSObject.Properties['style']
    if ($styleProp -and $styleProp.Value -is [string]) { $result.Style = $styleProp.Value }
    $keepProp = $member.Value.PSObject.Properties['keepPrompt']
    if ($keepProp -and $keepProp.Value -eq $true) { $result.KeepPrompt = $true }
    $result
}

function Restore-ShellStyleStateFromRecord {
    # Spec section 3. `tstyles shell-remove` deletes current-style.osc and
    # current-prompt.sh (Clear-ShellStyleState) but leaves the record of the
    # applied style, so shell-init re-registered the loader over nothing. Stage
    # the recorded style again. Returns the style name, or $null when there was
    # nothing to do or it failed (a failure prints Show-ShellStagingFailure).
    #
    # The RECORD decides, not the stamp: reset and deleting the active style
    # clear the record and leave the stamp, and neither may bring a style back.
    # Nothing is done when current-style.osc exists (the copies are there), when
    # there is no record, or when the style no longer resolves or parses.
    #
    # Kept prompt: the stamp's shell group when it names the recorded style (no
    # fingerprint asked for: the copy it described is the one that was deleted);
    # otherwise whether current-style.ps1 exists, which every apply that keeps the
    # prompt removes. Runtime is skipped: shell-init has just synced it.
    $record = Get-CurrentStyleRecord
    if (-not $record) { return $null }
    if (Test-Path -LiteralPath (Get-ShellOscPath)) { return $null }
    $name = [string]$record.name
    $dir = Get-StyleDir -StyleName $name
    if (-not $dir) { return $null }
    if (Get-StyleUnreadableFile -StyleDir $dir) { return $null }

    $group = Get-StagedGroupInput -Stamp (Read-StagedStamp) -Name 'shell'
    $keep = if ($group.Present -and $group.Style -ceq $name) {
        $group.KeepPrompt
    } else {
        -not (Test-Path -LiteralPath $script:TStylesCurrent)
    }
    $scheme = Read-StyleJson -StyleDir $dir -FileName 'scheme.json'
    $status = Set-ShellStyleState -StyleName $name -StyleDir $dir -Scheme $scheme -KeepPrompt:$keep -SkipRuntime
    if ($status -ne 'ok') {
        Show-ShellStagingFailure -Status $status -Restore
        return $null
    }
    return $name
}

function Invoke-StagedCopiesRefresh {
    <#
    .SYNOPSIS
    Bring the staged copies that already exist up to the running module.

    .DESCRIPTION
    Spec section 2. Runs at the top of Invoke-TerminalStyle. Returns 'skipped'
    (a source checkout), 'current' (nothing stale), 'refreshed' or 'failed'.
    Silent on success; a failure prints Show-ShellStagingFailure once.

    It rewrites copies, it never creates one and never deletes one. Sync-ShellRuntime
    runs only when tstyles.sh exists (Set-ShellStyleState gets -SkipRuntime). A
    group whose staging function would remove its copy -- a kept prompt, a style
    that ships no prompt.sh or profile.ps1 -- is left as it is.

    The stamp is read once, at the start: the staging functions rewrite it as
    they go. So is the fingerprint of each group's copy, before a step rewrites
    that copy. A group the stamp does not have, or whose fingerprint is not the
    copy's own (a release that does not stamp staged it since), takes its style
    from the record (current-style.json), which every release writes. A style
    that is gone or unreadable is not a failure; that group stays as it is.

    Nothing here may throw: the zsh shim runs under $ErrorActionPreference =
    'Stop', so a throw would take every tstyles command with it. Each of the
    three writing steps has its own guard, so a throw in one counts as that
    step's failure and the steps after it still run; the first failing step's
    reason is the one the single notice prints. The rc check only reports, so a
    throw there is swallowed: the copies were written and the release is stamped.
    On a failure the module member is put back to what it was, and
    $script:TStylesStagedRefreshFailed makes the apply that may follow in the same
    command leave it there, so the next command retries.

    Seams are forwarded to Get-ShellRcRemovalCandidate by what was bound.
    #>
    [CmdletBinding()]
    param([string]$HomeDir, [string]$ZDotDir)

    if (Test-ModuleRootIsCheckout) { return 'skipped' }
    $script:TStylesStagedRefreshFailed = $false

    # Steps after a failed one still run, and one notice names the first reason.
    $outcome = @{ Failed = $false; Reason = $null }
    $fail = {
        param($Reason)
        $outcome.Failed = $true
        if (-not $outcome.Reason) { $outcome.Reason = $Reason }
    }
    $previousModule = $null
    # The tail for a failed refresh. A scriptblock because the stamp read can fail
    # before any step has run, and that path ends the same way.
    $finishFailed = {
        $script:TStylesStagedRefreshFailed = $true
        Update-StagedStamp -Group module -Identity $previousModule
        $script:TStylesShellStagingError = if ($outcome.Reason) { $outcome.Reason } else { 'the copies could not be rewritten' }
        Show-ShellStagingFailure -Status 'failed' -Refresh
        'failed'
    }
    try {
        $stamp = Read-StagedStamp
        $identity = Get-RunningModuleIdentity

        $runtimePath = Get-ShellRuntimePath
        $shimPath = Get-ShellCliPath
        $oscPath = Get-ShellOscPath
        $promptPath = Get-ShellPromptPath
        $psPath = $script:TStylesCurrent
        $any = $false
        foreach ($p in @($runtimePath, $shimPath, $oscPath, $promptPath, $psPath)) {
            if (Test-Path -LiteralPath $p) { $any = $true; break }
        }
        if (-not (Test-StagedCopiesStale -Stamp $stamp -Identity $identity -AnyCopyExists $any)) {
            return 'current'
        }

        # What to put back if a step fails. $null removes the member.
        $moduleMember = if ($stamp) { $stamp.PSObject.Properties['module'] } else { $null }
        if ($moduleMember -and $moduleMember.Value -is [System.Management.Automation.PSCustomObject]) {
            $mv = $moduleMember.Value
            $previousModule = [pscustomobject]@{
                Version = $mv.PSObject.Properties['version'].Value
                Commit  = $mv.PSObject.Properties['commit'].Value
                Root    = $mv.PSObject.Properties['root'].Value
            }
        }

        $record = Get-CurrentStyleRecord
        # Asked of the copies as they are now: steps 2 and 3 rewrite them.
        $shellGroup = Get-StagedGroupInput -Stamp $stamp -Name 'shell' -Fingerprint (Get-StagedGroupFingerprint -Group shell)
        $pwshGroup = Get-StagedGroupInput -Stamp $stamp -Name 'pwsh' -Fingerprint (Get-StagedGroupFingerprint -Group pwsh)
        # A directory only for a style that resolves and parses; $null leaves the
        # group's copies as they are.
        $resolve = {
            param($Name)
            if ([string]::IsNullOrEmpty($Name)) { return $null }
            $dir = Get-StyleDir -StyleName $Name
            if (-not $dir) { return $null }
            if (Get-StyleUnreadableFile -StyleDir $dir) { return $null }
            $dir
        }
    } catch {
        & $fail $_.Exception.Message
    }
    if ($outcome.Failed) { return (& $finishFailed) }

    # 1. The runtime and the shim, together.
    try {
        if (Test-Path -LiteralPath $runtimePath) {
            $status = Sync-ShellRuntime
            if ($status -eq 'nosource') {
                & $fail 'shell/tstyles.sh is missing from the module'
            } elseif ($status -ne 'ok') {
                & $fail $script:TStylesShellStagingError
            }
        }
    } catch { & $fail $_.Exception.Message }

    # 2. The shell group.
    try {
        if (Test-Path -LiteralPath $oscPath) {
            $style = $shellGroup.Style
            $keep = $shellGroup.KeepPrompt
            if (-not $shellGroup.Present -and $record) { $style = [string]$record.name }
            if (-not (Test-Path -LiteralPath $promptPath)) { $keep = $true }
            $dir = & $resolve $style
            if ($dir) {
                # Set-ShellStyleState deletes an existing prompt copy under
                # -KeepPrompt or for a style with no prompt.sh. Not here.
                $wouldDelete = (Test-Path -LiteralPath $promptPath) -and
                    ($keep -or -not (Test-Path -LiteralPath (Join-Path $dir 'prompt.sh')))
                if (-not $wouldDelete) {
                    $scheme = Read-StyleJson -StyleDir $dir -FileName 'scheme.json'
                    $status = Set-ShellStyleState -StyleName $style -StyleDir $dir -Scheme $scheme -KeepPrompt:$keep -SkipRuntime
                    if ($status -ne 'ok') { & $fail $script:TStylesShellStagingError }
                }
            }
        }
    } catch { & $fail $_.Exception.Message }

    # 3. The PowerShell group.
    try {
        if (Test-Path -LiteralPath $psPath) {
            $style = $pwshGroup.Style
            if (-not $pwshGroup.Present -and $record -and $record.PSObject.Properties['terminal'] -and
                $record.terminal -ne 'WindowsTerminal') {
                # Off Windows Terminal every apply writes the record and both
                # prompt copies together; on it the record can name a style
                # applied to a non-PowerShell profile.
                $style = [string]$record.name
            }
            $dir = & $resolve $style
            # Set-CurrentStylePrompt removes current-style.ps1 under -KeepPrompt
            # or for a style with no profile.ps1. Not here.
            if ($dir -and -not $pwshGroup.KeepPrompt -and (Test-Path -LiteralPath (Join-Path $dir 'profile.ps1'))) {
                $result = Set-CurrentStylePrompt -StyleDir $dir
                # Reason is a fragment meant to follow the file name.
                if ($result.Status -eq 'failed') { & $fail ('current-style.ps1 ' + $result.Reason) }
            }
        }
    } catch { & $fail $_.Exception.Message }

    # 4. Loader blocks written with Windows line endings. Report only: the
    # refresh can fire on `tstyles list`, and nothing writes an rc file the
    # user did not ask to have written. A throw here is swallowed -- the copies
    # are written, so it must not roll the stamp back or print the staging notice.
    try {
        $seams = @{}
        if ($PSBoundParameters.ContainsKey('HomeDir')) { $seams.HomeDir = $HomeDir }
        if ($PSBoundParameters.ContainsKey('ZDotDir')) { $seams.ZDotDir = $ZDotDir }
        $rcPaths = @(Get-ShellRcRemovalCandidate @seams | ForEach-Object { $_.Path } | Select-Object -Unique)
        if ($rcPaths.Count -gt 0) {
            foreach ($crPath in @(Find-ShellLoaderBlockWithCR -Path $rcPaths)) {
                Write-Host ("  {0} has a TerminalStyles block with Windows line endings, which zsh and bash cannot read; run ``tstyles shell-init`` to rewrite it." -f $crPath) -ForegroundColor Yellow
            }
        }
    } catch { }

    if ($outcome.Failed) { return (& $finishFailed) }
    Update-StagedStamp -Group module
    return 'refreshed'
}

function Show-StagedRefreshRecord {
    # Print what Invoke-StagedCopiesRefresh said, before the command it ran in
    # front of. $Record is its Write-Host lines, captured with 6>&1.
    #
    # On stderr when stdout is redirected. zsh and bash run tstyles as a child
    # pwsh, where Write-Host goes to stdout, so `x=$(tstyles current)` captured
    # these lines ahead of the name `current` prints alone -- and a refresh that
    # fails says so on every command, so `[ -n "$(tstyles current)" ]` was true
    # with no style on. Not dropped, as the update notice is there: a copy that
    # cannot be written is a fault, and stderr is where a captured command
    # reports one.
    param(
        [AllowEmptyCollection()][AllowNull()][object[]]$Record,
        # A parameter for the reason Show-UpdateNoticeIfAvailable has the same
        # one: the .NET static cannot be mocked, and every CI leg runs redirected.
        [bool]$OutputRedirected = [Console]::IsOutputRedirected
    )
    if (-not $OutputRedirected) { Write-HostRecord -Record $Record; return }
    # A closed stderr must not take the command with it.
    try {
        foreach ($r in @($Record)) {
            if ($r -is [System.Management.Automation.InformationRecord]) { [Console]::Error.WriteLine("$($r.MessageData)") }
        }
    } catch { }
}
