[CmdletBinding()]
param(
 [switch]$ConfirmLocalBuild,
 [string]$PreviousApk,
 [switch]$InspectionOnly,
 [switch]$TesterCandidate,
 [switch]$EnableOwnerRevisionOptIn,
 [switch]$SplitPerAbi,
 [switch]$EnableSignatureCloudPreview,
 [switch]$EnableVerifiedSignatureV3Preview,
 [switch]$EnableSignatureHdWrite,
 [string]$AdmissionApiId,
 [switch]$EnableDirectoryAdmission,
 [switch]$EnableOta,
 [switch]$EnableAndroidInstallHandoff,
 [string]$OtaChannel,
 [string]$ApprovedLegalBundleSha256,
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios')
)
$ErrorActionPreference='Stop'
if($EnableSignatureHdWrite -and (!$InspectionOnly -or $EnableOta)){throw 'HD signature writes are limited to non-OTA inspection builds until reader rollout is accepted'}
# v1.0.4 b84 is exclusively a PWA maintenance release.
# Use the frozen b83 source for an already-approved native reproduction.
if([IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'pubspec.yaml')) -match '(?m)^version:\s*1\.0\.5\+94\s*$'){throw 'v1.0.5 b94 is a PWA-only maintenance release'}
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
if(!$ConfirmLocalBuild){throw 'Explicit local candidate build required. No installation or distribution.'}
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -or @(git -C $repo status --porcelain).Count){throw 'Clean committed source required'}
& (Join-Path $PSScriptRoot 'Verify-IconAssets.ps1')
$key=(Get-Content (Join-Path $repo 'scripts/skolary-invitation-public-key.txt') -Raw).Trim()
$admin=if($TesterCandidate){''}else{(Get-Content (Join-Path $repo 'config/jstudios_admin_oid.txt') -Raw).Trim()}
if($key -notmatch '^[A-Za-z0-9_-]{43}$' -or (!$TesterCandidate -and $admin -notmatch '^[0-9a-fA-F-]{36}$')){throw 'Invalid public verification configuration'}
Import-Module (Join-Path $PSScriptRoot 'SkolaryCandidateConfig.psm1') -Force
if($EnableAndroidInstallHandoff -and (!$EnableOta -or (!$TesterCandidate -and $OtaChannel -cne 'owner') -or $InspectionOnly)){throw 'Android handoff requires non-inspection tester or separate owner OTA'}
if($TesterCandidate -and $InspectionOnly){throw 'Tester staging cannot use inspection mode'}
$expectedPin=(Get-Content (Join-Path $repo 'scripts/skolary-legal-bundle.sha256') -Raw).Trim()
if(!$ApprovedLegalBundleSha256){$ApprovedLegalBundleSha256=$expectedPin}
if($ApprovedLegalBundleSha256 -cne $expectedPin){throw 'Wrong candidate legal pin'}
$config=Get-SkolaryCandidateConfig -Root $repo -ApprovedLegalBundleSha256 $ApprovedLegalBundleSha256 -TesterCandidate:$TesterCandidate -RequireCentralAuthority -EnableSignatureCloudPreview:$EnableSignatureCloudPreview -EnableVerifiedSignatureV3Preview:$EnableVerifiedSignatureV3Preview -EnableSignatureHdWrite:$EnableSignatureHdWrite -AdmissionApiId $AdmissionApiId -EnableDirectoryAdmission:$EnableDirectoryAdmission -EnableOta:$EnableOta -OtaChannel $OtaChannel -EnableAndroidInstallHandoff:$EnableAndroidInstallHandoff
if($EnableOwnerRevisionOptIn){throw 'Public Beta staging is local-only; revision opt-in not authorized'}
$out=Join-Path $OutputRoot ('AndroidPilot'+$config.compactCandidate+'_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out | Out-Null
Write-Host "ANDROID_PILOT_OUTPUT=$out"
$flutter=(Get-Command flutter -ErrorAction Stop).Source
$lock=(Get-FileHash (Join-Path $repo 'pubspec.lock') -Algorithm SHA256).Hash
$args=@('build','apk','--release','--no-pub','--target-platform=android-arm64',("--dart-define=JSTUDIOS_PUBLIC_KEY="+$key))
if(!$TesterCandidate){$args+=("--dart-define=JSTUDIOS_ADMIN_OBJECT_ID="+$admin)}
$args+=@($config.dartDefines)
$revisionArgs=@()
Import-Module (Join-Path $PSScriptRoot 'SkolaryDeploymentConfig.psm1') -Force
$deployment=Get-SkolaryDeploymentConfig -Root $repo -RequireConfigured
$tenant=$deployment.tenantId
if($AdmissionApiId -and $AdmissionApiId -cne $deployment.admissionApiId){throw 'Admission API differs from configured deployment'}
if($tenant -notmatch '^[a-f0-9-]{36}$'){throw 'Invalid registration identifier'}
if($EnableOwnerRevisionOptIn){
 if($admin -notmatch '^[a-f0-9-]{36}$'){throw 'Owner ID must be canonical lowercase'}
 $sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$tenant|$admin")))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $revisionArgs+=@('--dart-define=SKOLARY_REVISION_ACCOUNT_PREVIEW=true','--dart-define=SKOLARY_REVISION_STORAGE_PREVIEW=true','--dart-define=SKOLARY_REVISION_WRITE_PREVIEW=true','--dart-define=SKOLARY_REVISION_OPT_IN=true',("--dart-define=SKOLARY_REVISION_APPROVED_SCOPE=school_$digest.sqlite"))
}
if($EnableOwnerRevisionOptIn){$args+=($revisionArgs+@('--dart-define=SKOLARY_REVISION_NATIVE_PREVIEW=true'))}
if($InspectionOnly){$args+='--dart-define=SKOLARY_NATIVE_PILOT_INSPECTION=true'}
if($SplitPerAbi){$args+='--split-per-abi'}
Push-Location $repo
try{
 $saved=$ErrorActionPreference
 try{$ErrorActionPreference='Continue'; & $flutter @args 2>&1 | Out-File "$out\Build.txt" -Encoding utf8;$exit=$LASTEXITCODE}
 finally{$ErrorActionPreference=$saved}
 if($exit -ne 0){Get-Content "$out\Build.txt" -Tail 35;throw 'Android compile failed'}
 $filename=if($SplitPerAbi){'app-arm64-v8a-release.apk'}else{'app-release.apk'}
 $source=Join-Path $repo "build\app\outputs\flutter-apk\$filename"
 if(!(Test-Path -LiteralPath $source -PathType Leaf)){throw 'Expected APK absent'}
 if((git rev-parse HEAD).Trim() -ne $head -or @(git status --porcelain).Count -or
    (Get-FileHash pubspec.lock -Algorithm SHA256).Hash -ne $lock){throw 'Source changed during build'}
  $mode=if($InspectionOnly){'inspection'}elseif($TesterCandidate){'tester_staged'}else{'local_candidate'}
 $apk=Join-Path $out ("Skolary_"+$config.name+"_b"+$config.build+"_ARM64_"+$mode+".apk")
 Copy-Item -LiteralPath $source -Destination $apk
 & (Join-Path $PSScriptRoot 'Verify-PackedAndroidIcons.ps1') -Apk $apk
 $nativeExpected=if($config.androidInstallHandoff){'Enabled'}else{'Disabled'}
 & (Join-Path $PSScriptRoot 'Verify-AndroidOtaHandoff.ps1') -Apk $apk -Expected $nativeExpected
 $arguments=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Inspect-AndroidPilotUpdate.ps1'),'-CandidateApk',$apk)
 $expectedLabel=if($TesterCandidate -and $config.compactCandidate -cne 'Stable'){'Skolary (Beta)'}else{'Skolary'}
 $arguments+=@('-ExpectedLabel',$expectedLabel,'-ExpectedVersion',$config.name)
 if($PreviousApk){$arguments+=@('-PreviousApk',(Resolve-Path -LiteralPath $PreviousApk).Path)}
 & powershell.exe @arguments | Tee-Object -FilePath "$out\APKInspection.json"
 $inspectExit=$LASTEXITCODE
 if($inspectExit -notin @(0,2)){throw 'APK verification failed'}
 $record=Get-Content "$out\APKInspection.json" -Raw|ConvertFrom-Json
 if($record.candidate.versionName -cne $config.name -or $record.candidate.versionCode -ne [long]$config.build){throw 'Unexpected candidate APK version'}
 [IO.File]::WriteAllText((Join-Path $out 'CandidateConfig.json'),($config|Select-Object name,build,candidate,packageVersion,localOnly,testerCandidate,developerBadge,adminEnabled,centralAuthority,oobe,legalGate,legalPin,signatureCloudPreview,signatureV3Preview,signatureHdWrite,admissionApiId,directoryAdmission,otaEnabled,androidInstallHandoff,otaTrust|ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"Commit: $head | $($record.status) | build mode=$mode; local only; legalGate=$($config.legalGate); not installed or approved for distribution",[Text.UTF8Encoding]::new($false))
 Write-Host "ANDROID_PILOT_BUILD_OK | $($record.status) | $out"
 if($inspectExit -eq 2){exit 2}
}finally{Pop-Location}
