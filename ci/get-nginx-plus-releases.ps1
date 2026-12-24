<#
.SYNOPSIS
    Returns the supported NGINX Plus releases and the open source NGINX
    version each is based on.

.DESCRIPTION
    Reads the HTML of the NGINX Plus releases page,
    https://docs.nginx.com/nginx/releases/. The releases are returned in this
    order, each with its NginxPlusVersion, the NginxVersion it is based on,
    and its Track:

    - The releases named in the table of supported releases, under the
      "Other supported releases" heading, R36 and earlier, newest first, with
      the Track "R" and the release number alone as the NginxPlusVersion,
      such as 36. There are none when that section has no table and names no
      R release.
    - For each PLS release, such as PLS.37, its newest LTS patch release, with
      the Track "LTS".
    - The newest Continuous Release (CR), with the Track "CR". Only the newest
      CR is supported.

    A PLS release's NginxPlusVersion is its first three numbers, such as
    37.3.2 for PLS.37.3.2.1. The fourth is the packaging version, which
    "nginx -v" does not show, and the NGINX Plus package's version starts with
    the first three.

    It fails, rather than leave a release out, when the "Other supported
    releases" heading is missing, its section names an R release but has no
    table, the table has no body or no rows, a row of the table cannot be
    read, a supported R release has no heading, a heading that names a PLS
    release cannot be read, a release has no "Based on NGINX Open Source"
    version, there is no LTS or no CR release, the page does not name one
    current version of each track, or the newest LTS or CR release is not the
    current version the page names.

.PARAMETER Html
    The content of https://docs.nginx.com/nginx/releases/.
#>
param(
    [Parameter(Mandatory)][string]$Html
)
$ErrorActionPreference = "Stop"

# The text of some HTML, with the tags taken out, the entities decoded and
# each run of white space, the non-breaking spaces among it, made one space.
function Get-Text([string]$Fragment) {
    $text = [Net.WebUtility]::HtmlDecode(($Fragment -replace '<[^>]+>', ' '))
    ($text -replace '\s+', ' ').Trim()
}

# Each heading, with its text and the text that follows it up to the next
# heading.
$matches_ = [regex]::Matches($Html, '(?s)<h([1-6])\b[^>]*>(.*?)</h\1>')
$sections = for ($i = 0; $i -lt $matches_.Count; $i++) {
    $start = $matches_[$i].Index + $matches_[$i].Length
    $end = $i + 1 -lt $matches_.Count ? $matches_[$i + 1].Index : $Html.Length
    [pscustomobject]@{
        Title = Get-Text $matches_[$i].Groups[2].Value
        Raw = $Html.Substring($start, $end - $start)
        Body = Get-Text $Html.Substring($start, $end - $start)
    }
}

function Get-OpenSource($Section) {
    $based = [regex]::Match($Section.Body, '^(?:\S+ ){0,6}Based on NGINX Open Source (\d+\.\d+\.\d+)\b')
    if (!$based.Success) {
        throw "The release '$($Section.Title)' names no open source NGINX version it is based on"
    }
    $based.Groups[1].Value
}

