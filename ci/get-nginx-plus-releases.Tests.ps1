# Checks that get-nginx-plus-releases.ps1 reads the supported NGINX Plus
# releases from a page marked up as the NGINX Plus releases page is: a
# heading for each release with its date and the open source NGINX it is
# based on in the paragraph after it, a table of the supported R releases,
# and a sentence naming the current version of each PLS track. The page here
# is made up, with made-up releases. Run it with
# Invoke-Pester ci/get-nginx-plus-releases.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'get-nginx-plus-releases.ps1'

    # A heading as the page marks one up, with its link icon, and the
    # paragraph after it.
    function script:Release([string]$Title, [string]$Based, [string]$Id = 'x') {
        $paragraph = $Based ? "<p><em>May 5, 2030</em><br><em>Based on NGINX&nbsp;Open Source $Based</em></p>" : '<p><em>May 5, 2030</em></p>'
        "<a href=#$Id class=`"group`"><h3 id=$Id class=`"flex`">$Title<div class=`"opacity-0`"><svg width=`"24`" aria-hidden=`"true`"><path d=`"M1 1`"/></svg></div></h3></a>$paragraph<p>Some changes.</p><ul><li>A change.</li></ul>"
    }

    # A page with the given releases. The supported table, under "Other
    # supported releases", has a row for each R release in $Table, written
    # with $RowAttributes on its <tr> and <td> tags, and then the raw rows in
    # $ExtraRows, and has no <tbody> with $NoBody and another first column
    # heading with $NoColumn. An end-of-life table follows, or comes first
    # with $EndOfLifeFirst. $Current names the current version of each
    # track, and $Sentences adds sentences to the introduction.
    function script:Page(
        [string[]]$Lts = @(
            (Release 'NGINX Plus PLS.40.0.2.1 LTS' '1.40.1'),
            (Release 'NGINX Plus PLS.40.0.1.2 LTS' '1.40.1'),
            (Release 'NGINX Plus PLS.40.0.0.1 LTS' '1.40.1')),
        [string[]]$Cr = @(
            (Release 'NGINX Plus PLS.40.10.0.1 CR' '1.41.10'),
            (Release 'NGINX Plus PLS.40.9.1.1 CR' '1.41.9')),
        [string[]]$Table = @('39', '38'),
        [string]$RowAttributes = '',
        [string]$ExtraRows = '',
        [string[]]$R = @(
            (Release 'NGINX Plus Release 39 (R39)' '1.39.3'),
            (Release 'NGINX Plus Release 38 (R38)' '1.38.0'),
            (Release 'NGINX Plus Release 37 (R37)' '1.37.0')),
        [string]$CurrentLts = 'PLS.40.0.2.1',
        [string]$CurrentCr = 'PLS.40.10.0.1',
        [string[]]$Sentences = @(),
        [string]$OtherText = '',
        [string]$OtherHeading = 'Other supported releases',
        [switch]$NoTable,
        [switch]$NoBody,
        [switch]$NoColumn,
        [switch]$EndOfLifeFirst
    ) {
        function Table([string[]]$Releases, [string]$Extra, [bool]$Body = $true, [string]$Column = 'NGINX Plus Release') {
            $rows = ($Releases | ForEach-Object { "<tr$RowAttributes><td$RowAttributes><a href=#r$_>R$_</a></td><td>Jan 1, 2029</td></tr>" }) -join ''
            $rows = $Body ? "<tbody>$rows$Extra</tbody>" : "$rows$Extra"
            "<table class=`"m-0`"><thead><tr><th>$Column</th><th>Release Date</th></tr></thead>$rows</table>"
        }
        $other = @(
            "<h2 id=other>$OtherHeading</h2>"
            $OtherText
            ($NoTable ? '' : (Table $Table $ExtraRows (!$NoBody) ($NoColumn ? 'Release' : 'NGINX Plus Release')))
            '<p>Run the latest release.</p>'
            $R
        )
        $endOfLife = @(
            '<h2 id=eol>End-of-life (EoL) releases</h2>'
            (Table @('36', '35') '')
            (Release 'NGINX Plus Release 36 (R36)' '1.36.0')
            (Release 'NGINX Plus Release 35 (R35)' '1.35.0')
        )
        @(
            '<html><head><title>Releases</title></head><body>'
            '<nav><ul><li><a href=#lts>NGINX Plus PLS.40 LTS release track</a></li></ul></nav>'
            '<h2 id=intro>New release model</h2>'
            "<p>The current version is <a href=#a><code>$CurrentLts</code> LTS</a>.</p>"
            "<p>The current version is <a href=#b><code>$CurrentCr</code> CR</a>.</p>"
            ($Sentences | ForEach-Object { "<p>$_</p>" })
            '<h2 id=lts>NGINX Plus PLS.40 LTS release track</h2><p>About the track.</p>'
            $Lts
            '<h2 id=cr>NGINX Plus PLS.40 Continuous release (CR) track</h2>'
            $Cr
            ($EndOfLifeFirst ? $endOfLife : @())
            $other
            ($EndOfLifeFirst ? @() : $endOfLife)
            '</body></html>'
        ) -join "`n"
    }

    function script:Read([string]$Html) {
        @(& $script:Script -Html $Html) |
            ForEach-Object { "$($_.Track) $($_.NginxPlusVersion) $($_.NginxVersion)" }
    }
}

