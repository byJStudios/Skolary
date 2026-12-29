Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'SkolaryDeploymentConfig.psm1') -Force
function Get-SkolaryCandidateConfig {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Root,[string]$ApprovedLegalBundleSha256,[switch]$TesterCandidate,[switch]$WebCandidate,[switch]$RequireCentralAuthority,[switch]$EnableSignatureCloudPreview,[switch]$EnableVerifiedSignatureV3Preview,[switch]$EnableSignatureHdWrite,[string]$AdmissionApiId,[switch]$EnableDirectoryAdmission,[switch]$EnableOta,[string]$OtaChannel,[switch]$EnableAndroidInstallHandoff,[switch]$EnableWindowsInstallHandoff,[string]$ProfilePreviewEvidence,[switch]$OwnerProfileOta,[switch]$EnableOwnerAnalyticsPanel,[switch]$EnableAnalyticsConsentUi,[switch]$PublicProfileCandidate)
 $deployment=Get-SkolaryDeploymentConfig -Root $Root
 $source=[IO.File]::ReadAllText((Join-Path $Root 'lib/core/app_version.dart'))
 $yaml=[IO.File]::ReadAllText((Join-Path $Root 'pubspec.yaml'))
 function Read-Constant([string]$Name,[string]$Pattern) {
  $m=[regex]::Matches($source,("(?m)^  static const "+$Name+" = '("+$Pattern+")';\s*$"))
  if($m.Count -ne 1){throw "Missing or ambiguous release constant: $Name"}
  return $m[0].Groups[1].Value
 }
 $name=Read-Constant 'name' '[0-9]+\.[0-9]+\.[0-9]+'
 $build=Read-Constant 'build' '[1-9][0-9]*'
 $candidate=Read-Constant 'candidate' 'Stable|Beta'
 $short=Read-Constant 'compactCandidate' 'Stable|Beta'
 $package="$name+$build"
 $m=[regex]::Matches($yaml,'(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)\s*$')
 if($m.Count -ne 1 -or $m[0].Groups[1].Value -cne $package -or $candidate -cne $short){
  throw 'Inconsistent release metadata'
 }
 # Current engineering candidate is local-only. Historical releases
 # remain frozen in their source commits. No hosted approval by inference.
 $profileLane=($package -cin @('1.1.0+96','1.1.1+97','1.1.1+98','1.1.1+99','1.1.1+100','1.1.1+101','1.1.1+102','1.1.1+103','1.1.1+104','1.1.1+105','1.1.1+106','1.1.1+107') -and $short -ceq 'Stable')
 $publicProfile=$PublicProfileCandidate -and $profileLane -and ([bool]$TesterCandidate -xor [bool]$WebCandidate) -and !$OwnerProfileOta -and $ProfilePreviewEvidence -and $EnableAnalyticsConsentUi -and $EnableDirectoryAdmission -and $AdmissionApiId -and $EnableVerifiedSignatureV3Preview -and $EnableSignatureCloudPreview -and !$EnableSignatureHdWrite -and (!$EnableOta -or ($TesterCandidate -and $OtaChannel -ceq 'stable' -and ([bool]$EnableAndroidInstallHandoff -xor [bool]$EnableWindowsInstallHandoff)))
 if($PublicProfileCandidate -and !$publicProfile){throw 'Explicit complete v1.1.0 ordinary-account release candidate configuration required'}
 if(!$profileLane -and ($package -cne '1.0.4+84' -or $short -cne 'Stable')){throw 'Unknown local candidate policy'}
 $privateProfileOta=$OwnerProfileOta -and $profileLane -and $EnableOta -and $OtaChannel -ceq 'owner' -and !$TesterCandidate -and !$WebCandidate -and $EnableAndroidInstallHandoff -and !$EnableWindowsInstallHandoff -and $ProfilePreviewEvidence
 if($OwnerProfileOta -and !$privateProfileOta){throw 'Explicit private Android Owner profile test only'}
 if($profileLane -and $EnableOta -and !$privateProfileOta -and !$publicProfile){throw 'v1.1.0 development lane is local-only; OTA is not authorized'}
 if($ProfilePreviewEvidence -and !$profileLane){throw 'Profile preview requires v1.1.0 local development lane'}
 $bundle=Join-Path $Root 'assets/legal/release_bundle.json'
 $pinFile=Join-Path $Root 'scripts/skolary-legal-bundle.sha256'
 if(Test-Path -LiteralPath $pinFile){
  $recordedPin=(Get-Content $pinFile -Raw).Trim()
  if(!$ApprovedLegalBundleSha256){$ApprovedLegalBundleSha256=$recordedPin}
  if($ApprovedLegalBundleSha256 -cne $recordedPin){throw 'Candidate legal pin differs from tracked pin'}
 }
 $legal=$false
 $badge=if($TesterCandidate -or $WebCandidate){'false'}else{'true'}
 $testerFlag=if($TesterCandidate -or $WebCandidate){'true'}else{'false'}
 $defines=@('--dart-define=SKOLARY_OOBE_ENABLED=true','--dart-define=SKOLARY_STABLE_BRANDING=true',"--dart-define=SKOLARY_DEVELOPER_BADGE=$badge","--dart-define=SKOLARY_TESTER_BUILD=$testerFlag")
 $defines+=@($deployment.dartDefines)
 # Public Beta staging builds use a tracked, non-secret authority pin. Fail closed
 # if a caller requires it and the reviewed configuration is missing.
 $central=$false
 $centralFile=Join-Path $Root 'scripts/skolary-central-authority.json'
 if(Test-Path -LiteralPath $centralFile){
  $authority=Get-Content -LiteralPath $centralFile -Raw|ConvertFrom-Json
  $ownerPin=(Get-Content -LiteralPath (Join-Path $Root 'scripts/skolary-invitation-public-key.txt') -Raw).Trim()
  if($authority.schema -ne 1 -or $authority.publicKey -notmatch '^[A-Za-z0-9_-]{43}$' -or
     $authority.publicKey -ceq $ownerPin -or $authority.jurisdiction -cne 'eu' -or
     $authority.endpoint -cne 'https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/admin/execute'){
   throw 'Invalid or unexpected central authority configuration'
  }
  $pinPattern='^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$'
  $additional=@()
  if($authority.PSObject.Properties['additionalPublicKeys']){
   if($authority.additionalPublicKeys -isnot [array]){throw 'Authority keyring must be an array'}
   $additional=@($authority.additionalPublicKeys)
  }
  $unique=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $null=$unique.Add($ownerPin)
  if($authority.publicKey -cnotmatch $pinPattern -or !$unique.Add($authority.publicKey) -or $additional.Count -gt 3){throw 'Invalid authority keyring'}
  foreach($entry in $additional){
   if($entry -isnot [string] -or $entry -cnotmatch $pinPattern -or !$unique.Add($entry)){throw 'Invalid authority keyring'}
  }
  $central=$true
  $defines+=@('--dart-define=SKOLARY_CENTRAL_AUTHORITY_ENABLED=true',("--dart-define=SKOLARY_CENTRAL_AUTHORITY_PUBLIC_KEY="+$authority.publicKey),("--dart-define=SKOLARY_CENTRAL_AUTHORITY_ADDITIONAL_PUBLIC_KEYS="+($additional -join ',')),("--dart-define=SKOLARY_CENTRAL_AUTHORITY_ENDPOINT="+$authority.endpoint))
 }elseif($RequireCentralAuthority){throw 'Public Beta staging requires the central authority configuration'}
 if($ApprovedLegalBundleSha256){
  Import-Module (Join-Path $PSScriptRoot 'SkolaryInstallerLegal.psm1') -Force
  $documents=Read-SkolaryInstallerLegalBundle -Path $bundle -ExpectedSha256 $ApprovedLegalBundleSha256
  if($documents.terms.version -match 'fixture|draft|unapproved|synthetic' -or
     $documents.privacy.version -match 'fixture|draft|unapproved|synthetic'){
   throw 'Unapproved or fixture legal version is not a candidate release bundle'
  }
  $legal=$true
  $defines+=@('--dart-define=SKOLARY_LEGAL_GATE_REQUIRED=true',"--dart-define=SKOLARY_LEGAL_BUNDLE_SHA256=$ApprovedLegalBundleSha256")
 }else{
  if(Test-Path -LiteralPath $bundle){throw 'Legal bundle exists but no explicitly reviewed pin supplied'}
  $defines+='--dart-define=SKOLARY_LEGAL_GATE_REQUIRED=false'
 }
 if($EnableSignatureCloudPreview -and (!$central -or !$legal)){throw 'Signature cloud preview requires pinned authority and legal bundle'}
 if($EnableVerifiedSignatureV3Preview -and (!$EnableSignatureCloudPreview -or !$central -or !$legal)){throw 'Verified V3 preview requires signature cloud, pinned authority and legal bundle'}
 if($EnableSignatureHdWrite -and !$EnableVerifiedSignatureV3Preview){throw 'HD signature write requires verified V3 preview'}
 if($AdmissionApiId -and (!$central -or !$legal -or $AdmissionApiId -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -or $AdmissionApiId -eq $deployment.clientId)){throw 'Admission requires separately registered API and pinned legal/authority configuration'}
 if($AdmissionApiId){$defines+="--dart-define=SKOLARY_ADMISSION_API_ID=$AdmissionApiId"}
 if($EnableDirectoryAdmission -and !$AdmissionApiId){throw 'Directory admission requires the dedicated API configuration'}
 $directoryFlag=if($EnableDirectoryAdmission){'true'}else{'false'}
 $defines+="--dart-define=SKOLARY_ADMISSION_DIRECTORY_ENABLED=$directoryFlag"
 $profilePreview=$false
 $profileEvidenceSha256=$null
 if($ProfilePreviewEvidence){
  if(!$central -or !$legal -or !$EnableDirectoryAdmission -or !$AdmissionApiId -or ((!$TesterCandidate -and !$WebCandidate) -and !$privateProfileOta) -or ($EnableOta -and !$privateProfileOta -and !$publicProfile)){throw 'Profile preview requires local ordinary-account admission and pinned legal/authority configuration'}
  $e=Get-Content -LiteralPath $ProfilePreviewEvidence -Raw|ConvertFrom-Json
  if($e.status -cne 'OWNER_REPORTED_LIVE_PROFILE_CAS_PASS' -or $e.source -cne '4a893145d8ab15db66cb27a28da5ac7c4e368e91' -or $e.staleRejected -isnot [bool] -or !$e.staleRejected -or $e.raceRejected -isnot [bool] -or !$e.raceRejected -or $e.cleaned -isnot [bool] -or !$e.cleaned -or $e.productionProfileChanged -isnot [bool] -or $e.productionProfileChanged -or $e.manifestSha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'Exact successful profile CAS diagnostic evidence required'}
  $profilePreview=$true
  $profileEvidenceSha256=(Get-FileHash -LiteralPath $ProfilePreviewEvidence -Algorithm SHA256).Hash.ToLowerInvariant()
  $defines+=@('--dart-define=SKOLARY_PROFILE_SYNC_ENABLED=true','--dart-define=SKOLARY_PROFILE_GRAPH_CAS_VERIFIED=true')
 }
 if($privateProfileOta){$defines+='--dart-define=SKOLARY_PROFILE_OWNER_ONLY=true'}
 if($EnableOwnerAnalyticsPanel -and (!$profileLane -or $TesterCandidate -or $WebCandidate -or !$central -or !$legal -or !$EnableDirectoryAdmission -or !$AdmissionApiId -or ($EnableOta -and !$privateProfileOta))){throw 'Owner analytics panel requires private native owner candidate'}
 if($EnableOwnerAnalyticsPanel -and $OwnerProfileOta){$defines+='--dart-define=SKOLARY_OWNER_ACTIVITY_V4=true';$defines+='--dart-define=SKOLARY_OWNER_ARCHIVE_API=true'}
 $defines+=("--dart-define=SKOLARY_OWNER_ANALYTICS_PANEL="+$(if($EnableOwnerAnalyticsPanel){'true'}else{'false'}))
 if($EnableAnalyticsConsentUi -and (!$profileLane -or !$central -or !$legal -or !$EnableDirectoryAdmission -or !$AdmissionApiId -or !$ProfilePreviewEvidence)){throw 'Analytics choice requires a gated v1.1.0 candidate'}
 if($EnableAnalyticsConsentUi -and $package -cin @('1.1.1+104','1.1.1+105','1.1.1+106','1.1.1+107')){$defines+='--dart-define=SKOLARY_DEVICE_DIAGNOSTICS=true'}
 $defines+=("--dart-define=SKOLARY_ANALYTICS_CONSENT_UI="+$(if($EnableAnalyticsConsentUi){'true'}else{'false'}))
 $signatureFlag=if($EnableSignatureCloudPreview){'true'}else{'false'}
 $defines+="--dart-define=SKOLARY_SIGNATURE_CLOUD_ENABLED=$signatureFlag"
 $v3Flag=if($EnableVerifiedSignatureV3Preview){'true'}else{'false'}
 $defines+=@("--dart-define=SKOLARY_SIGNATURE_V3_ENABLED=$v3Flag","--dart-define=SKOLARY_SIGNATURE_V3_GRAPH_CAS_VERIFIED=$v3Flag")
 $defines+=("--dart-define=SKOLARY_SIGNATURE_HD_WRITE="+$(if($EnableSignatureHdWrite){'true'}else{'false'}))
 $ownerOta=$EnableOta -and $OtaChannel -ceq 'owner'
 if($EnableAndroidInstallHandoff -and (!$EnableOta -or (!$TesterCandidate -and !$ownerOta) -or $WebCandidate)){
  throw 'Android install handoff requires explicit native tester OTA'
 }
 $handoffFlag=if($EnableAndroidInstallHandoff){'true'}else{'false'}
 $defines+="--dart-define=SKOLARY_OTA_INSTALL_HANDOFF=$handoffFlag"
 if($EnableWindowsInstallHandoff -and (!$EnableOta -or !$TesterCandidate -or $WebCandidate -or $EnableAndroidInstallHandoff)){
  throw 'Windows handoff requires explicit native tester OTA'
 }
 $windowsHandoffFlag=if($EnableWindowsInstallHandoff){'true'}else{'false'}
 $defines+="--dart-define=SKOLARY_OTA_WINDOWS_INSTALL_HANDOFF=$windowsHandoffFlag"
 $ota=$null
 if($EnableOta){
  if(($ownerOta -and ($TesterCandidate -or $EnableWindowsInstallHandoff -or !$EnableAndroidInstallHandoff)) -or
      (!$ownerOta -and !$TesterCandidate) -or $WebCandidate -or !$central -or !$legal -or !$EnableDirectoryAdmission){
   throw 'Native OTA requires an explicitly configured regular-user directory-admission candidate'
  }
  if($OtaChannel -cnotin @('pilot','stable','owner')){throw 'Explicit OTA channel required'}
  $otaFile=Join-Path $Root 'scripts/skolary-ota-trust.json'
  if(!(Test-Path -LiteralPath $otaFile -PathType Leaf)){throw 'Release trust configuration missing'}
  if((Get-Item -LiteralPath $otaFile).Length -gt 8192){throw 'Oversized OTA trust configuration'}
  $trust=Get-Content -LiteralPath $otaFile -Raw|ConvertFrom-Json
  if(@($trust.PSObject.Properties.Name).Count -ne 2 -or $trust.schema -ne 1 -or !$trust.channels){throw 'Invalid release trust schema'}
  $channelNames=@($trust.channels.PSObject.Properties.Name)
  if($channelNames.Count -lt 1 -or $channelNames.Count -gt 2 -or @($channelNames|Where-Object {$_ -cnotin @('pilot','stable')}).Count -or (!$ownerOta -and $OtaChannel -cnotin $channelNames)){throw 'Invalid release channel configuration'}
  $releaseKeys=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $null=$releaseKeys.Add($ownerPin)
  $null=$releaseKeys.Add($authority.publicKey)
  foreach($entry in $additional){$null=$releaseKeys.Add($entry)}
  foreach($channelName in $channelNames){
   $record=$trust.channels.PSObject.Properties[$channelName].Value
   $fieldNames=@($record.PSObject.Properties.Name)
   if($fieldNames.Count -lt 2 -or $fieldNames.Count -gt 3 -or
      @($fieldNames|Where-Object {$_ -cnotin @('keyId','publicKey','windowsPublisherSha256')}).Count -or
      $record.keyId -isnot [string] -or $record.keyId -cnotmatch '^[a-z0-9][a-z0-9-]{0,31}$' -or
      $record.publicKey -isnot [string] -or $record.publicKey -cnotmatch $pinPattern -or
      $record.publicKey -ceq ('A'*43) -or !$releaseKeys.Add($record.publicKey)){
    throw 'Invalid or reused release signing pin'
   }
   if($record.PSObject.Properties['windowsPublisherSha256'] -and
      ($record.windowsPublisherSha256 -isnot [string] -or
       $record.windowsPublisherSha256 -cnotmatch '^[a-f0-9]{64}$' -or
       $record.windowsPublisherSha256 -ceq ('0'*64))){
    throw 'Invalid Windows Authenticode publisher pin'
   }
  }
  if($ownerOta){
   $privateTrust=Join-Path $Root 'config/skolary-ota-owner-trust.json'
   if(!(Test-Path -LiteralPath $privateTrust -PathType Leaf) -or (Get-Item -LiteralPath $privateTrust).Length -gt 4096){throw 'Separate private owner OTA trust configuration required'}
   $selected=Get-Content -LiteralPath $privateTrust -Raw|ConvertFrom-Json
   if(@($selected.PSObject.Properties.Name).Count -ne 3 -or $selected.schema -ne 1 -or
      $selected.keyId -isnot [string] -or $selected.keyId -cnotmatch '^owner-[a-z0-9-]{1,25}$' -or
      $selected.publicKey -isnot [string] -or $selected.publicKey -cnotmatch $pinPattern -or
      $selected.publicKey -ceq ('A'*43) -or !$releaseKeys.Add($selected.publicKey)){
      throw 'Invalid or reused owner release signing pin'
   }
  }else{$selected=$trust.channels.PSObject.Properties[$OtaChannel].Value}
  $publisher=if($selected.PSObject.Properties['windowsPublisherSha256']){$selected.windowsPublisherSha256}else{$null}
  $ota=[ordered]@{channel=$OtaChannel;keyId=$selected.keyId;publicKey=$selected.publicKey;repository=if($ownerOta){$null}else{'byJStudios/Skolary'};windowsPublisherSha256=$publisher}
  # Owner-approved manifest trust only for explicit public Windows handoff.
  # A configured publisher pin is never silently ignored.
  if($EnableWindowsInstallHandoff -and !$publisher){
   $defines+='--dart-define=SKOLARY_OTA_WINDOWS_MANIFEST_TRUST=true'
  }
  if($publisher){$defines+="--dart-define=SKOLARY_OTA_WINDOWS_SIGNER_SHA256=$publisher"}
  $ownerFlag=if($ownerOta){'true'}else{'false'}
  $githubFlag=if($ownerOta){'false'}else{'true'}
  $origin=if($ownerOta){([uri]$authority.endpoint).GetLeftPart([UriPartial]::Authority)}else{'https://github.com'}
  $defines+=@('--dart-define=SKOLARY_OTA_ENABLED=true',"--dart-define=SKOLARY_OWNER_OTA_ENABLED=$ownerFlag","--dart-define=SKOLARY_OTA_GITHUB_RELEASES=$githubFlag",
     "--dart-define=SKOLARY_OTA_ARTIFACT_ORIGIN=$origin",'--dart-define=SKOLARY_OTA_WEB_ORIGIN=https://skolary-jstudios.pages.dev',
     "--dart-define=SKOLARY_OTA_CHANNEL=$OtaChannel","--dart-define=SKOLARY_OTA_KEY_ID=$($selected.keyId)",
     "--dart-define=SKOLARY_OTA_PUBLIC_KEY=$($selected.publicKey)")
 }else{
  if($OtaChannel){throw 'OTA channel without explicit enablement'}
  $defines+=@('--dart-define=SKOLARY_OTA_ENABLED=false','--dart-define=SKOLARY_OWNER_OTA_ENABLED=false','--dart-define=SKOLARY_OTA_GITHUB_RELEASES=false')
 }
 [pscustomobject]@{
  name=$name;build=$build;candidate=$candidate;compactCandidate=$short;packageVersion=$package
  localOnly=$true;testerCandidate=[bool]$TesterCandidate;webCandidate=[bool]$WebCandidate;developerBadge=(!$TesterCandidate -and !$WebCandidate);adminEnabled=(!$TesterCandidate -and !$WebCandidate);centralAuthority=$central;oobe=$true;legalGate=$legal;legalPin=if($legal){$ApprovedLegalBundleSha256}else{$null}
  publicProfileCandidate=[bool]$publicProfile;profilePreview=$profilePreview;profileEvidenceSha256=$profileEvidenceSha256;ownerProfileOta=[bool]$privateProfileOta;ownerAnalyticsPanel=[bool]$EnableOwnerAnalyticsPanel;analyticsConsentUi=[bool]$EnableAnalyticsConsentUi
  signatureCloudPreview=[bool]$EnableSignatureCloudPreview
  signatureV3Preview=[bool]$EnableVerifiedSignatureV3Preview
  signatureHdWrite=[bool]$EnableSignatureHdWrite
  admissionApiId=$AdmissionApiId
  directoryAdmission=[bool]$EnableDirectoryAdmission
  otaEnabled=[bool]$EnableOta
  androidInstallHandoff=[bool]$EnableAndroidInstallHandoff
  windowsInstallHandoff=[bool]$EnableWindowsInstallHandoff
  otaTrust=$ota
  dartDefines=$defines
 }
}
Export-ModuleMember -Function Get-SkolaryCandidateConfig
