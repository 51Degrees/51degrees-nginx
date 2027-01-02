# Runs apt-get with only the package lists this repository's builds install
# from, which are Ubuntu's own and, once it is added, NGINX Plus's. GitHub's
# runner also lists other companies' sites, and apt-get update fails when one
# of them answers with an error. No list on the machine is changed.
param(
    # What apt-get is to do, such as update, or install and the package names.
    # The script adds -y.
    [Parameter(Mandatory)][string[]]$Arguments,
    # The folder that holds the machine's package lists.
    [string]$Lists = '/etc/apt/sources.list.d'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$options = @()
$chosen = $null
try {
    if (Test-Path "$Lists/ubuntu.sources") {
        # apt reads one folder of lists, so the ones it may read are copied
        # into a folder of their own. What apt has already fetched from the
        # others is kept.
        $chosen = New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) "apt-lists-$([guid]::NewGuid())")
        $names = @('ubuntu.sources', 'nginx-plus.list' | Where-Object { Test-Path "$Lists/$_" })
        foreach ($name in $names) {
            Copy-Item "$Lists/$name" $chosen
        }
        Write-Host "apt-get reads only $($names -join ' and ')"
        $options = '-o', 'Dir::Etc::SourceList=/dev/null',
            '-o', "Dir::Etc::SourceParts=$($chosen.FullName)",
            '-o', 'APT::Get::List-Cleanup=false'
    }
    else {
        Write-Host "apt-get reads every list on this machine, as there is no $Lists/ubuntu.sources"
    }
    sudo apt-get -y @options @Arguments
}
finally {
    if ($chosen) {
        Remove-Item -Recurse $chosen
    }
}
