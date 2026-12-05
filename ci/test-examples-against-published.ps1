param(
    # Writes the latest release's tag and the packages to test, as JSON, and
    # stops, so that the workflow can test each package in a job of its own.
    [switch]$ListPackages,
    # The release whose package is tested, as its tag.
    [string]$Tag,
    # The package, as the name of the release's zip without .zip.
    [string]$Package,
    # The open source NGINX version the package is built for.
    [string]$NginxVersion,
    # A checkout of the release's tag, whose examples and example tests run.
    [string]$Release,
    # The folder holding the data files, as the fetch-assets action writes it.
    [string]$Assets,
    # The Device Detection data files the examples are tested on, in turn.
    [string[]]$HashFiles = @('TAC-HashV41.hash', '51Degrees-LiteV4.1.hash'),
    # The IP Intelligence data file, the free one the other builds use.
    [string]$IpiFile = '51Degrees-LiteIpiV41.ipi',
    # An empty folder for the package and the test results.
    [string]$WorkFolder,
    [string]$Repository = '51Degrees/51degrees-nginx'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

# Tests the examples against a package as a customer takes it, the zip on the
# GitHub release, with nothing built from this repository. The modules in the
# zip are loaded into the official NGINX image of the version the zip is built
# for, and the release's own example tests run there through make, as
# ci/run-integration-tests.ps1 runs them on a build. The run fails on a
# missing data file, a module NGINX would not load, and a test that fails or
# skips.

$ModuleNames = @('ngx_http_51D_module.so', 'ngx_http_51D_ipi_module.so')

# The release's zips and the NGINX version each is built for. Each package
# entry in the release's ci/options.json is built and zipped as
# package_<Name>.zip, so every such entry must have its zip on the release,
# and every zip an entry.
if ($ListPackages) {
    $Tag = gh release view -R $Repository --json tagName --jq .tagName
    $zips = @(gh release view $Tag -R $Repository --json assets --jq '.assets[].name' |
        Where-Object { $_ -like 'package_*.zip' })
    $encoded = gh api "repos/$Repository/contents/ci/options.json?ref=$Tag" --jq .content
    $options = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded -join '')) |
        ConvertFrom-Json
    $packages = @($options | Where-Object PackageRequirement | ForEach-Object {
        [ordered]@{ package = "package_$($_.Name)"; nginx = $_.NginxVersion }
    })
    $missing = @($packages | Where-Object { "$($_.package).zip" -cnotin $zips })
    if ($missing) { throw "Release $Tag has no zip for $($missing.package -join ', ')" }
    $unknown = @($zips | Where-Object { $_ -cnotin @($packages | ForEach-Object { "$($_.package).zip" }) })
    if ($unknown) { throw "ci/options.json at $Tag names no NGINX version for $($unknown -join ', ')" }
    [ordered]@{ tag = $Tag; include = $packages } | ConvertTo-Json -Compress -Depth 3
    exit 0
}

foreach ($name in 'Tag', 'Package', 'NginxVersion', 'Release', 'Assets', 'WorkFolder') {
    if (!(Get-Variable $name -ValueOnly)) { throw "-$name is needed" }
}
if ($NginxVersion -cnotmatch '^\d+\.\d+\.\d+$') { throw "$NginxVersion is not an NGINX version" }

# Every data file is there before anything else runs. Docker mounts each file
# itself, so a link to it is followed to the file.
$dataFiles = [ordered]@{}
foreach ($file in @($HashFiles) + $IpiFile) {
    $path = Join-Path $Assets $file
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "$file is missing from $Assets, so the tests that read it would not run"
    }
    $dataFiles[$file] = (realpath $path)
}

$Release = (Resolve-Path $Release).Path
foreach ($path in 'Makefile', 'examples', 'tests/examples') {
    if (!(Test-Path (Join-Path $Release $path))) { throw "$Release has no $path" }
}
$WorkFolder = (New-Item -ItemType Directory -Force $WorkFolder).FullName
if (Get-ChildItem $WorkFolder) { throw "$WorkFolder is not empty" }
$results = (New-Item -ItemType Directory "$WorkFolder/results").FullName

