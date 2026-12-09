[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $AudioPath,
    [Parameter(Mandatory = $true)]
    [ValidateRange(1, 86400000)]
    [long] $ExpectedFullDurationMs,
    [Parameter(Mandatory = $true)]
    [switch] $ConfirmFullOriginal,
    [string[]] $ModelCacheRoot = @(),
    [string] $OutputDirectory = (Join-Path (Join-Path $env:LOCALAPPDATA 'LyricForge') 'asr-benchmarks'),
    [switch] $LaunchApp
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
$sampleId = [guid]::NewGuid().ToString('N').Substring(0, 12)
$startedAt = [DateTimeOffset]::UtcNow
$results = [System.Collections.Generic.List[object]]::new()
$logPath = $null
$reportPath = $null
$nativeBuildDirectory = $null
$exitCode = 0
$durationMs = $null
$audioStream = $null
$flutterVersion = $null
$dartVersion = $null
$ramFreeMb = $null
$ramTotalMb = $null
$gpu = [pscustomobject]@{ available = $false; vramFreeMb = $null; vramTotalMb = $null; temperatureC = $null }
$models = [ordered]@{ whisper = $false; qwen = $false; separator = $false }

function Find-Command([string] $Name) {
    $command = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) { return $null }
    return $command.Source
}

function Add-Stage([string] $Name, [string] $Status, [string] $Detail = '') {
    $results.Add([pscustomobject]@{ stage = $Name; status = $Status; detail = $Detail })
    Write-Host ("[{0}] {1}{2}" -f $Status, $Name, $(if ($Detail) { ": $Detail" } else { '' }))
}

function Read-GpuStats {
    $nvidiaSmi = Find-Command 'nvidia-smi'
    if (-not $nvidiaSmi) {
        return [pscustomobject]@{ available = $false; vramFreeMb = $null; vramTotalMb = $null; temperatureC = $null }
    }
    try {
        $raw = & $nvidiaSmi '--query-gpu=memory.free,memory.total,temperature.gpu' '--format=csv,noheader,nounits' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $raw) { throw 'GPU telemetry unavailable' }
        $first = ($raw | Select-Object -First 1).Split(',') | ForEach-Object { $_.Trim() }
        return [pscustomobject]@{
            available = $true
            vramFreeMb = [int]$first[0]
            vramTotalMb = [int]$first[1]
            temperatureC = [int]$first[2]
        }
    } catch {
        return [pscustomobject]@{ available = $true; vramFreeMb = $null; vramTotalMb = $null; temperatureC = $null }
    }
}

