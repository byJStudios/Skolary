[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dir = Join-Path ([IO.Path]::GetTempPath()) ('skolary-writer-gate-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $dir | Out-Null
$flags = @(
    '-DSKOLARY_PRIVATE_WEB_PREVIEW=true',
    '-DSKOLARY_PILOT_WEB=true',
    '-DSKOLARY_STABLE_BRANDING=true',
    '-DSKOLARY_LEGAL_GATE_REQUIRED=true',
    '-DSKOLARY_ADMISSION_DIRECTORY_ENABLED=true',
    '-DSKOLARY_WEB_SYNC_INSPECTION=true',
    '-DSKOLARY_WEB_CLOUD_BACKUP=true',
    '-DSKOLARY_WEB_MANUAL_SYNC_REVIEW=true',
    '-DSKOLARY_WEB_AUTO_RECEIVE=true',
    '-DSKOLARY_WEB_SILENT_RECEIVE=true'
)
function Test-Gate([string]$Name,[string[]]$Defines) {
    $out = Join-Path $dir "$Name.js"
    & dart compile js -O2 @Defines -o $out (Join-Path $root 'scripts/web-probe/stable_writer_gate.dart')
    if ($LASTEXITCODE -ne 0) { throw "Compile failed: $Name" }
    & node $out
    if ($LASTEXITCODE -ne 0) { throw "Writer gate failed: $Name" }
    Write-Host "PASS $Name"
}
try {
    Test-Gate 'default' @()
    Test-Gate 'receive-only' $flags
    Test-Gate 'stable' ($flags + @('-DSKOLARY_STABLE_WEB_RELEASE=true','-DEXPECT_STABLE_WRITER=true'))
    Test-Gate 'synthetic' ($flags + @('-DSKOLARY_WEB_WRITER_COMPILE_PREVIEW=true','-DEXPECT_SYNTHETIC_WRITER=true'))
    Test-Gate 'both-flags' ($flags + @('-DSKOLARY_STABLE_WEB_RELEASE=true','-DSKOLARY_WEB_WRITER_COMPILE_PREVIEW=true','-DEXPECT_SYNTHETIC_WRITER=true'))
    Test-Gate 'missing-legal' (($flags | Where-Object { $_ -notlike '-DSKOLARY_LEGAL_GATE_REQUIRED=*' }) + '-DSKOLARY_STABLE_WEB_RELEASE=true')
    Test-Gate 'missing-directory' (($flags | Where-Object { $_ -notlike '-DSKOLARY_ADMISSION_DIRECTORY_ENABLED=*' }) + '-DSKOLARY_STABLE_WEB_RELEASE=true')
    Test-Gate 'missing-silent-receive' (($flags | Where-Object { $_ -notlike '-DSKOLARY_WEB_SILENT_RECEIVE=*' }) + '-DSKOLARY_STABLE_WEB_RELEASE=true')
    Write-Host 'STABLE_WEB_WRITER_GATE_MATRIX_OK'
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force
}
