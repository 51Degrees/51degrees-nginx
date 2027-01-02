# Checks that invoke-apt-get.ps1 gives apt-get the lists the builds install
# from and no other, and that setup-environment.ps1 runs apt-get only through
# it. Run it with Invoke-Pester ci/invoke-apt-get.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'invoke-apt-get.ps1'
}

Describe 'invoke-apt-get.ps1' {
    BeforeEach {
        $script:Lists = (New-Item -ItemType Directory (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
        # A comment that names a site, and then the lines apt reads.
        $script:Ubuntu = "## See http://help.ubuntu.com/`nTypes: deb`nURIs: http://archive.ubuntu.com/ubuntu/`nSuites: noble"
        Set-Content "$script:Lists/microsoft-prod.list" "# Microsoft`ndeb https://packages.microsoft.com/ubuntu/24.04/prod noble main"
        Set-Content "$script:Lists/azure-cli.sources" "Types: deb`nURIs: https://packages.microsoft.com/repos/azure-cli/"

        # The mock runs in Pester's scope, so what it records is global.
        $global:AptCall = $null
        $global:AptRead = @{}
        $global:AptExitCode = 0
        Mock sudo {
            $global:AptCall = [string[]]$args
            $parts = ($args -like 'Dir::Etc::SourceParts=*') -replace '^[^=]*='
            if ($parts) {
                Get-ChildItem $parts[0] | ForEach-Object {
                    $global:AptRead[$_.Name] = (Get-Content -Raw $_.FullName).TrimEnd()
                }
            }
            & bash -c "exit $global:AptExitCode"
        }
    }

    AfterEach {
        Remove-Variable -Scope Global -Name AptCall, AptRead, AptExitCode -ErrorAction SilentlyContinue
    }

    It 'gives apt-get only the Ubuntu list where that is all the builds have' {
        Set-Content "$script:Lists/ubuntu.sources" $script:Ubuntu

        $log = & $script:Script -Arguments 'update' -Lists $script:Lists 6>&1

        $global:AptCall[0, 1] | Should -Be 'apt-get', '-y'
        $global:AptCall[-1] | Should -Be 'update'
        $global:AptCall | Should -Contain 'Dir::Etc::SourceList=/dev/null'
        $global:AptRead.Keys | Should -Be 'ubuntu.sources'
        $global:AptRead['ubuntu.sources'] | Should -Be $script:Ubuntu
        "$log" | Should -Be 'apt-get reads only ubuntu.sources'
    }

    It 'gives apt-get the NGINX Plus list too, once it is added' {
        Set-Content "$script:Lists/ubuntu.sources" $script:Ubuntu
        Set-Content "$script:Lists/nginx-plus.list" 'deb https://pkgs.nginx.com/plus/ubuntu noble nginx-plus'

        & $script:Script -Arguments 'install', 'nginx-plus=37' -Lists $script:Lists

        $global:AptRead.Keys | Sort-Object | Should -Be 'nginx-plus.list', 'ubuntu.sources'
        $global:AptCall[-2, -1] | Should -Be 'install', 'nginx-plus=37'
    }

    It 'says so, and reads every list, where there is no Ubuntu list of its own' {
        $log = & $script:Script -Arguments 'update' -Lists $script:Lists 6>&1

        $global:AptCall | Should -Be 'apt-get', '-y', 'update'
        "$log" | Should -BeLike "*reads every list*no $script:Lists/ubuntu.sources"
    }

    It 'changes no list on the machine' {
        Set-Content "$script:Lists/ubuntu.sources" $script:Ubuntu
        $before = Get-ChildItem $script:Lists | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" }

        & $script:Script -Arguments 'update' -Lists $script:Lists

        Get-ChildItem $script:Lists | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" } |
            Should -Be $before
    }

    It 'fails when apt-get fails' {
        $global:AptExitCode = 100
        { & $script:Script -Arguments 'update' -Lists $script:Lists } | Should -Throw '*100*'
    }
}

Describe 'setup-environment.ps1' {
    BeforeAll {
        $tree = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $PSScriptRoot 'setup-environment.ps1'), [ref]$null, [ref]$null)
        $script:Commands = @($tree.FindAll(
                { $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true))
    }

    It 'runs apt-get only through invoke-apt-get.ps1' {
        $script:Commands | Where-Object {
            $_.CommandElements.Extent.Text -match '^[''"]?(\S*/)?apt(-get)?[''"]?$'
        } | Should -BeNullOrEmpty
    }

    It 'updates the lists in every configuration before it installs the build tools' {
        # The calls that are in no if, in order. A command that only names the
        # script is not a call of it.
        $always = @($script:Commands | Where-Object {
                $_.CommandElements[0].Extent.Text -eq '$PSScriptRoot/invoke-apt-get.ps1' -and
                $_.InvocationOperator -eq 'Ampersand'
            } | Where-Object {
                for ($parent = $_.Parent; $parent; $parent = $parent.Parent) {
                    if ($parent -is [System.Management.Automation.Language.IfStatementAst]) { return $false }
                }
                $true
            } | ForEach-Object { $_.CommandElements[1].Extent.Text })

        $always[0] | Should -Be 'update'
        $always -match '\binstall\b.*\bcmake\b' | Should -Not -BeNullOrEmpty
    }
}
