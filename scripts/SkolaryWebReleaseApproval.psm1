Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Read-SkolaryWebReleaseApproval {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Commit,[Parameter(Mandatory)][string]$Release,[Parameter(Mandatory)][string]$LegalPin)
 if($Commit -cnotmatch '^[a-f0-9]{40}$' -or $Release -cnotmatch '^0\.9\.0\+[1-9][0-9]*$' -or $LegalPin -cnotmatch '^[a-f0-9]{64}$'){throw 'Invalid release identity'}
 if(!(Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -gt 8192){throw 'Explicit local release approval record required'}
 $a=Get-Content -LiteralPath $Path -Raw|ConvertFrom-Json
 $expected=@('schema','purpose','sourceCommit','release','legalSha256','sourceReviewed','legalReviewed')
 $fields=@($a.PSObject.Properties.Name)
 if($fields.Count -ne $expected.Count -or @($fields|Where-Object {$_ -cnotin $expected}).Count -or $a.schema -ne 1 -or $a.purpose -cne 'skolary-public-beta-web' -or $a.sourceCommit -cne $Commit -or $a.release -cne $Release -or $a.legalSha256 -cne $LegalPin -or $a.sourceReviewed -isnot [bool] -or !$a.sourceReviewed -or $a.legalReviewed -isnot [bool] -or !$a.legalReviewed){throw 'Release review record does not match exact source, version and legal text'}
 # This local workflow record is not a cryptographic authorization token.
 [pscustomobject]@{sha256=(Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant();sourceCommit=$Commit;release=$Release;legalSha256=$LegalPin}
}
Export-ModuleMember -Function Read-SkolaryWebReleaseApproval
