#!/usr/bin/env python3
"""Sample identity and stage-duration diagnostics for ASR acceptance.

Phase-2 Task A. The acceptance runs have reported the same song with two
different durations (e.g. 221.496 s vs 244.9 s). Those numbers come from
different measurement stages and cannot be compared across rounds without
first proving both rounds used the same file. This tool settles both
questions locally:

  asr_sample_timeline.py timeline --input FILE [--ffmpeg PATH] [--json]
      Prints the four measurement stages side by side:
        containerSeconds   container metadata (RIFF header for WAV,
                           ffprobe format=duration otherwise)
        decodedSeconds     full FFmpeg decode (`-f null -`), the number a
                           decoder-driven pipeline sees
        wavHeaderSeconds   WAV frame count / sample rate (WAV inputs only)
      plus a `stages` glossary so a report can say which stage a number
      came from.

  asr_sample_timeline.py timeline --compare A B [--ffmpeg PATH] [--json]
      Compares two files (e.g. the sample of each acceptance round).
      Emits BOTH files' stage durations and three booleans —
      `sameBytes`, `sameDecodedPrefix` (identical decoded PCM prefix),
      `identity: confirmed | not-confirmed`. File digests are computed in
      memory for the comparison and are NEVER printed or stored: a
      reversible file fingerprint must not reach any report.

All commands print one JSON object on stdout. Exit code 0 means the
diagnostics ran; an `identity` of `not-confirmed` is data, not an error.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

STAGES_GLOSSARY = {
    "containerSeconds": "container metadata duration (RIFF header or "
    "ffprobe format=duration)",
    "decodedSeconds": "full FFmpeg decode of every audio frame (-f null -)",
    "wavHeaderSeconds": "WAV frames / sample rate (WAV inputs only)",
    "lyricsReachSeconds": "last recognised lyric row's end time (GUI report; "
    "a text measurement, not an audio duration)",
}


def find_ffmpeg(explicit=None):
    if explicit:
        return explicit if os.path.exists(explicit) else shutil.which(explicit)
    found = shutil.which("ffmpeg")
    if found:
        return found
    try:
        import imageio_ffmpeg  # type: ignore

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return None


def find_ffprobe(explicit=None):
    candidate = explicit if explicit and os.path.exists(explicit) else shutil.which("ffprobe")
    return candidate


def wav_header_seconds(path):
    try:
        with wave.open(path, "rb") as handle:
            rate = handle.getframerate()
            if rate <= 0:
                return None
            return round(handle.getnframes() / float(rate), 3)
    except Exception:
        return None


def container_seconds(path, ffprobe):
    header = wav_header_seconds(path)
    if header is not None:
        return header
    if not ffprobe:
        return None
    try:
        completed = subprocess.run(
            [
                ffprobe,
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "default=noprint_wrappers=1:nokey=1",
                path,
            ],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if completed.returncode != 0:
            return None
        return round(float(completed.stdout.strip()), 3)
    except Exception:
        return None


def decoded_seconds(path, ffmpeg):
    if not ffmpeg:
        return None
    try:
        completed = subprocess.run(
            [ffmpeg, "-hide_banner", "-nostdin", "-i", path, "-f", "null", "-"],
            capture_output=True,
            text=True,
            timeout=1800,
        )
        if completed.returncode != 0:
            return None
        matches = re.findall(r"time=(\d+):(\d+):(\d+(?:\.\d+)?)", completed.stderr)
        if not matches:
            return None
        hours, minutes, seconds = matches[-1]
        return round(int(hours) * 3600 + int(minutes) * 60 + float(seconds), 3)
    except Exception:
        return None


def stage_report(path, ffmpeg, ffprobe):
    return {
        "containerSeconds": container_seconds(path, ffprobe),
        "decodedSeconds": decoded_seconds(path, ffmpeg),
        "wavHeaderSeconds": wav_header_seconds(path),
    }


def decoded_prefix_digest(path, ffmpeg, seconds=10):
    """sha256 of the decoded mono 16 kHz PCM prefix, computed in memory.

    Used only for equality checks inside one `--compare` invocation; the
    digest is never returned."""
    if not ffmpeg:
        return None
    with tempfile.TemporaryDirectory(prefix="lyric_forge_timeline_") as work:
        out = os.path.join(work, "prefix.wav")
        completed = subprocess.run(
            [
                ffmpeg,
                "-hide_banner",
                "-nostdin",
                "-y",
                "-i",
                path,
                "-t",
                str(seconds),
                "-ar",
                "16000",
                "-ac",
                "1",
                "-c:a",
                "pcm_s16le",
                out,
            ],
            capture_output=True,
            timeout=600,
        )
        if completed.returncode != 0 or not os.path.exists(out):
            return None
        with open(out, "rb") as handle:
            return hashlib.sha256(handle.read()).digest()


def file_digest(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.digest()


def command_timeline(args):
    ffmpeg = find_ffmpeg(args.ffmpeg)
    ffprobe = find_ffprobe()
    if args.compare:
        a, b = args.compare
        for path in (a, b):
            if not os.path.exists(path):
                return {"ok": False, "error": f"missing file: {path}"}
        same_bytes = os.path.getsize(a) == os.path.getsize(b) and file_digest(a) == file_digest(b)
        prefix_a = decoded_prefix_digest(a, ffmpeg)
        prefix_b = decoded_prefix_digest(b, ffmpeg)
        same_prefix = (
            prefix_a is not None and prefix_a == prefix_b
            if (prefix_a is not None or prefix_b is not None)
            else None
        )
        confirmed = bool(same_bytes) or bool(same_prefix)
        return {
            "ok": True,
            "identity": "confirmed" if confirmed else "not-confirmed",
            "sameBytes": same_bytes,
            "sameDecodedPrefix": same_prefix,
            "fileA": stage_report(a, ffmpeg, ffprobe),
            "fileB": stage_report(b, ffmpeg, ffprobe),
            "stages": STAGES_GLOSSARY,
            "note": "file hashes are computed in memory and never emitted; "
            "identity is reported as booleans only",
        }
    if not os.path.exists(args.input):
        return {"ok": False, "error": f"missing file: {args.input}"}
    report = stage_report(args.input, ffmpeg, ffprobe)
    return {
        "ok": True,
        **report,
        "stages": STAGES_GLOSSARY,
        "ffmpeg": os.path.basename(ffmpeg) if ffmpeg else None,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["timeline"], nargs="?", default="timeline")
    parser.add_argument("--input", default=None)
    parser.add_argument("--compare", nargs=2, metavar=("A", "B"), default=None)
    parser.add_argument("--ffmpeg", default=None)
    parser.add_argument("--json", action="store_true", help="accepted for driver symmetry")
    args = parser.parse_args(argv)
    if not args.input and not args.compare:
        parser.error("give --input FILE or --compare A B")
    try:
        result = command_timeline(args)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"ok": False, "error": str(error)}))
        return 1
    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 0 if result.get("ok", True) else 1


if __name__ == "__main__":
    raise SystemExit(main())
