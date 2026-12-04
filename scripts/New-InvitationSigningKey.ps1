[CmdletBinding()]
param([switch]$ConfirmNewKey)
$ErrorActionPreference='Stop'
if(!$ConfirmNewKey){throw 'Explicit owner confirmation required'}
$repo=Split-Path $PSScriptRoot -Parent
$publicPath=Join-Path $repo 'config/jstudios_public_key.txt'
$oldPublic=[IO.File]::ReadAllText($publicPath).Trim()
if($oldPublic -cnotmatch '^[A-Za-z0-9_-]{43}$'){throw 'Invalid existing public pin'}
$folder=Join-Path $env:LOCALAPPDATA 'JStudios/SkolarySigning/Rotation_20261130'
if(Test-Path -LiteralPath $folder){throw 'Rotation folder already exists; do not generate a second key'}
Add-Type -AssemblyName System.Security
$seed=New-Object byte[] 32
$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
try{
 $rng.GetBytes($seed)
 Push-Location $repo
 try{
  $public=([Convert]::ToBase64String($seed) | dart --packages=.dart_tool/package_config.json scripts/derive_invitation_public_key.dart).Trim()
  if($LASTEXITCODE -or $public -cnotmatch '^[A-Za-z0-9_-]{43}$' -or $public -ceq $oldPublic){throw 'Public derivation failed'}
 }finally{Pop-Location}
 $protected=[Security.Cryptography.ProtectedData]::Protect($seed,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
 New-Item -ItemType Directory -Path $folder | Out-Null
 $backup=Join-Path $folder 'invitation-key.dpapi'
 [IO.File]::WriteAllBytes($backup,$protected)
 if((Get-Item -LiteralPath $backup).Length -le 32){throw 'Protected backup write failed'}
 $utf8=[Text.UTF8Encoding]::new($false)
 [IO.File]::WriteAllText((Join-Path $folder 'public-key.txt'),$public,$utf8)
 [IO.File]::WriteAllText((Join-Path $folder 'previous-public-key.txt'),$oldPublic,$utf8)
 $tmp=$publicPath+'.rotation.tmp'
 if(Test-Path -LiteralPath $tmp){throw 'Temporary pin already exists'}
 [IO.File]::WriteAllText($tmp,$public,$utf8)
 [IO.File]::Replace($tmp,$publicPath,(Join-Path $folder 'previous-pin.txt'))
 if([IO.File]::ReadAllText($publicPath).Trim() -cne $public){throw 'Public pin readback failed'}
 Write-Host 'NEW_INVITATION_KEY_CREATED; PUBLIC_PIN_UPDATED; PROTECTED_LOCAL_BACKUP_WRITTEN'
 Write-Host "Backup folder: $folder"
}finally{
 [Array]::Clear($seed,0,$seed.Length)
 $rng.Dispose()
}