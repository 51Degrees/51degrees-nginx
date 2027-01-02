$ErrorActionPreference = "Stop"

$data = "$PSScriptRoot/../cxx/data"

# Every data file the tests read is an asset, which the run caches once, so a
# test job restores the files rather than downloading them. The step that
# fetches them reads the License Key from _51DEGREES_LICENSE_KEY.
$assets = "TAC-HashV41.hash", "20000 Evidence Records.yml"
$enterpriseIpi = "51Degrees-EnterpriseIpiV41.ipi"
$liteHash = "51Degrees-LiteV4.1.hash"
$liteIpi = "51Degrees-LiteIpiV41.ipi"
./steps/fetch-assets.ps1 -Assets ($assets + $enterpriseIpi + $liteHash + $liteIpi)
foreach ($asset in $assets) {
    New-Item -ItemType SymbolicLink -Force -Target "$PWD/assets/$asset" -Path "$data/device-detection/$asset"
}

# The IP intelligence performance test measures the Enterprise file, as the
# device detection one measures the TAC file. It is linked, not copied,
# because it is several GB.
New-Item -ItemType SymbolicLink -Force -Target "$PWD/assets/$enterpriseIpi" -Path "$data/ip-intelligence/$enterpriseIpi"

# The free files go where a fresh clone's data submodule keeps them, which is
# where the tests and examples look by default. The examples use the two Lite
# files. The data repository names the Lite IP intelligence file
# 51Degrees-LiteV41.ipi.
Copy-Item "assets/$liteHash" "$data/device-detection"
Copy-Item "assets/$liteIpi" "$data/ip-intelligence/51Degrees-LiteV41.ipi"
