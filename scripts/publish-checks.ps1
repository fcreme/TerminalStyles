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
