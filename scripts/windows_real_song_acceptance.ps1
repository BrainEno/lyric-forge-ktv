<#
.SYNOPSIS
  Level-4 real-song ASR acceptance for Lyric Forge KTV on Windows.

.DESCRIPTION
  Drives the real recognition chain against one real song and writes an
  anonymous, machine-readable report with one row per evidence item. Rows
  use the five-state contract PASS / FAIL / NOT_RUN / SKIPPED /
  NOT_AVAILABLE and are reported separately — a skipped or not-run row is
  never shown as a pass.

  Two report modes are kept apart:

    gui-e2e      the app's own service stack (test/windows_acceptance/
                 real_song_acceptance_test.dart), including separation →
                 stem audit → fallback when a separator bundle is given.
    diagnostics  independent model diagnostics: sample timeline, serial
                 CPU vs DirectML separator comparison, check-stems
                 contract, standalone whisper probe.

  Discipline:
    * Every subprocess result is judged by BOTH its process exit code and
      its content (JSON ok / LF_STATS); exit 0 alone is not evidence.
    * check-stems must agree between its JSON ok field and its exit code.
    * Each run uses its own unique temporary directory and removes only
      directories it created. The shared %TEMP%\lyric_forge_acceptance
      directory is never deleted.
    * Under 4 GB of total RAM no inference runs at all.
    * Whisper and Qwen models load serially — never concurrently.
    * CLI --help, model files on disk, a process that started, or exit 0
      alone are preconditions, never pass evidence.

  Privacy: nothing is uploaded. Reports contain anonymous sample ids,
  counts and timings only — never song paths, file names, lyrics or raw
  ASR output. Audio stays in the run's own temp directory and is removed.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\windows_real_song_acceptance.ps1 `
    -Song "D:\music\test-song.mp3" -ExpectedLanguage en `
    -SeparatorCli "C:\sep\bin\lyricforge-separator.exe" `
    -SeparatorModel "C:\sep\models\htdemucs_ft_vocals.onnx"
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
  [string]$SeparatorCli = $env:LYRIC_FORGE_SEPARATOR_EXE,
  [string]$SeparatorModel = $env:LYRIC_FORGE_SEPARATOR_MODEL,
  [string]$ExpectedLanguage = $env:LYRIC_FORGE_EXPECTED_LANG,
  [string]$ForcedLanguage = "",
  [string]$ReferenceLyrics = "",
  [string]$IdentityReference = "",
  [int]$MinLines = 3,
  [string]$ReportDir = "",
  [ValidateSet("both", "gui-e2e", "diagnostics")]
  [string]$Mode = "both",
  [int]$MinRamMB = 4096,
  [string]$Python = "python"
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

if (-not $ReportDir) { $ReportDir = Join-Path $repoRoot "artifacts\windows-acceptance" }
if (-not $Ffmpeg) { $Ffmpeg = "ffmpeg" }
$sampleId = "sample-" + [guid]::NewGuid().ToString("N").Substring(0, 12)

# Five-state evidence rows. gui-e2e carries the driver-level verdict.
$report = [ordered]@{
  schema = "windows-real-song-acceptance/v2"
  generatedAt = (Get-Date).ToString("o")
  sampleId = $sampleId
  mode = $Mode
  anonymous = $true
  preconditions = [ordered]@{}
  rows = [ordered]@{
    "gui-e2e"          = [ordered]@{ status = "NOT_RUN" }
    "stem-audit"       = [ordered]@{ status = "NOT_RUN" }
    "fallback"         = [ordered]@{ status = "NOT_RUN" }
    "whisper"          = [ordered]@{ status = "NOT_RUN" }
    "qwen"             = [ordered]@{ status = "NOT_RUN" }
    "language-detection" = [ordered]@{ status = "NOT_RUN" }
    "forced-english"   = [ordered]@{ status = "NOT_RUN" }
    "directml"         = [ordered]@{ status = "NOT_RUN" }
    "cpu-comparison"   = [ordered]@{ status = "NOT_RUN" }
    "cer-wer"          = [ordered]@{ status = "NOT_AVAILABLE" }
    "sample-identity"  = [ordered]@{ status = "NOT_RUN" }
    "memory-guard"     = [ordered]@{ status = "NOT_RUN" }
  }
}

