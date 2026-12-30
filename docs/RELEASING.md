# Releasing TerminalStyles to the PowerShell Gallery

How to publish a new version of TerminalStyles.

## Preflight

1. Make sure `main` is clean and pushed:

   ```powershell
   git status   # should be clean
   git log --oneline origin/main..HEAD   # should be empty
   ```

2. Run the local Pester suite — should be all green:

   ```powershell
   Invoke-Pester -Path .\tests
   ```

3. Make sure you have your PSGallery API key handy. Generate at
   https://www.powershellgallery.com/account/apikeys with scope
   "Push new packages and package versions" + glob `TerminalStyles`.

## Release

1. **Bump `ModuleVersion`** in `TerminalStyles.psd1`. SemVer; bump patch
   for fixes (`0.1.0` → `0.1.1`), minor for new themes/features
   (`0.1.0` → `0.2.0`), major for breaking changes (`0.x` → `1.0`).

   For a new minor or major series, update the supported version in
   `SECURITY.md` as well.

2. **Update `PrivateData.PSData.ReleaseNotes`** in `TerminalStyles.psd1`
   with a 1-3 line summary of what's in this release, opening with
   `v<new-version>: `. PSGallery shows these notes on the version's page,
   `tstyles update` shows them to everyone who updates, and neither can be
   changed after the upload. `scripts/publish.ps1` refuses notes that open
   with another version, or with none.

3. **Update `CHANGELOG.md`**: retitle `## [Unreleased]` to
   `## [<new-version>] - <YYYY-MM-DD>`, start a fresh empty
   `## [Unreleased]` above it, and update the reference links at the
   bottom (point `[Unreleased]` at `v<new-version>...HEAD`, add a
   compare link for the new version).

4. **Commit the version bump on a branch and open a pull request:**

   ```powershell
   git switch -c release/<new-version>
   git add TerminalStyles.psd1 CHANGELOG.md SECURITY.md
   git commit -m "Bump version to <new-version> + update changelog"
   git push -u origin release/<new-version>
   gh pr create --fill
   ```

   Merge it once its **Tests** checks pass on all four legs. Those tests are
   what catch a version, a CHANGELOG and release notes that disagree, and the
   Gallery cannot take a version back. Then publish from the merge commit:

   ```powershell
   git switch main
   git pull --ff-only
   ```

5. **Dry-run the publish script** first. It refuses when a file it ships or
   reads differs from the commit, when the release notes are not written for
   this version, or when `CHANGELOG.md` still has entries under `[Unreleased]`.
   Then it stages the files, validates the manifest, imports the staged
   module in a clean process and checks line endings. It uploads nothing and
   needs no key:

   ```powershell
   pwsh -File .\scripts\publish.ps1 -WhatIf
   ```

   Eyeball the printed stage dir — `Get-ChildItem -Recurse .\out\TerminalStyles`
   should show exactly the allowlist contents.

6. **Run the real publish.** The script prompts for your API key
   (input hidden, never written to disk), and ends by printing the commit
   it published from:

   ```powershell
   pwsh -File .\scripts\publish.ps1
   ```

7. **Tag that commit once the Gallery serves the version.** Pushing the tag
   starts the Live Gallery check, which installs this version from the
   Gallery, so a tag pushed before the Gallery lists it fails that check.
   Wait until this returns the new version, usually within a minute:

   ```powershell
   Find-PSResource -Name TerminalStyles -Version <new-version> -Repository PSGallery
   ```

   Then tag the commit the publish printed, and push only that tag
   (`git push --tags` pushes every tag you have locally):

   ```powershell
   git tag v<new-version> <commit>
   git push origin v<new-version>
   ```

