# tstyles.sh -- TerminalStyles runtime for zsh and bash.
#
# Sourced from ~/.zshrc / ~/.bashrc by the loader block that
# `tstyles shell-init` writes. Two jobs:
#
#   1. Re-emit the applied style's colors, so a new tab/window comes up in the
#      style instead of the terminal's own defaults. The colors are an OSC
#      packet written by the PowerShell side at apply time; replaying it here
#      costs one `cat` and no subprocess.
#   2. Source the applied style's prompt (styles/<name>/prompt.sh, staged as
#      current-prompt.sh) and wire it into PS1/PROMPT.
#
# Deliberately does NOT invoke pwsh: this runs on every interactive shell
# start, and paying PowerShell's startup cost there would be felt on every new
# tab. Everything needed is precomputed on disk by the apply.
#
# Portability: POSIX-ish shell, with the two shells' differences isolated in
# ts_c / ts_prompt_apply below. Sourced by both, so no bashisms outside those.
# A third shell can still reach this file -- `tstyles shell-init` registers the
# loader in ~/.profile, which a dash or ksh login shell reads -- and there job 2
# is not portable at all: ts_prompt_expand is bash/zsh syntax and the templates
# are bash's PS1 escapes. So a POSIX sh gets job 1 and stops: colours, and its
# own prompt. ts_prompt_load is where that is decided.
#
# EVERY ambient read below uses ${VAR-}, never a bare $VAR. This file is sourced
# from the user's rc file, so it inherits whatever shell options that rc has
# already set -- and under `set -u` (nounset) an unset parameter is an ERROR, not
# an empty string. The two shells then fail differently and both fail badly:
# bash aborts the enclosing compound command and keeps going, so the file loads
# HALF of itself (ts_c/ts_x are never defined, and the next four reads error in
# turn); zsh aborts the whole `source` on the first one, so nothing is defined at
# all -- not even the `tstyles` command. `${VAR-}` costs nothing when nounset is
# off and is the difference between the runtime working and a wall of
# "unbound variable" on every new tab. Wrapping the body in `set +u` instead
# would be wrong: this file is sourced, so the option change would leak into the
# user's own shell.

# --- Data root -------------------------------------------------------------
# Mirrors Get-TStylesDataRoot in tstyles.ps1 -- keep in sync.
if [ -z "${TSTYLES_DATA-}" ]; then
    # `command` skips the user's aliases and functions: a `uname` of their own must
    # not choose the data root. (OSTYPE is set by bash and zsh; this is the
    # fallback for a POSIX sh.)
    case "${OSTYPE:-$(command uname -s)}" in
        darwin*|Darwin) TSTYLES_DATA="$HOME/Library/Application Support/TerminalStyles" ;;
        *)      TSTYLES_DATA="${XDG_DATA_HOME:-$HOME/.local/share}/TerminalStyles" ;;
    esac
fi

# --- Shell identification --------------------------------------------------
# Set once, so the per-prompt path does no detection work.
if [ -n "${ZSH_VERSION-}" ]; then
    _ts_shell='zsh'
elif [ -n "${BASH_VERSION-}" ]; then
    _ts_shell='bash'
else
    _ts_shell='sh'
fi

# --- Color helpers ---------------------------------------------------------
# ts_c <r;g;b>  -> a 24-bit foreground color, wrapped so the shell does not
#                  count it toward the prompt's visible width.
# ts_x          -> reset, likewise wrapped.
#
# The wrapping is not cosmetic. Both shells compute the cursor column from the
# prompt string; an unwrapped escape sequence is counted as printable, so the
# shell thinks the prompt is ~20 columns wider than it is and redraw goes
# wrong -- long command lines wrap early and Ctrl-R / history recall paint over
# the prompt. zsh marks non-printing spans with %{...%}, bash with \[...\].
#
# The ESC byte itself also differs: bash expands \033 (octal) inside PS1, but
# zsh does not expand backslash escapes in PROMPT, so zsh needs a literal ESC.
if [ "${_ts_shell-}" = 'zsh' ]; then
    ts_c() { printf '%%{\033[38;2;%sm%%}' "$1"; }
    ts_x() { printf '%%{\033[0m%%}'; }
