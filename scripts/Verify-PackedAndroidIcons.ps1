[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Apk)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$Apk=(Resolve-Path -LiteralPath $Apk).Path
$sdk=if($env:ANDROID_SDK_ROOT){$env:ANDROID_SDK_ROOT}elseif($env:ANDROID_HOME){$env:ANDROID_HOME}else{Join-Path $env:LOCALAPPDATA 'Android\Sdk'}
$tools=Join-Path $sdk 'build-tools\36.0.0'
$aapt=Join-Path $tools 'aapt.exe'
$aapt2=Join-Path $tools 'aapt2.exe'
function Dump([string]$exe,[string[]]$arguments) {
 $lines=& $exe @arguments
 if($LASTEXITCODE){throw "Android resource inspection failed: $($arguments[0])"}
 return ($lines -join [string][char]10)
}
function Resource([string]$name) {
 $m=[regex]::Match($resources,('(?m)^    resource (0x[0-9a-fA-F]+) '+[regex]::Escape($name)+'[ \t]*$'))
 if(!$m.Success){throw "Missing packed resource $name"}
 $rest=$resources.Substring($m.Index+$m.Length)
 $end=[regex]::Match($rest,'(?m)^    resource |^  type |^Package ')
 $body=if($end.Success){$rest.Substring(0,$end.Index)}else{$rest}
 return [pscustomobject]@{Id=$m.Groups[1].Value;Body=$body}
}
function PackedFile($record,[string]$configuration,[string]$type) {
 $m=[regex]::Match($record.Body,('(?m)^\s*\('+[regex]::Escape($configuration)+'\) \(file\) (res/\S+) type='+$type+'\s*$'))
 if(!$m.Success){throw "Missing packed $type at $configuration"}
 return $m.Groups[1].Value
}
$resources=Dump $aapt2 @('dump','resources',$Apk)
$manifest=Dump $aapt @('dump','xmltree',$Apk,'AndroidManifest.xml')
$badging=Dump $aapt @('dump','badging',$Apk)
$raster=Resource 'mipmap/skolary_installer'
$adaptive=Resource 'mipmap/skolary_adaptive'
$foreground=Resource 'drawable/skolary_mark_foreground'
if($manifest -notmatch ('android:icon\([^)]+\)=@'+$raster.Id) -or
   $manifest -notmatch ('android:icon\([^)]+\)=@'+$adaptive.Id) -or
   $manifest -notmatch ('android:roundIcon\([^)]+\)=@'+$adaptive.Id) -or
   $adaptive.Body -notmatch '\(\) @mipmap/skolary_installer'){
 throw 'Packed manifest/fallback icon wiring mismatch'
}
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=[IO.Compression.ZipFile]::OpenRead($Apk)
$checked=0
try{
 $densities=[ordered]@{mdpi=160;hdpi=240;xhdpi=320;xxhdpi=480;xxxhdpi=640}
 foreach($density in $densities.Keys){
  $file=PackedFile $raster $density 'PNG'
  if($badging -notmatch ("application-icon-$($densities[$density]):'"+[regex]::Escape($file)+"'")){throw "Application icon resolution mismatch $density"}
  $entry=$zip.GetEntry($file);if($null -eq $entry){throw "Missing APK member $file"}
  $stream=$entry.Open()
  $actual=[Drawing.Bitmap]::new($stream)
  $source=[Drawing.Bitmap]::new((Join-Path $root "android/app/src/main/res/mipmap-$density/skolary_installer.png"))
  try{
   if($actual.Width -ne $source.Width -or $actual.Height -ne $source.Height){throw "Icon dimensions $density"}
   for($y=0;$y -lt $actual.Height;$y++){
    for($x=0;$x -lt $actual.Width;$x++){
     if($actual.GetPixel($x,$y).ToArgb() -ne $source.GetPixel($x,$y).ToArgb()){throw "Icon pixel mismatch $density at $x,$y"}
    }
   }
   $checked++
  }finally{$actual.Dispose();$source.Dispose();$stream.Dispose()}
 }
 foreach($version in @('anydpi-v26','anydpi-v33')){
  $path=PackedFile $adaptive $version 'XML'
  $tree=Dump $aapt @('dump','xmltree',$Apk,$path)
  if($tree -notmatch 'E: adaptive-icon' -or
     $tree -notmatch 'E: background[^\n]*\n\s*A: android:drawable\([^)]+\)=@0x0106000c' -or
     $tree -notmatch ('E: foreground[^\n]*\n\s*A: android:drawable\([^)]+\)=@'+$foreground.Id)){
   throw "Adaptive icon wiring mismatch $version"
  }
  if($version -eq 'anydpi-v33' -and $tree -notmatch ('E: monochrome[^\n]*\n\s*A: android:drawable\([^)]+\)=@'+$foreground.Id)){throw 'Adaptive monochrome mismatch'}
  $checked++
 }
 $vector=Dump $aapt @('dump','xmltree',$Apk,(PackedFile $foreground '' 'XML'))
 [xml]$sourceVector=Get-Content (Join-Path $root 'android/app/src/main/res/drawable/skolary_mark_foreground.xml') -Raw
 $ns='http://schemas.android.com/apk/res/android'
 $expected=@($sourceVector.SelectNodes('//path')|ForEach-Object {$_.GetAttribute('pathData',$ns)})
 $paths=@([regex]::Matches($vector,'android:pathData\([^)]+\)="([^"]+)"')|ForEach-Object {$_.Groups[1].Value})
 if($paths.Count -ne $expected.Count -or $expected.Count -ne 4){throw 'Packed vector geometry inventory'}
 for($i=0;$i -lt $expected.Count;$i++){if($paths[$i] -cne $expected[$i]){throw "Packed vector geometry mismatch $i"}}
 $checked++
}finally{$zip.Dispose()}
Write-Host "SKOLARY_PACKED_ANDROID_ICONS_OK | $checked resource variants | 5 raster pixel matches, 2 adaptive mappings, 4 vector paths"
