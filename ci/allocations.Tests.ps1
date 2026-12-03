# Checks that the modules test every allocation before using it. NGINX's
# allocators return NULL when memory runs out, so the result of each call is
# tested in the first if statement after the call, before anything else uses
# it. Allocations next to each other may share one if statement.
#
# Run it from the repository root in a process of its own:
#   pwsh -NoProfile -Command "Invoke-Pester -Path ci"

BeforeDiscovery {
    $repo = (Resolve-Path "$PSScriptRoot/..").Path
    $allocators = 'ngx_list_push|ngx_array_push|ngx_palloc|ngx_pnalloc|' +
        'ngx_pcalloc|ngx_alloc|ngx_calloc|ngx_calloc_buf'
    $call = [regex]"\b($allocators)\s*\("

    # Blanks out comments and string literals, keeping the line breaks, so
    # line numbers stay right and nothing in them is read as code.
    function Remove-Text ([string]$Source) {
        [regex]::Replace($Source,
            '/\*[\s\S]*?\*/|//[^\n]*|"(\\.|[^"\\\n])*"',
            { param($m) [regex]::Replace($m.Value, '[^\n]', ' ') })
    }

    # The text of the statement around a position, from the end of the one
    # before it to its semicolon.
    function Get-Statement ([string]$Code, [int]$At) {
        $start = $Code.LastIndexOfAny([char[]]';{}', $At) + 1
        $end = $Code.IndexOf(';', $At)
        [pscustomobject]@{ Text = $Code.Substring($start, $end - $start); End = $end }
    }

    # The condition of an if statement that starts at a position, up to its
    # matching parenthesis.
    function Get-Condition ([string]$Code, [int]$At) {
        $open = $Code.IndexOf('(', $At)
        $depth = 0
        for ($i = $open; $i -lt $Code.Length; $i++) {
            if ($Code[$i] -eq '(') { $depth++ }
            elseif ($Code[$i] -eq ')') {
                $depth--
                if ($depth -eq 0) { return $Code.Substring($open + 1, $i - $open - 1) }
            }
        }
    }

    $script:Calls = foreach ($name in @(
            '51Degrees_hash_module/ngx_http_51D_module.c',
            '51Degrees_ipi_module/ngx_http_51D_ipi_module.c')) {
        $code = Remove-Text ((Get-Content -Raw (Join-Path $repo $name)) -replace "`r", '')
        foreach ($match in $call.Matches($code)) {
            $statement = Get-Statement $code $match.Index
            $line = ($code.Substring(0, $match.Index) -split "`n").Count

            # What the result is stored in: the left of the assignment, or the
            # name a declaration gives.
            $target = $null
            if ($statement.Text -match '^(?<left>[^=]*?)(?<![=!<>])=(?!=)') {
                $left = $Matches.left.Trim()
                if ($left -match '^[A-Za-z_][\w\s\*]*[\s\*](?<name>[A-Za-z_]\w*)$') {
                    $left = $Matches.name
                }
                $target = $left -replace '\s', ''
            }

            # The first if statement after the call, past any allocations
            # made next to it.
            $checked = $false
            $position = $statement.End + 1
            while ($null -ne $target) {
                $rest = $code.Substring($position)
                $skip = $rest.Length - $rest.TrimStart().Length
                $next = Get-Statement $code ($position + $skip)
                if ($rest.TrimStart() -match '^if\s*\(') {
                    $condition = (Get-Condition $code ($position + $skip)) -replace '\s', ''
                    $t = [regex]::Escape($target)
                    $checked = $condition -match "(^|[(|&])($t(==|!=)NULL|NULL(==|!=)$t|!$t|$t)([)|&]|$)"
                    break
                }
                if (-not $call.IsMatch($next.Text)) { break }
                $position = $next.End + 1
            }

            @{
                File = $name; Line = $line; Function = $match.Groups[1].Value
                Target = $target; Checked = $checked
            }
        }
    }
}

Describe 'Allocations in the modules' {
    It 'finds the allocations' -TestCases @{ Count = $Calls.Count } {
        $Count | Should -BeGreaterThan 0
    }

    It '<File> line <Line> tests the result of <Function> before using it' -ForEach $Calls {
        $Checked | Should -BeTrue -Because "$Target is used after $Function without a test for NULL"
    }
}
