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
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.1.0+86' -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.1.0+87' -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.1.0+88' -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.1.0+89' -LegalPin $h}
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release '1.1.0+93' -LegalPin $h}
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
 # A v1.1.0 build review is not publication permission.
 $v='1.1.1+107';$h='b'*64
 $record=[ordered]@{schema=6;purpose='skolary-v110-web-build-review';sourceCommit=$c;release=$v;legalSha256=$h;sourceReviewed=$true;legalReviewed=$true;profileCasReviewed=$true;analyticsNoticeReviewed=$true}
 Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h -BuildReviewOnly
 if(!$result.stable -or !$result.buildReviewOnly){throw 'v110 build review fixture rejected'}
 $checks++
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
 foreach($field in @('sourceReviewed','legalReviewed','profileCasReviewed','analyticsNoticeReviewed')){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h -BuildReviewOnly}
  $record[$field]=$true
 }
 $record.schema=7;$record.purpose='skolary-v110-web-final-acceptance'
 $finalFields=@('ownerAuthorized','authenticatedPortalAccepted','authenticatedWriterAccepted','profileRoundtripAccepted','analyticsConsentAccepted','sdkPhysicalAccepted','applePhysicalAccepted','localizationReviewed','creditsReviewed')
 foreach($field in $finalFields){$record[$field]=$true}
 foreach($field in @('buildReviewSha256','webManifestSha256','browserEvidenceSha256','validationManifestSha256')){$record[$field]='c'*64}
 $record['publicSourceCommit']='d'*40;Save
 $result=Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h
 if(!$result.stable -or $result.buildReviewOnly -or $result.publicSourceCommit -cne ('d'*40)){throw 'v110 final acceptance fixture rejected'}
 $checks++
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h -BuildReviewOnly}
 foreach($field in $finalFields){
  $record[$field]=$false;Save
  Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  $record[$field]=$true
 }
 $record.buildReviewSha256='bad';Save
 Reject {Read-SkolaryWebReleaseApproval -Path $path -Commit $c -Release $v -LegalPin $h}
  "WEB_RELEASE_REVIEW_FIXTURES_OK | checks=$checks | no upload"
}finally{Remove-Item -LiteralPath $dir -Recurse -Force}
