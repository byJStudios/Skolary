# One explicitly owner-approved canonical pilot test, not a stable release.
# Retains the old generic deployment guard and the immutable staging evidence.
[CmdletBinding()]
param(
 [Parameter(Mandatory)][string]$ArtifactDirectory,
 [Parameter(Mandatory)][string]$PreviousArtifactDirectory,
 [Parameter(Mandatory)][string]$ValidationDirectory,
 [Parameter(Mandatory)][string]$BrowserEvidenceDirectory,
 [switch]$ConfirmOwnerAcceptanceDeployment
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
$previous=(Resolve-Path -LiteralPath $PreviousArtifactDirectory).Path
$validation=(Resolve-Path -LiteralPath $ValidationDirectory).Path
$browser=(Resolve-Path -LiteralPath $BrowserEvidenceDirectory).Path
$origin='https://skolary-jstudios.pages.dev'
$sourceCommit='c0ff10c00d0bed4207d44df7aa45a1968ad78d98'
$validatedCommit='44fdbd721f33d411ae56980b29bebed972bc978f'
$oldHash='46C24D13E18F3C6F263BA09009BEEF48513BE0FA4616009609C4ABF1615343EE'
$oldDeployment='2c0bbd63-1289-4dbf-b1ce-25e9c99298ce'
$repo=Split-Path $PSScriptRoot -Parent
$target=Get-Content (Join-Path $root 'PilotTarget.json') -Raw|ConvertFrom-Json
if($target.origin -cne $origin -or $target.redirectUri -cne "$origin/skolary-auth/redirect.html" -or $target.release -cne '0.8.2+45' -or $target.candidate -cne 'Pilot RC8' -or $target.testOnly -ne $true -or $target.localOnly -ne $true -or $target.deviceStaging -ne $false -or $target.cloudUploads -ne $false -or $target.ownerRevisionOptIn -ne $false -or $target.revisionCutover -ne $false -or $target.adminEnabled -ne $false -or $target.centralAuthority -ne $true -or $target.oobe -ne $true -or $target.legalGate -ne $true -or $target.webUntis -ne $false -or $target.legalPin -cne '435f5a836a7a2904eddc6c0e03e8bb252c521ab07911d1244cc50104b673c9dd'){throw 'Not exact reviewed canonical device acceptance candidate'}
$source=(Get-Content (Join-Path $root 'Source.txt') -Raw).Trim()
if($source -cne "Commit: $sourceCommit | RC8 hosted-origin compile fixture, local-only and not deployable | build only; no app or cloud activation"){throw 'Source mismatch'}
$status=(Get-Content (Join-Path $validation 'Validation_Status.txt') -Raw).Trim()
if($status -cne "VALIDATION_OK | Tests=906 | Commit=$validatedCommit | No production binaries built"){throw 'Validated runtime evidence mismatch'}
function VerifyManifest([string]$folder,[string]$manifest,[bool]$exact=$false){
 $expected=@{}
 foreach($line in Get-Content -LiteralPath $manifest){
  if($line -notmatch '^([a-fA-F0-9]{64})\s+(.+)$'){throw 'Invalid manifest'}
  $h=$Matches[1];$name=$Matches[2]
  if($name.Contains('\') -or $name.Contains(':') -or $name.StartsWith('/') -or ($name.Split('/') -contains '..') -or $expected.ContainsKey($name)){throw 'Invalid manifest path'}
  if((Get-FileHash -LiteralPath (Join-Path $folder $name)).Hash -ine $h){throw "Asset changed: $name"}
  if($exact -and $name -match '\.(sqlite3?|db|pem|pfx|p12|key|log|env|bak|map)$' -and !($name -ceq 'private-preview/flutter.js.map' -and $h -ceq 'c8f1de3ab2e18affff2370674be06a88240038974c8fd8ca892f1ada076a330f')){throw 'Unexpected sensitive asset type'}
  $expected.Add($name,$h)
 }
 if($exact){
  $entries=@(Get-ChildItem -LiteralPath $folder -Recurse -Force)
  if(@($entries|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count -or (Get-Item -LiteralPath $folder).Attributes -band [IO.FileAttributes]::ReparsePoint -or @($entries|Where-Object {!$_.PSIsContainer}).Count -ne $expected.Count){throw 'Unexpected inventory'}
 }
 return $expected
}
$null=VerifyManifest $validation (Join-Path $validation 'SHA256SUMS.txt')
$web=Join-Path $root 'web'
$expected=VerifyManifest $web (Join-Path $root 'WebSHA256SUMS.txt') $true
if($expected.Count -ne 335){throw 'Unexpected candidate inventory'}
foreach($required in @('_headers','_redirects','private-preview/index.html','private-preview/main.dart.js','private-preview/auth.js','skolary-auth/redirect.html')){if(!$expected.ContainsKey($required)){throw "Missing $required"}}
$auth=[IO.File]::ReadAllText((Join-Path $web 'private-preview/auth.js'))
if(!$auth.Contains($origin) -or $auth.Contains('http://localhost:8765') -or $auth.Contains('rc8-device.skolary-jstudios.pages.dev')){throw 'Wrong compiled OAuth origin'}
$old=VerifyManifest (Join-Path $previous 'web') (Join-Path $previous 'WebSHA256SUMS.txt')
if($old['private-preview/main.dart.js'] -ine $oldHash -or (Get-Content (Join-Path $previous 'Source.txt') -Raw) -notmatch '^Commit: 60fd5df81b77a0f02cea46e217aa28de2401f9e3 '){throw 'Wrong rollback artifact'}
foreach($pair in @(@('PilotTarget.json','PilotTarget.json'),@('Source.txt','Source.txt'))){if((Get-FileHash (Join-Path $browser $pair[0])).Hash -ine (Get-FileHash (Join-Path $root $pair[1])).Hash){throw 'Browser evidence target mismatch'}}
$smoke=Get-Content (Join-Path $browser 'Smoke.txt') -Raw
$update=Get-Content (Join-Path $browser 'Update.txt') -Raw
if($smoke -notmatch 'PRIVATE_STATIC_PWA_PROBE_OK' -or $update -notmatch 'PRIVATE_UPDATE_MANAGER_PROBE_OK' -or $update -notmatch 'UPDATE_MANAGER_FAILED_INSTALL_RETAINED_OLD_BUILD' -or $update -notmatch 'UPDATE_MANAGER_CONTROLLED_RESTART_OK'){throw 'Missing successful RC5 to RC8 update evidence'}
foreach($g in @(@('A',$old),@('B',$expected))){$m=$g[1];foreach($name in $m.Keys){if((Get-FileHash -LiteralPath (Join-Path (Join-Path $browser $g[0]) $name)).Hash -ine $m[$name]){throw 'Update fixture mismatch'}}}
& git -C $repo diff --exit-code $validatedCommit $sourceCommit -- lib assets pubspec.yaml pubspec.lock scripts/web-auth-preview scripts/web-private-preview
if($LASTEXITCODE){throw 'Validated runtime changed'}
$wc=[Net.WebClient]::new();$sha=[Security.Cryptography.SHA256]::Create()
try{$h=[BitConverter]::ToString($sha.ComputeHash($wc.DownloadData("$origin/private-preview/main.dart.js"))).Replace('-','');if($h -ine $oldHash){throw 'Canonical pre-update hash changed'}}finally{$wc.Dispose();$sha.Dispose()}
Write-Host "RC8_CANONICAL_PREFLIGHT_OK | $($expected.Count) files | rollback $oldDeployment"
if(!$ConfirmOwnerAcceptanceDeployment){Write-Host 'No upload performed.';return}
Push-Location $root
try{
 $env:CLOUDFLARE_ACCOUNT_ID='91cbc6c3d8c02fa6eff59248dd91def2';$env:CI='true';$env:WRANGLER_SEND_METRICS='false'
 $list=& npx.cmd --yes wrangler@4.169.0 pages project list --json
 if($LASTEXITCODE){throw 'Project list failed'}
 $p=@(($list|Out-String|ConvertFrom-Json)|Where-Object {$_.'Project Name' -ceq 'skolary-jstudios' -and $_.'Project Domains' -ceq 'skolary-jstudios.pages.dev'})
 if($p.Count -ne 1){throw 'Wrong project'}
 # Caller verifies canonical deployment ID with authenticated Pages API before invocation.
 & npx.cmd --yes wrangler@4.169.0 pages deploy $web --project-name=skolary-jstudios --branch=main --commit-hash=$sourceCommit --commit-dirty=false
 if($LASTEXITCODE){throw 'Upload uncertain; inspect actual canonical state before retry'}
 Write-Host 'RC8_CANONICAL_UPLOAD_OK'
 & (Join-Path $PSScriptRoot 'Verify-HostedPilot.ps1') -ArtifactDirectory $root
 Write-Host 'RC8_CANONICAL_HOSTED_VERIFY_OK'
}finally{Pop-Location}
