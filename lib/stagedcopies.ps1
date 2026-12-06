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
# behind until the next apply. This file only RECORDS and COMPARES; the refresh
# that acts on it lives with Invoke-TerminalStyle.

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

function Update-StagedStamp {
    # Read-modify-write staged.json for one group of copies. No output; it never
    # throws, because a stamp that cannot be written must not fail an apply (the
    # next refresh check then sees stale copies and retries).
    #
    #   module -- { version, commit, root } from -Identity, or from the running
    #             module when -Identity is not bound. A BOUND -Identity $null
    #             removes the member: that is how a caller says "unknown".
    #   shell, pwsh -- { style, keepPrompt }, and ALSO refresh module from the
    #             running identity. An explicit apply stages from the running
    #             module, so it stamps that module's version (spec section 2).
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

        $moduleIdentity = $null
        if ($Group -eq 'module' -and $PSBoundParameters.ContainsKey('Identity')) {
            $moduleIdentity = $Identity
        } else {
            $moduleIdentity = Get-RunningModuleIdentity
        }
        if ($Group -ne 'module') {
            $stamp[$Group] = [ordered]@{ style = $StyleName; keepPrompt = [bool]$KeepPrompt }
        }
        if ($moduleIdentity) {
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
