[CmdletBinding()]
param([string]$OutputRoot=(Join-Path $env:TEMP ('SkolaryAnalytics_'+[guid]::NewGuid().ToString('N'))))
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$utf=[Text.UTF8Encoding]::new($false)
if(Test-Path $OutputRoot){throw 'New isolated evidence directory required'}
New-Item $OutputRoot -ItemType Directory|Out-Null
$out=(Resolve-Path $OutputRoot).Path
$report=Join-Path $out 'SyntheticReport.json'
$summary=Join-Path $out 'SyntheticSummary.json'
$oldReport=$env:SKOLARY_SYNTHETIC_ANALYTICS_REPORT
$oldSummary=$env:SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY
function Run([string]$name,[string]$exe,[string[]]$argsList){
 $saved=$ErrorActionPreference
 try{$ErrorActionPreference='Continue';& $exe @argsList *> (Join-Path $out "$name.txt");$code=$LASTEXITCODE}
 finally{$ErrorActionPreference=$saved}
 Get-Content (Join-Path $out "$name.txt") -Tail 6
 if($code){throw "$name failed"}
}
Push-Location $repo
try{
 $flutter=(Get-Command flutter -ErrorAction Stop).Source
 $node=(Get-Command node -ErrorAction Stop).Source
 Run '01_Client' $flutter @('test','--no-pub','--reporter','expanded',"--dart-define=SKOLARY_SYNTHETIC_ANALYTICS_REPORT=$report",'test/v110_product_analytics_test.dart')
 if(!(Test-Path $report)){throw 'Missing Dart wire report'}
 $env:SKOLARY_SYNTHETIC_ANALYTICS_REPORT=$report
 $env:SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY=$summary
 Run '02_Authority' $node @('--test','scripts/pilot-authority-worker-core.test.mjs','scripts/pilot-admission.test.mjs')
 if(!(Test-Path $summary)){throw 'Missing authority response'}
 Run '03_OwnerPanel' $flutter @('test','--no-pub','--reporter','expanded',"--dart-define=SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY=$summary",'test/v110_product_analytics_panel_test.dart')
 $receipt=[ordered]@{status='SYNTHETIC_ANALYTICS_PIPELINE_PASS';reportSha256=(Get-FileHash $report).Hash.ToLowerInvariant();summarySha256=(Get-FileHash $summary).Hash.ToLowerInvariant();realCollection=$false;productionChanged=$false}
 [IO.File]::WriteAllText((Join-Path $out 'Receipt.json'),($receipt|ConvertTo-Json),$utf)
 Write-Host "SYNTHETIC_ANALYTICS_PIPELINE_PASS | $out"
}finally{
 $env:SKOLARY_SYNTHETIC_ANALYTICS_REPORT=$oldReport
 $env:SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY=$oldSummary
 Pop-Location
}