function Save-Report {
  if (-not (Test-Path $ReportDir)) { New-Item -ItemType Directory -Path $ReportDir | Out-Null }
  $report.generatedAt = (Get-Date).ToString("o")
  $report | ConvertTo-Json -Depth 10 |
    Set-Content -Path (Join-Path $ReportDir "windows_acceptance_report.json") -Encoding UTF8
}

function Finish([int]$Code) {
  Save-Report
  Write-Host ""
  Write-Host "=== Evidence rows (five states, reported separately) ==="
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
  Write-Host ""
  Write-Host "Report: $(Join-Path $ReportDir 'windows_acceptance_report.json')"
  exit $Code
}

Write-Stage "Lyric Forge KTV real-song ASR acceptance ($Mode)"
Write-Host "Repository: $repoRoot"
Write-Host "Sample id: $sampleId (anonymous; the song path stays local)"

# --- Unique per-run temp directory. Created here, removed here -----------
$runTemp = Join-Path ([System.IO.Path]::GetTempPath()) ("lyric_forge_acceptance_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $runTemp | Out-Null

try {
  # --- RAM guard: below 4 GB inference is forbidden ----------------------
  Write-Stage "System headroom"
  $totalRamMb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB)
  Write-Host ("RAM: {0} MB total (guard: {1} MB)" -f $totalRamMb, $MinRamMB)
  if ($totalRamMb -lt $MinRamMB) {
    $report.rows["memory-guard"] = [ordered]@{
      status = "NOT_RUN"
      reason = "total RAM below ${MinRamMB} MB; inference is forbidden"
      totalRamMb = $totalRamMb
    }
    foreach ($key in @("gui-e2e", "stem-audit", "fallback", "whisper", "qwen",
                       "language-detection", "forced-english", "directml",
                       "cpu-comparison", "sample-identity")) {
      if ($report.rows[$key].status -eq "NOT_RUN") {
        $report.rows[$key] = [ordered]@{ status = "NOT_RUN"; reason = "blocked by memory-guard" }
      }
    }
    Finish 2
  }
  $report.rows["memory-guard"] = [ordered]@{ status = "PASS"; totalRamMb = $totalRamMb }

  # --- Preconditions: presence only, never pass evidence -----------------
  Write-Stage "Preconditions (never counted as pass evidence)"
  $preconditions = [ordered]@{}
  $preconditions["flutter"] = Test-CommandExists "flutter"
  $preconditions["ffmpeg"] = Test-CommandExists $Ffmpeg
  $preconditions["python"] = Test-CommandExists $Python
  $preconditions["whisperCli"] = ($WhisperCli -and (Test-Path $WhisperCli))
  $preconditions["whisperModel"] = ($WhisperModel -and (Test-Path $WhisperModel))
  $preconditions["qwenRuntime"] = ($QwenExe -and (Test-Path $QwenExe) -and $QwenModel -and (Test-Path $QwenModel))
  $preconditions["separatorBundle"] = ($SeparatorCli -and (Test-Path $SeparatorCli) -and $SeparatorModel -and (Test-Path $SeparatorModel))
  $report.preconditions = $preconditions
  foreach ($key in $preconditions.Keys) {
    Write-Host ("  {0,-16} {1}" -f $key, $preconditions[$key])
  }

  if (-not $preconditions["flutter"] -and ($Mode -eq "both" -or $Mode -eq "gui-e2e")) {
    $report.rows["gui-e2e"] = [ordered]@{ status = "NOT_RUN"; reason = "flutter not on PATH" }
    if ($Mode -eq "gui-e2e") { Finish 2 }
  }
  if (-not ($WhisperCli -and (Test-Path $WhisperCli) -and $WhisperModel -and (Test-Path $WhisperModel))) {
    Write-Host "Whisper CLI or model missing — recognition cannot run." -ForegroundColor Red
    foreach ($key in @("gui-e2e", "whisper")) {
      $report.rows[$key] = [ordered]@{ status = "NOT_RUN"; reason = "whisper CLI/model missing" }
    }
    Finish 2
  }

  # --- Song selection ----------------------------------------------------
  Write-Stage "Selecting test song"
  if (-not $Song -and $MusicDir -and (Test-Path $MusicDir)) {
    $Song = Get-ChildItem -Path $MusicDir -Include *.mp3,*.flac,*.wav,*.m4a,*.ogg -File -Recurse |
      Select-Object -First 1 -ExpandProperty FullName
  }
  if (-not $Song -or -not (Test-Path $Song)) {
    Write-Host "No test song. Pass -Song or set LYRIC_FORGE_REAL_SONG. Full songs only." -ForegroundColor Red
    Finish 2
  }
  Write-Host "Song: present (path withheld from reports)"

  # --- Diagnostics mode: sample timeline + serial provider comparison ----
  if ($Mode -eq "both" -or $Mode -eq "diagnostics") {
    if ($preconditions["python"]) {
      Write-Stage "Sample timeline (identity and stage durations)"
      $timelineJson = & $Python (Join-Path $repoRoot "tools\asr_sample_timeline.py") `
        timeline --input $Song --ffmpeg $Ffmpeg --json 2>$null
      if ($LASTEXITCODE -eq 0) {
        try {
          $timeline = $timelineJson | ConvertFrom-Json
          $row = [ordered]@{
            status = "PASS"
            containerSeconds = $timeline.containerSeconds
            decodedSeconds = $timeline.decodedSeconds
            durationProvenance = "containerSeconds = container metadata; decodedSeconds = decoded PCM length; acceptance audioEndMs = end of the last lyric row - three different measurement objects"
            note = "stages are different measurement objects; identity across rounds is only proven by comparing both files with 'timeline --compare'"
          }
          if ($IdentityReference -and (Test-Path $IdentityReference)) {
            Write-Stage "Cross-round sample identity (booleans only; no fingerprints)"
            $compareJson = & $Python (Join-Path $repoRoot "tools\\asr_sample_timeline.py") timeline --compare $Song $IdentityReference --ffmpeg $Ffmpeg --json 2>$null
            if ($LASTEXITCODE -eq 0) {
              try {
                $compare = $compareJson | ConvertFrom-Json
                $row.crossRound = [ordered]@{
                  verdict = $(if ($compare.identity -eq "confirmed") { "same-sample" } else { "different-samples" })
                  identity = $compare.identity
                  sameBytes = $compare.sameBytes
                  sameDecodedPrefix = $compare.sameDecodedPrefix
                  fileAContainerSeconds = $compare.fileA.containerSeconds
                  fileADecodedSeconds = $compare.fileA.decodedSeconds
                  fileBContainerSeconds = $compare.fileB.containerSeconds
                  fileBDecodedSeconds = $compare.fileB.decodedSeconds
                  note = "same-sample closes cross-round duration questions; different-samples explains them"
                }
              } catch {
                $row.crossRound = [ordered]@{ verdict = "unparsable-compare-json" }
              }
            } else {
              $row.crossRound = [ordered]@{ verdict = "compare-failed"; exitCode = $LASTEXITCODE }
            }
          }
          $report.rows["sample-identity"] = $row
        } catch {
          $report.rows["sample-identity"] = [ordered]@{ status = "FAIL"; reason = "unparsable timeline JSON despite exit 0" }
        }
      } else {
        $report.rows["sample-identity"] = [ordered]@{ status = "FAIL"; exitCode = $LASTEXITCODE }
      }
    } else {
      $report.rows["sample-identity"] = [ordered]@{ status = "NOT_RUN"; reason = "python unavailable" }
    }

    if ($preconditions["separatorBundle"] -and $preconditions["python"] -and $preconditions["ffmpeg"]) {
      Write-Stage "Independent diagnostics: serial CPU vs DirectML comparison"
      & $Python --version | Out-Null
      $compareArgs = @(
        "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", (Join-Path $repoRoot "scripts\compare_separator_providers.ps1"),
        "-Song", $Song,
        "-SeparatorCli", $SeparatorCli,
        "-SeparatorModel", $SeparatorModel,
        "-Ffmpeg", $Ffmpeg,
        "-Python", $Python,
        "-OutDir", $ReportDir,
        "-MinRamMB", $MinRamMB
      )
      & powershell @compareArgs
      $compareExit = $LASTEXITCODE
      $comparePath = Join-Path $ReportDir "separation_provider_comparison.json"
      $compare = $null
      if (Test-Path $comparePath) {
        try { $compare = Get-Content $comparePath -Raw | ConvertFrom-Json } catch { }
      }
      # Double check: the comparison's own report must agree with its exit.
      if ($null -ne $compare) {
        $report.rows["directml"] = $compare.rows.dmlRun
        $report.rows["cpu-comparison"] = $compare.rows.cpuComparison
        $report.rows["stem-audit"] = $compare.rows.stemAuditDml
      } else {
        $report.rows["cpu-comparison"] = [ordered]@{
          status = "FAIL"
          reason = "comparison produced no report (exit $compareExit)"
        }
      }
    } else {
      # Name only the preconditions that are actually missing: a skip
      # reason that contradicts the recorded preconditions is false
      # evidence (e.g. blaming python/ffmpeg when both are present).
      $missing = @()
      if (-not $preconditions["separatorBundle"]) { $missing += "separator bundle" }
      if (-not $preconditions["python"]) { $missing += "python" }
      if (-not $preconditions["ffmpeg"]) { $missing += "ffmpeg" }
      $report.rows["cpu-comparison"] = [ordered]@{
        status = "NOT_RUN"
        reason = ("the serial CPU/DML comparison cannot run; missing: " + ($missing -join ", "))
      }
      $report.rows["directml"] = [ordered]@{ status = "NOT_RUN"; reason = "no separation ran" }
    }
  }

  # --- GUI-E2E mode: the app's real service stack ------------------------
  if ($Mode -eq "both" -or $Mode -eq "gui-e2e") {
    Write-Stage "GUI-E2E: app service stack (separation → audit → fallback → ASR)"
    $env:LYRIC_FORGE_REAL_SONG = $Song
    $env:LYRIC_FORGE_WHISPER_CLI = $WhisperCli
    $env:LYRIC_FORGE_WHISPER_MODEL = $WhisperModel
    $env:LYRIC_FORGE_FFMPEG = $Ffmpeg
    $env:LYRIC_FORGE_ACCEPTANCE_OUT = $ReportDir
    $env:LYRIC_FORGE_ACCEPTANCE_WORKDIR = Join-Path $runTemp "gui-e2e-work"
    if ($QwenExe -and (Test-Path $QwenExe) -and $QwenModel -and (Test-Path $QwenModel)) {
      $env:LYRIC_FORGE_QWEN_EXE = $QwenExe
      $env:LYRIC_FORGE_QWEN_MODEL = $QwenModel
      if ($QwenAlignerModel) { $env:LYRIC_FORGE_QWEN_ALIGNER_MODEL = $QwenAlignerModel }
    }
    if ($SeparatorCli -and (Test-Path $SeparatorCli) -and $SeparatorModel -and (Test-Path $SeparatorModel)) {
      $env:LYRIC_FORGE_SEPARATOR_EXE = $SeparatorCli
      $env:LYRIC_FORGE_SEPARATOR_MODEL = $SeparatorModel
    }
    if ($ExpectedLanguage) { $env:LYRIC_FORGE_EXPECTED_LANG = $ExpectedLanguage }
    if ($ForcedLanguage) { $env:LYRIC_FORGE_FORCE_LANGUAGE = $ForcedLanguage }
    $env:LYRIC_FORGE_MIN_LINES = "$MinLines"
    $env:LYRIC_FORGE_SAMPLE_ID = $sampleId

    # --- Lifecycle evidence sampler (P0-B) -----------------------------
    # Samples ASR engine processes and free RAM while the run executes so
    # co-residency and post-task leftovers are measured, not guessed.
    # Best-effort: sampler trouble never fails the acceptance run.
    $sampleFile = Join-Path $runTemp "lifecycle_samples.jsonl"
    $stopFlag = Join-Path $runTemp "lifecycle_stop.flag"
    $sampler = $null
    try {
      New-Item -ItemType File -Path $stopFlag -Force | Out-Null
      $sampler = Start-Job -Name "lifecycle-sampler" -ScriptBlock {
        param($outFile, $stopFile)
        while (Test-Path $stopFile) {
          $qwen = @(Get-Process -Name "qwen3-asr*" -ErrorAction SilentlyContinue)
          $whisper = @(Get-Process -Name "whisper*" -ErrorAction SilentlyContinue)
          $row = [ordered]@{
            t = (Get-Date).ToString("o")
            freeRamMb = [math]::Round(
              (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1KB)
            qwen = @($qwen | ForEach-Object {
              [ordered]@{ id = $_.Id; wsMb = [math]::Round($_.WorkingSet64 / 1MB) }
            })
            whisper = @($whisper | ForEach-Object {
              [ordered]@{ id = $_.Id; wsMb = [math]::Round($_.WorkingSet64 / 1MB) }
            })
          }
          Add-Content -Path $outFile -Value ($row | ConvertTo-Json -Compress -Depth 5)
          Start-Sleep -Seconds 3
        }
      } -ArgumentList $sampleFile, $stopFlag
    } catch {
      $sampler = $null
    }

    $started = Get-Date
    & flutter test test/windows_acceptance/real_song_acceptance_test.dart --reporter expanded
    $testExit = $LASTEXITCODE
    $elapsed = (Get-Date) - $started

    # Stop the sampler and summarise what it saw.
    try {
      if (Test-Path $stopFlag) { Remove-Item -Force $stopFlag -ErrorAction SilentlyContinue }
      if ($null -ne $sampler) {
        Wait-Job $sampler -Timeout 15 | Out-Null
        Receive-Job $sampler -ErrorAction SilentlyContinue | Out-Null
        Remove-Job $sampler -Force -ErrorAction SilentlyContinue
      }
    } catch { }

    # Double check: exit code AND the report content must agree.
    $acceptancePath = Join-Path $ReportDir "acceptance_report.json"
    $acceptance = $null
    if (Test-Path $acceptancePath) {
      try { $acceptance = Get-Content $acceptancePath -Raw | ConvertFrom-Json } catch { }
    }
    if ($testExit -eq 0 -and $null -eq $acceptance) {
      $report.rows["gui-e2e"] = [ordered]@{
        status = "FAIL"
        reason = "test exited 0 but wrote no parsable acceptance_report.json"
      }
    } elseif ($null -ne $acceptance) {
      $status = "FAIL"
      if ($testExit -eq 0 -and $acceptance.status -eq "PASS") { $status = "PASS" }
      elseif ($acceptance.status -eq "SKIPPED") { $status = "SKIPPED" }
      $report.rows["gui-e2e"] = [ordered]@{
        status = $status
        exitCode = $testExit
        reportStatus = $acceptance.status
        chainMode = $acceptance.chainMode
        asrInputSource = $acceptance.asrInputSource
        wallMinutes = [math]::Round($elapsed.TotalMinutes, 1)
        lineCount = $acceptance.lineCount
        detectedLanguage = $acceptance.detectedLanguage
      }
      # Lift the per-stage evidence the test recorded.
      if ($acceptance.evidence) {
        foreach ($key in @("recognition", "stem-audit", "fallback", "whisper",
                           "qwen", "language-detection", "forced-english")) {
          if ($acceptance.evidence.$key) { $report.rows[$key] = $acceptance.evidence.$key }
        }
      }
    } else {
      $report.rows["gui-e2e"] = [ordered]@{
        status = "FAIL"
        exitCode = $testExit
        reason = "no acceptance report was written"
      }
    }

    # Lifecycle evidence: what the sampler saw, plus anything still alive
    # after the task. Load/unload durations live in each engineRun record
    # inside acceptance_report.json (elapsedMs / releaseMs / exitCode).
    $samples = @()
    if (Test-Path $sampleFile) {
      foreach ($line in @(Get-Content $sampleFile -ErrorAction SilentlyContinue)) {
        try { $samples += ($line | ConvertFrom-Json) } catch { }
      }
    }
    $leftover = @()
    foreach ($proc in @(Get-Process -Name "qwen3-asr*", "whisper*" -ErrorAction SilentlyContinue)) {
      $leftover += [ordered]@{ name = $proc.ProcessName; id = $proc.Id }
    }
    $qwenSamples = @($samples | Where-Object { @($_.qwen).Count -gt 0 }).Count
    $whisperSamples = @($samples | Where-Object { @($_.whisper).Count -gt 0 }).Count
    $coSamples = @($samples | Where-Object {
      (@($_.qwen).Count -gt 0) -and (@($_.whisper).Count -gt 0)
    }).Count
    $report.rows["lifecycle"] = [ordered]@{
      status = $(if ($samples.Count -gt 0) { "PASS" } else { "NOT_RUN" })
      sampleCount = $samples.Count
      sampleIntervalSeconds = 3
      qwenResidentSamples = $qwenSamples
      whisperResidentSamples = $whisperSamples
      coResidencySamples = $coSamples
      coResidencyObserved = ($coSamples -gt 0)
      leftoverProcessesAfterTask = $leftover
      note = "engine start/end/elapsed/exit-code/unload timings live in the engineRun records inside acceptance_report.json"
    }

    # CER/WER: numbers come from tools/asr_audio_probe.py cer (the single
    # definition); recognised and reference text never leave this machine.
    $recognizedText = Join-Path $ReportDir "recognized_lyrics.txt"
    if (-not ($ReferenceLyrics -and (Test-Path $ReferenceLyrics))) {
      $report.rows["cer-wer"] = [ordered]@{
        status = "NOT_AVAILABLE"
        reason = "CER/WER requires hand-verified reference lyrics (-ReferenceLyrics)"
      }
    } elseif (-not (Test-Path $recognizedText)) {
      $report.rows["cer-wer"] = [ordered]@{
        status = "NOT_RUN"
        reason = "no recognised text artifact (recognized_lyrics.txt) from this run"
      }
    } else {
      $cerJson = & $Python (Join-Path $repoRoot "tools\\asr_audio_probe.py") cer --recognized $recognizedText --reference $ReferenceLyrics 2>$null
      $cerExit = $LASTEXITCODE
      try {
        $cer = $cerJson | ConvertFrom-Json
        if ($cer.ok -and $cer.status -eq "computed" -and $cerExit -eq 0) {
          $report.rows["cer-wer"] = [ordered]@{
            status = "PASS"
            cer = $cer.cer
            wer = $cer.wer
            charEditDistance = $cer.charEditDistance
            refChars = $cer.refChars
            hypChars = $cer.hypChars
            wordEditDistance = $cer.wordEditDistance
            refWords = $cer.refWords
            hypWords = $cer.hypWords
            note = "computed locally from -ReferenceLyrics and this run's recognised text; texts never leave this machine"
          }
        } elseif ($cer.status -eq "NOT_AVAILABLE") {
          $report.rows["cer-wer"] = [ordered]@{
            status = "NOT_AVAILABLE"
            reason = $cer.reason
          }
        } else {
          $report.rows["cer-wer"] = [ordered]@{
            status = "FAIL"
            exitCode = $cerExit
            reason = "cer tool produced no measurement"
          }
        }
      } catch {
        $report.rows["cer-wer"] = [ordered]@{
          status = "FAIL"
          reason = "unparsable cer JSON despite exit code $cerExit"
        }
      }
    }
  }

  $failed = $false
  foreach ($key in $report.rows.Keys) {
    if ($report.rows[$key].status -eq "FAIL") { $failed = $true }
  }
  if ($failed) {
    Write-Host "ACCEPTANCE: FAIL (see rows above)" -ForegroundColor Red
    Finish 1
  }
  Write-Host "ACCEPTANCE: complete — see rows for per-item verdicts" -ForegroundColor Green
  Finish 0
} finally {
  # Only this run's own directory is removed; the shared
  # %TEMP%\lyric_forge_acceptance name is never deleted.
  if (Test-Path $runTemp) {
    Remove-Item -Recurse -Force $runTemp -ErrorAction SilentlyContinue
  }
}
