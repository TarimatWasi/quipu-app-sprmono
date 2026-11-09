param(
  [string]$OpenSsl = 'C:\Program Files\Git\usr\bin\openssl.exe',
  [string]$EvidenceDirectory = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\quipu-runner-validation'),
  [string[]]$OnlyCase
)
$ErrorActionPreference = 'Stop'
$suffix = [guid]::NewGuid().ToString('N')
$network = "quipu-perf-test-$suffix"
$mockName = "quipu-perf-mock-$suffix"
$testRoot = Join-Path ([IO.Path]::GetFullPath($EvidenceDirectory)) $suffix
$secrets = Join-Path $testRoot 'secrets'
New-Item -ItemType Directory -Path $secrets -Force | Out-Null
$images = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'images.json') | ConvertFrom-Json
$caseFile = Join-Path $secrets 'case.json'
'{"mode":"success"}' | Set-Content -Encoding ASCII -LiteralPath $caseFile
@(@{documentType='DNI';documentNumber='00000001';password='SYNTHETIC_CANARY_PASSWORD'},
  @{documentType='DNI';documentNumber='00000002';password='SYNTHETIC_CANARY_PASSWORD'}) |
  ConvertTo-Json | Set-Content -Encoding ASCII -LiteralPath (Join-Path $secrets 'accounts.json')
$ErrorActionPreference = 'Continue'
& $OpenSsl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=api' -addext 'subjectAltName=DNS:api' `
  -keyout (Join-Path $secrets 'key.pem') -out (Join-Path $secrets 'ca.pem') 2> (Join-Path $testRoot 'openssl.log')
