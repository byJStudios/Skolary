# Check the actual SDK selected by PATH, without upgrading or changing it.
[CmdletBinding()]
param([object]$SdkInfo)
$ErrorActionPreference = 'Stop'
$flutter = (Get-Command flutter -ErrorAction Stop).Source
$dart = (Get-Command dart -ErrorAction Stop).Source
if ((Split-Path $flutter -Parent) -ine (Split-Path $dart -Parent)) {
    throw 'Flutter and Dart must be selected from the same SDK bin directory.'
}
$pin = Get-Content (Join-Path $PSScriptRoot 'skolary-sdk.json') -Raw | ConvertFrom-Json
if (!$SdkInfo) {
    $raw = & $flutter --version --machine
    if ($LASTEXITCODE -ne 0) { throw 'Flutter version probe failed.' }
    $SdkInfo = ($raw -join [Environment]::NewLine) | ConvertFrom-Json
}
foreach ($key in @('frameworkVersion','dartSdkVersion','frameworkRevision','engineRevision','channel')) {
    if ($SdkInfo.$key -cne $pin.$key) { throw "SDK mismatch: $key. Select the pinned Skolary toolchain; no automatic upgrade performed." }
}
Write-Host "SKOLARY_SDK_OK | Flutter $($pin.frameworkVersion) | Dart $($pin.dartSdkVersion)"
