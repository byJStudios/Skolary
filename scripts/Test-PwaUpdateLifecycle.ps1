[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourcePreview,
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'),
    [string]$Chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
)
$ErrorActionPreference='Stop'
$source=(Resolve-Path -LiteralPath $SourcePreview).Path
$meta=Get-Content (Join-Path $source 'Source.txt') -Raw
if($meta -notmatch 'Commit: ([a-f0-9]{40}) \| synthetic workspace only; no real authentication, licenses or cloud data'){throw 'Only a synthetic workspace artifact is allowed'}
if(!(Select-String -Path (Join-Path $source 'Logs/04_Chrome.txt') -Pattern '^WEB_WORKSPACE_PREVIEW_OK$' -Quiet)){throw 'Synthetic workspace validation missing'}
if(!(Test-Path -LiteralPath $Chrome -PathType Leaf)){throw 'Chrome executable not found'}
$out=Join-Path $OutputRoot ('PwaUpdateProbe_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out | Out-Null
$utf8=New-Object System.Text.UTF8Encoding($false)
$node=(Get-Command node -ErrorAction Stop).Source
foreach($gen in @('A','B','Bad')){
    $dist=Join-Path $out $gen
    Copy-Item -LiteralPath (Join-Path $source 'fixture/build/web') -Destination $dist -Recurse
    $p=Join-Path $dist 'index.html'
    $s=[IO.File]::ReadAllText($p)
    [IO.File]::WriteAllText($p,$s.Replace('</head>',('<meta name="skolary-probe-generation" content="'+$gen+'"></head>')),$utf8)
    & $node (Join-Path $PSScriptRoot 'web-workspace-preview/prepare_offline.cjs') $dist
    if($LASTEXITCODE -ne 0){throw "Prepare $gen failed"}
}
Add-Content -LiteralPath (Join-Path $out 'Bad/version.json') -Value 'corrupted after integrity generation'
$log=Join-Path $out 'UpdateSmoke.txt'
& $node (Join-Path $PSScriptRoot 'web-workspace-preview/update_smoke.cjs') $out $Chrome | Tee-Object -FilePath $log
if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern '^PWA_UPDATE_LIFECYCLE_OK$' -Quiet)){throw 'Update lifecycle test failed'}
Write-Host "PWA_UPDATE_PROBE_OK | $out"
