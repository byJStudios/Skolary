[CmdletBinding()]
param([string]$ActualRoot)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'SkolaryWindowsNativeAssets.psm1') -Force
if($ActualRoot){
 Assert-SkolaryWindowsNativeAssets -Root $ActualRoot
 Write-Host 'ACTUAL_NATIVE_ASSET_MAPPING_OK'
}
$root=Join-Path ([IO.Path]::GetTempPath()) ('SkolaryNativeAssetFixture_'+[guid]::NewGuid().ToString('N'))
$u=[Text.UTF8Encoding]::new($false)
$count=0
function Check([bool]$ok,[string]$label){if(!$ok){throw "FAIL $label"};$script:count++;Write-Host "PASS $label"}
function Reject([scriptblock]$action,[string]$label){$rejected=$false;try{& $action}catch{$rejected=$true};Check $rejected $label}
try{
 New-Item -ItemType Directory -Path "$root/data/flutter_assets" -Force|Out-Null
 [IO.File]::WriteAllText("$root/sqlite3.dll",'synthetic fixture only',$u)
 $manifest=Join-Path $root 'data/flutter_assets/NativeAssetsManifest.json'
 $key='package:sqlite3/src/ffi/libsqlite3.g.dart'
 $assets=@{};$assets[$key]=@('absolute','sqlite3.dll')
 $data=@{'format-version'=@(1,0,0);'native-assets'=@{windows_x64=$assets}}
 function Save{[IO.File]::WriteAllText($manifest,($data|ConvertTo-Json -Depth 8 -Compress),$u)}
 Save
 Assert-SkolaryWindowsNativeAssets -Root $root
 Check $true 'portable Windows SQLite mapping accepted'
 foreach($path in @('C:\dev\sqlite3.dll','../sqlite3.dll','sub/sqlite3.dll','sqlite3.dll:stream','missing.dll')){
  $assets[$key]=@('absolute',$path);Save
  Reject {Assert-SkolaryWindowsNativeAssets -Root $root} "nonportable or absent mapping rejected: $path"
 }
 $assets[$key]=@('system','sqlite3.dll');Save
 Reject {Assert-SkolaryWindowsNativeAssets -Root $root} 'unexpected load kind rejected'
 $assets[$key]=@('absolute','sqlite3.dll')
 $data.'native-assets'.windows_arm64=$assets;Save
 Reject {Assert-SkolaryWindowsNativeAssets -Root $root} 'unexpected target rejected'
 $data.'native-assets'.Remove('windows_arm64')
 $assets.Remove($key);Save
 Reject {Assert-SkolaryWindowsNativeAssets -Root $root} 'missing SQLite mapping rejected'
 Write-Host "WINDOWS_NATIVE_ASSETS_FIXTURES_OK | $count checks"
}finally{Remove-Item -LiteralPath $root -Recurse -Force}
