# scripts/publish.ps1
#
# Stages the TerminalStyles module from the repo + publishes to PSGallery.
# Run from any pwsh; prompts for the API key (input hidden, never written
# to history or env). See docs/RELEASING.md for the full release procedure.

[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ApiKey,                       # optional; prompts if not supplied and not -WhatIf
    [string]$Repository = 'PSGallery'
)
$ErrorActionPreference = 'Stop'

# --- 1. Stage the allowlist into out/TerminalStyles/ ---
$repoRoot  = Split-Path $PSScriptRoot -Parent
$stageRoot = Join-Path $repoRoot 'out\TerminalStyles'

if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force -WhatIf:$false
}

# Allowlist: every item here must exist in the repo root (relative path) AND be
# tracked by git -- the plan below resolves each entry through `git ls-files`, so
# gitignored runtime cache inside an allowlisted directory (styles/*/background.*,
# .no-background markers) never reaches the package.
# Excluded by definition: docs/, tests/, .github/, install.ps1, .git/,
# .gitignore, out/ itself, any runtime state files.
$allowlist = @(
    'TerminalStyles.psd1',
    'TerminalStyles.psm1',
    'tstyles.ps1',
    'terminals.ps1',                       # dot-sourced by tstyles.ps1 -- import fails without it
    'lib',                                 # the rest of the library, also dot-sourced; a
                                           # directory entry so a new lib file needs no
                                           # registration here and cannot be forgotten
    'apply.ps1',
    'README.md',
    'LICENSE',
    'fonts.json',
    'styles',                              # whole tree, every theme + their shell prompts
    'shell'                                # zsh/bash runtime + the Terminal.app profile helper
    # NOTE: scripts/ is deliberately NOT shipped. capture-screenshots.ps1 used to
    # be, as "useful for theme authors" -- but it requires $env:WT_SESSION, the
    # bootstrap layout at %LOCALAPPDATA%\TerminalStyles, and a repo checkout to
    # write docs/screenshots into. A PSGallery user has none of those, so it
    # could only ever fail for the people receiving it. Theme authors work from
    # a clone, which is what README and CONTRIBUTING both tell them to do.
)

. (Join-Path $PSScriptRoot 'Get-PublishStagePlan.ps1')
. (Join-Path $PSScriptRoot 'publish-checks.ps1')

# The package's file list comes from git, but its bytes are read from disk, and
# every check below reads the same working tree. A file that differs from HEAD
# would ship under a version that can never be republished, and the tag cut
# afterwards would name a commit that does not hold it. Refuse before staging,
# dry run included. The previous stage is already gone, so a refused run leaves
# nothing for the GitHub release to zip.
$checkedPaths = @($allowlist) + @('CHANGELOG.md', 'scripts/publish.ps1',
                                  'scripts/Get-PublishStagePlan.ps1', 'scripts/publish-checks.ps1')
$changed = @(Get-PublishTreeChange -RepoRoot $repoRoot -Path $checkedPaths)
if ($changed.Count -gt 0) {
    throw ("These files differ from the commit, and the publish would read them as they are on disk: " +
           ($changed -join ', ') + ". Commit them, or set them aside, then run this again. Nothing was staged or published.")
}

$commit = Get-PublishCommit -RepoRoot $repoRoot

$psd = Import-PowerShellDataFile -LiteralPath (Join-Path $repoRoot 'TerminalStyles.psd1')
$version = [string]$psd.ModuleVersion

$notesProblem = Get-ReleaseNotesProblem -Notes ([string]$psd.PrivateData.PSData.ReleaseNotes) -Version $version
if ($notesProblem) {
    throw ("$notesProblem The Gallery shows these notes on the version's page, tstyles update shows them to " +
           "everyone who updates, and neither can be changed after the upload. Nothing was staged or published.")
}

# --- 2a. The release must describe the tree it is shipping ---
#
# Entries under [Unreleased] are normal BETWEEN releases -- that is what the
# section is for. At publish time they are not: they mean the working tree
# carries changes the version's release notes do not mention, and PSGallery
# versions are immutable, so the mismatch is permanent.
#
# This happened twice in one day. 0.8.18's heading was cut and then five more
# commits landed under [Unreleased]; publishing at that moment would have
# shipped those five as "0.8.18" with notes describing only half of it. Both
# times it was caught by reading the file, once minutes before an upload.
$changelogPath = Join-Path $repoRoot 'CHANGELOG.md'
if (Test-Path -LiteralPath $changelogPath) {
    $log = Get-Content -LiteralPath $changelogPath -Raw
    $unrel = [regex]::Match($log, '(?ms)^## \[Unreleased\]\s*(.*?)(?=^## \[)')
    if ($unrel.Success) {
        $pending = @([regex]::Matches($unrel.Groups[1].Value, '(?m)^- '))
        if ($pending.Count -gt 0) {
            throw ("CHANGELOG.md still has $($pending.Count) entr$(if($pending.Count -eq 1){'y'}else{'ies'}) under " +
                   "[Unreleased]. Publishing now would ship them as $version with release notes " +
                   "that do not mention them, and that cannot be corrected afterwards. Fold them into the " +
                   "$version section (or cut a new version) first. Nothing was staged or published.")
        }
    }
}

