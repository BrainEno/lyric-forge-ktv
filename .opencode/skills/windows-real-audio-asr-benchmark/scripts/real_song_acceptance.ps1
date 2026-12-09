<#
.SYNOPSIS
  Wrapper for the repository acceptance entry point. Keeps the skill
  self-contained: run this from anywhere; it locates the repo script.
#>
[CmdletBinding()]
param(
  [string]$Song = $env:LYRIC_FORGE_REAL_SONG,
  [string]$MusicDir = "",
  [string]$ExpectedLanguage = "",
  [int]$MinLines = 3
)

$skillRoot = Split-Path -Parent $PSScriptRoot
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $skillRoot))
$repoScript = Join-Path $repoRoot "scripts\windows_real_song_acceptance.ps1"
if (-not (Test-Path $repoScript)) {
  throw "Repository script not found: $repoScript (run inside the lyric-forge-ktv checkout)"
}

$arguments = @{
  Song = $Song
  MusicDir = $MusicDir
  MinLines = $MinLines
}
if ($ExpectedLanguage) { $arguments.ExpectedLanguage = $ExpectedLanguage }

& $repoScript @arguments
exit $LASTEXITCODE
