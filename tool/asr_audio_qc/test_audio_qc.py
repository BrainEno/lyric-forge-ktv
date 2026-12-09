"""Level 1/2 tests for audio_qc.py using generated, public-domain-safe signals.

Run: python3 -m unittest discover -s tool/asr_audio_qc -p 'test_*.py' -v
No real songs are used; every fixture is synthesised here and written to a
temporary directory that is removed afterwards.
"""

from __future__ import annotations

import math
import os
import shutil
import struct
import tempfile
import unittest
from array import array

import audio_qc as qc

RATE = 16000


def _pcm16_wav(channels_data, rate=RATE, bits=16) -> bytes:
    """Encode per-channel float signals (-1..1) as interleaved PCM WAV."""
    count = len(channels_data[0])
    channels = len(channels_data)
    if bits == 16:
        payload = array("h")
        scale = 32767
    else:
        raise ValueError("test helper supports 16-bit only")
    for i in range(count):
        for ch in channels_data:
            value = max(-1.0, min(1.0, ch[i]))
            payload.append(int(round(value * scale)))
    data = payload.tobytes()
    return _riff(1, channels, rate, bits, data)


def _float32_wav(channels_data, rate=RATE) -> bytes:
    count = len(channels_data[0])
    payload = array("f")
    for i in range(count):
        for ch in channels_data:
            payload.append(ch[i])
    return _riff(3, len(channels_data), rate, 32, payload.tobytes())


def _riff(tag, channels, rate, bits, data: bytes, extensible=False) -> bytes:
    block_align = channels * bits // 8
    if extensible:
        fmt = struct.pack("<HHIIHHHHI", 0xFFFE, channels, rate,
                          rate * block_align, block_align, bits, 22, bits, 4)
        fmt += struct.pack("<H", tag) + b"\x00\x00\x00\x00\x10\x00\x80\x00\x00\xaa\x00\x38\x9b\x71"
    else:
        fmt = struct.pack("<HHIIHH", tag, channels, rate,
                          rate * block_align, block_align, bits)
    body = b"WAVE" + b"fmt " + struct.pack("<I", len(fmt)) + fmt
    body += b"data" + struct.pack("<I", len(data)) + data
    return b"RIFF" + struct.pack("<I", len(body)) + body


def _tone(seconds, freq=440.0, amp=0.5, phase=0.0):
    n = int(seconds * RATE)
    return [amp * math.sin(2 * math.pi * freq * i / RATE + phase) for i in range(n)]


class ParseTests(unittest.TestCase):
    def test_pcm16_mono_roundtrip_keeps_format_and_duration(self):
        wav = qc.parse_wav(_pcm16_wav([_tone(2.0)]))
        self.assertEqual((wav.sample_rate, wav.channels, wav.bits_per_sample), (RATE, 1, 16))
        self.assertEqual(wav.encoding, "pcm")
        self.assertAlmostEqual(wav.duration_seconds, 2.0, places=6)

    def test_float32_is_read_without_integer_scaling(self):
        wav = qc.parse_wav(_float32_wav([[0.25, -0.25, 0.5]], rate=8000))
        self.assertEqual(wav.encoding, "float")
        self.assertAlmostEqual(wav.samples[0][2], 0.5, places=6)

    def test_extensible_pcm_is_recognised(self):
        data = array("h", [1000, -1000, 2000, -2000]).tobytes()
        blob = _riff(1, 2, RATE, 16, data, extensible=True)
        wav = qc.parse_wav(blob)
        self.assertEqual(wav.encoding, "pcm")
        self.assertEqual(wav.frames, 2)

    def test_rejects_non_wav_and_truncated_frames(self):
        with self.assertRaises(qc.WavFormatError):
            qc.parse_wav(b"not a wav file at all")
        blob = _riff(1, 2, RATE, 16, b"\x00\x01\x02")  # 3 bytes, not a frame multiple
        with self.assertRaises(qc.WavFormatError):
            qc.parse_wav(blob)


