"""Audio input quality checks for the ASR pipeline (verification tool).

This module is a *measurement* tool, not the production audio path. It reads
WAV files and reports the facts the investigation needs: format, peak, RMS,
clipping, silence, NaN/Inf, inter-channel correlation, and how a stereo-to-mono
downmix behaves compared with the individual channels. It is standard library
only so it can run on any CI runner or a Windows machine without a Python
package install.

It does NOT decide what the Dart pipeline should do. Its downmix comparison
measures mechanisms (for example phase cancellation); whether a specific song
suffers from them must be shown with the real Windows run and reported as
evidence, not inferred from this module.

Supported input: RIFF/WAVE with integer PCM (8/16/24/32-bit) or IEEE float
(32/64-bit), including WAVE_FORMAT_EXTENSIBLE. Files are read fully into
memory, so keep fixtures short; real songs are measured on Windows.
"""

from __future__ import annotations

import math
import struct
import sys
from array import array
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Sequence

PCM = 1
IEEE_FLOAT = 3
EXTENSIBLE = 0xFFFE

# Frame RMS below this is treated as silence: about -60 dBFS, matching
# SpokenLanguagePolicy.silenceRms in the Dart code so both layers agree.
SILENCE_RMS = 0.001
SILENCE_WINDOW_SECONDS = 0.1

# Samples at or above this magnitude count as clipped. 0.999 instead of 1.0
# tolerates the single-LSB rounding that decoders produce at full scale.
CLIP_LEVEL = 0.999

# A downmix whose RMS falls below this fraction of the mean channel RMS has
# lost more than half of its energy to cancellation (-6 dB). Chosen as a
# clear-cut diagnostic threshold; tests pin both sides of it.
CANCELLATION_RATIO = 0.5


class WavFormatError(ValueError):
    """Raised when a file is not a WAV this tool can measure."""


@dataclass
class WavData:
    sample_rate: int
    channels: int
    bits_per_sample: int
    encoding: str  # "pcm" or "float"
    frames: int
    # One array('d') per channel, values normalised to [-1, 1].
    samples: List[array] = field(repr=False)

    @property
    def duration_seconds(self) -> float:
        return self.frames / self.sample_rate if self.sample_rate else 0.0


def read_wav(path: str) -> WavData:
    with open(path, "rb") as handle:
        blob = handle.read()
    return parse_wav(blob)


def parse_wav(blob: bytes) -> WavData:
    if len(blob) < 12 or blob[0:4] != b"RIFF" or blob[8:12] != b"WAVE":
        raise WavFormatError("not a RIFF/WAVE file")
    fmt: Optional[tuple] = None
    data: Optional[bytes] = None
    offset = 12
    while offset + 8 <= len(blob):
        chunk_id = blob[offset:offset + 4]
        size = struct.unpack_from("<I", blob, offset + 4)[0]
        body_start = offset + 8
        body = blob[body_start:body_start + size]
        if chunk_id == b"fmt ":
            fmt = struct.unpack_from("<HHIIHH", body, 0)
            tag, channels, rate, _, _, bits = fmt
            if tag == EXTENSIBLE and len(body) >= 26:
                # The sub-format GUID's first two bytes hold the real tag.
                tag = struct.unpack_from("<H", body, 24)[0]
            fmt = (tag, channels, rate, bits)
        elif chunk_id == b"data":
            data = body
        offset = body_start + size + (size & 1)
    if fmt is None or data is None:
        raise WavFormatError("missing fmt or data chunk")
    tag, channels, rate, bits = fmt
    if channels < 1 or rate < 1:
        raise WavFormatError("invalid channel count or sample rate")
    if tag == PCM:
        encoding = "pcm"
    elif tag == IEEE_FLOAT:
        encoding = "float"
    else:
        raise WavFormatError(f"unsupported WAV format tag {tag}")
    bytes_per_sample = bits // 8
    if bytes_per_sample == 0 or len(data) % (bytes_per_sample * channels):
        raise WavFormatError("data chunk is not a whole number of frames")
    frames = len(data) // (bytes_per_sample * channels)
    samples = [array("d") for _ in range(channels)]
    _decode(data, encoding, bits, channels, frames, samples)
    return WavData(rate, channels, bits, encoding, frames, samples)


def _decode(data, encoding, bits, channels, frames, out) -> None:
    if encoding == "float" and bits == 32:
        values = array("f")
        values.frombytes(data)
        _deinterleave(values, channels, out)
    elif encoding == "float" and bits == 64:
        values = array("d")
        values.frombytes(data)
        _deinterleave(values, channels, out)
    elif encoding == "pcm" and bits == 16:
        values = array("h")
        values.frombytes(data)
        scale = 1.0 / 32768.0
        _deinterleave(values, channels, out, scale)
    elif encoding == "pcm" and bits == 32:
        values = array("i")
        values.frombytes(data)
        _deinterleave(values, channels, out, 1.0 / 2147483648.0)
    elif encoding == "pcm" and bits == 8:
        # 8-bit WAV is unsigned with a 128 midpoint.
        for index, byte in enumerate(data):
            out[index % channels].append((byte - 128) / 128.0)
    elif encoding == "pcm" and bits == 24:
        for index in range(frames * channels):
            raw = data[index * 3:index * 3 + 3]
            value = int.from_bytes(raw, "little", signed=True)
            out[index % channels].append(value / 8388608.0)
    else:
        raise WavFormatError(f"unsupported {encoding} {bits}-bit sample size")


def _deinterleave(values, channels, out, scale: float = 1.0) -> None:
    for channel in range(channels):
        target = out[channel]
        target.extend(v * scale for v in values[channel::channels])


