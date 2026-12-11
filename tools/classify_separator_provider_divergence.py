#!/usr/bin/env python3
"""Classify CPU-vs-DirectML separator divergence into the H1/H2/H3 hypotheses.

Reads the evidence file written by scripts/compare_separator_providers.ps1
(schema separation-provider-comparison/v1) and scores how strongly the
numerical divergence matches each documented hypothesis:

  H1  DirectML EP internal numeric divergence (fp16-intermediate class):
      a single, segment-uniform magnitude corruption of the merged output.
  H2  ORT-DML preallocated-output-buffer / DisableMemPattern class:
      corruption structured by buffer reuse - alternation across segments,
      "first segment fine, later segments corrupt", or a corrupt minority.
  H3  dual-output binding / layout transform class: one branch (spec or
      time) diverges while the other stays close to CPU.

The tool scores hypotheses; it never names a root cause. Root causes stay
"not established" until a hypothesis is confirmed on the failing hardware.
Nothing about audio content, file names or fingerprints is read or printed.
Exit codes: 0 = classification produced (any verdict), 2 = unusable input.
"""

from __future__ import annotations

import argparse
import json
import math
import sys

SCHEMA = "separation-provider-comparison/v1"

EPS = 1e-12
UNIFORM_MAD_MAX = 0.5          # log10 units; ~3.2x spread counts as uniform
GLOBAL_SHIFT_MIN = 2.0        # log10 units; 100x magnitude shift
STRUCTURED_MAD_MIN = 0.5
BRANCH_DRIFT_MIN = 0.7        # log10 units; ~5x branch-ratio drift
BRANCH_ASYMMETRY_MIN = 1.0    # one branch corrupt, the other close
BRANCH_CLOSE_MAX = 0.3


def _median(values):
    if not values:
        return 0.0
    ordered = sorted(values)
    mid = len(ordered) // 2
    if len(ordered) % 2:
        return ordered[mid]
    return (ordered[mid - 1] + ordered[mid]) / 2.0


def _log_ratio(a, b):
    return math.log10(max(a, EPS)) - math.log10(max(b, EPS))


def _segments(row):
    profiles = row.get("segmentProfiles")
    return profiles if isinstance(profiles, list) else []


def _series(segments, key):
    out = []
    for segment in segments:
        value = segment.get(key)
        if isinstance(value, (int, float)) and math.isfinite(value):
            out.append(float(value))
    return out


def _field_ok(segments, key, minimum=2):
    return len(_series(segments, key)) >= minimum


def _alternation_score(deviations):
    """Fraction of consecutive deviation pairs that flip sign."""
    if len(deviations) < 3:
        return 0.0
    flips = 0
    for a, b in zip(deviations, deviations[1:]):
        if a * b < 0 and abs(a) > 0.3 and abs(b) > 0.3:
            flips += 1
    return flips / (len(deviations) - 1)


def _prefix_score(ratios):
    """1.0 when the first segment is close and the rest are far (or vice
    versa), the classic buffer-reuse shape."""
    if len(ratios) < 3:
        return 0.0
    head = abs(ratios[0])
    tail = ratios[1:]
    tail_far = sum(1 for v in tail if abs(v) >= GLOBAL_SHIFT_MIN)
    tail_near = sum(1 for v in tail if abs(v) <= BRANCH_CLOSE_MAX)
    if head <= BRANCH_CLOSE_MAX and tail_far >= 0.7 * len(tail):
        return 1.0
    if head >= GLOBAL_SHIFT_MIN and tail_near >= 0.7 * len(tail):
        return 1.0
    return 0.0


def _minority_score(ratios):
    """1.0 when a small minority of segments is corrupt and the rest close."""
    if len(ratios) < 3:
        return 0.0
    far = sum(1 for v in ratios if abs(v) >= GLOBAL_SHIFT_MIN)
    near = sum(1 for v in ratios if abs(v) <= BRANCH_CLOSE_MAX)
    if far and far <= max(1, int(0.3 * len(ratios))) and near >= 0.6 * len(ratios):
        return 1.0
    return 0.0


def _hypothesis(status, score, reason):
    return {
        "status": status,
        "score": round(score, 3),
        "reason": reason,
    }


