"""Rebuild and evaluate ARC's frozen video sets on macOS."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
from statistics import mean

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "Tests/Holdout"
CACHE = ROOT / ".build/v07"
MANIFEST = DATA / "manifest.json"
FROZEN = "afd007bb7b0aa9ee33ca0fad59148b6379a41aa440ee6719dbc8c8b5e29ba598"
VALIDATION = ROOT / "Tests/Validation"
VALIDATION_SHA = "06aa0f05a4530bc15c24068a04f106684d8aafc416288edee5ba862622726ab5"


def validate(spec, exclude_previous=False):
    development = (ROOT / "scripts/field-test.sh").read_text()
    seen, windows = set(), {}
    if exclude_previous:
        for earlier in (MANIFEST, ROOT / "Tests/Training/manifest.json"):
            seen.update(src["sha256"] for src in json.loads(earlier.read_text())["sources"].values())
    for name, src in spec["sources"].items():
        digest = src["sha256"]
        if (not re.fullmatch("[a-z0-9-]+", name) or not re.fullmatch("[a-f0-9]{64}", digest)
                or not src["url"].startswith("https://upload.wikimedia.org/wikipedia/commons/")
                or digest in seen or digest in development):
            raise ValueError(f"Invalid, duplicate or development source {name}")
        seen.add(digest)
        windows[name] = []
    ids = set()
    for c in spec["cases"]:
        key, lo, hi = c["id"], c["start"], c["end"]
        ranges = windows[c["source"]]
        if (key in ids or not re.fullmatch("[a-z0-9-]+", key)
                or not re.fullmatch(r"\d+:\d+:\d+:\d+", c["crop"])
                or lo < 0 or not 15 <= hi-lo <= 240
                or any(a < hi and b > lo for a, b in ranges)
                or set(c["frames"]).intersection(c["absent"])
                or any(type(i) != int or not 0 <= i < hi-lo for i in c["frames"].values())):
            raise ValueError(f"Invalid or overlapping clip {key}")
        ranges.append((lo, hi))
        ids.add(key)


def prepare(spec, offline, folder=CACHE):
    folder.mkdir(exist_ok=True, parents=True)
    for name, src in spec["sources"].items():
        original = folder / name
        path = original
        if not original.exists():
            if offline:
                raise FileNotFoundError(original)
            path = original.with_suffix(".partial")
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
                            "--retry", "2", src["url"], "-o", path], check=True)
        if hashlib.sha256(path.read_bytes()).hexdigest() != src["sha256"]:
            raise ValueError(f"Checksum mismatch for {name}")
        if path != original:
            path.replace(original)
    labels = []
    fps = spec["fps"]
    for c in spec["cases"]:
        movie = c["id"] + ".mp4"
        filters = (f"fps={fps},trim=start_frame={c['start']}:end_frame={c['end']},"
                   f"setpts=PTS-STARTPTS,crop={c['crop']},setsar=1")
        subprocess.run([os.environ.get("FFMPEG", "ffmpeg"), "-nostdin", "-v", "error", "-y",
                        "-i", folder / c["source"], "-an", "-map_metadata", "-1", "-vf", filters,
                        "-c:v", "libx264", "-crf", "15", "-pix_fmt", "yuv420p", folder / movie], check=True)
        labels.append(dict(file=movie, view=c["view"], hand=c["hand"], absent=c["absent"],
                           timesMS={k: v*1000/fps for k, v in c["frames"].items()}))
    path = folder / "labels.json"
    path.write_text(json.dumps(labels, indent=2) + "\n")
    return path


def score(spec, predictions):
    cases = spec["cases"]
    by_file = {p["file"]: p for p in predictions}
    if len(predictions) != len(cases) or set(by_file) != {c["id"]+".mp4" for c in cases}:
        raise ValueError("Missing, duplicate or unexpected predictions")
    rows = {}
    for c in cases:
        p = by_file[c["id"]+".mp4"]
        if p["modelFrames"] != p["frames"] or p["frames"] != c["end"]-c["start"]:
            raise ValueError("Incomplete decode or Core ML coverage for " + c["id"])
        for event in list(c["frames"]) + c["absent"]:
            frame = c["frames"].get(event)
            actual = p["timesMS"].get(event)
            delta = None
            if frame is None:
                status = "false positive" if actual is not None else "clear"
            elif actual is None:
                status = "miss"
            else:
                delta = actual - frame*1000/spec["fps"]
                status = "within" if abs(delta) <= spec["toleranceFrames"]*1000/spec["fps"]+1e-6 else "outside"
            rows[c["id"], event] = (status, delta)
    return rows


def report(spec, predictions, version="0.7"):
    rows = score(spec, predictions)
    cases = spec["cases"]
    lines = [f"# ARC · {version} video set", "",
             f"{len(cases)} clips · {sum(p['frames'] for p in predictions)} frames with Core ML · "
             f"±{spec['toleranceFrames']} frames at {spec['fps']} fps", "",
             "Misses stay in the timing denominator. Errors use detections only. Positive bias means late.",
             "Wrist and ball review shortcuts never count as detections. Unlabeled events are excluded.", "",
             "| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |",
             "| --- | --- | ---: | ---: | ---: | ---: | ---: |"]
    def ratio(a, b):
        return f"{a}/{b}" if b else "—"
    for group in [None, *dict.fromkeys(c["category"] for c in cases)]:
        ids = [c["id"] for c in cases if group is None or c["category"] == group]
        for event in dict.fromkeys(event for _, event in rows):
            values = [rows[i, event] for i in ids if (i, event) in rows]
            if not values:
                continue
            errors = [d for _, d in values if d is not None]
            statuses = [s for s, _ in values]
            count = len(errors) + statuses.count("miss")
            fp = statuses.count("false positive")
            mae = f"{mean(map(abs, errors)):.1f}" if errors else "—"
            bias = f"{mean(errors):.1f}" if errors else "—"
            lines.append(f"| {group or 'Overall'} | {event} | {ratio(len(errors), count)} | "
                         f"{ratio(statuses.count('within'), count)} | {mae} | {bias} | "
                         f"{ratio(fp, fp+statuses.count('clear'))} |")
    lines.extend(["", "## Individual clips", "",
                  "| Clip | Event | Label frame | Result | Error (ms) |",
                  "| --- | --- | ---: | --- | ---: |"])
    for c in cases:
        for event in list(c["frames"]) + c["absent"]:
            status, delta = rows[c["id"], event]
            error = "—" if delta is None else f"{delta:+.1f}"
            lines.append(f"| {c['id']} | {event} | {c['frames'].get(event, 'absent')} | {status} | {error} |")
    if all("poseFrames" in p for p in predictions):
        lines.extend(["", "## Tracking coverage", "",
                      "Counts measure availability only. A missing pose can also prevent a false positive.", "",
                      "| Clip | Frames | Selected pose | Shooting wrist | Ball track | Assisted markers |",
                      "| --- | ---: | ---: | ---: | ---: | --- |"])
        for p in predictions:
            lines.append(f"| {p['file']} | {p['frames']} | {p['poseFrames']} | {p['wristCount']} | "
                         f"{p['pathFrames']} | {', '.join(p['assisted']) or '—'} |")
    return "\n".join(lines) + "\n"


def regressions(old, new):
    return [key for key, (before, _) in old.items() if new[key][0] in {
        "within": {"outside", "miss"}, "outside": {"miss"}, "clear": {"false positive"}
    }.get(before, set())]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--dataset", choices=("0.7", "0.9"), default="0.7")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--prepare-only", action="store_true")
    mode.add_argument("--check", action="store_true", help="Fail on regression from any saved baseline")
    args = parser.parse_args()
    os.chdir(ROOT)
    os.environ["LC_ALL"] = "C"
    fresh = args.dataset == "0.9"
    folder = ROOT / ".build/v09" if fresh else CACHE
    manifest = VALIDATION / "manifest.json" if fresh else MANIFEST
    if hashlib.sha256(manifest.read_bytes()).hexdigest() != (VALIDATION_SHA if fresh else FROZEN):
        raise ValueError("Frozen labels changed. Start a separately versioned dataset.")
    spec = json.loads(manifest.read_text())
    validate(spec, exclude_previous=fresh)
    labels = prepare(spec, args.offline, folder)
    if args.prepare_only:
        return
    result = folder / "predictions.json"
    subprocess.run(["scripts/model.sh", "--check"], check=True)
    subprocess.run(["scripts/mac.sh", "test", "--benchmark", labels, result], check=True)
    predictions = json.loads(result.read_text())
    output = folder / "Results.md"
    output.write_text(report(spec, predictions, args.dataset))
    print(output.read_text().split("## Individual")[0], output)
    if args.check:
        current = score(spec, predictions)
        references = ([VALIDATION / "previous.json", VALIDATION / "initial.json",
                       ROOT / "Tests/Quality/replay.json", ROOT / "Tests/Quality/replay-0.9.2.json",
                       ROOT / "Tests/Quality/replay-0.9.3.json"] if fresh else
                      [DATA / "replay.json", ROOT / "Tests/Training/regression.json", VALIDATION / "regression.json",
                       ROOT / "Tests/Quality/regression-0.9.3.json"])
        failures = {key for path in references
                    for key in regressions(score(spec, json.loads(path.read_text())), current)}
        if failures:
            raise SystemExit(f"Regressions: {failures}")


if __name__ == "__main__":
    main()
