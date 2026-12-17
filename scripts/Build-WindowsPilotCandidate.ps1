[CmdletBinding()]
param(
 [switch]$ConfirmLocalBuild,
 [switch]$PublicProfileCandidate,
 [switch]$EnableOwnerAnalyticsPanel,
 [switch]$EnableAnalyticsConsentUi,
 [string]$ProfilePreviewEvidence,
 [switch]$InspectionOnly,
 [switch]$TesterCandidate,
 [switch]$EnableSignatureCloudPreview,
 [switch]$EnableVerifiedSignatureV3Preview,
 [switch]$EnableSignatureHdWrite,
 [string]$AdmissionApiId,
 [switch]$EnableDirectoryAdmission,
 [switch]$EnableOta,
 [switch]$EnableWindowsInstallHandoff,
 [string]$OtaChannel,
 [string]$ApprovedLegalBundleSha256,
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios')
)
$ErrorActionPreference='Stop'
if($PublicProfileCandidate -and (!$ConfirmLocalBuild -or !$TesterCandidate -or $InspectionOnly -or !$EnableOta -or $OtaChannel -cne 'stable' -or !$EnableWindowsInstallHandoff)){throw 'Public profile release candidate requires explicit local stable native handoff'}
if($EnableAnalyticsConsentUi -and (!$ConfirmLocalBuild -or $InspectionOnly -or !$EnableDirectoryAdmission -or !$ProfilePreviewEvidence)){throw 'Analytics choice requires a non-inspection gated candidate'}
if($EnableOwnerAnalyticsPanel -and (!$ConfirmLocalBuild -or $TesterCandidate -or $InspectionOnly -or !$EnableDirectoryAdmission -or !$AdmissionApiId)){throw 'Owner analytics panel requires private native owner candidate'}
if($ProfilePreviewEvidence -and (!$ConfirmLocalBuild -or !$TesterCandidate -or $InspectionOnly -or ($EnableOta -and !$PublicProfileCandidate) -or !$EnableDirectoryAdmission -or !$AdmissionApiId)){throw 'Profile preview requires local ordinary-account native candidate; no inspection or OTA'}
if($EnableSignatureHdWrite -and (!$InspectionOnly -or $EnableOta)){throw 'HD signature writes are limited to non-OTA inspection builds until reader rollout is accepted'}
# v1.0.4 b84 is exclusively a PWA maintenance release.
# Use the frozen b83 source for an already-approved native reproduction.
if([IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'pubspec.yaml')) -match '(?m)^version:\s*1\.0\.4\+84\s*$'){throw 'v1.0.4 b84 is a PWA-only maintenance release'}
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
if(!$ConfirmLocalBuild){throw 'Explicit local candidate build required; no installation'}
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -or @(git -C $repo status --porcelain).Count){throw 'Clean committed source required'}
Import-Module (Join-Path $PSScriptRoot 'SkolaryCandidateConfig.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SkolaryDeploymentConfig.psm1') -Force
$deployment=Get-SkolaryDeploymentConfig -Root $repo -RequireConfigured
if($AdmissionApiId -and $AdmissionApiId -cne $deployment.admissionApiId){throw 'Admission API differs from configured deployment'}
$config=Get-SkolaryCandidateConfig -Root $repo -ApprovedLegalBundleSha256 $ApprovedLegalBundleSha256 -TesterCandidate:$TesterCandidate -RequireCentralAuthority -EnableSignatureCloudPreview:$EnableSignatureCloudPreview -EnableVerifiedSignatureV3Preview:$EnableVerifiedSignatureV3Preview -EnableSignatureHdWrite:$EnableSignatureHdWrite -EnableOwnerAnalyticsPanel:$EnableOwnerAnalyticsPanel -EnableAnalyticsConsentUi:$EnableAnalyticsConsentUi -PublicProfileCandidate:$PublicProfileCandidate -ProfilePreviewEvidence $ProfilePreviewEvidence -AdmissionApiId $AdmissionApiId -EnableDirectoryAdmission:$EnableDirectoryAdmission -EnableOta:$EnableOta -OtaChannel $OtaChannel -EnableWindowsInstallHandoff:$EnableWindowsInstallHandoff
if($EnableWindowsInstallHandoff -and $InspectionOnly){throw 'Windows handoff not allowed in inspection builds'}
if($EnableOta -and !$config.otaTrust.windowsPublisherSha256 -and
   $config.dartDefines -notcontains '--dart-define=SKOLARY_OTA_WINDOWS_MANIFEST_TRUST=true'){throw 'Windows OTA requires an explicit publisher or manifest-trust handoff'}
