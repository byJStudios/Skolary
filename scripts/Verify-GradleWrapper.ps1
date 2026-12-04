[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$sha = [Security.Cryptography.SHA256]::Create()
$utf8 = New-Object System.Text.UTF8Encoding($false)
try {
    $jar = Join-Path $root 'android/gradle/wrapper/gradle-wrapper.jar'
    if ((Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash.ToLowerInvariant() -ne 'b3a875ddc1f044746e1b1a55f645584505f4a10438c1afea9f15e92a7c42ec13') {
        throw 'Unexpected Gradle 9.3.1 wrapper JAR SHA-256.'
    }
    $expected = @{
        'android/gradlew' = 'b2fe376b143a459ba5d0bd290dc89beed5399fc6d159cd1214bd642ea94bcf07'
        'android/gradlew.bat' = '9386e790d58b9368ca8e034536a5baa688643d51cb37bfa462503d36fd0291a6'
    }
    foreach ($relative in $expected.Keys) {
        $text = [IO.File]::ReadAllText((Join-Path $root $relative)).Replace([string][char]13+[char]10,[string][char]10)
        $actual = [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($text))).Replace('-','').ToLowerInvariant()
        if ($actual -ne $expected[$relative]) {
            throw "Unexpected Gradle wrapper script: $relative"
        }
    }
    $properties = [IO.File]::ReadAllLines((Join-Path $root 'android/gradle/wrapper/gradle-wrapper.properties'))
    $urls = @($properties | Where-Object {$_ -match '^\s*distributionUrl\s*='})
    $sums = @($properties | Where-Object {$_ -match '^\s*distributionSha256Sum\s*='})
    if ($urls.Count -ne 1 -or $urls[0] -cne 'distributionUrl=https\://services.gradle.org/distributions/gradle-9.3.1-all.zip') {
        throw 'Unexpected Gradle distribution URL.'
    }
    if ($sums.Count -ne 1 -or $sums[0] -cne 'distributionSha256Sum=17f277867f6914d61b1aa02efab1ba7bb439ad652ca485cd8ca6842fccec6e43') {
        throw 'Unexpected Gradle distribution checksum.'
    }
    Write-Host 'GRADLE_WRAPPER_OK | 9.3.1 | official JAR, scripts and distribution checksum'
} finally {
    $sha.Dispose()
}
