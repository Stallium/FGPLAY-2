#!/usr/bin/env python3
"""Summarises the frame-pacing.csv traces the iOS engine writes on exit when
RPGMR_FRAME_TRACE_LIMIT is set: speed, hitches and how even the motion is.

Usage: Scripts/dev/analyze-frame-trace.py <frame-pacing.csv>... [--json] [--tail SECONDS]

--tail keeps only the last seconds of each speed, which leaves out titles and
loading when the run ends on the scene to compare.

`judder` is the spread of game ticks shown per screen refresh, divided by its
mean: 0 is perfectly even motion; a 40 FPS game on a 60 Hz screen that shows a
new frame on two refreshes out of three scores 0.71 at any speed.
"""
import argparse
import csv
import json
import math
import statistics
import sys


def quantile(values, q):
    values = sorted(values)
    return values[min(len(values) - 1, int(len(values) * q))] if values else float("nan")


def load(path):
    with open(path) as handle:
        rows = csv.DictReader(line for line in handle if not line.startswith("#"))
        return [{key: float(value) for key, value in row.items()} for row in rows]


def refresh_slots(rows):
    """Refresh each frame was handed over in, following the moving anchor."""
    slots, count, anchor = [], 0, None
    for row in rows:
        period = row.get("refresh_period_ms", -1) / 1000
        if period <= 0:
            slots.append(None)
            continue
        if anchor is not None:
            count += round((row["refresh_anchor_seconds"] - anchor) / period)
        anchor = row["refresh_anchor_seconds"]
        slots.append(count + math.floor((row["monotonic_seconds"] - anchor) / period))
    return slots


def judder(rows):
    rows = [row for row in rows if row.get("refresh_period_ms", -1) > 0]
    slots = refresh_slots(rows)
    if len(slots) < 60:
        return None
    shown = {}
    for slot, row in zip(slots, rows):
        shown[slot] = row["update_sequence"]
    steps, last = [], None
    for slot in range(slots[0], slots[-1] + 1):
        if slot in shown:
            steps.append(0 if last is None else shown[slot] - last)
            last = shown[slot]
        else:
            steps.append(0)
    steps = steps[1:]
    mean = statistics.mean(steps)
    return statistics.pstdev(steps) / mean if mean else None


def summarise(rows, tail=None):
    result = []
    segments = []
    for row in rows:
        key = (row["target_fps"], row["milliscale"])
        if not segments or segments[-1][0] != key:
            segments.append((key, []))
        segments[-1][1].append(row)
    for (fps, scale), segment in segments:
        segment = [row for row in segment if row["update_sequence"] > 0]
        if tail and segment:
            since = segment[-1]["monotonic_seconds"] - tail
            segment = [row for row in segment if row["monotonic_seconds"] >= since]
        if len(segment) < 120:
            continue
        times = [row["monotonic_seconds"] for row in segment]
        gaps = [(b - a) * 1000 for a, b in zip(times, times[1:])]
        elapsed = times[-1] - times[0]
        nominal = 1000 / fps
        ticks = segment[-1]["update_sequence"] - segment[0]["update_sequence"]
        value = judder(segment)
        periods = [r["refresh_period_ms"] for r in segment if r.get("refresh_period_ms", -1) > 0]
        result.append({
            "target_fps": fps, "speed": scale / 1000, "seconds": round(elapsed, 1),
            "frames_per_s": round(len(gaps) / elapsed, 1), "ticks_per_s": round(ticks / elapsed, 1),
            "speed_reached": round(ticks / elapsed / fps, 2),
            "gap_p50_ms": round(quantile(gaps, .5), 2), "gap_p95_ms": round(quantile(gaps, .95), 2),
            "gap_p99_ms": round(quantile(gaps, .99), 2), "gap_max_ms": round(max(gaps), 1),
            "hitches_per_min": round(sum(gap > nominal * 1.7 for gap in gaps) * 60 / elapsed, 1),
            "script_p50_ms": round(quantile([r["outside_update_ms"] for r in segment if r["outside_update_ms"] >= 0], .5), 2),
            "script_p95_ms": round(quantile([r["outside_update_ms"] for r in segment if r["outside_update_ms"] >= 0], .95), 2),
            "render_p50_ms": round(quantile([r["render_before_pacing_ms"] for r in segment if r["render_before_pacing_ms"] >= 0], .5), 2),
            "judder": None if value is None else round(value, 3),
            "refresh_hz": round(1000 / statistics.median(periods), 1) if periods else None,
        })
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("trace", nargs="+")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--tail", type=float, metavar="SECONDS")
    options = parser.parse_args()
    for path in options.trace:
        segments = summarise(load(path), options.tail)
        if options.json:
            print(json.dumps({"trace": path, "segments": segments}))
            continue
        print(path)
        for segment in segments:
            print("  " + "  ".join(f"{key}={value}" for key, value in segment.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
