"""Reframe one two-ball development shot. Each variant repeats the same attempt."""
import argparse
import copy
import hashlib
import json
import os
from pathlib import Path
import subprocess

from quality import FOLDER, POINTS_SHA, VALIDATION, VALIDATION_SHA, frozen, localize, recovered_timing

ROOT = VALIDATION.parent.parent
WORK = ROOT / ".build" / "possession"
# Named relative to the shooter's position in the output.
CASES = {"left": (240, False), "right": (160, False), "mirror": (200, True)}


def prepare():
    spec = frozen(VALIDATION / "manifest.json", VALIDATION_SHA)
    case = next(c for c in spec["cases"] if c["id"] == "two-balls")
    source = ROOT / ".build/v09" / case["source"]
    if not source.is_file() or hashlib.sha256(source.read_bytes()).hexdigest() != spec["sources"][case["source"]]["sha256"]:
        raise ValueError("Prepare the frozen source with scripts/holdout.py --dataset 0.9 --prepare-only")
    WORK.mkdir(parents=True, exist_ok=True)
    cases = []
    for name, (offset, flip) in CASES.items():
        filters = (f"fps={spec['fps']},trim=start_frame={case['start']}:end_frame={case['end']},"
                   f"setpts=PTS-STARTPTS,crop=300:480:{offset}:0,setsar=1")
        if flip:
            filters += ",hflip"
        movie = name + ".mp4"
        subprocess.run([os.environ.get("FFMPEG", "ffmpeg"), "-nostdin", "-v", "error", "-y", "-i", source,
                        "-an", "-map_metadata", "-1", "-vf", filters, "-c:v", "libx264", "-crf", "15",
                        "-pix_fmt", "yuv420p", WORK / movie], check=True)
        cases.append(dict(file=movie, view=case["view"], hand="Left" if flip else case["hand"],
                          absent=case["absent"], timesMS={k: v*1000/spec["fps"] for k, v in case["frames"].items()}))
    (WORK/"labels.json").write_text(json.dumps(cases, indent=2))


def evaluate(predictions, check=False):
    spec = frozen(VALIDATION / "manifest.json", VALIDATION_SHA)
    case = next(c for c in spec["cases"] if c["id"] == "two-balls")
    grid = frozen(FOLDER/"points.json", POINTS_SHA)["two-balls"]
    if sorted(p["file"] for p in predictions) != sorted(name+".mp4" for name in CASES):
        raise ValueError("Missing or duplicate variant")
    for p in predictions:
        if p["frames"] != 57 or p["modelFrames"] != p["frames"]:
            raise ValueError("Incomplete inference")
        name = Path(p["file"]).stem
        offset, flip = CASES[name]
        labels = copy.deepcopy(grid)
        width = grid["size"][0]
        for part in ("ball", "shoulder"):
            for point in labels[part]:
                point[0] += (200-offset)*width/300
                if flip:
                    point[0] = width-point[0]
        marks = localize(labels, p)
        if check:
            # Protect the original hits, including the individual shoulder
            # samples. Missing shoulders cannot be replaced by a bystander.
            prior = {"left": "++++++++++++", "right": "++++++-+++++", "mirror": "+++-++++-+-+"}
            lost = any(a == "+" and b != "+" for a, b in zip(prior[name], marks["shoulder"]))
            if (marks["ball"] != "+"*len(labels["ball"]) or "x" in marks["shoulder"] or lost
                    or not recovered_timing(p, case, spec)):
                raise SystemExit(f"Possession regression in {name}: {marks}")
        print(name, marks, "event frames",
              {k: round(v*0.03) for k, v in p["timesMS"].items()},
              "flight review", p.get("ballReviewFrame"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Protect the recorded variant results")
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--predictions", type=Path)
    args = parser.parse_args()
    if not args.predictions:
        prepare()
        if args.prepare_only:
            raise SystemExit()
        args.predictions = WORK/"predictions.json"
        subprocess.run([ROOT/"scripts/mac.sh", "test", "--benchmark", WORK/"labels.json", args.predictions],
                       cwd=ROOT, env=dict(os.environ, ARC_TRACK_POINTS="1"), check=True)
    evaluate(json.loads(args.predictions.read_text()), args.check)
