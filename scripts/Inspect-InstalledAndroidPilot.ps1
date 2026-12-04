[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$CandidateApk,
 [switch]$ConfirmDeviceInspection,
 [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')][string]$ExpectedVersion='0.9.0',
 [ValidateSet('Skolary','Skolary (Beta)')][string]$ExpectedLabel='Skolary',
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios'),
 [string]$AndroidSdk=(Join-Path $env:LOCALAPPDATA 'Android\Sdk')
)
$ErrorActionPreference='Stop'
if(!$ConfirmDeviceInspection){throw 'Explicit device inspection required; no installation or app-data access'}
$adb=Join-Path $AndroidSdk 'platform-tools\adb.exe'
if(!(Test-Path -LiteralPath $adb -PathType Leaf)){throw 'ADB missing'}
$rows=@(& $adb devices)
if($LASTEXITCODE){throw 'ADB failed'}
$devices=@($rows|ForEach-Object {if($_ -match '^(\S+)\s+device$'){$Matches[1]}})
if($devices.Count -ne 1){throw 'Connect exactly one authorized Android device'}
$serial=$devices[0]
$paths=@(& $adb -s $serial shell pm path de.julian.schulmanager.schul_manager_2)
if($LASTEXITCODE){throw 'Installed package unavailable'}
$base=@($paths|ForEach-Object {if($_ -match '^package:(/data/app/[A-Za-z0-9._~=+/-]+/base\.apk)$'){$Matches[1]}})
if($base.Count -ne 1){throw 'Installed base APK could not be identified'}
$out=Join-Path $OutputRoot ('AndroidUpdateReview_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out | Out-Null
$previous=Join-Path $out 'PreviousInstalledBase.apk'
# Read the installed program only, never its app-private records or tokens.
& $adb -s $serial pull $base[0] $previous
if($LASTEXITCODE -or !(Test-Path $previous -PathType Leaf)){throw 'Installed APK read failed'}
$p=Join-Path $PSScriptRoot 'Inspect-AndroidPilotUpdate.ps1'
& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $p -CandidateApk $CandidateApk -PreviousApk $previous -ExpectedLabel $ExpectedLabel -ExpectedVersion $ExpectedVersion -AndroidSdk $AndroidSdk | Tee-Object -FilePath "$out\APKInspection.json"
$exit=$LASTEXITCODE
"ANDROID_UPDATE_REVIEW | $out"
exit $exit
