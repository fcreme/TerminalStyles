# previewsession.ps1 -- a preview written to a whole file, recorded on disk.
#
# The Windows Terminal picker, the tuner and the WezTerm picker preview by
# rewriting a file as you arrow: settings.json, or the generated WezTerm module.
# Each kept its only undo in memory -- the file's text as it opened -- and
# wrote every preview, and Esc, without looking at the file first. So:
#
#   * a tab closed mid-pick ends pwsh without its finally (SIGHUP on macOS and
#     Linux; on Windows a tab close races the finally, and Stop-Process or a
#     power loss skips it), leaving a preview nothing on disk names, and the
#     next command's rolling .bak then copies that preview over the user's
#     only copy;
#   * a change made to the file while the picker is open -- Windows Terminal's
#     Settings UI, Settings Sync, another tstyles command -- was replaced by
#     the next preview, or by Esc.
#
# This is the VS Code preview session (lib/vscodewriter.ps1) ported to whole
# files. Before the first preview is written, a copy of the file and a record
# naming the session go to <DataRoot>/.preview-records. Every write first
# checks that the file still holds what the session last left in it. Esc puts
# back the bytes it found, or, when the file changed, takes the preview back
# out of it (Undo-WTSettingsPreview). And every settings.json writer, and the
# next picker for WezTerm, first puts back a preview a closed session left
# (Restore-AbandonedFilePreview).

function Get-FilePreviewRecordPath {
    # The record and the copy of the file it found, keyed on kind and path:
    # @{ Record; Original }. Lower-cased on Windows only, where paths are.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('WindowsTerminal', 'WezTerm')][string]$Kind,
        [Parameter(Mandatory)][string]$Path
    )
    $full = [System.IO.Path]::GetFullPath($Path)
    if ((Get-TStylesPlatform) -eq 'Windows') { $full = $full.ToLowerInvariant() }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hex = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($full)) | ForEach-Object { $_.ToString('x2') })
    } finally { $sha.Dispose() }
    $prefix = if ($Kind -eq 'WindowsTerminal') { 'wt' } else { 'wezterm' }
    $dir = Join-Path $script:TStylesDataRoot '.preview-records'
    $stem = Join-Path $dir ('{0}-{1}' -f $prefix, $hex.Substring(0, 16))
    return @{ Dir = $dir; Record = "$stem.json"; Original = "$stem.original" }
}

function Get-FilePreviewTextHash {
    param([AllowNull()][string]$Text)
    if ($null -eq $Text) { return $null }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return (-join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }))
    } finally { $sha.Dispose() }
}

