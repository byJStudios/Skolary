[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$Apk,
 [Parameter(Mandatory=$true)][ValidateSet('Enabled','Disabled')][string]$Expected,
 [string]$AndroidSdk=(Join-Path $env:LOCALAPPDATA 'Android\Sdk')
)
$ErrorActionPreference='Stop'
$apkPath=(Resolve-Path -LiteralPath $Apk).Path
$aapt=Join-Path $AndroidSdk 'build-tools\36.0.0\aapt.exe'
if(!(Test-Path -LiteralPath $aapt -PathType Leaf)){throw 'Android manifest inspection tool missing'}
$permissions=@(& $aapt dump permissions $apkPath)
if($LASTEXITCODE){throw 'APK permissions inspection failed'}
$hasPermission=@($permissions|Where-Object {$_ -match "^uses-permission:\s+name='android\.permission\.REQUEST_INSTALL_PACKAGES'"}).Count -eq 1
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=[IO.Compression.ZipFile]::OpenRead($apkPath)
$hasChannel=$false
try {
 $dex=@($zip.Entries|Where-Object {$_.FullName -match '^classes[0-9]*\.dex$'})
 if(!$dex.Count){throw 'APK contains no DEX'}
 foreach($entry in $dex){
  if($entry.Length -gt 67108864){throw 'Unexpected oversized DEX'}
  $stream=$entry.Open()
  $buffer=[IO.MemoryStream]::new()
  try{
   $stream.CopyTo($buffer)
   if([Text.Encoding]::ASCII.GetString($buffer.ToArray()).Contains('jstudios/skolary/ota_install')){$hasChannel=$true}
  }finally{$buffer.Dispose();$stream.Dispose()}
 }
}finally{$zip.Dispose()}
$enabled=$Expected -ceq 'Enabled'
if($hasPermission -ne $enabled -or $hasChannel -ne $enabled){
 throw "Native Android OTA mismatch: expected=$Expected permission=$hasPermission channel=$hasChannel"
}
Write-Host "ANDROID_OTA_APK_VERIFIED | Expected=$Expected | Permission=$hasPermission | Channel=$hasChannel"