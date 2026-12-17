[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ArtifactDirectory)
$ErrorActionPreference='Stop'
$target=Get-Content (Join-Path $ArtifactDirectory 'PilotTarget.json') -Raw|ConvertFrom-Json
$origin='https://skolary-jstudios.pages.dev'
$stable=$target.stableWebRelease -eq $true
if($stable -and ($target.release -cnotin @('1.0.3+83','1.0.4+84','1.1.0+96') -or $target.releaseBuild -ne $true -or $target.testOnly -ne $false -or $target.localOnly -ne $false -or $target.ownerRevisionOptIn -ne $false -or $target.schoolWriterCompilePreview -eq $true -or $target.parallelSignaturePortalPreview -eq $true)){throw 'Invalid stable deployment target'}
if($target.origin -cne $origin -or $target.cloudUploads -ne ($stable -or $target.ownerRevisionOptIn -eq $true) -or
   $target.revisionCutover -ne $false){throw 'Unexpected deployment target'}
if($target.release -ceq '1.1.0+96' -and ($target.publicProfileCandidate -ne $true -or $target.profilePreview -ne $true -or $target.analyticsConsentUi -ne $true -or $target.ownerProfileAppTest -ne $false)){throw 'Incomplete v1.1.0 deployment target'}
$web=Join-Path $ArtifactDirectory 'web'
$expected=@{}
foreach($line in Get-Content (Join-Path $ArtifactDirectory 'WebSHA256SUMS.txt')){
 if($line -notmatch '^([a-fA-F0-9]{64})\s+(.+)$'){throw 'Invalid manifest'}
 $hash=$Matches[1];$name=$Matches[2].Replace('\','/')
 if($name.StartsWith('/') -or ($name.Split('/') -contains '..') -or $expected.ContainsKey($name)){throw 'Invalid manifest path'}
 if((Get-FileHash (Join-Path $web $name)).Hash -ne $hash){throw 'Local asset changed'}
 $expected.Add($name,$hash)
}
Add-Type -AssemblyName System.Net.Http
$handler=[System.Net.Http.HttpClientHandler]::new()
$handler.AllowAutoRedirect=$false
$handler.AutomaticDecompression=[Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
$client=[System.Net.Http.HttpClient]::new($handler)
$client.Timeout=[TimeSpan]::FromSeconds(25)
function Fetch([string]$route){
 $response=$client.GetAsync($origin+$route).GetAwaiter().GetResult()
 if([int]$response.StatusCode -ge 300 -and [int]$response.StatusCode -lt 400){
  $location=$response.Headers.Location
  $next=[Uri]::new([Uri]($origin+$route),$location)
  if($next.GetLeftPart([UriPartial]::Authority) -cne $origin){$response.Dispose();throw 'Unexpected cross-origin redirect'}
  $expectedPath=if($route -eq '/'){'/private-preview/'}elseif($route.EndsWith('/index.html')){$route.Substring(0,$route.Length-10)}elseif($route.EndsWith('.html')){$route.Substring(0,$route.Length-5)}else{''}
  if(!$expectedPath -or $next.AbsolutePath -cne $expectedPath -or $next.Query -or $next.Fragment){$response.Dispose();throw "Unexpected redirect for $route"}
  $response.Dispose()
  $response=$client.GetAsync($next).GetAwaiter().GetResult()
 }
 if([int]$response.StatusCode -ne 200){$code=[int]$response.StatusCode;$response.Dispose();throw "HTTP $code for $route"}
 return $response
}
try{
 $count=0
 foreach($name in ($expected.Keys|Sort-Object)){
  if($name -in @('_headers','_redirects','private-preview/.last_build_id')){continue}
  $route='/'+(($name.Split('/')|ForEach-Object {[Uri]::EscapeDataString($_)}) -join '/')
  $response=Fetch $route
  try{
   $bytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
   $sha=[Security.Cryptography.SHA256]::Create()
   try{$actual=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}finally{$sha.Dispose()}
   if($actual -ne $expected[$name]){throw "Hosted asset mismatch: $name"}
   if($name -eq 'skolary-auth/redirect.html'){
    if(!$response.Headers.Contains('X-Frame-Options') -or ($response.Headers.GetValues('X-Frame-Options') -join ',') -ne 'SAMEORIGIN'){throw 'Callback framing header mismatch'}
   }
   if($name.EndsWith('.wasm') -and $response.Content.Headers.ContentType.MediaType -ne 'application/wasm'){throw "Incorrect WASM MIME type: $name"}
   $count++
  }finally{$response.Dispose()}
 }
 $root=Fetch '/'
 $root.Dispose()
 "HOSTED_ASSET_VERIFICATION_OK | $count files | $origin"
}finally{$client.Dispose()}