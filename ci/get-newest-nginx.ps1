<#
.SYNOPSIS
    Returns the newest open source NGINX version that nginx.org supports.

.DESCRIPTION
    Reads the HTML of the nginx.org download page. The versions nginx.org
    supports are the ones under its "Mainline version" and "Stable version"
    headings. The ones under "Legacy versions" are not. The newest is the
    higher of the two. Fails if the headings or the versions are missing.

.PARAMETER Html
    The content of https://nginx.org/en/download.html.
#>
param(
    [Parameter(Mandatory)][string]$Html
)
$ErrorActionPreference = "Stop"

$start = $Html.IndexOf("<h4>Mainline version</h4>")
$end = $start -lt 0 ? -1 : $Html.IndexOf("<h4>Legacy versions</h4>", $start)
if ($end -lt 0) {
    throw "The download page has no mainline and stable versions section"
}
$newest = ([regex]'/download/nginx-(\d+\.\d+\.\d+)\.tar\.gz').Matches(
    $Html.Substring($start, $end - $start)) |
    ForEach-Object { [version]$_.Groups[1].Value } |
    Sort-Object -Descending | Select-Object -First 1
if (!$newest) {
    throw "The download page has no mainline or stable version"
}
"$newest"
