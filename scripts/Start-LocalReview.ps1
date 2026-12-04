[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ProbeArtifact,
    [Parameter(Mandatory=$true)][string]$PrivateStaticArtifact
)
$ErrorActionPreference='Stop'
$probe=(Resolve-Path -LiteralPath $ProbeArtifact).Path
$private=(Resolve-Path -LiteralPath $PrivateStaticArtifact).Path
$probeSource=Get-Content -LiteralPath (Join-Path $probe 'Source.txt') -Raw
$privateSource=Get-Content -LiteralPath (Join-Path $private 'Source.txt') -Raw
if($probeSource -notmatch '^Commit: [a-f0-9]{40} \| local explicit AppFolder capability and synthetic sync probe; no production sync or school data$'){throw 'Only isolated synthetic AppFolder build allowed'}
if($privateSource -notmatch '^App commit: [a-f0-9]{40} \| Static-cache tools: [a-f0-9]{40} \| local private preview; online authentication required$'){throw 'Only verified private static build allowed'}
$probeWeb=Join-Path $probe 'fixture/build/web'
$privateWeb=Join-Path $private 'web'
if(!(Test-Path -LiteralPath (Join-Path $privateWeb 'private-static-cache-evidence.json'))){throw 'Static-cache evidence missing'}
if(!(Select-String -LiteralPath (Join-Path $private 'PrivateCacheSmoke.txt') -Pattern '^PRIVATE_STATIC_PWA_PROBE_OK$' -Quiet)){throw 'Static-cache smoke test missing'}
if(Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue){throw 'Port 8765 already in use; stop only a confirmed previous review server'}
$node=(Get-Command node -ErrorAction Stop).Source
& $node (Join-Path $PSScriptRoot 'local-review/review-server.mjs') $probeWeb $privateWeb
exit $LASTEXITCODE
