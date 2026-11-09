param(
  [Parameter(Mandatory=$true)][string]$RunDirectory,
  [Parameter(Mandatory=$true)][string]$JavaHome,
  [switch]$ExpectDisabled
)
$ErrorActionPreference='Stop'
$run=(Resolve-Path -LiteralPath $RunDirectory).Path
$lib=Join-Path $run 'inspection-lib'
New-Item -ItemType Directory -Path $lib -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead((Join-Path $run 'runtime\app.jar'))
try {
  foreach($entry in $archive.Entries) {
    if($entry.FullName -match '^BOOT-INF/lib/(opentelemetry-proto-|protobuf-java-)[^/]+\.jar$') {
      $destination=Join-Path $lib $entry.Name
      if(!(Test-Path -LiteralPath $destination)) {
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$destination)
      }
    }
  }
} finally { $archive.Dispose() }
$expected=(!$ExpectDisabled).ToString().ToLowerInvariant()
$result=& (Join-Path $JavaHome 'bin\java.exe') --class-path "$lib\*" `
  (Join-Path $PSScriptRoot 'InspectMetrics.java') (Join-Path $run 'otlp') $expected
if($LASTEXITCODE -ne 0){throw 'Falló validación del payload OTLP.'}
$result | ConvertFrom-Json | ConvertTo-Json |
  Set-Content -Encoding UTF8 -LiteralPath (Join-Path $run 'otlp-inspection.json')
Write-Output $result
