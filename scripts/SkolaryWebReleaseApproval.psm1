Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Read-SkolaryWebReleaseApproval {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Commit,[Parameter(Mandatory)][string]$Release,[Parameter(Mandatory)][string]$LegalPin)
 $stable=$Release -ceq '1.0.0+80'
 if($Commit -cnotmatch '^[a-f0-9]{40}$' -or (!$stable -and $Release -cnotmatch '^0\.9\.0\+[1-9][0-9]*$') -or $LegalPin -cnotmatch '^[a-f0-9]{64}$'){throw 'Invalid release identity'}
 if(!(Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -gt 8192){throw 'Explicit local release approval record required'}
 $a=Get-Content -LiteralPath $Path -Raw|ConvertFrom-Json
 $expected=@('schema','purpose','sourceCommit','release','legalSha256','sourceReviewed','legalReviewed')
 $reviews=@('sourceReviewed','legalReviewed')
 if($stable){
  $reviews+=@('authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')
  $expected+=@('authenticatedPortalAccepted','authenticatedWriterAccepted','sdkPhysicalAccepted','localizationReviewed','creditsReviewed')
  # The receive-only privacy notice cannot describe a stable writer release.
  if($LegalPin -ceq '93326ac31049e2767ea12dc986b11650bc8359c7c4bb889959a2a3bd2b4ec080'){throw 'Stable writer requires updated reviewed legal bundle'}
 }
 $fields=@($a.PSObject.Properties.Name)
 $schema=if($stable){2}else{1};$purpose=if($stable){'skolary-stable-web'}else{'skolary-public-beta-web'}
 if($fields.Count -ne $expected.Count -or @($fields|Where-Object {$_ -cnotin $expected}).Count -or $a.schema -ne $schema -or $a.purpose -cne $purpose -or $a.sourceCommit -cne $Commit -or $a.release -cne $Release -or $a.legalSha256 -cne $LegalPin){throw 'Release review record does not match exact source, version and legal text'}
 foreach($name in $reviews){if($a.$name -isnot [bool] -or !$a.$name){throw "Unaccepted release gate: $name"}}
 # Workflow evidence, not a cryptographic authorization token. Never synthesize
 # successful review flags for an actual release.
 [pscustomobject]@{sha256=(Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant();sourceCommit=$Commit;release=$Release;legalSha256=$LegalPin;stable=$stable}
}
Export-ModuleMember -Function Read-SkolaryWebReleaseApproval
