[CmdletBinding()]
param(
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'),
    [string]$Chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe',
    [switch]$AllowDirty,
    [switch]$ReceiveSync,
    [switch]$ProfilePhoto
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
$repo = Split-Path $PSScriptRoot -Parent
$utf8 = New-Object System.Text.UTF8Encoding($false)
$head = (git -C $repo rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Git repository required.' }
$dirty = @(git -C $repo status --porcelain).Count -gt 0
if ($dirty -and !$AllowDirty) { throw 'Commit the source before running this probe.' }
if (!(Test-Path -LiteralPath $Chrome -PathType Leaf)) { throw 'Chrome executable not found.' }
if($ReceiveSync -and $ProfilePhoto){throw 'Choose one probe mode.'}
$probeName = if($ReceiveSync){'WebReceiveProbe'}elseif($ProfilePhoto){'WebProfilePhotoProbe'}else{'WebStorageProbe'}
$run = ($probeName+'_{0}_{1}') -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
$out = Join-Path $OutputRoot $run
$fixture = Join-Path $out 'fixture'
$logs = Join-Path $out 'Logs'
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$status = 'WEB_STORAGE_PROBE_FAILED'
$lockHash = (Get-FileHash (Join-Path $repo 'pubspec.lock') -Algorithm SHA256).Hash
function Run-Native {
    param([string]$Name,[string]$Exe,[string[]]$Arguments)
    $saved = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $Exe @Arguments 2>&1 | Out-File (Join-Path $logs "$Name.txt") -Encoding utf8
        $exit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $saved
    }
    Write-Host "$Name : exit $exit"
    if ($exit -ne 0) {
        Get-Content (Join-Path $logs "$Name.txt") -Tail 30
        throw "$Name failed."
    }
}
function Lock-Versions([string]$Path) {
    $versions = @{}
    $name = $null
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line -match '^  ([a-zA-Z0-9_]+):$') { $name = $Matches[1] }
        if ($name -and $line -match '^    version:\s*"?([^"\s]+)"?\s*$') {
            $versions[$name] = $Matches[1]
            $name = $null
        }
    }
    return $versions
}
try {
    [IO.File]::WriteAllLines((Join-Path $out 'Source.txt'),[string[]]@("Commit: $head","Dirty: $dirty","Experimental browser dependency: sqflite_common_ffi_web 1.2.0","ReceiveSync: $([bool]$ReceiveSync)","ProfilePhoto: $([bool]$ProfilePhoto)"),$utf8)
    $flutter = (Get-Command flutter -ErrorAction Stop).Source
    $dart = (Get-Command dart -ErrorAction Stop).Source
    $node = (Get-Command node -ErrorAction Stop).Source
    Run-Native '00_Create' $flutter @('create','--platforms=web','--project-name=skolary_web_probe','--no-pub',$fixture)
    $repoYaml = $repo.Replace('\','/').Replace("'","''")
    $yaml = @"
name: skolary_web_probe
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: 1.11.1
  schul_manager_2:
    path: '$repoYaml'
  sqflite_common_ffi_web: 1.2.0
  web: 1.1.2
flutter:
  uses-material-design: true
"@
    if($ReceiveSync){
        $yaml=$yaml.Replace('  material_ui: 1.11.1','  http: 1.6.0')
        $fixtureSource='web-probe/receive_fixture.dart.txt'
        Copy-Item (Join-Path $PSScriptRoot 'web-probe/receive_auth_fixture.js') (Join-Path $fixture 'web/receive_auth_fixture.js')
        $index=Join-Path $fixture 'web/index.html'
        $html=[IO.File]::ReadAllText($index)
        if(!$html.Contains('<head>')){throw 'Fixture HTML head missing'}
        [IO.File]::WriteAllText($index,$html.Replace('<head>','<head><script src="receive_auth_fixture.js"></script>'),$utf8)
    }elseif($ProfilePhoto){
        $yaml=$yaml.Replace('  sqflite_common_ffi_web: 1.2.0','  image: ^4.12.0')
        $fixtureSource='web-probe/profile_fixture.dart.txt'
    }else{$fixtureSource='web-probe/fixture.dart.txt'}
    [IO.File]::WriteAllText((Join-Path $fixture 'pubspec.yaml'),$yaml,$utf8)
    Copy-Item (Join-Path $PSScriptRoot $fixtureSource) (Join-Path $fixture 'lib/main.dart')
    Copy-Item (Join-Path $repo 'pubspec.lock') (Join-Path $fixture 'pubspec.lock')
    Push-Location $fixture
    try {
        if($ReceiveSync -or $ProfilePhoto){Run-Native '01_Pub_Get' $flutter @('pub','get','--offline')}
        else{Run-Native '01_Pub_Get' $flutter @('pub','get')}
        $old = Lock-Versions (Join-Path $repo 'pubspec.lock')
        $new = Lock-Versions (Join-Path $fixture 'pubspec.lock')
        foreach ($name in $old.Keys) {
            if ($new.ContainsKey($name) -and $new[$name] -ne $old[$name]) {
                throw "Existing package version changed in probe: $name"
            }
        }
        if(!$ProfilePhoto){
            if ($new['sqflite_common_ffi_web'] -ne '1.2.0') { throw 'Unexpected browser dependency.' }
            Run-Native '02_SQLite_Worker' $dart @('run','sqflite_common_ffi_web:setup')
        }
        $buildArgs=@('build','web','--no-pub','--release','--no-web-resources-cdn')
        if($ReceiveSync){$buildArgs+=@('--dart-define=SKOLARY_PRIVATE_WEB_PREVIEW=true','--dart-define=SKOLARY_PILOT_WEB=true','--dart-define=SKOLARY_STABLE_BRANDING=true','--dart-define=SKOLARY_LEGAL_GATE_REQUIRED=true','--dart-define=SKOLARY_ADMISSION_DIRECTORY_ENABLED=true','--dart-define=SKOLARY_STABLE_WEB_RELEASE=true','--dart-define=SKOLARY_WEB_SYNC_INSPECTION=true','--dart-define=SKOLARY_WEB_CLOUD_BACKUP=true','--dart-define=SKOLARY_WEB_MANUAL_SYNC_REVIEW=true','--dart-define=SKOLARY_WEB_AUTO_RECEIVE=true','--dart-define=SKOLARY_WEB_SILENT_RECEIVE=true','--dart-define=SKOLARY_BROWSER_AUTH_PROBE=true','--dart-define=SKOLARY_MS_TENANT_ID=00000000-0000-0000-0000-000000000001','--base-href=/private-preview/')}
        Run-Native '03_Web_Build' $flutter $buildArgs
        if($ReceiveSync){
            # A temporary leaf key and isolated Chromium host mapping, no real Graph
            # requests, system trust changes or user browser/profile changes.
            $tls=Join-Path $env:TEMP ('skolary-receive-tls-'+[guid]::NewGuid().ToString('N'))
            New-Item $tls -ItemType Directory|Out-Null
            $cert=$null
            try {
                $cert=New-SelfSignedCertificate -DnsName 'skolary-jstudios.pages.dev' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(1) -KeyExportPolicy Exportable
                $pw=[guid]::NewGuid().ToString('N')
                Export-Certificate -Cert $cert -FilePath (Join-Path $tls 'fixture.cer')|Out-Null
                Export-PfxCertificate -Cert $cert -FilePath (Join-Path $tls 'fixture.p12') -Password (ConvertTo-SecureString $pw -AsPlainText -Force)|Out-Null
                $env:SKOLARY_TEST_TLS_DIRECTORY=$tls;$env:SKOLARY_TEST_TLS_PASSWORD=$pw
                Run-Native '04_Chrome' $node @((Join-Path $PSScriptRoot 'web-probe/browser_probe.cjs'),(Join-Path $fixture 'build/web'),$Chrome,'canonical-sync')
            } finally {
                Remove-Item Env:\SKOLARY_TEST_TLS_DIRECTORY,Env:\SKOLARY_TEST_TLS_PASSWORD -ErrorAction SilentlyContinue
                if($cert){Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -Force}
                Remove-Item $tls -Recurse -Force
            }
        }elseif($ProfilePhoto){
            Run-Native '04_Chrome' $node @((Join-Path $PSScriptRoot 'web-probe/browser_probe.cjs'),(Join-Path $fixture 'build/web'),$Chrome,'profile-local')
            if (!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^PROFILE_RELOAD_AND_DELETE_OK$' -Quiet)) {throw 'Profile success marker missing.'}
            if (!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^PROFILE_PARALLEL_DOCUMENTS_OK$' -Quiet)) {throw 'Parallel profile marker missing.'}
        }else{
            Run-Native '04_Chrome' $node @((Join-Path $PSScriptRoot 'web-probe/browser_probe.cjs'),(Join-Path $fixture 'build/web'),$Chrome)
        }
        if (!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^WEB_STORAGE_PROBE_OK$' -Quiet)) {
            throw 'Browser success marker missing.'
        }
    } finally {
        Pop-Location
    }
    if ((Get-FileHash (Join-Path $repo 'pubspec.lock') -Algorithm SHA256).Hash -ne $lockHash) {
        throw 'Main dependency lock changed.'
    }
    if ((git -C $repo rev-parse HEAD).Trim() -ne $head) { throw 'Source HEAD changed during probe.' }
    if (!$dirty -and @(git -C $repo status --porcelain).Count) { throw 'Main working tree changed.' }
    $status = 'WEB_STORAGE_PROBE_OK'
    Write-Host $status
} finally {
    [IO.File]::WriteAllText((Join-Path $out 'Status.txt'),"$status | $head",$utf8)
    $hashes = @(Get-ChildItem $logs -File | Sort-Object Name | ForEach-Object {
        '{0}  Logs/{1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.Name
    })
    [IO.File]::WriteAllLines((Join-Path $out 'SHA256SUMS.txt'),[string[]]$hashes,$utf8)
    Write-Host "Probe evidence: $out"
}
