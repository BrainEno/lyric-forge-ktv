<#
.SYNOPSIS
  Serial CPU vs DirectML comparison for lyricforge-separator (phase-2 Task B).

.DESCRIPTION
  Runs the real separator on the same converted input twice — first with
  --provider cpu, then with --provider dml — strictly serially (each process
  must fully exit before the next starts; models are never loaded
  concurrently), and compares the numbers both providers produced.

  This is an independent model diagnostic: it does not touch the GUI, does
  not modify any threshold, and does not accept process start or exit 0 as
  recognition evidence. Every verdict combines the process exit code with
  the JSON/line content (LF_STATS and check-stems ok).

  Privacy: the report contains anonymous numbers only — no paths, file
  names, artist names, lyrics or audio. Audio is written only to a unique
  temp directory this run creates and removes.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\compare_separator_providers.ps1 `
    -Song "D:\music\test-song.wav" `
    -SeparatorCli "C:\sep\bin\lyricforge-separator.exe" `
    -SeparatorModel "C:\sep\models\htdemucs_ft_vocals.onnx" `
    -OutDir "artifacts\separation-diagnostics"
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Song,
  [Parameter(Mandatory = $true)][string]$SeparatorCli,
  [Parameter(Mandatory = $true)][string]$SeparatorModel,
  [string]$Ffmpeg = $env:LYRIC_FORGE_FFMPEG,
  [string]$Python = "python",
  [string]$OutDir = "",
  [int]$MinRamMB = 4096,
  [int]$MaxSeconds = 900
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot

function Write-Stage([string]$Message) {
  Write-Host ""
  Write-Host "==> $Message" -ForegroundColor Cyan
}

function Test-CommandExists([string]$Name) {
  return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# --- Report skeleton: every row uses the five-state contract -------------
$report = [ordered]@{
  schema        = "separation-provider-comparison/v1"
  generatedAt   = (Get-Date).ToString("o")
  anonymous     = $true
  minRamMb      = $MinRamMB
  rows          = [ordered]@{
    memoryGuard     = [ordered]@{ status = "NOT_RUN" }
    inputConversion = [ordered]@{ status = "NOT_RUN" }
    cpuRun          = [ordered]@{ status = "NOT_RUN" }
    dmlRun          = [ordered]@{ status = "NOT_RUN" }
    stemAuditCpu    = [ordered]@{ status = "NOT_RUN" }
    stemAuditDml    = [ordered]@{ status = "NOT_RUN" }
    cpuComparison   = [ordered]@{ status = "NOT_RUN" }
  }
}

function Save-Report {
  if (-not $OutDir) { return }
  if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
  $report.generatedAt = (Get-Date).ToString("o")
  $report | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path $OutDir "separation_provider_comparison.json") -Encoding UTF8
}

function Finish([int]$Code) {
  Save-Report
  Write-Host ""
  foreach ($key in $report.rows.Keys) {
    $row = $report.rows[$key]
    $line = "{0,-18} {1}" -f $key, $row.status
    if ($row.reason) { $line += " — $($row.reason)" }
    switch ($row.status) {
      "PASS" { Write-Host $line -ForegroundColor Green }
      "FAIL" { Write-Host $line -ForegroundColor Red }
      "NOT_RUN" { Write-Host $line -ForegroundColor DarkYellow }
      "SKIPPED" { Write-Host $line -ForegroundColor DarkYellow }
      "NOT_AVAILABLE" { Write-Host $line -ForegroundColor DarkYellow }
      default { Write-Host $line }
    }
  }
  exit $Code
}

Write-Stage "Serial CPU vs DirectML separator comparison"

# --- RAM guard: below 4 GB no inference may run --------------------------
$totalRamMb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB)
Write-Host ("RAM: {0} MB total (guard: {1} MB)" -f $totalRamMb, $MinRamMB)
if ($totalRamMb -lt $MinRamMB) {
  $report.rows.memoryGuard = [ordered]@{
    status = "NOT_RUN"
    reason = "total RAM below ${MinRamMB} MB; inference is forbidden on this machine"
    totalRamMb = $totalRamMb
  }
  Finish 2
}
$report.rows.memoryGuard = [ordered]@{ status = "PASS"; totalRamMb = $totalRamMb }

