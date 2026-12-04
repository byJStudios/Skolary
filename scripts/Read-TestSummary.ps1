function Read-SkolaryTestSummary {
    param([Parameter(Mandatory=$true)][string]$Log,
          [ValidateRange(0,100000)][int]$ExpectedSkipped = 0)
    # The native process exit code is checked separately by Run-Native.
    # Require the final expanded reporter line, not an earlier partial success.
    $summary = [regex]::Match($Log.TrimEnd(), '(?m)^\s*\d+:\d+(?::\d+)?\s+\+(\d+)(?:\s+~(\d+))?: All tests passed!\s*\z')
    if (!$summary.Success) { throw 'Final passing test summary not confirmed.' }
    $passed = [int]$summary.Groups[1].Value
    $skipped = if ($summary.Groups[2].Success) { [int]$summary.Groups[2].Value } else { 0 }
    if ($skipped -ne $ExpectedSkipped) { throw "Unexpected skipped tests: $skipped (expected $ExpectedSkipped)." }
    if ([regex]::IsMatch($Log,'(?m)^\s*\d+:\d+(?::\d+)?\s+\+\d+(?:\s+~\d+)?\s+-[1-9]\d*:')) {
        throw 'Failed tests reported.'
    }
    [pscustomobject]@{Passed=$passed;Skipped=$skipped}
}
