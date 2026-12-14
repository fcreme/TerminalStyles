# Pester 5 tests for the zsh/bash runtime's escaping and the generated CLI shim.
#
# Everything here is sourced by an interactive shell on every new tab, so a fault
# is a broken prompt rather than a wrong colour. None of it had a test.
#
# Bugs pinned:
#   - a '%' in a git branch name was re-scanned by zsh as a prompt escape, so a
#     branch called 100%done rendered as "100", the CURRENT DIRECTORY, "one";
#     and 'feat%(x' swallowed the rest of the prompt as a malformed ternary.
#   - bash decodes PS1 backslash escapes BEFORE command substitution, so the
#     colours ts_c produces arrived too late and printed as literal
#     \[\033[38;2;...m\] text around the branch name.
#   - the generated tstyles-cli.ps1 imported the module normally, which re-emits
#     the CURRENTLY applied style and dot-sources its profile.ps1 -- so
#     `tstyles list` from zsh repainted the terminal and printed the old style's
#     banner before listing anything.
#   - that same shim interpolated the module path into a single-quoted string
#     with no escaping, so an apostrophe in the path produced a shim that could
#     not parse while Sync-ShellRuntime reported success.
#   - the `tstyles` wrapper re-sourced the staged prompt with no tty guard, so a
#     redirected apply glued the style's ANSI banner into the capture.
#   - `_ts_shell` has three values and everything downstream distinguished two,
#     so a POSIX sh took the arm written for bash and got "Bad substitution"
#     and an empty PS1 on every prompt.
#
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    $script:HasZsh  = [bool](Get-Command zsh  -ErrorAction SilentlyContinue)
    $script:HasBash = [bool](Get-Command bash -ErrorAction SilentlyContinue)
    $script:HasGit  = [bool](Get-Command git  -ErrorAction SilentlyContinue)
    $script:OnUnix  = -not ($PSVersionTable.PSVersion.Major -lt 6 -or $IsWindows)
    # A real POSIX sh that is NOT bash. macOS's /bin/sh IS bash and sets
    # BASH_VERSION, which is why the 'sh' arm survived this long on the
    # maintainer's platform; /bin/dash ships on macOS and on every Debian
    # derivative, so name it explicitly rather than trusting `sh`.
    #
    # ...and require a Unix platform, not just the binary. Git for Windows puts
    # a dash on PATH, so `Get-Command dash` SUCCEEDS on the windows-latest
    # runners -- and invoking it there produced no output at all, which failed
    # the one test gated on HasDash alone while its siblings escaped only
    # because they also need `script`, which Windows does not have. The subject
    # here is a POSIX login shell reading ~/.profile on a Unix machine; a dash
    # shipped inside a Windows Git distribution is not that.
    $script:HasDash = [bool](Get-Command dash -ErrorAction SilentlyContinue) -and $script:OnUnix
    # `script` is the only portable way to hand a shell a real pty, and ts_load
    # returns early without one. Two incompatible flavours exist:
    #   BSD (macOS)       script -q <file> <cmd...>
    #   util-linux (Linux) script -q -c "<cmd>" <file>
    # Windows has neither.
    $script:HasScript = [bool](Get-Command script -ErrorAction SilentlyContinue)
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    $script:repoRoot = $repoRoot
    $script:runtime = Join-Path (Join-Path $repoRoot 'shell') 'tstyles.sh'

    # A throwaway repo whose branch name we can make hostile.
    function script:New-BranchRepo {
        param([string]$Branch)
        $d = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().Guid.Substring(0, 8))
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        & git -C $d init -q . 2>$null
        & git -C $d -c user.email=t@t -c user.name=t commit -q --allow-empty -m x 2>$null
        & git -C $d branch -m $Branch 2>$null
        return $d
    }
    function script:Invoke-Shell {
        param([string]$Shell, [string]$Script)
        & $Shell -c $Script 2>&1 | Out-String
    }

    # Run a command under a real pty and return everything it printed.
    #
    # BOUNDED. It waited on `script` for as long as that took, and on
    # ubuntu-latest one replay probe never ended (run 45207345656, cancelled
    # by hand after 47 minutes), with a log that said nothing about why. Past
    # -TimeoutSeconds it kills the whole process tree and THROWS, which fails
    # the test, with every process still running under `script` (state,
    # terminal process group, wait channel) and the log so far, so the next
    # hang names its own cause.
    #
    # Both flavours are fed `exit` on stdin. BSD's always was; util-linux's was
    # fed nothing, so a shell that never reached its rc's own `exit` (a job
    # left stopped, say, which makes zsh refuse the first exit) waited at its
    # prompt for good. Run through .NET's Process for the wait: a shell
    # `timeout` is not on macOS.
    function script:Invoke-UnderPty {
        param([string]$Command, [string]$LogPath, [int]$TimeoutSeconds = 60)
        $isUtilLinux = $false
        try {
            # util-linux prints "util-linux" in its version banner; BSD script
            # has no --version and exits non-zero.
            $v = (& script --version 2>&1 | Out-String)
            $isUtilLinux = $v -match 'util-linux'
        } catch { $isUtilLinux = $false }

        $psi = [System.Diagnostics.ProcessStartInfo]::new('script')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        if ($isUtilLinux) {
            foreach ($a in @('-q', '-c', $Command, $LogPath)) { $psi.ArgumentList.Add($a) }
        } else {
            foreach ($a in @('-q', $LogPath, $Command)) { $psi.ArgumentList.Add($a) }
        }
        $p = [System.Diagnostics.Process]::Start($psi)
        try {
            # Drained as it comes: `script` copies the session to its stdout
            # too, and a full pipe would stop it as surely as a stuck shell.
            $drainOut = $p.StandardOutput.ReadToEndAsync()
            $drainErr = $p.StandardError.ReadToEndAsync()
            try {
                $p.StandardInput.Write("exit`n")
                $p.StandardInput.Close()
            } catch { }
            if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
                # Every process under `script`, by parent id, before the kill.
                $table = @{}
                foreach ($row in @(& ps -A -o pid=,ppid=)) {
                    $f = "$row".Trim() -split '\s+'
                    if ($f.Count -ge 2) { $table[$f[0]] = $f[1] }
                }
                $tree = [System.Collections.Generic.List[string]]::new()
                $tree.Add([string]$p.Id)
                for ($i = 0; $i -lt $tree.Count; $i++) {
                    foreach ($k in @($table.Keys)) {
                        if ($table[$k] -eq $tree[$i] -and -not $tree.Contains($k)) { $tree.Add($k) }
                    }
                }
                $listing = (& ps -o pid,pgid,tpgid,stat,wchan,command -p ($tree -join ',') 2>&1 | Out-String)
                # The children first, and gently: `script` then sees its child
                # go, flushes the log it buffers and exits. A SIGKILL to it
                # loses that buffer. Whatever is left goes hard.
                foreach ($id in @($tree | Select-Object -Skip 1)) { try { & kill -TERM $id 2>$null } catch { } }
                [void]$p.WaitForExit(3000)
                try { $p.Kill($true) } catch { }
                foreach ($id in $tree) { try { & kill -9 $id 2>$null } catch { } }
                [void]$p.WaitForExit(5000)
                $log = ''
                if (Test-Path -LiteralPath $LogPath) { $log = [System.IO.File]::ReadAllText($LogPath) }
                throw ("script did not exit within $TimeoutSeconds s, so its process tree was killed: $Command`n" +
                       "--- still running then ---`n$listing" +
                       "--- the log so far ($LogPath) ---`n$log")
            }
            [void]$drainOut.Wait(5000)
            [void]$drainErr.Wait(5000)
        } finally {
            $p.Dispose()
        }
        if (Test-Path -LiteralPath $LogPath) {
            return [System.IO.File]::ReadAllText($LogPath)
        }
        return ''
    }

    # A sandbox the real module never enters: a data root under $TestDrive, an
    # empty tstyles-cli.ps1 so the wrapper's own guard passes, and a stub `pwsh`
    # FIRST on PATH whose only action is to restage current-prompt.sh. No real
    # data root, no real $HOME, no pwsh subprocess, no apply.
    function script:New-ApplySandbox {
        param([string]$Name)
        $root = Join-Path $TestDrive $Name
        # A space in the folder name, as in macOS's own default data root
        # ("Application Support"): every path the wrapper reads must survive it.
        $data = Join-Path $root 'data dir'
        $bin  = Join-Path $root 'bin'
        $hm   = Join-Path $root 'home'
        foreach ($d in @($data, $bin, $hm)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'styles/sober/prompt.sh') `
                  -Destination (Join-Path $data 'current-prompt.sh') -Force
        # The staged runtime the tests source, as the PowerShell side stages it,
        # and the record an apply rewrites.
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'shell/tstyles.sh') `
                  -Destination (Join-Path $data 'tstyles.sh') -Force
        [System.IO.File]::WriteAllText((Join-Path $data 'current-style.json'), "{`"style`":`"sober`"}`n")
        [System.IO.File]::WriteAllText((Join-Path $data 'tstyles-cli.ps1'), '')
        [System.IO.File]::WriteAllText((Join-Path $data 'current-style.osc'),
                                       "$([char]27)]4;0;#000000$([char]7)")

        $stub = @'
#!/bin/sh
# Stand-in for tstyles-cli.ps1. The last argument is the subcommand, exactly as
# the wrapper passes it. Restages files and prints one line; that is all.
for _a in "$@"; do _sub="$_a"; done
case "$_sub" in
  # An apply: the prompt, and the record's new appliedAt.
  eva) cp '__EVA__' "$TSTYLES_DATA/current-prompt.sh"
       echo '{"appliedAt":"eva"}' >> "$TSTYLES_DATA/current-style.json"
       echo 'Style applied: eva' ;;
  # An apply of the style already staged: the record changes, the prompt does not.
  same) echo '{"appliedAt":"same"}' >> "$TSTYLES_DATA/current-style.json"
        echo 'Style applied: same' ;;
  # A refresh on a read-only command: the prompt changes, the record does not.
  refresh) cp '__EVA__' "$TSTYLES_DATA/current-prompt.sh"; echo 'stub ran: refresh' ;;
  # A newer runtime staged by the module.
  newruntime) echo 'ts_probe_new() { echo TSPROBE-NEWHELPER; }' >> "$TSTYLES_DATA/tstyles.sh"
              echo 'stub ran: newruntime' ;;
  *)   echo "stub ran: $_sub" ;;
esac
exit 0
'@
        $stub = $stub.Replace('__EVA__', (Join-Path $script:repoRoot 'styles/eva/prompt.sh'))
        $stubPath = Join-Path $bin 'pwsh'
        [System.IO.File]::WriteAllText($stubPath, ($stub -replace "`r`n", "`n"))
        & chmod +x $stubPath
        return [pscustomobject]@{ Root = $root; Data = $data; Bin = $bin; Home = $hm }
    }

    # Run an rc body under a real pty in bash or zsh and return what the
    # terminal showed. The body starts from the sandbox's data root and stub
    # pwsh; -Top goes before both (a `set -u`, say). The rc ends in `exit` for
    # the reason the idempotency test gives.
    function script:Invoke-RcProbe {
        param([string]$Shell, $Sandbox, [string]$Body, [string]$Top = '')
        $rcText = @"
$Top
export TSTYLES_DATA='$($Sandbox.Data)'
PATH='$($Sandbox.Bin)':"`$PATH"
$Body
exit
"@
        if ($Shell -eq 'bash') {
            $rc = Join-Path $Sandbox.Root 'rc.sh'
            [System.IO.File]::WriteAllText($rc, $rcText)
            # macOS ships bash 3.2, where long options must precede short ones.
            $exec = "exec bash --init-file '$rc' -i"
        } else {
            [System.IO.File]::WriteAllText((Join-Path $Sandbox.Root '.zshrc'), $rcText)
            # -d suppresses the global rc files, so only the .zshrc above runs.
            $exec = "ZDOTDIR='$($Sandbox.Root)'; export ZDOTDIR`nexec zsh -d -i"
        }
        $w = script:New-PtyWrapper -Dir $Sandbox.Root -Name "w-$Shell" -Exec $exec
        return script:Invoke-UnderPty -Command $w -LogPath (Join-Path $Sandbox.Root 'log')
    }

    # `script` wants a single executable to hand the pty, so wrap the shell and
    # whatever environment it needs in a /bin/sh one-liner.
    function script:New-PtyWrapper {
        param([string]$Dir, [string]$Name, [string]$Exec)
        $w = Join-Path $Dir "$Name.sh"
        [System.IO.File]::WriteAllText($w, "#!/bin/sh`n$Exec`n")
        & chmod +x $w
        return $w
    }
}

