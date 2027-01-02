<#
.SYNOPSIS
    Marks the control_api.t subtests that NGINX Plus 37.0.x fails as
    expected to fail, on the NGINX Plus 37.0.x LTS track only.

.DESCRIPTION
    NGINX Plus 37.0.x answers seven of control_api.t's subtests differently
    from NGINX Plus 37.3.x: two about the control API's connection limit and
    five about how it parses the request target. control_api.t loads the
    module only as every test does, through %%TEST_GLOBALS%% and
    %%TEST_GLOBALS_HTTP%%, and uses none of its directives.

    For an NGINX Plus 37.0.x release, each of those subtests is wrapped in a
    TODO block, so a failure is reported as expected and every other subtest
    still counts. A subtest that passes prints a line saying so, which shows
    in the job's log when the LTS gains the behavior. Fails if control_api.t
    or any of the subtests is not found exactly once, so a change to the file
    cannot leave a subtest unmarked. Does nothing for any other release.

    Returns the names of the subtests it marked.

.PARAMETER Path
    The path of control_api.t.

.PARAMETER NginxPlusVersion
    The NGINX Plus release, such as 37.0.10.
#>
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$NginxPlusVersion
)
$ErrorActionPreference = "Stop"

if ($NginxPlusVersion -notmatch '^37\.0\.\d+$') {
    return
}

$behaviors = [ordered]@{
    'served at connection limit' = 'control API connection limit'
    'oldest connection evicted' = 'control API connection limit'
    'URI args ignored' = 'control API request target parsing'
    'no path' = 'control API request target parsing'
    'no path with args' = 'control API request target parsing'
    'no path with port' = 'control API request target parsing'
    'no path with port and args' = 'control API request target parsing'
}

if (!(Test-Path $Path)) {
    throw "There is no $Path to mark the NGINX Plus 37.0.x subtests in"
}
$text = Get-Content -Raw $Path
foreach ($name in $behaviors.Keys) {
    # The statement that ends with the subtest's name, from the start of its
    # first line, over as many lines as it takes.
    $pattern = "(?m)^(?:like|unlike|ok|is|isnt)\([^;]*?'$([regex]::Escape($name))'\);[ \t]*$"
    $found = [regex]::Matches($text, $pattern)
    if ($found.Count -ne 1) {
        throw "Found the control_api.t subtest '$name' $($found.Count) times, not once, so it cannot be marked for NGINX Plus 37.0.x"
    }
    $statement = $found[0].Value.TrimEnd() -replace ';$', ''
    $todo = "not on NGINX Plus 37.0.x: $($behaviors[$name])"
    $note = "control_api.t subtest marked expected to fail on NGINX Plus 37.0.x now passes: $name"
    # Test::More sends diag() in a TODO block to standard output, which the
    # job writes to the JUnit report, so the line goes to standard error.
    $replacement = "TODO: {`nlocal `$TODO = '$todo';`n$statement`n`tand print STDERR '$note', `"\n`";`n}"
    $text = $text.Substring(0, $found[0].Index) + $replacement +
        $text.Substring($found[0].Index + $found[0].Length)
}
Set-Content -NoNewline -Path $Path -Value $text
$behaviors.Keys
