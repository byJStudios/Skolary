[CmdletBinding()]
param(
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'),
    [string]$Chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe',
    [switch]$AllowDirty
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
$run = 'WebBackupProbe_{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
$out = Join-Path $OutputRoot $run
$fixture = Join-Path $out 'fixture'
$logs = Join-Path $out 'Logs'
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$status = 'WEB_BACKUP_PROBE_FAILED'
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
    [IO.File]::WriteAllLines((Join-Path $out 'Source.txt'),[string[]]@("Commit: $head","Dirty: $dirty","Experimental browser dependency: sqflite_common_ffi_web 1.2.0"),$utf8)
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
  archive: 4.7.1
flutter:
  uses-material-design: true
"@
    [IO.File]::WriteAllText((Join-Path $fixture 'pubspec.yaml'),$yaml,$utf8)
    Copy-Item (Join-Path $PSScriptRoot 'web-probe/backup_fixture.dart.txt') (Join-Path $fixture 'lib/main.dart')
    Copy-Item (Join-Path $repo 'test/support/revision_probe_cloud.dart') (Join-Path $fixture 'lib/revision_probe_cloud.dart')
    Copy-Item (Join-Path $repo 'pubspec.lock') (Join-Path $fixture 'pubspec.lock')
    Push-Location $fixture
    try {
        Run-Native '01_Pub_Get' $flutter @('pub','get')
        $old = Lock-Versions (Join-Path $repo 'pubspec.lock')
        $new = Lock-Versions (Join-Path $fixture 'pubspec.lock')
        foreach ($name in $old.Keys) {
            if ($new.ContainsKey($name) -and $new[$name] -ne $old[$name]) {
                throw "Existing package version changed in probe: $name"
            }
        }
        if ($new['sqflite_common_ffi_web'] -ne '1.2.0') { throw 'Unexpected browser dependency.' }
        Run-Native '02_SQLite_Worker' $dart @('run','sqflite_common_ffi_web:setup')
        Run-Native '03_Web_Build' $flutter @('build','web','--no-pub','--release','--no-web-resources-cdn','--dart-define=SKOLARY_PRIVATE_WEB_PREVIEW=true','--dart-define=SKOLARY_WEB_MANUAL_SYNC_REVIEW=true')
        Run-Native '04_Chrome' $node @((Join-Path $PSScriptRoot 'web-probe/backup_browser_probe.cjs'),(Join-Path $fixture 'build/web'),$Chrome,(Join-Path $out 'Downloads'))
        if (!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^BROWSER_STORAGE_LOSS_RECOVERY_OK$' -Quiet)) {
            throw 'Full storage loss recovery evidence missing.'
        }
        if (!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^WEB_BACKUP_PROBE_OK$' -Quiet)) {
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
    $status = 'WEB_BACKUP_PROBE_OK'
    Write-Host $status
} finally {
    [IO.File]::WriteAllText((Join-Path $out 'Status.txt'),"$status | $head",$utf8)
    $hashes = @(Get-ChildItem $logs -File | Sort-Object Name | ForEach-Object {
        '{0}  Logs/{1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.Name
    })
    [IO.File]::WriteAllLines((Join-Path $out 'SHA256SUMS.txt'),[string[]]$hashes,$utf8)
    Write-Host "Probe evidence: $out"
}