else
    ts_c() { printf '\\[\\033[38;2;%sm\\]' "$1"; }
    ts_x() { printf '\\[\\033[0m\\]'; }
fi

# ts_cs / ts_xs -- the same colors, but safe INSIDE a command substitution that
# the prompt re-evaluates every time (ts_git_branch).
#
# bash decodes the backslash escapes in PS1 once, when it parses the prompt, and
# only then performs command substitution -- so a `\[` or `\033` produced by
# ts_c at that point arrives too late to be decoded and prints as literal text.
# What bash accepts post-expansion is the raw bytes it would have decoded to:
# \001 and \002 around a real ESC. zsh re-scans substitution output for prompt
# escapes under PROMPT_SUBST, so there %{...%} still works and these match ts_c.
if [ "${_ts_shell-}" = 'zsh' ]; then
    ts_cs() { printf '%%{\033[38;2;%sm%%}' "$1"; }
    ts_xs() { printf '%%{\033[0m%%}'; }
else
    ts_cs() { printf '\001\033[38;2;%sm\002' "$1"; }
    ts_xs() { printf '\001\033[0m\002'; }
fi

# ts_raw <r;g;b> / ts_rawx -- unwrapped, for banner text printed with printf.
# A banner is ordinary output, not part of the prompt, so it must NOT carry the
# non-printing markers (they would show up literally).
ts_raw()  { printf '\033[38;2;%sm' "$1"; }
ts_rawx() { printf '\033[0m'; }

# --- Prompt placeholders ---------------------------------------------------
# A style writes its prompt as a template containing {CWD}, {LEAF} and {NL}.
# Those expand to each shell's OWN prompt escapes rather than to a value
# captured at load time, so the prompt tracks the directory without a subshell
# per command -- and, more importantly, without us having to escape whatever
# characters a path happens to contain. A path holding a '%' would otherwise be
# reinterpreted by zsh as a prompt escape, and a '\' by bash.
#
# The one exception is {LEAF} in bash, where the two shells' escapes do not
# agree and the placeholder becomes a command substitution instead -- see
# ts_leaf. It is still evaluated per prompt rather than captured, and bash does
# not re-scan what a substitution returns, so neither property above is lost.
#
# Substitution uses ${var//from/to} rather than sed: it needs no subprocess (this
# runs on every shell start), and it cannot be confused by the template's own
# punctuation -- several banners and prompts contain '|', which would collide
# with a sed s|…|…| delimiter.
ts_prompt_expand() {
    _ts_tpl="$1"
    if [ "${_ts_shell-}" = 'zsh' ]; then
        _ts_cwd='%~'      # full path, ~-abbreviated
        _ts_leaf='%1~'    # last component only
        _ts_user='%n'
        _ts_host='%m'
    else
        _ts_cwd='\w'
        # NOT '\W'. bash's \W and zsh's %1~ are not the same escape: at a
        # single-component absolute path %1~ keeps the leading slash ('/tmp')
        # and \W drops it ('tmp'). {LEAF} is this project's own placeholder and
        # has to mean one thing, so bash is the leg that moves -- the
        # PowerShell half and the parity harness are both fitted to %1~. Same
        # mechanism as {GITBRANCH} below: a command substitution bash re-runs
        # on every prompt.
        _ts_leaf='$(ts_leaf)'
        _ts_user='\u'
        _ts_host='\h'
    fi
    # A literal newline for {NL}: bash expands \n inside PS1, zsh does not, so
    # carrying the real character keeps one template working for both.
    _ts_nl='
'
    _ts_tpl="${_ts_tpl//\{CWD\}/$_ts_cwd}"
    _ts_tpl="${_ts_tpl//\{LEAF\}/$_ts_leaf}"
    _ts_tpl="${_ts_tpl//\{USER\}/$_ts_user}"
    _ts_tpl="${_ts_tpl//\{HOST\}/$_ts_host}"
    _ts_tpl="${_ts_tpl//\{NL\}/$_ts_nl}"
    _ts_tpl="${_ts_tpl//\{GITBRANCH\}/\$(ts_git_branch)}"
    printf '%s' "$_ts_tpl"
}

