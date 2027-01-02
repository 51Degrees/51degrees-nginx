# Checks that get-newest-nginx.ps1 reads the newest supported version from
# the nginx.org download page. get-newest-nginx.Tests.html is the page's
# mainline, stable and first legacy sections as nginx.org served them on
# 7 December 2026. Run it with Invoke-Pester ci/get-newest-nginx.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'get-newest-nginx.ps1'
    $script:Page = Get-Content -Raw (Join-Path $PSScriptRoot 'get-newest-nginx.Tests.html')
}

Describe 'get-newest-nginx.ps1' {
    It 'reads the mainline version from the saved page' {
        & $script:Script -Html $script:Page | Should -Be '1.31.10'
    }

    It 'takes the stable version when it is the higher' {
        $page = $script:Page -replace '1\.30\.8', '1.32.0'
        & $script:Script -Html $page | Should -Be '1.32.0'
    }

    It 'leaves out the legacy versions' {
        $page = $script:Page -replace '1\.28\.3', '1.99.0'
        & $script:Script -Html $page | Should -Be '1.31.10'
    }

    It 'compares versions as numbers, not as text' {
        $page = $script:Page -replace '1\.30\.8', '1.31.9'
        & $script:Script -Html $page | Should -Be '1.31.10'
    }

    It 'fails when the <_> heading is missing' -ForEach @(
        'Mainline version', 'Legacy versions'
    ) {
        $page = $script:Page.Replace("<h4>$_</h4>", '')
        { & $script:Script -Html $page } | Should -Throw '*section*'
    }

    It 'fails when the section lists no version' {
        $page = $script:Page -replace '/download/nginx-1\.3[01]\.\d+\.tar\.gz', '/download/none'
        { & $script:Script -Html $page } | Should -Throw '*no mainline or stable version*'
    }
}
