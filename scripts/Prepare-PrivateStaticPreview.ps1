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
git -C $repo cat-file -e "$sourceCommit^{commit}"
if($LASTEXITCODE -ne 0){throw 'Source commit not present'}
if(@(git -C $repo diff --name-only $sourceCommit HEAD -- lib pubspec.yaml pubspec.lock).Count){throw 'App code differs from private preview artifact'}
if(!(Test-Path -LiteralPath $Chrome -PathType Leaf)){throw 'Chrome executable not found'}
$out=Join-Path $OutputRoot ('PrivateStaticPreview_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out | Out-Null
$web=Join-Path $out 'web'
Copy-Item -LiteralPath (Join-Path $source 'web') -Destination $web -Recurse
# The app code remains the verified compiled artifact; these static update
# assets are deliberately versioned with the current cache tooling commit.
$updateAssets=Join-Path $PSScriptRoot 'web-private-preview'
Copy-Item -LiteralPath (Join-Path $updateAssets 'update-manager.js') -Destination (Join-Path $web 'private-preview/update-manager.js') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'update-strings.js') -Destination (Join-Path $web 'private-preview/update-strings.js') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'update-handoff.html') -Destination (Join-Path $web 'skolary-update/index.html') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'update-handoff.js') -Destination (Join-Path $web 'skolary-update/handoff.js') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'worker-version.js') -Destination (Join-Path $web 'skolary-update/worker-version.js') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'update-strings.js') -Destination (Join-Path $web 'skolary-update/update-strings.js') -Force
Copy-Item -LiteralPath (Join-Path $updateAssets 'entry.js') -Destination (Join-Path $web 'private-preview/entry.js') -Force
$scoped=Join-Path $web 'private-preview/update'
New-Item -ItemType Directory -Path $scoped -Force | Out-Null
Copy-Item (Join-Path $updateAssets 'update-handoff.html') (Join-Path $scoped 'index.html')
Copy-Item (Join-Path $updateAssets 'update-handoff.js') (Join-Path $scoped 'handoff.js')
Copy-Item (Join-Path $updateAssets 'worker-version.js'),(Join-Path $updateAssets 'update-strings.js') $scoped
Copy-Item (Join-Path $PSScriptRoot 'web-private-preview/server.mjs') (Join-Path $out 'server.mjs')
$utf8=New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"App commit: $sourceCommit | Static-cache tools: $head | local private preview; online authentication required",$utf8)
$node=(Get-Command node -ErrorAction Stop).Source
& $node (Join-Path $PSScriptRoot 'web-private-preview/prepare_private_cache.cjs') $web
if($LASTEXITCODE -ne 0){throw 'Private cache generation failed'}
$log=Join-Path $out 'PrivateCacheSmoke.txt'
& $node (Join-Path $PSScriptRoot 'web-private-preview/private_cache_smoke.cjs') $web $Chrome $out | Tee-Object -FilePath $log
if($LASTEXITCODE -ne 0 -or !(Select-String -Path $log -Pattern '^PRIVATE_STATIC_PWA_PROBE_OK$' -Quiet)){throw 'Private cache browser probe failed'}
if((git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Source changed during probe'}
Write-Host "PRIVATE_STATIC_PREVIEW_OK | $out"