ts_leaf() {
    # zsh's %1~ for bash: the ~-abbreviated path's last component, except where
    # abbreviating leaves only one, which zsh prints whole ('~', '/tmp', '/').
    # Evaluated fresh on every prompt, like ts_git_branch, so the directory
    # still reaches the prompt as a value bash produces rather than as text
    # captured at load time. bash decodes PS1's backslash escapes BEFORE
    # command substitution, so a path containing '\W' or '\[' arrives too late
    # to be decoded and prints literally -- the same property ts_cs relies on.
    _ts_lp="${PWD-}"
    if [ -n "${HOME-}" ]; then
        case "$_ts_lp" in
            "$HOME")   printf '~'; return 0 ;;
            "$HOME"/*) _ts_lp="~${_ts_lp#"$HOME"}" ;;
        esac
    fi
    case "${_ts_lp#/}" in
        */*) printf '%s' "${_ts_lp##*/}" ;;
        *)   printf '%s' "$_ts_lp" ;;
    esac
}

ts_git_branch() {
    # " (branch)" for a git worktree, empty otherwise. Evaluated fresh on every
    # prompt, so it has to stay cheap and silent: --abbrev-ref is a single
    # rev-parse with no object reads, and all output is discarded on failure so
    # a non-repo directory prints nothing rather than a git error.
    _ts_b=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || return 0
    [ -n "$_ts_b" ] || return 0

    # zsh re-scans this output for prompt escapes under PROMPT_SUBST, and git
    # permits '%' in a branch name -- so a branch called 100%done rendered as
    # "100", the CURRENT DIRECTORY (%d), then "one", and a '%(' swallowed the
    # rest of the prompt as a malformed ternary. Doubling makes each '%'
    # literal. bash does no such re-scan, so it is left alone there.
    if [ "${_ts_shell-}" = 'zsh' ]; then
        # The backslash matters: an unescaped % is a zsh glob pattern and
        # ${b//%/%%} appends rather than replaces (verified: 100%done ->
        # 100%done%%). ${b//\%/%%} is correct in both zsh and bash.
        _ts_b="${_ts_b//\%/%%}"
    fi
    # Only gitbash's prompt.sh sets these, and it sets both before this can run.
    # Defaulted anyway: a template carrying {GITBRANCH} reaches this function
    # from whatever style is staged, and an uncolored branch is a better answer
    # than an error inside the prompt of every command.
    printf ' %s(%s)%s' "${_ts_git_open-}" "$_ts_b" "${_ts_git_close-}"
}

ts_prompt_apply() {
    # Install $1 (an already-expanded template) as the shell's prompt.
    if [ "${_ts_shell-}" = 'zsh' ]; then
        # PROMPT_SUBST lets $(ts_git_branch) re-run on each prompt; without it
        # zsh would show the command substitution literally. It cannot expand
        # anything from the filesystem: the directory reaches the prompt as the
        # %~ escape, never as interpolated text.
        setopt PROMPT_SUBST
        PROMPT="$1"
    else
        PS1="$1"
    fi
}

ts_title() {
    # OSC 0 sets both the window and tab title. Interactive shells only -- a
    # script writing escape bytes into a redirected stdout would corrupt it.
    # Same two conditions as ts_load: interactive AND stdout really a terminal.
    # A title escape written into a redirected stdout corrupts it exactly as the
    # palette packet does, and `tstyles <style>` re-sources the prompt (which
    # calls this) outside ts_load's guard.
    case "$-" in *i*) [ -t 1 ] && printf '\033]0;%s\007' "$1" ;; esac
    return 0
}

