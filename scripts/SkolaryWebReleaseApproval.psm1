Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Read-SkolaryWebReleaseApproval {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Commit,[Parameter(Mandatory)][string]$Release,[Parameter(Mandatory)][string]$LegalPin)
 $v100=$Release -cin @('1.0.1+81','1.0.2+82','1.0.3+83','1.0.4+84','1.0.5+94','1.0.6+95')
 if($Commit -cnotmatch '^[a-f0-9]{40}$' -or (!$v100 -and $Release -cnotmatch '^0\.9\.0\+[1-9][0-9]*$') -or $LegalPin -cnotmatch '^[a-f0-9]{64}$'){throw 'Invalid release identity'}
 if(!(Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -gt 8192){throw 'Explicit local release approval record required'}
 $a=Get-Content -LiteralPath $Path -Raw|ConvertFrom-Json
 # Explicit compatibility release: existing receive-only legal bundle, no
 # real-account school writer or parallel portal activation.
 $transition=$Release -ceq '1.0.1+81' -and $a.purpose -ceq 'skolary-v101-receive-only-web'
 $stable=$v100 -and !$transition
 # One-time explicit b84 owner decision, 2026-12-14: physical and real-account
 # acceptance deferred until after publishing. Synthetic browser proof is not
 # real-provider acceptance. Do not reuse this decision for another release.
 $deferredB84=$Release -ceq '1.0.4+84' -and $a.purpose -ceq 'skolary-b84-owner-deferred-acceptance'
 # 2026-12-17 owner explicitly requests this Apple compatibility publication
 # before physical verification. One version only, no reusable b84 waiver.
 $deferredAppleHotfix=($Release -ceq '1.0.5+94' -and $a.purpose -ceq 'skolary-b94-apple-owner-deferred-acceptance') -or ($Release -ceq '1.0.6+95' -and $a.purpose -ceq 'skolary-b95-localization-owner-deferred-acceptance')
 if($deferredAppleHotfix -and $LegalPin -cne 'fb392d9da81c54630c65dad48919a3e523fd259c381471519c21702634452325'){throw 'Apple hotfix requires unchanged reviewed legal bundle'}
 $ownerRelease=$stable -and $Release -cnotin @('1.0.4+84','1.0.5+94','1.0.6+95') -and $a.purpose -ceq 'skolary-owner-approved-stable-web'
 if($transition -and $LegalPin -cne '93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080'){throw 'Receive-only transition requires the existing reviewed legal bundle'}
 $expected=@('schema','purpose','sourceCommit','release','legalSha256','sourceReviewed','legalReviewed')
 $reviews=@('sourceReviewed','legalReviewed')
 if($stable){
  if($deferredB84 -or $deferredAppleHotfix){
   $reviews+=@('ownerAuthorized','authenticatedAcceptanceDeferred','physicalAcceptanceDeferred','syntheticBidirectionalVerified')
   $expected+=@('ownerAuthorized','authenticatedAcceptanceDeferred','physicalAcceptanceDeferred','syntheticBidirectionalVerified')
  }elseif($ownerRelease){
   # Explicit owner release decision is not evidence of physical/authenticated
   # acceptance. The deployer still requires exact source regression, browser
   # upgrade evidence and all artifact digests; runtime access gates unchanged.
   $reviews+=@('ownerAuthorized','creditsConsentConfirmed','providerWriterProbeVerified','manualAcceptanceWaived')
   $expected+=@('ownerAuthorized','creditsConsentConfirmed','providerWriterProbeVerified','manualAcceptanceWaived')
  }else{
   $reviews+=@('authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')
   $expected+=@('authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')
  }
  # The receive-only privacy notice cannot describe a stable writer release.
  if($LegalPin -ceq '93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080'){throw 'Stable writer requires updated reviewed legal bundle'}
 }
 $fields=@($a.PSObject.Properties.Name)
 $schema=if($deferredAppleHotfix){5}elseif($deferredB84){4}elseif($ownerRelease){3}elseif($stable){2}else{1};$purpose=if($deferredAppleHotfix){if($Release -ceq '1.0.6+95'){'skolary-b95-localization-owner-deferred-acceptance'}else{'skolary-b94-apple-owner-deferred-acceptance'}}elseif($deferredB84){'skolary-b84-owner-deferred-acceptance'}elseif($ownerRelease){'skolary-owner-approved-stable-web'}elseif($stable){'skolary-stable-web'}elseif($transition){'skolary-v101-receive-only-web'}else{'skolary-public-beta-web'}
 if($fields.Count -ne $expected.Count -or @($fields|Where-Object {$_ -cnotin $expected}).Count -or $a.schema -ne $schema -or $a.purpose -cne $purpose -or $a.sourceCommit -cne $Commit -or $a.release -cne $Release -or $a.legalSha256 -cne $LegalPin){throw 'Release review record does not match exact source, version and legal text'}
 foreach($name in $reviews){if($a.$name -isnot [bool] -or !$a.$name){throw "Unaccepted release gate: $name"}}
 # Workflow evidence, not a cryptographic authorization token. Never synthesize
 # successful review flags for an actual release.
 [pscustomobject]@{sha256=(Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant();sourceCommit=$Commit;release=$Release;legalSha256=$LegalPin;stable=$stable;receiveOnlyTransition=$transition}
}
Export-ModuleMember -Function Read-SkolaryWebReleaseApproval