8. **Publish the GitHub Release, with the module zip.** Scoop and Homebrew
   download the release's `TerminalStyles-<version>.zip`, not the Gallery
   package, so a tag without a release is a version neither of them can see.
   Releases stopped at v0.8.36 once and the next twenty-one tags had none,
   until they were added by hand on 2026-11-10. The zip is the staged tree
   from step 5, with its files at the root:

   ```sh
   cd out/TerminalStyles && zip -qrX ../../TerminalStyles-<version>.zip . && cd ../..
   gh release create v<version> --verify-tag --title v<version> \
     --notes-file <the version's CHANGELOG section> TerminalStyles-<version>.zip
   ```

   The bucket ([fcreme/scoop-terminalstyles](https://github.com/fcreme/scoop-terminalstyles))
   and the tap ([fcreme/homebrew-terminalstyles](https://github.com/fcreme/homebrew-terminalstyles))
   each have a daily **Bump to latest release** workflow that points them at
   this zip, with its hash, and then installs it on a real runner. To ship
   today instead of tomorrow, start both now and check they go green:

   ```sh
   gh workflow run bump.yml -R fcreme/scoop-terminalstyles
   gh workflow run bump.yml -R fcreme/homebrew-terminalstyles
   ```

   A release with no zip is skipped with a warning, not an error, so a green
   run that says "has no ... asset yet" means this step was missed.

9. **Watch the Live Gallery check** that the tag push in step 7 started
   (`.github/workflows/live-gallery.yml`). On Windows PowerShell 5.1 and on
   pwsh 7 it installs the previous release from the Gallery, checks that its
   update notice offers this one, runs `tstyles update`, then
   `tstyles uninstall -Yes`; the run's summary lists each step. Both legs
   should be green within a few minutes. Everything else in CI mocks the
   Gallery, so a red leg here is what that engine's users are about to meet.

10. **Smoke-test the install** in a clean shell (no module already
   loaded):

   ```powershell
   pwsh -NoProfile -Command "Install-PSResource -Name TerminalStyles -Scope CurrentUser; Import-Module TerminalStyles -DisableNameChecking; Get-Command -Module TerminalStyles -CommandType Function,Alias | Format-Table"
   ```

   Expected: `Invoke-TerminalStyle`, `Invoke-TerminalStylesUpdate`,
   `tstyles` all show up under `Module TerminalStyles`.

   `-CommandType Function,Alias` is not optional. Bare `Get-Command -Module`
   lists functions only, so `tstyles` is missing from it — every release since
   the alias existed, making this step look like a failed publish when it was
   fine. The alias is genuinely exported (`(Get-Module TerminalStyles).ExportedAliases`
   confirms it, and `tstyles` resolves).

## If a version never gets published

It happens: a version is bumped, tagged, and the publish does not run. The next
release then goes out normally and everything looks fine, because the newest tag
and the Gallery agree again.

The **code** is not lost -- it ships inside the next version published. The
**release notes** are. The Gallery renders no README; it shows the notes of the
version being viewed and nothing else. So a skipped version's notes are read by
nobody, ever. v0.8.47 introduced `tstyles show`, a whole command, and its notes
were never published -- 0.8.48's notes are about background images, so as far as
the Gallery is concerned that command does not exist.

When you skip a version:

1. **Carry what its notes said into the next notes you publish.** That is the
   only place a Gallery visitor will ever read it.
2. **Add it to `docs/unshipped-versions.txt`**, with the version that carried its
   code instead. `release-drift.yml` fails on any unpublished tag that is not
   recorded there, so a new gap stays visible instead of healing quietly.

`tests/Unshipped-Versions.Tests.ps1` checks that every version in that file,
and the newer version it names as having carried its code, has a
`## [<version>]` section in `CHANGELOG.md`. It cannot ask for tags: CI checks
out without them.

## If a version is published but never tagged

`release-drift.yml` also fails, on every tag push and every Monday, on any
version the Gallery lists with no `v<version>` tag. Without the tag, that
version's Live Gallery check never ran, and it has no GitHub release, which
is what Scoop and Homebrew install from.

Tag the commit it was published from (`scripts/publish.ps1` printed it) and
push only that tag, as in step 7. Then stage that commit again, because
`out/TerminalStyles` may hold a later run's files by now, or nothing:

```powershell
git switch --detach <commit>
pwsh -File .\scripts\publish.ps1 -WhatIf
```

Publish its GitHub release from that stage as in step 8, then
`git switch main`.

If a newer version is already on the Gallery, add `--latest=false` to
`gh release create`, so the newer version's release stays the one Scoop and
Homebrew install. And expect the Live Gallery check this tag starts to fail:
it waits for the Gallery to name this version as its newest, which it never
will.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Publish-PSResource` rejects with "A package with this version already exists" | You re-ran the publish for an unchanged `ModuleVersion`. PSGallery versions are immutable. | Bump the version and retry. |
| `Test-ModuleManifest` fails before publish | Manifest references a file the allowlist doesn't stage. | Add the file to `$allowlist` in `scripts/publish.ps1`, OR remove the manifest reference. |
| `Publish-PSResource` not recognized | PSResourceGet (the package containing it) not preinstalled. Stock pwsh 7.4+ has it. | `Install-Module -Name Microsoft.PowerShell.PSResourceGet -Scope CurrentUser` and retry. |

## What gets published

The `scripts/publish.ps1` allowlist controls what ships. Currently:

- `TerminalStyles.psd1`, `TerminalStyles.psm1`
- `tstyles.ps1`, `terminals.ps1`, `apply.ps1` — `terminals.ps1` is
  dot-sourced by `tstyles.ps1`, so the import fails outright without it
- `lib/` — the rest of the library, also dot-sourced. It is a **directory**
  entry in the allowlist on purpose: `tstyles.ps1` loads `lib/*.ps1` by
  enumeration, so a new file needs registering in neither place. Unlike
  `terminals.ps1`, a missing `lib/` file does **not** fail the import — the
  module loads clean and then dies at first use — so `scripts/publish.ps1`
  refuses to stage a directory entry that contains an untracked, unignored file
- `styles/` (every theme, including each one's `prompt.sh`)
- `shell/` — the zsh/bash runtime (`tstyles.sh`) and the Terminal.app
  profile helper (`appleterminal.js`)
- `fonts.json` (coding-font catalog for `tstyles font`)
- `README.md`, `LICENSE`

Intentionally excluded: `docs/`, `tests/`, `.github/`, `scripts/`, `install.ps1`,
runtime state files (`current-style.ps1`, `.installed-sha`,
`.last-update-check`, cached `background.<ext>` files), the publish
script itself.

## Quick reference

```powershell
# Steps 1-4 first: bump, notes, CHANGELOG, and a release pull request,
# merged once its Tests checks pass on all four legs. Then, on main:
git switch main
git pull --ff-only

# Dry run
pwsh -File .\scripts\publish.ps1 -WhatIf

# Publish; it ends by printing the commit it published from
pwsh -File .\scripts\publish.ps1

# Once this returns the new version, tag that commit and push only that tag
Find-PSResource -Name TerminalStyles -Version <new-version> -Repository PSGallery
git tag v<new-version> <commit>
git push origin v<new-version>

# Then steps 8-10: the GitHub release, the Live Gallery check, the smoke test
```
