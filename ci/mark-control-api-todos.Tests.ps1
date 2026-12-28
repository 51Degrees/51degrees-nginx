# Checks that mark-control-api-todos.ps1 marks the seven control_api.t
# subtests as expected to fail on NGINX Plus 37.0.x and on no other release,
# that any other subtest still fails the run, that a marked subtest which
# passes says so on standard error, and that it fails when a subtest is not
# found once. The control_api.t here is made up: each subtest is written as
# the real file writes it, with the same names, and fails or passes as the
# test asks. Run it with Invoke-Pester ci/mark-control-api-todos.Tests.ps1.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'mark-control-api-todos.ps1'
    $script:Names = @(
        'served at connection limit', 'oldest connection evicted',
        'URI args ignored', 'no path', 'no path with args',
        'no path with port', 'no path with port and args')

    # A test file with the seven subtests and one other, each giving
    # $Result. $Other gives the other subtest's result.
    function script:StandIn([string]$Result = 'undef', [string]$Other = '"ok"') {
        @"
use warnings;
use strict;
use Test::More;
our `$TODO;
sub get { return $Result; }
sub raw { return $Result; }
my `$p = 8080;
my `@conn = (1, 2);

like(get('/nginx'), qr/ok/, 'served at connection limit');
ok(get('/nginx', socket => `$conn[0]), 'oldest connection evicted');
like('ok', qr/ok/, 'other connections kept');
like(get('/?arg=val'), qr/ok/, 'URI args ignored');
like(raw("GET http://localhost HTTP/1.0"), qr/ok/, 'no path');
like(raw("GET http://localhost?arg=val HTTP/1.0"), qr/ok/,
	'no path with args');
like(raw("GET http://localhost:`$p HTTP/1.0"), qr/ok/, 'no path with port');
like(raw("GET http://localhost:`$p?arg=val HTTP/1.0"), qr/ok/,
	'no path with port and args');
like($Other, qr/ok/, 'an other subtest');

done_testing();
"@ -replace "`r`n", "`n"
    }

    # Writes $Text as control_api.t, marks it for $Plus, and returns what it
    # marked.
    function script:Mark([string]$Text, [string]$Plus) {
        Set-Content -NoNewline -Path TestDrive:/control_api.t -Value $Text
        @(& $script:Script -Path (Join-Path (Get-PSDrive TestDrive).Root 'control_api.t') -NginxPlusVersion $Plus)
    }

    # Runs control_api.t with perl, and returns its exit code, standard
    # output and standard error.
    function script:Run {
        $file = Join-Path (Get-PSDrive TestDrive).Root 'control_api.t'
        $err = Join-Path (Get-PSDrive TestDrive).Root 'stderr.txt'
        $out = & perl $file 2> $err
        [pscustomobject]@{
            Exit = $LASTEXITCODE
            Out = $out -join "`n"
            Err = (Get-Content -Raw $err) ?? ''
        }
    }
}

Describe 'mark-control-api-todos.ps1' {
    It 'marks the seven subtests on NGINX Plus <plus>' -ForEach @(
        @{ Plus = '37.0.10' }, @{ Plus = '37.0.0' }
    ) {
        Mark (StandIn) $Plus | Should -Be $script:Names
        $text = Get-Content -Raw TestDrive:/control_api.t
        ([regex]::Matches($text, "local \`$TODO = 'not on NGINX Plus 37\.0\.x: control API connection limit'")).Count | Should -Be 2
        ([regex]::Matches($text, "local \`$TODO = 'not on NGINX Plus 37\.0\.x: control API request target parsing'")).Count | Should -Be 5
    }

    It 'changes nothing on NGINX Plus <plus>' -ForEach @(
        @{ Plus = '37.3.2' }, @{ Plus = '37.1.0' }, @{ Plus = '36' }, @{ Plus = '38.0.1' }, @{ Plus = '' }
    ) {
        $text = StandIn
        Mark $text $Plus | Should -BeNullOrEmpty
        Get-Content -Raw TestDrive:/control_api.t | Should -BeExactly $text
    }

    It 'reports the seven as expected failures when they fail on 37.0.x' {
        Mark (StandIn) '37.0.10' | Out-Null
        $run = Run
        $run.Exit | Should -Be 0
        foreach ($name in $script:Names) {
            $run.Out | Should -Match "not ok \d+ - $([regex]::Escape($name)) # TODO not on NGINX Plus 37\.0\.x"
        }
        $run.Out | Should -Match 'ok \d+ - an other subtest\n'
        $run.Err | Should -Not -Match 'now passes'
    }

    It 'fails the run when another subtest fails on 37.0.x' {
        Mark (StandIn -Other '"bad"') '37.0.10' | Out-Null
        $run = Run
        $run.Exit | Should -Not -Be 0
        $run.Out | Should -Match 'not ok \d+ - an other subtest\n'
    }

    It 'fails the run when the seven fail on 37.3.x' {
        Mark (StandIn) '37.3.2' | Out-Null
        $run = Run
        $run.Exit | Should -Be 7
    }

    It 'says on standard error which marked subtests pass' {
        Mark (StandIn -Result '"ok"') '37.0.10' | Out-Null
        $run = Run
        $run.Exit | Should -Be 0
        foreach ($name in $script:Names) {
            $run.Err | Should -Match "control_api\.t subtest marked expected to fail on NGINX Plus 37\.0\.x now passes: $([regex]::Escape($name))\n"
        }
    }

    It 'fails when the subtest <name> is missing' -ForEach @(
        @{ Name = 'served at connection limit' }, @{ Name = 'no path with port and args' }
    ) {
        $text = (StandIn) -replace "'$([regex]::Escape($Name))'\);", "'renamed');"
        { Mark $text '37.0.10' } | Should -Throw "*Found the control_api.t subtest '$Name' 0 times, not once*"
    }

    It 'fails when a subtest is found twice' {
        $text = (StandIn) -replace "(like\(get\('/\?arg=val'\), qr/ok/, 'URI args ignored'\);)", "`$1`n`$1"
        { Mark $text '37.0.10' } | Should -Throw "*Found the control_api.t subtest 'URI args ignored' 2 times, not once*"
    }

    It 'fails when there is no control_api.t on 37.0.x' {
        { & $script:Script -Path (Join-Path (Get-PSDrive TestDrive).Root 'none.t') -NginxPlusVersion '37.0.10' } |
            Should -Throw '*There is no*none.t*'
    }

    It 'is given the NGINX Plus version by run-unit-tests.ps1 before the full suite runs on NGINX Plus' {
        # The commands the script calls, in order, as PowerShell reads them. A
        # comment is not one.
        $tree = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $PSScriptRoot 'run-unit-tests.ps1'), [ref]$null, [ref]$null)
        $tree.ParamBlock.Parameters.Name.VariablePath.UserPath | Should -Contain 'NginxPlusVersion'
        $commands = @($tree.FindAll(
            { $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) |
            Sort-Object { $_.Extent.StartOffset })
        # The commit of NGINX Plus is checked out before, as that puts back
        # every file of the suite.
        $order = foreach ($start in @(
            'git -C tests/nginx-tests reset --hard $plusCommit'
            '& $PSScriptRoot/mark-control-api-todos.ps1 -Path tests/nginx-tests/control_api.t -NginxPlusVersion $NginxPlusVersion'
            'prove --formatter '
        )) {
            $found = @($commands | Where-Object { $_.Extent.Text.StartsWith($start) })
            $found.Count | Should -Be 1 -Because "the script calls '$start' once"
            $commands.IndexOf($found[0])
        }
        $order | Should -Be ($order | Sort-Object)
    }
}
