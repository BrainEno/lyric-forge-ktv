<#
.SYNOPSIS
  Thin convenience wrapper for scripts\windows_real_song_acceptance.ps1.

.DESCRIPTION
  Exists because the acceptance skill and the phase-2 brief name this entry
  point. It forwards every parameter to the real driver unchanged; all
  acceptance logic, the five-state report rows and the temp-directory
  discipline live in windows_real_song_acceptance.ps1.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\real_song_acceptance.ps1 `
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
  [string]$SeparatorCli = $env:LYRIC_FORGE_SEPARATOR_EXE,
  [string]$SeparatorModel = $env:LYRIC_FORGE_SEPARATOR_MODEL,
  [string]$ExpectedLanguage = $env:LYRIC_FORGE_EXPECTED_LANG,
  [string]$ForcedLanguage = "",
  [string]$ReferenceLyrics = "",
  [int]$MinLines = 3,
  [string]$ReportDir = "",
  [ValidateSet("both", "gui-e2e", "diagnostics")]
  [string]$Mode = "both",
  [int]$MinRamMB = 4096,
  [string]$Python = "python"
)

$driver = Join-Path $PSScriptRoot "windows_real_song_acceptance.ps1"
& powershell -NoProfile -ExecutionPolicy Bypass -File $driver `
  -Song $Song -MusicDir $MusicDir `
  -WhisperCli $WhisperCli -WhisperModel $WhisperModel -Ffmpeg $Ffmpeg `
  -QwenExe $QwenExe -QwenModel $QwenModel -QwenAlignerModel $QwenAlignerModel `
  -SeparatorCli $SeparatorCli -SeparatorModel $SeparatorModel `
  -ExpectedLanguage $ExpectedLanguage -ForcedLanguage $ForcedLanguage `
  -ReferenceLyrics $ReferenceLyrics -MinLines $MinLines `
  -ReportDir $ReportDir -Mode $Mode -MinRamMB $MinRamMB -Python $Python
exit $LASTEXITCODE
