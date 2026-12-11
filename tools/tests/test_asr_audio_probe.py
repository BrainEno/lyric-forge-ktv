#!/usr/bin/env python3
"""Regression tests for tools/asr_audio_probe.py.

Level-2 audio processing checks on generated synthetic fixtures: phase-
cancelled stereo, mono, silent stems, copies of the mix, and (when FFmpeg is
available) the production downmix variants. Run with:

  python3 tools/tests/test_asr_audio_probe.py

Pure stdlib; exits non-zero on the first failed check.
"""

from __future__ import annotations

import json
import math
import os
import struct
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import asr_audio_probe as probe  # noqa: E402


def write_stereo_wav(path, frames, sample_rate=44100):
    """frames: iterable of (left, right) floats in [-1, 1]."""
    with open(path, "wb") as handle:
        data = b"".join(
            struct.pack(
                "<hh",
                int(max(-1.0, min(1.0, l)) * 32767),
                int(max(-1.0, min(1.0, r)) * 32767),
            )
            for l, r in frames
        )
        handle.write(b"RIFF")
        handle.write(struct.pack("<I", 36 + len(data)))
        handle.write(b"WAVEfmt ")
        handle.write(struct.pack("<IHHIIHH", 16, 1, 2, sample_rate, sample_rate * 4, 4, 16))
        handle.write(b"data")
        handle.write(struct.pack("<I", len(data)))
        handle.write(data)


def write_mono_wav(path, samples, sample_rate=44100):
    """samples: iterable of floats in [-1, 1], one channel."""
    with open(path, "wb") as handle:
        data = b"".join(
            struct.pack("<h", int(max(-1.0, min(1.0, s)) * 32767)) for s in samples
        )
        handle.write(b"RIFF")
        handle.write(struct.pack("<I", 36 + len(data)))
        handle.write(b"WAVEfmt ")
        handle.write(struct.pack("<IHHIIHH", 16, 1, 1, sample_rate, sample_rate * 2, 2, 16))
        handle.write(b"data")
        handle.write(struct.pack("<I", len(data)))
        handle.write(data)


def tone(freq, amplitude, seconds, sample_rate=44100, phase=0.0):
    count = int(seconds * sample_rate)
    return [
        amplitude * math.sin(2 * math.pi * freq * i / sample_rate + phase)
        for i in range(count)
    ]


class AnalyzeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def path(self, name):
        return os.path.join(self.tmp.name, name)

    def test_anti_phase_stereo_cancels_in_mid_but_not_in_energy(self):
        vocal = tone(220, 0.5, 1.0)
        path = self.path("anti.wav")
        write_stereo_wav(path, ((v, -v) for v in vocal))
        stats = probe.measure(probe.read_wav(path))
        self.assertLess(stats["midRms"], 0.01)
        self.assertGreater(stats["energyRms"], 0.3)
        self.assertLess(stats["correlation"], -0.99)
        mode, reason = probe.decide_downmix(stats)
        self.assertIn(mode, ("left", "right"))
        self.assertEqual(reason, "phase_cancellation")

    def test_centred_stereo_keeps_average(self):
        vocal = tone(220, 0.5, 1.0)
        side = tone(80, 0.3, 1.0)
        path = self.path("centred.wav")
        write_stereo_wav(path, ((v + s, v - s) for v, s in zip(vocal, side)))
        stats = probe.measure(probe.read_wav(path))
        self.assertGreater(stats["correlation"], 0.3)
        self.assertEqual(probe.decide_downmix(stats)[0], "average")

    def test_mono_reads_as_correlated(self):
        path = self.path("mono.wav")
        write_mono_wav(path, tone(220, 0.5, 0.5))
        stats = probe.measure(probe.read_wav(path))
        self.assertEqual(stats["channels"], 1)
        self.assertEqual(stats["correlation"], 1.0)
        self.assertAlmostEqual(stats["midRms"], stats["energyRms"], places=6)

    def test_silence_and_clipping_ratios(self):
        path = self.path("quiet.wav")
        write_mono_wav(path, [0.0] * 44100 + [1.0] * 100)
        stats = probe.measure(probe.read_wav(path))
        self.assertGreater(stats["silenceRatio"], 0.9)
        self.assertGreater(stats["clippingRatio"], 0.0)
        self.assertEqual(probe.decide_downmix(stats)[0], "average")


class StemContractTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.mix_path = os.path.join(self.tmp.name, "input.wav")
        self.stem_dir = os.path.join(self.tmp.name, "stems")
        os.makedirs(self.stem_dir)
        write_stereo_wav(self.mix_path, zip(tone(220, 0.5, 1.0), tone(220, 0.5, 1.0)))

    def run_check(self):
        args = type(
            "Args", (), {"input": self.mix_path, "stem_dir": self.stem_dir, "log": None}
        )()
        return probe.command_check_stems(args)

    def run_check_cli(self):
        script = os.path.abspath(
            os.path.join(os.path.dirname(__file__), "..", "asr_audio_probe.py")
        )
        return subprocess.run(
            [sys.executable, script, "check-stems", self.mix_path, self.stem_dir],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_check_stems_cli_exit_code_tracks_contract(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip(tone(220, 0.2, 1.0), tone(220, 0.2, 1.0)),
        )
        write_stereo_wav(
            os.path.join(self.stem_dir, "accompaniment.wav"),
            zip(tone(220, 0.3, 1.0), tone(220, 0.3, 1.0)),
        )
        passed = self.run_check_cli()
        self.assertEqual(passed.returncode, 0, passed.stdout + passed.stderr)
        self.assertTrue(json.loads(passed.stdout)["ok"])

        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip([0.0] * 44100, [0.0] * 44100),
        )
        failed = self.run_check_cli()
        self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
        self.assertFalse(json.loads(failed.stdout)["ok"])

    def test_good_stem_passes(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip(tone(220, 0.2, 1.0), tone(220, 0.2, 1.0)),
        )
        write_stereo_wav(
            os.path.join(self.stem_dir, "accompaniment.wav"),
            zip(tone(220, 0.3, 1.0), tone(220, 0.3, 1.0)),
        )
        report = self.run_check()
        self.assertTrue(report["ok"], report["failures"])

    def test_silent_stem_fails(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip([0.0] * 44100, [0.0] * 44100),
        )
        report = self.run_check()
        self.assertFalse(report["ok"])
        self.assertTrue(any("silent" in f for f in report["failures"]))

    def test_truncated_stem_fails(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip(tone(220, 0.2, 0.5), tone(220, 0.2, 0.5)),
        )
        report = self.run_check()
        self.assertFalse(report["ok"])
        self.assertTrue(any("duration" in f for f in report["failures"]))

    def test_amplified_stem_fails(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip(tone(220, 1.0, 1.0), tone(220, 1.0, 1.0)),
        )
        report = self.run_check()
        self.assertFalse(report["ok"])
        self.assertTrue(any("gain" in f for f in report["failures"]))

    def test_copy_of_mix_fails(self):
        write_stereo_wav(
            os.path.join(self.stem_dir, "vocals.wav"),
            zip(tone(220, 0.5, 1.0), tone(220, 0.5, 1.0)),
        )
        write_stereo_wav(
            os.path.join(self.stem_dir, "accompaniment.wav"),
            zip([0.0] * 44100, [0.0] * 44100),
        )
        report = self.run_check()
        self.assertFalse(report["ok"])
        self.assertTrue(any("copy" in f for f in report["failures"]))


class FfmpegCompareTests(unittest.TestCase):
    """Production argument behaviour with a real FFmpeg, when one exists."""

    def setUp(self):
        self.ffmpeg = probe.find_ffmpeg()
        if self.ffmpeg is None:
            self.skipTest("SKIPPED: ffmpeg unavailable")
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_production_average_cancels_anti_phase(self):
        vocal = tone(220, 0.5, 1.0)
        path = os.path.join(self.tmp.name, "anti.wav")
        write_stereo_wav(path, ((v, -v) for v in vocal))
        args = type("Args", (), {"audio": path, "ffmpeg": self.ffmpeg})()
        report = probe.command_compare(args)
        self.assertEqual(report["method"], "ffmpeg-decode")
        self.assertEqual(report["decision"]["mode"], "left")
        # The evidence behind the policy: production `-ac 1` yields silence
        # on anti-phase input while a channel pick keeps the signal.
        self.assertLess(report["variants"]["average"]["rms"], 0.001)
        self.assertGreater(report["variants"]["left"]["rms"], 0.2)

    def test_production_average_keeps_centred_vocal(self):
        vocal = tone(220, 0.5, 1.0)
        side = tone(80, 0.3, 1.0)
        path = os.path.join(self.tmp.name, "centred.wav")
        write_stereo_wav(path, ((v + s, v - s) for v, s in zip(vocal, side)))
        args = type("Args", (), {"audio": path, "ffmpeg": self.ffmpeg})()
        report = probe.command_compare(args)
        self.assertEqual(report["decision"]["mode"], "average")
        self.assertGreater(report["variants"]["average"]["rms"], 0.2)


class CerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def write(self, name, text):
        path = os.path.join(self.tmp.name, name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)
        return path

    def args(self, recognized, reference):
        return type(
            "Args", (), {"recognized": recognized, "reference": reference}
        )()

    def test_identical_text_is_zero(self):
        recognized = self.write("hyp.txt", "hello world\n")
        reference = self.write("ref.txt", "Hello, World!\n")
        result = probe.command_cer(self.args(recognized, reference))
        self.assertTrue(result["ok"])
        self.assertEqual(result["cer"], 0.0)
        self.assertEqual(result["wer"], 0.0)

    def test_one_substitution_scores_character_error(self):
        recognized = self.write("hyp.txt", "abcd")
        reference = self.write("ref.txt", "abcx")
        result = probe.command_cer(self.args(recognized, reference))
        self.assertEqual(result["charEditDistance"], 1)
        self.assertAlmostEqual(result["cer"], 0.25, places=3)

    def test_cjk_reference_counts_characters(self):
        recognized = self.write("hyp.txt", "歌词测试")
        reference = self.write("ref.txt", "歌词测")
        result = probe.command_cer(self.args(recognized, reference))
        self.assertEqual(result["refChars"], 3)
        self.assertEqual(result["hypChars"], 4)
        self.assertAlmostEqual(result["cer"], 1 / 3, places=3)

    def test_empty_reference_is_not_available_not_zero(self):
        recognized = self.write("hyp.txt", "any output")
        reference = self.write("ref.txt", "  \n!!。，  \n")
        result = probe.command_cer(self.args(recognized, reference))
        self.assertFalse(result["ok"])
        self.assertEqual(result["status"], "NOT_AVAILABLE")
        self.assertIsNone(result["cer"])
        self.assertIsNone(result["wer"])

    def test_empty_recognized_is_full_error_not_crash(self):
        recognized = self.write("hyp.txt", "")
        reference = self.write("ref.txt", "abc")
        result = probe.command_cer(self.args(recognized, reference))
        self.assertTrue(result["ok"])
        self.assertEqual(result["status"], "computed")
        self.assertEqual(result["cer"], 1.0)

    def test_cli_prints_numbers_never_text(self):
        recognized = self.write("hyp.txt", "secret lyric line")
        reference = self.write("ref.txt", "secret lyric line")
        script = os.path.abspath(
            os.path.join(os.path.dirname(__file__), "..", "asr_audio_probe.py")
        )
        completed = subprocess.run(
            [sys.executable, script, "cer", "--recognized", recognized, "--reference", reference],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
        payload = json.loads(completed.stdout)
        self.assertEqual(payload["cer"], 0.0)
        self.assertNotIn("secret", completed.stdout)

    def test_check_stems_error_path_still_exits_non_zero(self):
        mix = os.path.join(self.tmp.name, "input.wav")
        stem_dir = os.path.join(self.tmp.name, "stems")
        os.makedirs(stem_dir)
        write_stereo_wav(mix, zip(tone(220, 0.5, 1.0), tone(220, 0.5, 1.0)))
        # A stem that is not a readable WAV must reject, not crash silently.
        with open(os.path.join(stem_dir, "vocals.wav"), "wb") as handle:
            handle.write(b"not a wav")
        script = os.path.abspath(
            os.path.join(os.path.dirname(__file__), "..", "asr_audio_probe.py")
        )
        completed = subprocess.run(
            [sys.executable, script, "check-stems", mix, stem_dir],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(completed.returncode, 1, completed.stdout + completed.stderr)
        self.assertFalse(json.loads(completed.stdout)["ok"])


class SelfTestTests(unittest.TestCase):
    def test_tool_self_test_passes(self):
        report = probe.command_self_test(None)
        self.assertTrue(report["ok"], report["failed"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
