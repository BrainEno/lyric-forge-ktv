#!/usr/bin/env python3
"""Audio-chain diagnostics for the Lyric Forge KTV ASR pipeline.

This is a *verification tool*, not part of the production pipeline: the
production downmix policy lives in Dart
(`lib/features/transcription/domain/models/stereo_downmix.dart`) and this
script only measures audio and mirrors those thresholds so a Windows machine
can reproduce the evidence for a real song without a Dart toolchain.

  asr_audio_probe.py analyze      <audio>                      # one file
  asr_audio_probe.py compare      <audio> [--ffmpeg PATH]      # downmix A/B
  asr_audio_probe.py check-stems  <input.wav> <stem-dir> [--log FILE]
  asr_audio_probe.py cer          --recognized TXT --reference TXT
  asr_audio_probe.py self-test                               # synthetic fixtures

All commands print one JSON object on stdout. `compare` optionally decodes
through FFmpeg with the exact production arguments; without FFmpeg it
analyzes the variants from the decoded samples only (documented in the JSON
as `method`).
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

# ---------------------------------------------------------------------------
# WAV reading. Python's `wave` module only handles integer PCM; a small RIFF
# parser covers 8/16/24/32-bit PCM and 32/64-bit float as well, because
# "does this file contain NaN/Inf?" is exactly the question for float stems.
# ---------------------------------------------------------------------------

FORMAT_PCM = 1
FORMAT_FLOAT = 3
FORMAT_EXTENSIBLE = 0xFFFE


class WavData:
    def __init__(self, sample_rate, channels, bits, is_float, frames):
        self.sample_rate = sample_rate
        self.channels = channels
        self.bits = bits
        self.is_float = is_float
        # frames: list of tuples, one tuple per frame, values in [-1, 1]
        self.frames = frames

    @property
    def duration(self):
        return len(self.frames) / self.sample_rate if self.sample_rate else 0.0


def read_wav(path):
    with open(path, "rb") as handle:
        blob = handle.read()
    if len(blob) < 12 or blob[0:4] != b"RIFF" or blob[8:12] != b"WAVE":
        raise ValueError(f"{path}: not a RIFF/WAVE file")
    fmt = None
    data = None
    offset = 12
    while offset + 8 <= len(blob):
        chunk_id = blob[offset : offset + 4]
        declared = struct.unpack_from("<I", blob, offset + 4)[0]
        body = offset + 8
        available = len(blob) - body
        if chunk_id == b"fmt ":
            if declared < 16:
                raise ValueError(f"{path}: fmt chunk too short")
            code, channels, rate, _, block_align, bits = struct.unpack_from(
                "<HHIIHH", blob, body
            )
            if code == FORMAT_EXTENSIBLE and declared >= 40:
                code = struct.unpack_from("<H", blob, body + 24)[0]
            fmt = (code, channels, rate, bits, block_align)
        elif chunk_id == b"data":
            size = available if declared in (0, 0xFFFFFFFF) else min(declared, available)
            data = blob[body : body + size]
            if fmt is not None:
                break
        offset = body + declared + declared % 2
    if fmt is None:
        raise ValueError(f"{path}: no fmt chunk")
    if data is None:
        raise ValueError(f"{path}: no data chunk")
    code, channels, rate, bits, block_align = fmt
    is_float = code == FORMAT_FLOAT
    if code not in (FORMAT_PCM, FORMAT_FLOAT):
        raise ValueError(f"{path}: unsupported format code {code}")
    if bits not in (8, 16, 24, 32, 64):
        raise ValueError(f"{path}: unsupported width {bits} bit")
    if bits == 64 and not is_float:
        raise ValueError(f"{path}: 64-bit integer PCM is not supported")
    if channels <= 0 or block_align != channels * bits // 8:
        raise ValueError(f"{path}: inconsistent block align")

    frames = []
    step = block_align
    count = len(data) // step
    for index in range(count):
        base = index * step
        frame = []
        for channel in range(channels):
            pos = base + channel * (bits // 8)
            if is_float:
                if bits == 32:
                    value = struct.unpack_from("<f", data, pos)[0]
                else:
                    value = struct.unpack_from("<d", data, pos)[0]
            elif bits == 8:
                value = (data[pos] - 128) / 128.0
            elif bits == 16:
                value = struct.unpack_from("<h", data, pos)[0] / 32768.0
            elif bits == 24:
                raw = data[pos] | (data[pos + 1] << 8) | (data[pos + 2] << 16)
                if raw & 0x800000:
                    raw -= 1 << 24
                value = raw / 8388608.0
            else:  # 32-bit int
                value = struct.unpack_from("<i", data, pos)[0] / 2147483648.0
            frame.append(value)
        frames.append(tuple(frame))
    return WavData(rate, channels, bits, is_float, frames)


# ---------------------------------------------------------------------------
# Measurements. The definitions must match
# `lib/features/transcription/data/services/pcm_wav_channel_stats.dart`:
# mid RMS is the RMS of (L+R)/2, energy RMS is sqrt(mean of per-sample
# squares) over all channels, correlation is Pearson over the two channels.
# ---------------------------------------------------------------------------


def _rms(values):
    if not values:
        return 0.0
    return math.sqrt(sum(v * v for v in values) / len(values))


def measure(wav):
    channels = wav.channels
    n = len(wav.frames)
    per_channel = [[] for _ in range(channels)]
    mid = []
    nan_count = 0
    inf_count = 0
    clipping = 0
    total = n * channels
    for frame in wav.frames:
        for channel, value in enumerate(frame):
            if math.isnan(value):
                nan_count += 1
                value = 0.0
            elif math.isinf(value):
                inf_count += 1
                value = 0.0
            per_channel[channel].append(value)
            if abs(value) >= 0.999:
                clipping += 1
        mid.append(sum(frame) / channels)

    channel_rms = [_rms(ch) for ch in per_channel]
    channel_peak = [max((abs(v) for v in ch), default=0.0) for ch in per_channel]
    energy_rms = math.sqrt(
        sum(sum(v * v for v in ch) for ch in per_channel) / max(total, 1)
    )
    mid_rms = _rms(mid)

    correlation = 1.0
    if channels >= 2 and n > 1:
        left, right = per_channel[0], per_channel[1]
        mean_l = sum(left) / n
        mean_r = sum(right) / n
        var_l = sum((v - mean_l) ** 2 for v in left)
        var_r = sum((v - mean_r) ** 2 for v in right)
        cov = sum((l - mean_l) * (r - mean_r) for l, r in zip(left, right))
        denominator = math.sqrt(var_l * var_r)
        if denominator > 0:
            correlation = max(-1.0, min(1.0, cov / denominator))

    # Silence ratio in 20 ms frames (matches the Dart energy reader's frame
    # length so the Windows report and the app's vocal checks agree).
    frame_len = max(1, int(wav.sample_rate * 0.02))
    silent_frames = 0
    frame_count = 0
    for start in range(0, n, frame_len):
        block = mid[start : start + frame_len]
        if not block:
            continue
        frame_count += 1
        if _rms(block) <= 0.001:  # SpokenLanguagePolicy.silenceRms
            silent_frames += 1

    return {
        "durationSeconds": round(wav.duration, 3),
        "sampleRate": wav.sample_rate,
        "channels": channels,
        "bitDepth": wav.bits,
        "sampleFormat": "float" if wav.is_float else "pcm",
        "frameCount": n,
        "peak": round(max(channel_peak, default=0.0), 6),
        "peakPerChannel": [round(v, 6) for v in channel_peak],
        "rmsPerChannel": [round(v, 6) for v in channel_rms],
        "midRms": round(mid_rms, 6),
        "energyRms": round(energy_rms, 6),
        "midRetention": round(mid_rms / energy_rms, 6) if energy_rms > 0 else 1.0,
        "correlation": round(correlation, 6),
        "clippingRatio": round(clipping / max(total, 1), 8),
        "silenceRatio": round(silent_frames / max(frame_count, 1), 6),
        "nanCount": nan_count,
        "infCount": inf_count,
    }


# Mirror of `StereoDownmixPolicy.decide` — kept in sync by the self-test and
# documented as a verification mirror, never as the production implementation.
PHASE_CANCELLATION_CORRELATION = -0.30
MID_RETENTION_FLOOR = 0.50
SILENT_ENERGY_RMS = 0.00001


def decide_downmix(stats):
    if stats["energyRms"] < SILENT_ENERGY_RMS:
        return "average", "silent_input"
    cancels = (
        stats["correlation"] <= PHASE_CANCELLATION_CORRELATION
        or stats["midRetention"] < MID_RETENTION_FLOOR
    )
    if not cancels:
        return "average", "correlated_stereo"
    if stats["rmsPerChannel"][1] > stats["rmsPerChannel"][0]:
        return "right", "phase_cancellation"
    return "left", "phase_cancellation"


def find_ffmpeg(explicit=None):
    if explicit:
        return explicit
    env = os.environ.get("FFMPEG")
    if env:
        return env
    found = shutil.which("ffmpeg")
    if found:
        return found
    try:
        import imageio_ffmpeg  # type: ignore

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return None


def ffmpeg_downmix(ffmpeg, source, mode, workdir):
    target = os.path.join(workdir, f"variant_{mode}.wav")
    arguments = [ffmpeg, "-y", "-loglevel", "error", "-i", source, "-vn"]
    if mode == "left":
        arguments += ["-af", "pan=mono|c0=1.0*c0"]
    elif mode == "right":
        arguments += ["-af", "pan=mono|c0=1.0*c1"]
    arguments += ["-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", target]
    subprocess.run(arguments, check=True, capture_output=True)
    return read_wav(target)


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------


def command_analyze(args):
    wav = read_wav(args.audio)
    report = measure(wav)
    report["file"] = os.path.basename(args.audio)
    return report


def command_compare(args):
    wav = read_wav(args.audio)
    stats = measure(wav)
    mode, reason = decide_downmix(stats)
    report = {
        "file": os.path.basename(args.audio),
        "productionStats": stats,
        "decision": {"mode": mode, "reason": reason},
        "method": "sample-analysis",
        "variants": {},
    }
    ffmpeg = find_ffmpeg(args.ffmpeg)
    if ffmpeg:
        with tempfile.TemporaryDirectory() as workdir:
            for variant in ("average", "left", "right"):
                decoded = ffmpeg_downmix(ffmpeg, args.audio, variant, workdir)
                variant_stats = measure(decoded)
                report["variants"][variant] = {
                    "rms": variant_stats["rmsPerChannel"][0],
                    "peak": variant_stats["peak"],
                }
        report["method"] = "ffmpeg-decode"
        report["ffmpeg"] = os.path.basename(ffmpeg)
    return report


def command_check_stems(args):
    input_wav = read_wav(args.input)
    input_stats = measure(input_wav)
    report = {
        "input": input_stats,
        "stems": {},
        "failures": [],
    }

    def check(name, path):
        try:
            stem = read_wav(path)
        except (OSError, ValueError) as error:
            report["failures"].append(f"{name}: {error}")
            return None
        stats = measure(stem)
        report["stems"][name] = stats
        if stats["sampleRate"] != input_stats["sampleRate"] or stats[
            "channels"
        ] != input_stats["channels"]:
            report["failures"].append(f"{name}: format mismatch")
        delta = abs(stats["durationSeconds"] - input_stats["durationSeconds"])
        if delta > 0.25:
            report["failures"].append(f"{name}: duration delta {delta:.3f}s")
        return stats

    vocals = check("vocals", os.path.join(args.stem_dir, "vocals.wav"))
    acc_path = os.path.join(args.stem_dir, "accompaniment.wav")
    acc = check("accompaniment", acc_path) if os.path.exists(acc_path) else None

    if vocals:
        ratio = vocals["energyRms"] / input_stats["energyRms"] if input_stats["energyRms"] else None
        report["vocalsToMixRatio"] = round(ratio, 6) if ratio is not None else None
        if vocals["energyRms"] < 0.0001 or (ratio is not None and ratio < 0.03):
            report["failures"].append("vocals: silent stem")
        if ratio is not None and ratio > 2.0:
            report["failures"].append("vocals: abnormal gain")
        if (
            acc is not None
            and input_stats["energyRms"] > 0
            and acc["energyRms"] / input_stats["energyRms"] < 0.01
            and abs(vocals["energyRms"] - input_stats["energyRms"])
            / input_stats["energyRms"]
            < 0.02
        ):
            report["failures"].append("vocals: copy of the mix")

    if args.log:
        try:
            with open(args.log, "r", encoding="utf-8", errors="replace") as handle:
                lines = handle.read().splitlines()
            report["separator"] = {
                "providers": [
                    line.split()[1]
                    for line in lines
                    if line.startswith("LF_PROVIDER ")
                ],
                "stats": [line for line in lines if line.startswith("LF_STATS ")],
                "done": any(line.startswith("LF_DONE ") for line in lines),
                "errors": [line for line in lines if line.startswith("LF_ERROR")],
            }
        except OSError as error:
            report["failures"].append(f"log: {error}")

    report["ok"] = not report["failures"]
    return report


def command_self_test(_args):
    rate = 8000
    seconds = 1.0
    checks = []

    def fixture(builder):
        frames = [builder(i / rate) for i in range(int(seconds * rate))]
        return WavData(rate, 2, 16, False, frames)

    # 1. centred vocal + anti-phase instrument: correlation positive, the
    # average keeps the vocal.
    def centred(t):
        vocal = 0.5 * math.sin(2 * math.pi * 220 * t)
        side = 0.3 * math.sin(2 * math.pi * 80 * t)
        return (vocal + side, vocal - side)

    stats = measure(fixture(centred))
    checks.append(("centred corr>0", stats["correlation"] > 0.0, stats["correlation"]))
    mode, _ = decide_downmix(stats)
    checks.append(("centred keeps average", mode == "average", mode))

    # 2. full anti-phase: mid reads silence while channels hold the signal.
    def anti(t):
        value = 0.5 * math.sin(2 * math.pi * 220 * t)
        return (value, -value)

    stats = measure(fixture(anti))
    checks.append(("anti mid≈0", stats["midRms"] < 0.01, stats["midRms"]))
    checks.append(("anti energy>0", stats["energyRms"] > 0.1, stats["energyRms"]))
    checks.append(("anti corr≈-1", stats["correlation"] < -0.99, stats["correlation"]))
    mode, reason = decide_downmix(stats)
    checks.append(
        ("anti picks a channel", mode in ("left", "right") and reason == "phase_cancellation", (mode, reason))
    )

    # 3. silent input stays on the default average.
    stats = measure(fixture(lambda t: (0.0, 0.0)))
    mode, reason = decide_downmix(stats)
    checks.append(("silent keeps average", (mode, reason) == ("average", "silent_input"), (mode, reason)))

    # 4. Haas-widened vocal (delay 20 ms, inverted right) must NOT trigger
    # the fallback: measured retention is ~0.96 and correlation high.
    delay = int(0.02 * rate)
    history = [0.5 * math.sin(2 * math.pi * 220 * (i / rate)) for i in range(int(seconds * rate) + delay)]

    def haas(t):
        i = int(t * rate)
        left = history[i]
        right = -history[i + delay] if i + delay < len(history) else 0.0
        return (left, right)

    stats = measure(fixture(haas))
    mode, _ = decide_downmix(stats)
    checks.append(("haas keeps average", mode == "average", (mode, stats["correlation"], stats["midRetention"])))

    # 5. NaN/Inf detection on float frames.
    float_wav = WavData(rate, 1, 32, True, [(float("nan"),), (float("inf"),), (0.5,)])
    stats = measure(float_wav)
    checks.append(("nan counted", stats["nanCount"] == 1, stats["nanCount"]))
    checks.append(("inf counted", stats["infCount"] == 1, stats["infCount"]))

    # 6. equality of loudness definition: energy RMS of a mono sine at
    # amplitude a equals a/sqrt(2).
    amplitude = 0.5
    mono = WavData(rate, 1, 16, False, [(amplitude * math.sin(2 * math.pi * 220 * i / rate),) for i in range(rate)])
    stats = measure(mono)
    expected = amplitude / math.sqrt(2)
    checks.append(
        ("mono sine rms", abs(stats["energyRms"] - expected) < 0.01, (stats["energyRms"], expected))
    )

    # 7. clipping ratio counts |x| >= 0.999.
    clipped = WavData(rate, 1, 16, False, [(1.0,), (0.0,)])
    checks.append(("clipping ratio", measure(clipped)["clippingRatio"] == 0.5, measure(clipped)["clippingRatio"]))

    failed = [name for name, ok, _ in checks if not ok]
    return {
        "checks": [{"name": name, "ok": ok, "value": value} for name, ok, value in checks],
        "ok": not failed,
        "failed": failed,
        "note": "verification mirror of StereoDownmixPolicy; production is Dart",
    }


def _normalize_text(text):
    """Lowercase and keep only letters, digits and CJK *characters*.

    CJK punctuation (。、！…) and ASCII punctuation are not recognition
    errors, so they are dropped along with whitespace; the normalisation is
    documented so numbers are reproducible. Text itself is never printed by
    this tool."""
    out = []
    for ch in text.lower():
        code = ord(ch)
        cjk_char = (
            0x3040 <= code <= 0x30FF  # kana
            or 0x3400 <= code <= 0x9FFF  # CJK ideographs
            or 0xAC00 <= code <= 0xD7AF  # hangul
            or 0xF900 <= code <= 0xFAFF  # compatibility ideographs
            or code >= 0x20000
        )
        if ch.isalnum() or cjk_char:
            out.append(ch)
    return "".join(out)


def _words(text):
    """Whitespace tokens with edge punctuation stripped, lowercased."""
    out = []
    for token in text.lower().split():
        stripped = token.strip(".,;:!?\"'()[]{}，。！？；：、")
        if stripped:
            out.append(stripped)
    return out


def _edit_distance(a, b):
    if len(a) < len(b):
        a, b = b, a
    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        current = [i]
        for j, cb in enumerate(b, 1):
            current.append(
                min(current[-1] + 1, previous[j] + 1, previous[j - 1] + (ca != cb))
            )
        previous = current
    return previous[-1]


def command_cer(args):
    """CER/WER between recognised text and hand-verified reference lyrics.

    Only numbers leave this function; both texts stay on this machine. The
    acceptance report may state CER/WER as NOT_AVAILABLE until a human has
    verified the reference — this command computes them only from the two
    files it is given."""
    with open(args.recognized, encoding="utf-8") as handle:
        recognized = handle.read()
    with open(args.reference, encoding="utf-8") as handle:
        reference = handle.read()
    hyp_chars = _normalize_text(recognized)
    ref_chars = _normalize_text(reference)
    hyp_words = _words(recognized)
    ref_words = _words(reference)
    if not ref_chars:
        # An empty reference has no denominator: reporting 0 here would be a
        # fabricated CER/WER. The five-state contract says NOT_AVAILABLE.
        return {
            "ok": False,
            "status": "NOT_AVAILABLE",
            "cer": None,
            "wer": None,
            "reason": "hand-verified reference is empty after normalisation; "
            "CER/WER must not be reported",
            "note": "numbers only; recognised and reference text are never printed",
        }
    char_ed = _edit_distance(hyp_chars, ref_chars)
    word_ed = _edit_distance(hyp_words, ref_words)
    return {
        "ok": True,
        "status": "computed",
        "cer": round(char_ed / len(ref_chars), 4),
        "wer": round(word_ed / len(ref_words), 4) if ref_words else None,
        "charEditDistance": char_ed,
        "refChars": len(ref_chars),
        "hypChars": len(hyp_chars),
        "wordEditDistance": word_ed,
        "refWords": len(ref_words),
        "hypWords": len(hyp_words),
        "note": "numbers only; recognised and reference text are never printed",
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    analyze = sub.add_parser("analyze", help="measure one audio file")
    analyze.add_argument("audio")

    compare = sub.add_parser("compare", help="downmix variant comparison")
    compare.add_argument("audio")
    compare.add_argument("--ffmpeg", default=None)

    stems = sub.add_parser("check-stems", help="separation output contract")
    stems.add_argument("input")
    stems.add_argument("stem_dir")
    stems.add_argument("--log", default=None)

    cer = sub.add_parser("cer", help="CER/WER against hand-verified lyrics")
    cer.add_argument("--recognized", required=True)
    cer.add_argument("--reference", required=True)

    sub.add_parser("self-test", help="verify the analyzer on synthetic fixtures")

    args = parser.parse_args(argv)
    try:
        if args.command == "analyze":
            result = command_analyze(args)
        elif args.command == "compare":
            result = command_compare(args)
        elif args.command == "check-stems":
            result = command_check_stems(args)
        elif args.command == "cer":
            result = command_cer(args)
        else:
            result = command_self_test(args)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"ok": False, "error": str(error)}))
        return 1
    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 0 if result.get("ok", True) else 1


if __name__ == "__main__":
    raise SystemExit(main())
