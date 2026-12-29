[CmdletBinding()]
param(
 [Parameter(Mandatory)][string]$ArtifactDirectory,
 [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{40}$')][string]$ExpectedAppCommit,
 [Parameter(Mandatory)][switch]$ConfirmLocalBuild,
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios')
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if(!$ConfirmLocalBuild){throw 'Local staging only; no install or distribution'}
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -or @(git -C $repo status --porcelain).Count){throw 'Clean committed installer source required'}
$artifact=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
$src=Join-Path $artifact 'Skolary'
Import-Module (Join-Path $PSScriptRoot 'SkolaryWindowsNativeAssets.psm1') -Force
Assert-SkolaryWindowsNativeAssets -Root $src
$cfg=Get-Content -LiteralPath (Join-Path $artifact 'CandidateConfig.json') -Raw|ConvertFrom-Json
$source=Get-Content -LiteralPath (Join-Path $artifact 'Source.txt') -Raw
if(!$source.StartsWith("Commit: $ExpectedAppCommit |") -or !$cfg.localOnly -or !$cfg.centralAuthority -or !$cfg.legalGate -or $cfg.inspectionOnly -or
   $cfg.packageVersion -notmatch '^\d+\.\d+\.\d+\+\d+$' -or
   $cfg.adminEnabled -eq $cfg.testerCandidate -or $cfg.developerBadge -eq $cfg.testerCandidate){throw 'Artifact is not a verified integrated staging candidate'}
$pin=(Get-Content -LiteralPath (Join-Path $repo 'scripts/skolary-legal-bundle.sha256') -Raw).Trim()
if($pin -cne $cfg.legalPin){throw 'Exact current legal pin required'}
$legal=Join-Path $src 'data/flutter_assets/assets/legal/release_bundle.json'
Import-Module (Join-Path $PSScriptRoot 'SkolaryInstallerLegal.psm1') -Force
$null=Read-SkolaryInstallerLegalBundle -Path $legal -ExpectedSha256 $pin
$entries=@(Get-ChildItem -LiteralPath $src -Recurse -Force)
if((Get-Item -LiteralPath $src).Attributes -band [IO.FileAttributes]::ReparsePoint -or @($entries|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count){throw 'Linked payload prohibited'}
$files=@($entries|Where-Object {!$_.PSIsContainer})
$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$manifest=New-Object 'System.Collections.Generic.List[string]'
$paths=New-Object 'System.Collections.Generic.List[string]'
$utf8=[Text.UTF8Encoding]::new($false)
$exe=Join-Path $src 'schul_manager_2.exe'
if((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ine $cfg.executableSha256){throw 'Executable digest mismatch'}
foreach($line in Get-Content -LiteralPath (Join-Path $artifact 'WindowsSHA256SUMS.txt')){
 if($line -cnotmatch '^([a-f0-9]{64})  ([A-Za-z0-9._/+@()-]+)$'){throw 'Invalid manifest line'}
 $hash=$Matches[1];$rel=$Matches[2]
 if(!$seen.Add($rel) -or $rel.StartsWith('/') -or ($rel.Split('/') | Where-Object {$_ -in @('','.','..')})){throw 'Invalid asset path'}
 if($rel -cne 'schul_manager_2.exe' -and $rel -cnotmatch '^[A-Za-z0-9_.-]+\.dll$' -and $rel -cnotin @('data/app.so','data/icudtl.dat') -and !$rel.StartsWith('data/flutter_assets/')){throw 'Unexpected payload file'}
 if($rel -match '\.(db|sqlite|sqlite3|key|pem|pfx|p12|log|env|bak)$'){throw 'Sensitive file type rejected'}
 $path=Join-Path $src $rel
 $item=Get-Item -LiteralPath $path
 if($item.PSIsContainer -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $hash){throw 'Artifact file digest mismatch'}
 $manifest.Add("$hash"+[char]9+$item.Length+[char]9+$rel)
 $paths.Add($rel)
}
if($manifest.Count -ne $files.Count -or $manifest.Count -ne $cfg.files){throw 'Payload inventory mismatch'}
foreach($file in $files){$relative=$file.FullName.Substring($src.Length+1).Replace('\','/');if(!$seen.Contains($relative)){throw 'Unexpected file in payload'}}
$variant=if($cfg.testerCandidate){'tester'}else{'owner'}
$compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if(!(Test-Path -LiteralPath $compiler)){throw 'Installed .NET Framework C# compiler required'}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$out=Join-Path $OutputRoot ('WindowsSetup_'+$cfg.candidate.Replace(' ','_')+'_'+$variant+'_'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out|Out-Null
$payload=Join-Path $out 'Payload.zip';$manifestFile=Join-Path $out 'PayloadManifest.tsv'
[IO.File]::WriteAllLines($manifestFile,[string[]]$manifest,$utf8)
$zip=[IO.Compression.ZipFile]::Open($payload,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($relative in $paths){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $src $relative),$relative,[IO.Compression.CompressionLevel]::Optimal)}}finally{$zip.Dispose()}
# Independently verify the bytes packaged into the archive before compiling.
$zip=[IO.Compression.ZipFile]::OpenRead($payload)
try{
 if($zip.Entries.Count -ne $manifest.Count){throw 'Archive inventory mismatch'}
 $archiveSeen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $sha=[Security.Cryptography.SHA256]::Create()
 try{
  $expected=@{};foreach($line in $manifest){$parts=$line.Split([char]9);$expected[$parts[2]]=@($parts[0],[long]$parts[1])}
  foreach($entry in $zip.Entries){
   if(!$archiveSeen.Add($entry.FullName) -or !$expected.ContainsKey($entry.FullName)){throw 'Archive member mismatch'}
   $record=$expected[$entry.FullName]
   $stream=$entry.Open()
   try{$actual=([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant()}finally{$stream.Dispose()}
   if($entry.Length -ne $record[1] -or $actual -cne $record[0]){throw 'Archive content mismatch'}
  }
 }finally{$sha.Dispose()}
}finally{$zip.Dispose()}
$archiveHash=(Get-FileHash -LiteralPath $payload).Hash.ToLowerInvariant()
$manifestHash=(Get-FileHash -LiteralPath $manifestFile).Hash.ToLowerInvariant()
$releaseId=$cfg.packageVersion.Replace('+','-b')+'-'+$variant+'-'+$archiveHash.Substring(0,12)
$geometry=Join-Path $out 'SetupGeometry.cs'
& (Join-Path $PSScriptRoot 'Export-SetupGeometry.ps1') -Destination $geometry
$pins=Join-Path $out 'SetupPins.cs'
$versionParts=$cfg.packageVersion.Split([char[]]'.+' )
if($versionParts.Count -ne 4 -or @($versionParts|Where-Object { [long]$_ -gt 65535 }).Count){throw 'Installer file version out of range'}
$fileVersion=$versionParts -join '.'
$displayVersion=if($cfg.packageVersion -cin @('1.1.1+97','1.1.1+98','1.1.1+99','1.1.1+100','1.1.1+101','1.1.1+102','1.1.1+103','1.1.1+104','1.1.1+105','1.1.1+106','1.1.1+107')){'v1.1.1 Stable'}else{$cfg.packageVersion}
$pinSource=@"
[assembly: System.Reflection.AssemblyProduct("Skolary")]
[assembly: System.Reflection.AssemblyCompany("JStudios")]
[assembly: System.Reflection.AssemblyVersion("$fileVersion")]
[assembly: System.Reflection.AssemblyFileVersion("$fileVersion")]
internal static class SetupPins {
 internal const string Manifest = "$manifestHash";
 internal const string Archive = "$archiveHash";
 internal const string Legal = "$pin";
 internal const string Variant = "$variant";
 internal const string ReleaseId = "$releaseId";
 internal const string DisplayVersion = "$displayVersion";
}
"@
[IO.File]::WriteAllText($pins,$pinSource,$utf8)
$setup=Join-Path $out ("Skolary_Setup_"+$cfg.packageVersion.Replace('+','_b')+"_"+$variant+"_STAGING.exe")
$icon=Join-Path $repo 'windows/runner/resources/app_icon.ico'
$references=@('/r:System.dll','/r:System.Core.dll','/r:System.Drawing.dll','/r:System.Windows.Forms.dll','/r:System.Web.Extensions.dll','/r:System.IO.Compression.dll','/r:System.IO.Compression.FileSystem.dll')
& $compiler /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 ("/out:"+$setup) ("/win32icon:"+$icon) @references ("/resource:"+$payload+",SkolaryPayload") ("/resource:"+$manifestFile+",SkolaryManifest") ("/resource:"+$legal+",SkolaryLegal") (Join-Path $PSScriptRoot 'WindowsInstallerCore.cs') (Join-Path $PSScriptRoot 'WindowsInstaller.cs') (Join-Path $PSScriptRoot 'SetupHeader.cs') $geometry $pins
if($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $setup)){throw 'Installer compilation failed'}
$vi=(Get-Item -LiteralPath $setup).VersionInfo
if("$($vi.FileMajorPart).$($vi.FileMinorPart).$($vi.FileBuildPart).$($vi.FilePrivatePart)" -cne $fileVersion -or $vi.ProductName -cne 'Skolary'){throw 'Installer version resource mismatch'}
if((git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Installer source changed'}
$record=[ordered]@{schema=1;installerSource=$head;appSource=$ExpectedAppCommit;release=$cfg.packageVersion;variant=$variant;localOnly=$true;distributionApproved=$false;physicalInstallerTested=$false;payloadFiles=$manifest.Count;archiveSha256=$archiveHash;manifestSha256=$manifestHash;legalSha256=$pin;setupSha256=(Get-FileHash -LiteralPath $setup).Hash.ToLowerInvariant();setupFile=(Split-Path -Leaf $setup)}
[IO.File]::WriteAllText((Join-Path $out 'SetupEvidence.json'),($record|ConvertTo-Json),$utf8)
Write-Host "WINDOWS_SETUP_STAGED | $setup | $($manifest.Count) payload files"