Describe 'the pty helper is bounded' {
    # A probe whose shell never exits used to hang the whole run: the helper
    # waited on `script` for as long as it took, and run 45207345656 sat in one
    # replay probe on ubuntu-latest until it was cancelled by hand 47 minutes
    # in, with nothing in the log to say why. Now it fails the test, with the
    # processes still running and the log so far.
    It 'fails within its bound, naming what was still running, when the command does not exit' -Skip:(-not $script:HasScript) {
        $root = Join-Path $TestDrive ('pty-hang-' + [guid]::NewGuid().Guid.Substring(0, 8))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        # Not exec: the wrapper's own command line, which holds this unique
        # path, stays in the process table for the leftover check below.
        $w = script:New-PtyWrapper -Dir $root -Name 'hang' -Exec "echo PTY-STARTED; sleep 60"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $err = $null
        try {
            script:Invoke-UnderPty -Command $w -LogPath (Join-Path $root 'log') -TimeoutSeconds 3 | Out-Null
        } catch { $err = $_ }
        $clock.Stop()

        $err | Should -Not -BeNullOrEmpty -Because 'a command that does not exit must fail the test, not hang the run'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 30
        "$err" | Should -Match 'did not exit within 3 s'
        "$err" | Should -Match 'sleep 60' -Because 'the listing names the process it was waiting on'
        "$err" | Should -Match 'PTY-STARTED' -Because 'and the log shows how far the command got'
        $left = @(& ps -A -o command= | Where-Object { $_ -like "*$root*" })
        $left | Should -HaveCount 0 -Because 'the whole process tree is killed, not left running'
    }

    It 'lets an interactive shell left at its prompt exit on the exit it is fed' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        # No `exit` in the rc. Both flavours of `script` are fed one on stdin;
        # util-linux's used to be fed nothing, so a shell that never reached
        # the rc's own exit waited at its prompt for good.
        $root = Join-Path $TestDrive ('pty-fed-' + [guid]::NewGuid().Guid.Substring(0, 8))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $rc = Join-Path $root 'rc.sh'
        [System.IO.File]::WriteAllText($rc, "echo TSPROBE-READY`n")
        $w = script:New-PtyWrapper -Dir $root -Name 'fed' -Exec "exec bash --init-file '$rc' -i"
        $text = script:Invoke-UnderPty -Command $w -LogPath (Join-Path $root 'log') -TimeoutSeconds 30
        $text | Should -Match 'TSPROBE-READY'
    }
}

