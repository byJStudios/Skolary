[CmdletBinding()]
param(
 [Parameter(Mandatory)][string]$SourceApk,
 [Parameter(Mandatory)][string]$SignedApk,
 [Parameter(Mandatory)][string]$PreviousApk,
 [Parameter(Mandatory)][string]$VaultModule
)
$ErrorActionPreference='Stop'
if(Test-Path -LiteralPath $SignedApk){throw 'Refusing to overwrite an APK'}
$SourceApk=(Resolve-Path -LiteralPath $SourceApk).Path
$PreviousApk=(Resolve-Path -LiteralPath $PreviousApk).Path
$VaultModule=(Resolve-Path -LiteralPath $VaultModule).Path
$key=Join-Path $env:LOCALAPPDATA 'JStudios\Skolary\Signing\skolary-release.p12'
$java=Join-Path $env:JAVA_HOME 'bin\java.exe'
$tools=Join-Path $env:LOCALAPPDATA 'Android\Sdk\build-tools\36.0.0'
$jar=Join-Path $tools 'lib\apksigner.jar'
$signer=Join-Path $tools 'apksigner.bat'
$zipalign=Join-Path $tools 'zipalign.exe'
foreach($p in @($key,$java,$jar,$signer,$zipalign,$VaultModule)){if(!(Test-Path -LiteralPath $p -PathType Leaf)){throw 'Missing signing prerequisite'}}
Import-Module $VaultModule -Force
if(!(Test-Path -LiteralPath (Get-SkolaryVaultPath) -PathType Leaf)){throw 'Local signing vault absent'}
function Get-Cert([string]$apk,[int]$api){
 $lines=@(& $signer verify --verbose --print-certs --min-sdk-version $api --max-sdk-version $api $apk)
 if($LASTEXITCODE){throw "Signature invalid for API $api"}
 $certs=@($lines|ForEach-Object {if($_ -match '^Signer #1 certificate SHA-256 digest: ([0-9a-fA-F]{64})$'){$Matches[1].ToLowerInvariant()}}|Sort-Object -Unique)
 if($certs.Count -ne 1){throw "Expected single signer for API $api"}
 return $certs[0]
}
$apis=@(24,32,33,36,37)
$previous=@{};foreach($api in $apis){$previous[$api]=Get-Cert $PreviousApk $api}
$secure=Get-SkolarySigningCredential android
$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try{
 $password=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
 if(!$password -or $password -match '[\r\n]'){throw 'Invalid signing credential'}
 $tokens=@('-jar',$jar,'sign','--out',$SignedApk,'--ks',$key,'--ks-type','PKCS12','--ks-key-alias','skolary-release','--ks-pass','stdin','--key-pass','stdin',$SourceApk)
 if(@($tokens|Where-Object {$_ -match '["\r\n]'}).Count){throw 'Invalid signer argument'}
 $start=[Diagnostics.ProcessStartInfo]::new()
 $start.FileName=$java
 $start.Arguments=($tokens|ForEach-Object {'"'+$_+'"'}) -join ' '
 $start.UseShellExecute=$false
 $start.RedirectStandardInput=$true
 $proc=[Diagnostics.Process]::Start($start)
 try{
  $bytes=[Text.Encoding]::UTF8.GetBytes($password+[char]10+$password+[char]10)
  try{$proc.StandardInput.BaseStream.Write($bytes,0,$bytes.Length);$proc.StandardInput.BaseStream.Close()}finally{[Array]::Clear($bytes,0,$bytes.Length)}
  if(!$proc.WaitForExit(120000)){$proc.Kill();throw 'Local APK signing timed out'}
  if($proc.ExitCode){throw 'Local APK signing failed'}
 }finally{$proc.Dispose()}
}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr);$secure.Dispose();$password=$null}
foreach($api in $apis){if((Get-Cert $SignedApk $api) -cne $previous[$api]){throw "APK signer continuity failed for API $api"}}
& $zipalign -c -P 16 4 $SignedApk
if($LASTEXITCODE){throw 'APK alignment failed'}
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Get-PayloadMap([string]$path){
 $z=[IO.Compression.ZipFile]::OpenRead($path);$sha=[Security.Cryptography.SHA256]::Create()
 $map=New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
 try{foreach($e in $z.Entries){
  if($e.FullName.EndsWith('/') -or $e.FullName -match '^META-INF/(MANIFEST\.MF|[^/]+\.(SF|RSA|DSA|EC)|SIG-[^/]+)$'){continue}
  $s=$e.Open();try{$h=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','').ToLowerInvariant()}finally{$s.Dispose()}
  $map.Add($e.FullName,$h)
 }}finally{$sha.Dispose();$z.Dispose()}
 return ,$map
}
$a=Get-PayloadMap $SourceApk;$b=Get-PayloadMap $SignedApk
if($a.Count -ne $b.Count -or !$a.Count){throw 'APK payload count mismatch'}
foreach($entry in $a.Keys){if(!$b.ContainsKey($entry) -or $b[$entry] -cne $a[$entry]){throw 'APK payload changed'}}
$proof=[ordered]@{sourceSha256=(Get-FileHash $SourceApk).Hash.ToLowerInvariant();sha256=(Get-FileHash $SignedApk).Hash.ToLowerInvariant();previousSha256=(Get-FileHash $PreviousApk).Hash.ToLowerInvariant();payloadEntries=$a.Count;verifiedApi=$apis;distributionApproved=$false}
[IO.File]::WriteAllText((Join-Path (Split-Path $SignedApk) 'SigningEvidence.json'),($proof|ConvertTo-Json -Depth 4),[Text.UTF8Encoding]::new($false))
Write-Host 'LOCAL_RELEASE_APK_SIGNATURE_OK'
