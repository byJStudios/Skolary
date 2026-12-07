[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ArtifactDirectory,
 [string]$PreviousArtifactDirectory,
 [switch]$StagingOnly,
 [switch]$PreviousStagingOnly,
 [switch]$RequireSetupVisibility,
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios'),
 [string]$Chrome='C:\Program Files\Google\Chrome\Application\chrome.exe'
)
$ErrorActionPreference='Stop'
function Check-Artifact($root,[bool]$staged=$false){
 $target=Get-Content (Join-Path $root 'PilotTarget.json') -Raw|ConvertFrom-Json
 if($target.origin -cne 'https://skolary-jstudios.pages.dev' -or
    $target.revisionCutover -ne $false -or
    ($staged -and ($target.testOnly -ne $true -or $target.localOnly -ne $true)) -or
    (!$staged -and $target.testOnly -ne $false)){throw 'Dedicated hosted pilot or explicitly staged local fixture only'}
 $web=Join-Path $root 'web';$expected=@{}
 foreach($line in Get-Content (Join-Path $root 'WebSHA256SUMS.txt')){
  if($line -notmatch '^([a-fA-F0-9]{64})\s+(.+)$'){throw 'Invalid manifest'}
  $hash=$Matches[1];$name=$Matches[2]
  if($name.Contains('\') -or $name.Contains(':') -or $name.StartsWith('/') -or ($name.Split('/') -contains '..') -or $expected.ContainsKey($name)){throw 'Invalid asset path'}
  if((Get-FileHash -LiteralPath (Join-Path $web $name)).Hash -ne $hash){throw 'Artifact changed'}
  $expected.Add($name,$hash)
 }
 $entries=@(Get-ChildItem -LiteralPath $web -Recurse -Force)
 if(@($entries|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count -or
    @($entries|Where-Object {!$_.PSIsContainer}).Count -ne $expected.Count){throw 'Unexpected asset inventory'}
}
$root=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
Check-Artifact $root ([bool]$StagingOnly)
if($PreviousStagingOnly -and (!$StagingOnly -or !$PreviousArtifactDirectory)){throw 'Previous staging fixture requires explicit local staging on both generations'}
if($RequireSetupVisibility -and !$StagingOnly){throw 'Setup visibility probe requires an isolated staging fixture'}
if($PreviousArtifactDirectory){$previous=(Resolve-Path -LiteralPath $PreviousArtifactDirectory).Path;Check-Artifact $previous ([bool]$PreviousStagingOnly)}
$out=Join-Path $OutputRoot ('HostedPilotBrowserProbe_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item $out -ItemType Directory|Out-Null
Copy-Item (Join-Path $root 'PilotTarget.json') $out
Copy-Item (Join-Path $root 'Source.txt') $out
$assets=Join-Path $PSScriptRoot 'web-private-preview'
$node=(Get-Command node -ErrorAction Stop).Source
$d=Join-Path $env:TEMP ('skolary-https-'+[guid]::NewGuid().ToString('N'));New-Item $d -ItemType Directory|Out-Null
$c=$null
try{
 # Only a temporary leaf certificate in CurrentUser\My. Chromium pins
 # this exact key in a new disposable profile and resolves the host locally.
 # No system trust changes, real credentials or production network requests.
 $c=New-SelfSignedCertificate -DnsName 'skolary-jstudios.pages.dev' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(1) -KeyExportPolicy Exportable
 $pw=[guid]::NewGuid().ToString('N')
 Export-Certificate -Cert $c -FilePath (Join-Path $d 'fixture.cer')|Out-Null
 Export-PfxCertificate -Cert $c -FilePath (Join-Path $d 'fixture.p12') -Password (ConvertTo-SecureString $pw -AsPlainText -Force)|Out-Null
 $env:SKOLARY_TEST_TLS_DIRECTORY=$d;$env:SKOLARY_TEST_TLS_PASSWORD=$pw
 $setupArg=if($RequireSetupVisibility){'require-setup'}else{'legacy'}
 & $node (Join-Path $assets 'hosted_pilot_smoke.cjs') (Join-Path $root 'web') $Chrome $out (Join-Path $root 'private-static-cache-evidence.json') $setupArg | Tee-Object -FilePath (Join-Path $out 'Smoke.txt')
 if($LASTEXITCODE){throw 'Hosted smoke failed'}
 if($previous){
  foreach($g in @('A','B','Bad')){
   $src=if($g -eq 'A'){$previous}else{$root}
   $dest=Join-Path $out $g
   Copy-Item (Join-Path $src 'web') $dest -Recurse
   Copy-Item (Join-Path $src 'private-static-cache-evidence.json') $dest
  }
  Add-Content -LiteralPath (Join-Path $out 'Bad/private-preview/version.json') -Value 'synthetic corruption after manifest generation'
  $oldManager=[IO.File]::ReadAllText((Join-Path $out 'A/private-preview/update-manager.js'))
  $oldFlow=if($oldManager.Contains('/private-preview/update/?target=')){'same-window'}else{'legacy'}
  & $node (Join-Path $assets 'hosted_pilot_update.cjs') (Join-Path $out 'A') (Join-Path $out 'B') (Join-Path $out 'Bad') $Chrome $out $setupArg $oldFlow | Tee-Object -FilePath (Join-Path $out 'Update.txt')
  if($LASTEXITCODE){throw 'Hosted update failed'}
  # Exercise the new one-window protocol against a distinct synthetic future
  # generation. Never alter the real release artifact.
  $next=Join-Path $out 'Next'
  Copy-Item (Join-Path $root 'web') $next -Recurse
  $utf8=[Text.UTF8Encoding]::new($false)
  $entry=Join-Path $next 'private-preview/entry.js'
  $entryText=[IO.File]::ReadAllText($entry)
  $entryText=[regex]::Replace($entryText,'const expectedBuild = "[0-9]+";','const expectedBuild = null;')
  $entryText=[regex]::Replace($entryText,'\r?\n    await import\("\./pwa-register\.js"\);','')
  [IO.File]::WriteAllText($entry,$entryText,$utf8)
  $version=Join-Path $next 'private-preview/version.json'
  $nextVersion=Get-Content $version -Raw|ConvertFrom-Json
  $nextVersion.build_number=[string]([int]$nextVersion.build_number+1)
  [IO.File]::WriteAllText($version,($nextVersion|ConvertTo-Json -Compress),$utf8)
  $main=Join-Path $next 'private-preview/main.dart.js'
  [IO.File]::AppendAllText($main,([string][char]10+'/* synthetic future cache generation, never deployed */'),$utf8)
  & $node (Join-Path $assets 'prepare_private_cache.cjs') $next
  if($LASTEXITCODE){throw 'Synthetic future generation failed'}
  $badNext=Join-Path $out 'BadNext'
  Copy-Item $next $badNext -Recurse
  Add-Content -LiteralPath (Join-Path $badNext 'private-preview/version.json') -Value 'synthetic corruption after manifest generation'
  & $node (Join-Path $assets 'hosted_pilot_update.cjs') (Join-Path $out 'B') $next $badNext $Chrome $out $setupArg 'same-window' | Tee-Object -FilePath (Join-Path $out 'SameWindowUpdate.txt')
  if($LASTEXITCODE){throw 'Hosted same-window update failed'}
  if(!(Select-String -Path (Join-Path $out 'SameWindowUpdate.txt') -SimpleMatch 'PRIVATE_UPDATE_ACTIVATED_IN_SAME_WINDOW' -Quiet)){throw 'Missing same-window evidence'}
 }
 # Evidence only after both requested browser probes complete successfully.
 $target=Get-Content (Join-Path $root 'PilotTarget.json') -Raw|ConvertFrom-Json
 [ordered]@{
  schema=1;status='HOSTED_BROWSER_PROBE_OK';release=$target.release;upgradePassed=[bool]$previous;sameWindowUpgradePassed=[bool]$previous
  sourceSha256=(Get-FileHash (Join-Path $root 'Source.txt')).Hash.ToLowerInvariant()
  targetSha256=(Get-FileHash (Join-Path $root 'PilotTarget.json')).Hash.ToLowerInvariant()
  treeManifestSha256=(Get-FileHash (Join-Path $root 'WebSHA256SUMS.txt')).Hash.ToLowerInvariant()
 }|ConvertTo-Json|Set-Content (Join-Path $out 'BrowserAcceptance.json') -Encoding UTF8
 "HOSTED_BROWSER_PROBE_OK | $out"
}finally{
 Remove-Item Env:\SKOLARY_TEST_TLS_DIRECTORY,Env:\SKOLARY_TEST_TLS_PASSWORD -ErrorAction SilentlyContinue
 if($c){Remove-Item "Cert:\CurrentUser\My\$($c.Thumbprint)" -Force}
 Remove-Item $d -Recurse -Force
}