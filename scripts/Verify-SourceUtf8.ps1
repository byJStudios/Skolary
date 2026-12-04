[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
Push-Location $root
try {
 $decoder=[Text.UTF8Encoding]::new($false,$true)
 $paths=@(git ls-files lib test scripts | Where-Object {$_ -match '\.(dart|mjs|cjs|js|html|json|arb|ps1|txt)$'})
 if($LASTEXITCODE -or !$paths.Count){throw 'Source list unavailable'}
 foreach($p in $paths){
  $s=$decoder.GetString([IO.File]::ReadAllBytes((Join-Path $root $p)))
  if($s.Contains([char]0xfffd)){throw "Replacement character in $p"}
 }
 "STRICT_UTF8_OK | $($paths.Count) text files"
} finally {Pop-Location}