# The R releases in the table under the "Other supported releases" heading,
# not the end-of-life table that follows. Every row of the table's body must
# be read. The section may instead have no table and name no R release, which
# says plainly that none is supported.
$other = @($sections | Where-Object Title -eq 'Other supported releases')
if ($other.Count -ne 1) {
    throw "Failed to find the Other supported releases heading"
}
$table = [regex]::Match($other[0].Raw, '(?s)<table\b.*?</table>')
if (!$table.Success) {
    if ($other[0].Body -match '\bR\d+\b') {
        throw "The Other supported releases section names an R release but has no table"
    }
    $supported = @()
} else {
    if ($table.Value -notmatch '<th\b[^>]*>\s*NGINX Plus Release\s*</th>') {
        throw "The Other supported releases table has no NGINX Plus Release column"
    }
    $body = [regex]::Match($table.Value, '(?s)<tbody\b[^>]*>(.*?)</tbody>')
    if (!$body.Success) {
        throw "The Other supported releases table has no body"
    }
    $rows = [regex]::Matches($body.Groups[1].Value, '<tr\b').Count
    $cells = [regex]::Matches($body.Groups[1].Value, '(?s)<tr\b[^>]*>\s*<td\b[^>]*>(.*?)</td>')
    if ($rows -eq 0) {
        throw "The Other supported releases table has no rows"
    }
    if ($cells.Count -ne $rows) {
        throw "Read $($cells.Count) of the $rows rows of the Other supported releases table"
    }
    $supported = $cells | ForEach-Object {
        $cell = Get-Text $_.Groups[1].Value
        if ($cell -notmatch '^R(\d+)$') {
            throw "Failed to read the supported release '$cell'"
        }
        $Matches[1]
    }
}
foreach ($release in $supported) {
    $section = @($sections | Where-Object Title -eq "NGINX Plus Release $release (R$release)")
    if ($section.Count -ne 1) {
        throw "Failed to find the heading of R$release"
    }
    [pscustomobject][ordered]@{
        NginxPlusVersion = $release
        NginxVersion = Get-OpenSource $section[0]
        Track = 'R'
    }
}

# Every PLS release. A heading that starts with a PLS release number names a
# release, and must be read in full. One such as "NGINX Plus PLS.37 LTS
# release track" names a track.
$pls = foreach ($section in $sections | Where-Object Title -match '^NGINX Plus PLS\.\d+\.\d') {
    $title = [regex]::Match($section.Title, '^NGINX Plus PLS\.(\d+)\.(\d+)\.(\d+)\.(\d+) (LTS|CR)$')
    if (!$title.Success) {
        throw "Failed to read the release heading '$($section.Title)'"
    }
    $track = $title.Groups[5].Value
    $minor = [int]$title.Groups[2].Value
    if (($track -eq 'LTS') -ne ($minor -eq 0)) {
        throw "The release '$($section.Title)' is numbered for the other track"
    }
    [pscustomobject]@{
        NginxPlusVersion = "$($title.Groups[1].Value).$minor.$($title.Groups[3].Value)"
        NginxVersion = Get-OpenSource $section
        Track = $track
        Major = [int]$title.Groups[1].Value
        Full = "PLS.$($title.Groups[1].Value).$minor.$($title.Groups[3].Value).$($title.Groups[4].Value)"
        Order = [version]"$($title.Groups[1].Value).$minor.$($title.Groups[3].Value).$($title.Groups[4].Value)"
    }
}
$lts = @($pls | Where-Object Track -eq 'LTS' | Group-Object Major |
    ForEach-Object { $_.Group | Sort-Object Order | Select-Object -Last 1 } |
    Sort-Object Order)
$cr = @($pls | Where-Object Track -eq 'CR' | Sort-Object Order |
    Select-Object -Last 1)
if (!$lts) { throw "Failed to find an LTS release" }
if (!$cr) { throw "Failed to find a CR release" }

# The page names the current version of each track. The newest release read
# must be it, so a newer release whose heading is not a release heading
# cannot leave an older one in its place.
$text = Get-Text $Html
foreach ($track in 'LTS', 'CR') {
    $current = [regex]::Matches($text, "current version is (PLS\.\d+\.\d+\.\d+\.\d+) $track\b") |
        ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
    $newest = ($track -eq 'LTS' ? $lts[-1] : $cr[0]).Full
    if (@($current).Count -ne 1) {
        throw "The page does not name one current $track version"
    }
    if ($current -ne $newest) {
        throw "The page names $current as the current $track version, but the newest $track release read is $newest"
    }
}

foreach ($release in $lts + $cr) {
    $release | Select-Object NginxPlusVersion, NginxVersion, Track
}
