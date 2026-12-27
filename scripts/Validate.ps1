[CmdletBinding()]
param(
    [switch]$NoPub,
    [switch]$AllowDirty,
    [ValidateRange(1,100000)][int]$MinimumTests = 1415,
    [ValidateRange(0,100000)][int]$ExpectedSkipped = 10,
    [string]$OutputRoot = (Join-Path $env:USERPROFILE 'SkolaryPublicValidation')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Read-TestSummary.ps1')
$root = Split-Path $PSScriptRoot -Parent
$utf8 = New-Object System.Text.UTF8Encoding($false)
Push-Location $root
try {
    $head = (git rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'Git repository required.' }
    $branchLines = @(git branch --show-current)
    if ($LASTEXITCODE -ne 0) { throw 'Git branch query failed.' }
    $branch = if ($branchLines.Count -gt 0) { $branchLines[0].Trim() } else { '(detached HEAD)' }
    $initialStatus = @(git status --porcelain)
    if ($LASTEXITCODE -ne 0) { throw 'Git status failed.' }
    if ($initialStatus.Count -and !$AllowDirty) { throw 'Commit the source before validation or use -AllowDirty for a local pre-commit check.' }
    $version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
    $candidate = [regex]::Match((Get-Content lib/core/app_version.dart -Raw), "static const candidate = '([A-Za-z0-9]+(?: [A-Za-z0-9]+)*)';")
    if (!$version.Success -or !$candidate.Success) { throw 'Release metadata not recognized.' }
    $release = 'v{0}_{1}_b{2}' -f $version.Groups[1].Value,($candidate.Groups[1].Value.Replace(' ','_')),$version.Groups[2].Value
    # Development evidence must not be confused with the installed b34 release.
    if ($branch -match '^dev/skolary-v(\d+\.\d+\.\d+)$' -and $Matches[1] -ne $version.Groups[1].Value) {
        $release += '_development'
    }
    $run = '{0}_Validate_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
    $out = Join-Path (Join-Path (Join-Path $OutputRoot $release) 'Runs') $run
    $logs = Join-Path $out 'Logs'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $timings = New-Object 'System.Collections.Generic.List[object]'
    $result = 'PUBLIC_VALIDATION_FAILED'
    $testCount = 0
    $lockHash = (Get-FileHash pubspec.lock -Algorithm SHA256).Hash
    $flutter = (Get-Command flutter -ErrorAction Stop).Source
    $dart = (Get-Command dart -ErrorAction Stop).Source
    $gitExe = (Get-Command git -ErrorAction Stop).Source
    function Run-Native {
        param([string]$Name,[string]$Exe,[string[]]$Arguments)
        $log = Join-Path $logs ($Name + '.txt')
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $saved = $ErrorActionPreference
        $exit = -1
        try {
            $ErrorActionPreference = 'Continue'
            & $Exe @Arguments 2>&1 | Out-File -LiteralPath $log -Encoding utf8
            $exit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $saved
            $watch.Stop()
            $timings.Add([pscustomobject]@{Step=$Name;Seconds=[Math]::Round($watch.Elapsed.TotalSeconds,3);ExitCode=$exit})
        }
        Write-Host "$Name : exit $exit"
        if ($exit -ne 0) { Get-Content -LiteralPath $log -Tail 20; throw "$Name failed. See $log" }
    }
    try {
        [IO.File]::WriteAllLines((Join-Path $out 'Source.txt'),[string[]]@("Commit: $head","Branch: $branch",("Dirty: "+[bool]$initialStatus.Count)),$utf8)
        Run-Native '00_SDK' $flutter @('--version','--machine')
        $sdk = Get-Content (Join-Path $logs '00_SDK.txt') -Raw | ConvertFrom-Json
        & (Join-Path $PSScriptRoot 'Assert-SkolarySdk.ps1') -SdkInfo $sdk
        Run-Native '00b_GradleWrapper' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Verify-GradleWrapper.ps1'))
        Run-Native '00c_UTF8' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Verify-SourceUtf8.ps1'))
        Run-Native '00d_IconAssets' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Verify-IconAssets.ps1'))
        Run-Native '00e_CandidateConfig' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Test-CandidateConfig.ps1'))
        Run-Native '00f_WindowsInstaller' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'Test-WindowsInstaller.ps1'))
        Run-Native '00f2_WindowsNativeAssets' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'Test-WindowsNativeAssets.ps1'))
        Run-Native '00g_TestSummaryParser' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'Test-ReadTestSummary.ps1'))
        # PUBLIC validation only. Internal admission diagnostic, auth probe and
        # signature CAS provider probe are not shipped. All listed tests are mandatory.
        # Public evidence cannot satisfy the private production deployment gate.
        # Backend and browser unit checks use only synthetic fixtures.
        $node = (Get-Command node -ErrorAction Stop).Source
        Run-Native '00h_AdmissionAndPortalUnitTests' $node @(
            '--test',
            'scripts/pilot-authority-worker-core.test.mjs',
            'scripts/pilot-admission.test.mjs',
              'scripts/owner-ota-worker.test.mjs',
            'scripts/pilot-web-binding.test.mjs',
            'scripts/pilot-web-admission.test.mjs',
            'scripts/signature-portal-entry.test.mjs',
            'scripts/web-auth-preview/appfolder-auth.test.mjs',
            'scripts/web-private-preview/update_setup_visibility_test.mjs',
            'scripts/web-private-preview/update_strings_test.mjs',
            'scripts/web-private-preview/worker_version_test.mjs',
            'scripts/web-private-preview/worker_activation_test.mjs'
        )
        Run-Native '00i_AuthBridgeSyntax' $node @('--check','scripts/web-auth-preview/auth.mjs')
        Run-Native '00j_NativeProbeClosure' $node @('scripts/Test-NativeProbeSourceClosure.mjs')
        Run-Native '00l_WebReleaseApproval' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'Test-WebReleaseApproval.ps1'))
        Run-Native '01_Diff' $gitExe @('diff','--check')
        Run-Native '02_Staged_Diff' $gitExe @('diff','--cached','--check')
        if (!$NoPub) { Run-Native '04_Pub_Get' $flutter @('pub','get') }
        if ((Get-FileHash pubspec.lock -Algorithm SHA256).Hash -ne $lockHash) {
            throw 'Dependency lock changed. Inspect the diff before proceeding.'
        }
        Run-Native '03_Format' $dart @('format','--output=none','--set-exit-if-changed','lib','test')
        Run-Native '00k_StableWebWriterGate' (Get-Command powershell.exe).Source @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'Test-StableWebWriterGate.ps1'))
        Run-Native '05_Analyze' $flutter @('analyze','--no-pub')
        if (!(Select-String -LiteralPath (Join-Path $logs '05_Analyze.txt') -Pattern 'No issues found!' -Quiet)) { throw 'Clean analyzer summary not confirmed.' }
        # Explicit synthetic test fixtures; never load config/ or real production credentials.
        $testArgs = @(
            'test','--no-pub','--timeout=150s','--concurrency=1','--reporter=expanded',
            '--dart-define=JSTUDIOS_DIAGNOSTICS=false',
            '--dart-define=JSTUDIOS_PUBLIC_KEY=ebVWLo_mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ',
            '--dart-define=JSTUDIOS_ADMIN_OBJECT_ID=11111111-1111-4111-8111-111111111111'
        )
        Run-Native '06_All_Tests' $flutter $testArgs
        $summary = Read-SkolaryTestSummary -Log (Get-Content (Join-Path $logs '06_All_Tests.txt') -Raw) -ExpectedSkipped $ExpectedSkipped
        $testCount = $summary.Passed
        [IO.File]::WriteAllText((Join-Path $out 'TestSummary.txt'),"Passed=$testCount | Skipped=$($summary.Skipped) | ExpectedSkipped=$ExpectedSkipped | Failed=0", $utf8)
        if ($testCount -lt $MinimumTests) { throw "Unexpected test count: $testCount < $MinimumTests." }
        # Explicit V3 feature-on coverage, independent of production flags.
        $v3Args = @(
            'test','--no-pub','--timeout=150s','--concurrency=1','--reporter=expanded',
            '--dart-define=SKOLARY_SIGNATURE_CLOUD_ENABLED=true',
            '--dart-define=SKOLARY_SIGNATURE_V3_ENABLED=true',
            '--dart-define=SKOLARY_SIGNATURE_V3_GRAPH_CAS_VERIFIED=true',
            'test/signature_v3_sync_test.dart','test/signature_v3_store_test.dart',
            'test/signature_v3_controller_test.dart','test/signature_v3_ui_test.dart',
            'test/signature_v3_graph_transport_test.dart','test/v082_signature_editor_test.dart','test/signature_v3_lifecycle_test.dart'
        )
        Run-Native '07_Signature_V3_Tests' $flutter $v3Args
        $v3 = Read-SkolaryTestSummary -Log (Get-Content (Join-Path $logs '07_Signature_V3_Tests.txt') -Raw) -ExpectedSkipped 0
        if ($v3.Passed -lt 47) { throw 'Unexpected V3 test count.' }
        [IO.File]::WriteAllText((Join-Path $out 'SignatureV3TestSummary.txt'),"Passed=$($v3.Passed) | Skipped=0 | Failed=0 | synthetic feature-on tests", $utf8)
        if ((git rev-parse HEAD).Trim() -ne $head) { throw 'Git HEAD changed during validation.' }
        if (!$AllowDirty -and @(git status --porcelain).Count) { throw 'Working tree changed during validation.' }
        $result = 'PUBLIC_VALIDATION_OK'
        Write-Host "PUBLIC_VALIDATION_OK | $testCount tests | $head"
    } finally {
        $timings | Export-Csv (Join-Path $out 'Timing.csv') -NoTypeInformation -Encoding UTF8
        [IO.File]::WriteAllText((Join-Path $out 'Public_Validation_Status.txt'),"$result | Tests=$testCount | Commit=$head | No production binaries built", $utf8)
        $hashLines = @(Get-ChildItem -LiteralPath $out -File -Recurse | Where-Object {$_.Name -ne 'SHA256SUMS.txt'} | Sort-Object FullName | ForEach-Object {
            '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(),$_.FullName.Substring($out.Length+1).Replace('\','/')
        })
        [IO.File]::WriteAllLines((Join-Path $out 'SHA256SUMS.txt'),[string[]]$hashLines,$utf8)
        Write-Host "Validation evidence: $out"
    }
} finally {
    Pop-Location
}
