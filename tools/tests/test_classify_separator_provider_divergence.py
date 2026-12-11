#!/usr/bin/env python3
"""Regression tests for tools/classify_separator_provider_divergence.py.

Each fixture is a synthetic separation-provider-comparison/v1 report shaped
like the real harness output, carrying per-segment LF_SEG profiles with the
signature of one hypothesis. Run with:

  python3 tools/tests/test_classify_separator_provider_divergence.py

Pure stdlib; exits non-zero on the first failed check.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import classify_separator_provider_divergence as clf  # noqa: E402


def profile(index, out_rms, freq_rms, time_rms):
    return {
        "index": index,
        "outRms": out_rms,
        "freqRms": freq_rms,
        "timeRms": time_rms,
        "peak": out_rms * 2,
        "nonFinite": 0,
    }


def run_row(segments, provider="cpu"):
    stats = {
        "mix_rms": 0.5,
        "vocals_rms": sum(s["outRms"] for s in segments) / max(1, len(segments)),
        "accompaniment_rms": 0.3,
        "seconds": 12.5,
    }
    return {
        "status": "PASS",
        "provider": provider,
        "exitCode": 0,
        "hasStats": True,
        "stats": stats,
        "segmentProfiles": segments,
    }


def report_with(cpu_segments, dml_segments, cpu_status="PASS", dml_status="PASS"):
    cpu_row = run_row(cpu_segments, "cpu") if cpu_segments is not None else {}
    dml_row = run_row(dml_segments, "dml") if dml_segments is not None else {}
    if cpu_status != "PASS":
        cpu_row = {"status": cpu_status, "provider": "cpu", "exitCode": 1}
    if dml_status != "PASS":
        dml_row = {"status": dml_status, "provider": "dml", "exitCode": 1}
    return {
        "schema": clf.SCHEMA,
        "rows": {
            "cpuRun": cpu_row,
            "dmlRun": dml_row,
        },
    }


def cpu_baseline():
    return [profile(i, 0.2 + 0.01 * i, 0.18 + 0.01 * i, 0.15 + 0.01 * i)
            for i in range(6)]


class ClassifyTests(unittest.TestCase):
    def test_uniform_magnitude_corruption_scores_h1(self):
        # 10,000x on every segment: the observed phase-2 magnitude class.
        dml = [profile(i, (0.2 + 0.01 * i) * 1e4, (0.18 + 0.01 * i) * 1e4,
                       (0.15 + 0.01 * i) * 1e4)
               for i in range(6)]
        result = clf.classify(report_with(cpu_baseline(), dml))
        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["dominantHypothesis"], "H1")
        self.assertEqual(result["hypotheses"]["H2"]["status"], "not_supported")
        self.assertEqual(result["hypotheses"]["H3"]["status"], "not_supported")
        self.assertEqual(result["rootCause"], "not established")

    def test_alternating_segments_score_h2(self):
        dml = []
        for i in range(6):
            factor = 500.0 if i % 2 else 1.0
            dml.append(profile(i, (0.2 + 0.01 * i) * factor,
                               (0.18 + 0.01 * i) * factor,
                               (0.15 + 0.01 * i) * factor))
        result = clf.classify(report_with(cpu_baseline(), dml))
        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["dominantHypothesis"], "H2")
        self.assertEqual(result["hypotheses"]["H1"]["status"], "not_supported")

    def test_first_segment_fine_then_corrupt_scores_h2(self):
        dml = []
        for i in range(6):
            factor = 1.0 if i == 0 else 800.0
            dml.append(profile(i, (0.2 + 0.01 * i) * factor,
                               (0.18 + 0.01 * i) * factor,
                               (0.15 + 0.01 * i) * factor))
        result = clf.classify(report_with(cpu_baseline(), dml))
        self.assertEqual(result["dominantHypothesis"], "H2")

    def test_one_branch_corrupt_scores_h3(self):
        # Time branch close to CPU, frequency branch blown up: binding or
        # layout divergence on a single dual-output branch.
        dml = [
            profile(i, 0.3 + 0.01 * i,
                    (0.18 + 0.01 * i) * 2000.0,
                    0.15 + 0.01 * i)
            for i in range(6)
        ]
        result = clf.classify(report_with(cpu_baseline(), dml))
        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["dominantHypothesis"], "H3")
        self.assertEqual(result["hypotheses"]["H3"]["status"], "supported")

    def test_agreeing_outputs_support_nothing(self):
        result = clf.classify(report_with(cpu_baseline(), cpu_baseline()))
        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["dominantHypothesis"], "none-supported")
        for name in ("H1", "H2", "H3"):
            self.assertEqual(result["hypotheses"][name]["status"], "not_supported")

    def test_missing_profiles_are_not_available_with_hints(self):
        dml = [profile(i, (0.2 + 0.01 * i) * 70000.0, 1.0, 1.0)
               for i in range(6)]
        report = report_with(cpu_baseline(), dml)
        for row in report["rows"].values():
            row.pop("segmentProfiles", None)
        result = clf.classify(report)
        self.assertEqual(result["status"], "NOT_AVAILABLE")
        self.assertTrue(result["hints"])
        self.assertEqual(result["rootCause"], "not established")

    def test_missing_provider_run_is_not_run(self):
        result = clf.classify(report_with(cpu_baseline(), None,
                                          dml_status="FAIL"))
        self.assertEqual(result["status"], "NOT_RUN")
        self.assertIn("dmlRun", result["reason"])

    def test_missing_rows_object_fails(self):
        result = clf.classify({"schema": clf.SCHEMA})
        self.assertEqual(result["status"], "FAIL")

    def test_cli_exit_zero_for_classification_and_two_for_bad_input(self):
        with tempfile.TemporaryDirectory() as work:
            good = os.path.join(work, "good.json")
            with open(good, "w", encoding="utf-8") as handle:
                json.dump(report_with(cpu_baseline(), cpu_baseline()), handle)
            done = subprocess.run(
                [sys.executable, os.path.join(os.path.dirname(__file__), "..",
                                              "classify_separator_provider_divergence.py"),
                 "--comparison", good],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(done.returncode, 0)
            self.assertEqual(json.loads(done.stdout)["status"], "PASS")

            bad = os.path.join(work, "missing.json")
            done = subprocess.run(
                [sys.executable, os.path.join(os.path.dirname(__file__), "..",
                                              "classify_separator_provider_divergence.py"),
                 "--comparison", bad],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(done.returncode, 2)
            self.assertEqual(json.loads(done.stdout)["status"], "FAIL")


if __name__ == "__main__":
    unittest.main(verbosity=2)
