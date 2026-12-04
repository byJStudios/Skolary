param([string]$HistoricalLog)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Read-TestSummary.ps1')
$r=Read-SkolaryTestSummary -Log '00:01 +9: All tests passed!'
if($r.Passed -ne 9 -or $r.Skipped -ne 0){throw 'No-skip case failed'}
$r=Read-SkolaryTestSummary -Log '11:43 +958 ~1: All tests passed!' -ExpectedSkipped 1
if($r.Passed -ne 958 -or $r.Skipped -ne 1){throw 'Skip case failed'}
foreach($case in @('00:01 +9 ~1: All tests passed!','00:01 +9 -1: Some tests failed.','00:01 +9: All tests passed! EXTRA',('00:01 +9 -1: x'+[char]10+'00:02 +10: All tests passed!'))) {
    $rejected=$false
    try { Read-SkolaryTestSummary -Log $case | Out-Null } catch { $rejected=$true }
    if(!$rejected){throw 'Invalid summary accepted'}
}
if($HistoricalLog){
    $r=Read-SkolaryTestSummary -Log (Get-Content $HistoricalLog -Raw) -ExpectedSkipped 1
    if($r.Passed -ne 958 -or $r.Skipped -ne 1){throw 'Historical fixture mismatch'}
    Write-Host 'Historical log: 958 passed, 1 skipped'
}
Write-Host '6 synthetic parser checks passed'