function Read-FilePreviewText {
    # The file as text, UTF-8 with any BOM dropped (how every snapshot here has
    # always been read), or $null when it does not exist. Shared for read so a
    # file another process has open does not fail the check.
    param([Parameter(Mandatory)][string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                                      [System.IO.FileShare]::ReadWrite)
    try {
        $sr = [System.IO.StreamReader]::new($fs, [System.Text.UTF8Encoding]::new($false), $true)
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $fs.Dispose() }
}

function Read-FilePreviewRecord {
    # @{ Exists; Valid; Data }. A record that cannot be parsed, or names another
    # schema, is Exists and not Valid: left alone rather than guessed at.
    param([Parameter(Mandatory)][string]$Kind, [Parameter(Mandatory)][string]$Path)
    $p = Get-FilePreviewRecordPath -Kind $Kind -Path $Path
    if (-not [System.IO.File]::Exists($p.Record)) { return @{ Exists = $false; Valid = $false; Data = $null } }
    try {
        $d = [System.IO.File]::ReadAllText($p.Record, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    } catch { return @{ Exists = $true; Valid = $false; Data = $null } }
    $ok = $d -and "$($d.schemaVersion)" -eq '1' -and $d.session -and "$($d.kind)" -eq $Kind
    return @{ Exists = $true; Valid = [bool]$ok; Data = $d }
}

function Test-FilePreviewRecordOurs {
    param([Parameter(Mandatory)][hashtable]$Session)
    $r = Read-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path
    return ($r.Valid -and "$($r.Data.session)" -ceq $Session.Id)
}

function Test-FilePreviewHoldsPreview {
    <#
    .SYNOPSIS
    Whether -Text is one of the previews a recorded session wrote: in the
    record's written list, and not the file that session found.

    .DESCRIPTION
    One rule, two readers: the recovery puts the found file back only over a
    preview (Restore-AbandonedFilePreview), and the first copy of settings.json
    is never taken of one (Save-WTSettingsKeptCopy). The found file is not a
    preview even when its hash is listed -- after a first preview the record
    lists what was on disk as the record was written, which is that file.
    #>
    # Untyped: a [string] parameter turns $null into '', and a missing file
    # (Read-FilePreviewText returns $null) is not the text ''.
    param($Record, $Text, $Found)
    if ($null -eq $Record -or $null -eq $Text) { return $false }
    if ($null -ne $Found -and $Text -ceq $Found) { return $false }
    $written = @(@($Record.written) | ForEach-Object { "$_" })
    return ($written -ccontains (Get-FilePreviewTextHash -Text $Text))
}

function Remove-FilePreviewRecord {
    <#
    .SYNOPSIS
    Delete the record and the copy for one file -- only the ones naming
    -SessionId, when given.

    .DESCRIPTION
    The WezTerm apply and reset call it with no -SessionId before they write the
    module: a preview can be byte-identical to an explicit apply (most bundled
    styles share a font and padding), and a record that survived the apply
    would let a later recovery, or the picker's Esc, put the old module back
    over it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Path,
        [string]$SessionId
    )
    $p = Get-FilePreviewRecordPath -Kind $Kind -Path $Path
    if ($SessionId) {
        $r = Read-FilePreviewRecord -Kind $Kind -Path $Path
        if (-not ($r.Valid -and "$($r.Data.session)" -ceq $SessionId)) { return }
    }
    foreach ($f in $p.Record, $p.Original) {
        if ([System.IO.File]::Exists($f)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
}

function New-FilePreviewSession {
    <#
    .SYNOPSIS
    A preview session for one whole file. Reads it once; writes nothing.

    .DESCRIPTION
    OriginalText is the snapshot every preview is built from, read once. A
    record already on disk for this file -- a recovery that failed, so it holds
    the only copy of what a closed session found -- makes this session's
    writes refuse ('Blocked'), so its copy is never written over.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('WindowsTerminal', 'WezTerm')][string]$Kind,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('picker', 'tuner', 'creator')][string]$By,
        [string]$TargetName
    )
    $existed = [System.IO.File]::Exists($Path)
    $text = $null
    if ($existed) {
        try { $text = Read-FilePreviewText -Path $Path }
        catch { throw ("Could not read {0}: {1}" -f $Path, $_.Exception.GetBaseException().Message) }
    }
    return @{
        Kind            = $Kind
        Path            = $Path
        By              = $By
        TargetName      = $TargetName
        Id              = [guid]::NewGuid().ToString('n')
        OriginalExisted = $existed
        OriginalText    = $text
        LastWrittenText = $null
        Recorded        = $false
        Changed         = $false
        Blocked         = (Read-FilePreviewRecord -Kind $Kind -Path $Path).Exists
    }
}

