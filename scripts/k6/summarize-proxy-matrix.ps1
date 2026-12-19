<#
  Aggregates matrix-runs.csv (written by run-proxy-matrix.ps1) into
  matrix-summary.csv: mean and sample standard deviation across repetitions
  for every scenario x profile x VU level x target.
#>
param(
  [string]$ResultsDir = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if ([string]::IsNullOrWhiteSpace($ResultsDir)) {
  $ResultsDir = Join-Path $root 'results\proxy'
} elseif (-not [System.IO.Path]::IsPathRooted($ResultsDir)) {
  $ResultsDir = Join-Path $root $ResultsDir
}

$runsCsv = Join-Path $ResultsDir 'matrix-runs.csv'
$summaryCsv = Join-Path $ResultsDir 'matrix-summary.csv'
if (-not (Test-Path $runsCsv)) { throw "Not found: $runsCsv" }

$rows = @(Import-Csv $runsCsv)
if ($rows.Count -eq 0) { Write-Warning "No runs in $runsCsv"; return }

$metrics = @(
  'operations_per_s', 'op_avg_ms', 'op_p50_ms', 'op_p95_ms', 'op_p99_ms',
  'success_rate', 'bytes_received_per_operation', 'cpu_avg_pct', 'mem_avg_mib'
)
$profileOrder = @{ 'baseline' = 0; '512kbps' = 1; '2000kbps' = 2; '5000kbps' = 3; '10000kbps' = 4 }
$targetOrder = @{ 'rest' = 0; 'grpc' = 1; 'graphql-full' = 2; 'graphql-partial' = 3 }

function Get-Stats([double[]]$values) {
  $n = $values.Count
  if ($n -eq 0) { return @('', '') }
  $mean = ($values | Measure-Object -Average).Average
  $sd = 0.0
  if ($n -gt 1) {
    $sum = 0.0
    foreach ($v in $values) { $sum += ($v - $mean) * ($v - $mean) }
    $sd = [Math]::Sqrt($sum / ($n - 1))
  }
  return @(('{0:F2}' -f $mean), ('{0:F2}' -f $sd))
}

$groups = $rows | Group-Object scenario, profile, vus, target | Sort-Object `
  @{ Expression = { $_.Group[0].scenario } },
  @{ Expression = { $profileOrder[$_.Group[0].profile] } },
  @{ Expression = { [int]$_.Group[0].vus } },
  @{ Expression = { $targetOrder[$_.Group[0].target] } }

$header = @('scenario', 'profile', 'bandwidth_kbps', 'latency_ms_each_way', 'vus', 'target', 'runs')
foreach ($m in $metrics) { $header += "${m}_mean"; $header += "${m}_sd" }
$lines = @($header -join ',')

foreach ($g in $groups) {
  $first = $g.Group[0]
  $out = @($first.scenario, $first.profile, $first.bandwidth_kbps, $first.latency_ms_each_way,
    $first.vus, $first.target, $g.Count)
  foreach ($m in $metrics) {
    $vals = @($g.Group | ForEach-Object { $_.$m } | Where-Object { $_ -ne '' -and $null -ne $_ } | ForEach-Object { [double]$_ })
    $out += Get-Stats $vals
  }
  $lines += ($out -join ',')
}

Set-Content -Path $summaryCsv -Value $lines -Encoding ascii

Write-Host ""
Write-Host "Summary (mean across repetitions):"
Import-Csv $summaryCsv | Format-Table scenario, profile, vus, target, runs,
  @{ L = 'ops/s'; E = { $_.operations_per_s_mean } },
  @{ L = 'p50 ms'; E = { $_.op_p50_ms_mean } },
  @{ L = 'p95 ms'; E = { $_.op_p95_ms_mean } },
  @{ L = 'p95 sd'; E = { $_.op_p95_ms_sd } },
  @{ L = 'success'; E = { $_.success_rate_mean } },
  @{ L = 'bytes/op'; E = { $_.bytes_received_per_operation_mean } },
  @{ L = 'cpu %'; E = { $_.cpu_avg_pct_mean } } -AutoSize | Out-String -Width 200 | Write-Host
Write-Host "Written: $summaryCsv"
