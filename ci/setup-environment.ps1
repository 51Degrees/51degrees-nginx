param(
    [Parameter(Mandatory)][string]$RepoName,
    [bool]$FullTests,
    [string]$Name = "1.21.3 dynamic",
    [string]$NginxVersion = "1.21.3",
    [string]$NginxPlusVersion = "25",
    [string]$BuildMethod = "dynamic"
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$RepoPath = [IO.Path]::Combine($pwd, $RepoName)
$TestsPath = [IO.Path]::Combine($RepoPath, "tests")

# Get the version of nginx-tests to use with the open source NGINX. Where new
# tests have been introduced, previous versions of NGINX do not always pass
# them. run-unit-tests.ps1 changes to the commit of NGINX Plus for its run.
$TestCommit = & $PSScriptRoot/get-nginx-tests-commit.ps1 -NginxVersion $NginxVersion
Write-Output "nginx-tests commit for NGINX $($NginxVersion): $TestCommit"


# Download the nginx-tests repository
Write-Output "Moving into $TestsPath"
Push-Location $TestsPath
try {
    Write-Output "Clean any existing nginx-tests folder."
    if (Test-Path -Path nginx-tests) {
        Remove-Item nginx-tests -Recurse -Force
    }

    Write-Output "Clone the nginx-tests source."
    git clone https://github.com/nginx/nginx-tests.git

    Write-Output "Moving into nginx-tests."
    Push-Location nginx-tests

    try {
        if ($Null -ne $TestCommit) {
            Write-Output "Checkout to before the breaking changes for this version."
            git reset --hard $TestCommit
        }
    }
    finally {
        Pop-Location
    }
}
finally {
    Pop-Location
}

# If full tests are requested, then we'll need to install NGINX Plus
if ($FullTests -eq $True) {
    # The key, the certificate, and the license token of the NGINX Plus
    # subscription come from the environment.
    foreach ($secret in 'NGINX_PLUS_KEY', 'NGINX_PLUS_CERT', 'NGINX_PLUS_JWT_TOKEN') {
        if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($secret))) {
            throw "$secret is not set, so NGINX Plus cannot be installed."
        }
    }

    Write-Output "Uninstall existing Nginx"
    & $PSScriptRoot/invoke-apt-get.ps1 'purge', 'nginx'

    Write-Output "Create ssl directory for Nginx Plus"
    sudo mkdir -p /etc/ssl/nginx
    sudo mkdir -p /etc/nginx

# Write the key and certificate files for NGINX Plus so it can be installed.
    Write-Output "Copy NGINX Plus credentials to the created directory"
    $env:NGINX_PLUS_KEY | sudo cp /dev/stdin /etc/ssl/nginx/nginx-repo.key
    $env:NGINX_PLUS_CERT | sudo cp /dev/stdin /etc/ssl/nginx/nginx-repo.crt
    $env:NGINX_PLUS_JWT_TOKEN | sudo cp /dev/stdin /etc/nginx/license.jwt

    Write-Output "Setting permissions for the certificates"
    sudo chown -R root:root /etc/ssl/nginx
    sudo chmod -R a+r /etc/ssl/nginx
    sudo chmod -R a+r /etc/nginx

    ls -l /etc/ssl
    ls -l /etc/ssl/nginx
    ls -l /etc/nginx

    Write-Output "Certificate expiration date:"
    openssl x509 -enddate -noout -in /etc/ssl/nginx/nginx-repo.crt

    Write-Output "Install apt utils"
    & $PSScriptRoot/invoke-apt-get.ps1 'install', 'apt-transport-https', 'lsb-release', 'ca-certificates', 'wget', 'gnupg2', 'ubuntu-keyring'

    # The keyring file is the one the repository line names in signed-by.
    # apt-key, which older steps used, is not in Ubuntu 26.04.
    Write-Output "Download the NGINX signing key into the keyring the repository names"
    curl -fsSLO https://cs.nginx.com/static/keys/nginx_signing.key
    sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/nginx-archive-keyring.gpg ./nginx_signing.key

    Write-Output "Add Nginx Plus repository"
    printf "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://pkgs.nginx.com/plus/ubuntu $(lsb_release -cs) nginx-plus\n" | sudo tee /etc/apt/sources.list.d/nginx-plus.list

    Write-Output "Download nginx-plus apt configuration files to /etc/apt/apt.conf.d"
    sudo wget -P /etc/apt/apt.conf.d https://cs.nginx.com/static/files/90pkgs-nginx

    Write-Output "Update the repository and install Nginx Plus"
    & $PSScriptRoot/invoke-apt-get.ps1 update
    $packageVersion = ((apt-cache show nginx-plus | Select-String -CaseSensitive '^Version: ') -replace 'Version: ' -clike "$NginxPlusVersion-*")[0]
    & $PSScriptRoot/invoke-apt-get.ps1 'install', "nginx-plus=$packageVersion"

    Write-Output "Check if installation was successful"
    /usr/sbin/nginx -v 2>&1 | grep -F $NginxVersion || $(throw "Failed to install Nginx Plus $NginxVersion")
}

Write-Output "Install Apache dev for performance tests"
& $PSScriptRoot/invoke-apt-get.ps1 update
& $PSScriptRoot/invoke-apt-get.ps1 'install', 'cmake', 'apache2-dev', 'libapr1-dev', 'libaprutil1-dev'

# Install any extra requirements for the module. NGINX reads PCRE2 from
# 1.21.5, and Ubuntu 26.04 has no PCRE1 (libpcre3).
Write-Output "Installing NGINX dependencies"
& $PSScriptRoot/invoke-apt-get.ps1 'install', 'make', 'zlib1g-dev', 'libpcre2-dev'

# Install perl libraries
Write-Output 'Install perl libraries for test output formatters'
& $PSScriptRoot/invoke-apt-get.ps1 'install', 'libtap-formatter-junit-perl'
