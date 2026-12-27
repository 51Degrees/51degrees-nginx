# Checks that get-nginx-tests-commit.ps1 chooses the nginx-tests commit of an
# open source NGINX by its version, and of an NGINX Plus by its release where
# that is listed, and that each run of the tests has the commit of its own
# binary. Run it with Invoke-Pester ci/get-nginx-tests-commit.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'get-nginx-tests-commit.ps1'
    $script:Plus37 = 'cf2b5bf5f98f578a0a3da13c8c507c996f5f74fe'
    $script:To1313 = 'd87ee27450e662f2942fe9653391ed3351d91ca4'
    $script:Newest = '25320bfddec3fd53383ed6623aa7d1d2e791bebf'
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
            Should -Be $script:To1313
    }

    It 'chooses the NGINX Plus 37 commit for NGINX Plus <plus> on NGINX <version>' -ForEach @(
        @{ Plus = '37.0.9'; Version = '1.29.8' }
        @{ Plus = '37.3.1'; Version = '1.31.8' }
        @{ Plus = '37'; Version = '1.29.8' }
        @{ Plus = '37.4.1'; Version = '1.31.11' }
    ) {
        & $script:Script -NginxVersion $Version -NginxPlusVersion $Plus |
            Should -Be $script:Plus37
    }

    It 'gives a newer NGINX Plus release the newest listed commit' {
        & $script:Script -NginxVersion '1.33.0' -NginxPlusVersion '38.1.0' |
            Should -Be $script:Plus37
    }

    It 'chooses by NGINX version <version> with no NGINX Plus release' -ForEach @(
        @{ Version = '1.29.8'; Name = 'To1313' }
        @{ Version = '1.31.8'; Name = 'Newest' }
        @{ Version = '1.31.11'; Name = 'Newest' }
    ) {
        & $script:Script -NginxVersion $Version -NginxPlusVersion '' |
            Should -Be (Get-Variable -Scope Script -Name $Name -ValueOnly)
    }

    It 'gives setup-environment.ps1 the commit of the open source NGINX' {
        $setup = Get-Content -Raw (Join-Path $PSScriptRoot 'setup-environment.ps1')
        $setup | Should -Match 'get-nginx-tests-commit\.ps1 -NginxVersion \$NginxVersion\r?\n'
        $setup | Should -Match 'git reset --hard \$TestCommit'
    }

    It 'gives run-unit-tests.ps1 the commit of NGINX Plus between the two full runs' {
        # The commands the script calls, in order, as PowerShell reads them. A
        # comment is not one.
        $tree = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $PSScriptRoot 'run-unit-tests.ps1'), [ref]$null, [ref]$null)
        $commands = @($tree.FindAll(
            { $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) |
            Sort-Object { $_.Extent.StartOffset })
        $order = foreach ($start in @(
            'make test-full '
            '& $PSScriptRoot/get-nginx-tests-commit.ps1 -NginxVersion $NginxVersion -NginxPlusVersion $NginxPlusVersion'
            'git -C tests/nginx-tests reset --hard $plusCommit'
            'prove --formatter '
        )) {
            $found = @($commands | Where-Object { $_.Extent.Text.StartsWith($start) })
            $found.Count | Should -Be 1 -Because "the script calls '$start' once"
            $commands.IndexOf($found[0])
        }
        $order | Should -Be ($order | Sort-Object)
        $choice = $commands[$order[1]].Parent.Parent
        $choice | Should -BeOfType ([System.Management.Automation.Language.AssignmentStatementAst])
        $choice.Left.Extent.Text | Should -Be '$plusCommit'
    }
}