New-Item -ItemType Directory -Path $stageRoot -Force -WhatIf:$false | Out-Null
$plan = Get-PublishStagePlan -RepoRoot $repoRoot -Allowlist $allowlist

foreach ($relPath in $plan) {
    # $relPath is forward-slashed and repo-relative; preserve that structure
    # (e.g. scripts/capture-screenshots.ps1 lands under scripts\ in the stage dir).
    $src  = Join-Path $repoRoot $relPath
    $dest = Join-Path $stageRoot $relPath
    $destDir = Split-Path -Parent $dest
    if ($destDir -and -not (Test-Path -LiteralPath $destDir)) {
        New-Item -ItemType Directory -Path $destDir -Force -WhatIf:$false | Out-Null
    }
    Copy-Item -LiteralPath $src -Destination $dest -Force -WhatIf:$false
}

# --- 2. Sanity-check the staged manifest BEFORE asking for the key ---
# Better to fail here than have PSGallery reject after upload. This also
# lets -WhatIf runs (which never prompt for a key) catch manifest issues.
$manifest = Test-ModuleManifest (Join-Path $stageRoot 'TerminalStyles.psd1')

# --- 2b. Prove the staged tree actually WORKS, not just that it parses ---
#
# Test-ModuleManifest validates metadata and never executes the RootModule, so
# it is blind to the failure that matters here: the module dot-sources lib/*.ps1
# by enumeration, and a lib file missing from the stage still yields a manifest
# that validates AND a module that IMPORTS CLEANLY -- it only dies at first use.
# Measured on this very script: with lib/applystyle.ps1 deleted from the stage,
# Test-ModuleManifest returned 0.8.18, Import-Module succeeded and exported all
# three public commands, and only `Apply-StyleDirect` came back "not
# recognized". That package would have shipped, immutably.
#
# So: import the STAGED tree in a clean child process and assert that every
# function its own shipped sources define is actually present afterwards. That
# catches a dropped file, a file that fails to parse, and a file the allowlist
# forgot -- none of which the manifest check can see.
$smokeScript = Join-Path ([System.IO.Path]::GetTempPath()) ("tstyles-smoke-" + [guid]::NewGuid().ToString('n') + ".ps1")
@'
param([Parameter(Mandatory)][string]$StageRoot, [Parameter(Mandatory)][string]$RepoRoot)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $StageRoot 'TerminalStyles.psd1') -DisableNameChecking -Force
$mod = Get-Module TerminalStyles

# Every function the staged sources define...
$defined = @()
# Expected functions come from the REPO, not the stage. Reading them from the
# stage is circular: a file the allowlist dropped takes its functions out of the
# expectation as well as out of the package, so the check passes on exactly the
# package it exists to reject. (Verified: the first version of this gate passed
# with lib/applystyle.ps1 removed.)
#
# Only the files the MODULE dot-sources. apply.ps1 is a standalone script and
# styles/*/profile.ps1 define a shell prompt -- neither is loaded by an import,
# so requiring their functions would fail on a perfectly good package.
$moduleSources = @(
    (Join-Path $RepoRoot 'tstyles.ps1')
    (Join-Path $RepoRoot 'terminals.ps1')
) + @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'lib') -Filter '*.ps1' -File -ErrorAction SilentlyContinue |
        ForEach-Object { $_.FullName })
foreach ($f in ($moduleSources | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Item -LiteralPath $_ })) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
    $defined += @($ast.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        ForEach-Object { $_.Name })
}
$defined = @($defined | Sort-Object -Unique)

# ...must be reachable inside the module after import.
$missing = @()
foreach ($n in $defined) {
    $found = & $mod { param($x) Get-Command -Name $x -ErrorAction SilentlyContinue } $n
    if (-not $found) { $missing += $n }
}
if ($missing.Count) {
    throw ("Staged module is missing functions the repo defines. Not reachable after import: " + ($missing -join ', '))
}

