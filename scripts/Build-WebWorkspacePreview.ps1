[CmdletBinding()]
param([string]$OutputRoot = (Join-Path $env:USERPROFILE 'Downloads\JStudios'))
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
$repo = Split-Path $PSScriptRoot -Parent
$head = (git -C $repo rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or @(git -C $repo status --porcelain).Count) { throw 'Clean source required.' }
$run = 'WebWorkspacePreview_{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
$out = Join-Path $OutputRoot $run
$fixture = Join-Path $out 'fixture'
$logs = Join-Path $out 'Logs'
$utf8 = New-Object System.Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$flutter = (Get-Command flutter -ErrorAction Stop).Source
$dart = (Get-Command dart -ErrorAction Stop).Source
function Run-Native {
    param([string]$Name,[string]$Exe,[string[]]$Arguments)
    $saved = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $Exe @Arguments 2>&1 | Out-File (Join-Path $logs "$Name.txt") -Encoding utf8
        $exit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $saved }
    Write-Host "$Name : exit $exit"
    if($exit -ne 0) { Get-Content (Join-Path $logs "$Name.txt") -Tail 30; throw "$Name failed." }
}
function Lock-Versions([string]$Path) {
    $versions=@{}; $name=$null
    foreach($line in [IO.File]::ReadAllLines($Path)) {
        if($line -match '^  ([a-zA-Z0-9_]+):$'){$name=$Matches[1]}
        if($name -and $line -match '^    version:\s*"?([^"\s]+)"?\s*$'){$versions[$name]=$Matches[1];$name=$null}
    }
    return $versions
}
$lockHash=(Get-FileHash (Join-Path $repo 'pubspec.lock')).Hash
Run-Native '00_Create' $flutter @('create','--platforms=web','--project-name=skolary_workspace_preview','--no-pub',$fixture)
$repoYaml=$repo.Replace('\','/').Replace("'","''")
$yaml=@"
name: skolary_workspace_preview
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
[IO.File]::WriteAllText((Join-Path $fixture 'pubspec.yaml'),$yaml,$utf8)
$assets=Join-Path $PSScriptRoot 'web-workspace-preview'
Copy-Item (Join-Path $assets 'fixture.dart.txt') (Join-Path $fixture 'lib/main.dart')
Copy-Item (Join-Path $assets 'index.html') (Join-Path $fixture 'web/index.html') -Force
Copy-Item (Join-Path $assets 'storage-lock.js') (Join-Path $fixture 'web/storage-lock.js')
Copy-Item (Join-Path $repo 'pubspec.lock') (Join-Path $fixture 'pubspec.lock')
Push-Location $fixture
try {
    Run-Native '01_Pub_Get' $flutter @('pub','get')
    $old=Lock-Versions (Join-Path $repo 'pubspec.lock')
    $new=Lock-Versions (Join-Path $fixture 'pubspec.lock')
    foreach($name in $old.Keys){if($new.ContainsKey($name) -and $new[$name] -ne $old[$name]){throw "Existing dependency changed: $name"}}
    Run-Native '02_SQLite_Worker' $dart @('run','sqflite_common_ffi_web:setup')
    Run-Native '03_Web_Build' $flutter @('build','web','--release','--no-pub','--no-web-resources-cdn','--dart-define=SKOLARY_SYNTHETIC_PREVIEW=true')
} finally { Pop-Location }
$node = (Get-Command node -ErrorAction Stop).Source
$chrome = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Run-Native '04_Chrome' $node @((Join-Path $assets 'browser_smoke.cjs'),(Join-Path $fixture 'build/web'),$chrome,$out)
Get-Content (Join-Path $logs '04_Chrome.txt')
if(!(Select-String -Path (Join-Path $logs '04_Chrome.txt') -Pattern '^WEB_WORKSPACE_PREVIEW_OK$' -Quiet)){throw 'Preview success marker missing'}
if((Get-FileHash (Join-Path $repo 'pubspec.lock')).Hash -ne $lockHash -or (git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Source changed during build'}
[IO.File]::WriteAllText((Join-Path $out 'Source.txt'),"Commit: $head | synthetic workspace only; no real authentication, licenses or cloud data",$utf8)
Write-Host "WEB_WORKSPACE_PREVIEW_BUILT | $out"
