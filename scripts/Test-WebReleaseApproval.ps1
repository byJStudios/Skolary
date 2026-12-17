[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'SkolaryWebReleaseApproval.psm1') -Force
$dir=Join-Path ([IO.Path]::GetTempPath()) ('SkolaryWebReleaseApprovalFixture_'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $dir|Out-Null
$path=Join-Path $dir 'approval.json'
$c='a'*40;$h='b'*64;$v='0.9.0+999'
$record=[ordered]@{schema=1;purpose='skolary-public-beta-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true}
$script:checks=0
function Save { $record|ConvertTo-Json|Set-Content -LiteralPath $path -Encoding UTF8 }
function Reject([scriptblock]$action){$denied=$false;try{& $action|Out-Null}catch{$denied=$true};if(!$denied){throw 'Expected rejection missing'};$script:checks++}
try{
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if($result.sha256 -cne (Get-FileHash $path).Hash.ToLowerInvariant()){throw 'Approval digest mismatch'}
 $checks++
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit ('d'*40) -Release $v -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '0.9.0+998' -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin ('e'*64)}
 $record.legalReviewed=$false;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record.legalReviewed=$true;$record.sourceReviewed='true';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record.sourceReviewed=$true;$record['extra']='forbidden';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $staged=Join-Path $dir 'staging'
 New-Item -ItemType Directory $staged|Out-Null
 @{origin='https://skolary-jstudios.pages.dev';testOnly=$true;localOnly=$true;release='0.9.0+999'}|ConvertTo-Json|Set-Content (Join-Path $staged 'PilotTarget.json') -Encoding UTF8
 $rejected=$false
 try{& (Join-Path $PSScriptRoot 'Deploy-PublicBetaPages.ps1') -ArtifactDirectory $staged -ValidationDirectory $dir -ReleaseApprovalFile $path -BrowserEvidenceDirectory $dir}catch{if($_.Exception.Message -notmatch 'Not a separately built reviewed'){throw};$rejected=$true}
 if(!$rejected){throw 'Staging erroneously accepted'}
 $checks++
 $v='1.0.1+81'
 $record=[ordered]@{schema=2;purpose='skolary-stable-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;authenticatedPortalAccepted=$true;authenticatedWriterAccepted=$true;sdkPhysicalAccepted=$true;localizationReviewed=$true;creditsReviewed=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable){throw 'Stable fixture not recognized'}
 $checks++
 foreach($field in @('authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 $record.legalSha256='93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $record.legalSha256}
 $h='93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080'
 $record=[ordered]@{schema=1;purpose='skolary-v101-receive-only-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if($result.stable -or !$result.receiveOnlyTransition){throw 'Transition must not enable stable writer'}
 $checks++
 $record.legalSha256='b'*64;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $record.legalSha256}
 $record.legalSha256=$h;$record.purpose='skolary-stable-web';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record.purpose='skolary-v101-receive-only-web';$record.authenticatedWriterAccepted=$true;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $h='b'*64
 $v='1.0.3+83'
 $record=[ordered]@{schema=3;purpose='skolary-owner-approved-stable-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;ownerAuthorized=$true;creditsConsentConfirmed=$true;providerWriterProbeVerified=$true;manualAcceptanceWaived=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.receiveOnlyTransition){throw 'Owner release not recognized'}
 $checks++
 foreach($field in @('ownerAuthorized','creditsConsentConfirmed','providerWriterProbeVerified','manualAcceptanceWaived')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 $record.legalSha256='93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $record.legalSha256}
 # b84 is PWA-only; earlier waiver records cannot authorize its release.
 $v='1.0.4+84';$record.release=$v;$record.legalSha256=$h;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record=[ordered]@{schema=2;purpose='skolary-stable-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;authenticatedPortalAccepted=$true;authenticatedWriterAccepted=$true;sdkPhysicalAccepted=$true;localizationReviewed=$true;creditsReviewed=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.receiveOnlyTransition){throw 'Reviewed b84 release not recognized'}
 $checks++
 foreach($field in @('sourceReviewed','legalReviewed','authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 # The new explicit b84-only decision records deferred acceptance rather than
 # claiming provider/physical tests. Older waiver and cross-release use fail.
 $record=[ordered]@{schema=4;purpose='skolary-b84-owner-deferred-acceptance';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;ownerAuthorized=$true;authenticatedAcceptanceDeferred=$true;physicalAcceptanceDeferred=$true;syntheticBidirectionalVerified=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.receiveOnlyTransition){throw 'Explicit b84 deferral not recognized'}
 $checks++
 foreach($field in @('sourceReviewed','legalReviewed','ownerAuthorized','authenticatedAcceptanceDeferred','physicalAcceptanceDeferred','syntheticBidirectionalVerified')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 $record.release='1.0.3+83';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.0.3+83' -LegalPin $h}
 $record.release=$v;$record['authenticatedWriterAccepted']=$true;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record.Remove('authenticatedWriterAccepted')
 $record.legalSha256='93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $record.legalSha256}
 $v='1.0.5+94'
 $record.release=$v;$record.legalSha256=$h;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record=[ordered]@{schema=2;purpose='skolary-stable-web';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;authenticatedPortalAccepted=$true;authenticatedWriterAccepted=$true;sdkPhysicalAccepted=$true;localizationReviewed=$true;creditsReviewed=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.receiveOnlyTransition){throw 'Reviewed b94 release not recognized'}
 $checks++
 foreach($field in @('sourceReviewed','legalReviewed','authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 # Explicit b94-only deferral: do not infer real device/provider acceptance.
 $h='fb392d9da81c54630c65dad48919a3e523fd259c381471519c21702634452325'
 $v='1.0.5+94'
 $record=[ordered]@{schema=5;purpose='skolary-b94-apple-owner-deferred-acceptance';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;ownerAuthorized=$true;authenticatedAcceptanceDeferred=$true;physicalAcceptanceDeferred=$true;syntheticBidirectionalVerified=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.receiveOnlyTransition){throw 'Explicit b94 deferral not recognized'}
 $checks++
 foreach($field in @('sourceReviewed','legalReviewed','ownerAuthorized','authenticatedAcceptanceDeferred','physicalAcceptanceDeferred','syntheticBidirectionalVerified')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 $record.release='1.0.4+84';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.0.4+84' -LegalPin $h}
 $record.release=$v;$record.legalSha256='b'*64;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $record.legalSha256}
 $record.legalSha256=$h;$record['authenticatedWriterAccepted']=$true;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 # b95 approval is distinct and never accepts a b94 record.
 $record.Remove('authenticatedWriterAccepted')
 $v='1.0.6+95';$record.release=$v;Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 $record.purpose='skolary-b95-localization-owner-deferred-acceptance';Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable){throw 'b95 approval fixture failed'}
 $checks++
 $record.release='1.0.5+94';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.0.5+94' -LegalPin $h}
 "WEB_RELEASE_REVIEW_FIXTURES_OK | checks=$checks | no upload"
}finally{Remove-Item -LiteralPath $dir -Recurse -Force}
