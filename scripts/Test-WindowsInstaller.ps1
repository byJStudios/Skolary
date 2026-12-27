[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Test-WindowsNativeAssets.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('SkolarySetupTest_'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root|Out-Null
try{
 $compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
 $references=@('/r:System.dll','/r:System.Core.dll','/r:System.Web.Extensions.dll','/r:System.IO.Compression.dll','/r:System.IO.Compression.FileSystem.dll')
 $exe=Join-Path $root 'Test.exe'
 & $compiler /nologo /target:exe /codepage:65001 ("/out:"+$exe) @references (Join-Path $PSScriptRoot 'WindowsInstallerCore.cs') (Join-Path $PSScriptRoot 'WindowsInstallerTests.cs')
 if($LASTEXITCODE -ne 0){throw 'Installer fixture compile failed'}
 & $exe
 if($LASTEXITCODE -ne 0){throw 'Installer fixtures failed'}
 # Compile actual setup UI, then test only isolated COM shortcut operations.
 $geometry=Join-Path $root 'SetupGeometry.cs'
& (Join-Path $PSScriptRoot 'Export-SetupGeometry.ps1') -Destination $geometry
$pins=Join-Path $root 'FixturePins.cs'
 $u=[Text.UTF8Encoding]::new($false)
 [IO.File]::WriteAllText($pins,@"
[assembly: System.Reflection.AssemblyProduct("Skolary")]
[assembly: System.Reflection.AssemblyVersion("0.9.0.60")]
[assembly: System.Reflection.AssemblyFileVersion("0.9.0.60")]
internal static class SetupPins {
 internal const string Manifest = "fixture";
 internal const string Archive = "fixture";
 internal const string Legal = "fixture";
 internal const string Variant = "tester";
 internal const string ReleaseId = "0.9.0-b60-tester-abcdef123456";
 internal const string DisplayVersion = "0.9.0+60";
}
"@,$u)
 $uiRefs=$references+@('/r:System.Drawing.dll','/r:System.Windows.Forms.dll')
 $setup=Join-Path $root 'SetupCompileOnly.exe'
 $sources=@((Join-Path $PSScriptRoot 'WindowsInstallerCore.cs'),(Join-Path $PSScriptRoot 'WindowsInstaller.cs'),(Join-Path $PSScriptRoot 'SetupHeader.cs'),$geometry,$pins)
 & $compiler /nologo /target:winexe /codepage:65001 ("/out:"+$setup) @uiRefs @sources
 if($LASTEXITCODE){throw 'Actual setup UI compilation failed'}
 $vi=(Get-Item -LiteralPath $setup).VersionInfo
 if($vi.FileMajorPart -ne 0 -or $vi.FileMinorPart -ne 9 -or $vi.FileBuildPart -ne 0 -or $vi.FilePrivatePart -ne 60 -or $vi.ProductName -cne 'Skolary'){throw 'Setup file version fixture mismatch'}
 Write-Host 'WINDOWS_SETUP_UI_COMPILE_OK | synthetic pins; not executed'
 $headerFixture=Join-Path $root 'HeaderFixture.exe'
 & $compiler /nologo /target:exe /main:SetupHeaderTests /codepage:65001 ("/out:"+$headerFixture) @uiRefs @sources (Join-Path $PSScriptRoot 'SetupHeaderTests.cs')
 if($LASTEXITCODE){throw 'Header fixture compilation failed'}
 & $headerFixture
 if($LASTEXITCODE){throw 'Header geometry fixture failed'}
 $shortcutFixture=Join-Path $root 'ShortcutFixture.exe'
 & $compiler /nologo /target:exe /main:WindowsShortcutTests /codepage:65001 ("/out:"+$shortcutFixture) @uiRefs @sources (Join-Path $PSScriptRoot 'WindowsShortcutTests.cs')
 if($LASTEXITCODE){throw 'Shortcut fixture compilation failed'}
 & $shortcutFixture
 if($LASTEXITCODE){throw 'Shortcut fixture failed'}
}finally{Remove-Item -LiteralPath $root -Recurse -Force}