Describe 'get-nginx-plus-releases.ps1' {
    It 'returns the R releases in the table, then the newest LTS patch, then the newest CR' {
        Read (Page) | Should -Be @('R 39 1.39.3', 'R 38 1.38.0', 'LTS 40.0.2 1.40.1', 'CR 40.10.0 1.41.10')
    }

    It 'compares the CR versions as numbers, not as text' {
        Read (Page) | Should -Contain 'CR 40.10.0 1.41.10'
    }

    It 'reads the table of the Other supported releases section, not the end-of-life table' {
        Read (Page -EndOfLifeFirst) | Should -Be @('R 39 1.39.3', 'R 38 1.38.0', 'LTS 40.0.2 1.40.1', 'CR 40.10.0 1.41.10')
    }

    It 'reads rows whose tags have attributes' {
        Read (Page -RowAttributes ' class="row" style="text-align:left"') |
            Should -Be @('R 39 1.39.3', 'R 38 1.38.0', 'LTS 40.0.2 1.40.1', 'CR 40.10.0 1.41.10')
    }

    It 'returns no R release when the Other supported releases section has no table and names none' {
        Read (Page -NoTable -OtherText '<p>No other release is supported.</p>') |
            Should -Be @('LTS 40.0.2 1.40.1', 'CR 40.10.0 1.41.10')
    }

    It 'reads the releases of a new PLS release, and the newest LTS patch of each' {
        $page = Page -Lts @(
            (Release 'NGINX Plus PLS.41.0.0.1 LTS' '1.42.2'),
            (Release 'NGINX Plus PLS.40.0.2.1 LTS' '1.40.1')
        ) -Cr @(
            (Release 'NGINX Plus PLS.41.1.0.1 CR' '1.43.1'),
            (Release 'NGINX Plus PLS.40.10.0.1 CR' '1.41.10')
        ) -CurrentLts 'PLS.41.0.0.1' -CurrentCr 'PLS.41.1.0.1'
        Read $page | Should -Be @('R 39 1.39.3', 'R 38 1.38.0', 'LTS 40.0.2 1.40.1', 'LTS 41.0.0 1.42.2', 'CR 41.1.0 1.43.1')
    }

    It 'fails when <name>' -ForEach @(
        @{
            Name = 'a PLS release has no Based on line'
            Lts = @('NGINX Plus PLS.40.0.2.1 LTS|')
            Expected = "*'NGINX Plus PLS.40.0.2.1 LTS' names no open source NGINX version*"
        }
        @{
            Name = 'an older PLS release has no Based on line'
            Lts = @('NGINX Plus PLS.40.0.2.1 LTS|1.40.1', 'NGINX Plus PLS.40.0.1.1 LTS|')
            Expected = "*'NGINX Plus PLS.40.0.1.1 LTS' names no open source NGINX version*"
        }
        @{
            Name = 'the heading of the newest patch cannot be read'
            Lts = @('NGINX Plus PLS.40.0.3 LTS|1.40.1', 'NGINX Plus PLS.40.0.2.1 LTS|1.40.1')
            Expected = "*Failed to read the release heading 'NGINX Plus PLS.40.0.3 LTS'*"
        }
        @{
            Name = 'the heading of a new PLS release cannot be read'
            Lts = @('NGINX Plus PLS.41.0.0.1 LTS-preview|1.42.2', 'NGINX Plus PLS.40.0.2.1 LTS|1.40.1')
            Expected = "*Failed to read the release heading 'NGINX Plus PLS.41.0.0.1 LTS-preview'*"
        }
        @{
            Name = 'the newest patch has a heading that is not a release heading'
            Lts = @('NGINX Plus 40.0.3.1 LTS|1.40.1', 'NGINX Plus PLS.40.0.2.1 LTS|1.40.1')
            CurrentLts = 'PLS.40.0.3.1'
            Expected = '*names PLS.40.0.3.1 as the current LTS version, but the newest LTS release read is PLS.40.0.2.1*'
        }
        @{
            Name = 'an LTS release is numbered as a CR'
            Lts = @('NGINX Plus PLS.40.1.0.1 LTS|1.40.1')
            Expected = "*'NGINX Plus PLS.40.1.0.1 LTS' is numbered for the other track*"
        }
        @{
            Name = 'there is no LTS release'
            Lts = @()
            Expected = '*Failed to find an LTS release*'
        }
        @{
            Name = 'there is no CR release'
            Cr = @()
            Expected = '*Failed to find a CR release*'
        }
        @{
            Name = 'the page names no current CR version'
            CurrentCr = 'none'
            Expected = '*does not name one current CR version*'
        }
    ) {
        $arguments = @{}
        # The releases are given as "title|version" for the data to be
        # read before the helpers exist.
        foreach ($key in 'Lts', 'Cr') {
            if ($_.ContainsKey($key)) {
                $arguments[$key] = @($_[$key] | ForEach-Object { $t, $b = $_ -split '\|'; Release $t $b })
            }
        }
        foreach ($key in 'CurrentLts', 'CurrentCr') {
            if ($_.ContainsKey($key)) { $arguments[$key] = $_[$key] }
        }
        { & $script:Script -Html (Page @arguments) } | Should -Throw $Expected
    }

    It 'fails when there is no Other supported releases heading' {
        { & $script:Script -Html (Page -OtherHeading 'Supported releases') } |
            Should -Throw '*Failed to find the Other supported releases heading*'
    }

    It 'fails when the Other supported releases section names an R release but has no table' {
        { & $script:Script -Html (Page -NoTable -OtherText '<p>R39 and R38 are supported.</p>') } |
            Should -Throw '*names an R release but has no table*'
    }

    It 'fails when the supported table has no rows' {
        { & $script:Script -Html (Page -Table @()) } | Should -Throw '*table has no rows*'
    }

    It 'fails when a row of the supported table cannot be read' {
        $page = Page -ExtraRows '<tr><th>R37</th><td>Jan 1, 2028</td></tr>'
        { & $script:Script -Html $page } | Should -Throw '*Read 2 of the 3 rows of the Other supported releases table*'
    }

    It 'fails when the supported table has no NGINX Plus Release column' {
        { & $script:Script -Html (Page -NoColumn) } | Should -Throw '*has no NGINX Plus Release column*'
    }

    It 'fails when the supported table has no body' {
        { & $script:Script -Html (Page -NoBody) } | Should -Throw '*table has no body*'
    }

    It 'fails when a supported release is not an R release' {
        $page = Page -ExtraRows '<tr><td>Release 37</td><td>Jan 1, 2028</td></tr>'
        { & $script:Script -Html $page } | Should -Throw "*Failed to read the supported release 'Release 37'*"
    }

    It 'fails when the page names two current <track> versions' -ForEach @(
        @{ Track = 'LTS'; Sentence = 'The current version is PLS.40.0.1.2 LTS.' }
        @{ Track = 'CR'; Sentence = 'The current version is PLS.40.9.1.1 CR.' }
    ) {
        { & $script:Script -Html (Page -Sentences $Sentence) } |
            Should -Throw "*does not name one current $Track version*"
    }

    It 'fails when a supported R release has no heading' {
        $page = Page -R @((Release 'NGINX Plus Release 39 (R39)' '1.39.3'))
        { & $script:Script -Html $page } | Should -Throw '*Failed to find the heading of R38*'
    }

    It 'fails when a supported R release has no Based on line' {
        $page = Page -R @((Release 'NGINX Plus Release 39 (R39)' '1.39.3'), (Release 'NGINX Plus Release 38 (R38)' ''))
        { & $script:Script -Html $page } | Should -Throw "*'NGINX Plus Release 38 (R38)' names no open source NGINX version*"
    }
}