& (Join-Path $PSScriptRoot 'Verify-IconAssets.ps1')
$key=(Get-Content (Join-Path $repo 'scripts/skolary-invitation-public-key.txt') -Raw).Trim()
$admin=if($TesterCandidate){''}else{(Get-Content (Join-Path $repo 'config/jstudios_admin_oid.txt') -Raw).Trim()}
if($key -notmatch '^[A-Za-z0-9_-]{43}$' -or (!$TesterCandidate -and $admin -notmatch '^[0-9a-fA-F-]{36}$')){throw 'Invalid public verification configuration'}
$out=Join-Path $OutputRoot ('WindowsPilot'+$config.compactCandidate+'_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out|Out-Null
Write-Host "WINDOWS_PILOT_OUTPUT=$out"
$utf8=[Text.UTF8Encoding]::new($false)
$flutter=(Get-Command flutter -ErrorAction Stop).Source
$lock=(Get-FileHash (Join-Path $repo 'pubspec.lock') -Algorithm SHA256).Hash
$args=@('build','windows','--release','--no-pub',("--dart-define=JSTUDIOS_PUBLIC_KEY="+$key))+@($config.dartDefines)
if(!$TesterCandidate){$args+=("--dart-define=JSTUDIOS_ADMIN_OBJECT_ID="+$admin)}
if($TesterCandidate -and $InspectionOnly){throw 'Tester staging cannot use inspection mode'}
if($InspectionOnly){$args+='--dart-define=SKOLARY_NATIVE_PILOT_INSPECTION=true'}
Push-Location $repo
try{
 $saved=$ErrorActionPreference
 try{$ErrorActionPreference='Continue';& $flutter @args 2>&1|Out-File "$out/Build.txt" -Encoding UTF8;$exit=$LASTEXITCODE}
 finally{$ErrorActionPreference=$saved}
 if($exit -ne 0){Get-Content "$out/Build.txt" -Tail 35;throw 'Windows compile failed'}
 if((git rev-parse HEAD).Trim() -ne $head -or @(git status --porcelain).Count -or
    (Get-FileHash pubspec.lock -Algorithm SHA256).Hash -ne $lock){throw 'Source changed during build'}
 $source=Join-Path $repo 'build/windows/x64/runner/Release'
 $exe=Join-Path $source 'schul_manager_2.exe'
 if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Windows executable absent'}
 $vi=(Get-Item -LiteralPath $exe).VersionInfo
 $actual="$($vi.FileMajorPart).$($vi.FileMinorPart).$($vi.FileBuildPart)+$($vi.FilePrivatePart)"
 if($actual -cne $config.packageVersion){throw "Unexpected executable version: $actual"}
 $entries=@(Get-ChildItem -LiteralPath $source -Force -Recurse)
 if(@($entries|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count){throw 'Linked output files not allowed'}
 Import-Module (Join-Path $PSScriptRoot 'SkolaryWindowsNativeAssets.psm1') -Force
 Assert-SkolaryWindowsNativeAssets -Root $source
 $selected=New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
 foreach($entry in $entries){
  $rel=$entry.FullName.Substring($source.Length+1).Replace('\','/')
  # Old toolchains may leave a build-only mapping with absolute developer
  # paths in the output root. It is not the packaged runtime manifest.
  if(!$entry.PSIsContainer -and $rel -ceq 'native_assets.json'){continue}
  # Only the Flutter Windows runtime bundle, never arbitrary local data.
  if($entry.PSIsContainer){
   if($rel -ne 'data' -and !$rel.StartsWith('data/flutter_assets')){throw "Unexpected output folder: $rel"}
  }elseif($rel.Contains('/')){
   if($rel -notin @('data/app.so','data/icudtl.dat') -and !$rel.StartsWith('data/flutter_assets/')){throw "Unexpected output file: $rel"}
  }elseif($rel -ne 'schul_manager_2.exe' -and $rel -notmatch '^[A-Za-z0-9_.-]+\.dll$'){throw "Unexpected output file: $rel"}
  if(!$entry.PSIsContainer -and $rel -match '\.(db|sqlite|sqlite3|key|pem|pfx|p12|log|env|bak)$'){throw "Sensitive file type not allowed: $rel"}
  if(!$entry.PSIsContainer){$selected.Add($entry)}
 }
 $dist=Join-Path $out 'Skolary'
 New-Item -ItemType Directory -Path $dist|Out-Null
 foreach($entry in $selected){
  $relative=$entry.FullName.Substring($source.Length+1)
  $target=Join-Path $dist $relative
  $null=New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force
  Copy-Item -LiteralPath $entry.FullName -Destination $target
 }
 Assert-SkolaryWindowsNativeAssets -Root $dist
 $files=@(Get-ChildItem -LiteralPath $dist -Recurse -File)
 $hashes=@($files|Sort-Object FullName|ForEach-Object{
  '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.FullName.Substring($dist.Length+1).Replace('\','/')
 })
 [IO.File]::WriteAllLines((Join-Path $out 'WindowsSHA256SUMS.txt'),[string[]]$hashes,$utf8)
 $meta=$config|Select-Object name,build,candidate,packageVersion,localOnly,testerCandidate,developerBadge,adminEnabled,centralAuthority,oobe,legalGate,legalPin,publicProfileCandidate,profilePreview,profileEvidenceSha256,ownerAnalyticsPanel,analyticsConsentUi,signatureCloudPreview,signatureV3Preview,signatureHdWrite,admissionApiId,directoryAdmission,otaEnabled,windowsInstallHandoff,otaTrust
 $meta|Add-Member -NotePropertyName inspectionOnly -NotePropertyValue ([bool]$InspectionOnly)
 $meta|Add-Member -NotePropertyName files -NotePropertyValue $files.Count
 $meta|Add-Member -NotePropertyName executableSha256 -NotePropertyValue (Get-FileHash (Join-Path $dist 'schul_manager_2.exe')).Hash.ToLowerInvariant()
 [IO.File]::WriteAllText((Join-Path $out 'CandidateConfig.json'),($meta|ConvertTo-Json -Depth 5),$utf8)
 [IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"Commit: $head | local Windows candidate, no installation or distribution | legalGate=$($config.legalGate)",$utf8)
 Write-Host "WINDOWS_PILOT_BUILD_OK | $actual | $($files.Count) files | $out"
}finally{Pop-Location}