try {
    if (-not $IsWindows -and $env:OS -ne 'Windows_NT') { throw 'This acceptance entry point requires Windows.' }
    if (-not (Test-Path -LiteralPath $AudioPath -PathType Leaf)) { throw 'The selected local audio file does not exist.' }
    $audio = Get-Item -LiteralPath $AudioPath
    if ($audio.Length -le 0) { throw 'The selected audio file is empty.' }
    New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
    $OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
    $logPath = Join-Path $OutputDirectory ("asr-local-{0}.log" -f $sampleId)
    $reportPath = Join-Path $OutputDirectory ("asr-summary-{0}.json" -f $sampleId)
    Start-Transcript -LiteralPath $logPath -Force | Out-Null

    Push-Location $repoRoot
    try {
        $flutter = Find-Command 'flutter'
        $dart = Find-Command 'dart'
        $ffprobe = Find-Command 'ffprobe'
        $ffmpeg = Find-Command 'ffmpeg'
        $flutterVersion = $null
        $dartVersion = $null
        foreach ($tool in @(@{ name = 'Flutter'; path = $flutter }, @{ name = 'Dart'; path = $dart }, @{ name = 'FFmpeg'; path = $ffmpeg }, @{ name = 'ffprobe'; path = $ffprobe })) {
            if ($tool.path) { Add-Stage ("tool.{0}" -f $tool.name) 'PASS' 'found on PATH' }
            else { Add-Stage ("tool.{0}" -f $tool.name) 'SKIPPED' 'not found on PATH' }
        }
        if (-not $flutter -or -not $dart) { throw 'Flutter and Dart are both required for the regression test stage.' }
        $flutterVersion = (& $flutter --version 2>&1 | Select-Object -First 1).ToString().Trim()
        $dartVersion = (& $dart --version 2>&1 | Select-Object -First 1).ToString().Trim()
        $pinnedFlutter = (Get-Content -Raw (Join-Path $repoRoot '.fvmrc') | ConvertFrom-Json).flutter
        if ($pinnedFlutter -and $flutterVersion -notmatch [regex]::Escape($pinnedFlutter)) {
            Add-Stage 'toolchain.pin' 'FAIL' 'Flutter does not match .fvmrc'
            $exitCode = 1
        } else { Add-Stage 'toolchain.pin' 'PASS' 'Flutter pin checked' }

        if (-not $ffprobe) { throw 'ffprobe is required to verify full-file audio metadata; install FFmpeg locally.' }
        $probeText = & $ffprobe -v error -show_entries 'format=duration:stream=codec_type,sample_rate,channels,bits_per_sample,bits_per_raw_sample' -of json $audio.FullName 2>$null
        if ($LASTEXITCODE -ne 0) { throw 'ffprobe could not decode/probe the selected audio file.' }
        $probe = ($probeText -join "`n") | ConvertFrom-Json
        $audioStream = $probe.streams | Where-Object { $_.codec_type -eq 'audio' } | Select-Object -First 1
        $durationMs = [int64]([double]$probe.format.duration * 1000)
        if (-not $audioStream -or $durationMs -le 0) { throw 'The selected file has no valid audio stream/duration.' }
        if (-not $ConfirmFullOriginal) { throw 'Confirm that this is the complete original recording; excerpts are not accepted.' }
        if ([math]::Abs($durationMs - $ExpectedFullDurationMs) -gt 500) { throw 'The audio duration differs from the user-supplied expected full-recording duration by more than 500 ms.' }
        Add-Stage 'audio.probe' 'PASS' ("completeOriginalConfirmed=true; durationMs={0}; sampleRateHz={1}; channels={2}; bitDepth={3}" -f $durationMs, $audioStream.sample_rate, $audioStream.channels, $(if ($audioStream.bits_per_raw_sample) { $audioStream.bits_per_raw_sample } else { $audioStream.bits_per_sample }))

        $cpu = Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum
        $os = Get-CimInstance Win32_OperatingSystem
        $ramFreeMb = [int][math]::Floor($os.FreePhysicalMemory / 1024)
        $ramTotalMb = [int][math]::Floor($os.TotalVisibleMemorySize / 1024)
        $gpu = Read-GpuStats
        Add-Stage 'hardware.ram' 'PASS' ("logicalCpu={0}; ramFreeMb={1}; ramTotalMb={2}" -f $cpu.Sum, $ramFreeMb, $ramTotalMb)
        if ($gpu.available -and $null -ne $gpu.vramFreeMb -and $null -ne $gpu.temperatureC) {
            Add-Stage 'hardware.gpu' 'PASS' ("vramFreeMb={0}; vramTotalMb={1}; gpuTemperatureC={2}" -f $gpu.vramFreeMb, $gpu.vramTotalMb, $gpu.temperatureC)
        } else {
            Add-Stage 'hardware.gpu' 'SKIPPED' 'GPU telemetry/provider unavailable; no VRAM or temperature pass claimed'
        }

        $models = [ordered]@{ whisper = $false; qwen = $false; separator = $false }
        foreach ($root in $ModelCacheRoot) {
            if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
            $files = Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue
            foreach ($file in $files) {
                if ($file.Name -match '^ggml.*(large|medium|small|base|tiny).*\.bin$') { $models.whisper = $true }
                if ($file.Name -match 'qwen.*(safetensors|gguf|onnx)|model\.safetensors') { $models.qwen = $true }
                if ($file.Name -match 'htdemucs.*\.onnx') { $models.separator = $true }
            }
        }
        foreach ($engine in @('whisper', 'qwen', 'separator')) {
            if ($models[$engine]) { Add-Stage ("models.{0}" -f $engine) 'PASS' 'recognized model artifact found in a supplied cache root' }
            else { Add-Stage ("models.{0}" -f $engine) 'SKIPPED' 'not found by filename in supplied cache roots; no downloads attempted' }
        }

        $testFiles = @(
            'test/features/transcription/lyric_fusion_recall_test.dart',
            'test/features/transcription/whisper_loop_fusion_test.dart',
            'test/features/transcription/spoken_language/whisper_spoken_language_detector_test.dart',
            'test/features/transcription/chunk_asr_audio_verifier_test.dart',
            'test/features/transcription/vocal_check/pcm_wav_energy_reader_test.dart',
            'test/features/transcription/vocal_separation/local_project_vocal_separator_test.dart',
            'test/features/transcription/vocal_separation/workflow_vocal_separation_test.dart'
        )
        foreach ($testFile in $testFiles) {
            & $flutter test --no-pub $testFile 2>&1 | Tee-Object -FilePath $logPath -Append | Out-Host
            if ($LASTEXITCODE -eq 0) { Add-Stage ("test.{0}" -f [IO.Path]::GetFileNameWithoutExtension($testFile)) 'PASS' 'focused regression test' }
            else { Add-Stage ("test.{0}" -f [IO.Path]::GetFileNameWithoutExtension($testFile)) 'FAIL' 'see private local log'; $exitCode = 1 }
        }

        $cmake = Find-Command 'cmake'
        if ($cmake) {
            $nativeBuildDirectory = Join-Path $env:TEMP ("lyricforge-asr-native-{0}" -f $sampleId)
            & $cmake -S (Join-Path $repoRoot 'native/vocal_separator') -B $nativeBuildDirectory -DLFSEP_BUILD_CLI=OFF -DLFSEP_BUILD_TESTS=ON 2>&1 | Tee-Object -FilePath $logPath -Append | Out-Host
            $configured = $LASTEXITCODE -eq 0
            if ($configured) {
                & $cmake --build $nativeBuildDirectory --config Release 2>&1 | Tee-Object -FilePath $logPath -Append | Out-Host
                $built = $LASTEXITCODE -eq 0
            } else { $built = $false }
            if ($built) {
                & $cmake --build $nativeBuildDirectory --config Release --target test 2>&1 | Tee-Object -FilePath $logPath -Append | Out-Host
                if ($LASTEXITCODE -eq 0) { Add-Stage 'test.native_separator_contract' 'PASS' 'synthetic WAV/protocol tests; no ONNX model inference' }
                else { Add-Stage 'test.native_separator_contract' 'FAIL' 'see private local log'; $exitCode = 1 }
            } else { Add-Stage 'test.native_separator_contract' 'FAIL' 'CMake configure/build failed; see private local log'; $exitCode = 1 }
        } else { Add-Stage 'test.native_separator_contract' 'SKIPPED' 'CMake not found' }

        if ($LaunchApp) {
            Add-Stage 'ui.automation' 'NOT RUN' 'computer-use automation is not provided; application interaction must be manual'
            Write-Host 'Starting Windows app. In the app, import the exact complete file selected for this run and run recognition. Close the app to return; no transcript is captured by this script.'
            & $flutter run -d windows
            if ($LASTEXITCODE -ne 0) { Add-Stage 'ui.launch' 'FAIL' 'Flutter Windows app did not exit successfully'; $exitCode = 1 }
            else { Add-Stage 'ui.launch' 'PASS' 'app process exited; recognition itself is not asserted' }
        } else {
            Add-Stage 'ui.recognition' 'NOT RUN' 'rerun with -LaunchApp for manual full-file UI acceptance'
        }
    } finally {
        Pop-Location
    }
} catch {
    $exitCode = 1
    Add-Stage 'harness' 'FAIL' 'preflight did not complete; details are in the private local console'
    Write-Error $_.Exception.Message
} finally {
    if ($nativeBuildDirectory -and (Test-Path -LiteralPath $nativeBuildDirectory)) {
        Remove-Item -LiteralPath $nativeBuildDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($logPath -and (Test-Path -LiteralPath $logPath)) {
        try { Stop-Transcript | Out-Null } catch { }
    }
    $report = [ordered]@{
        schemaVersion = 1
        sampleId = $sampleId
        startedAtUtc = $startedAt.ToString('o')
        completedAtUtc = [DateTimeOffset]::UtcNow.ToString('o')
        platform = 'windows'
        audio = if ($durationMs) { [ordered]@{ durationMs = $durationMs; sampleRateHz = [int]$audioStream.sample_rate; channels = [int]$audioStream.channels; bitDepth = $audioStream.bits_per_raw_sample } } else { $null }
        toolchain = [ordered]@{ flutterVersion = $flutterVersion; dartVersion = $dartVersion; ffmpegAvailable = [bool](Find-Command 'ffmpeg'); ffprobeAvailable = [bool](Find-Command 'ffprobe') }
        hardware = [ordered]@{ ramFreeMb = $ramFreeMb; ramTotalMb = $ramTotalMb; gpuAvailable = $gpu.available; vramFreeMb = $gpu.vramFreeMb; vramTotalMb = $gpu.vramTotalMb; gpuTemperatureC = $gpu.temperatureC }
        modelArtifactsFound = $models
        stages = @($results)
        quality = [ordered]@{ cer = $null; wer = $null; lyricsCoverage = $null; referenceStatus = 'NOT PROVIDED'; fullSongAsr = 'NOT RUN'; separationContentInspection = 'NOT RUN'; timestampQuality = 'NOT RUN' }
        exitCode = $exitCode
    }
    if ($reportPath) {
        $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $reportPath -Encoding utf8
        Write-Host ("Anonymous summary: {0}" -f $reportPath)
        Write-Host ("Private local test log: {0}" -f $logPath)
    }
}
exit $exitCode
