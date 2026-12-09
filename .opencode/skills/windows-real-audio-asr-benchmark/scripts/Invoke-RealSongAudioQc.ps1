# Measures the audio a real song produces at each ASR input stage on a Windows PC.
#
# Scope (what this script does and does NOT prove):
#   * Decodes the FULL song with FFmpeg to the stages the app uses, plus the
#     stereo and left/right variants needed for the phase-cancellation check.
#   * Runs audio_qc.py on every stage and writes an anonymised summary.
#   * Does NOT run Whisper or Qwen, does NOT run the separator, and does NOT
#     judge recognised text. Those need the app-level harness described in
#     references/windows-acceptance.md. Their results must be reported as NOT RUN
#     unless that harness actually ran.
#
# Privacy: the song path and file name are never written to the summary. The
# detailed local log stays in -OutDir, which defaults outside the repository.
#
# Status: written for Windows PowerShell 5.1 / PowerShell 7. NOT RUN in the
# cloud sandbox (no Windows host). Validate on the user's machine first.

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)] [string] $AudioPath,
  [string] $SampleId = 'SAMPLE-A',
  [string] $FfmpegPath = 'ffmpeg',
  [string] $PythonPath = 'python',
  [string] $OutDir = (Join-Path $env:LOCALAPPDATA 'LyricForgeKtv\asr-benchmark')
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')
$QcTool = Join-Path $RepoRoot 'tool\asr_audio_qc\audio_qc.py'
$RunId = (Get-Date).ToString('yyyyMMdd-HHmmss')
$RunDir = Join-Path $OutDir $RunId
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
$LogPath = Join-Path $RunDir 'diagnostic.log'
$SummaryPath = Join-Path $RunDir 'summary.anonymized.json'

function Write-Log([string] $Message) {
  $line = "{0} {1}" -f (Get-Date).ToString('HH:mm:ss'), $Message
  Add-Content -LiteralPath $LogPath -Value $line
  Write-Host $line
}

# --- 1. Preflight -----------------------------------------------------------
if (-not (Test-Path -LiteralPath $AudioPath -PathType Leaf)) {
  throw 'Audio file not found. Pass -AudioPath with the full song.'
}
if (-not (Test-Path -LiteralPath $QcTool)) { throw "audio_qc.py missing at $QcTool" }
$ffmpeg = Get-Command $FfmpegPath -ErrorAction SilentlyContinue
if (-not $ffmpeg) { throw 'FFmpeg not found on PATH. Install it or pass -FfmpegPath.' }
$python = Get-Command $PythonPath -ErrorAction SilentlyContinue
if (-not $python) { throw 'Python not found. Install Python 3 or pass -PythonPath.' }
Write-Log "preflight ok: ffmpeg=$($ffmpeg.Name) python=$($python.Name) outDir=$RunDir"

# Resource snapshot (RAM / GPU). Informational; the audio stages are CPU-only.
$os = Get-CimInstance Win32_OperatingSystem
Write-Log ("ram_free_gb={0:N1} ram_total_gb={1:N1}" -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB))
if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
  Write-Log ((& nvidia-smi --query-gpu=name,memory.free,temperature.gpu --format=csv,noheader) -join ' | ')
}

# --- 2. Decode stages (FULL song, never clipped) ----------------------------
# Stage names mirror the app: 'asr_mono' is the production `-ac 1` downmix
# (asr_audio_normalization.dart); 'stereo', 'left', 'right' are diagnostics.
$stages = [ordered]@{
  asr_mono = @('-ac', '1')
  stereo   = @('-ac', '2')
  left     = @('-filter_complex', 'pan=mono|c0=c0')
  right    = @('-filter_complex', 'pan=mono|c0=c1')
}
$report = [ordered]@{ sampleId = $SampleId; stages = [ordered]@{}; stageTimingsSeconds = [ordered]@{} }

foreach ($name in $stages.Keys) {
  $out = Join-Path $RunDir "$name.wav"
  # Start-Process joins arguments without quoting, so paths are quoted here.
  $ffArgs = @('-hide_banner', '-nostdin', '-y', '-i', "`"$AudioPath`"", '-vn', '-ar', '16000')
  $ffArgs += $stages[$name]
  $ffArgs += @('-c:a', 'pcm_s16le', "`"$out`"")
  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process -FilePath $ffmpeg.Source -ArgumentList $ffArgs -NoNewWindow -PassThru -Wait `
        -RedirectStandardError (Join-Path $RunDir "ffmpeg-$name.stderr.txt")
  $watch.Stop()
  $report.stageTimingsSeconds[$name] = [math]::Round($watch.Elapsed.TotalSeconds, 2)
  if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $out)) {
    Write-Log "ffmpeg failed for stage $name (exit $($p.ExitCode))"
    $report.stages[$name] = @{ status = 'FAIL'; reason = 'ffmpeg_failed' }
    continue
  }
  Write-Log "decoded stage $name in $($report.stageTimingsSeconds[$name]) s"

  # --- 3. Measure each stage (exit code alone is not success) ----------------
  $json = & $PythonPath $QcTool $out 2>>$LogPath
  if ($LASTEXITCODE -ne 0) {
    $report.stages[$name] = @{ status = 'FAIL'; reason = 'qc_tool_failed' }
    continue
  }
  $qc = $json | ConvertFrom-Json
  $report.stages[$name] = @{
    status = 'MEASURED'
    sampleRate = $qc.sampleRate; channels = $qc.channels
    durationSeconds = $qc.durationSeconds
    peak = $qc.overall.peak; rms = $qc.overall.rms
    clippingRatio = $qc.overall.clippingRatio
    silenceRatio = $qc.overall.silenceRatio
    nonFiniteCount = $qc.overall.nonFiniteCount
  }
  if ($name -eq 'stereo' -and $qc.stereo) {
    $report.stages[$name].correlation = $qc.stereo.correlation
    $report.stages[$name].cancellationRatio = $qc.stereo.cancellationRatio
    $report.stages[$name].cancellationSuspected = $qc.stereo.cancellationSuspected
  }
}

# Duration consistency: every measured stage must match the stereo decode.
$durations = @($report.stages.Values | Where-Object { $_.status -eq 'MEASURED' } |
  ForEach-Object { $_.durationSeconds })
$report.durationSpreadSeconds = if ($durations.Count) {
  [math]::Round(($durations | Measure-Object -Maximum -Minimum | ForEach-Object { $_.Maximum - $_.Minimum }), 3)
} else { $null }

# --- 4. Write the anonymised summary (no path, no file name, no lyrics) -----
$report.generatedAt = (Get-Date).ToUniversalTime().ToString('o')
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $SummaryPath -Encoding UTF8
Write-Log "summary written: $SummaryPath"
Write-Log 'Reminder: this run measures audio only. Recognition quality is NOT RUN here.'
