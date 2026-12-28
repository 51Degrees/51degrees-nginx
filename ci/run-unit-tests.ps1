param(
    [string]$Name = "1.21.3_dynamic",
    [string]$NginxVersion = "1.21.3",
    [string]$BuildMethod = "dynamic",
    [bool]$FullTests = $False,
    [bool]$MemCheck = $False,
    # The NGINX Plus release the full test suite runs against.
    [string]$NginxPlusVersion
)
$ErrorActionPreference = "Stop"

$failed = $false

# A static build links the module into the Nginx binary, so the tests must
# not try to load it with load_module. Pass _51DEGREES_STATIC_BUILD through
# to make so the load_module directive is omitted.
$staticBuild = $BuildMethod -eq 'static' ? '_51DEGREES_STATIC_BUILD=1' : $null

$assets = "$PWD/assets"

$repo = (Get-Item $PSScriptRoot/..).FullName
Push-Location $repo
try {
    # Create the output directory
    $results = New-Item -ItemType directory -Force -Path test-results/unit

    # The tests of the CI scripts run in a process of their own, as Pester
    # writes into the scope that calls it.
    Write-Host "Running the CI script tests"
    pwsh -NoProfile -Command "`$run = New-PesterConfiguration; `$run.Run.Path = 'ci'; `$run.Run.Exit = `$true; `$run.Output.Verbosity = 'Detailed'; Invoke-Pester -Configuration `$run"
    if ($LASTEXITCODE -ne 0) { $failed = $true }

    Write-Host "Running 51Degrees unit tests"
    make test $staticBuild "_51DEGREES_DD_PATH=$assets/TAC-HashV41.hash" _51DEGREES_TEST_OUTPUT=$results/$Name.xml || $($failed = $true)
    # Output the full results file, as some bits are not reported in GitHub
    Get-Content -Raw $results/$Name.xml

    if ($FullTests -eq $True) {
        $env:ALLOW_PASSING_TODOS = 'yep' # don't consider Nginx's todo tests as failures

        # Some of NGINX's own tests give the old worker 6 seconds to exit after a
        # reload, which a GitHub runner does not always manage, with the module
        # loaded or not, so both full runs give them 30 seconds.
        $extendWaits = {
            $wait = '(?m)for \(1 \.\. 30\) \{(\r?\n[^\n]*read_file\(''error\.log''\)[^\n]*exited with code)'
            $patched = @()
            foreach ($file in Get-ChildItem tests/nginx-tests -Filter *.t -ErrorAction SilentlyContinue) {
                $text = Get-Content -Raw $file.FullName
                if ($text -match $wait) {
                    Set-Content -NoNewline -Path $file.FullName -Value ($text -replace $wait, 'for (1 .. 150) {$1')
                    $patched += $file.Name
                }
            }
            if ($patched.Count -gt 0) {
                Write-Host "The reload waits up to 30 seconds in $($patched -join ', ')"
            } else {
                Write-Host "::warning::No reload wait was found in NGINX's tests, so none is changed"
            }
        }
        & $extendWaits

        # If full tests are requested, then run the full test suite (NGINX core tests, with the module enabled)
        Write-Host "Running full NGINX unit tests"
        make test-full _51DEGREES_DONT_CLEAN_TESTS=1 "_51DEGREES_DD_PATH=$assets/TAC-HashV41.hash" _51DEGREES_TEST_OUTPUT=$results/${Name}_Full.xml || $($failed = $true)

        # Now do the same with the NGINX Plus executable
        Write-Host "Running full NGINX unit tests against NGINX Plus"

        # NGINX Plus has the nginx-tests commit of its own release. Checking it
        # out puts back every file of the suite, so the waits are changed again.
        $plusCommit = & $PSScriptRoot/get-nginx-tests-commit.ps1 -NginxVersion $NginxVersion -NginxPlusVersion $NginxPlusVersion
        Write-Host "nginx-tests commit for NGINX Plus $($NginxPlusVersion): $plusCommit"
        git -C tests/nginx-tests reset --hard $plusCommit
        if ($LASTEXITCODE -ne 0) { throw "nginx-tests has no commit $plusCommit" }
        & $extendWaits

        # NGINX Plus 37.0.x fails seven of control_api.t's subtests, about the
        # control API's connection limit and request target parsing, which
        # NGINX Plus 37.3.x passes. They are marked expected to fail on
        # 37.0.x, and print a line if they pass.
        $marked = @(& $PSScriptRoot/mark-control-api-todos.ps1 -Path tests/nginx-tests/control_api.t -NginxPlusVersion $NginxPlusVersion)
        if ($marked.Count -gt 0) {
            Write-Host "control_api.t subtests marked expected to fail on NGINX Plus $($NginxPlusVersion): $($marked -join ', ')"
        }

        # For mgmt module we need to set permissions to nginx-mgmt-state
        sudo chmod -R a+xrw /var/lib

        # As we're not using the makefile, we need to set the environment variables ourselves, and add common path to license_token
        $env:TEST_NGINX_BINARY="/usr/sbin/nginx"
        $env:TEST_NGINX_GLOBALS="mgmt {license_token /etc/nginx/license.jwt;} load_module $repo/build/modules/ngx_http_51D_module.so;"
        $env:TEST_NGINX_GLOBALS_HTTP="51D_file_path $repo/cxx/data/device-detection/TAC-HashV41.hash;"
        prove --formatter TAP::Formatter::JUnit -v tests/51degrees.t tests/51degrees_own_match.t tests/51degrees_web_bot_auth.t tests/51degrees_web_bot_auth_http2.t tests/51degrees_web_bot_auth_settings.t tests/51degrees_web_bot_auth_request.t tests/51degrees_web_bot_auth_cache.t tests/51degrees_web_bot_auth_memory.t tests/51degrees_sent_headers.t tests/nginx-tests :: TAC-HashV41.hash > $results/${Name}_Full_Plus.xml || $($failed = $true)
        # Unset the environment variables for future tests.
        $env:TEST_NGINX_BINARY=""
        $env:TEST_NGINX_GLOBALS=""
        $env:TEST_NGINX_GLOBALS_HTTP=""
    }
} finally {
    Pop-Location
}

exit $failed ? 1 : 0