Describe 'ts_git_branch survives a hostile branch name' {

    It 'zsh renders a % in a branch literally rather than as a prompt escape' -Skip:(-not ($script:HasZsh -and $script:HasGit)) {
        # The exact failure: zsh read %d as "current directory".
        $repo = script:New-BranchRepo -Branch '100%done'
        $out = script:Invoke-Shell -Shell 'zsh' -Script @"
cd '$repo'
. '$($script:runtime)' 2>/dev/null
_ts_git_open=''; _ts_git_close=''
setopt PROMPT_SUBST
PROMPT="`$(ts_git_branch)"
print -rP "[`$PROMPT]"
"@
        $out | Should -Match '\[ \(100%done\)\]'
        $out | Should -Not -Match '/private|/Users'   # no directory leaked in
    }

    It 'zsh does not let %( swallow the rest of the prompt' -Skip:(-not ($script:HasZsh -and $script:HasGit)) {
        # '%(' starts a zsh ternary; unterminated, it ate everything after it.
        $repo = script:New-BranchRepo -Branch 'feat%(danger'
        $out = script:Invoke-Shell -Shell 'zsh' -Script @"
cd '$repo'
. '$($script:runtime)' 2>/dev/null
_ts_git_open=''; _ts_git_close=''
setopt PROMPT_SUBST
PROMPT="`$(ts_git_branch) END"
print -rP "[`$PROMPT]"
"@
        $out | Should -Match 'END'   # the tail survived
        $out | Should -Match 'feat%\(danger'
    }

    It 'bash leaves the branch name alone' -Skip:(-not ($script:HasBash -and $script:HasGit)) {
        # bash performs no such re-scan, so it must NOT be double-escaped either.
        $repo = script:New-BranchRepo -Branch '100%done'
        $out = script:Invoke-Shell -Shell 'bash' -Script @"
cd '$repo'
. '$($script:runtime)' 2>/dev/null
_ts_git_open=''; _ts_git_close=''
ts_git_branch
"@
        $out | Should -Match '\(100%done\)'
        $out | Should -Not -Match '100%%done'
    }
}

Describe 'colours used inside a command substitution' {

    It 'bash gets real bytes, not literal backslash escapes' -Skip:(-not $script:HasBash) {
        # bash decodes \[ and \033 when it parses PS1, which happens BEFORE
        # command substitution -- so ts_c's output arrives too late to be
        # decoded and shows up as literal text in the prompt. ts_cs emits the
        # bytes bash would have produced: \001 ESC ... \002.
        $out = script:Invoke-Shell -Shell 'bash' -Script @"
. '$($script:runtime)' 2>/dev/null
ts_cs '187;0;187' | od -An -c | tr -s ' '
"@
        $out | Should -Match '001'      # real start-non-printing byte
        $out | Should -Match '033'      # real ESC
        $out | Should -Not -Match '\\\\\['   # not the literal two-char \[
    }

    It 'zsh keeps the %{...%} form, which it does re-scan' -Skip:(-not $script:HasZsh) {
        $out = script:Invoke-Shell -Shell 'zsh' -Script @"
. '$($script:runtime)' 2>/dev/null
ts_cs '187;0;187'
"@
        $out | Should -Match '%\{'
        $out | Should -Match '%\}'
    }

    It 'gitbash uses the substitution-safe helper for its branch colours' {
        $p = Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'styles/gitbash') 'prompt.sh'
        $src = [System.IO.File]::ReadAllText($p, [System.Text.UTF8Encoding]::new($false))
        $src | Should -Match '_ts_git_open=\$\(ts_cs'
        $src | Should -Match '_ts_git_close=\$\(ts_xs\)'
    }
}

Describe 'the tstyles wrapper reloads the prompt when it should' -ForEach @(
    @{ Shell = 'bash'; Skip = -not ($script:HasBash -and $script:HasScript) }
    @{ Shell = 'zsh';  Skip = -not ($script:HasZsh -and $script:HasScript) }
) {
    # Gated on three staged files, not on the prompt alone. Any of them changing
    # sources the staged runtime, silently, and then the prompt: with its banner
    # when the record (current-style.json) changed, which says an apply happened,
    # and quietly otherwise. Each case runs in bash and in zsh.
    #
    # The ambient state is read from the pty, never from the rc's own echo:
    # `case` on the live prompt variable prints a marker only the behaviour can
    # produce.
    BeforeAll {
        $script:Src = '. "$TSTYLES_DATA/tstyles.sh"'
        $script:Probe = 'case "${PS1-}" in *PILOT*) echo TSPROBE-SWAPPED ;; *) echo TSPROBE-NOT-SWAPPED ;; esac'
    }

    It '<Shell>: a second source brings the style prompt back without a second banner' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "again-$Shell"
        Copy-Item (Join-Path $script:repoRoot 'styles/umbrella/prompt.sh') (Join-Path $sb.Data 'current-prompt.sh') -Force
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
PS1='TSPROBE-USERPROMPT'
[ -n "`${ZSH_VERSION-}" ] && PROMPT='TSPROBE-USERPROMPT'
$($script:Src)
case "`${PS1-}" in TSPROBE-USERPROMPT) echo TSPROBE-STILL-USER ;; *) echo TSPROBE-RESTORED ;; esac
"@
        ([regex]::Matches($text, 'UMBRELLA CORP')).Count | Should -Be 1
        $text | Should -Match 'TSPROBE-RESTORED'
        $text | Should -Not -Match 'TSPROBE-STILL-USER'
    }

    It '<Shell>: re-applying the style a tab already has reloads its prompt' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "same-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
cp '$($script:repoRoot)/styles/eva/prompt.sh' "`$TSTYLES_DATA/current-prompt.sh"
tstyles same
$($script:Probe)
"@
        $text | Should -Match 'Style applied: same' -Because 'the stub CLI must be the one that ran'
        $text | Should -Match 'TSPROBE-SWAPPED'
    }

    It '<Shell>: a refresh swaps the prompt without printing its banner' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "refresh-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
tstyles refresh
$($script:Probe)
"@
        $text | Should -Match 'stub ran: refresh' -Because 'the stub CLI must be the one that ran'
        $text | Should -Match 'TSPROBE-SWAPPED'
        $text | Should -Not -Match 'ANTA BAKA'
    }

    It '<Shell>: an apply still prints the banner' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "apply-$Shell-banner"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