ts_prompt_load() {
    # The ONE place the staged prompt is sourced. Both callers -- ts_load at
    # shell startup and the `tstyles` wrapper's live reload -- go through here,
    # because each of the two rules below was missing from one of them.
    #
    # 1. zsh and bash only. `_ts_shell` has three values and everything else in
    #    this file distinguishes two, so a POSIX sh took the arm written for
    #    bash: ts_prompt_expand's ${var//from/to} is not POSIX and is a hard
    #    error in dash, and the placeholders expand to bash's PS1 backslash
    #    escapes, which no POSIX sh decodes. A dash login shell reading the
    #    loader from ~/.profile printed the palette, the title and the style's
    #    whole banner, then "Bad substitution", and was left with an EMPTY PS1
    #    -- no prompt at all, where dash's own is "$ ". ksh93 printed the raw
    #    escapes as visible text. The palette is the terminal's rather than the
    #    shell's, so it still applies; the prompt is the half that cannot.
    [ "${_ts_shell-}" != 'sh' ] || return 0
    [ -r "$TSTYLES_DATA/current-prompt.sh" ] || return 0

    # 2. Banner bytes follow fd 1. Nine of the sixteen styles printf an ASCII
    #    banner at the top of prompt.sh, and `tstyles eva > log` redirects only
    #    the wrapper's stdout -- so 515 bytes of ANSI box landed in the
    #    capture, directly under the PowerShell half's own sentence about there
    #    being no terminal to repaint. The source itself must still happen:
    #    the shell around that redirect is still interactive and still painting
    #    PS1/PROMPT on the tty, and swapping it live is the only reason the
    #    wrapper exists. So redirect the banner, not the reload.
    if [ -t 1 ]; then
        . "$TSTYLES_DATA/current-prompt.sh"
    else
        . "$TSTYLES_DATA/current-prompt.sh" >/dev/null
    fi
}

# --- Startup ---------------------------------------------------------------
ts_load() {
    # Non-interactive shells get nothing: no colors, no prompt, no output. This
    # is what keeps `ssh host command`, scp, and rsync safe -- they break if a
    # shell writes anything unexpected to stdout at startup.
    case "$-" in
        *i*) ;;
        *) return 0 ;;
    esac

    # ...and neither does an interactive shell whose stdout is NOT a terminal.
    # `$-` says the shell is interactive; it says nothing about where fd 1 goes.
    # `zsh -ic 'cmd'` sets the i flag with stdout on a pipe, which is the shape
    # every editor and IDE uses to learn a user's real PATH -- and it got the
    # OSC palette and the style's whole ASCII banner glued to the front of the
    # captured value. Measured: 14 bytes without the runtime, 854 with it, and
    # the result unusable as a path.
    #
    # The PowerShell half of this project has always checked
    # [Console]::IsOutputRedirected before emitting a packet (terminals.ps1,
    # lib/applystyle.ps1) and says so on screen. The shell half never did.
    #
    # Nothing is lost by returning here: a shell whose stdout is redirected
    # never displays the prompt this would set. (One whose rc file redirects
    # fd 1 only while it runs does. It gets the prompt at its next apply, or
    # when this file is sourced again.) The `tstyles` wrapper counts on this
    # line too: it sources this file with stdout on /dev/null to get the
    # functions and nothing else.
    [ -t 1 ] || return 0

    # Once per shell: the palette and the banner. shell-init registers the same
    # loader into BOTH ~/.bashrc and ~/.bash_profile -- .bash_profile because
    # macOS Terminal.app starts bash as a login shell and never reads .bashrc.
    # But the widespread convention is for .bash_profile to source .bashrc, and
    # then both fire: the palette was re-emitted and the style's whole ASCII
    # banner printed TWICE on every new window. Set after the interactivity
    # check, so a non-interactive shell that returned above does not poison a
    # later interactive load in the same process.
    #
    # A second load still puts the style's prompt back, quietly. The first load
    # may have been followed by something that replaced PS1/PROMPT (a framework
    # the user's rc loads after this block, say), and sourcing the runtime again
    # is how they ask for the style back. No banner: it was printed already.
    if [ -n "${_ts_loaded-}" ]; then
        ts_prompt_load >/dev/null
        return 0
    fi
    _ts_loaded=1

    # 1. Colors. The packet was rendered at apply time. Not in a WezTerm pane
    # once a per-tab module exists (the marker): every tab wears its own style
    # there, and replaying the LAST applied style's palette would paint it over
    # a tab that should wear another. Either condition alone still replays.
    if [ -r "$TSTYLES_DATA/current-style.osc" ]; then
        if [ -n "${WEZTERM_PANE-}" ] && [ -e "$TSTYLES_DATA/wezterm-pertab" ]; then
            :
        else
            # `command` skips the user's `cat` alias or function: this runs in
            # their shell on every new tab, and whatever they made `cat` into
            # is not a file reader.
            command cat "$TSTYLES_DATA/current-style.osc"
        fi
    fi

    # 2. Prompt + banner.
    ts_prompt_load
}

