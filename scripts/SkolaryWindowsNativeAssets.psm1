Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# Flutter's packaged NativeAssetsManifest.json uses "absolute" as its asset
# loading kind, but Windows bundles the library by basename next to the EXE.
# Never permit a host-specific path in the distributable runtime mapping.
function Assert-SkolaryWindowsNativeAssets {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Root)
 $manifest=Join-Path $Root 'data/flutter_assets/NativeAssetsManifest.json'
 if(!(Test-Path -LiteralPath $manifest -PathType Leaf) -or
    (Get-Item -LiteralPath $manifest).Length -gt 65536){
  throw 'Missing or oversized Windows native assets manifest'
 }
 $data=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8|ConvertFrom-Json
 if(@($data.PSObject.Properties.Name).Count -ne 2 -or
    ($data.'format-version' -join '.') -cne '1.0.0' -or
    @($data.'native-assets'.PSObject.Properties.Name).Count -ne 1 -or
    $data.'native-assets'.PSObject.Properties.Name -cne 'windows_x64'){
  throw 'Unexpected Windows native assets manifest schema or architecture'
 }
 $assets=$data.'native-assets'.windows_x64
 $expected='package:sqlite3/src/ffi/libsqlite3.g.dart'
 if(!($assets.PSObject.Properties[$expected])){throw 'Missing SQLite native asset'}
 foreach($record in $assets.PSObject.Properties){
  $mapping=$record.Value
  if($record.Name -cnotmatch '^package:[a-z0-9_]+/[A-Za-z0-9_./]+\.dart$' -or
     $mapping -isnot [array] -or $mapping.Count -ne 2 -or
     $mapping[0] -cne 'absolute' -or $mapping[1] -isnot [string] -or
     $mapping[1] -cnotmatch '^[A-Za-z0-9_.-]+\.dll$' -or
     $mapping[1].StartsWith('.') -or
     !(Test-Path -LiteralPath (Join-Path $Root $mapping[1]) -PathType Leaf)){
   throw 'Non-portable or missing Windows native library mapping'
  }
 }
 if($assets.PSObject.Properties[$expected].Value[1] -cne 'sqlite3.dll'){
  throw 'Unexpected SQLite native library'
 }
}
Export-ModuleMember -Function Assert-SkolaryWindowsNativeAssets