def _classify_profiles(cpu_segments, dml_segments):
    n = min(len(cpu_segments), len(dml_segments))
    cpu_segments = cpu_segments[:n]
    dml_segments = dml_segments[:n]

    out_ratios = [
        _log_ratio(d.get("outRms"), c.get("outRms"))
        for c, d in zip(cpu_segments, dml_segments)
        if isinstance(c.get("outRms"), (int, float))
        and isinstance(d.get("outRms"), (int, float))
    ]
    verdicts = {"H1": None, "H2": None, "H3": None}

    if len(out_ratios) < 2:
        reason = "fewer than two comparable per-segment output RMS pairs"
        return {
            name: _hypothesis("insufficient_evidence", 0.0, reason)
            for name in verdicts
        }

    med = _median(out_ratios)
    deviations = [v - med for v in out_ratios]
    mad = _median([abs(v) for v in deviations])
    max_dev = max(abs(v) for v in deviations)

    # --- H1: one uniform magnitude shift across all segments -------------
    # Uniformity needs every segment near the shift; a single far outlier is
    # structure (H2), not uniformity, so max deviation decides here.
    if abs(med) >= GLOBAL_SHIFT_MIN and max_dev <= UNIFORM_MAD_MAX:
        verdicts["H1"] = _hypothesis(
            "supported",
            min(1.0, abs(med) / GLOBAL_SHIFT_MIN),
            f"segment-uniform magnitude shift 1e{med:+.2f} "
            f"(max deviation {max_dev:.2f})",
        )
    elif abs(med) >= GLOBAL_SHIFT_MIN:
        verdicts["H1"] = _hypothesis(
            "not_supported",
            0.25,
            f"global shift 1e{med:+.2f} but segments diverge from it "
            f"(max deviation {max_dev:.2f})",
        )
    else:
        verdicts["H1"] = _hypothesis(
            "not_supported",
            0.0,
            f"no global magnitude shift (median 1e{med:+.2f})",
        )

    # --- H2: structure keyed to segment index / buffer reuse -------------
    alt = _alternation_score(deviations)
    prefix = _prefix_score(out_ratios)
    minority = _minority_score(out_ratios)
    pattern = max(alt, prefix, minority)
    if max_dev >= STRUCTURED_MAD_MIN and pattern >= 0.7:
        verdicts["H2"] = _hypothesis(
            "supported",
            pattern,
            f"segment-structured divergence (max deviation {max_dev:.2f}, "
            f"alternation {alt:.2f}, prefix {prefix:.2f}, minority {minority:.2f})",
        )
    elif max_dev >= STRUCTURED_MAD_MIN:
        verdicts["H2"] = _hypothesis(
            "insufficient_evidence",
            0.4,
            f"divergence varies by segment (max deviation {max_dev:.2f}, "
            f"mad {mad:.2f}) but no clean buffer-reuse pattern",
        )
    else:
        verdicts["H2"] = _hypothesis(
            "not_supported", 0.0, f"segment spread is small (mad {mad:.2f})"
        )

    # --- H3: one branch diverges, the other stays close ------------------
    have_branches = (
        _field_ok(cpu_segments, "freqRms")
        and _field_ok(cpu_segments, "timeRms")
        and _field_ok(dml_segments, "freqRms")
        and _field_ok(dml_segments, "timeRms")
    )
    if not have_branches:
        verdicts["H3"] = _hypothesis(
            "insufficient_evidence",
            0.0,
            "per-branch (freq/time) profiles missing; rebuild the separator "
            "with LF_SEG diagnostics",
        )
    else:
        freq_ratios = []
        time_ratios = []
        branch_drift = []
        for c, d in zip(cpu_segments, dml_segments):
            if not all(
                isinstance(v.get(k), (int, float))
                for v in (c, d)
                for k in ("freqRms", "timeRms")
            ):
                continue
            fq = _log_ratio(d.get("freqRms"), c.get("freqRms"))
            tw = _log_ratio(d.get("timeRms"), c.get("timeRms"))
            freq_ratios.append(fq)
            time_ratios.append(tw)
            cpu_branch = _log_ratio(c.get("freqRms"), c.get("timeRms"))
            dml_branch = _log_ratio(d.get("freqRms"), d.get("timeRms"))
            branch_drift.append(abs(dml_branch - cpu_branch))
        med_freq = _median([abs(v) for v in freq_ratios])
        med_time = _median([abs(v) for v in time_ratios])
        med_drift = _median(branch_drift)
        asymmetric = (med_freq >= BRANCH_ASYMMETRY_MIN and med_time <= BRANCH_CLOSE_MAX) or (
            med_time >= BRANCH_ASYMMETRY_MIN and med_freq <= BRANCH_CLOSE_MAX
        )
        if asymmetric or med_drift >= BRANCH_DRIFT_MIN:
            verdicts["H3"] = _hypothesis(
                "supported",
                min(1.0, max(med_drift / BRANCH_DRIFT_MIN, 0.5)),
                f"branch divergence: freq 1e{med_freq:+.2f}, time 1e{med_time:+.2f}, "
                f"branch-ratio drift 1e{med_drift:+.2f}",
            )
        else:
            verdicts["H3"] = _hypothesis(
                "not_supported",
                0.0,
                f"branches stay proportionally close (drift 1e{med_drift:+.2f})",
            )

    return verdicts


