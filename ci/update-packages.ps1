param(
    [Parameter(Mandatory)][string]$RepoName,
    [string[]]$Images = "ubuntu-latest"
)
$ErrorActionPreference = "Stop"

Write-Host "Fetching releases document..."
$req = Invoke-WebRequest "https://raw.githubusercontent.com/nginx/documentation/refs/heads/main/content/nginx/releases.md"

Write-Host "Parsing the table of supported releases..."
$tableStart = $req.Content.IndexOf("| NGINX Plus Release |")
$tableEnd = $req.Content.IndexOf("`n`n", $tableStart)
$supportedReleases = ([regex]'(?m)^\| \[R(\d+)\]').Matches($req.Content.Substring($tableStart, $tableEnd-$tableStart)) | ForEach-Object { $_.Groups[1].Value }
Write-Host "Supported NGINX Plus releases: $supportedReleases"

if (!$supportedReleases) {
    Write-Error "Failed to parse the list of supported releases"
}

Write-Host "Searching for corresponding Open Source versions of each release..."
$releaseRegex = [regex]'(?mx)                          # enable multiline mode and allow comments/spaces
    ^\#+\sNGINX\sPlus\sRelease\s(\d+)\s\(R\d+\) .* \n # \s is required to match non-breaking spaces that the document uses
    .* \n                                              # discard release date since we know supported versions from the table
    _?Based\son\sNGINX\sOpen\sSource\s([0-9.]+)
'
$openSourceOf = @{}
$releaseRegex.Matches($req.Content) | ForEach-Object { $openSourceOf[$_.Groups[1].Value] = $_.Groups[2].Value }
if (!$openSourceOf.Count) {
    Write-Error "Failed to parse the list of releases"
}

# The performance configurations measure the newest open source NGINX that
# nginx.org supports. If nginx.org cannot be read, they keep the version they
# have, so the rest of the update still runs.
$PerformanceSuffix = "_Performance"
$performanceVersion = $null
try {
    Write-Host "Fetching the nginx.org download list..."
    $download = Invoke-WebRequest "https://nginx.org/en/download.html"
    $performanceVersion = & $PSScriptRoot/get-newest-nginx.ps1 -Html $download.Content
    Write-Host "Newest supported open source NGINX: $performanceVersion"
} catch {
    Write-Warning "Failed to read the newest NGINX from nginx.org: $_"
    $current = Get-Content -Raw "$RepoName/ci/options.json" | ConvertFrom-Json
    $performanceVersion = @($current |
        Where-Object { $_.Name -like "*$PerformanceSuffix" })[0].NginxVersion
    if (!$performanceVersion) {
        Write-Error "There is no current version for the performance configurations"
    }
    Write-Warning "The performance configurations keep NGINX $performanceVersion"
}

# NGINX publishes NGINX Plus R36 and earlier for Ubuntu 24.04 but not for
# Ubuntu 26.04, which ubuntu-latest now is, so the configuration that installs
# NGINX Plus for the full test suite runs on 24.04. It keeps its name. The
# performance configurations run there too, the platform their graphs have
# been measured on.
$NginxPlusImage = 'ubuntu-24.04'

Write-Host "Building options array..."
[Collections.ArrayList]$options = @()
foreach ($release in $supportedReleases) {
    $isLatest = $options.Count -lt 1
    foreach ($image in $Images) {
        [void]$options.Add([ordered]@{
            Image = $isLatest ? $NginxPlusImage : $image
            # The latest version's configuration is named after the image
            # alone, with no NGINX version, as its package always has been.
            Name = $isLatest ? $image : "$($image)_Nginx$($openSourceOf[$release])"
            NginxVersion = $openSourceOf[$release]
            NginxPlusVersion = $release
            RunPerformance = $False
            FullTests = $IsLatest # Only run the full NGINX test suite if this is the latest NGINX Plus version
            PackageRequirement = $True
        })
        if ($isLatest) {
            # Add memory check configurations if this is the latest NGINX Plus version
            [void]$options.Add([ordered]@{
                Image = $image
                Name = "$($image)_Nginx$($openSourceOf[$release])_MemCheck"
                NginxVersion = $openSourceOf[$release]
                MemCheck = $True
            })
            # This configuration's package keeps its name, and is built for
            # the latest NGINX Plus version's open source NGINX.
            [void]$options.Add([ordered]@{
                Image = $NginxPlusImage
                Name = "$($image)_IPI"
                NginxVersion = $openSourceOf[$release]
                RunPerformance = $False
                PackageRequirement = $True
            })
            # The performance configurations, one for each engine. The
            # graphs published to the gh-images branch are named after the
            # configuration, so their names carry no NGINX version and the
            # graph URLs stay the same when the version changes. The
            # performance script runs only the IP intelligence test for
            # _IPI suffixed names, see ci/run-performance-tests.ps1.
            # PackageRequirement is needed for the performance and publish
            # flows to run a configuration's jobs at all, as their configure
            # step filters the others out.
            foreach ($suffix in "", "_IPI") {
                [void]$options.Add([ordered]@{
                    Image = $NginxPlusImage
                    Name = "$($image)$PerformanceSuffix$suffix"
                    NginxVersion = $performanceVersion
                    RunPerformance = $True
                    PackageRequirement = $True
                })
            }
            [void]$options.Add([ordered]@{
                Image = $image
                Name = "$($image)_Nginx$($openSourceOf[$release])_MemCheck_Static"
                NginxVersion = $openSourceOf[$release]
                BuildMethod = "static"
                MemCheck = $True
            })
        }
    }
}

Write-Host "Writing options file to '$RepoName/ci/options.json'"
$Options | ConvertTo-Json > "$RepoName/ci/options.json"
Get-Content "$RepoName/ci/options.json"
