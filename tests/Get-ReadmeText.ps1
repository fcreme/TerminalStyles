# The README as the README tests read it. actions/checkout hands the two
# Windows jobs a CRLF working tree, where '$' and '\n' stop meaning the end of
# a line: README-Install-Size.Tests.ps1 records a section pattern that matched
# nothing there while macOS and Linux passed. So the text is normalised to LF
# once, here, instead of every pattern carrying \r?.

function Get-ReadmeText {
    param([Parameter(Mandatory)][string]$Root)
    $text = [System.IO.File]::ReadAllText((Join-Path $Root 'README.md'), [System.Text.UTF8Encoding]::new($false))
    $text -replace "`r`n", "`n"
}

# The body of '## <Heading>', up to the next '## ' heading or the end of the
# text; a '### ' heading inside it stays part of the body. $null when the
# README has no such heading.
function Get-ReadmeSection {
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$Heading)
    $m = [regex]::Match($Text, '(?ms)^## ' + [regex]::Escape($Heading) + '[ \t]*\n(.*?)(?=^## |\z)')
    if ($m.Success) { $m.Groups[1].Value } else { $null }
}
