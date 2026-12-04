Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Get-SkolaryDeploymentConfig {
 [CmdletBinding()]
 param([Parameter(Mandatory)][string]$Root,[switch]$RequireConfigured)
 $p=Join-Path $Root 'config/skolary-deployment.json'
 $configured=Test-Path -LiteralPath $p -PathType Leaf
 if($configured){
  if((Get-Item -LiteralPath $p).Length -gt 4096){throw 'Deployment config oversized'}
  $c=Get-Content -LiteralPath $p -Raw|ConvertFrom-Json
 }else{
  if($RequireConfigured){throw 'Local deployment config required. See scripts/skolary-deployment.example.json.'}
  $c=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'skolary-deployment.example.json') -Raw|ConvertFrom-Json
 }
 $fields=@($c.PSObject.Properties.Name)
 if($fields.Count -ne 4 -or @($fields|Where-Object {$_ -cnotin @('schema','clientId','tenantId','admissionApiId')}).Count -or $c.schema -ne 1){throw 'Invalid deployment configuration schema'}
 $ids=@($c.clientId,$c.tenantId,$c.admissionApiId)
 if(@($ids|Where-Object {$_ -isnot [string] -or $_ -cnotmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' -or $_ -ceq '00000000-0000-0000-0000-000000000000'}).Count -or @($ids|Sort-Object -Unique).Count -ne 3){throw 'Invalid or reused Entra identifier'}
 [pscustomobject]@{configured=$configured;clientId=$c.clientId;tenantId=$c.tenantId;admissionApiId=$c.admissionApiId;dartDefines=@("--dart-define=SKOLARY_MS_CLIENT_ID=$($c.clientId)","--dart-define=SKOLARY_MS_TENANT_ID=$($c.tenantId)")}
}
Export-ModuleMember -Function Get-SkolaryDeploymentConfig