function Write-FilePreview {
    <#
    .SYNOPSIS
    Write one preview through the session. Returns written | current | changed
    | failed, and never throws.

    .DESCRIPTION
    'changed' is sticky: once the file holds something other than what the
    session last left in it, nothing more is written into it, and Esc and Enter
    work from the file as it is. The record and the copy are saved BEFORE the
    file is written, so a session that ends at any point has left a record of
    what is on disk; one that cannot be saved writes no preview.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][hashtable]$Session,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text
    )
    if (-not $Session) { return 'failed' }
    if ($Session.Changed) { return 'changed' }
    if ($Session.Blocked) { return 'failed' }
    try {
        if ($Session.Recorded -and -not (Test-FilePreviewRecordOurs -Session $Session)) {
            $Session.Changed = $true
            return 'changed'
        }
        $now = Read-FilePreviewText -Path $Session.Path
        $expected = $Session.LastWrittenText
        if ($null -eq $expected) { $expected = $Session.OriginalText }
        if ($now -cne $expected) {
            $Session.Changed = $true
            return 'changed'
        }
        if ($Text -ceq $now) { return 'current' }

        $p = Get-FilePreviewRecordPath -Kind $Session.Kind -Path $Session.Path
        if (-not $Session.Recorded) {
            if (-not [System.IO.Directory]::Exists($p.Dir)) { [void][System.IO.Directory]::CreateDirectory($p.Dir) }
            if ($Session.OriginalExisted) {
                Copy-Item -LiteralPath $Session.Path -Destination $p.Original -Force -ErrorAction Stop
            }
        }
        $record = [ordered]@{
            schemaVersion = 1
            kind          = $Session.Kind
            path          = [System.IO.Path]::GetFullPath($Session.Path)
            session       = $Session.Id
            by            = $Session.By
            existed       = [bool]$Session.OriginalExisted
            written       = @((Get-FilePreviewTextHash -Text $now), (Get-FilePreviewTextHash -Text $Text) | Where-Object { $_ })
        }
        Write-SettingsAtomic -Path $p.Record -Json (ConvertTo-Json -InputObject $record -Depth 4)
        $Session.Recorded = $true

        if ($Session.Kind -eq 'WindowsTerminal') {
            Write-SettingsAtomic -Path $Session.Path -Json $Text
        } else {
            if ((Write-WezTermModuleText -Path $Session.Path -Text $Text) -eq 'failed') { return 'failed' }
        }
        $Session.LastWrittenText = $Text
        return 'written'
    } catch { return 'failed' }
}

