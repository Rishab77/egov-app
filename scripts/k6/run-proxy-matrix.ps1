<#
  Runs the constrained-network benchmark matrix through Toxiproxy on Docker Desktop.
  It is used instead of a Linux virtual machine with tc, which Docker Desktop cannot provide.

  For every scenario x profile x VU level x repetition it runs four targets
  (REST, gRPC, GraphQL full, GraphQL partial) through the Toxiproxy ports and
  samples CPU and memory of the service containers with `docker stats`.

  Output (default results/proxy):
    <scenario>/<profile>/<vus>vu/run<n>/  k6 JSON, logs, row/ops CSV and CPU samples
    matrix-runs.csv        one row per k6 run, with CPU and memory columns
    matrix-operations.csv  one row per operation per k6 run
    matrix-summary.csv     mean and standard deviation across repetitions
                           (written by summarize-proxy-matrix.ps1)

  Example (quick smoke test):
    powershell -ExecutionPolicy Bypass -File .\scripts\k6\run-proxy-matrix.ps1 `
      -Profiles 0,512 -VUs 10 -Duration 10s -Repetitions 1 -ResultsDir results\proxy-smoke
#>
param(
  [string[]]$Profiles = @('0', '512', '2000', '5000', '10000'),
  [string[]]$VUs = @('10', '50', '100'),
  [string]$Duration = '60s',
  [int]$Repetitions = 3,
  [string[]]$Scenarios = @('mixed'),
  [int]$LatencyMs = 25,
  [int]$CooldownSeconds = 3,
  [string]$K6Path = 'C:\k6\k6-v0.57.0-windows-amd64\k6.exe',
  [string]$ToxiproxyApi = 'http://127.0.0.1:8474',
  [string]$ResultsDir = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if ([string]::IsNullOrWhiteSpace($ResultsDir)) {
  $ResultsDir = Join-Path $root 'results\proxy'
} elseif (-not [System.IO.Path]::IsPathRooted($ResultsDir)) {
  $ResultsDir = Join-Path $root $ResultsDir
}

# `powershell -File` passes "0,512" as one string, so split on commas here.
$Profiles = @($Profiles | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object { [int]$_.Trim() })
$VUs = @($VUs | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object { [int]$_.Trim() })
$Scenarios = @($Scenarios | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object { $_.Trim() })

$validProfiles = @(0, 512, 2000, 5000, 10000)
$validScenarios = @('light', 'mixed', 'heavy')
foreach ($p in $Profiles) {
  if ($p -notin $validProfiles) { throw "Unsupported profile $p. Valid values: $($validProfiles -join ', ')." }
}
foreach ($s in $Scenarios) {
  if ($s -notin $validScenarios) { throw "Unsupported scenario $s. Valid values: $($validScenarios -join ', ')." }
}
if (-not (Test-Path $K6Path)) { throw "k6 executable not found: $K6Path" }

$apiHeaders = @{ 'User-Agent' = 'egov-benchmark' }
$proxies = @(
  @{ Name = 'egov-rest';    Port = 4101; Upstream = 'rest-service:4001' },
  @{ Name = 'egov-grpc';    Port = 4102; Upstream = 'grpc-service:4002' },
  @{ Name = 'egov-graphql'; Port = 4103; Upstream = 'graphql-service:4003' }
)
# label | k6 script | GraphQL fields | container sampled for CPU
$targets = @(
  @{ Label = 'rest';            Script = 'rest.test.js';    Fields = 'full';    Container = 'egov-rest' },
  @{ Label = 'grpc';            Script = 'grpc.test.js';    Fields = 'full';    Container = 'egov-grpc' },
  @{ Label = 'graphql-full';    Script = 'graphql.test.js'; Fields = 'full';    Container = 'egov-graphql' },
  @{ Label = 'graphql-partial'; Script = 'graphql.test.js'; Fields = 'partial'; Container = 'egov-graphql' }
)

# Keep in step with ROW_HEADER and OPS_HEADER in scripts/k6/lib/summary.js.
$rowHeader = 'protocol,variant,scenario,vus,seconds,requests,requests_per_s,operations,operations_per_s,req_avg_ms,req_p50_ms,req_p95_ms,req_p99_ms,op_avg_ms,op_p50_ms,op_p95_ms,op_p99_ms,op_max_ms,success_rate,bytes_received,bytes_sent,bytes_received_per_operation'
$opsHeader = 'protocol,variant,scenario,vus,operation,requests,operations,op_avg_ms,op_p50_ms,op_p95_ms,op_p99_ms,op_max_ms,success_rate'
$prefixHeader = 'profile,bandwidth_kbps,latency_ms_each_way,run'

function Invoke-Toxiproxy([string]$Method, [string]$Path, $Body = $null) {
  $params = @{ Method = $Method; Uri = "$ToxiproxyApi$Path"; Headers = $apiHeaders }
  if ($null -ne $Body) {
    $params.ContentType = 'application/json'
    $params.Body = ($Body | ConvertTo-Json -Depth 5 -Compress)
  }
  Invoke-RestMethod @params
}

function Test-ToxiproxyReady {
  try { Invoke-Toxiproxy GET '/version' | Out-Null; return $true } catch { return $false }
}

function Initialize-ProxyInfrastructure {
  if (-not (Test-ToxiproxyReady)) {
    # Toxiproxy must run on the compose network so that rest-service etc. resolve.
    Push-Location $root
    try { docker compose up -d toxiproxy | Out-Null } finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { throw 'docker compose up -d toxiproxy failed. Start Docker Desktop and retry.' }
    $ready = $false
    for ($i = 0; $i -lt 30 -and -not $ready; $i++) {
      Start-Sleep -Seconds 1
      $ready = Test-ToxiproxyReady
    }
    if (-not $ready) { throw "Toxiproxy API did not become ready at $ToxiproxyApi." }
  }

  $configured = Invoke-Toxiproxy GET '/proxies'
  foreach ($proxy in $proxies) {
    if ($null -eq $configured.PSObject.Properties[$proxy.Name]) {
      Invoke-Toxiproxy POST '/proxies' @{
        name = $proxy.Name; listen = "0.0.0.0:$($proxy.Port)"; upstream = $proxy.Upstream; enabled = $true
      } | Out-Null
    }
  }
}

function Remove-ProfileToxics {
  foreach ($proxy in $proxies) {
    # Invoke-RestMethod returns the JSON array as one item; foreach unrolls it.
    $toxics = Invoke-Toxiproxy GET "/proxies/$($proxy.Name)/toxics"
    foreach ($toxic in $toxics) {
      if ($null -ne $toxic -and $toxic.name) {
        Invoke-Toxiproxy DELETE "/proxies/$($proxy.Name)/toxics/$($toxic.name)" | Out-Null
      }
    }
  }
}

function Add-ProfileToxics([int]$BandwidthKbps) {
  if ($BandwidthKbps -eq 0) { return }
  # Toxiproxy's bandwidth toxic is in kilobytes per second.
  $rateKBps = [Math]::Max(1, [Math]::Floor($BandwidthKbps / 8))
  foreach ($proxy in $proxies) {
    foreach ($stream in @('upstream', 'downstream')) {
      Invoke-Toxiproxy POST "/proxies/$($proxy.Name)/toxics" @{
        name = "latency_$stream"; type = 'latency'; stream = $stream; toxicity = 1.0
        attributes = @{ latency = $LatencyMs; jitter = 0 }
      } | Out-Null
      Invoke-Toxiproxy POST "/proxies/$($proxy.Name)/toxics" @{
        name = "bandwidth_$stream"; type = 'bandwidth'; stream = $stream; toxicity = 1.0
        attributes = @{ rate = $rateKBps }
      } | Out-Null
    }
  }
}

function Test-ServicesThroughProxy {
  $checks = @(
    "http://127.0.0.1:$($proxies[0].Port)/api/health",
    "http://127.0.0.1:$($proxies[2].Port)/health"
  )
  foreach ($url in $checks) {
    try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 -Uri $url | Out-Null }
    catch { throw "Service did not answer through Toxiproxy at $url. Run: docker compose up -d --build" }
  }
}

function Start-StatsSampler([string]$Path) {
  Set-Content -Path $Path -Value 'timestamp,container,cpu_pct,mem_usage' -Encoding ascii
  Start-Job -ArgumentList $Path -ScriptBlock {
    param($out)
    while ($true) {
      $ts = (Get-Date).ToString('o')
      $lines = docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' egov-rest egov-grpc egov-graphql 2>$null
      foreach ($l in $lines) { if ($l) { Add-Content -Path $out -Value "$ts,$l" -Encoding ascii } }
    }
  }
}

function ConvertTo-MiB([string]$text) {
  if ($text -match '^\s*([\d\.]+)\s*([KMG]i?B|B)') {
    $v = [double]$Matches[1]
    switch -regex ($Matches[2]) {
      '^G' { return $v * 1024 }
      '^M' { return $v }
      '^K' { return $v / 1024 }
      default { return $v / 1048576 }
    }
  }
  return $null
}

function Get-StatsSummary([string]$Path, [string]$Container) {
  $cpu = @(); $mem = @()
  if (Test-Path $Path) {
    foreach ($row in (Import-Csv $Path)) {
      if ($row.container -ne $Container) { continue }
      $c = $row.cpu_pct -replace '%', ''
      if ($c -match '^[\d\.]+$') { $cpu += [double]$c }
      $m = ConvertTo-MiB (($row.mem_usage -split '/')[0])
      if ($null -ne $m) { $mem += $m }
    }
  }
  $fmt = { param($x) if ($null -eq $x) { '' } else { '{0:F2}' -f $x } }
  [pscustomobject]@{
    Samples = $cpu.Count
    CpuAvg  = & $fmt ($(if ($cpu.Count) { ($cpu | Measure-Object -Average).Average }))
    CpuMax  = & $fmt ($(if ($cpu.Count) { ($cpu | Measure-Object -Maximum).Maximum }))
    MemAvg  = & $fmt ($(if ($mem.Count) { ($mem | Measure-Object -Average).Average }))
    MemMax  = & $fmt ($(if ($mem.Count) { ($mem | Measure-Object -Maximum).Maximum }))
  }
}

New-Item -ItemType Directory -Force -Path $ResultsDir | Out-Null
$runsCsv = Join-Path $ResultsDir 'matrix-runs.csv'
$opsCsv = Join-Path $ResultsDir 'matrix-operations.csv'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
foreach ($f in @($runsCsv, $opsCsv)) {
  if (Test-Path $f) { Move-Item $f "$f.bak-$stamp" }
}
Set-Content -Path $runsCsv -Value "$prefixHeader,$rowHeader,target,exit_code,cpu_samples,cpu_avg_pct,cpu_max_pct,mem_avg_mib,mem_max_mib" -Encoding ascii
Set-Content -Path $opsCsv -Value "$prefixHeader,$opsHeader" -Encoding ascii

$totalRuns = $Scenarios.Count * $Profiles.Count * $VUs.Count * $Repetitions * $targets.Count
$runIndex = 0
$failures = @()
$infrastructureReady = $false
$envNames = @('REST_URL', 'GRPC_URL', 'GRAPHQL_URL', 'VUS', 'DURATION', 'SCENARIO', 'GRAPHQL_FIELDS',
  'SUMMARY_FILE', 'SUMMARY_ROW_FILE', 'SUMMARY_OPS_FILE', 'REQUEST_TIMEOUT_MS')

Write-Host "Toxiproxy matrix: scenarios [$($Scenarios -join ', ')], profiles [$($Profiles -join ', ')], VUs [$($VUs -join ', ')], $Duration, $Repetitions repetitions"
Write-Host "Total k6 runs: $totalRuns. Results: $ResultsDir"

try {
  Initialize-ProxyInfrastructure
  $infrastructureReady = $true
  Remove-ProfileToxics
  Test-ServicesThroughProxy

  $env:REST_URL = "http://127.0.0.1:$($proxies[0].Port)"
  $env:GRPC_URL = "127.0.0.1:$($proxies[1].Port)"
  $env:GRAPHQL_URL = "http://127.0.0.1:$($proxies[2].Port)/graphql"
  $env:DURATION = $Duration
  $env:REQUEST_TIMEOUT_MS = '30000'

  foreach ($scenario in $Scenarios) {
    foreach ($bandwidth in $Profiles) {
      $profileName = if ($bandwidth -eq 0) { 'baseline' } else { "$($bandwidth)kbps" }
      $latency = if ($bandwidth -eq 0) { 0 } else { $LatencyMs }
      Remove-ProfileToxics
      Add-ProfileToxics $bandwidth
      Write-Host ""
      Write-Host "=== $scenario | profile $profileName (${latency} ms each way) ==="

      foreach ($vu in $VUs) {
        for ($repeat = 1; $repeat -le $Repetitions; $repeat++) {
          $runDir = Join-Path $ResultsDir "$scenario\$profileName\$($vu)vu\run$repeat"
          New-Item -ItemType Directory -Force -Path $runDir | Out-Null

          foreach ($t in $targets) {
            $runIndex++
            if ($runIndex -gt 1) { Start-Sleep -Seconds $CooldownSeconds }
            $base = Join-Path $runDir $t.Label
            $env:VUS = "$vu"
            $env:SCENARIO = $scenario
            $env:GRAPHQL_FIELDS = $t.Fields
            $env:SUMMARY_FILE = "$base.json"
            $env:SUMMARY_ROW_FILE = "$base.row.csv"
            $env:SUMMARY_OPS_FILE = "$base.ops.csv"
            Remove-Item "$base.row.csv", "$base.ops.csv" -ErrorAction SilentlyContinue

            Write-Host ("[{0}/{1}] {2,-8} {3,-6} {4,4} VUs run {5}  {6,-16}" -f $runIndex, $totalRuns, $scenario, $profileName, $vu, $repeat, $t.Label) -NoNewline
            $statsJob = Start-StatsSampler "$base.cpu.csv"
            Start-Sleep -Seconds 1
            $script = Join-Path $PSScriptRoot $t.Script
            $proc = Start-Process -FilePath $K6Path -ArgumentList @('run', '--quiet', "`"$script`"") `
              -NoNewWindow -Wait -PassThru `
              -RedirectStandardOutput "$base.log" -RedirectStandardError "$base.stderr.log"
            $exitCode = $proc.ExitCode
            Stop-Job $statsJob -ErrorAction SilentlyContinue
            Remove-Job $statsJob -Force -ErrorAction SilentlyContinue

            $stats = Get-StatsSummary "$base.cpu.csv" $t.Container
            $prefix = "$profileName,$bandwidth,$latency,$repeat"
            if (Test-Path "$base.row.csv") {
              $row = (Get-Content "$base.row.csv" | Where-Object { $_ }) | Select-Object -First 1
              Add-Content -Path $runsCsv -Value "$prefix,$row,$($t.Label),$exitCode,$($stats.Samples),$($stats.CpuAvg),$($stats.CpuMax),$($stats.MemAvg),$($stats.MemMax)" -Encoding ascii
              foreach ($opRow in (Get-Content "$base.ops.csv" | Where-Object { $_ })) {
                Add-Content -Path $opsCsv -Value "$prefix,$opRow" -Encoding ascii
              }
              $fields = $row -split ','
              Write-Host (" ops/s {0,8}  p95 {1,9} ms  success {2}  cpu {3}%" -f $fields[8], $fields[15], $fields[18], $stats.CpuAvg)
            } else {
              Write-Host " no summary (exit $exitCode)"
            }
            if ($exitCode -ne 0) {
              $failures += "$scenario/$profileName/$($vu)vu/run$repeat/$($t.Label) (exit $exitCode)"
            }
          }
        }
      }
    }
  }
}
finally {
  if ($infrastructureReady) {
    try { Remove-ProfileToxics } catch { Write-Warning "Could not remove toxics: $_" }
  }
  foreach ($name in $envNames) { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
}

& (Join-Path $PSScriptRoot 'summarize-proxy-matrix.ps1') -ResultsDir $ResultsDir

if ($failures.Count -gt 0) {
  Write-Warning "k6 returned a non-zero exit code for $($failures.Count) run(s):"
  $failures | ForEach-Object { Write-Warning "  $_" }
}
Write-Host "Toxiproxy benchmark matrix complete. Results: $ResultsDir"
