[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ArtifactDirectory)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
$target=Get-Content (Join-Path $root 'PilotTarget.json') -Raw|ConvertFrom-Json
if($target.origin -cne 'https://skolary-jstudios.pages.dev' -or
   $target.cloudUploads -ne ($target.ownerRevisionOptIn -eq $true) -or $target.revisionCutover -ne $false -or $target.parallelSignaturePortalPreview -eq $true -or $target.schoolWriterCompilePreview -eq $true){
 throw 'Unexpected pilot target'
}
$web=Join-Path $root 'web'
$expected=@{}
foreach($line in Get-Content (Join-Path $root 'WebSHA256SUMS.txt')){
 if($line -notmatch '^([a-fA-F0-9]{64})\s+(.+)$'){throw 'Invalid manifest'}
 $hash=$Matches[1];$name=$Matches[2]
 if($name.Contains('\') -or $name.StartsWith('/') -or ($name.Split('/') -contains '..') -or $expected.ContainsKey($name)){throw 'Invalid manifest path'}
 if((Get-FileHash -LiteralPath (Join-Path $web $name)).Hash -ne $hash){throw 'Local asset changed'}
 $expected.Add($name,$hash)
}
if(@(Get-ChildItem -LiteralPath $web -Recurse -File -Force).Count -ne $expected.Count){throw 'Unmanifested artifact'}
if($target.release -notmatch '^0\.8\.2\+(35|36|37|38|39)$'){throw 'Unknown pilot release'}
$zip=Join-Path $root ('Skolary_'+$target.release.Replace('+','_b')+'_Pages_POSIX.zip')
if(Test-Path -LiteralPath $zip){throw 'Output already exists'}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::Open($zip,[IO.Compression.ZipArchiveMode]::Create)
try{
 foreach($name in ($expected.Keys|Sort-Object)){
  # This is Flutter build metadata, not a runtime asset.
  if($name -eq 'private-preview/.last_build_id'){continue}
  [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
   $archive,(Join-Path $web $name),$name,[IO.Compression.CompressionLevel]::Optimal)|Out-Null
 }
}finally{$archive.Dispose()}
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try{
 if($archive.Entries.Count -ne ($expected.Count-1)){throw 'Archive file count mismatch'}
 $seen=@{}
 foreach($entry in $archive.Entries){
  $name=$entry.FullName
  if($name.Contains('\') -or !$expected.ContainsKey($name) -or $seen.ContainsKey($name)){throw "Invalid entry: $name"}
  $seen.Add($name,$true)
  $stream=$entry.Open()
  try{$sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}finally{$sha.Dispose()}}finally{$stream.Dispose()}
  if($actual -ne $expected[$name]){throw "Archive hash mismatch: $name"}
 }
}finally{$archive.Dispose()}
"POSIX_PAGES_ZIP_OK | $($seen.Count) files"
"ZIP=$zip"
"SHA256=$((Get-FileHash $zip).Hash)"
