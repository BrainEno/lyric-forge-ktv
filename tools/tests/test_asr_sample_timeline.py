#!/usr/bin/env python3
"""Regression tests for tools/asr_sample_timeline.py (phase-2 Task A).

Synthetic fixtures only. Run with:

  python3 tools/tests/test_asr_sample_timeline.py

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
import wave

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import asr_sample_timeline as timeline  # noqa: E402


def write_wav(path, frames, sample_rate=16000):
    with wave.open(path, "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(sample_rate)
        handle.writeframes(b"".join(struct.pack("<h", max(-32768, min(32767, int(f * 32767)))) for f in frames))


def tone(freq, seconds, sample_rate=16000):
    return [
        0.5 * math.sin(2 * math.pi * freq * i / sample_rate)
        for i in range(int(seconds * sample_rate))
    ]


class StageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_wav_stages_agree(self):
        path = os.path.join(self.tmp.name, "two_seconds.wav")
        write_wav(path, tone(220, 2.0))
        report = timeline.stage_report(path, ffmpeg=None, ffprobe=None)
        self.assertAlmostEqual(report["containerSeconds"], 2.0, places=2)
        self.assertAlmostEqual(report["wavHeaderSeconds"], 2.0, places=2)
        self.assertIsNone(report["decodedSeconds"], "no ffmpeg means no decode stage")

    def test_duration_math_is_frames_over_rate(self):
        path = os.path.join(self.tmp.name, "odd.wav")
        write_wav(path, tone(110, 1.234, sample_rate=22050), sample_rate=22050)
        header = timeline.wav_header_seconds(path)
        self.assertAlmostEqual(header, 1.234, places=2)


class CompareTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def run_cli(self, *argv):
        script = os.path.abspath(
            os.path.join(os.path.dirname(__file__), "..", "asr_sample_timeline.py")
        )
        return subprocess.run(
            [sys.executable, script, *argv],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_same_file_is_identity_confirmed_without_digests(self):
        path = os.path.join(self.tmp.name, "sample.wav")
        write_wav(path, tone(220, 1.0))
        result = self.run_cli("timeline", "--compare", path, path)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        payload = json.loads(result.stdout)
        self.assertEqual(payload["identity"], "confirmed")
        self.assertTrue(payload["sameBytes"])
        # The reversible fingerprint must never appear in the output.
        self.assertNotIn("digest", result.stdout)
        self.assertNotIn("sha256", result.stdout.lower())

    def test_different_files_are_not_confirmed(self):
        a = os.path.join(self.tmp.name, "a.wav")
        b = os.path.join(self.tmp.name, "b.wav")
        write_wav(a, tone(220, 1.0))
        write_wav(b, tone(330, 1.0))
        result = self.run_cli("timeline", "--compare", a, b)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        payload = json.loads(result.stdout)
        self.assertEqual(payload["identity"], "not-confirmed")
        self.assertFalse(payload["sameBytes"])
        self.assertIn("fileA", payload)
        self.assertIn("fileB", payload)
        self.assertIn("containerSeconds", payload["fileA"])

    def test_missing_file_fails_loudly(self):
        result = self.run_cli(
            "timeline", "--compare", os.path.join(self.tmp.name, "gone.wav"),
            os.path.join(self.tmp.name, "gone2.wav"),
        )
        self.assertEqual(result.returncode, 1)
        self.assertFalse(json.loads(result.stdout)["ok"])

    def test_single_input_reports_stage_glossary(self):
        path = os.path.join(self.tmp.name, "one.wav")
        write_wav(path, tone(220, 0.5))
        result = self.run_cli("timeline", "--input", path)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        payload = json.loads(result.stdout)
        self.assertIn("stages", payload)
        self.assertIn("lyricsReachSeconds", payload["stages"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