function Restore-FilePreview {
    <#
    .SYNOPSIS
    Esc: put back what the session found, or take its preview out of a file
    that changed. Returns @{ Event='restore'; Status; ... }, never throws.

    .DESCRIPTION
    Status is none | restored | merged | left | failed.
      none      nothing of the session's is in the file; nothing written
      restored  the file still held the preview, so the bytes it found went back
      merged    the file changed (Windows Terminal): the preview's keys were
                taken out of it as it is now; Kept names a key changed again,
                and Worn a scheme the preview added that a profile wears now,
                which stayed. Worn is on every result, @() unless the undo
                kept a scheme. Lost is the undo's too, on every result: the
                profile the preview was written to, when the undo did not
                find it again, else $null.
      left      another tstyles command took the session over, or (WezTerm)
                another writer rewrote the module, which wins; or (Windows
                Terminal) the undo took nothing of the preview out, as when
                Lost.Shared names two or more profiles
      failed    nothing could be put back; the record and copy stay for the
                next command. Arm says which step failed.
    -End drops the record and the copy, but only if the record names this
    session.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][hashtable]$Session,
        [switch]$End
    )
    $out = @{ Event = 'restore'; Status = 'none'; Kind = $null; By = $null; Path = $null; Kept = @(); Worn = @(); Lost = $null; Reason = $null; Arm = $null }
    if (-not $Session) { return $out }
    $out.Kind = $Session.Kind; $out.By = $Session.By; $out.Path = $Session.Path

    if ($null -eq $Session.LastWrittenText) {
        if ($End) { Remove-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path -SessionId $Session.Id }
        return $out
    }
    try {
        if ($Session.Recorded -and -not (Test-FilePreviewRecordOurs -Session $Session)) {
            $out.Status = 'left'
            $Session.LastWrittenText = $null
            return $out
        }
        $now = Read-FilePreviewText -Path $Session.Path
        if ($now -ceq $Session.LastWrittenText) {
            $out.Arm = 'restore'
            if ($Session.Kind -eq 'WindowsTerminal') {
                Write-SettingsAtomic -Path $Session.Path -Json $Session.OriginalText
            } elseif ($Session.OriginalExisted) {
                if ((Write-WezTermModuleText -Path $Session.Path -Text $Session.OriginalText) -eq 'failed') {
                    throw "the module could not be written"
                }
            } else {
                Remove-Item -LiteralPath $Session.Path -Force -ErrorAction Stop
            }
            $out.Status = 'restored'
        } elseif ($Session.Kind -eq 'WindowsTerminal') {
            $out.Arm = 'merge'
            $u = Undo-WTSettingsPreview -OriginalJson $Session.OriginalText -PreviewJson $Session.LastWrittenText `
                    -CurrentJson $now -TargetName $Session.TargetName
            if (@($u.Undone).Count -gt 0) {
                Write-SettingsAtomic -Path $Session.Path -Json $u.Text
                $out.Status = 'merged'
            } else {
                # Every key the preview set was changed again: nothing of it
                # is left to take out.
                $out.Status = 'left'
            }
            $out.Kept = @($u.Kept)
            $out.Worn = @($u.Worn)
            $out.Lost = $u.Lost
        } else {
            $out.Status = 'left'
        }
        $Session.LastWrittenText = $null
        if ($End) { Remove-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path -SessionId $Session.Id }
    } catch {
        $out.Status = 'failed'
        $out.Reason = $_.Exception.GetBaseException().Message
    }
    return $out
}

function Get-FilePreviewFoundCopy {
    <#
    .SYNOPSIS
    The copy of the file as the session found it -- the record's .original --
    while that record is still this session's; else $null.

    .DESCRIPTION
    One answer for both of its readers: the picker's Enter rolls the .bak from
    it (Complete-FilePreview -BeforeChange), and a failed undo prints the
    Copy-Item that puts it back (Show-SettingsRestoreFailure -FoundCopy). A
    session that wrote no preview took no copy. A record another session
    holds names that session's copy, not this one's, and a session that ended
    dropped its own.
    #>
    [CmdletBinding()]
    param([AllowNull()][hashtable]$Session)
    if (-not $Session -or -not $Session.Recorded) { return $null }
    $p = Get-FilePreviewRecordPath -Kind $Session.Kind -Path $Session.Path
    if (-not [System.IO.File]::Exists($p.Original)) { return $null }
    if (-not (Test-FilePreviewRecordOurs -Session $Session)) { return $null }
    return $p.Original
}

function Complete-FilePreview {
    <#
    .SYNOPSIS
    Enter: keep the preview on disk, or merge the chosen style into a file that
    changed. Returns @{ Event='commit'; Status done | merged | failed; ... }.

    .DESCRIPTION
    When nobody else wrote the file, the commit is the chosen style's preview
    as -Merge builds it from the text the session found: 'done' when the file
    already holds it (the last preview was that style), and written, still
    'done', when it does not -- the last preview write failed, or the session
    could write none. 'done' never means "nothing happened to a style the
    picker then calls applied". When the file changed, the session's own
    preview is taken out of it as it is now (when the record is still this
    session's) and -Merge is run over the result: 'merged'. Without -Merge (the
    picker's finally after an error), a file that still holds the preview is
    kept as the commit; a changed one has the preview taken out. The record is
    dropped only when it names this session.

    WezTerm: the publish that follows Enter writes the module itself, so this
    only drops the session's record.

    A valid record another session holds -- a second picker, tuner or
    creator, open in another tab or closed -- is put back first, as every
    settings.json writer does (Restore-AbandonedFilePreview, kept on the
    result as Recovered): when that works, the pick lands on the file as
    found, not merged over that session's preview, and the backup below is
    not of it; when it cannot be written, the commit goes on over the file
    as it is, as it did before. The commit is 'merged' -- "the change is
    kept" -- only when the file it lands on is not the one it found.

    -BeforeChange is handed the path of the file to back up and this result,
    once, when the file this commit leaves differs from that file -- before
    the file is written and before the record and its copy go. The file is
    the session's copy of the file as found (Get-FilePreviewFoundCopy), byte
    for byte, while there is one; else settings.json as it is before this
    write. The comparison is with the file handed over, not the one the
    session found: an Enter that leaves the file as it is spends no undo,
    even when another command changed it while the picker was open. The
    picker rolls settings.json.bak and takes the first copy from it, and its
    hook puts the first copy's result on this result (KeptCopy), to be said
    after its screen clear (Show-FilePreviewBackupNote). A throw from it is
    kept as BackupReason and the commit goes on: a .bak that cannot be
    written has never stopped a write.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][hashtable]$Session,
        [scriptblock]$Merge,
        [scriptblock]$BeforeChange
    )
    $out = @{ Event = 'commit'; Status = 'done'; Kind = $null; By = $null; Path = $null; Kept = @(); Reason = $null; Style = $null
              BackupReason = $null; KeptCopy = $null; Recovered = $null }
    if (-not $Session) { return $out }
    $out.Kind = $Session.Kind; $out.By = $Session.By; $out.Path = $Session.Path
    if ($Session.Kind -eq 'WezTerm') {
        Remove-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path -SessionId $Session.Id
        $Session.LastWrittenText = $null
        return $out
    }
    try {
        $ours = $Session.Recorded -and (Test-FilePreviewRecordOurs -Session $Session)
        if (-not $ours -and (Read-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path).Valid) {
            $out.Recovered = Restore-AbandonedFilePreview -Kind $Session.Kind -Path $Session.Path
        }
        $now = Read-FilePreviewText -Path $Session.Path
        $expected = $Session.LastWrittenText
        if ($null -eq $expected) { $expected = $Session.OriginalText }

        $fromPath = Get-FilePreviewFoundCopy -Session $Session
        $fromText = $Session.OriginalText
        if (-not $fromPath) { $fromPath = $Session.Path; $fromText = $now }
        $beforeWrite = {
            param($Final)
            if ($BeforeChange -and $Final -cne $fromText) {
                try { $null = & $BeforeChange $fromPath $out }
                catch { $out.BackupReason = $_.Exception.GetBaseException().Message }
            }
        }

        if ((-not $Session.Recorded -or $ours) -and $now -ceq $expected) {
            $chosen = $now
            if ($Merge) {
                $chosen = & $Merge $Session.OriginalText
                if ($null -eq $chosen) { $chosen = $Session.OriginalText }
            }
            & $beforeWrite $chosen
            if ($chosen -cne $now) { Write-SettingsAtomic -Path $Session.Path -Json $chosen }
            Remove-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path -SessionId $Session.Id
            $Session.LastWrittenText = $null
            return $out
        }

        $base = $now
        if ($ours -and $null -ne $Session.LastWrittenText) {
            $u = Undo-WTSettingsPreview -OriginalJson $Session.OriginalText -PreviewJson $Session.LastWrittenText `
                    -CurrentJson $now -TargetName $Session.TargetName
            if (@($u.Undone).Count -gt 0) { $base = $u.Text }
            $out.Kept = @($u.Kept)
        }
        $final = $base
        if ($Merge) {
            $m = & $Merge $base
            if ($null -ne $m) { $final = $m }
        }
        & $beforeWrite $final
        if ($final -cne $now) {
            Write-SettingsAtomic -Path $Session.Path -Json $final
            # 'merged' tells the user a change made while the session was open
            # is kept. Not when the file is the one it found: a put-back above
            # took that change out.
            if ($now -cne $Session.OriginalText) { $out.Status = 'merged' }
        }
        Remove-FilePreviewRecord -Kind $Session.Kind -Path $Session.Path -SessionId $Session.Id
        $Session.LastWrittenText = $null
    } catch {
        $out.Status = 'failed'
        $out.Reason = $_.Exception.GetBaseException().Message
    }
    return $out
}