def _global_hints(cpu_row, dml_row):
    hints = []
    cpu_stats = cpu_row.get("stats") or {}
    dml_stats = dml_row.get("stats") or {}
    cpu_v = cpu_stats.get("vocals_rms")
    dml_v = dml_stats.get("vocals_rms")
    if isinstance(cpu_v, (int, float)) and isinstance(dml_v, (int, float)) and cpu_v > 0:
        ratio = dml_v / cpu_v
        if ratio >= 100 or ratio <= 0.01:
            hints.append(
                f"global vocals_rms ratio dml/cpu is {ratio:.3g}: a magnitude "
                "corruption is present (per-segment profiles needed to tell "
                "H1 uniform from H2 structured)"
            )
    if dml_row.get("vocalsRmsAboveFullScale"):
        hints.append("DML vocals_rms exceeds full scale (non-physical output)")
    return hints


def classify(report):
    rows = report.get("rows") if isinstance(report, dict) else None
    if not isinstance(rows, dict):
        return {
            "status": "FAIL",
            "reason": "comparison report has no rows object",
            "rootCause": "not established",
        }

    cpu_row = rows.get("cpuRun") or {}
    dml_row = rows.get("dmlRun") or {}
    cpu_ok = cpu_row.get("status") == "PASS"
    dml_ok = dml_row.get("status") == "PASS"
    if not (cpu_ok and dml_ok):
        missing = []
        if not cpu_ok:
            missing.append("cpuRun")
        if not dml_ok:
            missing.append("dmlRun")
        return {
            "status": "NOT_RUN",
            "reason": "provider run missing or failed: " + ", ".join(missing),
            "rootCause": "not established",
        }

    cpu_segments = _segments(cpu_row)
    dml_segments = _segments(dml_row)
    if len(cpu_segments) < 2 or len(dml_segments) < 2:
        return {
            "status": "NOT_AVAILABLE",
            "reason": "both runs completed but per-segment LF_SEG profiles "
            "are missing (separator build without diagnostics)",
            "hints": _global_hints(cpu_row, dml_row),
            "rootCause": "not established",
        }

    hypotheses = _classify_profiles(cpu_segments, dml_segments)
    supported = [name for name, v in hypotheses.items() if v["status"] == "supported"]
    if len(supported) == 1:
        dominant = supported[0]
    elif supported:
        dominant = "ambiguous(" + "|".join(sorted(supported)) + ")"
    else:
        dominant = "none-supported"

    return {
        "status": "PASS",
        "dominantHypothesis": dominant,
        "hypotheses": hypotheses,
        "segmentPairs": min(len(cpu_segments), len(dml_segments)),
        "rootCause": "not established",
        "note": "hypothesis scores only; confirm on the failing hardware "
        "before naming a root cause",
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--comparison", required=True, help="path to "
                        "separation_provider_comparison.json")
    parser.add_argument("--pretty", action="store_true")
    args = parser.parse_args(argv)

    try:
        with open(args.comparison, encoding="utf-8") as handle:
            report = json.load(handle)
    except (OSError, ValueError) as error:
        print(json.dumps({
            "status": "FAIL",
            "reason": f"cannot read comparison report: {error}",
            "rootCause": "not established",
        }))
        return 2

    result = classify(report)
    indent = 2 if args.pretty else None
    print(json.dumps(result, indent=indent, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
