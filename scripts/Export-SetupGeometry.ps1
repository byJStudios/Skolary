# Compile the same 684 x 164 static frame used by SkolaryWordmark.
# Only validated numeric operands are emitted into the C# source.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../lib/shared/widgets/skolary_wordmark_geometry.dart'))
$paths=[regex]::Matches($source,'(?s)\(Path\(\)\s*\.\.fillType = PathFillType\.evenOdd(?<body>.*?)\)\s*\.shift\(const Offset\((\d+), (\d+)\)\)')
if($paths.Count -ne 10){throw 'Expected all ten approved Skolary paths'}
$cs=[Text.StringBuilder]::new()
[void]$cs.AppendLine('internal static class SetupGeometry { internal static void Draw(SetupMark mark) {')
$ops='\.\.(moveTo|lineTo|quadraticBezierTo|close)\(([^()]*)\)'
foreach($path in $paths){
    $body=$path.Groups['body'].Value
    if([regex]::Replace($body,$ops,'').Trim()){throw 'Unknown wordmark operation'}
    [void]$cs.AppendLine("mark.Begin($($path.Groups[1].Value),$($path.Groups[2].Value));")
    foreach($op in [regex]::Matches($body,$ops)){
        $name=$op.Groups[1].Value
        $numbers=@($op.Groups[2].Value.Trim().TrimEnd(',').Split(',') | ForEach-Object {$_.Trim()} | Where-Object {$_})
        if($numbers.Count -ne @{moveTo=2;lineTo=2;quadraticBezierTo=4;close=0}[$name]){throw 'Wrong wordmark operand count'}
        $values=foreach($n in $numbers){
            if($n -cnotmatch '^-?[0-9]+(?:\.[0-9]+)?$'){throw 'Invalid wordmark coordinate'}
            $n+'f'
        }
        [void]$cs.AppendLine("mark.$name($($values -join ','));")
    }
    [void]$cs.AppendLine('mark.Fill();')
}
[void]$cs.AppendLine('} }')
[IO.File]::WriteAllText($Destination,$cs.ToString(),[Text.UTF8Encoding]::new($false))
