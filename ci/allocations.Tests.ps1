# Checks that the modules test every allocation before using it. NGINX's
# allocators, the C library's, and the engine's return NULL when memory runs
# out. The result of each call is stored with a plain assignment, and then
# one of these holds.
#
# - The first if statement that names it tests it for NULL, in the first
#   operand of its condition that names it, where that operand is a top-level
#   operand of ||. Its body does not name it. Either the body returns, or it
#   breaks, continues, or jumps and the result is not named where that leads,
#   or the result is not named again in the function other than to be
#   returned.
# - The first if statement that names it tests it for not NULL, as its whole
#   condition or the first top-level operand of &&, and the result is not
#   named in its else or after it in the function, other than to be returned.
#
# Between the call and that if statement, a statement may store another
# allocation, copy the result with a plain assignment, log it with
# ngx_log_debug, or set another field of the structure that holds it. Any
# other statement must not name the result, a copy of it, or a variable its
# name is made of. A copy is then held to the same rules as the result. A call
# whose result is returned at once passes the test to the caller. An
# assignment in the if statement itself, as in
# if ((p = ngx_palloc(...)) == NULL), is tested there.
#
# The check reads the source as text, so it has limits.
#
# - It sees only the allocators listed below, called by name, and not through
#   a macro, a function pointer, or a function of the module that returns an
#   allocation, whose callers it does not follow.
# - It follows a copy only within the function, and not through a pointer
#   to the result or a structure passed to another function.
# - It does not follow loops, so a result tested in one pass and used in a
#   later pass is not seen.
# - It refuses some sound code, such as an allocation in each arm of an if
#   and else with one test after both, a body that ends in exit() or
#   abort(), a test written as ngx_unlikely(p == NULL), or a result tested
#   for not NULL and then given a new value. Write such code in one of the
#   shapes above.
#
# Run it from the repository root in a process of its own.
#   pwsh -NoProfile -Command "Invoke-Pester -Path ci"