tstyles eva
$($script:Probe)
"@
        $text | Should -Match 'ANTA BAKA'
        $text | Should -Match 'TSPROBE-SWAPPED'
    }

    It '<Shell>: a changed runtime is re-sourced from inside tstyles' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "newrt-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
tstyles newruntime; ts_probe_new
"@
        $text | Should -Match 'TSPROBE-NEWHELPER'
        $text | Should -Not -Match 'command not found'
    }

    It '<Shell>: an apply uses the runtime another tab staged since this shell started' -Skip:$Skip {
        # The sums bracket one call, so a tstyles.sh that ANOTHER tab's command
        # replaced did not count as changed here: this shell kept its old helpers,
        # and its next apply sourced the new prompt.sh on top of them.
        $sb = script:New-ApplySandbox -Name "othertab-$Shell"
        $tabRuntime = Join-Path $sb.Root 'tab-tstyles.sh'
        $tabPrompt  = Join-Path $sb.Root 'tab-prompt.sh'
        [System.IO.File]::WriteAllText($tabRuntime, "ts_probe_tab() { echo TSPROBE-TABHELPER; }`n" +
            [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'shell/tstyles.sh')))
        [System.IO.File]::WriteAllText($tabPrompt,
            [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'styles/eva/prompt.sh')) + "`nts_probe_tab`n")
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
cp '$tabRuntime' "`$TSTYLES_DATA/tstyles.sh"
cp '$tabPrompt' "`$TSTYLES_DATA/current-prompt.sh"
tstyles same
echo "TSPROBE-STATUS-`$?"
$($script:Probe)
"@
        $text | Should -Match 'Style applied: same' -Because 'the stub CLI must be the one that ran'
        $text | Should -Match 'TSPROBE-TABHELPER'
        $text | Should -Not -Match 'not found'
        $text | Should -Match 'TSPROBE-STATUS-0'
        $text | Should -Match 'TSPROBE-SWAPPED'
    }

    It '<Shell>: a read-only command after a startup that had no terminal prints no banner, palette or title' -Skip:$Skip {
        # An rc that redirects fd 1 while it runs (an instant prompt does): the
        # startup load returned before it had shown anything, so sourcing a
        # changed runtime on `tstyles list` was a full FIRST load.
        $sb = script:New-ApplySandbox -Name "nostart-$Shell"
        Copy-Item (Join-Path $script:repoRoot 'styles/eva/prompt.sh') (Join-Path $sb.Data 'current-prompt.sh') -Force
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src) >/dev/null
[ -z "`${_ts_loaded-}" ] && echo TSPROBE-NOT-LOADED
tstyles newruntime
ts_probe_new
$($script:Probe)
"@
        $text | Should -Match 'TSPROBE-NOT-LOADED' -Because 'the startup load must be the one that had no terminal'
        $text | Should -Match 'stub ran: newruntime' -Because 'the stub CLI must be the one that ran'
        $text | Should -Match 'TSPROBE-NEWHELPER' -Because 'the changed runtime must have been sourced'
        $text | Should -Not -Match 'ANTA BAKA'
        $text | Should -Not -Match ([regex]::Escape("$([char]27)]4;0;#000000"))
        $text | Should -Not -Match ([regex]::Escape("$([char]27)]0;"))
        $text | Should -Match 'TSPROBE-SWAPPED' -Because 'the prompt is still set'
    }

    It '<Shell>: a read-only command reloads nothing' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "list-$Shell"
        # eva's prompt goes in before the call, as another tab's apply would leave
        # it: a reload, even a quiet one, would show as the swapped prompt.
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
$($script:Src)
cp '$($script:repoRoot)/styles/eva/prompt.sh' "`$TSTYLES_DATA/current-prompt.sh"
tstyles list
$($script:Probe)
"@
        $text | Should -Match 'stub ran: list' -Because 'the stub CLI must be the one that ran'
        $text | Should -Not -Match 'ANTA BAKA'
        $text | Should -Match 'TSPROBE-NOT-SWAPPED' -Because 'sober''s prompt must still be the live one'
    }

    It '<Shell>: the user''s cat, cksum and uname do not run in the runtime''s place' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "alias-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
alias cat='echo TSPROBE-CAT-RAN'
cksum() { echo TSPROBE-CKSUM-RAN >> "`$TSTYLES_DATA/../ran"; command cksum "`$@"; }
uname() { echo TSPROBE-UNAME-RAN >> "`$TSTYLES_DATA/../ran"; command uname "`$@"; }
$($script:Src)
tstyles eva
$($script:Probe)
"@
        $text | Should -Match ([regex]::Escape("$([char]27)]4;0;#000000")) -Because 'the palette packet must be replayed'
        $text | Should -Match 'TSPROBE-SWAPPED'
        $text | Should -Not -Match 'TSPROBE-CAT-RAN'
        # A function that only logs and forwards: a runtime that called cksum
        # through it would still work, so the side effect is the evidence.
        [System.IO.File]::Exists((Join-Path $sb.Root 'ran')) | Should -BeFalse `
            -Because 'neither cksum nor uname may be reached through the user''s function'
    }

    It '<Shell>: a user IFS of newline does not turn a read-only command into a reload' -Skip:$Skip {
        # The wrapper parses cksum's output with `read`, which splits on the
        # AMBIENT IFS. With IFS set to a newline by the user's rc the sums came
        # back empty, the fail-open branch fired, and every command reloaded
        # the prompt with its banner. umbrella is staged so a reload is visible
        # as a second banner.
        $sb = script:New-ApplySandbox -Name "ifs-list-$Shell"
        Copy-Item (Join-Path $script:repoRoot 'styles/umbrella/prompt.sh') (Join-Path $sb.Data 'current-prompt.sh') -Force
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
IFS=`$'\n'
$($script:Src)
tstyles list
"@
        $text | Should -Match 'stub ran: list' -Because 'the stub CLI must be the one that ran'
        ([regex]::Matches($text, 'UMBRELLA CORP')).Count | Should -Be 1
    }

    It '<Shell>: an apply under a user IFS of newline still swaps the prompt' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "ifs-apply-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Body @"
IFS=`$'\n'
$($script:Src)
tstyles eva
$($script:Probe)
"@
        $text | Should -Match 'ANTA BAKA'
        $text | Should -Match 'TSPROBE-SWAPPED'
    }

    It '<Shell>: the apply reload runs under set -u' -Skip:$Skip {
        $sb = script:New-ApplySandbox -Name "nounset-$Shell"
        $text = script:Invoke-RcProbe -Shell $Shell -Sandbox $sb -Top 'set -u' -Body @"
$($script:Src)
tstyles eva
$($script:Probe)
"@
        $text | Should -Match 'TSPROBE-SWAPPED'
        $text | Should -Not -Match 'unbound variable|parameter not set'
    }
}

Describe 'the data-root fallback' {
    # Unix only: Git for Windows puts a bash on PATH, and the two roots expected
    # here are macOS's and Linux's.
    It 'ignores a uname function' -Skip:(-not ($script:HasBash -and $script:OnUnix)) {
        # Ambient uname is a user's to redefine; the function here claims the
        # OTHER platform, so a runtime that called it would derive the wrong root.
        $real = (& uname -s | Out-String).Trim()
        $h = Join-Path $TestDrive 'home-uname'
        New-Item -ItemType Directory -Path $h -Force | Out-Null
        $fake = if ($real -eq 'Darwin') { 'Linux' } else { 'Darwin' }
        $expected = if ($real -eq 'Darwin') { "$h/Library/Application Support/TerminalStyles" }
                    else { "$h/.local/share/TerminalStyles" }
        $out = script:Invoke-Shell -Shell 'bash' -Script @"
unset OSTYPE TSTYLES_DATA XDG_DATA_HOME
uname() { echo $fake; }
HOME='$h'
. '$($script:repoRoot)/shell/tstyles.sh'
echo "ROOT=`$TSTYLES_DATA"
"@
        $out | Should -Match ([regex]::Escape("ROOT=$expected"))
    }
}

