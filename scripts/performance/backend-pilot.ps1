param(
  [Parameter(Mandatory=$true)][string]$JavaHome,
  [string]$CryptoJar = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.m2\repository\org\springframework\security\spring-security-crypto\7.1.2\spring-security-crypto-7.1.2.jar'),
  [string]$JarPath,
  [string]$SourceRepository,
  [string]$CancellationPath,
  [string]$EvidenceDirectory = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\quipu-backend-pilot'),
  [switch]$KeepEnvironment,
  [switch]$DisableAddedMetrics,
  [switch]$CaptureOtlp,
  [switch]$CaptureResources,
  [ValidateRange(1,30)][int]$RatePerMinute=10,
  [ValidateRange(1,5)][int]$Vus=1,
  [ValidateRange(1,3600)][int]$CaseSeconds=12,
  [ValidateRange(0,3600)][int]$WarmupSeconds=12,
  [ValidateSet(0,1,20,100)][int[]]$Limits=@(1,20,100,0)
)
$ErrorActionPreference = 'Stop'
if (!$JarPath) { $JarPath = Join-Path $PSScriptRoot '..\..\target\quipu-app-sprmono-0.0.1-SNAPSHOT.jar' }
$jarSource = (Resolve-Path -LiteralPath $JarPath).Path
$crypto = (Resolve-Path -LiteralPath $CryptoJar).Path
$java = Join-Path $JavaHome 'bin\java.exe'
$openSsl = 'C:\Program Files\Git\usr\bin\openssl.exe'
if (!(Test-Path -LiteralPath $java) -or !(Test-Path -LiteralPath $openSsl)) { throw 'Se requiere JDK 25 y OpenSSL local.' }
if (!$SourceRepository) { $SourceRepository = Join-Path $PSScriptRoot '..\..' }
$repoRoot = (Resolve-Path -LiteralPath $SourceRepository).Path.TrimEnd('\','/')
$evidenceRoot = [IO.Path]::GetFullPath($EvidenceDirectory)
if ($evidenceRoot -eq $repoRoot -or $evidenceRoot.StartsWith($repoRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw 'La evidencia y los secretos deben quedar fuera del repositorio.'
}
$runId = [guid]::NewGuid().ToString('N')
$work = Join-Path $evidenceRoot $runId
$secrets = Join-Path $work 'secrets'
New-Item -ItemType Directory -Path $secrets -Force | Out-Null
$runtimeDirectory = Join-Path $work 'runtime'
New-Item -ItemType Directory -Path $runtimeDirectory | Out-Null
$jar = Join-Path $runtimeDirectory 'app.jar'
Copy-Item -LiteralPath $jarSource -Destination $jar
if ((Get-FileHash -LiteralPath $jarSource -Algorithm SHA256).Hash -ne
    (Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash) { throw 'El JAR cambió mientras se copiaba.' }
$images = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'images.json') | ConvertFrom-Json
foreach ($image in @($images.postgres,$images.backendRuntime)) {
  if ($image -notmatch '@sha256:[a-f0-9]{64}$') { throw 'Imagen sin digest.' }
}
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
function New-FixtureSecret {
  $bytes = New-Object byte[] 32
  $rng.GetBytes($bytes)
  return [BitConverter]::ToString($bytes).Replace('-','').ToLowerInvariant()
}
$password = New-FixtureSecret
$pgPassword = New-FixtureSecret
$edgeSecret = New-FixtureSecret
$storePassword = New-FixtureSecret
$accounts = @(1..5 | ForEach-Object { @{documentType='DNI';documentNumber=('{0:D8}' -f $_);password=$password} })
# One distinct account per VU; all five writers remain in the deterministic fixture.
ConvertTo-Json -InputObject @($accounts | Select-Object -First $Vus) | Set-Content -Encoding ASCII -LiteralPath (Join-Path $secrets 'accounts.json')
$hash = $password | & $java --class-path $crypto (Join-Path $PSScriptRoot 'FixturePassword.java')
if ($LASTEXITCODE -ne 0 -or $hash -notmatch '^\$2[aby]\$10\$') { throw 'No se pudo generar BCrypt sintético.' }
$sql = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixture-refunds.sql')).Replace('__PASSWORD_HASH__',$hash.Trim())
[IO.File]::WriteAllText((Join-Path $secrets 'fixture.sql'),$sql,[Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText((Join-Path $secrets 'store-password.txt'),$storePassword,[Text.Encoding]::ASCII)
@("POSTGRES_USER=quipu","POSTGRES_DB=quipu","POSTGRES_PASSWORD=$pgPassword") |
  Set-Content -Encoding ASCII -LiteralPath (Join-Path $secrets 'postgres.env')
$ErrorActionPreference = 'Continue'
& $openSsl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=api' -addext 'subjectAltName=DNS:api' `
  -keyout (Join-Path $secrets 'key.pem') -out (Join-Path $secrets 'ca.pem') 2> (Join-Path $work 'openssl.log')
$certExit = $LASTEXITCODE
& $openSsl pkcs12 -export -name quipu -inkey (Join-Path $secrets 'key.pem') -in (Join-Path $secrets 'ca.pem') `
  -out (Join-Path $secrets 'server.p12') -passout ("file:"+(Join-Path $secrets 'store-password.txt')) `
  2> (Join-Path $work 'pkcs12.log')
$storeExit = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($certExit -ne 0 -or $storeExit -ne 0) { throw 'No se pudo preparar TLS local.' }
$network = "quipu-perf-$runId"
$pgName = "quipu-perf-db-$runId"
$apiName = "quipu-perf-api-$runId"
$volume = "quipu-perf-data-$runId"
$collectorName = "quipu-perf-otlp-$runId"
$otlpDirectory = Join-Path $work 'otlp'
$createdNetwork=$false; $createdVolume=$false; $createdPg=$false; $createdApi=$false
$createdCollector=$false
$process=$null
$previousEdge = $env:QUIPU_EDGE_SECRET
$flags = '-Xmx256m -Xss512k -XX:MaxMetaspaceSize=128m -XX:+UseSerialGC -XX:TieredStopAtLevel=1'
$props = @"
spring.profiles.active=local
spring.datasource.url=jdbc:postgresql://db:5432/quipu
spring.datasource.username=quipu
spring.datasource.password=$pgPassword
server.port=8443
server.ssl.enabled=true
server.ssl.key-store=file:/secrets/server.p12
server.ssl.key-store-type=PKCS12
server.ssl.key-store-password=$storePassword
app.admin.document-number=
app.admin.email=
app.admin.required=false
app.cors.allowed-origin=https://quipu.local
app.edge.required=true
app.edge.secrets=$edgeSecret
logging.level.com.tarimatwasi=INFO
"@
$props += "`napp.metrics.enabled=$((!$DisableAddedMetrics).ToString().ToLowerInvariant())`n"
if ($CaptureOtlp) {
  $props += "management.otlp.metrics.export.enabled=true`nmanagement.otlp.metrics.export.url=http://metrics:4318/v1/metrics`nmanagement.otlp.metrics.export.step=5s`n"
}
[IO.File]::WriteAllText((Join-Path $secrets 'application-fixture.properties'),$props,[Text.UTF8Encoding]::new($false))
$manifest = @{runId=$runId;kind='functional-backend-pilot';fixture='D-REF';seed=20261108;anchor='2026-11-08';
  imageRuntime=$images.backendRuntime;imagePostgres=$images.postgres;
  jarSha256=(Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash;
  fixtureSha256=(Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'fixture-refunds.sql') -Algorithm SHA256).Hash;
  validationSha256=(Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'validate-fixture.sql') -Algorithm SHA256).Hash;
  sourceCommit=(git -C $repoRoot rev-parse HEAD);workingTreeDirty=[bool](git -C $repoRoot status --porcelain);
  backend=@{cpus=1;memoryMiB=512;jvmFlags=$flags;hikariMax=10;hikariAcquireMs=5000};
  database=@{cpus=1;memoryMiB=256;network='local Docker internal';region='local'};
  benchmarkAcceptance='pending IMP-001 instrumentation and protocol';startedUtc=[DateTime]::UtcNow.ToString('o')}
$manifest.addedMetricsEnabled=!$DisableAddedMetrics
$manifest.otlpCapture=[bool]$CaptureOtlp
$manifest.otlpStepSeconds=5
function Assert-CampaignActive {
  if ($CancellationPath -and (Test-Path -LiteralPath $CancellationPath)) { throw 'Campaña cancelada; evidencia conservada.' }
}
try {
  Assert-CampaignActive
  docker network create --internal --label "quipu.performance.run=$runId" $network | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear red.' }; $createdNetwork=$true
  if ($CaptureOtlp) {
    New-Item -ItemType Directory -Path $otlpDirectory | Out-Null
    docker run -d --name $collectorName --network $network --network-alias metrics --user=1000:1000 `
      --read-only --cap-drop=ALL --security-opt=no-new-privileges --memory=64m --cpus=0.25 `
      --label "quipu.performance.run=$runId" --mount "type=bind,source=$PSScriptRoot,target=/work,readonly" `
      --mount "type=bind,source=$otlpDirectory,target=/out" $images.mock node /work/otlp-receiver.mjs | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar receptor OTLP.' }; $createdCollector=$true
  }
  docker volume create --label "quipu.performance.run=$runId" $volume | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear volumen.' }; $createdVolume=$true
  docker run -d --name $pgName --network $network --network-alias db --cpus=1 --memory=256m `
    --label "quipu.performance.run=$runId" --env-file (Join-Path $secrets 'postgres.env') `
    --mount "type=volume,source=$volume,target=/var/lib/postgresql/data" $images.postgres | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar PostgreSQL.' }; $createdPg=$true
  $dbReady=$false
  for($i=0;$i -lt 30;$i++) {
    Assert-CampaignActive
    # The image's initialization server accepts Unix sockets before its final restart.
    docker exec $pgName pg_isready -h 127.0.0.1 -U quipu -d quipu > $null 2>&1
    if($LASTEXITCODE -eq 0){$dbReady=$true;break}; Start-Sleep -Seconds 1
  }
  if(!$dbReady){throw 'PostgreSQL no disponible.'}
  $manifest.database.version=docker exec $pgName psql -XqAt -U quipu -d quipu -c 'SHOW server_version;'
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo verificar la versión de PostgreSQL.' }
  $manifest.dockerVersion=docker version --format '{{.Server.Version}}'
  $manifest.runtimeJavaVersion=docker run --rm $images.backendRuntime java --version
  docker run -d --name $apiName --network $network --network-alias api --cpus=1 --memory=512m `
    --user=1000:1000 --read-only --cap-drop=ALL --security-opt=no-new-privileges `
    --tmpfs '/tmp:rw,size=64m,uid=1000,gid=1000' --label "quipu.performance.run=$runId" `
    --env "JAVA_TOOL_OPTIONS=$flags" --mount "type=bind,source=$jar,target=/app/app.jar,readonly" `
    --mount "type=bind,source=$secrets,target=/secrets,readonly" $images.backendRuntime java -jar /app/app.jar `
    --spring.config.additional-location=file:/secrets/application-fixture.properties | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar backend.' }; $createdApi=$true
  $probe = "const https=require('node:https'),fs=require('node:fs');https.get('https://api:8443/actuator/health',{ca:fs.readFileSync('/secrets/ca.pem')},r=>{let b='';r.on('data',c=>b+=c);r.on('end',()=>process.exit(r.statusCode===200&&JSON.parse(b).status==='UP'?0:1))}).on('error',()=>process.exit(1));"
  $apiReady=$false
  for($i=0;$i -lt 40;$i++) {
    Assert-CampaignActive
    docker run --rm --network $network --mount "type=bind,source=$secrets,target=/secrets,readonly" `
      $images.mock node -e $probe > $null 2>&1
    if($LASTEXITCODE -eq 0){$apiReady=$true;break}
    if((docker inspect --format '{{.State.Running}}' $apiName) -ne 'true'){break}
    Start-Sleep -Seconds 2
  }
  if(!$apiReady){throw 'Backend no disponible; revisar backend.log externo.'}
  docker cp (Join-Path $secrets 'fixture.sql') "${pgName}:/tmp/fixture.sql"
  docker exec $pgName psql -Xq -v ON_ERROR_STOP=1 -U quipu -d quipu -f /tmp/fixture.sql `
    > (Join-Path $work 'fixture-import.log') 2>&1
  if($LASTEXITCODE -ne 0){throw 'Fixture rechazada.'}
  docker cp (Join-Path $PSScriptRoot 'validate-fixture.sql') "${pgName}:/tmp/validate-fixture.sql"
  $fixture = docker exec $pgName psql -XqAt -U quipu -d quipu -f /tmp/validate-fixture.sql
  if($LASTEXITCODE -ne 0){throw 'Fixture inconsistente.'}
  $fixture | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $work 'fixture-manifest.json')
  $manifest.fixtureCounts = $fixture | ConvertFrom-Json
  # A second import must be rejected without changing the dataset.
  $ErrorActionPreference='Continue'
  docker exec $pgName psql -Xq -v ON_ERROR_STOP=1 -U quipu -d quipu -f /tmp/fixture.sql `
    > (Join-Path $work 'fixture-reimport-rejected.log') 2>&1
  $reimportExit=$LASTEXITCODE; $ErrorActionPreference='Stop'
  if($reimportExit -eq 0){throw 'No se rechazó reimportación sobre datos existentes.'}
  $fixtureAfter = docker exec $pgName psql -XqAt -U quipu -d quipu -f /tmp/validate-fixture.sql
  if($LASTEXITCODE -ne 0 -or $fixtureAfter -ne $fixture){throw 'Reimportación alteró fixture.'}
  $env:QUIPU_EDGE_SECRET=$edgeSecret
  foreach($limit in $Limits) {
    Assert-CampaignActive
    $pageLimit=$limit; $month='2026-11'; $expectedCount=120
    if($limit -eq 0){$pageLimit=20;$month='2026-12';$expectedCount=0}
    # Functional pilot: allow cold login/query preparation before the next arrival.
    # This is deliberately distinct from the benchmark workload in PLAN-BENCHMARK.
    $config=@{scenario='refunds';baseUrl='https://api:8443';ratePerMinute=$RatePerMinute;vus=$Vus;
      warmupSeconds=$WarmupSeconds;seconds=$CaseSeconds;month=$month;limit=$pageLimit;origin='https://quipu.local';expectedTotalCount=$expectedCount}
    $configPath=Join-Path $work "refunds-$limit.json"
    $config | ConvertTo-Json | Set-Content -Encoding ASCII -LiteralPath $configPath
    $ErrorActionPreference='Continue'
    if ($CaptureResources) {
      $runnerScript=Join-Path $PSScriptRoot 'run.ps1'
      $outputRoot=Join-Path $work "refunds-$limit"
      # Windows paths cannot contain double quotes; quote each path passed to -File.
      $childArgs=@('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',('"'+$runnerScript+'"'),
        '-Network',$network,'-ConfigPath',('"'+$configPath+'"'),'-ResultsDirectory',('"'+$outputRoot+'"'),
        '-SecretsDirectory',('"'+$secrets+'"'),'-SourceRepository',('"'+$repoRoot+'"'))
      $process=Start-Process powershell -ArgumentList $childArgs -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $work "refunds-$limit.log") `
        -RedirectStandardError (Join-Path $work "refunds-$limit.stderr.log")
      # Retain the native handle before polling; Windows PowerShell can otherwise lose ExitCode.
      $null=$process.Handle
      $resourceCount=0; $highRssSince=$null; $previousResourceTime=[DateTime]::UtcNow
      while (!$process.HasExited) {
        Assert-CampaignActive
        if ($resourceCount % 30 -eq 0) {
          $dependencyFailures=@(docker logs --since 30s $apiName 2>$null |
            Select-String -Pattern '(?i)(OutOfMemoryError|\bFATAL\b|HikariPool.*(failed|timeout)|Connection refused|Connection is not available|SQLState|Communications link failure)')
          @{timestamp=[DateTime]::UtcNow.ToString('o');windowSeconds=30;matchedFailureLines=$dependencyFailures.Count} |
            ConvertTo-Json -Compress | Add-Content -Encoding UTF8 -LiteralPath (Join-Path $work 'log-health.ndjson')
          if ($dependencyFailures.Count -gt 0) { throw 'Logs detectaron un fallo de JVM, conexión o persistencia; revisar evidencia local.' }
        }
        $status=(docker exec $apiName cat /proc/1/status /sys/fs/cgroup/cpu.stat /sys/fs/cgroup/memory.current) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw 'No se pudieron capturar recursos del backend.' }
        $rss=[regex]::Match($status,'(?m)^VmRSS:\s+(\d+)\s+kB').Groups[1].Value
        $high=[regex]::Match($status,'(?m)^VmHWM:\s+(\d+)\s+kB').Groups[1].Value
        if ($rss) {
          $resourceTime=[DateTime]::UtcNow
          if (($resourceTime-$previousResourceTime).TotalSeconds -gt 10) { throw 'Monitor interrumpido o equipo suspendido; campaña inválida.' }
          $previousResourceTime=$resourceTime
          if ([long]$rss -gt 0.9*512*1024) {
            if (!$highRssSince) { $highRssSince=$resourceTime }
            if (($resourceTime-$highRssSince).TotalSeconds -ge 30) { throw 'RSS superior al 90% durante 30 s.' }
          } else { $highRssSince=$null }
          $cpu=[regex]::Match($status,'(?m)^usage_usec\s+(\d+)').Groups[1].Value
          $throttled=[regex]::Match($status,'(?m)^throttled_usec\s+(\d+)').Groups[1].Value
          if (!$cpu -or !$throttled) { throw 'Se requiere cgroup v2 para la campaña.' }
          @{timestamp=[DateTime]::UtcNow.ToString('o');scenario="refunds-$limit";rssKiB=[long]$rss;highWaterKiB=[long]$high;
            cpuUsageUsec=[long]$cpu;cpuThrottledUsec=[long]$throttled;memoryCurrentBytes=[long](($status -split "`n")[-1])} |
            ConvertTo-Json -Compress | Add-Content -Encoding UTF8 -LiteralPath (Join-Path $work 'resources.ndjson')
          if ($resourceCount % 30 -eq 0) {
            $runnerManifest=Get-ChildItem -LiteralPath $outputRoot -Filter manifest.json -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($runnerManifest) {
              $runnerId=(Get-Content -Raw -LiteralPath $runnerManifest.FullName | ConvertFrom-Json).runId
              $stats=docker stats --no-stream --format '{{.CPUPerc}}|{{.MemPerc}}' "quipu-load-$runnerId" 2>$null
              if ($LASTEXITCODE -eq 0 -and $stats -match '^([0-9.]+)%\|([0-9.]+)%$') {
                @{timestamp=[DateTime]::UtcNow.ToString('o');cpuPercent=[double]::Parse($Matches[1],[Globalization.CultureInfo]::InvariantCulture);
                  memoryPercent=[double]::Parse($Matches[2],[Globalization.CultureInfo]::InvariantCulture)} |
                  ConvertTo-Json -Compress | Add-Content -Encoding UTF8 -LiteralPath (Join-Path $work 'generator.ndjson')
              }
            }
          }
          $resourceCount++
        }
        Start-Sleep -Seconds 1
        $process.Refresh()
      }
      $process.WaitForExit(); $runnerExit=$process.ExitCode; $process.Dispose(); $process=$null
    } else {
      & powershell -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $PSScriptRoot 'run.ps1') `
        -Network $network -ConfigPath $configPath -ResultsDirectory (Join-Path $work "refunds-$limit") `
        -SecretsDirectory $secrets -SourceRepository $repoRoot > (Join-Path $work "refunds-$limit.log") 2>&1
      $runnerExit=$LASTEXITCODE
    }
    $ErrorActionPreference='Stop'
    if($runnerExit -ne 0){throw "Runner rechazó la validación funcional de página $limit."}
    Write-Output "OK backend refunds month=$month limit=$pageLimit (total=$expectedCount)"
  }
  $manifest.backend.oomKilled=docker inspect --format '{{.State.OOMKilled}}' $apiName
  if($manifest.backend.oomKilled -ne 'false'){throw 'Backend terminado por OOM.'}
  if ($CaptureOtlp -and !(Get-ChildItem -LiteralPath $otlpDirectory -Filter '*.pb')) {
    throw 'No llegó ningún payload OTLP.'
  }
  $manifest.functionalValidation='passed';$manifest.reimportProtection='passed'
  if ($CaptureResources -and !(Test-Path -LiteralPath (Join-Path $work 'log-health.ndjson'))) { throw 'No se comprobó salud de logs durante la corrida.' }
} finally {
  $env:QUIPU_EDGE_SECRET=$previousEdge
  $ErrorActionPreference='Continue'
  if ($process -and !$process.HasExited) { $process.Kill(); $process.WaitForExit() }
  if ($createdNetwork) {
    # Only runner containers inside this invocation's unique network belong to this pilot.
    $ownedRunners=@(docker ps -q --filter "network=$network" --filter 'label=quipu.performance.runner=true')
    foreach ($runner in $ownedRunners) { if ($runner) { docker rm -f $runner | Out-Null } }
  }
  if($createdApi){docker logs $apiName > (Join-Path $work 'backend.log') 2>&1}
  $manifest.finishedUtc=[DateTime]::UtcNow.ToString('o')
  $manifest.keepEnvironment=[bool]$KeepEnvironment
  if($KeepEnvironment){$manifest.environment=@{network=$network;backend=$apiName;postgres=$pgName;volume=$volume;collector=$collectorName}}
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $work 'manifest.json')
  if(!$KeepEnvironment) {
    if($createdApi){docker rm -f $apiName | Out-Null};if($createdPg){docker rm -f $pgName | Out-Null}
    if($createdCollector){docker rm -f $collectorName | Out-Null}
    if($createdVolume){docker volume rm $volume | Out-Null};if($createdNetwork){docker network rm $network | Out-Null}
  }
  $rng.Dispose()
  $ErrorActionPreference='Stop'
  Write-Output "Evidencia: $work"
}