foreach ($name in 'Invoke-TerminalStyle', 'Invoke-TerminalStylesUpdate', 'tstyles') {
    if (-not (Get-Command -Module TerminalStyles -Name $name -ErrorAction SilentlyContinue)) {
        throw "Staged module does not export '$name'."
    }
}
"ok $($defined.Count)"
'@ | Set-Content -LiteralPath $smokeScript -Encoding UTF8 -WhatIf:$false

try {
    $engine = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $smokeOut = & $engine -NoProfile -NonInteractive -File $smokeScript -StageRoot $stageRoot -RepoRoot $repoRoot 2>&1
    if ($LASTEXITCODE -ne 0 -or "$smokeOut" -notmatch 'ok \d+') {
        throw "Staged-module smoke test failed: $smokeOut"
    }
} finally {
    Remove-Item -LiteralPath $smokeScript -Force -ErrorAction SilentlyContinue -WhatIf:$false
}
Write-Host "  Smoke test: staged module imports and every shipped function resolves." -ForegroundColor DarkGray

# --- Line endings in the STAGED tree, which is what actually ships ---
#
# The last line of defence, and the one that was missing. .gitattributes stops
# a Windows checkout converting these files, and tests/Shell-Files-Are-LF pins
# the repo -- but neither looks at the package. publish.yml runs on
# windows-latest, and PSGallery 0.8.32 and 0.8.33 went out with CRLF in every
# .sh, which broke `tstyles` for every zsh and bash user who installed them:
#
#   tstyles.sh:37: command not found: ^M
#   tstyles.sh:41: parse error near `in^M'
#
# Checked HERE because this is the last point at which the bytes are still ours,
# and checked on the staged copy rather than the source because the staging is
# where a conversion would happen.
$crlfOffenders = @(
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
    Where-Object { $_.Extension -in '.sh', '.js', '.ps1', '.psm1', '.psd1' } |
    Where-Object { [System.IO.File]::ReadAllBytes($_.FullName) -contains 13 } |
    ForEach-Object { $_.FullName.Substring($stageRoot.Length).TrimStart('/', '\') }
)
if ($crlfOffenders.Count -gt 0) {
    throw ("Staged shell and PowerShell files carry a carriage return, which zsh and bash read as part of " +
           "the token: " + ($crlfOffenders -join ', ') + ". Nothing was published.")
}
$shCount = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
             Where-Object { $_.Extension -eq '.sh' }).Count
if ($shCount -lt 10) {
    throw ("Only $shCount .sh files staged -- the runtime plus one prompt.sh per style is more " +
           "than ten, so the check above was looking at almost nothing. Nothing was published.")
}
Write-Host "  Line endings: $shCount .sh files staged; no shell or PowerShell file carries a carriage return." -ForegroundColor DarkGray

Write-Host ''
Write-Host "Staged TerminalStyles $($manifest.Version) from commit $commit at:" -ForegroundColor Cyan
Write-Host "  $stageRoot" -ForegroundColor Gray
Write-Host ''

# --- 3. If -WhatIf, stop here ---
# ShouldProcess returns $false under -WhatIf, which prints the standard
# "What if: Performing the operation..." line and short-circuits.
if (-not $PSCmdlet.ShouldProcess($stageRoot, "Publish-PSResource to $Repository")) {
    return
}

# --- 4. Resolve the API key (prompt if not provided) ---
$ApiKey = Resolve-PublishApiKey -ApiKey $ApiKey

# --- 5. Publish ---
Publish-PSResource -Path $stageRoot -ApiKey $ApiKey -Repository $Repository

Write-Host ''
Write-Host "Published TerminalStyles $($manifest.Version) to $Repository from commit $commit." -ForegroundColor Green
if ($Repository -eq 'PSGallery') {
    Write-Host "Verify at: https://www.powershellgallery.com/packages/TerminalStyles/$($manifest.Version)" -ForegroundColor Gray
    $taggedCommit = Get-PublishTagCommit -RepoRoot $repoRoot -Version $manifest.Version
    if (-not $taggedCommit) {
        Write-Host "When Find-PSResource -Name TerminalStyles -Version $($manifest.Version) returns it, tag that commit and push only that tag:" -ForegroundColor Gray
        Write-Host "  git tag v$($manifest.Version) $commit" -ForegroundColor Gray
        Write-Host "  git push origin v$($manifest.Version)" -ForegroundColor Gray
    } elseif ($taggedCommit -eq $commit) {
        Write-Host "v$($manifest.Version) already tags that commit." -ForegroundColor Gray
    } else {
        Write-Host "v$($manifest.Version) already exists and tags commit $taggedCommit, not $commit." -ForegroundColor Yellow
    }
}
