$ErrorActionPreference = "Stop"

$data = "$PSScriptRoot/../cxx/data"

# The step that fetches the assets reads the License Key from
# _51DEGREES_LICENSE_KEY, which common-ci exports before this runs.
$assets = "TAC-HashV41.hash", "20000 Evidence Records.yml"
./steps/fetch-assets.ps1 -Assets $assets
foreach ($asset in $assets) {
    New-Item -ItemType SymbolicLink -Force -Target "$PWD/assets/$asset" -Path "$data/device-detection/$asset"
}

# The IP intelligence tests use the free Asn file, and the performance tests the
# user agents file, which the data repository links to rather than stores, so
# its script downloads them. The shared step no longer fetches the user agents
# file.
$global:LASTEXITCODE = 0
& "$data/get-data-files.ps1" 51Degrees-IPIV4AsnIpiV41.ipi "20000 User Agents.csv"
if ($LASTEXITCODE -ne 0) {
    throw "The Asn data file or the user agents file was not downloaded"
}
