[CmdletBinding()]
param([Parameter(Mandatory)][string]$SetupDirectory)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $SetupDirectory).Path
$evidence=Get-Content -LiteralPath (Join-Path $root 'SetupEvidence.json') -Raw|ConvertFrom-Json
if(!$evidence.localOnly -or $evidence.distributionApproved -or $evidence.setupFile -notmatch '^Skolary_Setup_[A-Za-z0-9._]+_STAGING\.exe$'){throw 'Only staged installer evidence accepted'}
$setup=Join-Path $root $evidence.setupFile
if((Get-FileHash -LiteralPath $setup).Hash -ine $evidence.setupSha256){throw 'Setup hash mismatch'}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('SkolarySetupProbe_'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp|Out-Null
try{
 $compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
 $references=@('/r:System.dll','/r:System.Core.dll','/r:System.Web.Extensions.dll','/r:System.IO.Compression.dll','/r:System.IO.Compression.FileSystem.dll')
 $probe=Join-Path $temp 'Probe.exe'
 & $compiler /nologo /target:exe /codepage:65001 ("/out:"+$probe) @references (Join-Path $PSScriptRoot 'WindowsInstallerCore.cs') (Join-Path $PSScriptRoot 'WindowsInstallerPackageProbe.cs')
 if($LASTEXITCODE -ne 0){throw 'Package probe compile failed'}
 & $probe $setup
 if($LASTEXITCODE -ne 0){throw 'Package probe failed'}
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