$certificateExit = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($certificateExit -ne 0) { throw 'No se pudo crear certificado de test.' }
$results = @()
foreach ($script in @('run.ps1','selftest.ps1')) {
  $tokens = $null; $parseErrors = $null
  [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $script), [ref]$tokens, [ref]$parseErrors) | Out-Null
  if ($parseErrors.Count) { throw "Sintaxis PowerShell inválida: $script" }
}
try {
  docker network create --internal $network | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear red de test.' }
  docker run -d --name $mockName --network $network --network-alias api --read-only --user=1000:1000 `
    --cap-drop=ALL --security-opt=no-new-privileges --cpus=1 --memory=128m `
    --mount "type=bind,source=$PSScriptRoot,target=/work,readonly" `
    --mount "type=bind,source=$secrets,target=/secrets,readonly" $images.mock node /work/mock.mjs | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar mock.' }
  Start-Sleep -Seconds 2
  $badConfigPath = Join-Path $testRoot 'rejected-config.json'
  @{scenario='smoke';baseUrl='https://password-canary@prod.example';ratePerMinute=30;vus=1;
    warmupSeconds=0;seconds=4;month='2026-11';limit=20;origin='https://quipu.local'} |
    ConvertTo-Json | Set-Content -Encoding ASCII -LiteralPath $badConfigPath
  foreach ($negative in @(@{name='reject-target';network=$network;config=$badConfigPath},
      @{name='reject-network';network='bridge';config=(Join-Path $PSScriptRoot 'config.json')})) {
    $rejectedOutput = Join-Path $testRoot $negative.name
    $ErrorActionPreference = 'Continue'
    & powershell -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $PSScriptRoot 'run.ps1') `
      -Network $negative.network -ConfigPath $negative.config -ResultsDirectory $rejectedOutput `
      > (Join-Path $testRoot ($negative.name + '.log')) 2>&1
    $negativeExit = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($negativeExit -eq 0 -or (Test-Path -LiteralPath $rejectedOutput)) { throw 'Falló preflight negativo.' }
    $results += @{name=$negative.name;exitCode=$negativeExit;passed=$true}
    Write-Output "OK $($negative.name)"
  }
  $cases = @(
    @{name='smoke';mode='success';scenario='smoke';expectSuccess=$true},
    @{name='https-session';mode='success';scenario='refunds';expectSuccess=$true},
    @{name='invalid-body';mode='bad-body';scenario='smoke';expectSuccess=$false},
    @{name='401';mode='status-401';scenario='smoke';expectSuccess=$false},
    @{name='403';mode='status-403';scenario='smoke';expectSuccess=$false},
    @{name='429';mode='status-429';scenario='smoke';expectSuccess=$false},
    @{name='500';mode='status-500';scenario='smoke';expectSuccess=$false},
    @{name='redirect';mode='redirect';scenario='smoke';expectSuccess=$false},
    @{name='timeout-drops';mode='timeout';scenario='smoke';expectSuccess=$false},
    @{name='missing-csrf';mode='bad-csrf';scenario='refunds';expectSuccess=$false},
    @{name='untrusted-tls';mode='success';scenario='refunds';expectSuccess=$false}
  )
  if ($OnlyCase) {
    $selected = @($cases | Where-Object { $_.name -in $OnlyCase })
    if ($selected.Count -ne $OnlyCase.Count) { throw 'Nombre de caso desconocido.' }
    $cases = $selected
  }
  foreach ($case in $cases) {
    @{mode=$case.mode} | ConvertTo-Json | Set-Content -Encoding ASCII -LiteralPath $caseFile
    $config = @{scenario=$case.scenario;baseUrl='http://api:8080';ratePerMinute=30;vus=1;
      warmupSeconds=2;seconds=4;month='2026-11';limit=20;origin='https://quipu.local'}
    if ($case.scenario -eq 'refunds') { $config.baseUrl='https://api:8443'; $config.vus=2 }
    $configPath = Join-Path $testRoot ($case.name + '.json')
    $config | ConvertTo-Json | Set-Content -Encoding ASCII -LiteralPath $configPath
    $output = Join-Path $testRoot $case.name
    $caseSecrets = $secrets
    if ($case.name -eq 'untrusted-tls') {
      $caseSecrets = Join-Path $testRoot 'untrusted-secrets'
      New-Item -ItemType Directory -Path $caseSecrets | Out-Null
      Copy-Item -LiteralPath (Join-Path $secrets 'accounts.json') -Destination $caseSecrets
    }
    $ErrorActionPreference = 'Continue'
    & powershell -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $PSScriptRoot 'run.ps1') -Network $network `
      -ConfigPath $configPath -ResultsDirectory $output -SecretsDirectory $caseSecrets `
      > (Join-Path $testRoot ($case.name + '.log')) 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if (($exitCode -eq 0) -ne $case.expectSuccess) {
      throw "Caso $($case.name): exit code inesperado $exitCode; revisar evidencia externa."
    }
    $run = Get-ChildItem -LiteralPath $output -Directory | Select-Object -First 1
    $manifest = Get-Content -Raw -LiteralPath (Join-Path $run.FullName 'manifest.json') | ConvertFrom-Json
    if ($manifest.exitCode -ne $exitCode) { throw 'Exit code de manifest inconsistente.' }
    if ($case.name -notin @('missing-csrf','untrusted-tls')) {
      $rows = @(Import-Csv -LiteralPath (Join-Path $run.FullName 'requests.csv'))
      if (!$rows.Count) { throw 'Faltan muestras CSV.' }
      if ($case.expectSuccess -and @($rows | Where-Object success -ne 'True').Count) { throw 'Fallo funcional inesperado.' }
      if ($case.name -eq 'smoke' -and (@($rows | Where-Object phase -eq 'warmup').Count -eq 0 `
          -or @($rows | Where-Object phase -eq 'measure').Count -eq 0)) { throw 'No se separaron fases.' }
      if ($case.name -eq 'timeout-drops') {
        $summary = Get-Content -Raw -LiteralPath (Join-Path $run.FullName 'summary.json') | ConvertFrom-Json
        if ($summary.metrics.dropped_iterations.values.count -lt 1) { throw 'No se reportaron descartes.' }
      }
    }
    foreach ($artifact in (Get-ChildItem -LiteralPath $run.FullName -File)) {
      $raw = Get-Content -Raw -LiteralPath $artifact.FullName
      if ($raw -match 'SYNTHETIC_CANARY_PASSWORD|SYNTHETIC_TOKEN_|SYNTHETIC_BODY_CANARY|csrf-fixture|documentNumber|"00000001"|"00000002"') {
        throw "Artefacto con datos sensibles: $($artifact.Name)"
      }
    }
    $results += @{name=$case.name;exitCode=$exitCode;passed=$true;runId=$run.Name}
    $results | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $testRoot 'validation.json')
    Write-Output "OK $($case.name)"
  }
  Write-Output "Validación: $testRoot"
} finally {
  docker rm -f $mockName 2>$null | Out-Null
  docker network rm $network 2>$null | Out-Null
}