# --- Change detection for the wrapper ---------------------------------------
# _ts_sums sets _ts_sum_rt, _ts_sum_pr and _ts_sum_rec to "<crc> <size>" for the
# staged runtime, prompt and apply record, each empty when its file is missing
# or cksum is not there. One cksum call, not one per file: it runs twice on
# every `tstyles` command.
#
# `command` skips a `cksum` the user defined or aliased. cksum is POSIX, so it
# is on every macOS and Linux where shasum or md5sum may not be; only a change
# matters here, not the algorithm. The path is the REST of each output line, so
# the data root's space (macOS's "Application Support") survives. Each file is
# matched by its name's suffix, not by its position, since a missing file drops
# its line.
_ts_sums() {
    _ts_sum_rt=''
    _ts_sum_pr=''
    _ts_sum_rec=''
    # IFS=' ' on the read itself: this runs in the user's shell, and an rc that
    # sets IFS to a newline (a common idiom) would make `read` leave the whole
    # line in the first name, every sum empty, and the fail-open reload fire on
    # every command. The assignment prefix is scoped to `read`, so nothing leaks.
    while IFS=' ' read -r _ts_k _ts_z _ts_f; do
        case "$_ts_f" in
            */tstyles.sh) _ts_sum_rt="$_ts_k $_ts_z" ;;
            */current-prompt.sh) _ts_sum_pr="$_ts_k $_ts_z" ;;
            */current-style.json) _ts_sum_rec="$_ts_k $_ts_z" ;;
        esac
    done <<_TS_SUMS_EOF_
$(command cksum "$TSTYLES_DATA/tstyles.sh" "$TSTYLES_DATA/current-prompt.sh" "$TSTYLES_DATA/current-style.json" 2>/dev/null)
_TS_SUMS_EOF_
    unset _ts_k _ts_z _ts_f
}