# The zip holds a folder named after it, with the two modules in it. The tests
# load the modules from build/modules in the checkout, where a build puts them.
Write-Host "Downloading $Package.zip from release $Tag"
gh release download $Tag -R $Repository -p "$Package.zip" -D "$WorkFolder/zip"
Expand-Archive "$WorkFolder/zip/$Package.zip" "$WorkFolder/zip"
$modules = New-Item -ItemType Directory -Force (Join-Path $Release 'build/modules')
foreach ($module in $ModuleNames) {
    $path = "$WorkFolder/zip/$Package/$module"
    if (!(Test-Path -LiteralPath $path)) { throw "$Package.zip has no $Package/$module" }
    Copy-Item $path $modules
}

# The official image of that NGINX version, with what the tests need added.
# The tests run NGINX as the image's nginx user, and those that write their
# own configuration leave NGINX's temporary folders at the image's built in
# paths, so that user is given the folder that holds them.
$image = "nginx:$NginxVersion"
$testImage = "51degrees-examples-published:$NginxVersion"
docker pull -q $image
$installs = 'make curl ca-certificates perl liburi-perl libtap-formatter-junit-perl'
@"
FROM $image
RUN apt-get update && apt-get install -y --no-install-recommends $installs && rm -rf /var/lib/apt/lists/*
RUN mkdir -p /var/cache/nginx && chown -R nginx:nginx /var/cache/nginx
"@ | docker build -q -t $testImage -
$version = docker run --rm $testImage nginx -v 2>&1
if ("$version" -cnotmatch "nginx/$([regex]::Escape($NginxVersion))$") {
    throw "$image runs $version, not NGINX $NginxVersion"
}

# NGINX loads a module only when the module's signature, which the build's
# configure options decide, matches the binary's, so a difference is found
# here with both signatures rather than as an NGINX start up error in every
# test.
$signature = '\d+,\d+,\d+,[01]{30,}'
function Get-Signature([string]$Path) {
    $text = [Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes($Path))
    $found = @([regex]::Matches($text, $signature) | ForEach-Object Value | Sort-Object -Unique)
    if ($found.Count -ne 1) { throw "$Path does not hold one module signature" }
    $found[0]
}
$container = docker create $testImage
try {
    docker cp -q "${container}:/usr/sbin/nginx" "$WorkFolder/nginx"
} finally {
    docker rm $container | Out-Null
}
$binarySignature = Get-Signature "$WorkFolder/nginx"
foreach ($module in $ModuleNames) {
    $moduleSignature = Get-Signature (Join-Path $modules $module)
    if ($moduleSignature -cne $binarySignature) {
        throw "$module has signature $moduleSignature, and NGINX $NginxVersion $binarySignature"
    }
}
Write-Host "NGINX $NginxVersion and both modules have signature $binarySignature"

# NGINX also refuses a module built for another version, so both modules are
# loaded once on their own, where the error says only that.
$loadCheck = @'
printf 'load_module %s;\n' /modules/*.so > /tmp/load.conf
printf 'events {}\n' >> /tmp/load.conf
nginx -t -c /tmp/load.conf
'@
docker run --rm -v "${modules}:/modules:ro" $testImage sh -c $loadCheck

# The container copies the checkout and runs the tests in the copy as the
# image's nginx user. NGINX started by root runs its workers as that user, who
# could not read the folders the tests write, and the copy keeps the files
# the tests write out of the checkout whoever runs Docker. make finds the
# NGINX binary in the checkout, so a link puts the image's there. The data
# file paths reach make from the environment, which it reads as it does its
# command line.
$run = @'
set -e
cp -R /work/release /tmp/release
ln -sf /usr/sbin/nginx /tmp/release/nginx
mkdir /tmp/results
chown -R nginx:nginx /tmp/release /tmp/results
cd /tmp/release
status=0
setpriv --reuid=nginx --regid=nginx --init-groups make test-examples \
    _51DEGREES_DONT_CLEAN_TESTS=1 "_51DEGREES_TEST_OUTPUT=/tmp/results/$1" || status=$?
cp /tmp/results/* /results/ || true
exit $status
'@
$ddName = '_51DEGREES_DD_PATH'
$ipiName = '_51DEGREES_IPI_PATH'
$testFiles = @(Get-ChildItem (Join-Path $Release 'tests/examples') -Filter *.t |
    ForEach-Object { "tests/examples/$($_.Name)" })
$totals = @{ Passed = 0; Failed = 0; Skipped = 0 }
$problems = [Collections.Generic.List[string]]::new()

foreach ($hashFile in $HashFiles) {
    $report = "${Package}_$([IO.Path]::GetFileNameWithoutExtension($hashFile)).xml"
    Write-Host "`nTesting the examples with $Package on NGINX $NginxVersion and $hashFile"
    $mounts = @(
        '-v', "${Release}:/work/release:ro",
        '-v', "${results}:/results",
        '-v', "$($dataFiles[$hashFile]):/assets/${hashFile}:ro",
        '-v', "$($dataFiles[$IpiFile]):/assets/${IpiFile}:ro")
    $environment = @(
        '--env', "$ddName=/assets/$hashFile",
        '--env', "$ipiName=/assets/$IpiFile")
    # The exit code is checked after the report is read, so a failing run
    # still says which tests passed.
    $PSNativeCommandUseErrorActionPreference = $false
    docker run --rm @mounts @environment $testImage sh -c $run sh $report
    $makeExit = $LASTEXITCODE
    $PSNativeCommandUseErrorActionPreference = $true
    if ($makeExit -ne 0) { $problems.Add("$hashFile`: make test-examples exited with $makeExit") }

    # The JUnit report has a test suite for each test file, with a test case
    # for each test and the test file's output. The test case does not say
    # that a test skipped, so the output's "ok <n> # skip" lines do. Every test
    # file runs, and none skips a test.
    $path = Join-Path $results $report
    if (!(Test-Path $path)) {
        $problems.Add("$hashFile`: no report")
        continue
    }
    $suites = @(([xml](Get-Content -Raw $path)).testsuites.testsuite)
    $passed = 0; $failed = 0; $skipped = 0
    foreach ($testFile in $testFiles) {
        $suiteName = $testFile -replace '[^A-Za-z0-9]', '_'
        $suite = $suites | Where-Object { $_.name -ceq $suiteName }
        $cases = @($suite.testcase | Where-Object { $_ })
        if (!$suite -or $cases.Count -eq 0) {
            $problems.Add("$hashFile`: $testFile ran no test")
            continue
        }
        $skips = @([regex]::Matches($suite.'system-out'.InnerText, '(?im)^ok (\d+)\b.*#\s*skip.*$') |
            ForEach-Object Value)
        foreach ($skip in $skips) { $problems.Add("$hashFile`: $testFile $skip") }
        $failing = @($cases | Where-Object { $_.failure -or $_.error })
        foreach ($case in $failing) { $problems.Add("$hashFile`: $testFile failed $($case.name)") }
        $failed += $failing.Count
        $skipped += $skips.Count
        $passed += $cases.Count - $failing.Count - $skips.Count
        # A test file that dies or plans more tests than it runs fails its
        # suite without a failing test case.
        if ([int]$suite.failures + [int]$suite.errors -gt $failing.Count) {
            $problems.Add("$hashFile`: $testFile did not finish as planned")
        }
    }
    Write-Host "$hashFile`: $passed passed, $failed failed, $skipped skipped, in $($testFiles.Count) test files"
    $totals.Passed += $passed; $totals.Failed += $failed; $totals.Skipped += $skipped
}

Write-Host "`n$Package on NGINX $NginxVersion`: $($totals.Passed) passed, $($totals.Failed) failed, $($totals.Skipped) skipped"
foreach ($problem in $problems) { Write-Host "  $problem" }
if ($problems.Count -gt 0 -or $totals.Passed -eq 0) { exit 1 }
