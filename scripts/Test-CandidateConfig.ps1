[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SkolaryCandidateConfig.psm1') -Force
$repo=Split-Path $PSScriptRoot -Parent
$root=Join-Path ([IO.Path]::GetTempPath()) ('SkolaryCandidateFixture_'+[guid]::NewGuid().ToString('N'))
$utf8=[Text.UTF8Encoding]::new($false)
$script:count=0
function Assert([bool]$value,[string]$label){if(!$value){throw "FAIL $label"};$script:count++;Write-Host "PASS $label"}
function Reject([scriptblock]$action,[string]$label){$rejected=$false;try{& $action|Out-Null}catch{$rejected=$true};Assert $rejected $label}
function RejectMessage([scriptblock]$action,[string]$message,[string]$label){$actual=$null;try{& $action|Out-Null}catch{$actual=$_.Exception.Message};Assert ($actual -ceq $message) $label}
function Hash([string]$s){$sha=[Security.Cryptography.SHA256]::Create();try{return ([BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($s)))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}}
try{
 New-Item -ItemType Directory -Path "$root/lib/core","$root/assets/legal" -Force|Out-Null
 Copy-Item "$repo/lib/core/app_version.dart" "$root/lib/core/app_version.dart"
 Copy-Item "$repo/pubspec.yaml" "$root/pubspec.yaml"
 $actualVersion=[IO.File]::ReadAllText("$root/lib/core/app_version.dart")
 $actualYaml=[IO.File]::ReadAllText("$root/pubspec.yaml")
 $historicVersion=$actualVersion.Replace("static const name = '1.1.1';","static const name = '1.0.4';").Replace("static const build = '104';","static const build = '84';").Replace("static const candidate = 'Beta';","static const candidate = 'Stable';").Replace("static const compactCandidate = 'Beta';","static const compactCandidate = 'Stable';")
 $historicYaml=$actualYaml.Replace('version: 1.1.1+104','version: 1.0.4+84')
 [IO.File]::WriteAllText("$root/lib/core/app_version.dart",$historicVersion,$utf8)
 [IO.File]::WriteAllText("$root/pubspec.yaml",$historicYaml,$utf8)
 $c=Get-SkolaryCandidateConfig -Root $root
 Assert ($c.packageVersion -ceq '1.0.4+84' -and $c.compactCandidate -ceq 'Stable') 'metadata matches stable candidate'
 Assert ($c.dartDefines -contains '--dart-define=SKOLARY_STABLE_BRANDING=true') 'stable branding independent of authorization'
 Assert ($c.localOnly -and $c.oobe -and !$c.legalGate -and $null -eq $c.legalPin) 'local UI only without approved bundle'
 Assert ($c.dartDefines -contains '--dart-define=SKOLARY_OOBE_ENABLED=true' -and $c.dartDefines -contains '--dart-define=SKOLARY_DEVELOPER_BADGE=true' -and $c.dartDefines -contains '--dart-define=SKOLARY_LEGAL_GATE_REQUIRED=false') 'explicit flags'
 $tester=Get-SkolaryCandidateConfig -Root $root -TesterCandidate
 Assert ($tester.localOnly -and $tester.testerCandidate -and !$tester.adminEnabled -and !$tester.developerBadge -and !$tester.legalGate -and $tester.oobe) 'tester staging remains local only'
 Assert ($tester.dartDefines -contains '--dart-define=SKOLARY_DEVELOPER_BADGE=false' -and $tester.dartDefines -notcontains '--dart-define=SKOLARY_DEVELOPER_BADGE=true') 'tester badge disabled'
 Assert ($tester.dartDefines -contains '--dart-define=SKOLARY_TESTER_BUILD=true' -and $c.dartDefines -contains '--dart-define=SKOLARY_TESTER_BUILD=false') 'admin build isolation'
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 ('0'*64)} 'missing bundle rejected'
 $bundle="$root/assets/legal/release_bundle.json"
 $terms='Synthetic local test only. Not a real agreement.'
 $privacy='Synthetic local test only. Not a real privacy notice.'
 $fixture=@{schema=1;terms=@{version='fixture-1';language='de';text=$terms;sha256=(Hash $terms)};privacy=@{version='fixture-1';language='de';text=$privacy;sha256=(Hash $privacy)}}
 function Save-Bundle {
  [IO.File]::WriteAllText($bundle,($fixture|ConvertTo-Json -Depth 6 -Compress),$utf8)
  return (Get-FileHash $bundle -Algorithm SHA256).Hash.ToLowerInvariant()
 }
 $pin=Save-Bundle
 Reject {Get-SkolaryCandidateConfig -Root $root} 'present document without explicit pin rejected'
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 ('0'*64)} 'wrong pin rejected'
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin} 'fixture version rejected'
 # Test the mechanically valid pin only in this temporary synthetic root.
 $fixture.terms.version='2026-11-29';$fixture.privacy.version='2026-11-29';$pin=Save-Bundle
 $c=Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin
 Assert ($c.localOnly -and $c.legalGate -and $c.legalPin -ceq $pin) 'matching explicit pin enables only local legal candidate'
 Assert ($c.dartDefines -contains '--dart-define=SKOLARY_LEGAL_GATE_REQUIRED=true' -and $c.dartDefines -contains "--dart-define=SKOLARY_LEGAL_BUNDLE_SHA256=$pin") 'exact legal flags'
 $yaml=[IO.File]::ReadAllText("$root/pubspec.yaml").Replace('version: 1.0.4+84','version: 1.0.4+85')
 [IO.File]::WriteAllText("$root/pubspec.yaml",$yaml,$utf8)
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin} 'inconsistent pubspec rejected'
 # The real release policy is now pinned; both Android variants must use it.
 [IO.File]::WriteAllText("$root/pubspec.yaml",$historicYaml,$utf8)
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -RequireCentralAuthority} 'missing central config rejected'
 New-Item -ItemType Directory -Path "$root/scripts" -Force|Out-Null
 [IO.File]::WriteAllText("$root/scripts/skolary-invitation-public-key.txt",'ebVWLo_mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ',$utf8)
 $authority=@{schema=1;publicKey='11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo';additionalPublicKeys=@('PUAXw-hDiVqStwqnTRt-vJyYLM8uxJaMwM1V8Sr0Zgw');jurisdiction='eu';endpoint='https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/admin/execute'}
 function Save-Authority { [IO.File]::WriteAllText("$root/scripts/skolary-central-authority.json",($authority|ConvertTo-Json -Compress),$utf8) }
 Save-Authority
 $ring=Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -RequireCentralAuthority
 Assert ($ring.dartDefines -contains '--dart-define=SKOLARY_CENTRAL_AUTHORITY_ADDITIONAL_PUBLIC_KEYS=PUAXw-hDiVqStwqnTRt-vJyYLM8uxJaMwM1V8Sr0Zgw') 'explicit extra public trust pin'
 $authority.additionalPublicKeys=@($authority.publicKey);Save-Authority
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -RequireCentralAuthority} 'duplicate authority pin rejected'
 $authority.additionalPublicKeys=@('ebVWLo_mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ');Save-Authority
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -RequireCentralAuthority} 'owner pin rejected as authority'
 $authority.additionalPublicKeys='PUAXw-hDiVqStwqnTRt-vJyYLM8uxJaMwM1V8Sr0Zgw';Save-Authority
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -RequireCentralAuthority} 'non-array keyring rejected'
 $ownerActual=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority
 $testerActual=Get-SkolaryCandidateConfig -Root $repo -TesterCandidate -RequireCentralAuthority
 $webActual=Get-SkolaryCandidateConfig -Root $repo -WebCandidate -RequireCentralAuthority
 Assert ($ownerActual.centralAuthority -and $testerActual.centralAuthority -and $webActual.centralAuthority -and !$webActual.adminEnabled -and !$webActual.developerBadge) 'central verification pinned on all three platforms'
 Assert ($webActual.dartDefines -contains '--dart-define=SKOLARY_TESTER_BUILD=true' -and !$webActual.adminEnabled -and !$webActual.otaEnabled) 'web uses regular account authorization without native OTA'
 Assert ($ownerActual.legalGate -and $testerActual.legalGate -and $ownerActual.legalPin -ceq $testerActual.legalPin) 'actual owner and tester legal pin identical'
 Assert ($ownerActual.adminEnabled -and !$testerActual.adminEnabled -and !$testerActual.developerBadge) 'actual variant admin policy'
 Assert (!$ownerActual.signatureCloudPreview -and $ownerActual.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_CLOUD_ENABLED=false') 'cloud default disabled'
 $cloud=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableSignatureCloudPreview
 Assert ($cloud.localOnly -and $cloud.signatureCloudPreview -and $cloud.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_CLOUD_ENABLED=true') 'explicit local signature cloud preview'
 Reject {Get-SkolaryCandidateConfig -Root $root -ApprovedLegalBundleSha256 $pin -EnableSignatureCloudPreview} 'invalid authority cannot enable cloud'
 Assert (!$ownerActual.signatureV3Preview -and $ownerActual.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_V3_ENABLED=false' -and $ownerActual.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_V3_GRAPH_CAS_VERIFIED=false') 'V3 default disabled'
 Reject {Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableVerifiedSignatureV3Preview} 'V3 without signature cloud rejected'
 $v3=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableSignatureCloudPreview -EnableVerifiedSignatureV3Preview
 Assert ($v3.localOnly -and $v3.signatureV3Preview -and $v3.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_V3_ENABLED=true' -and $v3.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_V3_GRAPH_CAS_VERIFIED=true') 'explicit local V3 preview configuration (synthetic config check only)'
 Assert (!$cloud.signatureV3Preview) 'legacy signature cloud does not enable V3'
 Assert (!$ownerActual.signatureHdWrite -and !$testerActual.signatureHdWrite -and !$webActual.signatureHdWrite -and !$v3.signatureHdWrite -and $v3.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_HD_WRITE=false') 'HD writes disabled by default even with V3'
 Reject {Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableSignatureCloudPreview -EnableSignatureHdWrite} 'HD writes require verified V3'
 foreach($variant in @('owner','tester','web')){
  $hd=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableSignatureCloudPreview -EnableVerifiedSignatureV3Preview -EnableSignatureHdWrite -TesterCandidate:($variant -eq 'tester') -WebCandidate:($variant -eq 'web')
  Assert ($hd.localOnly -and $hd.signatureHdWrite -and $hd.dartDefines -contains '--dart-define=SKOLARY_SIGNATURE_HD_WRITE=true' -and $hd.dartDefines -notcontains '--dart-define=SKOLARY_SIGNATURE_HD_WRITE=false') "explicit HD configuration for $variant"
 }
 # Forbidden HD modes must fail before SDK, compilation or device access.
 $nativeHdGuard='HD signature writes are limited to non-OTA inspection builds until reader rollout is accepted'
 foreach($builder in @('Build-AndroidPilotCandidate.ps1','Build-WindowsPilotCandidate.ps1')){
  $builderPath=Join-Path $PSScriptRoot $builder
  $historicalBuilder=Join-Path "$root/scripts" $builder
  Copy-Item -LiteralPath $builderPath -Destination $historicalBuilder
  RejectMessage {& $historicalBuilder -ConfirmLocalBuild} 'v1.0.4 b84 is a PWA-only maintenance release'  "PWA-only native build rejected: $builder"
  RejectMessage {& $builderPath -EnableSignatureHdWrite -ConfirmLocalBuild} $nativeHdGuard "HD regular build rejected: $builder"
  RejectMessage {& $builderPath -EnableSignatureHdWrite -ConfirmLocalBuild -InspectionOnly -EnableOta} $nativeHdGuard "HD OTA build rejected: $builder"
 }
 $webBuilder=Join-Path $PSScriptRoot 'Build-PrivateWebPreview.ps1'
 $webHdGuard='HD signature writes are limited to local web compile checks until reader rollout is accepted'
 RejectMessage {& $webBuilder -EnableSignatureHdWrite} $webHdGuard 'HD unscoped web build rejected'
 RejectMessage {& $webBuilder -EnableSignatureHdWrite -DeviceStaging} $webHdGuard 'HD web device staging rejected'
 # Exercise the new source-pin gate independently, then reach the unchanged HD guard.
 $sourcePinGuard='Exact public corresponding-source commit required'
 RejectMessage {& $webBuilder -ReleaseApprovalFile 'not-a-real-approval.json'} $sourcePinGuard 'missing public source pin rejected'
 RejectMessage {& $webBuilder -ReleaseApprovalFile 'not-a-real-approval.json' -CorrespondingSourceCommit 'not-a-commit'} $sourcePinGuard 'malformed public source pin rejected'
 RejectMessage {& $webBuilder -EnableSignatureHdWrite -ReleaseApprovalFile 'not-a-real-approval.json' -CorrespondingSourceCommit ('a'*40)} $webHdGuard 'HD public web build rejected'
 Assert (!$ownerActual.admissionApiId) 'code-free admission default disabled'
 $admission=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -AdmissionApiId '11111111-1111-4111-8111-111111111111'
 Assert ($admission.localOnly -and $admission.dartDefines -contains '--dart-define=SKOLARY_ADMISSION_API_ID=11111111-1111-4111-8111-111111111111') 'dedicated API explicitly configured'
 Import-Module (Join-Path $PSScriptRoot 'SkolaryDeploymentConfig.psm1') -Force
 $deployment=Get-SkolaryDeploymentConfig -Root $repo
 Assert ($ownerActual.dartDefines -contains "--dart-define=SKOLARY_MS_CLIENT_ID=$($deployment.clientId)" -and $webActual.dartDefines -contains "--dart-define=SKOLARY_MS_TENANT_ID=$($deployment.tenantId)") 'deployment identity injected consistently'
 Reject {Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -AdmissionApiId $deployment.clientId} 'public client cannot be admission API'
 Assert (!$ownerActual.directoryAdmission -and $ownerActual.dartDefines -contains '--dart-define=SKOLARY_ADMISSION_DIRECTORY_ENABLED=false') 'directory approval default disabled'
 Reject {Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -EnableDirectoryAdmission} 'directory approval needs dedicated API'
 foreach($variant in @('owner','tester','web')){
  $directory=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -AdmissionApiId '11111111-1111-4111-8111-111111111111' -EnableDirectoryAdmission -TesterCandidate:($variant -eq 'tester') -WebCandidate:($variant -eq 'web')
  Assert ($directory.localOnly -and $directory.directoryAdmission -and $directory.dartDefines -contains '--dart-define=SKOLARY_ADMISSION_DIRECTORY_ENABLED=true') "explicit directory mode for $variant"
 }
 Assert (!$testerActual.otaEnabled -and $testerActual.dartDefines -contains '--dart-define=SKOLARY_OTA_ENABLED=false') 'OTA default disabled'
 Assert (!$testerActual.androidInstallHandoff -and $testerActual.dartDefines -contains '--dart-define=SKOLARY_OTA_INSTALL_HANDOFF=false') 'Android handoff default disabled'
 Assert (!$testerActual.windowsInstallHandoff -and $testerActual.dartDefines -contains '--dart-define=SKOLARY_OTA_WINDOWS_INSTALL_HANDOFF=false') 'Windows handoff default disabled'
 Reject {Get-SkolaryCandidateConfig -Root $repo -TesterCandidate -EnableWindowsInstallHandoff} 'Windows handoff without OTA rejected'
 Reject {Get-SkolaryCandidateConfig -Root $repo -TesterCandidate -EnableAndroidInstallHandoff} 'handoff without OTA rejected'
 Reject {Get-SkolaryCandidateConfig -Root $repo -OtaChannel pilot} 'channel without OTA enablement'
 $authority.additionalPublicKeys=@('PUAXw-hDiVqStwqnTRt-vJyYLM8uxJaMwM1V8Sr0Zgw');Save-Authority
 $parameters=@{Root=$root;ApprovedLegalBundleSha256=$pin;RequireCentralAuthority=$true;AdmissionApiId='11111111-1111-4111-8111-111111111111';EnableDirectoryAdmission=$true;EnableOta=$true;OtaChannel='pilot'}
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate} 'OTA requires configured trust'
 # Public synthetic fixture pins only, never production keys.
 $fixtureTrust=@{schema=1;channels=@{pilot=@{keyId='fixture-pilot';publicKey='AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE'};stable=@{keyId='fixture-stable';publicKey='AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI'}}}
 function Save-OtaTrust{[IO.File]::WriteAllText("$root/scripts/skolary-ota-trust.json",($fixtureTrust|ConvertTo-Json -Depth 5 -Compress),$utf8)}
 Save-OtaTrust
 $ota=Get-SkolaryCandidateConfig @parameters -TesterCandidate
 Assert ($ota.localOnly -and $ota.otaEnabled -and !$ota.adminEnabled -and $ota.otaTrust.channel -ceq 'pilot' -and $ota.dartDefines -contains '--dart-define=SKOLARY_OTA_GITHUB_RELEASES=true' -and $ota.dartDefines -contains '--dart-define=SKOLARY_OTA_KEY_ID=fixture-pilot') 'explicit pinned native tester OTA'
 Assert ($ota.otaTrust.repository -ceq 'byJStudios/Skolary') 'canonical public OTA repository'
 $manifestWin=Get-SkolaryCandidateConfig @parameters -TesterCandidate -EnableWindowsInstallHandoff
 Assert ($manifestWin.windowsInstallHandoff -and !$manifestWin.otaTrust.windowsPublisherSha256 -and $manifestWin.dartDefines -contains '--dart-define=SKOLARY_OTA_WINDOWS_MANIFEST_TRUST=true') 'explicit manifest trust Windows handoff'
 Assert ($ota.dartDefines -notcontains '--dart-define=SKOLARY_OTA_WINDOWS_MANIFEST_TRUST=true') 'manifest trust off without Windows handoff'
 $androidHandoff=Get-SkolaryCandidateConfig @parameters -TesterCandidate -EnableAndroidInstallHandoff
 Assert ($androidHandoff.androidInstallHandoff -and $androidHandoff.otaEnabled -and $androidHandoff.dartDefines -contains '--dart-define=SKOLARY_OTA_INSTALL_HANDOFF=true') 'explicit pinned Android tester handoff'
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate -WebCandidate -EnableAndroidInstallHandoff} 'web handoff rejected'
 Reject {Get-SkolaryCandidateConfig @parameters -EnableAndroidInstallHandoff} 'owner handoff rejected'
 Reject {Get-SkolaryCandidateConfig @parameters} 'owner OTA rejected'
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate -WebCandidate} 'web native OTA rejected'
 $parameters.OtaChannel='stable'
 $stable=Get-SkolaryCandidateConfig @parameters -TesterCandidate
 Assert ($stable.otaTrust.keyId -ceq 'fixture-stable' -and $stable.otaTrust.publicKey -cne $ota.otaTrust.publicKey) 'distinct stable trust'
 $fixtureTrust.channels.stable.publicKey=$fixtureTrust.channels.pilot.publicKey;Save-OtaTrust
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate} 'duplicate channel trust rejected'
 $fixtureTrust.channels.stable.publicKey=$authority.publicKey;Save-OtaTrust
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate} 'authority key reuse rejected'
 $fixtureTrust.channels.stable.publicKey='AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI'
 $fixtureTrust.channels.stable.windowsPublisherSha256='bad';Save-OtaTrust
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate} 'invalid Windows publisher pin'
 $fixtureTrust.channels.stable.windowsPublisherSha256=('0'*64);Save-OtaTrust
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate} 'zero Windows publisher pin'
 $fixtureTrust.channels.stable.windowsPublisherSha256=('c'*64);Save-OtaTrust
 $withPublisher=Get-SkolaryCandidateConfig @parameters -TesterCandidate
 Assert ($withPublisher.otaTrust.windowsPublisherSha256 -ceq ('c'*64) -and $withPublisher.dartDefines -contains ('--dart-define=SKOLARY_OTA_WINDOWS_SIGNER_SHA256='+('c'*64))) 'explicit Windows publisher pin in native metadata'
 $win=Get-SkolaryCandidateConfig @parameters -TesterCandidate -EnableWindowsInstallHandoff
 Assert ($win.windowsInstallHandoff -and !$win.androidInstallHandoff -and $win.dartDefines -contains '--dart-define=SKOLARY_OTA_WINDOWS_INSTALL_HANDOFF=true') 'explicit pinned Windows handoff'
 Assert ($win.dartDefines -notcontains '--dart-define=SKOLARY_OTA_WINDOWS_MANIFEST_TRUST=true') 'pinned publisher cannot fall back to manifest only'
 Reject {Get-SkolaryCandidateConfig @parameters -EnableWindowsInstallHandoff} 'Windows owner handoff rejected'
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate -WebCandidate -EnableWindowsInstallHandoff} 'Windows web handoff rejected'
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate -EnableAndroidInstallHandoff -EnableWindowsInstallHandoff} 'mixed native handoff rejected'
 $parameters.OtaChannel='owner'
 Reject {Get-SkolaryCandidateConfig @parameters -EnableAndroidInstallHandoff} 'owner trust required'
 New-Item -ItemType Directory -Path "$root/config" -Force|Out-Null
 $ownerTrust=@{schema=1;keyId='owner-fixture';publicKey=[Convert]::ToBase64String([byte[]](1..32)).TrimEnd('=').Replace('+','-').Replace('/','_')}
 function Save-OwnerTrust{[IO.File]::WriteAllText("$root/config/skolary-ota-owner-trust.json",($ownerTrust|ConvertTo-Json -Compress),$utf8)}
 Save-OwnerTrust
 $owner=Get-SkolaryCandidateConfig @parameters -EnableAndroidInstallHandoff
 Assert ($owner.adminEnabled -and $owner.otaEnabled -and $owner.androidInstallHandoff -and $owner.otaTrust.channel -ceq 'owner' -and !$owner.otaTrust.repository) 'isolated owner Android OTA'
 Assert ($owner.dartDefines -contains '--dart-define=SKOLARY_OWNER_OTA_ENABLED=true' -and $owner.dartDefines -contains '--dart-define=SKOLARY_OTA_GITHUB_RELEASES=false') 'owner authenticated transport'
 Reject {Get-SkolaryCandidateConfig @parameters -TesterCandidate -EnableAndroidInstallHandoff} 'owner OTA unavailable in tester'
 Reject {Get-SkolaryCandidateConfig @parameters -WebCandidate -EnableAndroidInstallHandoff} 'owner OTA unavailable in web'
 Reject {Get-SkolaryCandidateConfig @parameters} 'owner OTA requires explicit Android handoff'
 Reject {Get-SkolaryCandidateConfig @parameters -EnableWindowsInstallHandoff} 'owner OTA unavailable on Windows'
 $ownerTrust.publicKey=$fixtureTrust.channels.pilot.publicKey;Save-OwnerTrust
 Reject {Get-SkolaryCandidateConfig @parameters -EnableAndroidInstallHandoff} 'owner must not reuse public release key'
 $ownerTrust.publicKey=$authority.publicKey;Save-OwnerTrust
 Reject {Get-SkolaryCandidateConfig @parameters -EnableAndroidInstallHandoff} 'owner must not reuse authority key'
 # Current local v1.1 lane: preserve all previous fixture assertions.
 Assert ($ownerActual.packageVersion -ceq '1.1.1+104' -and $ownerActual.compactCandidate -ceq 'Stable') 'actual development version metadata'
 Assert (!$ownerActual.ownerAnalyticsPanel -and !$webActual.ownerAnalyticsPanel -and $ownerActual.dartDefines -contains '--dart-define=SKOLARY_OWNER_ANALYTICS_PANEL=false') 'owner analytics panel defaults disabled'
 Reject {Get-SkolaryCandidateConfig -Root $root -EnableOwnerAnalyticsPanel} 'historic analytics owner rejected'
 Assert (!$ownerActual.profilePreview -and !$webActual.profilePreview -and $ownerActual.dartDefines -notcontains '--dart-define=SKOLARY_PROFILE_SYNC_ENABLED=true') 'profile default disabled'
 Reject {Get-SkolaryCandidateConfig -Root $repo -TesterCandidate -EnableOta -OtaChannel pilot} 'v110 OTA blocked'
 $evidence=Join-Path $root 'profile-evidence.json'
 $fake=[ordered]@{status='OWNER_REPORTED_LIVE_PROFILE_CAS_PASS';source='4a893145d8ab15db66cb27a28da5ac7c4e368e91';staleRejected=$true;raceRejected=$true;cleaned=$true;productionProfileChanged=$false;manifestSha256=('a'*64)}
 function Save-ProfileFixture{[IO.File]::WriteAllText($evidence,($fake|ConvertTo-Json),$utf8)}
 Save-ProfileFixture
 Reject {Get-SkolaryCandidateConfig -Root $root -ProfilePreviewEvidence $evidence} 'historic profile enable rejected'
 $a=@{Root=$repo;RequireCentralAuthority=$true;AdmissionApiId='11111111-1111-4111-8111-111111111111';EnableDirectoryAdmission=$true;ProfilePreviewEvidence=$evidence}
 Reject {Get-SkolaryCandidateConfig @a} 'owner/admin profile candidate rejected'
 Reject {Get-SkolaryCandidateConfig @a -TesterCandidate -EnableOwnerAnalyticsPanel} 'analytics panel tester rejected'
 Reject {Get-SkolaryCandidateConfig @a -WebCandidate -EnableOwnerAnalyticsPanel} 'analytics panel web rejected'
 $localOwner=Get-SkolaryCandidateConfig -Root $repo -RequireCentralAuthority -AdmissionApiId '11111111-1111-4111-8111-111111111111' -EnableDirectoryAdmission -EnableOwnerAnalyticsPanel
 Assert ($localOwner.ownerAnalyticsPanel -and $localOwner.adminEnabled -and !$localOwner.otaEnabled -and $localOwner.dartDefines -contains '--dart-define=SKOLARY_OWNER_ANALYTICS_PANEL=true') 'local private native owner panel'
 Reject {Get-SkolaryCandidateConfig -Root $repo -EnableOwnerAnalyticsPanel} 'analytics requires directory admission'
 foreach($variant in @('native','web')){
  $pc=Get-SkolaryCandidateConfig @a -TesterCandidate:($variant -eq 'native') -WebCandidate:($variant -eq 'web')
  Assert ($pc.localOnly -and $pc.profilePreview -and !$pc.adminEnabled -and !$pc.otaEnabled -and $pc.profileEvidenceSha256 -ceq (Get-FileHash $evidence).Hash.ToLowerInvariant() -and $pc.dartDefines -contains '--dart-define=SKOLARY_PROFILE_SYNC_ENABLED=true' -and $pc.dartDefines -contains '--dart-define=SKOLARY_PROFILE_GRAPH_CAS_VERIFIED=true') "explicit local profile config $variant (synthetic fixture only)"
 }
 $fake.raceRejected=$false;Save-ProfileFixture
 Reject {Get-SkolaryCandidateConfig @a -TesterCandidate} 'failed race evidence rejected'
 $fake.raceRejected='true';Save-ProfileFixture
 Reject {Get-SkolaryCandidateConfig @a -TesterCandidate} 'nonboolean evidence rejected'
 $fake.raceRejected=$true;Save-ProfileFixture
 foreach($builder in @('Build-AndroidPilotCandidate.ps1','Build-WindowsPilotCandidate.ps1')){
  $bp=Join-Path $PSScriptRoot $builder
  RejectMessage {& $bp -ConfirmLocalBuild -TesterCandidate -EnableOta -ProfilePreviewEvidence $evidence} 'Profile preview requires local ordinary-account native candidate; no inspection or OTA' "profile native OTA blocked $builder"
 }
 RejectMessage {& $webBuilder -ProfilePreviewEvidence $evidence -ReleaseApprovalFile 'fixture.json' -CorrespondingSourceCommit ('a'*40)} 'Profile web preview requires isolated synthetic hosted compile check; no release or real-account staging' 'profile web release blocked'
 [IO.File]::WriteAllText("$root/lib/core/app_version.dart",$actualVersion,$utf8)
 [IO.File]::WriteAllText("$root/pubspec.yaml",$actualYaml,$utf8)
 $ownerTrust.publicKey=[Convert]::ToBase64String([byte[]](1..32)).TrimEnd('=').Replace('+','-').Replace('/','_')
 Save-OwnerTrust
 $oa=@{Root=$root;ApprovedLegalBundleSha256=$pin;RequireCentralAuthority=$true;AdmissionApiId='11111111-1111-4111-8111-111111111111';EnableDirectoryAdmission=$true;EnableOta=$true;OtaChannel='owner';EnableAndroidInstallHandoff=$true;ProfilePreviewEvidence=$evidence}
 Reject {Get-SkolaryCandidateConfig @oa} 'b90 owner OTA needs explicit profile opt-in'
 $oc=Get-SkolaryCandidateConfig @oa -OwnerProfileOta
 Assert ($oc.ownerProfileOta -and $oc.adminEnabled -and $oc.profilePreview -and $oc.otaTrust.channel -ceq 'owner' -and !$oc.otaTrust.repository -and $oc.dartDefines -contains '--dart-define=SKOLARY_PROFILE_OWNER_ONLY=true') 'explicit isolated owner profile OTA'
 $ownerAnalytics=Get-SkolaryCandidateConfig @oa -OwnerProfileOta -EnableOwnerAnalyticsPanel -EnableAnalyticsConsentUi
 Assert ($ownerAnalytics.dartDefines -contains '--dart-define=SKOLARY_OWNER_ACTIVITY_V4=true' -and $ownerAnalytics.dartDefines -contains '--dart-define=SKOLARY_OWNER_ARCHIVE_API=true' -and $ownerAnalytics.dartDefines -contains '--dart-define=SKOLARY_DEVICE_DIAGNOSTICS=true') 'owner read capabilities and consent-gated diagnostics'
 Assert ($ownerAnalytics.ownerAnalyticsPanel -and $ownerAnalytics.ownerProfileOta -and $ownerAnalytics.dartDefines -contains '--dart-define=SKOLARY_OWNER_ANALYTICS_PANEL=true') 'private owner OTA analytics panel only'
 Assert (!$oc.ownerAnalyticsPanel) 'owner profile OTA does not implicitly enable analytics panel'
 Assert (!$oc.analyticsConsentUi -and $oc.dartDefines -contains '--dart-define=SKOLARY_ANALYTICS_CONSENT_UI=false') 'collection capability defaults disabled'
 $choiceOwner=Get-SkolaryCandidateConfig @oa -OwnerProfileOta -EnableOwnerAnalyticsPanel -EnableAnalyticsConsentUi
 Assert ($choiceOwner.analyticsConsentUi -and $choiceOwner.dartDefines -contains '--dart-define=SKOLARY_ANALYTICS_CONSENT_UI=true') 'explicit private owner consent-capable candidate'
 Reject {Get-SkolaryCandidateConfig -Root $repo -EnableAnalyticsConsentUi} 'consent UI needs approved candidate gate'
 foreach($variant in @('native','web')){
  $choiceCandidate=Get-SkolaryCandidateConfig @a -TesterCandidate:($variant -eq 'native') -WebCandidate:($variant -eq 'web') -EnableAnalyticsConsentUi
  Assert ($choiceCandidate.localOnly -and $choiceCandidate.analyticsConsentUi -and !$choiceCandidate.adminEnabled) "explicit local consent-capable $variant"
 }
 Reject {Get-SkolaryCandidateConfig @oa -OwnerProfileOta -TesterCandidate} 'owner profile OTA rejected for testers'
 Reject {Get-SkolaryCandidateConfig @oa -OwnerProfileOta -WebCandidate} 'owner profile OTA rejected for web'
 $oa.OtaChannel='pilot'
 Reject {Get-SkolaryCandidateConfig @oa -OwnerProfileOta} 'owner profile OTA rejected for public pilot'
 $oa.OtaChannel='owner';$oa.EnableAndroidInstallHandoff=$false
 Reject {Get-SkolaryCandidateConfig @oa -OwnerProfileOta} 'owner profile OTA requires Android handoff'
 RejectMessage {& $webBuilder -OwnerProfileAppTest -PilotCompileCheck -ProfilePreviewEvidence $evidence} 'Owner profile app test requires isolated loopback profile-only lane' 'owner app test requires roundtrip and admission evidence'
 RejectMessage {& $webBuilder -OwnerProfileAppTest -HostedCompileCheck -ProfilePreviewEvidence $evidence -OwnerProfileRoundtripEvidence $evidence} 'Owner profile app test requires isolated loopback profile-only lane' 'owner app test cannot be hosted'
 RejectMessage {& $webBuilder -OwnerProfileRoundtripEvidence $evidence} 'Owner profile roundtrip evidence requires isolated loopback test' 'roundtrip receipt cannot activate normal build'
 # The complete native stable configuration is still local-only.
 $pa=@{Root=$repo;RequireCentralAuthority=$true;AdmissionApiId='11111111-1111-4111-8111-111111111111';EnableDirectoryAdmission=$true;ProfilePreviewEvidence=$evidence;EnableAnalyticsConsentUi=$true;EnableSignatureCloudPreview=$true;EnableVerifiedSignatureV3Preview=$true}
 Reject {Get-SkolaryCandidateConfig @pa -PublicProfileCandidate} 'public profile requires ordinary-account variant'
 $pc=Get-SkolaryCandidateConfig @pa -PublicProfileCandidate -WebCandidate
 Assert ($pc.localOnly -and $pc.publicProfileCandidate -and $pc.profilePreview -and $pc.analyticsConsentUi -and !$pc.adminEnabled -and !$pc.ownerAnalyticsPanel) 'complete public web candidate config remains local'
 Reject {Get-SkolaryCandidateConfig @pa -PublicProfileCandidate -TesterCandidate -EnableOta -OtaChannel pilot -EnableAndroidInstallHandoff} 'public profile rejects pilot OTA'
 Reject {Get-SkolaryCandidateConfig @pa -PublicProfileCandidate -TesterCandidate -EnableOta -OtaChannel stable} 'public profile OTA needs handoff'
 $native=@{Root=$root;ApprovedLegalBundleSha256=$pin;RequireCentralAuthority=$true;AdmissionApiId='11111111-1111-4111-8111-111111111111';EnableDirectoryAdmission=$true;ProfilePreviewEvidence=$evidence;EnableAnalyticsConsentUi=$true;EnableSignatureCloudPreview=$true;EnableVerifiedSignatureV3Preview=$true}
 $pc=Get-SkolaryCandidateConfig @native -PublicProfileCandidate -TesterCandidate -EnableOta -OtaChannel stable -EnableAndroidInstallHandoff
 Assert ($pc.localOnly -and $pc.publicProfileCandidate -and $pc.profilePreview -and $pc.analyticsConsentUi -and $pc.otaTrust.channel -ceq 'stable' -and !$pc.adminEnabled -and !$pc.ownerProfileOta) 'complete public Android local candidate with stable trust'
 Reject {Get-SkolaryCandidateConfig @native -PublicProfileCandidate -TesterCandidate -EnableOta -OtaChannel stable -EnableAndroidInstallHandoff -OwnerProfileOta} 'public owner isolation'
 $native.EnableAnalyticsConsentUi=$false
 Reject {Get-SkolaryCandidateConfig @native -PublicProfileCandidate -TesterCandidate -EnableOta -OtaChannel stable -EnableAndroidInstallHandoff} 'incomplete public analytics configuration rejected'
 Write-Host "CANDIDATE_CONFIG_FIXTURE_OK | Checks=$script:count | no production legal approval"
}finally{Remove-Item -LiteralPath $root -Recurse -Force}