function Restore-AbandonedFilePreview {
    <#
    .SYNOPSIS
    Put back a preview a closed session left in a file, before reading it.
    Returns @{ Event='recover'; Status none | restored | kept | failed; ... }.

    .DESCRIPTION
    Called by every settings.json writer before it reads the file or rolls its
    .bak, and by the WezTerm picker before it opens its session.

      restored  the file holds one of the session's previews: the copy of what
                it found goes back, and the record goes
      kept      settings.json changed since: left as it is, and the copy is
                moved beside it under a name nothing else writes
      none      no record, one that cannot be read (left alone), or nothing to
                put back
      failed    the copy could not be put back; both stay for the next command

    No liveness check: a picker still open in another tab is treated as closed,
    and its own Esc then finds the record gone and leaves the file ('left').
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('WindowsTerminal', 'WezTerm')][string]$Kind,
        [Parameter(Mandatory)][string]$Path
    )
    $out = @{ Event = 'recover'; Status = 'none'; Kind = $Kind; By = $null; Path = $Path; Backup = $null; Copy = $null; Reason = $null }
    $p = Get-FilePreviewRecordPath -Kind $Kind -Path $Path
    $r = Read-FilePreviewRecord -Kind $Kind -Path $Path
    if (-not $r.Valid) { return $out }
    $d = $r.Data
    $out.By = "$($d.by)"
    $full = [System.IO.Path]::GetFullPath($Path)
    $cmp = if ((Get-TStylesPlatform) -eq 'Windows') { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    if (-not [string]::Equals("$($d.path)", $full, $cmp)) { return $out }

    try {
        $now = Read-FilePreviewText -Path $Path
        $copy = $null
        if ([System.IO.File]::Exists($p.Original)) { $copy = Read-FilePreviewText -Path $p.Original }
        $existed = [bool]$d.existed
        if (($existed -and $null -eq $copy) -or ($Kind -eq 'WindowsTerminal' -and -not $existed)) {
            Remove-FilePreviewRecord -Kind $Kind -Path $Path
            return $out
        }
        if (($null -eq $now -and $null -eq $copy) -or ($null -ne $now -and $now -ceq $copy)) {
            Remove-FilePreviewRecord -Kind $Kind -Path $Path
            return $out
        }
        if (Test-FilePreviewHoldsPreview -Record $d -Text $now -Found $copy) {
            if ($Kind -eq 'WindowsTerminal') {
                Write-SettingsAtomic -Path $Path -Json $copy
            } elseif ($existed) {
                if ((Write-WezTermModuleText -Path $Path -Text $copy) -eq 'failed') { throw 'the module could not be written' }
            } else {
                Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
            }
            Remove-FilePreviewRecord -Kind $Kind -Path $Path
            $out.Status = 'restored'
            return $out
        }
        if ($Kind -eq 'WindowsTerminal' -and $null -ne $copy) {
            # Not "$Path.bak-<timestamp>": any settings.json.bak-* file counts
            # as the first copy (Save-WTSettingsKeptCopy), and this one is the
            # file as a closed session found it, not as the user had it.
            $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)
            $dest = "$Path.preview-$stamp"
            $n = 1
            while ([System.IO.File]::Exists($dest)) { $dest = "$Path.preview-$stamp-$n"; $n++ }
            Move-Item -LiteralPath $p.Original -Destination $dest -ErrorAction Stop
            Remove-FilePreviewRecord -Kind $Kind -Path $Path
            $out.Status = 'kept'
            $out.Backup = $dest
            return $out
        }
        Remove-FilePreviewRecord -Kind $Kind -Path $Path
    } catch {
        $out.Status = 'failed'
        $out.Reason = $_.Exception.GetBaseException().Message
        $out.Copy = $p.Original
    }
    return $out
}