Describe 'the generated tstyles-cli.ps1 shim' {
    InModuleScope TerminalStyles {

        BeforeEach {
            $script:TStylesDataRoot = $TestDrive
        }

        It 'suppresses the shell-startup auto-load' {
            $script:TStylesModuleRoot = Split-Path $PSScriptRoot -Parent
            Sync-ShellRuntime | Out-Null
            $cli = [System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))
            $cli | Should -Match '\$global:TStylesNoAutoLoad\s*=\s*\$true'
            # ...and it must come BEFORE the import, or it does nothing.
            $cli.IndexOf('TStylesNoAutoLoad') | Should -BeLessThan $cli.IndexOf('Import-Module')
        }

        It 'imports a Homebrew copy through its opt path' {
            $saved = $script:TStylesModuleRoot
            try {
                $script:TStylesModuleRoot = Split-Path $PSScriptRoot -Parent
                Mock Get-TerminalStylesInstallKind { 'Homebrew' }
                Mock Get-HomebrewStableModuleRoot { '/opt/homebrew/opt/terminalstyles/libexec' }
                Sync-ShellRuntime | Out-Null
                $cli = [System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))
                # Join-Path as the helper does: the separator is a backslash on Windows.
                $manifest = Join-Path '/opt/homebrew/opt/terminalstyles/libexec' 'TerminalStyles.psd1'
                $cli | Should -Match ([regex]::Escape("Import-Module '$manifest' -DisableNameChecking"))
            } finally { $script:TStylesModuleRoot = $saved }
        }

        It 'imports a Scoop or Gallery copy by name' {
            $saved = $script:TStylesModuleRoot
            try {
                $script:TStylesModuleRoot = Split-Path $PSScriptRoot -Parent
                Mock Get-TerminalStylesInstallKind { 'PSResourceGet' }
                Sync-ShellRuntime | Out-Null
                $cli = [System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))
                $cli | Should -Match '(?m)^Import-Module TerminalStyles -DisableNameChecking\s*$'
            } finally { $script:TStylesModuleRoot = $saved }
        }

        It 'produces a parseable shim when the module path contains an apostrophe' {
            $awkward = Join-Path $TestDrive "o'brien"
            New-Item -ItemType Directory -Path $awkward -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $awkward 'shell') -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'shell/tstyles.sh') `
                      -Destination (Join-Path $awkward 'shell/tstyles.sh') -Force
            $script:TStylesModuleRoot = $awkward
            # BOOTSTRAP layout on purpose. A bootstrap or Homebrew install bakes
            # a path into the shim -- a PSGallery or Scoop one imports by name,
            # so there is no path to escape and this assertion would hold
            # vacuously against any escaping at all.
            Mock Get-TStylesDataRoot { $script:TStylesModuleRoot }

            Sync-ShellRuntime | Out-Null
            $cliPath = Get-ShellCliPath
            $errs = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($cliPath, [ref]$null, [ref]$errs)
            $errs | Should -BeNullOrEmpty -Because 'an apostrophe in the path must not break the shim'
        }

        It 'doubles the apostrophe rather than dropping it' {
            $awkward = Join-Path $TestDrive "o'brien2"
            New-Item -ItemType Directory -Path (Join-Path $awkward 'shell') -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'shell/tstyles.sh') `
                      -Destination (Join-Path $awkward 'shell/tstyles.sh') -Force
            $script:TStylesModuleRoot = $awkward
            # BOOTSTRAP layout on purpose. A bootstrap or Homebrew install bakes
            # a path into the shim -- a PSGallery or Scoop one imports by name,
            # so there is no path to escape and this assertion would hold
            # vacuously against any escaping at all.
            Mock Get-TStylesDataRoot { $script:TStylesModuleRoot }
            Sync-ShellRuntime | Out-Null
            $cli = [System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))
            $cli | Should -Match "o''brien2"
        }

        It 'escapes a curly apostrophe in the shim the way $PROFILE does' {
            $awkward = Join-Path $TestDrive ('o' + [char]0x2019 + 'brien')
            New-Item -ItemType Directory -Path (Join-Path $awkward 'shell') -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'shell/tstyles.sh') `
                      -Destination (Join-Path $awkward 'shell/tstyles.sh') -Force
            $script:TStylesModuleRoot = $awkward
            # BOOTSTRAP layout, so the shim bakes a path in.
            Mock Get-TStylesDataRoot { $script:TStylesModuleRoot }
            Sync-ShellRuntime | Out-Null
            $line = @(([System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))) -split "`r?`n" |
                      Where-Object { $_ -like 'Import-Module *' })[0]
            $errs = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$null, [ref]$errs)
            $errs | Should -BeNullOrEmpty -Because 'U+2019 is a single quote to PowerShell and must be doubled'
            $arg = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true).CommandElements[1]
            $arg.Value | Should -BeExactly (Join-Path $awkward 'TerminalStyles.psd1')
        }
    }
}

Describe 'the loader is idempotent' {

    It 'runs once even when the runtime is sourced twice' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        # shell-init registers the SAME block into both ~/.bashrc and
        # ~/.bash_profile -- .bash_profile because macOS Terminal.app starts bash
        # as a login shell and never reads .bashrc. The widespread convention is
        # for .bash_profile to source .bashrc, so both fired: the palette was
        # re-emitted and the style's whole ASCII banner printed twice on every
        # new window.
        #
        # Driven through a real pty, because ts_load returns early in a
        # non-interactive shell and that is the branch a piped bash takes.
        # Note macOS ships bash 3.2, which requires long options BEFORE short
        # ones -- `bash -i --init-file X` is a usage error there.
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $data = Join-Path $TestDrive 'data'
        New-Item -ItemType Directory -Path $data -Force | Out-Null
        Copy-Item (Join-Path $repoRoot 'styles/umbrella/prompt.sh') (Join-Path $data 'current-prompt.sh')
        [System.IO.File]::WriteAllText((Join-Path $data 'current-style.osc'), '')

        $rc = Join-Path $TestDrive 'rc.sh'
        # The rc file exits at the end on purpose. util-linux's `script -c` gives
        # the shell the pty as stdin, so an interactive bash left at a prompt
        # would wait forever and hang CI; BSD's flavour is fed 'exit' on stdin
        # instead. Exiting from the rc works for both.
        [System.IO.File]::WriteAllText($rc, @"
export TSTYLES_DATA='$data'
. '$repoRoot/shell/tstyles.sh'
. '$repoRoot/shell/tstyles.sh'
exit
"@)
        $wrapper = Join-Path $TestDrive 'w.sh'
        [System.IO.File]::WriteAllText($wrapper, "#!/bin/sh`nexec bash --init-file '$rc' -i`n")
        & chmod +x $wrapper

        $log = Join-Path $TestDrive 'log'
        $text = script:Invoke-UnderPty -Command $wrapper -LogPath $log
        ([regex]::Matches($text, 'UMBRELLA CORP')).Count | Should -Be 1
    }

    It 'still says nothing at all in a non-interactive shell' -Skip:(-not $script:HasBash) {
        # The guard sits AFTER the interactivity check on purpose: a
        # non-interactive shell must stay silent (ssh host command, scp, rsync
        # all break if startup writes to stdout) and must not set the flag in a
        # way that would suppress a later interactive load.
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $out = script:Invoke-Shell -Shell 'bash' -Script @"
export TSTYLES_DATA='$TestDrive'
. '$repoRoot/shell/tstyles.sh'
echo READY
"@
        $out.Trim() | Should -Be 'READY'
    }

    It 'sets the guard only after the interactivity check' {
        $src = [System.IO.File]::ReadAllText($script:runtime, [System.Text.UTF8Encoding]::new($false))
        $body = [regex]::Match($src, '(?s)ts_load\(\) \{.*?\n\}').Value
        $body.IndexOf('case "$-"') | Should -BeLessThan $body.IndexOf('_ts_loaded=1')
    }
}

Describe 'the runtime stays out of captured output' {
    # Found by driving a real interactive shell, which nothing had ever done.
    #
    # ts_load gated on $- alone. That says the shell is INTERACTIVE; it says
    # nothing about where fd 1 goes. `zsh -ic 'cmd'` sets the i flag with stdout
    # on a pipe -- the shape every editor and IDE uses to learn a user's real
    # PATH -- and got the OSC palette plus the style's whole ASCII banner glued
    # to the front of the captured value. Measured on a sandbox HOME: 14 bytes
    # without the runtime, 854 with it, and the result unusable as a path.
    #
    # The PowerShell half has always checked [Console]::IsOutputRedirected. The
    # shell half never did.
    BeforeAll {
        $script:runtime = [System.IO.File]::ReadAllText(
            (Join-Path (Split-Path $PSScriptRoot -Parent) 'shell/tstyles.sh'),
            [System.Text.UTF8Encoding]::new($false))
    }

    It 'ts_load requires stdout to be a terminal, not just an interactive shell' {
        $fn = [regex]::Match($script:runtime, '(?s)ts_load\(\)\s*\{.*?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match '\[ -t 1 \]' `
            -Because 'an interactive shell with a redirected stdout must stay silent'
        # And the tty test must come before anything that writes.
        $fn.IndexOf('[ -t 1 ]') | Should -BeLessThan $fn.IndexOf('current-style.osc') `
            -Because 'the guard is worthless after the packet has been written'
    }

    It 'ts_title does the same' {
        # tstyles <style> re-sources the staged prompt, which calls ts_title
        # outside ts_load's guard.
        $fn = [regex]::Match($script:runtime, '(?s)ts_title\(\)\s*\{.*?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match '\[ -t 1 \]'
    }

    It 'the guard the PowerShell half uses is still there to match' {
        # If that check ever leaves terminals.ps1, these two halves have drifted
        # and the shell one is alone again.
        $terminals = [System.IO.File]::ReadAllText(
            (Join-Path (Split-Path $PSScriptRoot -Parent) 'terminals.ps1'),
            [System.Text.UTF8Encoding]::new($false))
        $terminals | Should -Match 'IsOutputRedirected'
    }
}

Describe 'an apply prints its banner once, not twice' {
    It 'the pwsh-side live reload is skipped for a non-interactive host' {
        # `tstyles <style>` from zsh/bash runs the generated tstyles-cli.ps1 in a
        # one-shot pwsh process that exits immediately, so dot-sourcing the
        # style's profile.ps1 to "live reload the prompt in THIS shell" reloads
        # nothing -- and printed the style's whole ASCII banner. The shell
        # function then re-sourced the staged prompt.sh to swap the prompt for
        # real, printing it a SECOND time. Two banners per apply, for every zsh
        # and bash user.
        #
        # $TStylesNoAutoLoad is the signal the shim already sets. Both apply
        # doors -- `tstyles <name>` and the picker's confirm -- now ask
        # Test-ShouldLiveReloadPrompt with it, because this half being fixed
        # inline while the picker asked a gate that could not see the flag is
        # exactly how the second banner survived on the other door. The truth
        # table lives in tests/Test-ShouldLiveReloadPrompt.Tests.ps1; what is
        # pinned here is that BOTH doors feed the flag into it.
        InModuleScope TerminalStyles {
            foreach ($name in 'Apply-StyleNonWT', 'Invoke-TerminalStyle') {
                $calls = @((Get-Command $name).ScriptBlock.Ast.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -eq 'Test-ShouldLiveReloadPrompt' }, $true))
                @($calls).Count | Should -BeGreaterThan 0 -Because "$name must ask the shared gate"
                foreach ($c in $calls) {
                    $c.Extent.Text | Should -Match 'TStylesNoAutoLoad' `
                        -Because "$name must pass the shim's own signal"
                }
            }
            Test-ShouldLiveReloadPrompt -IsPwshTarget $true -ProfilePresent $true -AutoLoadSuppressed $true |
                Should -BeFalse -Because 'and the gate must act on it'
        }
    }

    It 'the shim still sets that signal' {
        # The shim is a here-string in terminals.ps1, not inside the shell-init
        # function, so it has to be read from the file.
        $terminals = [System.IO.File]::ReadAllText(
            (Join-Path (Split-Path $PSScriptRoot -Parent) 'terminals.ps1'),
            [System.Text.UTF8Encoding]::new($false))
        $terminals | Should -Match 'TStylesNoAutoLoad' `
            -Because 'the gate above is inert if the generated shim stops setting it'
    }
}

Describe 'the `tstyles` wrapper re-sources the prompt without writing to a capture' {
    # ts_load has gated on `[ -t 1 ]` since 0.8.21 and ts_title carries the same
    # test; the third writer of the same bytes -- the wrapper's live reload --
    # did not. Nine of the sixteen styles printf an ASCII banner at prompt.sh
    # top level, so `tstyles eva > log` put 515 bytes of ANSI box in the log,
    # directly under the PowerShell half's own line about there being no
    # terminal to repaint.
    #
    # TWO assertions per shell, and both are load-bearing. The obvious repair --
    # wrap the source in `if [ -t 1 ]; then ... fi` -- passes the first and
    # breaks the feature: only the wrapper's fd 1 is redirected, the shell
    # around it is still interactive and still painting PS1 on the tty, and
    # swapping that live is the only reason this wrapper exists. Measured in
    # real bash and real zsh: that variant loses the swap in both.

    It 'bash: a redirected apply writes no escape bytes and still swaps the prompt' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        $sb  = script:New-ApplySandbox -Name 'apply-bash'
        $cap = Join-Path $sb.Root 'captured.txt'
        $rc  = Join-Path $sb.Root 'rc.sh'
        # The rc exits at the end for the reason the idempotency test above
        # gives: util-linux's `script -c` hands the shell the pty as stdin, so
        # an interactive shell left at a prompt would hang CI.
        [System.IO.File]::WriteAllText($rc, @"
export TSTYLES_DATA='$($sb.Data)'
PATH='$($sb.Bin)':"`$PATH"
. '$($script:repoRoot)/shell/tstyles.sh'
tstyles eva > '$cap'
case "`${PS1-}" in *PILOT*) echo 'TSPROBE-SWAPPED' ;; *) echo 'TSPROBE-NOT-SWAPPED' ;; esac
exit
"@)
        # macOS ships bash 3.2, where long options must precede short ones.
        $w    = script:New-PtyWrapper -Dir $sb.Root -Name 'w' -Exec "exec bash --init-file '$rc' -i"
        $log  = Join-Path $sb.Root 'log'
        $text = script:Invoke-UnderPty -Command $w -LogPath $log

        [System.IO.File]::Exists($cap) | Should -BeTrue -Because 'the apply must have run at all'
        $captured = [System.IO.File]::ReadAllText($cap)

        # The stub CLI, not a real pwsh: without this a capture that is empty
        # because the wrapper never ran would satisfy every assertion below.
        $captured | Should -Match 'Style applied: eva' -Because 'the stub CLI must be the one that ran'

        $captured | Should -Not -Match ([char]27) `
            -Because 'a redirected apply must put no escape bytes in the capture'
        $captured | Should -Not -Match 'ANTA BAKA' `
            -Because "the style's banner belongs on the terminal, not in the user's file"
        $text | Should -Match 'TSPROBE-SWAPPED' `
            -Because 'the live prompt swap is the only reason this wrapper exists'
    }

    It 'zsh: the same, in the other shell the wrapper serves' -Skip:(-not ($script:HasZsh -and $script:HasScript)) {
        $sb   = script:New-ApplySandbox -Name 'apply-zsh'
        $cap  = Join-Path $sb.Root 'captured.txt'
        $zdot = $sb.Root
        [System.IO.File]::WriteAllText((Join-Path $zdot '.zshrc'), @"
export TSTYLES_DATA='$($sb.Data)'
PATH='$($sb.Bin)':"`$PATH"
. '$($script:repoRoot)/shell/tstyles.sh'
tstyles eva > '$cap'
case "`${PS1-}" in *PILOT*) echo 'TSPROBE-SWAPPED' ;; *) echo 'TSPROBE-NOT-SWAPPED' ;; esac
exit
"@)
        # -d suppresses the global rc files, so only the .zshrc above runs.
        $w    = script:New-PtyWrapper -Dir $sb.Root -Name 'wz' `
                    -Exec "ZDOTDIR='$zdot'; export ZDOTDIR`nexec zsh -d -i"
        $log  = Join-Path $sb.Root 'log'
        $text = script:Invoke-UnderPty -Command $w -LogPath $log

        [System.IO.File]::Exists($cap) | Should -BeTrue -Because 'the apply must have run at all'
        $captured = [System.IO.File]::ReadAllText($cap)

        # The stub CLI, not a real pwsh: without this a capture that is empty
        # because the wrapper never ran would satisfy every assertion below.
        $captured | Should -Match 'Style applied: eva' -Because 'the stub CLI must be the one that ran'

        $captured | Should -Not -Match ([char]27) `
            -Because 'a redirected apply must put no escape bytes in the capture'
        $captured | Should -Not -Match 'ANTA BAKA'
        $text | Should -Match 'TSPROBE-SWAPPED' `
            -Because 'the live prompt swap is the only reason this wrapper exists'
    }

    It 'an UNredirected apply still prints the banner on the terminal' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        # The control. A guard written so it also mutes the tty would satisfy
        # both assertions above and take the feature with it.
        $sb = script:New-ApplySandbox -Name 'apply-tty'
        $rc = Join-Path $sb.Root 'rc.sh'
        [System.IO.File]::WriteAllText($rc, @"
export TSTYLES_DATA='$($sb.Data)'
PATH='$($sb.Bin)':"`$PATH"
. '$($script:repoRoot)/shell/tstyles.sh'
tstyles eva
exit
"@)
        $w    = script:New-PtyWrapper -Dir $sb.Root -Name 'w' -Exec "exec bash --init-file '$rc' -i"
        $log  = Join-Path $sb.Root 'log'
        $text = script:Invoke-UnderPty -Command $w -LogPath $log
        $text | Should -Match 'Style applied: eva' -Because 'the stub CLI must be the one that ran'
        $text | Should -Match 'ANTA BAKA' `
            -Because 'on a real terminal the apply still shows the style it applied'
    }
}

Describe 'a POSIX sh gets the palette and keeps its own prompt' {
    # `_ts_shell` is computed as zsh | bash | sh and every consumer asked only
    # "is it zsh", so 'sh' took the arm written for bash. That arm is
    # bash-specific twice over: ts_prompt_expand's ${var//from/to} is not POSIX
    # and is a hard error in dash, and the placeholders expand to bash's PS1
    # backslash escapes, which no POSIX sh decodes.
    #
    # `tstyles shell-init` routes exactly these shells into ~/.profile:
    # $loginShell is `if ($env:SHELL -match 'zsh') {'zsh'} else {'bash'}`, so
    # SHELL=/bin/dash resolves to 'bash' and takes that branch. A dash login
    # shell then printed the palette, the title and the style's whole banner,
    # then "Bad substitution", and was left with an EMPTY PS1 -- no prompt at
    # all, where dash's own is "$ ". ksh93 has ${//} and so printed no error,
    # just the raw bash escapes as visible text.
    #
    # Both call sites are covered in one session: shell startup (ts_load) and
    # the `tstyles` wrapper's live reload, which fires again per apply.

    It 'dash reports itself as sh rather than pretending to be bash' -Skip:(-not $script:HasDash) {
        # Pins that the branch exists and is taken; everything below is about
        # what the runtime then does with that answer.
        $out = script:Invoke-Shell -Shell 'dash' -Script @"
. '$($script:repoRoot)/shell/tstyles.sh' 2>/dev/null
echo "SHELLIS=[`$_ts_shell]"
"@
        $out | Should -Match 'SHELLIS=\[sh\]'
    }

    It 'a real login dash gets no error and keeps its own prompt, at startup and on apply' -Skip:(-not ($script:HasDash -and $script:HasScript)) {
        # The sandbox stages sober and the stub swaps it for eva, so the hash
        # gate opens and the wrapper really does re-source -- otherwise this
        # would measure the startup path twice and call it two call sites.
        $sb = script:New-ApplySandbox -Name 'posix-dash'

        # The real registration shape: the loader block in ~/.profile, which is
        # the file shell-init writes for this layout and the file a login dash
        # reads. The probes and the exit live in that same file because BSD and
        # util-linux `script` disagree about what the shell's stdin is.
        [System.IO.File]::WriteAllText((Join-Path $sb.Home '.profile'), @"
# ===== TerminalStyles BEGIN =====
if [ -r '$($script:repoRoot)/shell/tstyles.sh' ]; then . '$($script:repoRoot)/shell/tstyles.sh'; fi
# ===== TerminalStyles END =====
# The stub goes on PATH HERE, not in the wrapper: a login shell reads
# /etc/profile first, and macOS's runs path_helper, which rebuilds PATH
# and moves any prepended directory behind /usr/local/bin. Set it after
# that and the wrapper cannot reach a real pwsh.
PATH='$($sb.Bin)':"`$PATH"; export PATH
echo "TSPROBE-A PS1=[`$PS1]"
tstyles eva
echo "TSPROBE-B PS1=[`$PS1]"
exit
"@)
        $w = script:New-PtyWrapper -Dir $sb.Root -Name 'wd' -Exec (@(
                "HOME='$($sb.Home)'; export HOME"
                "TSTYLES_DATA='$($sb.Data)'; export TSTYLES_DATA"
                'exec dash -l -i'
             ) -join "`n")
        $log  = Join-Path $sb.Root 'log'
        $text = script:Invoke-UnderPty -Command $w -LogPath $log

        # The palette is the terminal's, not the shell's, so it must still be
        # applied -- otherwise this would pass by having disabled the runtime.
        $text | Should -Match '\]4;0;#000000' `
            -Because 'a POSIX sh still gets the colours; only the prompt cannot carry over'

        # And the apply must really have gone through the stub, or the wrapper
        # half below is measured against a command that never ran.
        $text | Should -Match 'Style applied: eva' `
            -Because 'the stub CLI must be the one that ran'

        ([regex]::Matches($text, 'Bad substitution')).Count | Should -Be 0 `
            -Because 'ts_prompt_expand is zsh/bash syntax and must not be run by a POSIX sh'

        $probes = @([regex]::Matches($text, 'TSPROBE-(?:A|B) PS1=\[(?<p>[^\]\r\n]*)\]') |
                    ForEach-Object { $_.Groups['p'].Value })
        $probes.Count | Should -Be 2 -Because "both probes must report; the log was: $text"
        foreach ($p in $probes) {
            # Empty is the defect: ts_prompt_apply installed the dead
            # substitution's output, so dash had no prompt at all.
            $p | Should -Not -BeNullOrEmpty `
                -Because 'the runtime must not leave a POSIX sh with no prompt at all'
            # And a backslash is the OTHER half of it: every ts_c colour in a
            # bash template starts `\[`, which is what ksh93 painted as text.
            $p | Should -Not -Match '\\' `
                -Because 'and must not hand it a bash prompt template it cannot decode'
        }
    }

    It 'bash reading the same block still gets the full styled prompt' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        # The control for the guard above. Written as a test of the shell that
        # is running rather than of _ts_shell, it would mute bash too.
        $sb = script:New-ApplySandbox -Name 'posix-bash-control'
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'styles/eva/prompt.sh') `
                  -Destination (Join-Path $sb.Data 'current-prompt.sh') -Force
        $rc = Join-Path $sb.Root 'rc.sh'
        [System.IO.File]::WriteAllText($rc, @"
export TSTYLES_DATA='$($sb.Data)'
. '$($script:repoRoot)/shell/tstyles.sh'
echo "TSPROBE-A PS1=[`$PS1]"
exit
"@)
        $w    = script:New-PtyWrapper -Dir $sb.Root -Name 'wb' -Exec "exec bash --init-file '$rc' -i"
        $log  = Join-Path $sb.Root 'log'
        $text = script:Invoke-UnderPty -Command $w -LogPath $log

        $text | Should -Match 'ANTA BAKA' -Because 'bash still gets the banner'
        # Lazy across everything, because the template itself is full of `\]`.
        $text | Should -Match 'TSPROBE-A PS1=\[[\s\S]*?PILOT' `
            -Because "bash still gets the style's prompt template"
    }
}

Describe 'the palette replay in WezTerm per-tab mode' {
    # In per-tab mode every tab wears its own style through the generated Lua
    # module, so a new shell replaying current-style.osc (the LAST applied
    # style's palette) would paint that style over a tab that should wear
    # another. The runtime keys on the per-tab marker under the data root plus
    # WEZTERM_PANE; either one alone must still replay, because the marker
    # outlives a switch to another terminal and WEZTERM_PANE exists before any
    # per-tab module does. pwsh asks the same (Test-WezTermPerTabShell).
    #
    # Driven through a real pty (ts_load returns early without one) with a
    # sentinel palette, so the assertion is on bytes the shell really wrote.
    # The marker is written where the PowerShell side names it for this data
    # root (Get-WezTermTabMarkerPath), never at a name retyped here, so the
    # shell half and the PowerShell half cannot drift apart.
    BeforeAll {
        function script:Invoke-ReplayProbe {
            param([string]$Shell, [bool]$Pane, [bool]$Marker)
            $name = 'replay-' + [guid]::NewGuid().Guid.Substring(0, 8)
            $root = Join-Path $TestDrive $name
            $data = Join-Path $root 'data'
            New-Item -ItemType Directory -Path $data -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $data 'current-style.osc'), 'XYZ')
            $markerPath = InModuleScope TerminalStyles -Parameters @{ Data = $data } {
                param($Data)
                $saved = $script:TStylesDataRoot
                try { $script:TStylesDataRoot = $Data; Get-WezTermTabMarkerPath } finally { $script:TStylesDataRoot = $saved }
            }
            if ($Marker) { [System.IO.File]::WriteAllText($markerPath, '') }
            $paneLine = if ($Pane) { "export WEZTERM_PANE=3" } else { "unset WEZTERM_PANE" }
            $rcText = "export TSTYLES_DATA='$data'`n$paneLine`n. '$($script:runtime)'`nexit`n"
            if ($Shell -eq 'bash') {
                $rc = Join-Path $root 'rc.sh'
                [System.IO.File]::WriteAllText($rc, $rcText)
                $exec = "exec bash --init-file '$rc' -i"
            } else {
                $zdot = Join-Path $root 'zdot'
                New-Item -ItemType Directory -Path $zdot -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $zdot '.zshrc'), $rcText)
                $exec = "ZDOTDIR='$zdot'; export ZDOTDIR`nexec zsh -d -i"
            }
            $w = script:New-PtyWrapper -Dir $root -Name 'w' -Exec $exec
            return script:Invoke-UnderPty -Command $w -LogPath (Join-Path $root 'log')
        }
    }

    It 'bash: skips the replay in a WezTerm pane once a per-tab module exists' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'bash' -Pane $true -Marker $true | Should -Not -Match 'XYZ'
    }
    It 'bash: still replays in WezTerm without the marker' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'bash' -Pane $true -Marker $false | Should -Match 'XYZ'
    }
    It 'bash: still replays outside WezTerm with the marker' -Skip:(-not ($script:HasBash -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'bash' -Pane $false -Marker $true | Should -Match 'XYZ'
    }
    It 'zsh: skips the replay in a WezTerm pane once a per-tab module exists' -Skip:(-not ($script:HasZsh -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'zsh' -Pane $true -Marker $true | Should -Not -Match 'XYZ'
    }
    It 'zsh: still replays in WezTerm without the marker' -Skip:(-not ($script:HasZsh -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'zsh' -Pane $true -Marker $false | Should -Match 'XYZ'
    }
    It 'zsh: still replays outside WezTerm with the marker' -Skip:(-not ($script:HasZsh -and $script:HasScript)) {
        script:Invoke-ReplayProbe -Shell 'zsh' -Pane $false -Marker $true | Should -Match 'XYZ'
    }
}
