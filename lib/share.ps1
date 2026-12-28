# Render only palette data and the style name. Never run the style's profile
# or include a live prompt, scrollback, or a path from the user's machine.
function New-StyleShareCard {
    param([string]$Name, [pscustomobject]$Scheme)

    $slots = 'black','red','green','yellow','blue','purple','cyan','white'
    $colors = @{}
    foreach ($key in ($slots + @('foreground','background'))) {
        $value = $Scheme.$key
        if ($value -isnot [string] -or $value -notmatch '\A#[0-9a-fA-F]{6}\z') {
            throw "Cannot share this style: '$key' must be a #RRGGBB color in scheme.json."
        }
        $colors[$key] = $value
    }
    $label = [Security.SecurityElement]::Escape([Xml.XmlConvert]::VerifyXmlChars($Name))
    $fit = if ($Name.Length -gt 24) { 'textLength="1024" lengthAdjust="spacingAndGlyphs"' } else { '' }
    $swatches = for ($i = 0; $i -lt $slots.Count; $i++) {
        $x = 80 + 131 * $i
        $hex = $colors[$slots[$i]]
        @"
    <rect x="$x" y="400" width="119" height="74" rx="10" fill="$hex" stroke="currentColor" stroke-opacity=".25"/>
    <text x="$x" y="508" font-size="21">$hex</text>
"@
    }
    @"
<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630" role="img" aria-labelledby="title">
  <title id="title">TerminalStyles palette: $label</title>
  <rect width="1200" height="630" fill="$($colors.background)"/>
  <g color="$($colors.foreground)" fill="currentColor" font-family="Menlo, Consolas, monospace">
    <text x="80" y="86" font-size="30" font-weight="bold">TerminalStyles</text>
    <text x="1120" y="86" font-size="23" text-anchor="end">github.com/fcreme/TerminalStyles</text>
    <path d="M80 124H1120" stroke="currentColor" stroke-opacity=".3"/>
    <text x="80" y="246" font-size="68" font-weight="bold" $fit>$label</text>
    <text x="80" y="326" font-size="32"><tspan fill="$($colors.green)">~/project</tspan> <tspan fill="$($colors.blue)">(main)</tspan> &gt; tstyles list<tspan dx="6" fill="$($colors.green)">&#x2588;</tspan></text>
$($swatches -join "`n")
    <text x="80" y="580" font-size="22">Background  $($colors.background)</text>
    <text x="1120" y="580" text-anchor="end" font-size="22">Foreground  $($colors.foreground)</text>
  </g>
</svg>
"@
}

function Invoke-TerminalStyleShare {
    [CmdletBinding()]
    param([string]$Name, [string]$OutputPath)

    if (-not $Name) { $Name = Get-CurrentStyleName }
    if (-not $Name) { throw 'No active style. Pick one with tstyles share <name>.' }
    $listed = Get-ListedStyleName -Name $Name
    if (-not $listed) { throw 'Unknown style. Run tstyles list to see the available names.' }
    $dir = Get-StyleDir -StyleName $listed
    $scheme = [IO.File]::ReadAllText((Join-Path $dir 'scheme.json')) | ConvertFrom-Json -ErrorAction Stop
    $svg = New-StyleShareCard -Name $listed -Scheme $scheme

    if (-not $OutputPath) { $OutputPath = 'terminalstyles.svg' }
    if ([IO.Path]::GetExtension($OutputPath) -ne '.svg') { throw 'Choose an output path ending in .svg.' }
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    # CreateNew refuses collisions even if another process wins the race.
    $bytes = [Text.Encoding]::UTF8.GetBytes($svg)
    $file = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
    $path
}
