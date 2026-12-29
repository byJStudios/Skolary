[CmdletBinding()]
param(
 [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'),
 [switch]$RevisionCompileCheck,
 [string]$ApprovedRevisionScope,
 [switch]$ConfirmRevisionPreview,
 [switch]$RevisionPreflightOnly,
 [switch]$PilotCompileCheck,
 [switch]$HostedCompileCheck,
 [switch]$EnableAnalyticsConsentUi,
 [switch]$PublicProfileCandidate,
 [string]$ProfilePreviewEvidence,
 [switch]$OwnerProfileAppTest,
 [string]$OwnerProfileRoundtripEvidence,
 [switch]$DeviceStaging,
 [switch]$EnableOwnerRevisionOptIn,
 [switch]$EnableSignatureCloudPreview,
 [switch]$EnableVerifiedSignatureV3Preview,
 [switch]$EnableSignatureHdWrite,
 [switch]$EnableParallelSignaturePortalPreview,
 [switch]$EnableSchoolWriterCompilePreview,
 [string]$AdmissionApiId,
 [switch]$EnableDirectoryAdmission,
 [string]$ApprovedLegalBundleSha256,
 [string]$PilotOrigin,
 [string]$ReleaseApprovalFile,
 [string]$CorrespondingSourceCommit
)
$ErrorActionPreference='Stop'
$releaseBuild=![string]::IsNullOrWhiteSpace($ReleaseApprovalFile)
if($PublicProfileCandidate -and (!$releaseBuild -or !$ProfilePreviewEvidence -or !$EnableAnalyticsConsentUi -or $OwnerProfileAppTest -or $HostedCompileCheck -or $PilotCompileCheck -or $DeviceStaging)){throw 'Public profile web candidate requires separate build review and complete ordinary-account configuration'}
if($EnableAnalyticsConsentUi -and ((!$HostedCompileCheck -and !$PublicProfileCandidate) -or ($releaseBuild -and !$PublicProfileCandidate) -or !$ProfilePreviewEvidence -or $OwnerProfileAppTest)){throw 'Analytics choice requires isolated hosted compile fixture'}
if($ProfilePreviewEvidence -and !$OwnerProfileAppTest -and !$PublicProfileCandidate -and (!$HostedCompileCheck -or !$EnableSchoolWriterCompilePreview -or $releaseBuild -or $DeviceStaging -or $PilotCompileCheck)){throw 'Profile web preview requires isolated synthetic hosted compile check; no release or real-account staging'}
if($OwnerProfileAppTest -and (!$PilotCompileCheck -or !$ProfilePreviewEvidence -or !$OwnerProfileRoundtripEvidence -or !$EnableDirectoryAdmission -or !$AdmissionApiId -or !$ApprovedLegalBundleSha256 -or $HostedCompileCheck -or $PilotOrigin -or $releaseBuild -or $CorrespondingSourceCommit -or $DeviceStaging -or $EnableSchoolWriterCompilePreview -or $EnableSignatureCloudPreview -or $EnableVerifiedSignatureV3Preview -or $EnableSignatureHdWrite -or $EnableParallelSignaturePortalPreview -or $EnableOwnerRevisionOptIn -or $RevisionCompileCheck -or $ConfirmRevisionPreview -or $RevisionPreflightOnly -or $ApprovedRevisionScope)){throw 'Owner profile app test requires isolated loopback profile-only lane'}
if($OwnerProfileRoundtripEvidence -and !$OwnerProfileAppTest){throw 'Owner profile roundtrip evidence requires isolated loopback test'}
# The immutable public source pin is independent of the private build commit.
if(($releaseBuild -or $CorrespondingSourceCommit) -and $CorrespondingSourceCommit -cnotmatch '^[a-f0-9]{40}$'){throw 'Exact public corresponding-source commit required'}
if($EnableSchoolWriterCompilePreview -and (!$HostedCompileCheck -or $releaseBuild -or $DeviceStaging -or $PilotCompileCheck -or $RevisionCompileCheck -or $ConfirmRevisionPreview -or $EnableOwnerRevisionOptIn -or !$EnableDirectoryAdmission -or !$EnableVerifiedSignatureV3Preview -or !$EnableSignatureCloudPreview)){throw 'School writer compile preview requires isolated hosted V3 fixture; no real-account writes or deployment'}
if($EnableParallelSignaturePortalPreview -and (!$HostedCompileCheck -or $releaseBuild -or !$EnableVerifiedSignatureV3Preview -or !$EnableSignatureCloudPreview -or !$EnableDirectoryAdmission)){throw 'Parallel signature portal requires isolated hosted V3 compile fixture; production activation not authorized'}
if($EnableSignatureHdWrite -and ($releaseBuild -or $DeviceStaging -or (!$PilotCompileCheck -and !$HostedCompileCheck))){throw 'HD signature writes are limited to local web compile checks until reader rollout is accepted'}
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
# Compile-only uses an invented scope and cannot authorize a school account.
# An account-bound preview requires an explicit separately approved build.
$revisionArgs=@()
if($EnableSchoolWriterCompilePreview){$revisionArgs+='--dart-define=SKOLARY_WEB_WRITER_COMPILE_PREVIEW=true'}
if($EnableParallelSignaturePortalPreview){$revisionArgs+='--dart-define=SKOLARY_PARALLEL_SIGNATURE_PORTAL_PREVIEW=true'}
$pilot=$PilotCompileCheck -or ![string]::IsNullOrWhiteSpace($PilotOrigin)
if($releaseBuild -and ($PilotOrigin -cne 'https://skolary-jstudios.pages.dev' -or $HostedCompileCheck -or $PilotCompileCheck -or $DeviceStaging -or $EnableOwnerRevisionOptIn -or !$EnableDirectoryAdmission -or !$EnableVerifiedSignatureV3Preview -or !$EnableSignatureCloudPreview -or !$ApprovedLegalBundleSha256 -or !$AdmissionApiId)){throw 'Release build needs the canonical ordinary-account directory and legal configuration; no preview or owner override'}
if($DeviceStaging){throw 'Public Beta is local compile-only; no new device staging origin or deployment authorized'}
$origin='http://localhost:8765'
if($HostedCompileCheck -and ($PilotOrigin -cne 'https://skolary-jstudios.pages.dev' -or $PilotCompileCheck)){
 throw 'Hosted staging requires exact dedicated origin and separate compile-only mode'
}
if($EnableOwnerRevisionOptIn -and $PilotOrigin -cne 'https://skolary-jstudios.pages.dev'){throw 'Owner opt-in requires the dedicated hosted pilot origin'}
if($pilot){
 if($RevisionCompileCheck -or $ApprovedRevisionScope -or $ConfirmRevisionPreview -or $RevisionPreflightOnly){
  throw 'Pilot must not enable the unvalidated revision cutover'
 }
 if($PilotCompileCheck -and $PilotOrigin){throw 'Choose loopback test or hosted pilot'}
 if($PilotOrigin){
  $uri=$null
  if(![Uri]::TryCreate($PilotOrigin,[UriKind]::Absolute,[ref]$uri) -or
     $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.AbsolutePath -ne '/' -or
     $uri.Query -or $uri.Fragment -or $uri.UserInfo -or
     $uri.HostNameType -ne [UriHostNameType]::Dns -or !$uri.Host.Contains('.') -or
     $uri.Host -match '(^localhost$|\.localhost$|\.local$)' -or
     $uri.Host -eq 'jstudios.pages.dev' -or
     $PilotOrigin -cne $uri.GetLeftPart([UriPartial]::Authority)){
    throw 'Dedicated canonical HTTPS origin required; do not share the website origin'
  }
  $origin=$PilotOrigin
 }
 $revisionArgs+= '--dart-define=SKOLARY_PILOT_WEB=true'
}
if($RevisionPreflightOnly -and !$ConfirmRevisionPreview){throw 'Preflight requires explicit account scope'}
if($RevisionCompileCheck -and ($ApprovedRevisionScope -or $ConfirmRevisionPreview)){throw 'Choose compile check or explicit account preview'}
if($ApprovedRevisionScope -or $ConfirmRevisionPreview){
 if(!$ConfirmRevisionPreview -or $ApprovedRevisionScope -notmatch '^school_[a-f0-9]{64}\.sqlite$'){throw 'Explicit approved account scope required'}
}
if($RevisionCompileCheck){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes('synthetic-compile-check|never-real')))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $ApprovedRevisionScope="school_$digest.sqlite"
}
if($RevisionCompileCheck -or $ConfirmRevisionPreview){
 $revisionArgs=@('--dart-define=SKOLARY_REVISION_ACCOUNT_PREVIEW=true','--dart-define=SKOLARY_REVISION_STORAGE_PREVIEW=true','--dart-define=SKOLARY_REVISION_WRITE_PREVIEW=true',("--dart-define=SKOLARY_REVISION_APPROVED_SCOPE="+$ApprovedRevisionScope))
}
if($RevisionCompileCheck){$revisionArgs+= @('--dart-define=SKOLARY_REVISION_GENESIS_PREVIEW=true','--dart-define=SKOLARY_REVISION_EPOCH_PREVIEW=true')}
if($RevisionPreflightOnly){$revisionArgs+= '--dart-define=SKOLARY_REVISION_PREFLIGHT_ONLY=true'}
if($CorrespondingSourceCommit){$revisionArgs+=('--dart-define=SKOLARY_WEB_SOURCE_COMMIT='+$CorrespondingSourceCommit)}
$route=if($RevisionPreflightOnly){'/alpha10-preflight/'}else{'/private-preview/'}
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or @(git -C $repo status --porcelain).Count){throw 'Clean source required'}
Import-Module (Join-Path $PSScriptRoot 'SkolaryCandidateConfig.psm1') -Force
$config=Get-SkolaryCandidateConfig -Root $repo -ApprovedLegalBundleSha256 $ApprovedLegalBundleSha256 -WebCandidate -RequireCentralAuthority -EnableAnalyticsConsentUi:$EnableAnalyticsConsentUi -PublicProfileCandidate:$PublicProfileCandidate -EnableSignatureCloudPreview:$EnableSignatureCloudPreview -EnableVerifiedSignatureV3Preview:$EnableVerifiedSignatureV3Preview -EnableSignatureHdWrite:$EnableSignatureHdWrite -ProfilePreviewEvidence $ProfilePreviewEvidence -AdmissionApiId $AdmissionApiId -EnableDirectoryAdmission:$EnableDirectoryAdmission
if($OwnerProfileAppTest){
 $receipt=Get-Content -LiteralPath $OwnerProfileRoundtripEvidence -Raw|ConvertFrom-Json
 if($receipt.status -cne 'OWNER_CONFIRMED_AUTHENTICATED_WEB_ROUNDTRIP' -or $receipt.source -cne '9725ad00e650fa78510e80c75d31862543d0b3b2' -or $receipt.artifactManifestSha256 -cne '43e3344db1a8d8546b914330a33d8ab3b5a78798f443fd070574727ccc0e6d1d'){throw 'Exact owner Web roundtrip required'}
 foreach($field in @('initialCloudReceive','localPhotoAfterBrowserRestart','pendingDraftAfterReload','cloudCommitConfirmed','crossDeviceReceiveOwnerConfirmed')){
  if($receipt.$field -isnot [bool] -or !$receipt.$field){throw 'Incomplete owner Web roundtrip evidence'}
 }
 $owner=(Get-Content (Join-Path $repo 'config/jstudios_admin_oid.txt') -Raw).Trim()
 if($owner -cnotmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' -or $owner -ceq '00000000-0000-0000-0000-000000000000'){throw 'Configured owner required'}
 $revisionArgs+=@('--dart-define=SKOLARY_PROFILE_OWNER_WEB_APP_TEST=true',('--dart-define=SKOLARY_PROFILE_WEB_OWNER_ID='+$owner))
}
$releaseApproval=$null
$stableRelease=$false
if($releaseBuild){
 if($config.packageVersion -cin @('1.1.0+96','1.1.1+97','1.1.1+98','1.1.1+99','1.1.1+100','1.1.1+101','1.1.1+102','1.1.1+103','1.1.1+104','1.1.1+105','1.1.1+106','1.1.1+107') -and !$config.publicProfileCandidate){throw 'v1.1.0 requires complete public profile candidate configuration'}
 if(Test-Path (Join-Path $repo 'assets/legal_review')){throw 'Private legal review assets cannot enter a hosted release'}
 Import-Module (Join-Path $PSScriptRoot 'SkolaryWebReleaseApproval.psm1') -Force
 $releaseApproval=Read-SkolaryWebReleaseApproval -Path $ReleaseApprovalFile -Commit $head -Release $config.packageVersion -LegalPin $config.legalPin -BuildReviewOnly:$config.publicProfileCandidate
 $stableRelease=$releaseApproval.stable
 if($stableRelease){
  $revisionArgs+='--dart-define=SKOLARY_STABLE_WEB_RELEASE=true'
 }
}
if(($PilotOrigin -and !$HostedCompileCheck -and !$DeviceStaging -and !$releaseBuild) -or $EnableOwnerRevisionOptIn){throw 'Public Beta staging is local-only; hosted and owner revision opt-in blocked pending release approval'}
if($PilotCompileCheck -or $HostedCompileCheck -or $DeviceStaging -or $releaseBuild){$revisionArgs+=@($config.dartDefines);if($config.adminEnabled -or $config.dartDefines -notcontains "--dart-define=SKOLARY_TESTER_BUILD=true"){throw "Hosted beta requires regular-account admission"}}
elseif($ApprovedLegalBundleSha256 -or $EnableVerifiedSignatureV3Preview){throw 'Legal candidate pin or V3 preview requires PilotCompileCheck'}
$out=Join-Path $OutputRoot ('PrivateWebPreview_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
$fixture=Join-Path $out 'fixture'
$js=Join-Path $out 'bridge'
$logs=Join-Path $out 'Logs'
$utf8=New-Object System.Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $js,$logs -Force | Out-Null
Write-Host "PRIVATE_PREVIEW_OUTPUT=$out"
function Run-Native {
 param([string]$Name,[string]$Exe,[string[]]$Arguments)
 $saved=$ErrorActionPreference
 try{$ErrorActionPreference='Continue'; & $Exe @Arguments 2>&1 | Out-File (Join-Path $logs "$Name.txt") -Encoding utf8; $exit=$LASTEXITCODE}
 finally{$ErrorActionPreference=$saved}
 Write-Host "$Name : exit $exit"
 if($exit -ne 0){throw "$Name failed; inspect local log"}
}
function Lock-Versions([string]$Path) {
 $versions=@{};$name=$null
 foreach($line in [IO.File]::ReadAllLines($Path)){
   if($line -match '^  ([a-zA-Z0-9_]+):$'){$name=$Matches[1]}
   if($name -and $line -match '^    version:\s*"?([^"\s]+)"?\s*$'){$versions[$name]=$Matches[1];$name=$null}
 }
 return $versions
}
# Read only the non-secret verification key and existing configured admin ID.
# Never read or package a private signing key, license registry or native data.
$key=(Get-Content (Join-Path $repo 'scripts/skolary-invitation-public-key.txt') -Raw).Trim()
# Normal pilot Web builds must not contain the private owner identity.
# Legacy non-pilot diagnostic fixtures retain their existing behavior.
$admin=if($pilot){''}else{(Get-Content (Join-Path $repo 'config/jstudios_admin_oid.txt') -Raw).Trim()}
if($key -notmatch '^[A-Za-z0-9_-]{43}$' -or (!$pilot -and $admin -notmatch '^[0-9a-fA-F-]{36}$')){throw 'Invalid public verification configuration'}
$flutter=(Get-Command flutter -ErrorAction Stop).Source
$dart=(Get-Command dart -ErrorAction Stop).Source
$npm=(Get-Command npm.cmd -ErrorAction Stop).Source
$node=(Get-Command node -ErrorAction Stop).Source
$assets=Join-Path $PSScriptRoot 'web-private-preview'
$authAssets=Join-Path $PSScriptRoot 'web-auth-preview'
Run-Native '00_IconAssets' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Verify-IconAssets.ps1'))
Run-Native '00_Create' $flutter @('create','--platforms=web','--project-name=skolary_private_web_preview','--no-pub',$fixture)
$repoYaml=$repo.Replace('\','/').Replace("'","''")
$yaml=@"
name: skolary_private_web_preview
publish_to: none
version: $($config.packageVersion)
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: 1.11.1
  schul_manager_2:
    path: '$repoYaml'
  sqflite_common_ffi_web: 1.2.0
  web: 1.1.2
flutter:
  uses-material-design: true
"@
[IO.File]::WriteAllText((Join-Path $fixture 'pubspec.yaml'),$yaml,$utf8)
Copy-Item (Join-Path $assets 'fixture.dart.txt') (Join-Path $fixture 'lib/main.dart')
Copy-Item (Join-Path $assets 'index.html'),(Join-Path $assets 'manifest.json'),(Join-Path $assets 'entry.js'),(Join-Path $assets 'storage-status.js'),(Join-Path $assets 'legal-receipts.js'),(Join-Path $assets 'school-storage-evidence.js'),(Join-Path $assets 'update-manager.js'),(Join-Path $assets 'update-strings.js') (Join-Path $fixture 'web') -Force
# Add the visible source offer before compilation and static-cache hashing.
if($CorrespondingSourceCommit){
 if($config.packageVersion -cnotmatch '^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$'){throw 'Invalid source offer release'}
 $sourceRelease='v'+$Matches[1]+' b'+$Matches[2]
 $p=Join-Path $fixture 'web/index.html'
 $html=[IO.File]::ReadAllText($p)
 if(!$html.Contains('<!-- SKOLARY_SOURCE_OFFER -->')){throw 'Missing source offer insertion point'}
 $offer=[IO.File]::ReadAllText((Join-Path $assets 'source-offer.html')).Replace('__SOURCE_RELEASE__',$sourceRelease).Replace('__SOURCE_COMMIT__',$CorrespondingSourceCommit)
 [IO.File]::WriteAllText($p,$html.Replace('<!-- SKOLARY_SOURCE_OFFER -->',$offer),$utf8)
}
# Override Flutter template artwork deterministically; no network or new fonts.
Copy-Item (Join-Path $assets 'favicon.png'),(Join-Path $assets 'favicon.ico'),(Join-Path $assets 'favicon.svg'),(Join-Path $assets 'apple-touch-icon.png') (Join-Path $fixture 'web') -Force
Copy-Item (Join-Path $assets 'icons/*') (Join-Path $fixture 'web/icons') -Force
if($pilot){
 $p=Join-Path $fixture 'web/entry.js'
 $s=[IO.File]::ReadAllText($p)
 if(!$s.Contains('http://localhost:8765')){throw 'Unexpected entry origin'}
 $s=$s.Replace('http://localhost:8765',$origin)
 if($EnableParallelSignaturePortalPreview -or $stableRelease){
  if(!$s.Contains('const parallelPortalEnabled = false;')){throw 'Portal marker absent'}
  $s=$s.Replace('const parallelPortalEnabled = false;','const parallelPortalEnabled = true;')
 }
 [IO.File]::WriteAllText($p,$s,$utf8)
 $p=Join-Path $fixture 'web/manifest.json'
 $manifest=[IO.File]::ReadAllText($p)|ConvertFrom-Json
 $displayName=if($config.compactCandidate -ceq 'Stable'){'Skolary'}else{'Skolary (Beta)'}
 $manifest.name=$displayName;$manifest.short_name=$displayName
 $manifest.description='Persönliche Schulorganisation. Anmeldung mit freigegebenem Schulkonto.'
 [IO.File]::WriteAllText($p,($manifest|ConvertTo-Json -Depth 10 -Compress),$utf8)
 $p=Join-Path $fixture 'web/index.html'
 $s=[IO.File]::ReadAllText($p)
 $s=[regex]::Replace($s,'<title>[^<]+</title>',('<title>'+$displayName+'</title>'))
 [IO.File]::WriteAllText($p,$s,$utf8)
}
if($RevisionPreflightOnly){
 foreach($name in @('entry.js','manifest.json')){
  $p=Join-Path $fixture "web/$name"
  $s=[IO.File]::ReadAllText($p).Replace('/private-preview/',$route).Replace('skolary-private-preview-v1','skolary-alpha10-preflight-v1')
  [IO.File]::WriteAllText($p,$s,$utf8)
 }
}
Copy-Item (Join-Path $repo 'pubspec.lock') (Join-Path $fixture 'pubspec.lock')
Copy-Item (Join-Path $authAssets 'package.json'),(Join-Path $authAssets 'package-lock.json'),(Join-Path $authAssets 'auth.mjs'),(Join-Path $authAssets 'appfolder-auth.mjs'),(Join-Path $authAssets 'redirect.mjs') $js
Import-Module (Join-Path $PSScriptRoot 'SkolaryDeploymentConfig.psm1') -Force
$deployment=Get-SkolaryDeploymentConfig -Root $repo -RequireConfigured
$client=$deployment.clientId
$tenant=$deployment.tenantId
if($AdmissionApiId -and $AdmissionApiId -cne $deployment.admissionApiId){throw 'Admission API differs from configured deployment'}
if(!$PilotCompileCheck -and !$HostedCompileCheck -and !$DeviceStaging -and !$releaseBuild){$revisionArgs+=@($deployment.dartDefines)}
foreach($id in @($client,$tenant)){if($id -notmatch '^[0-9a-fA-F-]{36}$'){throw 'Invalid registration identifier'}}
if($EnableOwnerRevisionOptIn){
 if($admin -notmatch '^[a-f0-9-]{36}$'){throw 'Owner ID must be canonical lowercase'}
 $sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$tenant|$admin")))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $revisionArgs+=@('--dart-define=SKOLARY_REVISION_ACCOUNT_PREVIEW=true','--dart-define=SKOLARY_REVISION_STORAGE_PREVIEW=true','--dart-define=SKOLARY_REVISION_WRITE_PREVIEW=true','--dart-define=SKOLARY_REVISION_OPT_IN=true',("--dart-define=SKOLARY_REVISION_APPROVED_SCOPE=school_$digest.sqlite"))
}
$admissionScope=if($config.admissionApiId){"api://$($config.admissionApiId)/Pilot.Access"}else{''}
[IO.File]::WriteAllText((Join-Path $js 'config.mjs'),("export const clientId = '$client'; export const tenantId = '$tenant'; export const admissionScope = '$admissionScope';"),$utf8)
$p=Join-Path $js 'auth.mjs'
$s=[IO.File]::ReadAllText($p)
if($pilot){
 if(!$s.Contains('http://localhost:8765')){throw 'Unexpected OAuth origin'}
 $s=$s.Replace('http://localhost:8765',$origin)
}
if($EnableParallelSignaturePortalPreview -or $stableRelease){
 if(!$s.Contains('const sharedSessionEnabled = false;')){throw 'Shared auth marker absent'}
 $s=$s.Replace('const sharedSessionEnabled = false;','const sharedSessionEnabled = true;')
}
if(!$s.Contains('bootstrap.src = "/flutter_bootstrap.js";')){throw 'Unexpected auth bridge'}
[IO.File]::WriteAllText($p,$s.Replace('bootstrap.src = "/flutter_bootstrap.js";',('bootstrap.src = "'+$route+'flutter_bootstrap.js";')),$utf8)
Push-Location $js
try{
 Run-Native '01_Npm_CI' $npm @('ci','--ignore-scripts','--no-audit','--no-fund')
 Run-Native '02_Bridge' $npm @('run','build')
}finally{Pop-Location}
Push-Location $fixture
try{
 Run-Native '03_Pub_Get' $flutter @('pub','get')
 $old=Lock-Versions (Join-Path $repo 'pubspec.lock');$new=Lock-Versions (Join-Path $fixture 'pubspec.lock')
 foreach($name in $old.Keys){if($new.ContainsKey($name) -and $new[$name] -ne $old[$name]){throw "Existing dependency changed: $name"}}
 Run-Native '04_SQLite_Worker' $dart @('run','sqflite_common_ffi_web:setup')
 Run-Native '05_Web_Build' $flutter (@('build','web','--release','--no-pub','--no-web-resources-cdn',('--base-href='+$route),'--dart-define=SKOLARY_BROWSER_AUTH_PROBE=true','--dart-define=SKOLARY_PRIVATE_WEB_PREVIEW=true','--dart-define=SKOLARY_WEB_SYNC_INSPECTION=true','--dart-define=SKOLARY_WEB_CLOUD_BACKUP=true','--dart-define=SKOLARY_WEB_MANUAL_SYNC_REVIEW=true','--dart-define=SKOLARY_WEB_AUTO_RECEIVE=true','--dart-define=SKOLARY_WEB_SILENT_RECEIVE=true',("--dart-define=JSTUDIOS_PUBLIC_KEY="+$key),("--dart-define=JSTUDIOS_ADMIN_OBJECT_ID="+$admin)) + $revisionArgs)
}finally{Pop-Location}
# A runtime environment-constructor exception in a production build is a release blocker.
$compiledJs=Join-Path $fixture 'build/web/main.dart.js'
if(!(Test-Path -LiteralPath $compiledJs -PathType Leaf)){throw 'Missing compiled web application'}
if([IO.File]::ReadAllText($compiledJs) -match '(?:bool|int|String)\.fromEnvironment can only be used as a const constructor'){throw 'Compiled web contains runtime environment-constructor failure'}
$web=Join-Path $out 'web'
New-Item -ItemType Directory -Path $web | Out-Null
$dist=Join-Path $web ($route.Trim('/'))
Copy-Item -LiteralPath (Join-Path $fixture 'build/web') -Destination $dist -Recurse
Run-Native '05b_IconAssets' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Verify-IconAssets.ps1'),'-WebDirectory',$dist)
Copy-Item (Join-Path $js 'assets/auth.js') $dist
Copy-Item (Join-Path $js 'assets/redirect.js') $web
New-Item -ItemType Directory -Path (Join-Path $web 'skolary-auth') | Out-Null
Copy-Item (Join-Path $authAssets 'redirect.html') (Join-Path $web 'skolary-auth/redirect.html')
New-Item -ItemType Directory -Path (Join-Path $web 'skolary-update') | Out-Null
Copy-Item (Join-Path $assets 'update-handoff.html') (Join-Path $web 'skolary-update/index.html')
Copy-Item (Join-Path $assets 'update-handoff.js') (Join-Path $web 'skolary-update/handoff.js')
Copy-Item (Join-Path $assets 'worker-version.js') (Join-Path $web 'skolary-update/worker-version.js')
Copy-Item (Join-Path $assets 'update-strings.js') (Join-Path $web 'skolary-update/update-strings.js')
$scopedUpdate=Join-Path $dist 'update'
New-Item -ItemType Directory -Path $scopedUpdate | Out-Null
Copy-Item (Join-Path $assets 'update-handoff.html') (Join-Path $scopedUpdate 'index.html')
Copy-Item (Join-Path $assets 'update-handoff.js') (Join-Path $scopedUpdate 'handoff.js')
Copy-Item (Join-Path $assets 'worker-version.js'),(Join-Path $assets 'update-strings.js') $scopedUpdate
# Do not install the generated Flutter service worker for real-account
# preview. Offline reauthentication is not validated. No cache of auth data.
$p=Join-Path $dist 'flutter_bootstrap.js'
$s=[IO.File]::ReadAllText($p)
$pattern='_flutter\.loader\.load\(\{\s*serviceWorkerSettings:\s*\{[^}]*\}\s*\}\);\s*$'
if($s -notmatch $pattern){throw 'Unexpected bootstrap footer'}
[IO.File]::WriteAllText($p,[regex]::Replace($s,$pattern,'_flutter.loader.load();'),$utf8)
$p=Join-Path $dist 'flutter_service_worker.js'
if(Test-Path $p){Remove-Item -LiteralPath $p}
Copy-Item (Join-Path $assets 'server.mjs') $out
Copy-Item (Join-Path $assets 'Skolary-Preview.cmd') $out
if($pilot){
 Run-Native '06_Static_Cache' $node @((Join-Path $assets 'prepare_private_cache.cjs'),$web)
 # Build evidence is not part of the deployable static asset directory.
 Move-Item -LiteralPath (Join-Path $web 'private-static-cache-evidence.json') -Destination (Join-Path $out 'private-static-cache-evidence.json')
 if($PilotOrigin){
  [IO.File]::WriteAllText((Join-Path $web '_headers'),@"
 /*
  Cache-Control: no-store
  X-Content-Type-Options: nosniff
  Referrer-Policy: no-referrer
  X-Robots-Tag: noindex, nofollow
  X-Frame-Options: SAMEORIGIN
"@.TrimStart(),$utf8)
  [IO.File]::WriteAllText((Join-Path $web '_redirects'),"/ /private-preview/ 302`n/signatures /private-preview/?view=signatures 302`n/signatures/ /private-preview/?view=signatures 302`n",$utf8)
 }
 [IO.File]::WriteAllText((Join-Path $out 'PilotTarget.json'),(@{
  correspondingSourceCommit=$CorrespondingSourceCommit;publicProfileCandidate=$config.publicProfileCandidate;profilePreview=$config.profilePreview;profileEvidenceSha256=$config.profileEvidenceSha256;analyticsConsentUi=$config.analyticsConsentUi;
  ownerProfileAppTest=[bool]$OwnerProfileAppTest;ownerProfileRoundtripSha256=if($OwnerProfileAppTest){(Get-FileHash -LiteralPath $OwnerProfileRoundtripEvidence).Hash.ToLowerInvariant()}else{$null};
  origin=$origin;redirectUri="$origin/skolary-auth/redirect.html";
  testOnly=[bool]($PilotCompileCheck -or $HostedCompileCheck -or $DeviceStaging);deviceStaging=[bool]$DeviceStaging;release=$config.packageVersion;candidate=$config.candidate;
  localOnly=($config.localOnly -and !$DeviceStaging -and !$releaseBuild);releaseBuild=$releaseBuild;releaseApprovalSha256=if($releaseApproval){$releaseApproval.sha256}else{$null};centralAuthority=$config.centralAuthority;adminEnabled=$config.adminEnabled;oobe=$config.oobe;legalGate=$config.legalGate;legalPin=$config.legalPin;signatureCloudPreview=$config.signatureCloudPreview;signatureV3Preview=$config.signatureV3Preview;signatureHdWrite=$config.signatureHdWrite;admissionApiId=$config.admissionApiId;directoryAdmission=$config.directoryAdmission;
  cloudUploads=[bool]($EnableOwnerRevisionOptIn -or $EnableSchoolWriterCompilePreview -or $stableRelease);ownerRevisionOptIn=[bool]$EnableOwnerRevisionOptIn;
  stableWebRelease=[bool]$stableRelease;
  schoolWriterCompilePreview=[bool]$EnableSchoolWriterCompilePreview;
  revisionCutover=$false;webUntis=$false;deployed=$false;parallelSignaturePortalPreview=[bool]$EnableParallelSignaturePortalPreview
 }|ConvertTo-Json),$utf8)
 if($releaseBuild){
  Import-Module (Join-Path $PSScriptRoot 'SkolaryInstallerLegal.psm1') -Force
  $docs=Read-SkolaryInstallerLegalBundle -Path (Join-Path $repo 'assets/legal/release_bundle.json') -ExpectedSha256 $config.legalPin
  foreach($kind in @('terms','privacy')){
   $doc=$docs.$kind
   $title=if($kind -eq 'terms'){'Skolary - Nutzungsbedingungen'}else{'Skolary - Datenschutz'}
   $page=Join-Path $web "legal/$kind"
   New-Item -ItemType Directory -Force $page|Out-Null
   $body=[Net.WebUtility]::HtmlEncode($doc.text)
   $html='<!doctype html><html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>'+$title+'</title><style>body{background:#000;color:#eee;font:16px/1.6 system-ui,sans-serif;max-width:76ch;margin:2rem auto;padding:0 1.2rem}pre{white-space:pre-wrap;font:inherit;overflow-wrap:anywhere}a{color:#aab8ff}</style><a href="/private-preview/">Skolary</a><pre>'+$body+'</pre></html>'
   [IO.File]::WriteAllText((Join-Path $page 'index.html'),$html,$utf8)
  }
  $legalDir=Join-Path $web 'legal'
  Copy-Item (Join-Path $repo 'COPYING'),(Join-Path $repo 'NOTICE.md'),(Join-Path $repo 'TRADEMARKS.md') $legalDir
 }
 # Hash the exact deployable tree separately from build evidence.
 $hashes=@(Get-ChildItem $web -Recurse -File | Sort-Object FullName | ForEach-Object {
  '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.FullName.Substring($web.Length+1).Replace('\','/')
 })
 [IO.File]::WriteAllLines((Join-Path $out 'WebSHA256SUMS.txt'),[string[]]$hashes,$utf8)
}
if((git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Source changed during build'}
$mode=if($OwnerProfileAppTest){'private loopback owner profile app acceptance; no deployment or school writes'}elseif($stableRelease){'hosted stable candidate, reviewed source and legal pin, bidirectional sync and parallel portal, not deployed'}elseif($releaseBuild){'hosted public beta candidate, reviewed source and legal pin, receive-only, not deployed'}elseif($DeviceStaging){'Public Beta device staging disabled'}elseif($HostedCompileCheck){'Public Beta hosted-origin compile fixture, local-only and not deployable'}elseif($PilotCompileCheck){'Public Beta local-only pilot compile check, no deployment'}elseif($EnableOwnerRevisionOptIn){'hosted pilot candidate, owner opt-in only, not deployed'}elseif($PilotOrigin){'hosted pilot candidate, receive-only, not deployed'}elseif($RevisionCompileCheck){'synthetic revision compile check, no real account allowed'}elseif($RevisionPreflightOnly){'explicit account-bound GET-only preflight, not deployed'}elseif($ConfirmRevisionPreview){'explicit account-bound revision preview, not deployed'}else{'legacy private preview'}
[IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"Commit: $head | $mode | build only; no app or cloud activation",$utf8)
Write-Host "PRIVATE_WEB_BUILD_OK | $out"