Describe 'update-packages.ps1' {
    BeforeAll {
        $script:Download = Get-Content -Raw (Join-Path $PSScriptRoot 'get-newest-nginx.Tests.html')

        # Runs update-packages.ps1 with the releases page given, and returns
        # the options it writes.
        function script:Update([string]$Html) {
            $releasesPage = $Html
            $download = $script:Download
            Mock Invoke-WebRequest {
                [pscustomobject]@{ Content = $Uri -like '*nginx.org*' ? $download : $releasesPage }
            }
            New-Item -ItemType Directory -Force "TestDrive:/repo/ci" | Out-Null
            Copy-Item (Join-Path $PSScriptRoot 'options.json') "TestDrive:/repo/ci/options.json"
            Push-Location TestDrive:/
            try {
                & (Join-Path $PSScriptRoot 'update-packages.ps1') -RepoName repo 6>&1 | Out-Null
            } finally {
                Pop-Location
            }
            Get-Content -Raw "TestDrive:/repo/ci/options.json" | ConvertFrom-Json
        }
    }

    It 'keeps the R release configurations, with the newest as the latest' {
        $options = Update (Page)
        $latest = @($options | Where-Object Name -eq 'ubuntu-latest')
        $latest[0].NginxPlusVersion | Should -Be '39'
        $latest[0].FullTests | Should -BeTrue
        $options.Name | Should -Contain 'ubuntu-latest_Nginx1.39.3_MemCheck'
        $older = @($options | Where-Object Name -eq 'ubuntu-latest_Nginx1.38.0')
        $older[0].Image | Should -Be 'ubuntu-latest'
        $older[0].FullTests | Should -BeFalse
    }

    It 'adds NGINX Plus <plus> on NGINX <version>, packaged and tested with the full suite' -ForEach @(
        @{ Plus = '40.0.2'; Version = '1.40.1' }
        @{ Plus = '40.10.0'; Version = '1.41.10' }
    ) {
        $entry = @(Update (Page) | Where-Object { $_.NginxPlusVersion -eq $Plus })
        $entry.Count | Should -Be 1
        $entry[0].Name | Should -Be "ubuntu-latest_Nginx$Version"
        $entry[0].Image | Should -Be 'ubuntu-24.04'
        $entry[0].NginxVersion | Should -Be $Version
        $entry[0].FullTests | Should -BeTrue
        $entry[0].PackageRequirement | Should -BeTrue
    }

    It 'adds the NGINX Plus version to a name another configuration has' {
        $page = Page -Cr @((Release 'NGINX Plus PLS.40.10.0.1 CR' '1.38.0'))
        $options = Update $page
        $options.Name | Should -Contain 'ubuntu-latest_Nginx1.38.0'
        @($options | Where-Object Name -eq 'ubuntu-latest_Nginx1.38.0_Plus40.10.0')[0].NginxPlusVersion |
            Should -Be '40.10.0'
    }

    It 'makes the newest LTS release the latest when no R release is supported' {
        $options = Update (Page -NoTable)
        $latest = @($options | Where-Object Name -eq 'ubuntu-latest')
        $latest[0].NginxPlusVersion | Should -Be '40.0.2'
        $latest[0].FullTests | Should -BeTrue
        $options.Name | Should -Contain 'ubuntu-latest_Nginx1.40.1_MemCheck'
        $options.Name | Should -Contain 'ubuntu-latest_IPI'
        $options.Name | Should -Contain 'ubuntu-latest_Nginx1.41.10'
    }
}

Describe 'options.json' {
    BeforeAll {
        $script:Pls = @(Get-Content -Raw (Join-Path $PSScriptRoot 'options.json') | ConvertFrom-Json |
            Where-Object { "$($_.NginxPlusVersion)" -match '^\d+\.\d+\.\d+$' })
    }

    It 'names one LTS release and one CR, the tracks update-packages.ps1 writes' {
        @($script:Pls | Where-Object { $_.NginxPlusVersion -match '^\d+\.0\.' }).Count | Should -BeGreaterThan 0
        @($script:Pls | Where-Object { $_.NginxPlusVersion -notmatch '^\d+\.0\.' }).Count | Should -Be 1
    }

    It 'packages each PLS release and tests it with the full suite' {
        foreach ($entry in $script:Pls) {
            $entry.FullTests | Should -BeTrue -Because $entry.Name
            $entry.PackageRequirement | Should -BeTrue -Because $entry.Name
            $entry.Image | Should -Be 'ubuntu-24.04' -Because $entry.Name
        }
    }
}
