# Windows install fixes (audit batch 6)

Status: approved 2026-12-07 ("yes"). Short design: four audit items (#21, #41,
#42, #43 of the October audit, re-checked against main at e8d2194). One small
item on the same lines, #87, is added and marked below; it was not in the
message the user approved.

## Intent

Someone on Windows who follows the install steps should end up with a working
TerminalStyles, or a message saying what is left to do. Four things should hold:

- **The install command on the page works** in the PowerShell it is shown for.
- **`tstyles register` never sets up a PowerShell that cannot load
  TerminalStyles**, and promises auto-load only where it will happen.
- **The installer offers its script-policy fix whenever a new window needs it.**
- **Background and font downloads work on Windows PowerShell 5.1**, and the
  font offer does not say "Done" when nothing was installed.

Non-goals:

- Register installing the module or changing the script policy. It says what
  to run.
- Running the user's profile in order to check. It can print, prompt or start
  things. So a module folder that only a profile adds is not seen, and that
  PowerShell is skipped; the command register prints still gets it working.
- Removing a loader line an earlier register left behind.
- Where the one-line installer gets its files: still `main`.
- Asking the one-time font question again.

## What is there today (main at e8d2194)

- `Invoke-TerminalStylesRegister` writes `Import-Module TerminalStyles` by name
  into every engine's `$PROFILE` for a Gallery or Scoop copy. A Gallery copy
  installed in PowerShell 7 is not on 5.1's module path, or the reverse, and
  5.1's default policy runs no scripts. Every window of that engine then opens
  on a red error, under "TerminalStyles will auto-load on every new shell tab."
- `install.ps1` asks each engine for its execution policy in a child process,
  which inherits `PSExecutionPolicyPreference` from a session started with
  Bypass (VS Code's PowerShell terminal, for one). The answer is Bypass, so a
  Restricted 5.1 gets no offer.
- Only the update path turns on TLS 1.2. On a 5.1 session without it, every
  background and font download fails.
- The README, the site and the wiki give `Install-PSResource` as the command.
  5.1 does not ship it.

## Approaches

For register (#21):

- **A. Check first, and skip a PowerShell that cannot load it (picked).** The
  launch that already asks each engine for its `$PROFILE` asks two more
  questions. The cost: a slightly slower register.
- B. Write a full path instead of the name. Rejected: a Gallery copy lives in a
  versioned folder, so the line breaks at the next update, and the script
  policy still blocks it.
- C. Register only the PowerShell it is run from. Rejected: it drops the other
  one where it does work (Scoop, the one-line installer, an all-users copy).

For the 5.1 install steps (#43):

- **A. The one-line installer (picked).** One command that also sets the script
  policy and registers. The cost: it installs from `main`, so those users get
  changes before they are released.
- B. `Install-Module`. Releases only, but several commands and prompts: the
  NuGet provider, the untrusted repository, the script policy, then register.

## Decisions

1. **#21, register asks what a new window would find.**
   - Each engine is asked, in one launch, for its `$PROFILE`, its effective
     execution policy and, when the loader is by name, whether TerminalStyles
     is on its module path.
   - The child answers as a new window would. `PSExecutionPolicyPreference` is
     cleared for the launch. On Windows, `PSModulePath` is set to the User
     value, or the Machine value when there is none: that is what a new window
     starts from, while a PowerShell 7 started inside 5.1 inherits 5.1's
     folders. Both are put back afterwards.
   - An engine is skipped only when it answered that scripts are off
     (`Restricted`, `AllSigned` or `Undefined`, the installer's rule) or that
     the module is not there. No answer is not a reason to skip.
   - A skip names the engine, the reason and the command. Both reasons at once
     print both commands, the policy first. It is a plain notice, not an error:
     5.1 is on every Windows machine, and many people never open it.

     ```
     Skipping Windows PowerShell 5.1: TerminalStyles isn't installed for it.
     Run this in Windows PowerShell, then tstyles register again:
       Install-Module TerminalStyles -Scope CurrentUser
     ```

   - When that engine's profile already has our line, the notice says so and
     that the command fixes an error its windows open on. The line stays.
   - `-Force` does not override a skip. It means "rewrite the block", and would
     bring the error back.
   - The closing "will auto-load" line names the engines that will load it
     whenever any was left out.
   - Uninstall still looks in every engine's profile, including ones register
     would skip.
2. **#42, the installer asks the same way.** Its two launches (reading the
   policy, and setting it then reading it back) go through the same helper. A
   Process-scope policy can no longer be what overrides the write, so the
   message stops naming it.
3. **#87 (added).** The engine to launch is looked up as a program. A `pwsh`
   alias or function in the session came first, had no path, and ended the
   installer after the files had landed. It is the same line in the same three
   places.
4. **#41, TLS 1.2 around every download.**
   - The background fetch, its refresh and the font download are wrapped in
     `Enable-Tls12` / `Restore-SecurityProtocol`, as updates are.
   - The picker's prefetch job has none of the module's functions and may run
     in another process, so it is handed `Enable-Tls12` itself, not a copy of
     the rule. The picker holds TLS 1.2 on until that job has stopped, so no
     download inside the picker turns it off under the job.
   - The font offer says "Done" unless every font it tried failed. Then it says
     none could be installed and gives `tstyles font`. The marker is still
     written.
5. **#43, two labelled install blocks** in the README, on the site and in the
   wiki: PowerShell 7 keeps `Install-PSResource`; Windows PowerShell 5.1 gets
   the one-line installer. The wiki says it installs from `main`, and "rare on
   modern Windows" goes.

## Left to the builder

- Function names, and where tests live.
- Message wording. Every message is a claim, true on every path that prints it.
- `tstyles help register`, the wiki's register text, and CHANGELOG entries
  under `[Unreleased]`.
- The installer and the module each need the launch helper, the engine lookup
  and the policy rule. They are twins, and `tests/Bootstrap-ModuleSync.Tests.ps1`
  has to compare them.
- The Windows behaviour cannot run on the Mac this is built on. CI's two
  Windows legs have both engines, so some tests should launch the real ones.
