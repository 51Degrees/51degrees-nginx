# Checks that get-nginx-tests-commit.ps1 chooses the nginx-tests commit by
# NGINX Plus release where one is listed, and otherwise by NGINX version. Run
# it with Invoke-Pester ci/get-nginx-tests-commit.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'get-nginx-tests-commit.ps1'
    $script:Plus37 = 'cf2b5bf5f98f578a0a3da13c8c507c996f5f74fe'
    $script:Latest = 'd87ee27450e662f2942fe9653391ed3351d91ca4'
}

Describe 'get-nginx-tests-commit.ps1' {
    It 'chooses <commit> for NGINX <version>' -ForEach @(
        @{ Version = '1.19.0'; Commit = '6bf30e564c06b404876f0bd44ace8431b3541f24' }
        @{ Version = '1.19.5'; Commit = '6bf30e564c06b404876f0bd44ace8431b3541f24' }
        @{ Version = '1.19.8'; Commit = '3356f91a3fdae372d0946e4c89a9413f558c8017' }
        @{ Version = '1.23.2'; Commit = '3356f91a3fdae372d0946e4c89a9413f558c8017' }
        @{ Version = '1.23.3'; Commit = 'd87ee27450e662f2942fe9653391ed3351d91ca4' }
        @{ Version = '1.31.3'; Commit = 'd87ee27450e662f2942fe9653391ed3351d91ca4' }
        @{ Version = '1.31.4'; Commit = '25320bfddec3fd53383ed6623aa7d1d2e791bebf' }
        @{ Version = '1.31.11'; Commit = '25320bfddec3fd53383ed6623aa7d1d2e791bebf' }
    ) {
        & $script:Script -NginxVersion $Version | Should -Be $Commit
    }

    It 'chooses by NGINX version for NGINX Plus <plus>' -ForEach @(
        @{ Plus = '25' }, @{ Plus = '33' }, @{ Plus = '36' }
    ) {
        & $script:Script -NginxVersion '1.29.3' -NginxPlusVersion $Plus |
            Should -Be $script:Latest
    }

    It 'chooses the NGINX Plus 37 commit for NGINX Plus <plus> on NGINX <version>' -ForEach @(
        @{ Plus = '37.0.9'; Version = '1.29.8' }
        @{ Plus = '37.3.1'; Version = '1.31.8' }
        @{ Plus = '37'; Version = '1.29.8' }
    ) {
        & $script:Script -NginxVersion $Version -NginxPlusVersion $Plus |
            Should -Be $script:Plus37
    }

    It 'gives a newer NGINX Plus release the newest listed commit' {
        & $script:Script -NginxVersion '1.33.0' -NginxPlusVersion '38.1.0' |
            Should -Be $script:Plus37
    }

    It 'chooses by NGINX version with no NGINX Plus release' {
        & $script:Script -NginxVersion '1.29.8' -NginxPlusVersion '' |
            Should -Be $script:Latest
    }

    It 'gives setup-environment.ps1 the commit it checks out' {
        $setup = Get-Content -Raw (Join-Path $PSScriptRoot 'setup-environment.ps1')
        $setup | Should -Match 'get-nginx-tests-commit\.ps1 -NginxVersion \$NginxVersion -NginxPlusVersion \$NginxPlusVersion'
        $setup | Should -Match 'git reset --hard \$TestCommit'
    }
}
