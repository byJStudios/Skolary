[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'SkolaryInstallerLegal.psm1') -Force
$folder=Join-Path ([IO.Path]::GetTempPath()) ('SkolaryLegalFixture_'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($folder)|Out-Null
$utf8=[Text.UTF8Encoding]::new($false)
$script:count=0
function Assert([bool]$Condition,[string]$Label) {
  if(!$Condition){throw "FAIL $Label"}
  $script:count++
  Write-Host "PASS $Label"
}
function Hash([string]$text) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try{return ([BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($text)))).Replace('-','').ToLowerInvariant()}
  finally{$sha.Dispose()}
}
function Fixture {
  $t='Synthetic terms only.'
  $p='Synthetic privacy only.'
  return @{schema=1;terms=@{version='fixture-1';language='de';text=$t;sha256=(Hash $t)};privacy=@{version='fixture-2';language='de';text=$p;sha256=(Hash $p)}}
}
$file=Join-Path $folder 'bundle.json'
function Save-Bundle($value){
  [IO.File]::WriteAllText($file,($value|ConvertTo-Json -Depth 6 -Compress),$utf8)
  return (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Reject([scriptblock]$Operation,[string]$Label){
  $rejected=$false
  try { & $Operation | Out-Null } catch { $rejected=$true }
  Assert $rejected $Label
}
try {
  $pin=Save-Bundle (Fixture)
  $bundle=Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin
  Assert ($bundle.terms.version -ceq 'fixture-1' -and $bundle.privacy.version -ceq 'fixture-2') 'valid synthetic bundle, both versions'
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 ('0'*64) } 'incorrect pinned hash'
  Reject { Read-SkolaryInstallerLegalBundle -Path "$file.missing" -ExpectedSha256 $pin } 'missing asset'
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 'invalid' } 'invalid pin'
  $bad=Fixture;$bad.terms.text='Changed without matching text hash';$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'changed terms even with new outer hash'
  $bad=Fixture;$bad.privacy.sha256='f'*64;$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'incorrect privacy digest'
  $bad=Fixture;$bad.schema=2;$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'unknown schema'
  $bad=Fixture;$bad.Remove('privacy');$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'missing privacy'
  $bad=Fixture;$bad.terms.version='';$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'missing version'
  $bad=Fixture;$bad.privacy.language='INVALID';$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'invalid language'
  $bad=Fixture;$bad.terms.extra='unexpected';$pin=Save-Bundle $bad
  Reject { Read-SkolaryInstallerLegalBundle -Path $file -ExpectedSha256 $pin } 'unexpected document field'
  foreach($terms in @($false,$true)){
    foreach($privacy in @($false,$true)){
      foreach($confirm in @($false,$true)){
        $actual=Test-SkolaryInstallerLegalDecision -TermsAccepted $terms -PrivacyAcknowledged $privacy -Confirmed $confirm
        Assert ($actual -eq ($terms -and $privacy -and $confirm)) "explicit decision $terms/$privacy/$confirm"
      }
    }
  }
  Write-Host "INSTALLER_LEGAL_FIXTURE_OK | Checks=$script:count | no GUI interaction, installer or receipt written"
} finally { Remove-Item -LiteralPath $folder -Recurse -Force }
