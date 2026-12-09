# Release script fixes (audit batch 8)

Status: approved 2026-12-09 ("yes"). Short design: audit items #45, #46, #91,
#92 and #93 of the October audit, re-checked against main at 452f39d.

## Intent

A release should ship exactly the commit it names, with notes written for that
version, using a key that arrived whole. A release that was published but never
tagged should be noticed. These are the maintainer's tools: nothing changes for
people who use tstyles, and nothing changes in what ships.

## What is there today (main at 452f39d)

- **#45, the key prompt.** `scripts/publish.ps1` turns the hidden key into text
  with `PtrToStringAuto(SecureStringToBSTR(...))`. Outside Windows that reads
  the UTF-16 string as UTF-8 and stops at the first zero byte. Measured on
  macOS on 2026-12-09: a 46-character key comes back as 1 character, passes the
  empty-key check, and the Gallery then refuses the upload as if the key were
  wrong.
- **#46, uncommitted files ship.** `Get-PublishStagePlan` takes the file list
  from `git ls-files`, but `publish.ps1` copies the bytes from disk, and every
  later check reads the same working tree. An uncommitted edit ships, and so
  does a file that was `git add`ed and never committed. The `-WhatIf` run
  passes. The tag cut afterwards names a commit that does not hold what
  shipped. The helper's header says the package is "exactly the committed
  tree".
- **#91, the notes.** `publish.ps1` checks only that `[Unreleased]` is empty.
  `tests/Release-Metadata.Tests.ps1` checks that `ReleaseNotes` opens with
  `v<version>:`, but nothing runs the tests at publish time. A version
  published before CI finishes can ship the previous version's notes for good,
  and `tstyles update` shows them to everyone who updates.
- **#92, untagged releases.** Step 1 of `release-drift.yml` passes whenever the
  Gallery is at or ahead of the newest tag, printing "PSGallery is up to
  date.". Step 2 checks only that every tag was published. A version published
  and never tagged gets no Live Gallery check, which runs on a tag push, and
  no GitHub release, which is what Scoop and Homebrew install from. Today all
  67 versions on the Gallery have a tag.
- **#93, the guide.** `docs/RELEASING.md`'s Troubleshooting lists two failures
  that cannot happen. `Import-Module` cannot warn about unapproved verbs,
  because only `Invoke-*` functions are exported. `current-style.ps1` cannot
  be lost on upgrade, because state lives in the data root. The guide says
  `tests/Unshipped-Versions.Tests.ps1` checks tags; it reads `CHANGELOG.md`
  headings, because CI checks out without tags. Its step 7 tags straight after
  publishing, while `live-gallery-check.ps1` and `live-gallery.yml` both say
  the guide pushes the tag once the Gallery serves the version. A tag pushed
  before that fails the Live Gallery check at its first Gallery step.

## Approaches

For #46:

- **A. Refuse when the files differ from the commit (picked).** The maintainer
  sees what is uncommitted and decides what to do about it. The dry run
  predicts the real run.
- B. Build the package from the commit's own files. Rejected: it would quietly
  leave out a fix that was never committed while the maintainer believes it
  shipped, and the smoke test, which reads the repo's sources, would check
  different files from the ones staged.

For #92:

- **A. Also check the other direction in step 2 (picked).** Step 2 already
  fetches every published version and every tag. The newest version is in that
  set too, so one rule in one place covers it. Step 1 stops calling a Gallery
  that is ahead "up to date".
- B. Fail in step 1 when the Gallery is ahead of the newest tag. Rejected: it
  sees only the newest version, and decides step 2's question in a second
  place.

## Design

1. **Key (#45).** The hidden key is converted with
   `[System.Net.NetworkCredential]::new('', $secure).Password`. A key shorter
   than 20 characters, typed or passed with `-ApiKey`, is refused before
   `Publish-PSResource`. The error gives its length and never its text. Gallery
   keys are 46 characters; 20 leaves room for a format change.
2. **Uncommitted changes (#46).** Before anything is staged, `-WhatIf`
   included, `publish.ps1` asks git for every file that differs from `HEAD`
   (staged, unstaged, deleted, or untracked and not ignored) under the
   allowlist, `CHANGELOG.md` and the three publish scripts. If there are any,
   it names them and stops. Changes elsewhere in the repo do not affect the
   package and are not its business. The previous run's stage is removed
   before the checks, so a refused run cannot leave an older stage behind to be
   zipped. The script prints the commit it staged from, and after a Gallery
   publish, the commands that tag that commit and push only that tag.
   `Get-PublishStagePlan`'s header comment is corrected.
3. **Release notes (#91).** One function decides whether the notes belong to
   the version. Blank notes, and notes not opening with `v<version>:`
   (case-insensitive, as the test checks today), are problems it describes in a
   sentence. `publish.ps1` refuses on that answer before staging, and
   `Release-Metadata.Tests.ps1` asks the same function. The `[Unreleased]`
   check moves before staging next to it, so no refusal about the release
   leaves anything staged.
4. **Weekly check (#92).** Step 2 also fails on every version the Gallery lists
   with no `v<version>` tag, naming them and saying how to fix it. Step 1 says
   the Gallery is ahead when it is, and leaves the verdict to step 2. There is
   no record file for untagged versions: a missing tag can always be added.
5. **Guide (#93).** In `docs/RELEASING.md`:
   - the notes must open with `v<version>: `;
   - the bump goes through a pull request, and publishing waits until its
     Tests checks pass on all four legs;
   - the dry run's description lists what it checks;
   - the publish prints its commit, and the tag step waits until
     `Find-PSResource` returns the version, then tags that commit and pushes
     only that tag;
   - "verify within a minute" folds into the tag step;
   - the two impossible Troubleshooting rows go;
   - the unshipped-versions sentence says what that test reads;
   - a short section says what to do about a version published and never
     tagged.

   The live check's two messages become true as written and are not changed.

## Constraints

- Windows PowerShell 5.1 syntax, and ASCII in every `.ps1` file.
- Native `git` is called with stderr sent to `$null` and judged by its exit
  code: 5.1 turns stderr into a terminating error under `Stop`. The tree check
  uses `--no-optional-locks`, so asking does not write the index.
- The key never appears in a message, a file or a log. Tests use made-up keys.
- Tests never publish, never run `publish.ps1` on the real checkout, and never
  reach the Gallery. `publish.ps1` runs only inside a throwaway git repo in
  `$TestDrive`, made so the run stops before the smoke test would start
  another engine. The drift steps run with `Find-PSResource` and `git`
  replaced.
- CHANGELOG entries go under `[Unreleased]` / `### Fixed` and name the
  mechanism and the consequence.

## Non-goals

- Automating the publish, or using the stored `PSGALLERY_API_KEY` secret.
- Checking from the script that CI passed, or that the commit is on `main`.
- Changing what ships.
- Changing `live-gallery-check.ps1`.

## Anti-goals

- A refusal on a clean, correct release.
- Any part of the key in a message.