function Show-FilePreviewResult {
    # What a recovery, an Esc or an Enter did, in the user's terms. Quiet when
    # there is nothing to say: none, a clean Esc, a clean Enter.
    [CmdletBinding()]
    param([AllowNull()]$Result)
    if (-not $Result) { return }
    if ($Result.Event -eq 'commit' -and $Result.Recovered) { Show-FilePreviewResult -Result $Result.Recovered }
    $by = if ($Result.By) { $Result.By } else { 'picker' }
    $wez = ($Result.Kind -eq 'WezTerm')
    # One line per scheme the undo kept because a profile wears it. The
    # scheme's name and its wearers' come from the user's file, so both are
    # printed visible. A result without Worn gives @($null): filtered.
    $sayWorn = {
        foreach ($w in @($Result.Worn | Where-Object { $null -ne $_ })) {
            $wearers = @($w.By | ForEach-Object { ConvertTo-VisibleText -Text ([string]$_) -SingleLine })
            $verb = if ($wearers.Count -eq 1) { 'uses' } else { 'use' }
            Write-Host ("  Kept the colour scheme '" + (ConvertTo-VisibleText -Text ([string]$w.Scheme) -SingleLine) +
                        "' the preview added: " + ($wearers -join ', ') + ' ' + $verb + ' it now.') -ForegroundColor DarkGray
        }
    }
    # The profile the preview was written to, when the undo did not find it
    # again (Lost): that profile keeps what the preview set, and the status
    # line above it does not say so. Its names come from the user's file, so
    # they are printed visible. Said after the status line(s), before the
    # Kept and Worn lines.
    $sayLost = {
        $gone = $Result.Lost
        if ($null -eq $gone) { return }
        $carriers = @($gone.Shared | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-VisibleText -Text ([string]$_) -SingleLine })
        if ($carriers.Count -gt 0) {
            Write-Host ('  ' + ($carriers -join ', ') + ' now carry the guid of the profile the preview was written to,' +
                        ' so the preview was left on whichever of them that is.') -ForegroundColor Yellow
        } else {
            Write-Host ('  ' + (ConvertTo-VisibleText -Text ([string]$gone.Name) -SingleLine) +
                        ', the profile the preview was written to, was not found again, so nothing was taken off it.') -ForegroundColor Yellow
        }
    }
    switch ("$($Result.Event)/$($Result.Status)") {
        'recover/restored' {
            if ($wez) {
                Write-Host "  WezTerm's module held a preview from a tstyles picker that was closed without Enter or" -ForegroundColor Yellow
                Write-Host "  Esc (or is still open in another tab), so the module it found was put back first." -ForegroundColor Yellow
            } else {
                Write-Host ("  settings.json held a preview from a tstyles {0} that was closed without Enter or" -f $by) -ForegroundColor Yellow
                Write-Host "  Esc (or is still open in another tab), so the file it found was put back first." -ForegroundColor Yellow
            }
        }
        'recover/kept' {
            Write-Host ("  settings.json holds a preview from a tstyles {0} that was closed without Enter or Esc," -f $by) -ForegroundColor Yellow
            Write-Host ("  and it has changed since, so it was left as it is. The file as that {0} found it is" -f $by) -ForegroundColor Yellow
            Write-Host ("  kept at {0}." -f $Result.Backup) -ForegroundColor Yellow
        }
        'recover/failed' {
            Write-Host ("  {0} holds a preview from a tstyles {1} that was closed without Enter or Esc, and" -f $Result.Path, $by) -ForegroundColor Yellow
            Write-Host ("  putting back the file it found failed: {0}" -f $Result.Reason) -ForegroundColor Yellow
            $again = if ($wez) { 'the next tstyles picker tries again' } else { 'the next tstyles command that writes it tries again' }
            Write-Host ("  That file is kept at {0}; {1}." -f $Result.Copy, $again) -ForegroundColor Yellow
        }
        'restore/merged' {
            Write-Host ("  settings.json changed while the {0} was open, so the preview was taken back out of it" -f $by) -ForegroundColor Yellow
            Write-Host "  instead of the file being put back as it was. The change is kept." -ForegroundColor Yellow
            & $sayLost
            if (@($Result.Kept).Count -gt 0) {
                Write-Host ("  Left {0} as the file has them now: they changed after the preview wrote them." -f (@($Result.Kept) -join ', ')) -ForegroundColor DarkGray
            }
            & $sayWorn
        }
        'restore/left' {
            if ($wez) {
                Write-Host "  WezTerm's module changed while the picker was open, so it was left as it is now." -ForegroundColor Yellow
            } else {
                Write-Host ("  settings.json changed while the {0} was open, so it was left as it is now." -f $by) -ForegroundColor Yellow
                & $sayLost
                & $sayWorn
            }
        }
        'restore/failed' {
            Write-Host ("  Could not put {0} back: {1}" -f $Result.Path, $Result.Reason) -ForegroundColor Red
            $next = if ($wez) { 'the next tstyles picker' } else { 'the next tstyles command that writes it' }
            if ($Result.Arm -eq 'merge') {
                Write-Host ("  It changed while it was open and still holds the preview; {0}" -f $next) -ForegroundColor Red
                Write-Host ("  keeps the file the {0} found beside it." -f $by) -ForegroundColor Red
            } else {
                Write-Host ("  It still holds the preview; {0} puts back the file the {1} found." -f $next, $by) -ForegroundColor Red
            }
        }
        'commit/merged' {
            Write-Host ("  settings.json changed while the {0} was open, so '{1}' was merged into it as it is" -f $by, $Result.Style) -ForegroundColor DarkGray
            Write-Host ("  now, the way tstyles {0} would. The change is kept, except where the style sets the same key." -f $Result.Style) -ForegroundColor DarkGray
        }
        'commit/failed' {
            Write-Host ("  Could not write '{0}' into {1}: {2}" -f $Result.Style, $Result.Path, $Result.Reason) -ForegroundColor Yellow
        }
    }
    # The picker's Enter rolls settings.json.bak, and takes the first copy,
    # before it writes, and prints nothing there: it commits before its screen
    # clear. What they came to is said here, after it.
    if ($Result.Event -eq 'commit') { Show-FilePreviewBackupNote -Result $Result }
}

