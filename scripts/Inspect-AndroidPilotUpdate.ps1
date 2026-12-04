[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$CandidateApk,
 [string]$PreviousApk,
 [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')][string]$ExpectedVersion = '0.9.0',
 [ValidateSet('Skolary','Skolary (Beta)')][string]$ExpectedLabel = 'Skolary',
 [string]$AndroidSdk = (Join-Path $env:LOCALAPPDATA 'Android\Sdk')
)
$ErrorActionPreference='Stop'
# apksigner needs Java in this process, independently of Flutter's jdk-dir.
if(!$env:JAVA_HOME -and !(Get-Command java.exe -ErrorAction SilentlyContinue)){
 $jdk=Join-Path $env:USERPROFILE 'dev\skolary-toolchain\jdk17\jdk-17.0.21.1+2'
 if(!(Test-Path (Join-Path $jdk 'bin\java.exe') -PathType Leaf)){throw 'Set JAVA_HOME to the configured JDK 17 for APK inspection'}
 $env:JAVA_HOME=$jdk
}
$tools=Join-Path $AndroidSdk 'build-tools\36.0.0'
$aapt=Join-Path $tools 'aapt.exe'
$signer=Join-Path $tools 'apksigner.bat'
foreach($tool in @($aapt,$signer)){if(!(Test-Path -LiteralPath $tool -PathType Leaf)){throw "Required Android tool missing: $tool"}}
function Read-Apk([string]$apk){
 $file=(Resolve-Path -LiteralPath $apk).Path
 if([IO.Path]::GetExtension($file) -ne '.apk'){throw 'Expected APK'}
 $badging=@(& $aapt dump badging $file)
 if($LASTEXITCODE){throw 'APK metadata invalid'}
 $package=@($badging|Where-Object {$_ -match '^package: name='})
 if($package.Count -ne 1 -or $package[0] -notmatch "^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'"){throw 'Unexpected package metadata'}
 $id=$Matches[1];$code=[long]$Matches[2];$name=$Matches[3]
 $labels=@($badging|Where-Object {$_ -match '^application-label:'})
 if($labels.Count -ne 1 -or $labels[0] -notmatch "^application-label:'([^']+)'"){throw 'Missing application label'}
 $label=$Matches[1]
 $sign=@(& $signer verify --verbose --print-certs $file)
 if($LASTEXITCODE){throw 'APK signature invalid'}
 $certs=@($sign|ForEach-Object {if($_ -match '^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$'){$Matches[1].ToLowerInvariant()}}|Sort-Object -Unique)
 if($certs.Count -ne 1){throw 'Single verified signer required'}
 $abis=@($badging|Where-Object {$_ -match '^native-code:'})
 [pscustomobject]@{
  package=$id;versionCode=$code;versionName=$name;label=$label;
  certificateSha256=$certs[0];apkSha256=(Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant();
  nativeCode=($abis -join ' ');bytes=(Get-Item -LiteralPath $file).Length
 }
}
$c=Read-Apk $CandidateApk
if($c.package -ne 'de.julian.schulmanager.schul_manager_2' -or
   $c.versionName -cne $ExpectedVersion -or $c.label -cne $ExpectedLabel -or
   $c.versionCode -lt 37 -or $c.nativeCode -notmatch 'arm64-v8a'){
 throw 'Candidate identity, version, label or ABI does not match Skolary pilot'
}
$old=$null;$compatible=$false
if($PreviousApk){
 $old=Read-Apk $PreviousApk
 $compatible=$old.package -ceq $c.package -and
   $old.certificateSha256 -ceq $c.certificateSha256 -and
   $old.versionCode -lt $c.versionCode
}
[pscustomobject]@{
 status=if($compatible){'APK_UPDATE_METADATA_MATCH'}elseif($PreviousApk){'APK_UPDATE_BLOCKED'}else{'APK_COMPILE_ONLY_PREVIOUS_SIGNER_UNVERIFIED'}
 candidate=$c;previous=$old;compatible=$compatible;
 installedDeviceTested=$false;distributionApproved=$false
}|ConvertTo-Json -Depth 6
if($PreviousApk -and !$compatible){exit 2}