# --- The `tstyles` command for non-PowerShell shells ------------------------
# TerminalStyles is a PowerShell module, so the CLI runs in pwsh either way.
# What this wrapper adds is the live reload: the pwsh subprocess shares this
# terminal's tty, so its OSC output retints the window immediately, but a
# prompt it stages can only reach THIS shell if we re-source it afterwards.
# Without that, `tstyles eva` would recolor the window and leave the old prompt
# until the next tab.
tstyles() {
    _ts_exe=''
    for _ts_c in pwsh pwsh-preview; do
        if command -v "$_ts_c" >/dev/null 2>&1; then _ts_exe="$_ts_c"; break; fi
    done
    if [ -z "$_ts_exe" ]; then
        # The remedy is platform-specific and this file is sourced on Linux as
        # much as on macOS -- the data root a few lines up derives an XDG path
        # for exactly that host, and then this line told them to run Homebrew.
        #
        # `command uname -s` again rather than a variable from the data-root branch:
        # that branch runs only when TSTYLES_DATA is unset (the documented
        # sandbox seam), so there is nothing to reuse. It stays INSIDE this
        # branch on purpose. Hoisting it to file scope would put a subprocess
        # in every interactive shell start, which this file's header exists to
        # avoid; here it is a cold path, reached once, when the CLI cannot run
        # at all.
        case "$(command uname -s)" in
            Darwin)
                printf 'tstyles: PowerShell not found. Install it with: brew install powershell\n' >&2
                ;;
            *)
                printf 'tstyles: PowerShell not found. Install it from your package manager, or see https://aka.ms/powershell\n' >&2
                ;;
        esac
        return 127
    fi
    if [ ! -r "$TSTYLES_DATA/tstyles-cli.ps1" ]; then
        printf 'tstyles: not initialised. Run this once from pwsh:  tstyles shell-init\n' >&2
        return 1
    fi

    # Fingerprint the three staged files before the call, so we can tell what
    # the call did to them (see the reload rules below).
    _ts_sums
    _ts_b_rt=$_ts_sum_rt
    _ts_b_pr=$_ts_sum_pr
    _ts_b_rec=$_ts_sum_rec

    "$_ts_exe" -NoProfile -File "$TSTYLES_DATA/tstyles-cli.ps1" "$@"
    _ts_rc=$?

    # Bring this shell up to date with what the call staged, so `tstyles eva`
    # recolors the window AND swaps the prompt without waiting for a new tab.
    # Nothing is reloaded unless a staged file changed: every read-only
    # subcommand -- list, current, help, font with no argument -- also exits 0,
    # and re-sourcing the prompt reprints the style's whole ASCII banner, so
    # `tstyles list` painted one above the listing every single time.
    #
    # The sums see only what changed while THIS call ran: what another tab's
    # command staged before it is not a change here, though this shell never
    # sourced it. So one changed file means taking both halves:
    #
    #   1. The staged runtime, whichever file changed. Its helpers are what every
    #      prompt.sh calls, and sourcing it only when ITS sum changed ran a new
    #      prompt.sh on a tab's old helpers ("command not found: ts_...").
    #      With stdout on /dev/null, so ts_load returns at its terminal check and
    #      this only redefines functions. Anything more would be wrong here: in
    #      a shell whose startup load returned at that check (an rc file that
    #      redirects fd 1 while it runs), this is the FIRST load, and `tstyles
    #      list` would print the banner, the palette and the title.
    #   2. The prompt. WITH its banner when current-style.json changed: that is
    #      the record every apply rewrites, a re-apply of the style this shell
    #      already wears included, and the apply is the event. Otherwise quietly:
    #      a refresh restaged something on whatever command came first after an
    #      update.
    if [ $_ts_rc -eq 0 ]; then
        _ts_sums
        if [ -z "$_ts_b_rt$_ts_b_pr$_ts_b_rec$_ts_sum_rt$_ts_sum_pr$_ts_sum_rec" ]; then
            # No cksum, or no staged file: fall back to the old behaviour rather
            # than never re-sourcing, since a missed prompt swap is worse than a
            # stray banner.
            ts_prompt_load
        elif [ "$_ts_sum_rt/$_ts_sum_pr/$_ts_sum_rec" != "$_ts_b_rt/$_ts_b_pr/$_ts_b_rec" ]; then
            # An empty sum is a runtime that is not there to source.
            if [ -n "$_ts_sum_rt" ]; then
                . "$TSTYLES_DATA/tstyles.sh" >/dev/null
            fi
            if [ "$_ts_sum_rec" != "$_ts_b_rec" ]; then
                ts_prompt_load
            else
                ts_prompt_load >/dev/null
            fi
        fi
    fi
    # The exit status has to outlive its own variable; "$@" is no longer needed.
    set -- "$_ts_rc"
    unset _ts_exe _ts_c _ts_rc _ts_b_rt _ts_b_pr _ts_b_rec _ts_sum_rt _ts_sum_pr _ts_sum_rec
    return "$1"
}

# Load last, once every helper above and the `tstyles` function exist: a style's
# prompt.sh calls ts_c/ts_title/ts_prompt_apply, so sourcing it any earlier
# would fail on the first style that has a banner.
ts_load