# --- Preconditions (presence is not evidence) ---------------------------
foreach ($pair in @(
    @{ Name = "separator executable"; Path = $SeparatorCli },
    @{ Name = "separator model"; Path = $SeparatorModel }
  )) {
  if (-not (Test-Path $pair.Path)) {
    Write-Host "MISSING: $($pair.Name) not found: $($pair.Path)" -ForegroundColor Red
    Finish 2
  }
}
if (-not (Test-CommandExists $Python)) {
  Write-Host "MISSING: python not found; needed for check-stems (JSON + exit code)" -ForegroundColor Red
  Finish 2
}
if (-not $Ffmpeg) { $Ffmpeg = "ffmpeg" }
if (-not (Test-CommandExists $Ffmpeg)) {
  Write-Host "MISSING: FFmpeg not found ('$Ffmpeg')." -ForegroundColor Red
  Finish 2
}

# --- Unique per-run temp directories (created and removed here only) ----
$runRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("lyric_forge_provider_compare_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $runRoot | Out-Null
$converted = Join-Path $runRoot "input.wav"

try {
  # The separator's input contract is 44.1 kHz stereo WAV.
  Write-Stage "Converting input (44.1 kHz stereo WAV)"
  & $Ffmpeg -y -loglevel error -i $Song -vn -ar 44100 -ac 2 -c:a pcm_s16le $converted
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $converted)) {
    $report.rows.inputConversion = [ordered]@{ status = "FAIL"; exitCode = $LASTEXITCODE }
    Finish 1
  }
  $report.rows.inputConversion = [ordered]@{ status = "PASS" }

  function Invoke-ProviderRun([string]$Provider, [string]$RowName, [string]$AuditRowName) {
    Write-Stage "Separating with --provider $Provider (serial; the previous run has exited)"
    $outDir = Join-Path $runRoot $Provider
    New-Item -ItemType Directory -Path $outDir | Out-Null

    $stdout = & $SeparatorCli --model $SeparatorModel --input $converted --output-dir $outDir --provider $Provider 2>&1
    $exit = $LASTEXITCODE
    $statsLine = $stdout | Where-Object { "$_" -like "LF_STATS *" } | Select-Object -Last 1
    $stats = @{}
    if ($statsLine) {
      foreach ($token in ("$statsLine" -replace "^LF_STATS ", "" -split " ")) {
        $kv = $token -split "=", 2
        if ($kv.Count -eq 2) {
          $stats[$kv[0]] = [double]::Parse($kv[1], [System.Globalization.CultureInfo]::InvariantCulture)
        }
      }
    }

    # A run counts only when the process exited 0 AND LF_STATS arrived.
    $row = [ordered]@{
      status = "NOT_RUN"
      provider = $Provider
      exitCode = $exit
      hasStats = [bool]$statsLine
    }
    if ($exit -eq 0 -and $statsLine) {
      $row.status = "PASS"
      $row.stats = $stats
      # Non-physical values in normalised units: the model output exceeded
      # full scale before the writer's clamp (phase-2 finding).
      if ($stats.ContainsKey("vocals_rms") -and $stats["vocals_rms"] -gt 1.0) {
        $row.vocalsRmsAboveFullScale = $true
      }
    } elseif ($exit -eq 0) {
      $row.status = "FAIL"
      $row.reason = "exit 0 without LF_STATS is not evidence of a successful run"
    } else {
      $row.status = "FAIL"
    }
    $profiles = @()
    foreach ($segLine in @($stdout | Where-Object { "$_" -like "LF_SEG *" })) {
      $seg = @{}
      foreach ($token in ("$segLine" -replace "^LF_SEG ", "" -split " ")) {
        $kv = $token -split "=", 2
        if ($kv.Count -eq 2) {
          $seg[$kv[0]] = [double]::Parse($kv[1], [System.Globalization.CultureInfo]::InvariantCulture)
        }
      }
      if ($null -ne $seg["i"]) {
        $profiles += [ordered]@{
          index = $seg["i"]
          outRms = $seg["out_rms"]
          freqRms = $seg["freq_rms"]
          timeRms = $seg["time_rms"]
          peak = $seg["peak"]
          nonFinite = $seg["nonfinite"]
        }
      }
    }
    if ($profiles.Count -gt 0) { $row.segmentProfiles = $profiles }
    $report.rows[$RowName] = $row

    # Stem audit: BOTH the process exit code AND the JSON ok field.
    Write-Stage "check-stems on $Provider output (exit code + JSON ok)"
    $stems = Get-ChildItem -Path $outDir -Filter *.wav -File -ErrorAction SilentlyContinue
    if (-not $stems) {
      $report.rows[$AuditRowName] = [ordered]@{
        status = "NOT_RUN"
        reason = "no stems on disk to audit"
      }
      return
    }
    $stemList = $outDir
    $jsonText = & $Python (Join-Path $repoRoot "tools\asr_audio_probe.py") check-stems $converted $stemList 2>$null
    $auditExit = $LASTEXITCODE
    $auditOk = $false
    $auditReasons = @()
    try {
      $auditJson = $jsonText | ConvertFrom-Json
      $auditOk = [bool]$auditJson.ok
      if ($auditJson.rejectedStems) {
        $auditReasons = @($auditJson.rejectedStems | ForEach-Object { $_.reason })
      }
    } catch {
      $auditReasons = @("unparsable-check-stems-json")
    }
    $auditStatus = "FAIL"
    if ($auditOk -and $auditExit -eq 0) { $auditStatus = "PASS" }
    if ((-not $auditOk) -and $auditExit -ne 0) {
      # The audit contract held: rejected stems make the CLI exit non-zero.
      $auditStatus = "PASS"
    }
    $report.rows[$AuditRowName] = [ordered]@{
      status = $auditStatus
      ok = $auditOk
      exitCode = $auditExit
      reasons = $auditReasons
      contract = "json-ok and process-exit must agree"
    }
  }

  # Strictly serial: cpu run completes and is reaped before dml starts.
  Invoke-ProviderRun "cpu" "cpuRun" "stemAuditCpu"
  Write-Host ("CPU run finished (exit {0}); starting DML only now." -f $report.rows.cpuRun.exitCode)
  Invoke-ProviderRun "dml" "dmlRun" "stemAuditDml"

  # --- Numeric comparison (anonymous diagnostics only) --------------------
  Write-Stage "Comparison"
  $cpuStats = $report.rows.cpuRun.stats
  $dmlStats = $report.rows.dmlRun.stats
  if ($cpuStats -and $dmlStats) {
    $deltas = [ordered]@{}
    foreach ($key in @("mix_rms", "vocals_rms", "accompaniment_rms", "seconds")) {
      if ($cpuStats.ContainsKey($key) -and $dmlStats.ContainsKey($key)) {
        $deltas[$key] = [math]::Round($dmlStats[$key] - $cpuStats[$key], 6)
      }
    }
    $report.rows.cpuComparison = [ordered]@{
      status = "PASS"
      note = "both providers completed on the same converted input, serially"
      deltasDmlMinusCpu = $deltas
      identical = ($deltas.Values | Where-Object { [math]::Abs($_) -gt 0.000001 }).Count -eq 0
      vocalRmsAboveFullScaleDml = [bool]$report.rows.dmlRun.vocalsRmsAboveFullScale
      vocalRmsAboveFullScaleCpu = [bool]$report.rows.cpuRun.vocalsRmsAboveFullScale
    }
  } elseif ($report.rows.cpuRun.status -eq "PASS" -or $report.rows.dmlRun.status -eq "PASS") {
    $report.rows.cpuComparison = [ordered]@{
      status = "FAIL"
      reason = "only one provider produced LF_STATS; no numeric comparison possible"
    }
  } else {
    $report.rows.cpuComparison = [ordered]@{
      status = "FAIL"
      reason = "neither provider produced LF_STATS"
    }
  }

  # --- Root-cause hypothesis classification (scores; never a verdict) -----
  Write-Stage "Classifying CPU-vs-DML divergence (H1/H2/H3 hypothesis scores)"
  $classification = [ordered]@{
    status = "NOT_RUN"
    reason = "classification needs python and the classifier tool"
    rootCause = "not established"
  }
  $classifier = Join-Path $repoRoot "tools\\classify_separator_provider_divergence.py"
  if ($Python -and (Test-Path $classifier)) {
    $comparisonPath = Join-Path $runRoot "separation_provider_comparison.json"
    $report | ConvertTo-Json -Depth 8 | Set-Content -Path $comparisonPath -Encoding UTF8
    $classJson = & $Python $classifier --comparison $comparisonPath 2>$null
    try {
      $classification = $classJson | ConvertFrom-Json
    } catch {
      $classification = [ordered]@{
        status = "FAIL"
        reason = "unparsable classifier JSON"
        rootCause = "not established"
      }
    }
  }
  $report.rows["rootCauseClassification"] = $classification

  $failed = $false
  foreach ($key in $report.rows.Keys) {
    if ($report.rows[$key].status -eq "FAIL") { $failed = $true }
  }
  Finish ($(if ($failed) { 1 } else { 0 }))
} finally {
  # Only directories this run created are removed.
  if (Test-Path $runRoot) {
    Remove-Item -Recurse -Force $runRoot -ErrorAction SilentlyContinue
  }
}
