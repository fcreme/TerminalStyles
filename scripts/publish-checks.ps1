# scripts/publish-checks.ps1
#
# Checks for scripts/publish.ps1, kept apart from it so tests can call them
# without running a publish.
#
# Dot-sourced by publish.ps1 and by tests/Publish-Checks.Tests.ps1. Dot-sourcing
# only defines functions.

function Test-PublishConsole {
    # Inlined rather than calling the module's Test-InteractiveConsole: this is
    # a standalone maintainer script that deliberately does not load
    # TerminalStyles (it stages and publishes the module, so importing the
    # thing under test would be circular). Keep the expression identical to
    # Test-InteractiveConsole in tstyles.ps1.
    [OutputType([bool])]
    param()
    return [bool]([Environment]::UserInteractive -and
                  -not [Console]::IsInputRedirected -and
                  -not [Console]::IsOutputRedirected)
}

function Get-PublishTreeChange {
    # Every path under -Path whose working tree differs from HEAD: edited,
    # added to the index and never committed, deleted, or untracked and not
    # ignored. publish.ps1 copies bytes from disk, so any of these would ship
    # under a commit that does not hold them.
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string[]]$Path
    )

    # stderr to $null and judge by exit code: on Windows PowerShell 5.1 stderr
    # text from a native command is a terminating error under 'Stop'.
    # --no-optional-locks keeps a status read from rewriting the index.
    $lines = @(& git -C $RepoRoot --no-optional-locks status --porcelain -- @Path 2>$null)
    if ($LASTEXITCODE -ne 0) {
        throw "git status failed in $RepoRoot."
    }

    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $lines) {
        if ($line -and $line.Length -gt 3) { $list.Add($line.Substring(3)) }
    }
    # No unary comma, unlike Get-PublishStagePlan: callers wrap the call in @(),
    # and a comma-wrapped array comes out of @() as ONE element holding the
    # array (an empty result would count as 1, and a clean tree as changed).
    return $list.ToArray()
}

function Get-ReleaseNotesProblem {
    # $null when the release notes open with 'v<Version>:', otherwise one
    # sentence saying what is wrong. The Gallery shows the notes on the version's
    # page and `tstyles update` shows them to everyone who updates; neither can
    # be changed after the upload.
    [OutputType([string])]
    param(
        [string]$Notes,
        [Parameter(Mandatory)][string]$Version
    )

    $opening = "opening with 'v${Version}: '"
    if ([string]::IsNullOrWhiteSpace($Notes)) {
        return "TerminalStyles.psd1 has no ReleaseNotes. Write the notes for $Version, $opening."
    }
    if ($Notes -match ('^v' + [regex]::Escape($Version) + ':')) { return $null }

    $other = [regex]::Match($Notes, '^v(\d+(?:\.\d+)+):')
    if ($other.Success) {
        return "The ReleaseNotes in TerminalStyles.psd1 are for $($other.Groups[1].Value), not $Version. Write the notes for $Version, $opening."
    }
    return "The ReleaseNotes in TerminalStyles.psd1 do not open with 'v${Version}:'. Open them with 'v${Version}: ', so nobody can mistake them for another version's."
}

function Resolve-PublishApiKey {
    [OutputType([string])]
    param([string]$ApiKey)

    if (-not $ApiKey) {
        # Refuse before prompting when there is no console. Read-Host
        # -AsSecureString at EOF is worse than the plain form: it does not return an
        # empty SecureString and it does not raise a catchable error -- it stops the
        # pipeline abruptly, so a trap never fires, a try/catch never catches, and
        # the script simply ends. Publishing from CI or any wrapper with stdin
        # detached therefore looked like a silent success: no key, no publish, no
        # error, exit as if done.
        if (-not (Test-PublishConsole)) {
            throw "No console to prompt for the PSGallery API key. Pass -ApiKey explicitly when running non-interactively."
        }
        $secure = Read-Host "PSGallery API key (input hidden)" -AsSecureString
        # NetworkCredential, not PtrToStringAuto(SecureStringToBSTR(...)): outside
        # Windows the latter reads the UTF-16 string as UTF-8 and stops at the
        # first zero byte, so a 46-character key came back as its first character.
        $ApiKey = [System.Net.NetworkCredential]::new('', $secure).Password
        if (-not $ApiKey) { throw "No API key provided." }
    }

    if ($ApiKey.Length -lt 20) {
        $n = $ApiKey.Length
        $word = if ($n -eq 1) { 'character' } else { 'characters' }
        throw "That API key is $n $word long, far shorter than a PowerShell Gallery API key, so it was probably cut short. Nothing was published."
    }
    return $ApiKey
}
