[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourcePreview,
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios')
)
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or @(git -C $repo status --porcelain).Count){throw 'Clean source required'}
$source=(Resolve-Path -LiteralPath $SourcePreview).Path
$sourceMeta=Get-Content (Join-Path $source 'Source.txt') -Raw
if($sourceMeta -notmatch 'Commit: ([a-f0-9]{40}) \| synthetic workspace only; no real authentication, licenses or cloud data'){throw 'Only a validated synthetic workspace is allowed'}
$sourceCommit=$Matches[1]
if(!(Select-String -Path (Join-Path $source 'Logs/04_Chrome.txt') -Pattern '^WEB_WORKSPACE_PREVIEW_OK$' -Quiet)){throw 'Workspace browser validation missing'}
$out=Join-Path $OutputRoot ('OfflineWorkspacePreview_{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8)))
$dist=Join-Path $out 'web'
New-Item -ItemType Directory -Path $out | Out-Null
Copy-Item -LiteralPath (Join-Path $source 'fixture/build/web') -Destination $dist -Recurse
$node=(Get-Command node -ErrorAction Stop).Source
& $node (Join-Path $PSScriptRoot 'web-workspace-preview/prepare_offline.cjs') $dist
if($LASTEXITCODE -ne 0){throw 'Static cache generation failed'}
$utf8=New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"Workspace commit: $sourceCommit | Offline tooling commit: $head | synthetic preview only; scaffold icons are placeholders",$utf8)
& $node (Join-Path $PSScriptRoot 'web-workspace-preview/offline_smoke.cjs') $dist 'C:\Program Files\Google\Chrome\Application\chrome.exe' $out
if($LASTEXITCODE -ne 0){throw 'Offline browser test failed'}
Write-Host "OFFLINE_WORKSPACE_PREVIEW_OK | $out"