BeforeDiscovery {
    $repo = (Resolve-Path "$PSScriptRoot/..").Path

    # Every function the modules or the engine provide that allocates and
    # returns NULL when it cannot.
    $allocators = @(
        'ngx_list_push', 'ngx_list_create', 'ngx_array_push', 'ngx_array_push_n',
        'ngx_array_create', 'ngx_palloc', 'ngx_pnalloc', 'ngx_pcalloc',
        'ngx_pmemalign', 'ngx_pstrdup', 'ngx_alloc', 'ngx_calloc',
        'ngx_calloc_buf', 'ngx_create_temp_buf', 'ngx_alloc_chain_link',
        'ngx_create_pool', 'ngx_pool_cleanup_add', 'ngx_http_add_variable',
        'ngx_slab_alloc', 'ngx_slab_alloc_locked', 'ngx_shared_memory_add',
        'ngx_http_51D_shm_alloc', 'ngx_http_51D_ipi_shm_alloc',
        'ngx_http_get_variable', 'malloc', 'calloc', 'realloc', 'strdup',
        'StatusGetMessage', 'Malloc', 'MallocAligned', 'EvidenceCreate',
        'ResultsHashCreate', 'ResultsIpiCreate') -join '|'
    # The engine's functions are also called by their full names.
    $call = [regex]"(?<![\w.>])((?:fiftyoneDegrees)?(?:$allocators))\s*\("

    # Blanks out comments, character and string literals, and preprocessor
    # lines, keeping the line breaks, so line numbers stay right and nothing
    # in them is read as code.
    function Remove-Text ([string]$Source) {
        [regex]::Replace(($Source -replace "`r", ''),
            '/\*[\s\S]*?\*/|//[^\n]*|''(\\.|[^''\\\n])*''|"(\\.|[^"\\\n])*"|(?m)^[ \t]*#(\\\n|[^\n])*',
            { param($m) [regex]::Replace($m.Value, '[^\n]', ' ') })
    }

    # The index of the bracket that closes the one at a position.
    function Find-Close ([string]$Code, [int]$Open) {
        $pair = @{ '(' = ')'; '{' = '}'; '[' = ']' }
        $o = $Code[$Open]; $c = $pair["$o"]; $depth = 0
        for ($i = $Open; $i -lt $Code.Length; $i++) {
            if ($Code[$i] -eq $o) { $depth++ }
            elseif ($Code[$i] -eq $c) { $depth--; if ($depth -eq 0) { return $i } }
        }
        return -1
    }

    # The index after the white space from a position.
    function Skip-Space ([string]$Code, [int]$At) {
        while ($At -lt $Code.Length -and [char]::IsWhiteSpace($Code[$At])) { $At++ }
        return $At
    }

    # The parts of a condition between top-level instances of an operator.
    function Split-Operand ([string]$Text, [string]$Operator) {
        $parts = @(); $depth = 0; $from = 0
        for ($i = 0; $i -lt $Text.Length; $i++) {
            $ch = $Text[$i]
            if ($ch -eq '(' -or $ch -eq '[') { $depth++ }
            elseif ($ch -eq ')' -or $ch -eq ']') { $depth-- }
            elseif ($depth -eq 0 -and $i + 1 -lt $Text.Length -and
                $Text.Substring($i, 2) -eq $Operator) {
                $parts += $Text.Substring($from, $i - $from); $from = $i + 2; $i++
            }
        }
        $parts += $Text.Substring($from)
        return , $parts
    }

    # Whether text names the target, ignoring white space.
    function Test-Names ([string]$Text, [string]$Target) {
        ($Text -replace '\s', '') -cmatch ('(?<![\w.>])' + [regex]::Escape($Target) + '(?!\w)')
    }

    # The body of an if, else, while, or for at a position, which is a block
    # or a single statement, with the index after it.
    function Get-Body ([string]$Code, [int]$At) {
        $At = Skip-Space $Code $At
        if ($Code[$At] -eq '{') {
            $close = Find-Close $Code $At
            return [pscustomobject]@{ Text = $Code.Substring($At + 1, $close - $At - 1); End = $close + 1 }
        }
        if ($Code.Substring($At) -cmatch '^(if|while|for)\s*\(') {
            $open = $Code.IndexOf('(', $At)
            $inner = Get-Body $Code ((Find-Close $Code $open) + 1)
            $end = $inner.End
            if ($Matches[1] -eq 'if') { $end = (Get-If $Code $At).End }
            return [pscustomobject]@{ Text = $Code.Substring($At, $end - $At); End = $end }
        }
        $semicolon = $Code.IndexOf(';', $At)
        return [pscustomobject]@{ Text = $Code.Substring($At, $semicolon - $At + 1); End = $semicolon + 1 }
    }

    # An if statement at a position, with its condition, its body, its else
    # body (an else if chain is one body), and the index after it.
    function Get-If ([string]$Code, [int]$At) {
        $open = $Code.IndexOf('(', $At)
        $close = Find-Close $Code $open
        $then = Get-Body $Code ($close + 1)
        $else = $null; $end = $then.End
        $next = Skip-Space $Code $end
        if ($Code.Substring($next) -cmatch '^else\b') {
            $else = Get-Body $Code ($next + 4)
            $end = $else.End
        }
        [pscustomobject]@{
            Condition = $Code.Substring($open + 1, $close - $open - 1)
            Then = $then.Text; Else = if ($else) { $else.Text } else { $null }; End = $end
        }
    }

    # Whether a body always leaves the statement that holds it, which it does
    # when its last statement returns, jumps, breaks, or continues.
    function Test-Leaves ([string]$Body) {
        $body = $Body.TrimEnd()
        if (-not $body.EndsWith(';')) { return $false }
        $body = $body.Substring(0, $body.Length - 1)
        $last = $body.Substring($body.LastIndexOfAny([char[]]';{}') + 1).Trim()
        return $last -cmatch '^(return|goto|break|continue)\b'
    }

    # The rest of the block that holds a position, up to its closing brace.
    function Get-RestOfBlock ([string]$Code, [int]$At) {
        $depth = 0
        for ($i = $At; $i -lt $Code.Length; $i++) {
            if ($Code[$i] -eq '{') { $depth++ }
            elseif ($Code[$i] -eq '}') {
                if ($depth -eq 0) { return $Code.Substring($At, $i - $At) }
                $depth--
            }
        }
        return $Code.Substring($At)
    }

    # The rest of the function that holds a position, up to its closing
    # brace.
    function Get-RestOfFunction ([string]$Code, [int]$At) {
        $depth = 0
        for ($i = 0; $i -lt $At; $i++) {
            if ($Code[$i] -eq '{') { $depth++ } elseif ($Code[$i] -eq '}') { $depth-- }
        }
        for ($i = $At; $i -lt $Code.Length; $i++) {
            if ($Code[$i] -eq '{') { $depth++ }
            elseif ($Code[$i] -eq '}') {
                $depth--
                if ($depth -le 0) { return $Code.Substring($At, $i - $At) }
            }
        }
        return $Code.Substring($At)
    }

    # The rest of the function after the loop or switch that holds a
    # position, which is where a break or continue there leads.
    function Get-AfterLoop ([string]$Code, [int]$At) {
        $i = $At
        while ($true) {
            $depth = 0; $j = $i - 1
            while ($j -ge 0) {
                if ($Code[$j] -eq '}') { $depth++ }
                elseif ($Code[$j] -eq '{') { if ($depth -eq 0) { break }; $depth-- }
                $j--
            }
            if ($j -lt 0) { return '' }
            $before = $Code.Substring(0, $j).TrimEnd()
            $loop = $before -cmatch '\bdo$'
            if (-not $loop -and $before.EndsWith(')')) {
                $d = 0; $k = $before.Length - 1
                for (; $k -ge 0; $k--) {
                    if ($before[$k] -eq ')') { $d++ }
                    elseif ($before[$k] -eq '(') { $d--; if ($d -eq 0) { break } }
                }
                $loop = $before.Substring(0, [Math]::Max($k, 0)).TrimEnd() -cmatch '\b(for|while|switch)$'
            }
            if ($loop) { return Get-RestOfFunction $Code ((Find-Close $Code $j) + 1) }
            $i = $j
        }
    }

    # Whether text names any of the names other than in return statements
    # that return it, which pass the test to the caller.
    function Test-AnyUsedAfter ([string]$Text, [string[]]$Names) {
        foreach ($name in $Names) { if (Test-UsedAfter $Text $name) { return $true } }
        return $false
    }

    # Whether text names any of the names.
    function Test-AnyNames ([string]$Text, [string[]]$Names) {
        foreach ($name in $Names) { if (Test-Names $Text $name) { return $true } }
        return $false
    }

    # Whether the body of a test for NULL leaves so that nothing after it can
    # use the result, and why not.
    function Test-LeavesSafely ([string]$Code, [string]$Body, [int]$End, [string[]]$Names) {
        if (-not (Test-Leaves $Body)) { return $false }
        $body = $Body.TrimEnd().TrimEnd(';')
        $last = $body.Substring($body.LastIndexOfAny([char[]]';{}') + 1).Trim()
        if ($last -cmatch '^return\b') { return $true }
        if ($last -cmatch '^goto\s+(?<label>[A-Za-z_]\w*)') {
            $rest = Get-RestOfFunction $Code $End
            $label = [regex]::Match($rest, "(?<![\w])$($Matches.label)\s*:(?!:)")
            if (-not $label.Success) { return $false }
            return -not (Test-AnyUsedAfter $rest.Substring($label.Index) $Names)
        }
        # A break or continue leads past the loop that holds the if.
        return -not (Test-AnyUsedAfter (Get-AfterLoop $Code $End) $Names)
    }

    # Whether text names the target other than in return statements that
    # return it, which pass the test to the caller.
    function Test-UsedAfter ([string]$Text, [string]$Target) {
        $t = [regex]::Escape($Target)
        $Text = [regex]::Replace($Text, "\breturn\s*(\(\s*$t\s*\)|$t)\s*;", ';')
        return Test-Names $Text $Target
    }

    # How a condition tests the target. Null is a test that it is NULL in
    # the first top-level || operand that names it, NotNull a test that it is
    # not NULL as the whole condition or the first top-level && operand, and
    # Bad anything else.
    function Get-Test ([string]$Condition, [string]$Target) {
        $t = [regex]::Escape($Target)
        $null_ = '(NULL|0|\(void\*\)NULL|\(void\*\)0)'
        foreach ($operand in (Split-Operand ($Condition -replace '\s', '') '||')) {
            if (-not (Test-Names $operand $Target)) { continue }
            $operand = $operand -replace '^\((.*)\)$', '$1'
            if ($operand -cmatch "^($t==$null_|$null_==$t|!$t|!\($t\))$") { return 'Null' }
            break
        }
        $condition = $Condition -replace '\s', ''
        if ((Split-Operand $condition '||').Count -eq 1) {
            $first = (Split-Operand $condition '&&')[0] -replace '^\((.*)\)$', '$1'
            if ($first -cmatch "^($t!=$null_|$null_!=$t|$t)$") { return 'NotNull' }
        }
        return 'Bad'
    }

    # Whether an if statement at a position checks the target, and its
    # copies, and why not.
    function Test-If ([string]$Code, [int]$At, [string]$Target, [string[]]$Copies) {
        $names = @($Target) + @($Copies | Where-Object { $_ })
        $if = Get-If $Code $At
        $after = Get-RestOfFunction $Code $if.End
        switch (Get-Test $if.Condition $Target) {
            'Null' {
                if (Test-AnyNames $if.Then $names) { return "$Target is named where it is NULL" }
                if (Test-LeavesSafely $Code $if.Then $if.End $names) { return $null }
                if ((Test-Leaves $if.Then) -and $if.Then -cnotmatch '\breturn\b') {
                    return "$Target is named where the test for NULL leads"
                }
                if (-not (Test-AnyUsedAfter $after $names)) { return $null }
                return "the test of $Target for NULL does not leave, and $Target is named after it"
            }
            'NotNull' {
                if ($null -ne $if.Else -and (Test-AnyNames $if.Else $names)) {
                    return "$Target is named in the else, where it is NULL"
                }
                if (Test-AnyUsedAfter $after $names) { return "$Target is named after its test" }
                return $null
            }
            default { return "the first if statement that names $Target does not test it for NULL" }
        }
    }

    # Every call to an allocator in a source, with whether its result is
    # tested before it is used and why not.
    function Get-Allocation ([string]$Source) {
        $code = Remove-Text $Source
        foreach ($match in $call.Matches($code)) {
            $name = $match.Groups[1].Value
            $open = $match.Index + $match.Length - 1
            $close = Find-Close $code $open
            $start = $code.LastIndexOfAny([char[]]';{}', $match.Index) + 1
            # A label is not part of the statement.
            $prefix = $code.Substring($start, $match.Index - $start) -creplace
                '^\s*((case\b[^:]*|default|[A-Za-z_]\w*)\s*:(?!:)\s*)+', ''
            $prefix = $prefix.Trim()
            $semicolon = $code.IndexOf(';', $close)
            $tail = $code.Substring($close + 1, $semicolon - $close - 1).Trim()
            $line = ($code.Substring(0, $match.Index) -split "`n").Count
            $cast = '(\(\s*[A-Za-z_][\w\s]*\**\s*\)\s*)?'

            # A function's definition or declaration is not a call.
            if ($prefix -cmatch '^[A-Za-z_][\w\s\*]*$' -and $prefix -cnotmatch '^return\b') { continue }

            $target = $null; $problem = $null
            if ($prefix -cmatch "^return\s*$cast$" -and $tail -eq '') {
                # The caller gets the result and tests it.
            }
            elseif ($prefix -cmatch "^(?<left>[^=]*?)(?<![=!<>+\-*/%&|^])=\s*$cast$" -and $tail -eq '') {
                $target = $Matches.left.Trim()
                if ($target -cmatch '^[A-Za-z_][\w\s\*]*[\s\*](?<name>[A-Za-z_]\w*)$') {
                    $target = $Matches.name
                }
                $target = $target -replace '\s', ''
                $problem = Test-After $code ($semicolon + 1) $target
            }
            elseif ($prefix -cmatch '^if\s*\(' -and
                $code.Substring($start) -cmatch '^\s*if\s*\(') {
                # An assignment in the condition, tested there.
                $ifAt = $code.IndexOf('if', $start)
                $if = Get-If $code $ifAt
                $condition = $if.Condition -replace '\s', ''
                $callText = ($code.Substring($match.Index, $close - $match.Index + 1)) -replace '\s', ''
                $condition = $condition.Replace($callText, '@')
                $problem = "the result of $name is used in an expression"
                foreach ($operand in (Split-Operand $condition '||')) {
                    if ($operand -cmatch "^(\((?<t>[^=()]+)=$cast@\)==NULL|NULL==\((?<t>[^=()]+)=$cast@\)|!\((?<t>[^=()]+)=$cast@\))$") {
                        $target = $Matches.t
                        if (Test-Names $if.Then $target) { $problem = "$target is named where it is NULL" }
                        elseif (Test-LeavesSafely $code $if.Then $if.End @($target)) { $problem = $null }
                        else { $problem = "the test of $target for NULL does not leave" }
                    }
                    if ($operand.Contains('@')) { break }
                }
            }
            else {
                $problem = "the result of $name is used in an expression"
            }

            [pscustomobject]@{
                Line = $line; Function = $name; Target = $target
                Checked = $null -eq $problem; Problem = $problem
            }
        }
    }

    # Whether the statements after an allocation test its target before
    # using it, and why not.
    function Test-After ([string]$Code, [int]$At, [string]$Target) {
        $base = if ($Target -cmatch '^([A-Za-z_]\w*)(->|\.)') { $Matches[1] } else { $null }
        # The variables the target's name is made of, such as a and n in
        # a[n], which a statement must not change before the test.
        $parts = @([regex]::Matches($Target, '(?<![\w.>])[A-Za-z_]\w*') | ForEach-Object Value)
        $t = [regex]::Escape($Target)
        $copies = @()
        $assign = '^(?<left>[^=]+)(?<![=!<>+\-*/%&|^])=(?![=])'
        while ($true) {
            $At = Skip-Space $Code $At
            $rest = $Code.Substring($At)
            if ($rest -cmatch '^if\s*\(') {
                $condition = (Get-If $Code $At).Condition
                if (Test-Names $condition $Target) { return Test-If $Code $At $Target $copies }
                return "the first if statement after the call does not test $Target"
            }
            if ($rest -cmatch '^(\{|\}|else\b|for\b|while\b|do\b|switch\b|return\b|goto\b|break\b|continue\b|case\b|default\b)') {
                return "$Target is not tested before the end of the statement"
            }
            $semicolon = $Code.IndexOf(';', $At)
            $statement = $Code.Substring($At, $semicolon - $At)
            $flat = $statement -replace '\s', ''
            $namesAny = (Test-Names $statement $Target) -or (Test-AnyNames $statement $copies)
            $left = if ($flat -cmatch $assign) { $Matches.left } else { $null }
            $right = if ($null -ne $left) { $flat.Substring($left.Length + 1) } else { $null }
            # A declaration copies into the name it declares.
            if ($null -ne $left -and $statement.Trim() -cmatch '^(?<decl>[A-Za-z_][\w\s\*]*[\s\*])(?<name>[A-Za-z_]\w*)\s*=(?!=)' -and
                $Matches.decl.Trim() -cnotmatch '^return$') {
                $left = $Matches.name
            }
            if ($null -ne $left -and $right -cmatch "^(\([\w\*]+\))?$t$" -and
                -not (Test-Names $left $Target) -and -not (Test-AnyNames $left $copies)) {
                # A copy of the result, held to the same rules from here on.
                $copies += $left
            }
            elseif ($call.IsMatch($statement) -and -not $namesAny -and
                -not (Test-AnyNames $statement $parts) -and
                $flat -cmatch "^[^=]+(?<![=!<>+\-*/%&|^])=(\([\w\*]+\))?((?:fiftyoneDegrees)?(?:$allocators))\(") {
                # Another allocation, stored, that names none of them.
            }
            elseif ($flat -cmatch '^ngx_log_debug\d*\(') {
                # A debug log line.
            }
            elseif ($null -ne $base -and $null -ne $left -and
                $left -cmatch "^$([regex]::Escape($base))(->|\.)[\w.>-]+$" -and
                -not (Test-Names $left $Target) -and -not $Target.StartsWith($left) -and
                -not $namesAny -and -not (Test-AnyNames $right $parts)) {
                # Another field of the structure that holds the target.
            }
            elseif ($namesAny -or (Test-AnyNames $statement $parts)) {
                return "$Target is used before it is tested"
            }
            $At = $semicolon + 1
        }
    }

    $script:Modules = foreach ($name in @(
            '51Degrees_hash_module/ngx_http_51D_module.c',
            '51Degrees_ipi_module/ngx_http_51D_ipi_module.c')) {
        $found = @(Get-Allocation (Get-Content -Raw (Join-Path $repo $name)))
        [pscustomobject]@{ File = $name; Calls = $found }
    }
    $script:Calls = foreach ($file in $Modules) {
        foreach ($c in $file.Calls) {
            @{ File = $file.File; Line = $c.Line; Function = $c.Function
               Target = $c.Target; Checked = $c.Checked; Problem = $c.Problem }
        }
    }

    # A floor a little under each module's number of calls, so that a
    # pattern that stops matching most of them fails.
    $script:Floors = @(
        @{ File = '51Degrees_hash_module/ngx_http_51D_module.c'; Floor = 40
           Count = ($Modules | Where-Object File -eq '51Degrees_hash_module/ngx_http_51D_module.c').Calls.Count }
        @{ File = '51Degrees_ipi_module/ngx_http_51D_ipi_module.c'; Floor = 20
           Count = ($Modules | Where-Object File -eq '51Degrees_ipi_module/ngx_http_51D_ipi_module.c').Calls.Count }
    )

    # Code that uses an allocation without testing it, each of which the
    # check must refuse.
    $unsound = [ordered]@{
        'a test whose body does not leave' = 'p = ngx_palloc(pool, 8); if (p == NULL) { log(); } p->x = 1;'
        'a test for not NULL followed by a use' = 'p = ngx_palloc(pool, 8); if (p != NULL) { p->x = 1; } p->y = 2;'
        'a test that is not the whole of an operand' = 'p = ngx_palloc(pool, 8); if (flag && p == NULL) { return; } p->x = 1;'
        'a use before the test in the condition' = 'p = ngx_palloc(pool, 8); if (q == NULL || p->x == NULL || p == NULL) { return; }'
        'a use in the same operand as the test' = 'p = ngx_palloc(pool, 8); if (p == NULL && p->x) { return; }'
        'a use in the next allocation' = 'a = ngx_palloc(pool, 8); b = ngx_palloc(pool, a->len); if (a == NULL || b == NULL) { return; }'
        'a use of an array item at once' = '*ngx_array_push(arr) = a;'
        'a use after the comma operator' = 'p = ngx_palloc(pool, 8), p->x = 1; if (p == NULL) { return; }'
        'a use in the same expression' = 'p = (flag ? ngx_palloc(pool, 8) : ngx_pcalloc(pool, 8))->next; if (p == NULL) { return; }'
        'a call after a character literal' = 'c = ''"''; p = ngx_palloc(pool, 8); p->x = 1;'
        'a use of a C library allocation' = 'p = malloc(8); p->x = 1;'
        'a use of an engine allocation' = 'r = ResultsIpiCreate(m); r->x = 1;'
        'a use in the body of the test for NULL' = 'p = ngx_palloc(pool, 8); if (p == NULL) { p->x = 1; return; }'
        'a use in the else of the test for not NULL' = 'p = ngx_palloc(pool, 8); if (p != NULL) { p->x = 1; } else { p->y = 2; }'
        'a use of what holds the target before the test' = 'c->p = ngx_palloc(pool, 8); use(c); if (c->p == NULL) { return; }'
        'a test of something else first' = 'p = ngx_palloc(pool, 8); if (q == NULL) { return; } p->x = 1;'
        'an assignment in a condition with no test' = 'if ((p = ngx_palloc(pool, 8))->x) { return; }'
        'a use through a declared copy before the test' = 'p = ngx_palloc(pool, 8); char *q = p; q[0] = 0; if (p == NULL) { return; }'
        'a use through a copy before the test' = 'p = ngx_palloc(pool, 8); q = p; q->x = 1; if (p == NULL) { return; }'
        'a use through a copy after a test that does not leave' = 'p = ngx_palloc(pool, 8); q = p; if (p == NULL) { log(); } q->x = 1;'
        'a use after the loop a break leaves' = 'for (;;) { p = ngx_palloc(pool, 8); if (p == NULL) { break; } p->x = 1; } p->y = 2;'
        'a use where a goto leads' = 'p = ngx_palloc(pool, 8); if (p == NULL) { goto done; } return; done: p->x = 1;'
        'a use after the block that holds the test for NULL' = 'if (c) { p = ngx_palloc(pool, 8); if (p == NULL) { log(); } } p->x = 1;'
        'a use after the block that holds the test for not NULL' = 'if (c) { p = ngx_palloc(pool, 8); if (p != NULL) { p->x = 1; } } p->y = 2;'
        'a change to the index before the test' = 'a[n] = ngx_palloc(pool, 8); n++; if (a[n] == NULL) { return; }'
        'a change to the pointer before the test' = '*pp = ngx_palloc(pool, 8); pp = &other; if (*pp == NULL) { return; }'
        'a use of the engine Malloc' = 'p = Malloc(8); p->x = 1;'
        'a use of an engine allocation by its full name' = 'p = fiftyoneDegreesMalloc(8); p->x = 1;'
        'a use of a variable NGINX may not find' = 'v = ngx_http_get_variable(r, &name, key); n = v->len;'
    }
    # Code that tests each allocation, which the check must accept.
    $sound = [ordered]@{
        'a test that returns' = 'p = ngx_palloc(pool, 8); if (p == NULL) { return NGX_ERROR; } p->x = 1;'
        'a test without braces' = 'p = ngx_palloc(pool, 8); if (p == NULL) return NULL; p->x = 1;'
        'a test with !' = 'p = ngx_palloc(pool, 8); if (!p) { goto failed; } p->x = 1; return 0; failed: return 1;'
        'a test with 0' = 'p = ngx_palloc(pool, 8); if (p == 0) { return NULL; }'
        'a test of two allocations' = 'a = ngx_palloc(pool, 8); b = ngx_palloc(pool, 8); if (a == NULL || b == NULL) { return; } a->x = b;'
        'an assignment in the condition' = 'if ((p = ngx_palloc(pool, 8)) == NULL) { return NGX_ERROR; } p->x = 1;'
        'a result returned to the caller' = 'return ngx_pcalloc(pool, 8);'
        'a result returned with a cast' = 'return (char *) ngx_pcalloc(pool, 8);'
        'a declaration' = 'char *message = (char *) ngx_alloc(8, log); if (message == NULL) { return; } message[0] = 0;'
        'a test for not NULL with every use inside' = 'p = ngx_palloc(pool, 8); if (p != NULL) { p->x = 1; } return;'
        'a test for NULL with an else' = 'p = ngx_palloc(pool, 8); if (p == NULL) { status = 1; } else { p->x = 1; } done();'
        'a copy and a debug line before the test' = 'p = ngx_slab_alloc(pool, 8); zone->data = p; ngx_log_debug1(0, log, 0, "%p", p); if (p == NULL) { return; }'
        'a statement that does not name the target' = 'p = ngx_palloc(pool, 8); n++; if (p == NULL) { return; }'
        'a case label before the call' = 'switch (k) { case 1: p = ngx_palloc(pool, 8); if (p == NULL) { return; } break; }'
        'a preprocessor line that names an allocator' = "`n#define ALLOC(n) ngx_palloc(pool, n)`n p = ngx_palloc(pool, 8); if (p == NULL) { return; }"
        'a struct member' = 'h->value.data = ngx_pnalloc(pool, 8); if (h->value.data == NULL) { return NGX_ERROR; }'
        'a test that returns the target' = 'p = ngx_palloc(pool, 8); if (p != NULL) { p->x = 1; } return p;'
        'another field set before the test' = 'c->p = ngx_palloc(pool, 8); c->n = 8; if (c->p == NULL) { return; }'
        'a break with every use inside the loop' = 'for (;;) { p = ngx_palloc(pool, 8); if (p == NULL) { break; } p->x = 1; } done();'
        'a goto with no use where it leads' = 'p = ngx_palloc(pool, 8); if (p == NULL) { goto failed; } p->x = 1; return 0; failed: return 1;'
    }
    $script:Samples = foreach ($kind in 'unsound', 'sound') {
        $set = if ($kind -eq 'unsound') { $unsound } else { $sound }
        foreach ($name in $set.Keys) {
            $found = @(Get-Allocation "void f(void) { $($set[$name]) }")
            @{
                Kind = $kind; Name = $name; Count = $found.Count
                Refused = @($found | Where-Object { -not $_.Checked }).Count -gt 0
                Problems = ($found | Where-Object Problem | ForEach-Object Problem) -join '; '
            }
        }
    }
}

Describe 'Allocations in the modules' {
    It 'finds at least <Floor> allocations in <File>' -ForEach $Floors {
        $Count | Should -BeGreaterOrEqual $Floor
    }

    It '<File> line <Line> tests the result of <Function> before using it' -ForEach $Calls {
        $Checked | Should -BeTrue -Because $Problem
    }
}

Describe 'The check of allocations' {
    It 'refuses <Name>' -ForEach ($Samples | Where-Object Kind -eq 'unsound') {
        $Count | Should -BeGreaterThan 0
        $Refused | Should -BeTrue
    }

    It 'accepts <Name>' -ForEach ($Samples | Where-Object Kind -eq 'sound') {
        $Count | Should -BeGreaterThan 0
        $Refused | Should -BeFalse -Because $Problems
    }
}
