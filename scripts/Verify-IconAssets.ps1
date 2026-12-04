[CmdletBinding()]
param([string]$WebDirectory)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path $PSScriptRoot -Parent
$manifest=Get-Content (Join-Path $root 'brand/skolary-icon-assets.json') -Raw -Encoding UTF8|ConvertFrom-Json
$expected=@('brand/skolary-icon.svg','brand/ios/AppIcon.appiconset/AppIcon-1024.png',
 'brand/ios/AppIcon.appiconset/Contents.json','windows/runner/resources/app_icon.ico',
 'android/app/src/main/res/drawable/skolary_mark_foreground.xml','android/app/src/main/res/mipmap-anydpi-v26/skolary_adaptive.xml',
 'android/app/src/main/res/mipmap-anydpi-v33/skolary_adaptive.xml','android/app/src/main/res/values/skolary_launcher.xml',
 'scripts/web-private-preview/favicon.png','scripts/web-private-preview/favicon.ico','scripts/web-private-preview/favicon.svg',
 'scripts/web-private-preview/apple-touch-icon.png',
 'scripts/web-private-preview/icons/Icon-192.png','scripts/web-private-preview/icons/Icon-512.png',
 'scripts/web-private-preview/icons/Icon-maskable-192.png','scripts/web-private-preview/icons/Icon-maskable-512.png')
foreach($density in @('mdpi','hdpi','xhdpi','xxhdpi','xxxhdpi')){$expected+="android/app/src/main/res/mipmap-$density/skolary_installer.png"}
if($manifest.pillow -cne '12.3.0' -or @($manifest.files.PSObject.Properties).Count -ne $expected.Count){throw 'Unexpected icon asset manifest'}
function Verify-Hash([string]$path,[string]$hash){
 if($hash -cnotmatch '^[a-f0-9]{64}$' -or !(Test-Path -LiteralPath $path -PathType Leaf) -or
   (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $hash){throw "Icon integrity mismatch: $path"}
}
Verify-Hash (Join-Path $root 'brand/skolary-icon-source.json') $manifest.source_sha256
$count=0;$webCount=0
foreach($name in $expected){
 $property=$manifest.files.PSObject.Properties[$name]
 if($null -eq $property){throw "Missing icon manifest entry: $name"}
 Verify-Hash (Join-Path $root $name) $property.Value
 $count++
 if($WebDirectory -and $name.StartsWith('scripts/web-private-preview/')){
  Verify-Hash (Join-Path $WebDirectory $name.Substring('scripts/web-private-preview/'.Length)) $property.Value
  $webCount++
 }
}
# Verify the app/launcher split, not merely the asset bytes.
$android=Join-Path $root 'android/app/src/main'
[xml]$native=Get-Content (Join-Path $android 'AndroidManifest.xml') -Raw -Encoding UTF8
$ns='http://schemas.android.com/apk/res/android'
$app=$native.manifest.application
$activity=@($app.activity | Where-Object {$_.GetAttribute('name',$ns) -ceq '.MainActivity'})
if($app.GetAttribute('icon',$ns) -cne '@mipmap/skolary_installer' -or
   $app.GetAttribute('roundIcon',$ns) -cne '@mipmap/skolary_adaptive' -or
   $activity.Count -ne 1 -or $activity[0].GetAttribute('icon',$ns) -cne '@mipmap/skolary_adaptive'){
  throw 'Android application/launcher icon wiring changed'
}
if(Test-Path (Join-Path $android 'res/mipmap-anydpi-v26/ic_launcher.xml')){
  throw 'Obsolete adaptive override would hide the installer raster icon'
}
if(@(Get-ChildItem (Join-Path $android 'res') -Recurse -File | Where-Object Name -In 'ic_launcher.png','ic_launcher_foreground.xml').Count){
  throw 'Obsolete generic launcher assets present'
}
Write-Host "SKOLARY_ICON_INTEGRITY_OK | $count source assets, $webCount packaged web assets"
