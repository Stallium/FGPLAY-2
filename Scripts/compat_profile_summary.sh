#!/usr/bin/env bash
set -euo pipefail

DIAGNOSTICS_DIR="${1:-$HOME/Library/Application Support/RPGMakerRunner/Diagnostics}"

/usr/bin/python3 - "$DIAGNOSTICS_DIR" <<'PY'
import json
import re
import sys
from collections import Counter
from pathlib import Path

diagnostics_dir = Path(sys.argv[1]).expanduser()
games = {
    "Pokemon Anil": "987C702A-313C-4771-BD13-638CF31B35D3",
    "Pokemon Iberia": "12331747-D3AB-450A-882B-5A2E03C45834",
    "Pokemon Titan": "A6561B99-0CFE-4E66-ABBE-723A123E9F73",
    "Pokemon Opalo": "6D22C85B-3132-4BDD-A5E5-289C2DD74F89",
    "Pokemon Z": "580E7623-7994-41B1-9F2A-67411B3EAE8C",
}

float_fields = [
    "frame_gap_ms",
    "frame_gap_max_ms",
    "script_gap_ms",
    "update_ms",
    "render_ms",
    "swap_ms",
    "sleep_ms",
    "oversleep_ms",
    "max_script_gap_ms",
    "max_update_ms",
]

required_probe_sources = [
    "compat_frame_gap_probe",
    "compat_ruby_gc_probe",
    "compat_asset_io_probe",
    "compat_asset_io_top_probe",
    "compat_ruby_hotspot_probe",
    "compat_tileset_cache_probe",
    "compat_native_frame_probe",
]

frame_pacing_fields = [
    "targetFPS",
    "targetFrame",
    "effectiveFPS",
    "frames",
    "presentedFrames",
    "max",
    "workMax",
    "oversleepMax",
    "slow125",
    "slow150",
    "slow200",
    "hitch33",
    "hitch50",
    "hitch100",
]

def metric(message, name):
    match = re.search(rf"\b{re.escape(name)}\s*=\s*([-+]?[0-9]*\.?[0-9]+)", message)
    return float(match.group(1)) if match else None

def int_metric(message, name):
    value = metric(message, name)
    return int(value) if value is not None else 0

def text_metric(message, name):
    match = re.search(rf"\b{re.escape(name)}\s*=\s*([^\s]+)", message)
    return match.group(1) if match else None

def metric_snapshot(message, fields):
    values = {}
    for field in fields:
        value = metric(message, field)
        if value is not None:
            if value.is_integer():
                values[field] = int(value)
            else:
                values[field] = value
    return values

def load_entries(path):
    if not path.exists():
        return []
    entries = []
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                entries.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return entries

def latest_launch_entries(entries):
    latest = None
    for entry in reversed(entries):
        latest = entry.get("launchID")
        if latest:
            break
    if not latest:
        return entries[-200:]
    return [entry for entry in entries if entry.get("launchID") == latest]

for name, game_id in games.items():
    path = diagnostics_dir / f"{game_id}.ndjson"
    entries = latest_launch_entries(load_entries(path))
    print(f"== {name} ==")
    if not entries:
        print("no diagnostics")
        continue

    sources = Counter(entry.get("source", "unknown") for entry in entries)
    severities = Counter(entry.get("severity", "unknown") for entry in entries)
    staging = next((entry for entry in reversed(entries) if entry.get("source") == "compat_runtime_staging_profile"), None)
    renderer = next((entry for entry in reversed(entries) if entry.get("source") == "compat_renderer_selected"), None)
    print(f"events={len(entries)} severity={dict(severities)}")
    if staging:
        print(f"staging={staging.get('message', '')}")
    if renderer:
        print(f"renderer={renderer.get('message', '')}")

    present_sources = {entry.get("source", "unknown") for entry in entries}
    missing_required_probes = [source for source in required_probe_sources if source not in present_sources]
    if missing_required_probes:
        expected = bool(staging and "compat_gameplay_performance_postload.rb" in staging.get("message", ""))
        print(
            "missing_required_probes="
            f"{','.join(missing_required_probes)} "
            f"performance_profile_expected={int(expected)} "
            "risk=performance_coverage_gap"
        )

    native_entries = [entry for entry in entries if entry.get("source") == "compat_native_frame_probe"]
    if native_entries:
        maxima = {}
        hitch_count = 0
        hitch_totals = Counter()
        context_entries = Counter()
        context_hitches = Counter()
        for entry in native_entries:
            message = entry.get("message", "")
            context = text_metric(message, "context") or "legacy"
            context_entries[context] += 1
            if "hitch=1" in message:
                hitch_count += 1
                context_hitches[context] += 1
            for field in ["hitch33", "hitch50", "hitch100"]:
                hitch_value = int_metric(message, field)
                if hitch_value:
                    hitch_totals[field] += hitch_value
            for field in float_fields:
                value = metric(message, field)
                if value is not None:
                    maxima[field] = max(maxima.get(field, 0.0), value)
        print(f"native_hitches={hitch_count} max={maxima}")
        context_summary = {
            context: {
                "entries": context_entries[context],
                "hitches": context_hitches[context],
            }
            for context in sorted(context_entries)
        }
        print(f"native_hitches_by_context={context_summary}")
        if hitch_count or hitch_totals:
            print(f"native_frame_pacing_risk=hitches hitch_totals={dict(hitch_totals)}")

    frame_pacing_entries = [
        entry for entry in entries
        if entry.get("source") == "frame_pacing_summary" or
        "Frame pacing summary:" in entry.get("message", "")
    ]
    if frame_pacing_entries:
        frame_pacing_maxima = {}
        hitch_totals = Counter()
        slow_totals = Counter()
        for entry in frame_pacing_entries:
            message = entry.get("message", "")
            for field in frame_pacing_fields:
                value = metric(message, field)
                if value is not None:
                    frame_pacing_maxima[field] = max(frame_pacing_maxima.get(field, 0.0), value)
            for field in ["hitch33", "hitch50", "hitch100"]:
                hitch_value = int_metric(message, field)
                if hitch_value:
                    hitch_totals[field] += hitch_value
            for field in ["slow125", "slow150", "slow200"]:
                slow_value = int_metric(message, field)
                if slow_value:
                    slow_totals[field] += slow_value
        latest_frame_pacing = metric_snapshot(frame_pacing_entries[-1].get("message", ""), frame_pacing_fields)
        print(f"frame_pacing_latest={latest_frame_pacing} max={frame_pacing_maxima}")
        if hitch_totals or slow_totals:
            print(f"frame_pacing_risk=hitches hitch_totals={dict(hitch_totals)} slow_totals={dict(slow_totals)}")
    else:
        print("missing_frame_pacing_summary=1 risk=frame_pacing_not_observed")

    for source in ["compat_tileset_cache_probe", "compat_asset_io_top_probe", "compat_ruby_hotspot_probe"]:
        matches = [entry for entry in entries if entry.get("source") == source]
        if matches:
            print(f"{source}:")
            for entry in matches[-5:]:
                print(f"  {entry.get('message', '')}")

    print(f"top_sources={sources.most_common(6)}")
PY
