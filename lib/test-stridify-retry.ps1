# PowerShell mirror of test-stridify-retry.sh — exercises the classifier
# logic the Step 7c retry loop uses to bucket subagent dispatch outcomes
# into success / transient / terminal / unexplained / stopped categories.
#
# The bash test inlines a `classify` function; the PowerShell mirror
# re-defines it as a cmdlet and exercises the same outcome strings.

Set-StrictMode -Version Latest

$script:PASS = 0
$script:FAIL = 0
function Pass($m) { $script:PASS++; Write-Host "  PASS  $m" }
function Fail($m, $d = '') { $script:FAIL++; Write-Host "  FAIL  $m"; if ($d) { Write-Host "        $d" } }
# An error that nothing catches ends the block it is in; without this the
# suite would still report success with the rest of its tests never run.
trap { Fail 'the suite stopped early' "$_"; continue }

Write-Host 'test-stridify-retry.ps1 — exercises Step 7c retry classifier semantics'
Write-Host ''

# Mirror of the bash classify() function the /stridify command documents. Inputs
# are the subagent dispatch result string; outputs are one of:
#   success | transient | terminal | unexplained | stopped
function Classify-Result {
    param([string]$Result)
    if ([string]::IsNullOrEmpty($Result)) { return 'terminal' }
    # success: contains a single fenced ```json block with a parseable object.
    if ($Result -match '(?s)```json\s*\n(\{.*?\})\s*\n```') {
        try {
            $null = $matches[1] | ConvertFrom-Json -ErrorAction Stop
            return 'success'
        } catch {
            return 'terminal'
        }
    }
    # stopped: OpenCode 2 says that somebody stopped the agent.
    if ($Result.Contains('state="cancelled"')) { return 'stopped' }
    # transient: HTTP 529, network errors, "overloaded" string.
    if ($Result -match '\b529\b' -or $Result -match '(?i)overloaded' -or
        $Result -match '(?i)connection refused' -or $Result -match '(?i)could not resolve' -or
        $Result -match '(?i)timeout' -or $Result -match '(?i)tls handshake') {
        return 'transient'
    }
    # terminal with a cause, also when OpenCode 2 gives it as state="error".
    if ($Result -match '(?i)unknown agent' -or $Result -match 'HTTP 4\d\d') { return 'terminal' }
    # unexplained: an OpenCode 2 error that names no cause.
    if ($Result.Contains('state="error"')) { return 'unexplained' }
    # terminal: everything else (bad agent name, contract violation, hard 4xx).
    return 'terminal'
}

# Stage 1: well-formed success.
$ok = @'
```json
{"source_spec": "x", "goals": [{"title": "G", "type": "goal", "tasks": []}]}
```
'@
if ((Classify-Result $ok) -ceq 'success') { Pass "well-formed JSON -> success" } else { Fail "well-formed JSON should be success" }

# Stage 2: HTTP 529 (transient).
if ((Classify-Result 'HTTP 529: Overloaded') -ceq 'transient') { Pass "HTTP 529 -> transient" } else { Fail "HTTP 529 should be transient" }

# Stage 3: overloaded string (transient).
if ((Classify-Result 'API is overloaded right now') -ceq 'transient') { Pass "overloaded string -> transient" } else { Fail "overloaded should be transient" }

# Stage 4: network errors (transient).
if ((Classify-Result 'Connection refused on port 443') -ceq 'transient') { Pass "Connection refused -> transient" } else { Fail }
if ((Classify-Result 'Could not resolve host api.anthropic.com') -ceq 'transient') { Pass "DNS failure -> transient" } else { Fail }
if ((Classify-Result 'Request timeout after 30s') -ceq 'transient') { Pass "timeout -> transient" } else { Fail }
if ((Classify-Result 'TLS handshake error') -ceq 'transient') { Pass "TLS handshake -> transient" } else { Fail }

# Stage 5: bad agent name (terminal).
if ((Classify-Result 'agent type does-not-exist not found') -ceq 'terminal') { Pass "bad agent name -> terminal" } else { Fail }

# Stage 6: hard 4xx other than 529 (terminal).
if ((Classify-Result 'HTTP 400: Bad Request') -ceq 'terminal') { Pass "HTTP 400 -> terminal" } else { Fail }
if ((Classify-Result 'HTTP 401: Unauthorized') -ceq 'terminal') { Pass "HTTP 401 -> terminal" } else { Fail }

