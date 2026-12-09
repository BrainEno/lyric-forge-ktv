<#
.SYNOPSIS
  Level-4 real-song ASR acceptance for Lyric Forge KTV on Windows.

.DESCRIPTION
  Runs the automated acceptance entry point
  (test/windows_acceptance/real_song_acceptance_test.dart) against one real
  song on this machine, after checking the local test environment. Serial by
  construction: one song, one recognition session, one model load at a time.

  Privacy: nothing is uploaded. Reports contain anonymous sample ids, counts
  and timings only - never song paths, file names, lyrics or raw ASR output.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\windows_real_song_acceptance.ps1 `
    -Song "D:\music\test-song.mp3" -ExpectedLanguage en
#>
[CmdletBinding()]
param(
  [string]$Song = $env:LYRIC_FORGE_REAL_SONG,
  [string]$MusicDir = "",
  [string]$WhisperCli = $env:LYRIC_FORGE_WHISPER_CLI,
  [string]$WhisperModel = $env:LYRIC_FORGE_WHISPER_MODEL,
  [string]$Ffmpeg = $env:LYRIC_FORGE_FFMPEG,
  [string]$QwenExe = $env:LYRIC_FORGE_QWEN_EXE,
  [string]$QwenModel = $env:LYRIC_FORGE_QWEN_MODEL,
  [string]$QwenAlignerModel = $env:LYRIC_FORGE_QWEN_ALIGNER_MODEL,
  [string]$ExpectedLanguage = $env:LYRIC_FORGE_EXPECTED_LANG,
  [int]$MinLines = 3,
  [string]$ReportDir = ""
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

Write-Stage "Lyric Forge KTV real-song ASR acceptance"
Write-Host "Repository: $repoRoot"

# --- 1. Environment checks (fail early, with actionable messages) ---------
Write-Stage "Checking toolchain"

if (-not (Test-CommandExists "flutter")) {
  throw "Flutter SDK not found on PATH. Install the pinned SDK (see .fvmrc) or run through fvm."
}
$flutterVersion = (flutter --version | Select-Object -First 1)
Write-Host "Flutter: $flutterVersion"

if (-not $Ffmpeg) { $Ffmpeg = "ffmpeg" }
if (-not (Test-CommandExists $Ffmpeg)) {
  throw "FFmpeg not found ('$Ffmpeg'). Set -Ffmpeg or LYRIC_FORGE_FFMPEG."
}
Write-Host "FFmpeg: $(& $Ffmpeg -version | Select-Object -First 1)"

# --- 2. Model and runtime cache (never re-download here) -----------------
Write-Stage "Checking local model cache"
foreach ($entry in @(
  @{ Name = "whisper-cli"; Path = $WhisperCli },
  @{ Name = "whisper model"; Path = $WhisperModel }
)) {
  if (-not $entry.Path) {
    throw "$($entry.Name) not configured. Set -WhisperCli/-WhisperModel or the LYRIC_FORGE_* env vars."
  }
  if (-not (Test-Path $entry.Path)) {
    throw "$($entry.Name) not found: $($entry.Path). Download it once via the app's ASR setup screen."
  }
  Write-Host "$($entry.Name): present"
}
$qwenConfigured = $QwenExe -and (Test-Path $QwenExe) -and $QwenModel -and (Test-Path $QwenModel)
if ($qwenConfigured) {
  Write-Host "Qwen3-ASR: present (highest quality mode)"
} else {
  Write-Host "Qwen3-ASR: not configured (whisper-only mode)"
}

# --- 3. Hardware headroom (RAM / VRAM / GPU temperature) -----------------
Write-Stage "Checking system headroom"
$os = Get-CimInstance Win32_OperatingSystem
$totalRamGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
$freeRamGb = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
Write-Host ("RAM: {0} GB total, {1} GB free" -f $totalRamGb, $freeRamGb)
if ($freeRamGb -lt 4) {
  Write-Warning "Less than 4 GB RAM free. Close other applications before recognising."
}
if (Test-CommandExists "nvidia-smi") {
  $gpu = nvidia-smi --query-gpu=name,memory.total,memory.used,temperature.gpu --format=csv,noheader
  Write-Host "GPU: $gpu"
} else {
  Write-Host "GPU: nvidia-smi not available (CPU run or non-NVIDIA GPU)"
}

# --- 4. Choose the song (explicit path, else first audio in -MusicDir) ---
Write-Stage "Selecting test song"
if (-not $Song -and $MusicDir -and (Test-Path $MusicDir)) {
  $Song = Get-ChildItem -Path $MusicDir -Include *.mp3,*.flac,*.wav,*.m4a,*.ogg -File -Recurse |
    Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Song -or -not (Test-Path $Song)) {
  throw "No test song. Pass -Song `"D:\music\song.mp3`" or set LYRIC_FORGE_REAL_SONG. Full songs only - do not substitute clips."
}
Write-Host "Song: present (path withheld from reports)"
if ($ExpectedLanguage) { Write-Host "Expected language: $ExpectedLanguage" }

# --- 5. Run the acceptance test (serial; one model load at a time) --------
Write-Stage "Running recognition acceptance"
if (-not $ReportDir) { $ReportDir = Join-Path $repoRoot "artifacts\windows-acceptance" }

$env:LYRIC_FORGE_REAL_SONG = $Song
$env:LYRIC_FORGE_WHISPER_CLI = $WhisperCli
$env:LYRIC_FORGE_WHISPER_MODEL = $WhisperModel
$env:LYRIC_FORGE_FFMPEG = $Ffmpeg
$env:LYRIC_FORGE_ACCEPTANCE_OUT = $ReportDir
if ($qwenConfigured) {
  $env:LYRIC_FORGE_QWEN_EXE = $QwenExe
  $env:LYRIC_FORGE_QWEN_MODEL = $QwenModel
  if ($QwenAlignerModel) { $env:LYRIC_FORGE_QWEN_ALIGNER_MODEL = $QwenAlignerModel }
}
if ($ExpectedLanguage) { $env:LYRIC_FORGE_EXPECTED_LANG = $ExpectedLanguage }
$env:LYRIC_FORGE_MIN_LINES = "$MinLines"

# A fresh anonymous id per run; the report never carries the real path.
$env:LYRIC_FORGE_SAMPLE_ID = "sample-" + [guid]::NewGuid().ToString("N").Substring(0, 12)

$started = Get-Date
& flutter test test/windows_acceptance/real_song_acceptance_test.dart --reporter expanded
$testExit = $LASTEXITCODE
$elapsed = (Get-Date) - $started

# --- 6. Collect the report and clean up ---------------------------------
Write-Stage "Results"
$reportPath = Join-Path $ReportDir "acceptance_report.json"
if (Test-Path $reportPath) {
  Get-Content $reportPath | Write-Host
} else {
  Write-Warning "No report was written to $reportPath"
}
Write-Host ("Wall time: {0:n1} minutes" -f $elapsed.TotalMinutes)

# The test uses a system temp working directory; remove leftovers created
# by this acceptance run only.
$scratch = Join-Path $env:TEMP "lyric_forge_acceptance"
if (Test-Path $scratch) {
  Remove-Item -Recurse -Force $scratch -ErrorAction SilentlyContinue
}

if ($testExit -ne 0) {
  Write-Host "ACCEPTANCE: FAIL (see report and test output above)" -ForegroundColor Red
  exit $testExit
}
Write-Host "ACCEPTANCE: PASS" -ForegroundColor Green
exit 0
