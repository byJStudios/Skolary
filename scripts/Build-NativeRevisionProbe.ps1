[CmdletBinding()]
param(
 [ValidateSet('windows','android')][string]$Platform='windows',
 [string]$OutputRoot=(Join-Path $env:USERPROFILE 'Downloads\JStudios')
)
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1')
$repo=Split-Path $PSScriptRoot -Parent
$head=(git -C $repo rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or @(git -C $repo status --porcelain).Count){throw 'Commit source first.'}
$out=Join-Path $OutputRoot ('NativeRevisionProbe_{0}_{1}_{2}' -f $Platform,(Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8)))
$fixture=Join-Path $out 'fixture'
$logs=Join-Path $out 'Logs'
$report=Join-Path $out 'Result.txt'
$utf8=New-Object System.Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $logs -Force|Out-Null
Write-Host "NATIVE_PROBE_OUTPUT=$out"
function Run-Native([string]$Name,[string]$Exe,[string[]]$Arguments){
 $saved=$ErrorActionPreference
 try{$ErrorActionPreference='Continue';& $Exe @Arguments 2>&1|Out-File (Join-Path $logs "$Name.txt") -Encoding utf8;$exit=$LASTEXITCODE}
 finally{$ErrorActionPreference=$saved}
 Write-Host "$Name : exit $exit"
 if($exit -ne 0){Get-Content (Join-Path $logs "$Name.txt") -Tail 35;throw "$Name failed."}
}
function Lock-Versions([string]$Path){
 $versions=@{};$name=$null
 foreach($line in [IO.File]::ReadAllLines($Path)){
   if($line -match '^  ([a-zA-Z0-9_]+):$'){$name=$Matches[1]}
   if($name -and $line -match '^    version:\s*"?([^"\s]+)"?\s*$'){$versions[$name]=$Matches[1];$name=$null}
 }
 return $versions
}
$flutter=(Get-Command flutter -ErrorAction Stop).Source
Run-Native '00_Create' $flutter @('create',"--platforms=$Platform",'--project-name=skolary_revision_probe','--org=dev.jstudios.probe','--no-pub',$fixture)
# Copy only the exact revision/SQLite dependency closure. The normal
# application's plugin graph and lockfile are never modified.
$core=Join-Path $out 'sync_core'
$sourceFiles=@(
'lib/core/microsoft_user.dart',
'lib/core/updates/update_activity_gate.dart',
'lib/core/updates/update_pause_lease.dart',
'lib/data/school_calendar_store.dart',
'lib/data/school_repository.dart',
'lib/data/storage/school_database_location.dart',
'lib/data/storage/school_database_location_native.dart',
'lib/data/storage/school_database_location_unsupported.dart',
'lib/data/storage/sqlite_sync_storage.dart',
'lib/data/storage/sync_storage.dart',
'lib/data/sync/pending_write.dart',
'lib/data/sync/private_web_sync_baseline.dart',
'lib/data/sync/revision_probe_scenario.dart',
'lib/data/sync/revision_probe_transport.dart',
'lib/core/product_analytics.dart',
'lib/core/product_diagnostics.dart',
'lib/core/platform/native_errors.dart',
'lib/core/platform/native_errors_stub.dart',
'lib/core/platform/native_errors_io.dart',
'lib/data/sync/graph_client.dart',
'lib/core/product_analytics_archive.dart',
'lib/data/sync/owner_analytics_archive_graph.dart',
'lib/data/sync/signature_v3_graph_transport.dart',
'lib/data/sync/profile_graph_transport.dart',
'lib/data/sync/profile_sync_service.dart',
'lib/domain/sync/profile_document.dart',
'lib/domain/sync/dashboard_preferences.dart',
'lib/core/user_profile.dart',
'lib/core/updates/profile_update_activity.dart',
'lib/domain/signature_cloud_protocol.dart',
'lib/features/excuses/signature_v3_sync.dart',
'lib/core/platform/browser_transaction_lock.dart',
'lib/core/platform/browser_transaction_lock_stub.dart',
'lib/core/platform/browser_transaction_lock_web.dart',
'lib/features/excuses/signature_vault_codec.dart',
'lib/domain/school_share.dart',
'lib/data/school_sharing_store.dart',
'lib/data/sync/revision_signed_url_policy.dart',
'lib/data/sync/revision_genesis_transport.dart',
'lib/data/sync/synthetic_revision_genesis.dart',
'lib/data/sync/revision_genesis_probe_scenario.dart',
'lib/data/sync/revision_startup_policy.dart',
'lib/data/backup/school_backup_service.dart',
'lib/data/backup/school_portable_export.dart',
'lib/data/backup/offline_backup_reader.dart',
'lib/domain/backup/school_backup_codec.dart',
'lib/data/sync/revision_genesis_probe_transport.dart',
'lib/domain/sync/revision_genesis_anchor.dart',
'lib/data/sync/revision_account_sync_preview.dart',
'lib/data/sync/revision_migration_guard.dart',
'lib/data/sync/revision_migration_publisher.dart',
'lib/data/sync/revision_archive_publisher.dart',
'lib/data/sync/revision_epoch_publisher.dart',
'lib/data/sync/revision_epoch_chain.dart',
'lib/data/sync/revision_epoch_probe_scenario.dart',
'lib/data/sync/revision_session_lease.dart',
'lib/domain/sync/revision_migration_anchor.dart',
'lib/data/sync/revision_replica_service.dart',
'lib/data/sync/revision_transport.dart',
'lib/domain/calendar_models.dart',
'lib/domain/grade_calculator.dart',
'lib/domain/school_models.dart',
'lib/domain/sync/revision_conflict_review.dart',
'lib/domain/sync/revision_replica_plan.dart',
'lib/domain/sync/revision_replica_lineage.dart',
'lib/domain/sync/revision_legacy_drift_review.dart',
'lib/domain/sync/revision_history_checkpoint.dart',
'lib/domain/sync/revision_epoch_seal.dart',
'lib/domain/sync/snapshot_merge.dart',
'lib/domain/sync/snapshot_protocol.dart',
'lib/domain/sync/sync_revision.dart',
'lib/domain/timetable_core.dart',
'lib/domain/timetable_provider.dart'
)
$hashes=@("Source commit: $head")
foreach($file in $sourceFiles){
 $source=Join-Path $repo $file
 $dest=Join-Path $core $file
 New-Item -ItemType Directory -Force (Split-Path $dest -Parent)|Out-Null
 Copy-Item -LiteralPath $source -Destination $dest
 $digest=(Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
 if((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $digest){throw 'Source copy mismatch'}
 $hashes+=("$digest  $file")
}
[IO.File]::WriteAllLines((Join-Path $out 'SourceManifest.txt'),[string[]]$hashes,$utf8)
$coreYaml=@"
name: schul_manager_2
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: 1.11.1
  crypto: 3.0.8
  image: 4.13.1
  shared_preferences: 2.5.6
  cryptography: 2.9.0
  archive: 4.7.1
  http: 1.6.0
  path: 1.9.1
  path_provider: 2.1.5
  sqflite: 2.4.5
  sqflite_common_ffi: 2.4.5
"@
[IO.File]::WriteAllText((Join-Path $core 'pubspec.yaml'),$coreYaml,$utf8)
$repoYaml=$core.Replace('\','/').Replace("'","''")
$yaml=@"
name: skolary_revision_probe
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: 1.11.1
  schul_manager_2:
    path: '$repoYaml'
  http: ^1.6.0
flutter:
  uses-material-design: true
"@
[IO.File]::WriteAllText((Join-Path $fixture 'pubspec.yaml'),$yaml,$utf8)
Copy-Item (Join-Path $PSScriptRoot 'native-revision-probe/fixture.dart.txt') (Join-Path $fixture 'lib/main.dart') -Force
Copy-Item (Join-Path $repo 'test/support/revision_probe_cloud.dart') (Join-Path $fixture 'lib/revision_probe_cloud.dart')
Copy-Item (Join-Path $repo 'pubspec.lock') (Join-Path $fixture 'pubspec.lock')
Push-Location $fixture
try{
 Run-Native '01_Pub_Get' $flutter @('pub','get')
 $old=Lock-Versions (Join-Path $repo 'pubspec.lock')
 $new=Lock-Versions (Join-Path $fixture 'pubspec.lock')
 foreach($name in $old.Keys){if($new.ContainsKey($name)-and $new[$name]-ne $old[$name]){throw "Existing dependency changed: $name"}}
 Run-Native '02_Analyze' $flutter @('analyze','--no-pub','lib')
 if($Platform -eq 'windows'){
   Run-Native '03_Build' $flutter @('build','windows','--release','--no-pub',"--dart-define=SKOLARY_NATIVE_PROBE_REPORT=$report")
   $exe=Join-Path $fixture 'build/windows/x64/runner/Release/skolary_revision_probe.exe'
   if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Missing Windows executable'}
   $process=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe -Parent) -PassThru
   if(!$process.WaitForExit(90000)){Stop-Process -Id $process.Id;throw 'Isolated probe timed out'}
   if($process.ExitCode -ne 0 -or !(Test-Path $report)){throw 'Native probe failed'}
   $result=Get-Content $report -Raw
   if($result -notlike 'NATIVE_REVISION_PROBE_OK*'){throw $result}
   Write-Host $result
 }else{
   Run-Native '03_Build' $flutter @('build','apk','--release','--no-pub')
   $apk=Join-Path $fixture 'build/app/outputs/flutter-apk/app-release.apk'
   if(!(Test-Path -LiteralPath $apk -PathType Leaf)){throw 'Missing Android probe APK'}
   Write-Host "NATIVE_ANDROID_PROBE_BUILT | $apk"
 }
}finally{Pop-Location}
if((git -C $repo rev-parse HEAD).Trim() -ne $head -or @(git -C $repo status --porcelain).Count){throw 'Source changed during build'}
Write-Host "NATIVE_PROBE_ARTIFACT | $out"