# Stage 7: contract violation (no fenced JSON) (terminal).
if ((Classify-Result 'Here is your decomposition... no JSON anywhere') -ceq 'terminal') { Pass "no fenced JSON -> terminal" } else { Fail }

# Stage 8: malformed JSON inside fence (terminal).
$bad = @'
```json
not valid json {{
```
'@
if ((Classify-Result $bad) -ceq 'terminal') { Pass "malformed JSON in fence -> terminal" } else { Fail "malformed JSON should be terminal" }

# Stage 9: empty result (terminal).
if ((Classify-Result '') -ceq 'terminal') { Pass "empty result -> terminal" } else { Fail }

# Stage 9b: what only OpenCode 2 reports, and how many attempts each mix makes.
# Mirrors the Step 7c loop: each result is one attempt, the last one repeats.
function Get-Outcome {
    param([string[]]$Results)
    $attempt = 1; $unexplained = 0
    while ($true) {
        $class = Classify-Result $Results[[Math]::Min($attempt, $Results.Count) - 1]
        if ($class -in 'success', 'terminal', 'stopped') { return "$attempt $class" }
        if ($class -eq 'unexplained') { $unexplained++ }
        if ($unexplained -ge 2 -or $attempt -ge 3) { return "$attempt exhausted" }
        $attempt++
    }
}
$busy = 'HTTP 529: Overloaded'
$odd = '<background-result kind="subagent" sessionID="ses_1" state="error">Unexpected server error</background-result>'
$gone = '<background-result kind="subagent" sessionID="ses_1" state="cancelled">Subagent cancelled</background-result>'
$cases = @(
    @('an unexplained error, then an answer', @($odd, $ok), '2 success'),
    @('two unexplained errors', @($odd), '2 exhausted'),
    @('transient, then two unexplained', @($busy, $odd), '3 exhausted'),
    @('unexplained, transient, unexplained', @($odd, $busy, $odd), '3 exhausted'),
    @('transient twice, then unexplained', @($busy, $busy, $odd), '3 exhausted'),
    @('unexplained, then transient twice', @($odd, $busy), '3 exhausted'),
    @('unexplained, then a contract violation', @($odd, 'no JSON'), '2 terminal'),
    @('an agent that somebody stopped', @($gone), '1 stopped'),
    @('an agent stopped on the second attempt', @($busy, $gone), '2 stopped'),
    @('a failed call with an unknown agent', @('Unknown agent: requirements-decomposer'), '1 terminal'),
    @('a refused start', @('Subagent denied: requirements-decomposer'), '1 terminal'),
    @('an OpenCode 2 error that names a hard 4xx', @('<background-result state="error">HTTP 400 Bad Request</background-result>'), '1 terminal'),
    @('an OpenCode 2 error without any text', @('<background-result state="error"></background-result>'), '2 exhausted')
)
foreach ($case in $cases) {
    $got = Get-Outcome $case[1]
    if ($got -ceq $case[2]) { Pass "$($case[0]) -> $got" } else { Fail "$($case[0]) should be $($case[2])" "got $got" }
}

# Stage 10: backoff schedule sanity — 3 attempts total, sleep 30s then 90s.
# The bash test checks the documented schedule strings against the body of
# the stridify command. For the .ps1 mirror we confirm the schedule
# values are present in commands/stridify.md (the retry loop lives in its
# Step 7c; there is no separate stridify skill file).
$commandPath = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) (Join-Path 'commands' 'stridify.md')
$commandBody = Get-Content -Raw -LiteralPath $commandPath -ErrorAction SilentlyContinue
if ($commandBody -and $commandBody -match 'sleep 30' -and $commandBody -match 'sleep 90' -and $commandBody -match 'MAX_ATTEMPTS=3') {
    Pass "stridify.md documents 3-attempt retry with 30s/90s backoff"
} else {
    Fail "stridify.md retry-schedule sentinels missing or command file not found" $commandPath
}

Write-Host ''
Write-Host ("{0} passed, {1} failed" -f $script:PASS, $script:FAIL)
if ($script:FAIL -gt 0) { exit 1 } else { exit 0 }
