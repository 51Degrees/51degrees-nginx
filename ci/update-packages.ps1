param(
    [Parameter(Mandatory)][string]$RepoName,
    [string[]]$Images = "ubuntu-latest"
)
$ErrorActionPreference = "Stop"

Write-Host "Fetching the NGINX Plus releases page..."
$req = Invoke-WebRequest "https://docs.nginx.com/nginx/releases/"

Write-Host "Parsing the supported releases..."
$releases = @(& $PSScriptRoot/get-nginx-plus-releases.ps1 -Html $req.Content)
$releases | ForEach-Object { Write-Host "NGINX Plus $($_.NginxPlusVersion) ($($_.Track)) is based on NGINX $($_.NginxVersion)" }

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
# Ubuntu 26.04, which ubuntu-latest now is, so the configurations that install
# NGINX Plus for the full test suite run on 24.04. A module built there also
# loads where every supported NGINX Plus release runs. The performance
# configurations run there too, the platform their graphs have been measured
# on.
$NginxPlusImage = 'ubuntu-24.04'

Write-Host "Building options array..."
[Collections.ArrayList]$options = @()
# The releases come R releases first, newest first, then the PLS releases.
# The first is the latest, whose configuration is named after the image alone
# and which the memory check, IP intelligence and performance configurations
# go with. That is R36 while it is supported, and the newest LTS release once
# no R release is. Each PLS release, the newest LTS patch release of each and
# the newest Continuous Release, is tested against NGINX Plus itself with the
# full NGINX test suite, as is the latest. The other configurations are named
# after their open source NGINX version, and after their NGINX Plus version
# too when another configuration has that name.
foreach ($release in $releases) {
    $isLatest = $options.Count -lt 1
    $isPls = $release.Track -ne 'R'
    foreach ($image in $Images) {
        $name = "$($image)_Nginx$($release.NginxVersion)"
        if ($options | Where-Object { $_.Name -eq $name }) {
            $name = "$($name)_Plus$($release.NginxPlusVersion)"
        }
        [void]$options.Add([ordered]@{
            Image = $isLatest -or $isPls ? $NginxPlusImage : $image
            # The latest version's configuration is named after the image
            # alone, with no NGINX version, as its package always has been.
            Name = $isLatest ? $image : $name
            NginxVersion = $release.NginxVersion
            NginxPlusVersion = $release.NginxPlusVersion
            RunPerformance = $False
            FullTests = $isLatest -or $isPls
            PackageRequirement = $True
        })
        if ($isLatest) {
            # Add memory check configurations if this is the latest NGINX Plus version
            [void]$options.Add([ordered]@{
                Image = $image
                Name = "$($image)_Nginx$($release.NginxVersion)_MemCheck"
                NginxVersion = $release.NginxVersion
                MemCheck = $True
            })
            # This configuration's package keeps its name, and is built for
            # the latest NGINX Plus version's open source NGINX.
            [void]$options.Add([ordered]@{
                Image = $NginxPlusImage
                Name = "$($image)_IPI"
                NginxVersion = $release.NginxVersion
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
                Name = "$($image)_Nginx$($release.NginxVersion)_MemCheck_Static"
                NginxVersion = $release.NginxVersion
                BuildMethod = "static"
                MemCheck = $True
            })
        }
    }
}

Write-Host "Writing options file to '$RepoName/ci/options.json'"
$Options | ConvertTo-Json > "$RepoName/ci/options.json"
Get-Content "$RepoName/ci/options.json"
