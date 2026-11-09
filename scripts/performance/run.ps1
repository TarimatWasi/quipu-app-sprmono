param(
  [Parameter(Mandatory=$true)][string]$Network,
  [string]$ConfigPath,
  [string]$ResultsDirectory = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\quipu-performance-results'),
  [string]$SecretsDirectory,
  [string]$SourceRepository
)
$ErrorActionPreference = 'Stop'
if (!$ConfigPath) { $ConfigPath = Join-Path $PSScriptRoot 'config.json' }
$image = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'images.json') | ConvertFrom-Json).k6
if ($image -notmatch '^grafana/k6:(?!latest)[0-9][a-zA-Z0-9.-]*@sha256:[a-f0-9]{64}$') {
  throw 'QP-SPRMONO-PER-01: imagen oficial por versión y digest requerida.'
}
$internalNetwork = docker network inspect --format '{{.Internal}}' $Network
if ($LASTEXITCODE -ne 0 -or $internalNetwork -ne 'true') {
  throw 'QP-SPRMONO-PER-01: se requiere una red Docker interna exclusiva.'
}
$resolvedConfig = (Resolve-Path -LiteralPath $ConfigPath).Path
$config = Get-Content -Raw -LiteralPath $resolvedConfig | ConvertFrom-Json
$publicConfigKeys = @('scenario','baseUrl','ratePerMinute','vus','warmupSeconds','seconds','month','limit','origin','expectedTotalCount')
foreach ($key in $config.PSObject.Properties.Name) {
  if ($key -notin $publicConfigKeys) { throw 'La configuración pública contiene campos no permitidos.' }
}
if ($null -ne $config.expectedTotalCount -and
    (($config.expectedTotalCount -isnot [int] -and $config.expectedTotalCount -isnot [long]) -or $config.expectedTotalCount -lt 0)) {
  throw 'Conteo esperado inválido.'
}
if ($config.scenario -notin @('smoke','refunds') -or
    $config.baseUrl -cnotmatch '^https?://(api|localhost|127\.0\.0\.1|host\.docker\.internal)(:\d{1,5})?$' -or
    $config.origin -cnotmatch '^https://[a-z0-9.-]+(:\d+)?$' -or
    $config.month -cnotmatch '^\d{4}-(0[1-9]|1[0-2])$' -or $config.limit -notin @(1,20,100)) {
  throw 'Configuración pública inválida; no se guardaron sus valores en artefactos.'
}
foreach ($bound in @(@('ratePerMinute',1,30),@('vus',1,5),@('seconds',1,3600),@('warmupSeconds',0,3600))) {
  $value = $config.($bound[0])
  if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt $bound[1] -or $value -gt $bound[2]) {
    throw 'Parámetro numérico inválido; no se guardaron sus valores en artefactos.'
  }
}
if ($config.scenario -eq 'refunds' -and !$config.baseUrl.StartsWith('https://')) {
  throw 'El escenario autenticado requiere HTTPS.'
}
if ($config.scenario -eq 'refunds' -and !$SecretsDirectory) { throw 'Falta directorio de secretos sintéticos.' }
if (!$SourceRepository) { $SourceRepository = Join-Path $PSScriptRoot '..\..' }
$repoRoot = (Resolve-Path -LiteralPath $SourceRepository).Path.TrimEnd('\','/')
$resolvedResults = [IO.Path]::GetFullPath($ResultsDirectory)
if ($resolvedResults -eq $repoRoot -or $resolvedResults.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Los resultados deben guardarse fuera del repositorio.'
}
$runId = [guid]::NewGuid().ToString('N')
$outputDirectory = Join-Path $resolvedResults $runId
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
$hashes = @{}
foreach ($file in @('load.js','core.mjs','images.json','run.ps1')) {
  $hashes[$file] = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $file) -Algorithm SHA256).Hash
}
$manifest = @{runId=$runId; image=$image; sourceSha256=$hashes;
  configSha256=(Get-FileHash -LiteralPath $resolvedConfig -Algorithm SHA256).Hash;
  config=$config; startedUtc=[DateTime]::UtcNow.ToString('o');
  kind='runner-pilot'; benchmarkAcceptance='pending';
  runnerResources=@{cpus=1;memoryMiB=256};
  sourceCommit=(git -C $repoRoot rev-parse HEAD);
  workingTreeDirty=[bool](git -C $repoRoot status --porcelain);
  dockerVersion=(docker version --format '{{.Server.Version}}')}
$dockerArgs = @('run','--rm','--name',"quipu-load-$runId",'--label','quipu.performance.runner=true','--read-only','--user=12345:12345','--cap-drop=ALL',
  '--security-opt=no-new-privileges','--network',$Network,'--cpus=1','--memory=256m',
  '--mount',"type=bind,source=$PSScriptRoot,target=/work,readonly",
  '--mount',"type=bind,source=$resolvedConfig,target=/inputs/config.json,readonly",
  '--mount',"type=bind,source=$outputDirectory,target=/out",
  '--env','QUIPU_EDGE_SECRET','--env','QUIPU_CONFIG=/inputs/config.json')
if ($SecretsDirectory) {
  $resolvedSecrets = (Resolve-Path -LiteralPath $SecretsDirectory).Path
  if ($resolvedSecrets -eq $repoRoot -or $resolvedSecrets.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Los secretos deben estar fuera del repositorio.'
  }
  $dockerArgs += @('--mount',"type=bind,source=$resolvedSecrets,target=/secrets,readonly")
  if (Test-Path -LiteralPath (Join-Path $resolvedSecrets 'ca.pem')) {
    $dockerArgs += @('--env','SSL_CERT_FILE=/secrets/ca.pem')
  }
}
$dockerArgs += @($image,'run','--no-usage-report','--log-format=raw',
  '--console-output=/out/requests.ndjson','--out','json=/out/raw.json','/work/load.js')
$runnerExit = 1
try {
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $outputDirectory 'manifest.json')
  & docker @dockerArgs
  $runnerExit = $LASTEXITCODE
  $samplesFile = Join-Path $outputDirectory 'requests.ndjson'
  if (Test-Path -LiteralPath $samplesFile) {
    $rows = @(Get-Content -LiteralPath $samplesFile | ForEach-Object { $_ | ConvertFrom-Json })
    foreach ($row in $rows) {
      $row.latencyMs = ([double]$row.latencyMs).ToString('R',[Globalization.CultureInfo]::InvariantCulture)
      $row.ttfbMs = ([double]$row.ttfbMs).ToString('R',[Globalization.CultureInfo]::InvariantCulture)
    }
    $rows | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath (Join-Path $outputDirectory 'requests.csv')
  }
} finally {
  $manifest.finishedUtc = [DateTime]::UtcNow.ToString('o')
  $manifest.exitCode = $runnerExit
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $outputDirectory 'manifest.json')
  Write-Output "Resultados: $outputDirectory"
}
exit $runnerExit
