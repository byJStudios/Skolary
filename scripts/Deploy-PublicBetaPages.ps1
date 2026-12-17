[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ArtifactDirectory,
 [Parameter(Mandatory=$true)][string]$ValidationDirectory,
 [Parameter(Mandatory=$true)][string]$ReleaseApprovalFile,
 [Parameter(Mandatory=$true)][string]$BrowserEvidenceDirectory,
 [string]$AccountId,
 [switch]$ConfirmDeploy
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
$validation=(Resolve-Path -LiteralPath $ValidationDirectory).Path
$target=Get-Content (Join-Path $root 'PilotTarget.json') -Raw|ConvertFrom-Json
$project='skolary-jstudios'
$origin='https://skolary-jstudios.pages.dev'
$stable=$target.stableWebRelease -eq $true
$transition=!$stable -and $target.release -ceq '1.0.1+81' -and $target.legalPin -ceq '93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080' -and $target.candidate -ceq 'Stable' -and $target.signatureHdWrite -eq $false
if($target.origin -cne $origin -or $target.releaseBuild -ne $true -or $target.testOnly -ne $false -or
   $target.localOnly -ne $false -or $target.revisionCutover -ne $false -or
   $target.cloudUploads -ne $stable -or $target.ownerRevisionOptIn -ne $false -or $target.parallelSignaturePortalPreview -eq $true -or $target.schoolWriterCompilePreview -eq $true -or
   $target.adminEnabled -ne $false -or $target.centralAuthority -ne $true -or $target.directoryAdmission -ne $true -or
   $target.legalGate -ne $true -or $target.signatureV3Preview -ne $true -or $target.signatureCloudPreview -ne $true -or
   ((!$stable -and !$transition -and $target.release -cnotmatch '^0\.9\.0\+[1-9][0-9]*$') -or
    ($stable -and ($target.release -cnotin @('1.0.3+83','1.0.4+84','1.0.5+94','1.0.6+95') -or $target.candidate -cne 'Stable' -or $target.signatureHdWrite -ne $false)))){throw 'Not a separately built reviewed Public Beta or Stable release candidate'}
$source=Get-Content (Join-Path $root 'Source.txt') -Raw
$sourcePattern=if($stable){'^Commit: ([a-f0-9]{40}) \| hosted stable candidate, reviewed source and legal pin, bidirectional sync and parallel portal, not deployed'}else{'^Commit: ([a-f0-9]{40}) \| hosted public beta candidate, reviewed source and legal pin, receive-only, not deployed'}
if($source -notmatch $sourcePattern){throw 'Invalid source evidence'}
$commit=$Matches[1]
Import-Module (Join-Path $PSScriptRoot 'SkolaryWebReleaseApproval.psm1') -Force
$approval=Read-SkolaryWebReleaseApproval -Path $ReleaseApprovalFile -Commit $commit -Release $target.release -LegalPin $target.legalPin
if($approval.stable -ne $stable -or $approval.receiveOnlyTransition -ne $transition -or $approval.sha256 -cne $target.releaseApprovalSha256){throw 'Release review record changed after build'}
$browser=(Resolve-Path -LiteralPath $BrowserEvidenceDirectory).Path
$proof=Get-Content (Join-Path $browser 'BrowserAcceptance.json') -Raw|ConvertFrom-Json
if($proof.schema -ne 1 -or $proof.status -cne 'HOSTED_BROWSER_PROBE_OK' -or $proof.upgradePassed -ne $true -or (($stable -or $transition) -and $proof.sameWindowUpgradePassed -ne $true) -or $proof.release -cne $target.release -or $proof.sourceSha256 -cne (Get-FileHash (Join-Path $root 'Source.txt')).Hash.ToLowerInvariant() -or $proof.targetSha256 -cne (Get-FileHash (Join-Path $root 'PilotTarget.json')).Hash.ToLowerInvariant() -or $proof.treeManifestSha256 -cne (Get-FileHash (Join-Path $root 'WebSHA256SUMS.txt')).Hash.ToLowerInvariant()){throw 'Matching browser and upgrade evidence required'}
$status=(Get-Content (Join-Path $validation 'Validation_Status.txt') -Raw).Trim()
if($status -notmatch '^VALIDATION_OK \| Tests=(\d+) \| Commit=([a-f0-9]{40}) \| No production binaries built$' -or
   [int]$Matches[1] -lt $(if($stable -or $transition){1217}else{1161}) -or $Matches[2] -cne $commit){throw 'Matching full validation required'}
$web=Join-Path $root 'web'
$expected=@{}
foreach($line in Get-Content (Join-Path $root 'WebSHA256SUMS.txt')){
 if($line -notmatch '^([a-fA-F0-9]{64})\s+(.+)$'){throw 'Invalid manifest'}
 $hash=$Matches[1];$name=$Matches[2]
 if($name.Contains('\') -or $name.Contains(':') -or $name.StartsWith('/') -or
    ($name.Split('/') -contains '..') -or $expected.ContainsKey($name)){throw 'Invalid manifest path'}
 $path=Join-Path $web $name
 if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hash){throw "Local asset changed: $name"}
 $expected.Add($name,$hash)
}
$entries=@(Get-ChildItem -LiteralPath $web -Recurse -Force)
if(@($entries|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count -or
   (Get-Item -LiteralPath $web).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked assets are not permitted'}
if(@($entries|Where-Object {!$_.PSIsContainer}).Count -ne $expected.Count){throw 'Unmanifested artifact'}
foreach($required in @('_headers','_redirects','private-preview/index.html','private-preview/main.dart.js','skolary-auth/redirect.html')){
 if(!$expected.ContainsKey($required)){throw "Missing required asset: $required"}
}
"DEPLOY_PREFLIGHT_OK | $($expected.Count) files | $($target.release) | $commit"
if(!$ConfirmDeploy){'No upload performed.';return}
if($AccountId -notmatch '^[a-f0-9]{32}$'){throw 'Explicit verified Cloudflare account ID required'}
$npx=(Get-Command npx.cmd -ErrorAction Stop).Source
$oldAccount=$env:CLOUDFLARE_ACCOUNT_ID;$oldCI=$env:CI;$oldMetrics=$env:WRANGLER_SEND_METRICS
# Start outside the source tree to avoid accidental Wrangler config discovery.
Push-Location $root
try{
 $env:CLOUDFLARE_ACCOUNT_ID=$AccountId;$env:CI='true';$env:WRANGLER_SEND_METRICS='false'
 $list=& $npx --yes wrangler@4.169.0 pages project list --json
 if($LASTEXITCODE){throw 'Cloudflare CLI not authorized; authenticate locally first'}
 $projects=$list|Out-String|ConvertFrom-Json
 # Wrangler 4.169.0 returns the display-table JSON keys, not REST API keys.
 $matches=@($projects|Where-Object {$_.'Project Name' -ceq $project})
 if($matches.Count -ne 1 -or $matches[0].'Project Domains' -cne "$project.pages.dev"){throw 'Existing dedicated Pages project not verified; no upload'}
 # The caller independently verifies the actual production branch via
 # the Pages project API; the CLI always explicitly selects main.
 & $npx --yes wrangler@4.169.0 pages deploy $web --project-name=$project --branch=main --commit-hash=$commit --commit-dirty=false
 if($LASTEXITCODE){throw 'Deployment failed or unconfirmed; inspect actual Pages status before retry'}
 & (Join-Path $PSScriptRoot 'Verify-HostedPilot.ps1') -ArtifactDirectory $root
 if($stable){'STABLE_WEB_DEPLOYMENT_VERIFIED'}elseif($transition){'V101_RECEIVE_ONLY_WEB_DEPLOYMENT_VERIFIED'}else{'PUBLIC_BETA_DEPLOYMENT_VERIFIED'}
}finally{
 $env:CLOUDFLARE_ACCOUNT_ID=$oldAccount;$env:CI=$oldCI;$env:WRANGLER_SEND_METRICS=$oldMetrics
 Pop-Location
}