def measure(samples: Sequence[float], sample_rate: int) -> Dict[str, float]:
    """Peak, RMS, clipping, silence and non-finite counts for one signal."""
    count = len(samples)
    if count == 0:
        return {"peak": 0.0, "rms": 0.0, "clippingRatio": 0.0,
                "silenceRatio": 1.0, "nonFiniteCount": 0}
    peak = 0.0
    total = 0.0
    clipped = 0
    non_finite = 0
    for value in samples:
        if not math.isfinite(value):
            non_finite += 1
            continue
        magnitude = abs(value)
        if magnitude > peak:
            peak = magnitude
        total += value * value
        if magnitude >= CLIP_LEVEL:
            clipped += 1
    return {
        "peak": round(peak, 6),
        "rms": round(math.sqrt(total / count), 6),
        "clippingRatio": round(clipped / count, 6),
        "silenceRatio": round(_silence_ratio(samples, sample_rate), 6),
        "nonFiniteCount": non_finite,
    }


def _silence_ratio(samples: Sequence[float], sample_rate: int) -> float:
    window = max(1, int(sample_rate * SILENCE_WINDOW_SECONDS))
    windows = 0
    silent = 0
    for start in range(0, len(samples), window):
        chunk = samples[start:start + window]
        if not chunk:
            break
        windows += 1
        energy = sum(v * v for v in chunk if math.isfinite(v))
        if math.sqrt(energy / len(chunk)) < SILENCE_RMS:
            silent += 1
    return silent / windows if windows else 1.0


def correlation(left: Sequence[float], right: Sequence[float]) -> Optional[float]:
    """Pearson correlation of two channels; None when one is constant/silent."""
    n = min(len(left), len(right))
    if n == 0:
        return None
    mean_l = sum(left[:n]) / n
    mean_r = sum(right[:n]) / n
    cov = var_l = var_r = 0.0
    for i in range(n):
        dl = left[i] - mean_l
        dr = right[i] - mean_r
        cov += dl * dr
        var_l += dl * dl
        var_r += dr * dr
    if var_l <= 0.0 or var_r <= 0.0:
        return None
    return round(cov / math.sqrt(var_l * var_r), 6)


def downmix_mean(channels: Sequence[array]) -> array:
    """Equal-weight mean of all channels: what `ffmpeg -ac 1` does by default."""
    n = min(len(c) for c in channels)
    count = len(channels)
    out = array("d", bytes(8 * n))
    for channel in channels:
        for i in range(n):
            out[i] += channel[i]
    for i in range(n):
        out[i] /= count
    return out


def analyze_wav(path: str) -> Dict[str, object]:
    """Full input-audio report for one file, as a JSON-serialisable dict."""
    return analyze_parsed(read_wav(path))


def analyze_parsed(wav: WavData) -> Dict[str, object]:
    """The report for an already decoded WAV."""
    report: Dict[str, object] = {
        "sampleRate": wav.sample_rate,
        "channels": wav.channels,
        "bitsPerSample": wav.bits_per_sample,
        "encoding": wav.encoding,
        "durationSeconds": round(wav.duration_seconds, 3),
        "frames": wav.frames,
        "overall": measure(_flatten(wav.samples), wav.sample_rate),
        "perChannel": [measure(c, wav.sample_rate) for c in wav.samples],
    }
    if wav.channels == 2:
        left, right = wav.samples
        mean = downmix_mean(wav.samples)
        mean_rms = measure(mean, wav.sample_rate)["rms"]
        channel_rms = [m["rms"] for m in report["perChannel"]]  # type: ignore[index]
        reference = math.sqrt((channel_rms[0] ** 2 + channel_rms[1] ** 2) / 2)
        ratio = mean_rms / reference if reference > 0 else None
        report["stereo"] = {
            "correlation": correlation(left, right),
            "meanDownmix": measure(mean, wav.sample_rate),
            "cancellationRatio": None if ratio is None else round(ratio, 6),
            "cancellationSuspected": ratio is not None and ratio < CANCELLATION_RATIO,
        }
    return report


def _flatten(channels: Sequence[array]) -> array:
    out = array("d")
    for i in range(min(len(c) for c in channels)):
        for channel in channels:
            out.append(channel[i])
    return out


def check_stem_pair(mix: WavData, vocals: WavData, accompaniment: WavData,
                    duration_tolerance_s: float = 0.01) -> Dict[str, object]:
    """Contract checks for separator output against its input mix.

    Passing these only proves the files are *well formed and matched*. Whether
    the vocals contain the singing is a separate, content-level check that
    needs a human-verified reference (see the Windows acceptance Skill).
    """
    problems: List[str] = []
    for label, stem in (("vocals", vocals), ("accompaniment", accompaniment)):
        if stem.sample_rate != mix.sample_rate:
            problems.append(f"{label}: sample rate {stem.sample_rate} != {mix.sample_rate}")
        if stem.channels != mix.channels:
            problems.append(f"{label}: channels {stem.channels} != {mix.channels}")
        if abs(stem.duration_seconds - mix.duration_seconds) > duration_tolerance_s:
            problems.append(f"{label}: duration {stem.duration_seconds:.3f}s != {mix.duration_seconds:.3f}s")
        overall = measure(_flatten(stem.samples), stem.sample_rate)
        if overall["nonFiniteCount"]:
            problems.append(f"{label}: {overall['nonFiniteCount']} NaN/Inf samples")
        if overall["clippingRatio"] > 0.001:
            problems.append(f"{label}: clipping ratio {overall['clippingRatio']}")
        if overall["silenceRatio"] >= 0.999:
            problems.append(f"{label}: entirely silent")
    return {"ok": not problems, "problems": problems}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: audio_qc.py <file.wav>", file=sys.stderr)
        sys.exit(2)
    import json
    print(json.dumps(analyze_wav(sys.argv[1]), indent=2, ensure_ascii=False))
