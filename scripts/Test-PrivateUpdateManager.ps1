[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourcePreview,
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'),
    [string]$Chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
)
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or @(git -C $repo status --porcelain).Count){throw 'Clean source required'}
$source=(Resolve-Path -LiteralPath $SourcePreview).Path
$meta=Get-Content (Join-Path $source 'Source.txt') -Raw
if($meta -notmatch 'Commit: ([a-f0-9]{40}) \| local real-account preview \| no native import, OneDrive(?: writes)? or offline auth'){throw 'Only a private preview artifact is allowed'}
$sourceCommit=$Matches[1]
if(@(git -C $repo diff --name-only $sourceCommit HEAD -- lib pubspec.yaml pubspec.lock).Count){throw 'App code differs from artifact'}
$base=Join-Path $source 'web'
$assets=Join-Path $PSScriptRoot 'web-private-preview'
$root=Join-Path $OutputRoot ('PrivateUpdateManagerProbe_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $root | Out-Null
$utf8=New-Object System.Text.UTF8Encoding($false)
$node=(Get-Command node -ErrorAction Stop).Source
foreach($gen in @('A','B','Bad')){
    $dist=Join-Path $root $gen
    Copy-Item -LiteralPath $base -Destination $dist -Recurse
    Copy-Item (Join-Path $assets 'update-manager.js') (Join-Path $dist 'private-preview/update-manager.js') -Force
    Copy-Item (Join-Path $assets 'update-strings.js') (Join-Path $dist 'private-preview/update-strings.js') -Force
    Copy-Item (Join-Path $assets 'update-handoff.html') (Join-Path $dist 'skolary-update/index.html') -Force
    Copy-Item (Join-Path $assets 'update-handoff.js') (Join-Path $dist 'skolary-update/handoff.js') -Force
    Copy-Item (Join-Path $assets 'worker-version.js') (Join-Path $dist 'skolary-update/worker-version.js') -Force
    Copy-Item (Join-Path $assets 'update-strings.js') (Join-Path $dist 'skolary-update/update-strings.js') -Force
    Copy-Item (Join-Path $assets 'entry.js') (Join-Path $dist 'private-preview/entry.js') -Force
    $scoped=Join-Path $dist 'private-preview/update'
    New-Item -ItemType Directory -Path $scoped -Force | Out-Null
    Copy-Item (Join-Path $assets 'update-handoff.html') (Join-Path $scoped 'index.html')
    Copy-Item (Join-Path $assets 'update-handoff.js') (Join-Path $scoped 'handoff.js')
    Copy-Item (Join-Path $assets 'worker-version.js'),(Join-Path $assets 'update-strings.js') $scoped
    $version=Join-Path $dist 'private-preview/version.json'
    $v=Get-Content $version -Raw|ConvertFrom-Json
    $v|Add-Member -NotePropertyName 'syntheticUpdateProbe' -NotePropertyValue $gen
    [IO.File]::WriteAllText($version,($v|ConvertTo-Json -Compress),$utf8)
    & $node (Join-Path $assets 'prepare_private_cache.cjs') $dist
    if($LASTEXITCODE -ne 0){throw "Prepare $gen failed"}
}
Add-Content -LiteralPath (Join-Path $root 'Bad/private-preview/version.json') -Value 'corrupted after integrity generation'
$log=Join-Path $root 'UpdateManagerSmoke.txt'
& $node (Join-Path $assets 'update_manager_probe.cjs') (Join-Path $root 'A') (Join-Path $root 'B') (Join-Path $root 'Bad') $Chrome $root | Tee-Object -FilePath $log
if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern '^PRIVATE_UPDATE_MANAGER_PROBE_OK$' -Quiet)){throw 'Update manager test failed'}
if((git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Source changed during probe'}
Write-Host "PRIVATE_UPDATE_MANAGER_OK | $root"