class DownmixTests(unittest.TestCase):
    def test_in_phase_stereo_keeps_full_energy(self):
        tone = _tone(1.0)
        wav = qc.parse_wav(_pcm16_wav([tone, tone]))
        report = qc.analyze_parsed(wav)
        self.assertFalse(report["stereo"]["cancellationSuspected"])
        self.assertAlmostEqual(report["stereo"]["cancellationRatio"], 1.0, places=3)
        self.assertAlmostEqual(report["stereo"]["correlation"], 1.0, places=3)

    def test_out_of_phase_stereo_is_flagged_as_cancelled(self):
        # L = -R: the equal-weight mono downmix is exactly silent.
        tone = _tone(1.0)
        wav = qc.parse_wav(_pcm16_wav([tone, [-v for v in tone]]))
        report = qc.analyze_parsed(wav)
        self.assertTrue(report["stereo"]["cancellationSuspected"])
        self.assertLess(report["stereo"]["meanDownmix"]["rms"], 1e-6)
        self.assertAlmostEqual(report["stereo"]["correlation"], -1.0, places=3)

    def test_single_channel_content_halves_mean_downmix_energy(self):
        # Vocal only in the left channel: mean downmix has half the amplitude,
        # and the cancellation ratio sits near 0.707 (-3 dB), above the flag.
        tone = _tone(1.0)
        wav = qc.parse_wav(_pcm16_wav([tone, [0.0] * len(tone)]))
        report = qc.analyze_parsed(wav)
        self.assertFalse(report["stereo"]["cancellationSuspected"])
        self.assertAlmostEqual(report["stereo"]["cancellationRatio"], 0.707, delta=0.01)


class MeasureTests(unittest.TestCase):
    def test_silence_is_fully_silent(self):
        m = qc.measure([0.0] * RATE, RATE)
        self.assertEqual(m["rms"], 0.0)
        self.assertEqual(m["silenceRatio"], 1.0)

    def test_clipping_counts_full_scale_samples(self):
        m = qc.measure([1.0, -1.0, 0.5, 0.0], RATE)
        self.assertAlmostEqual(m["clippingRatio"], 0.5)
        self.assertEqual(m["peak"], 1.0)

    def test_non_finite_samples_are_counted_and_excluded_from_rms(self):
        m = qc.measure([0.5, float("nan"), float("inf"), 0.5], RATE)
        self.assertEqual(m["nonFiniteCount"], 2)
        self.assertAlmostEqual(m["peak"], 0.5)

    def test_very_low_level_is_not_silence_but_is_measurable(self):
        # Peak 0.002 (about -54 dBFS) has RMS above SILENCE_RMS: not silent.
        quiet = [0.002 * math.sin(i / 10) for i in range(RATE)]
        m = qc.measure(quiet, RATE)
        self.assertLess(m["silenceRatio"], 1.0)
        self.assertGreater(m["rms"], 0.0)

    def test_float32_nan_survives_decoding_and_is_reported(self):
        wav = qc.parse_wav(_float32_wav([[0.1, float("nan"), 0.1]], rate=8000))
        self.assertEqual(qc.measure(wav.samples[0], 8000)["nonFiniteCount"], 1)


class StemContractTests(unittest.TestCase):
    def _wav(self, data, rate=RATE):
        return qc.parse_wav(_pcm16_wav([data], rate=rate))

    def test_matching_stems_pass(self):
        mix = self._wav(_tone(2.0))
        vocals = self._wav(_tone(2.0, amp=0.3))
        acc = self._wav(_tone(2.0, freq=220.0, amp=0.3))
        self.assertTrue(qc.check_stem_pair(mix, vocals, acc)["ok"])

    def test_length_mismatch_fails(self):
        mix = self._wav(_tone(2.0))
        short = self._wav(_tone(1.5))
        result = qc.check_stem_pair(mix, short, self._wav(_tone(2.0)))
        self.assertFalse(result["ok"])
        self.assertTrue(any("duration" in p for p in result["problems"]))

    def test_sample_rate_mismatch_fails(self):
        mix = self._wav(_tone(1.0))
        other = self._wav(_tone(1.0), rate=44100)
        result = qc.check_stem_pair(mix, other, self._wav(_tone(1.0)))
        self.assertTrue(any("sample rate" in p for p in result["problems"]))

    def test_silent_stem_fails(self):
        mix = self._wav(_tone(1.0))
        silent = self._wav([0.0] * RATE)
        result = qc.check_stem_pair(mix, silent, self._wav(_tone(1.0)))
        self.assertTrue(any("entirely silent" in p for p in result["problems"]))

    def test_nan_stem_fails(self):
        mix = qc.parse_wav(_float32_wav([_tone(1.0, amp=0.5)], rate=RATE))
        bad = qc.parse_wav(_float32_wav([[0.1] * (RATE - 1) + [float("nan")]], rate=RATE))
        result = qc.check_stem_pair(mix, bad, mix)
        self.assertTrue(any("NaN" in p for p in result["problems"]))


class FileReportTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="asr-qc-test-")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_analyze_wav_from_disk(self):
        path = os.path.join(self.dir, "fixture.wav")
        with open(path, "wb") as handle:
            handle.write(_pcm16_wav([_tone(1.0), _tone(1.0)]))
        report = qc.analyze_wav(path)
        self.assertEqual(report["channels"], 2)
        self.assertEqual(report["frames"], RATE)
        self.assertIn("stereo", report)
        self.assertEqual(len(report["perChannel"]), 2)


if __name__ == "__main__":
    unittest.main()