function Get-FilePreviewStandingRecovery {
    <#
    .SYNOPSIS
    An earlier put-back of a closed session's preview, as it still stands:
    a failed one is dropped once a later put-back answered for it.

    .DESCRIPTION
    The picker says its open-time put-back (Restore-AbandonedFilePreview)
    again at its exits, below the screen clear that erased it. A done one
    happened, and stays said. A failed one says the file still holds the
    preview and names the copy kept of the file that session found: false
    once Enter's commit has put that preview back itself (-Commit, its
    Recovered), and said twice when the commit's own try failed too -- the
    commit says that one. Without a commit's answer, it stands while the
    copy it names is there: a command in another tab that put the preview
    back since took the copy with it.
    #>
    param($Earlier, $Commit)
    if (-not $Earlier -or "$($Earlier.Status)" -ne 'failed') { return $Earlier }
    if ($Commit -and $Commit.Recovered) { return $null }
    if ($Earlier.Copy -and -not [System.IO.File]::Exists("$($Earlier.Copy)")) { return $null }
    return $Earlier
}

function Show-FilePreviewBackupNote {
    <#
    .SYNOPSIS
    What a commit's backups came to: the first copy it took, and a .bak it
    could not write. Nothing for a clean commit.

    .DESCRIPTION
    The picker's Enter commits before its screen clear, so both are said
    after it: by Show-FilePreviewResult, and by the picker's finally for a
    commit an error cut short. Indented like the commit's other lines.
    #>
    [CmdletBinding()]
    param([AllowNull()]$Result)
    if (-not $Result) { return }
    Write-WTSettingsKeptCopyNote -Result $Result.KeptCopy -Indent '  '
    if ($Result.BackupReason) {
        Write-Host (Get-BackupFailureNote -Reason $Result.BackupReason -InFrame) -ForegroundColor Yellow
    }
}
